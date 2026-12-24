"""
Provider discovery on Geoapify (OpenStreetMap data).

Flow:
1. resolve_location(): geocode the user's place text and validate the result
   against what the user actually wrote (no blind features[0]).
2. Search places around the origin with radius steps (3, 6, 10, 15 km).
3. Keep only places with evidence for the requested item:
   name match, cuisine/craft/shop tag match, or a category that is the item itself.
4. Road distance for all candidates in one Route Matrix call; straight-line
   distance only when routing fails (and labelled as such).
5. Rank by evidence strength, then distance. Return 0..5 providers.

Nothing is invented: no default ratings, no reliability metrics, and the
mock dataset is only used by the developer toggle simulate_maps_failure.
"""

import difflib
import json
import logging
import os
import re
from concurrent.futures import ThreadPoolExecutor
from functools import lru_cache
from pathlib import Path

import requests
from geopy.distance import geodesic
from dotenv import load_dotenv

load_dotenv()

logger = logging.getLogger(__name__)

# Geoapify endpoints (OSM-based).
GEOAPIFY_GEOCODE_URL = "https://api.geoapify.com/v1/geocode/search"
GEOAPIFY_PLACES_URL = "https://api.geoapify.com/v2/places"
GEOAPIFY_ROUTEMATRIX_URL = "https://api.geoapify.com/v1/routematrix"

# The geocoder can take 6-7 s for text it cannot match well.
GEOCODE_TIMEOUT_SECONDS = 12
PLACES_TIMEOUT_SECONDS = 10
NAME_SEARCH_TIMEOUT_SECONDS = 8
ROUTE_TIMEOUT_SECONDS = 6

SEARCH_RADII_METERS = [3000, 6000, 10000, 15000]
MIN_RESULTS = 3
MAX_PROVIDERS = 5
GENERAL_FETCH_LIMIT = 200
NAME_SEARCH_LIMIT = 50
ROUTE_CANDIDATES = 15
GEOCODE_CANDIDATES = 5

# Used for mock providers when the location cannot be geocoded (developer toggle only).
DEFAULT_DISTANCE_KM = 5.0

FOOD_CATEGORIES = [
    "catering.restaurant",
    "catering.fast_food",
    "catering.cafe",
    "catering.food_court",
]
HOME_SERVICE_CATEGORIES = ["service", "office", "commercial"]
RETAIL_CATEGORIES = ["commercial"]
OTHER_CATEGORIES = ["service", "office", "commercial", "healthcare", "education", "leisure", "sport"]


class MapsUnavailable(Exception):
    """Geoapify could not be reached or rejected the request."""


# ─────────────────────────────────────────────────────────────
# Item catalogue: what counts as evidence for a requested item
# ─────────────────────────────────────────────────────────────
#
# aliases       phrases that identify the item in the intent's search_item/service_type
# name_terms    regex fragments matched with word boundaries in the place name
# tag_terms     values matched exactly against OSM cuisine/craft/shop/amenity tags
#               and against the last segment of Geoapify categories
#               (e.g. catering.restaurant.pizza)
# evidence_categories  Geoapify categories that are the item itself
# query_categories     what to fetch from the Places API
# name_query    substring for the Places `name` search (catches matches the
#               general fetch truncates)
# provider_label  label used when a home-service place is identified by its name

def _spec(key, category, aliases, label, plural, name_terms=(), tag_terms=(),
          evidence_categories=(), query_categories=None, name_query=None,
          provider_label=None):
    if query_categories is None:
        query_categories = {
            "food": FOOD_CATEGORIES,
            "home_service": HOME_SERVICE_CATEGORIES,
            "retail": RETAIL_CATEGORIES,
        }.get(category, OTHER_CATEGORIES)
    return {
        "key": key,
        "category": category,
        "aliases": list(aliases),
        "label": label,
        "plural": plural,
        "name_terms": list(name_terms),
        "tag_terms": list(tag_terms),
        "evidence_categories": list(evidence_categories),
        "query_categories": list(query_categories),
        "name_query": name_query,
        "provider_label": provider_label,
    }


ITEM_SPECS = [
    # ── food: specific dishes ──
    _spec("biryani", "food", ["biryani", "biriyani", "briyani", "biriani", "beryani"], "Biryani", "biryani places",
          name_terms=[r"biry?i?ani", r"briyani", r"biriy?ani", r"beryani"],
          tag_terms=["biryani", "biriyani"], name_query="biryani"),
    _spec("pizza", "food", ["pizza", "pizzeria"], "Pizza", "pizza places",
          name_terms=[r"pizza", r"pizzeria"], tag_terms=["pizza"], name_query="pizza"),
    _spec("burger", "food", ["burger"], "Burger", "burger places",
          name_terms=[r"burger"], tag_terms=["burger"], name_query="burger"),
    _spec("karahi", "food", ["karahi", "karhai", "kadai", "kadhai"], "Karahi", "karahi places",
          name_terms=[r"karahi", r"karhai", r"kadai", r"kadhai"], tag_terms=["karahi"], name_query="karahi"),
    _spec("bbq", "food", ["bbq", "barbecue", "barbeque", "tikka"], "BBQ", "BBQ places",
          name_terms=[r"bbq", r"bar[\s-]?b[\s-]?q", r"barbe(?:c|q)ue", r"tikka"],
          tag_terms=["barbecue", "bbq", "grill"], name_query="bbq"),
    _spec("kebab", "food", ["kebab", "kabab", "kabob", "seekh"], "Kebab", "kebab places",
          name_terms=[r"kebab", r"kabab", r"kabob", r"kebap"], tag_terms=["kebab"], name_query="kabab"),
    _spec("shawarma", "food", ["shawarma", "shawerma", "shwarma"], "Shawarma", "shawarma places",
          name_terms=[r"shawarma", r"shawerma", r"shwarma"], tag_terms=["shawarma"], name_query="shawarma"),
    _spec("nihari", "food", ["nihari", "nehari"], "Nihari", "nihari places",
          name_terms=[r"nihari", r"nehari"], tag_terms=["nihari"], name_query="nihari"),
    _spec("haleem", "food", ["haleem", "daleem"], "Haleem", "haleem places",
          name_terms=[r"haleem", r"daleem"], tag_terms=["haleem"], name_query="haleem"),
    _spec("broast", "food", ["broast", "fried chicken"], "Broast", "fried chicken places",
          name_terms=[r"broast", r"fried\s+chicken"], tag_terms=["fried chicken"], name_query="broast"),
    _spec("chinese", "food", ["chinese"], "Chinese food", "Chinese restaurants",
          name_terms=[r"chinese"], tag_terms=["chinese"], name_query="chinese"),
    _spec("ice_cream", "food", ["ice cream", "gelato"], "Ice cream", "ice cream places",
          name_terms=[r"ice[\s-]?cream", r"gelato"], tag_terms=["ice cream", "gelato"],
          evidence_categories=["catering.ice_cream"],
          query_categories=FOOD_CATEGORIES + ["catering.ice_cream"], name_query="ice cream"),
    _spec("coffee", "food", ["coffee", "cafe", "café"], "Coffee", "cafes",
          name_terms=[r"coffee", r"caf[eé]"], tag_terms=["coffee shop", "coffee"],
          evidence_categories=["catering.cafe"], name_query="coffee"),
    _spec("bakery", "food", ["bakery", "bakers", "cake"], "Bakery", "bakeries",
          name_terms=[r"baker(?:y|s)", r"cakes?"], tag_terms=["bakery", "cake"],
          evidence_categories=["commercial.food_and_drink.bakery"],
          query_categories=FOOD_CATEGORIES + ["commercial.food_and_drink.bakery"], name_query="bake"),
    # ── food: generic ──
    _spec("fast_food", "food", ["fast food"], "Fast food", "fast food places",
          evidence_categories=["catering.fast_food"]),
    _spec("food_court", "food", ["food court"], "Food court", "food courts",
          evidence_categories=["catering.food_court"]),
    _spec("restaurant", "food", ["restaurant", "dhaba", "hotel khana", "dine", "dinner", "lunch"],
          "Restaurant", "restaurants", evidence_categories=["catering.restaurant"]),
    _spec("food", "food", ["food delivery", "food", "khana", "meal"], "Food", "places to eat",
          evidence_categories=FOOD_CATEGORIES),

    # Specific health services come before home services, "hospital" and "clinic", so "teeth doctor",
    # "teeth cleaning", "animal hospital" or "pet clinic" do not collapse into broader entries.
    _spec("dentist", "other", ["dentist", "dental", "teeth", "tooth", "orthodont", "denture"],
          "Dentist", "dentists",
          name_terms=[r"dentists?", r"dental", r"dentistry", r"teeth", r"tooth", r"orthodont\w*", r"smile\s+clinic"],
          tag_terms=["dentist"], evidence_categories=["healthcare.dentist"], query_categories=["healthcare"],
          name_query="dental"),
    _spec("veterinarian", "other", ["veterinar", "vet ", "vets ", "animal hospital", "animal clinic",
                                    "pet clinic", "pet doctor", "pet hospital"],
          "Veterinarian", "vets",
          name_terms=[r"vets?", r"veterinar(?:y|ian|ians)", r"pet\s+(?:clinic|hospital|care)",
                      r"animal\s+(?:clinic|hospital)"],
          tag_terms=["veterinary"], evidence_categories=["pet.veterinary"],
          query_categories=["pet.veterinary", "healthcare"], name_query="vet"),
    _spec("physiotherapist", "other", ["physio", "physical therap"], "Physiotherapist", "physiotherapists",
          name_terms=[r"physio\w*", r"physical\s+therap(?:y|ist)"],
          tag_terms=["physiotherapist"], query_categories=["healthcare"], name_query="physio"),

    # ── home services ──
    # Before "cleaning" and "mechanic" so "car cleaning" / "car wash service" stay a car wash.
    _spec("car_wash", "other", ["car wash", "carwash", "car detailing", "car cleaning", "auto detailing"],
          "Car wash", "car washes", name_terms=[r"car\s*wash", r"auto\s*wash", r"detailing"],
          tag_terms=["car wash"], query_categories=["service", "commercial"], name_query="wash"),
    _spec("plumber", "home_service", ["plumb", "pipe", "sanitary", "geyser", "tap", "leak", "nalka"],
          "Plumber", "plumbers", name_terms=[r"plumb(?:er|ers|ing)"], tag_terms=["plumber"],
          name_query="plumb", provider_label="Plumber"),
    _spec("electrician", "home_service", ["electric", "wiring", "wire", "bijli", "socket", "switch board"],
          "Electrician", "electricians",
          name_terms=[r"electricians?", r"electrical\s+(?:services?|works?|contractors?|solutions?)",
                      r"electric\s+(?:services?|works?)"],
          tag_terms=["electrician"], name_query="electric", provider_label="Electrician"),
    _spec("ac_repair", "home_service", ["ac ", "a/c", "air condition", "hvac", "cooling", "refrigerator", "fridge"],
          "AC repair", "AC repair services",
          name_terms=[r"ac\s+(?:repair|service|services|technician|clinic|workshop)",
                      r"air[\s-]?condition(?:er|ers|ing)", r"hvac", r"refrigeration"],
          tag_terms=["hvac", "air conditioning"], name_query="ac ", provider_label="AC repair"),
    _spec("carpenter", "home_service", ["carpent", "woodwork", "furniture repair"], "Carpenter", "carpenters",
          name_terms=[r"carpent(?:er|ers|ry)", r"wood\s*works?"], tag_terms=["carpenter"],
          name_query="carpent", provider_label="Carpenter"),
    _spec("painter", "home_service", ["painter", "paint job"], "Painter", "painters",
          name_terms=[r"painters?", r"painting\s+(?:services?|works?|contractors?)"], tag_terms=["painter"],
          name_query="paint", provider_label="Painter"),
    _spec("locksmith", "home_service", ["locksmith", "lock repair", "key maker"], "Locksmith", "locksmiths",
          name_terms=[r"locksmiths?", r"key\s+makers?"], tag_terms=["locksmith", "key cutter"],
          name_query="lock", provider_label="Locksmith"),
    _spec("pest_control", "home_service", ["pest", "termite", "fumigation"], "Pest control", "pest control services",
          name_terms=[r"pest\s+control", r"termite", r"fumigation"], tag_terms=["pest control"],
          name_query="pest", provider_label="Pest control"),
    _spec("cleaning", "home_service", ["cleaning", "cleaner", "maid"], "Cleaning", "cleaning services",
          name_terms=[r"cleaning\s+(?:services?|company)", r"cleaners", r"maids?"], tag_terms=["cleaning"],
          name_query="clean", provider_label="Cleaning service"),
    _spec("mechanic", "home_service", ["mechanic", "car repair", "auto repair", "workshop", "car service", "bike repair"],
          "Car repair", "mechanics", name_terms=[r"mechanics?", r"auto\s+(?:repair|workshop|works)",
                                                 r"car\s+(?:repair|care|workshop)", r"motors?\s+workshop"],
          tag_terms=["car repair", "motorcycle repair"], evidence_categories=["service.vehicle.repair"],
          query_categories=["service.vehicle.repair", "service", "commercial"], name_query="auto",
          provider_label="Car repair shop"),
    _spec("laundry", "home_service", ["laundry", "dry clean", "dhobi"], "Laundry", "laundries",
          name_terms=[r"laundr(?:y|ies)", r"dry\s*clean(?:ers|ing)?", r"dhobi"], tag_terms=["laundry", "dry cleaning"],
          evidence_categories=["service.cleaning.laundry", "service.cleaning.dry_cleaning"],
          query_categories=["service.cleaning", "service", "commercial"], name_query="laundry",
          provider_label="Laundry"),
    _spec("tailor", "home_service", ["tailor", "darzi", "stitching"], "Tailor", "tailors",
          name_terms=[r"tailors?", r"darzi"], tag_terms=["tailor", "dressmaker"],
          evidence_categories=["service.tailor"], query_categories=["service", "commercial"],
          name_query="tailor", provider_label="Tailor"),

    # ── retail ──
    _spec("pharmacy", "retail", ["pharmacy", "chemist", "medical store", "medicine"], "Pharmacy", "pharmacies",
          name_terms=[r"pharmacy", r"pharma", r"chemists?", r"medical\s+store"], tag_terms=["pharmacy", "chemist"],
          evidence_categories=["healthcare.pharmacy", "commercial.health_and_beauty.pharmacy"],
          query_categories=["healthcare.pharmacy", "commercial.health_and_beauty"], name_query="pharma"),
    _spec("grocery", "retail", ["grocery", "kiryana", "karyana", "general store", "supermarket", "mart"],
          "Grocery store", "grocery stores",
          name_terms=[r"grocer(?:y|ies|s)", r"kiryana", r"karyana", r"general\s+store", r"super\s*market", r"mart"],
          tag_terms=["supermarket", "convenience", "grocery"],
          evidence_categories=["commercial.supermarket", "commercial.convenience"],
          query_categories=["commercial.supermarket", "commercial.convenience", "commercial.food_and_drink"],
          name_query="mart"),
    _spec("hardware", "retail", ["hardware"], "Hardware store", "hardware stores",
          name_terms=[r"hardware"], tag_terms=["hardware", "doityourself"],
          evidence_categories=["commercial.houseware_and_hardware"],
          query_categories=["commercial.houseware_and_hardware"], name_query="hardware"),
    _spec("electronics", "retail", ["electronics", "mobile shop", "phone shop"], "Electronics store",
          "electronics stores", name_terms=[r"electronics?", r"mobiles?"], tag_terms=["electronics", "mobile phone"],
          evidence_categories=["commercial.elektronics"], query_categories=["commercial.elektronics", "commercial"],
          name_query="electronic"),
    _spec("clothing", "retail", ["clothes", "clothing", "garments", "boutique"], "Clothing store", "clothing stores",
          name_terms=[r"garments?", r"boutique", r"clothing", r"fabrics?"], tag_terms=["clothes", "boutique"],
          evidence_categories=["commercial.clothing"], query_categories=["commercial.clothing", "commercial"],
          name_query="garment"),

    # ── other ──
    _spec("gym", "other", ["gym", "fitness", "workout"], "Gym", "gyms",
          name_terms=[r"gym", r"gymnasium", r"fitness"], tag_terms=["fitness centre", "fitness"],
          evidence_categories=["sport.fitness"], query_categories=["sport", "leisure"], name_query="gym"),
    _spec("hospital", "other", ["hospital", "emergency"], "Hospital", "hospitals",
          name_terms=[r"hospitals?"], tag_terms=["hospital"], evidence_categories=["healthcare.hospital"],
          query_categories=["healthcare"], name_query="hospital"),
    # "doctor" stays here for general doctors; dental words are matched by "dentist" first.
    _spec("clinic", "other", ["clinic", "doctor"], "Clinic", "clinics",
          name_terms=[r"clinics?", r"dental", r"dentist"], tag_terms=["clinic", "doctors", "dentist"],
          evidence_categories=["healthcare.clinic_or_praxis"], query_categories=["healthcare"], name_query="clinic"),
    _spec("salon", "other", ["salon", "barber", "hair cut", "haircut", "parlour", "parlor"], "Salon", "salons",
          name_terms=[r"salons?", r"barbers?", r"parlou?r", r"hair"], tag_terms=["hairdresser", "beauty", "barber"],
          evidence_categories=["service.beauty"], query_categories=["service.beauty", "commercial"],
          name_query="salon"),
    _spec("lawyer", "other", ["lawyer", "advocate", "attorney", "legal", "law firm", "solicitor", "wakeel", "vakeel"],
          "Lawyer", "lawyers",
          name_terms=[r"lawyers?", r"advocates?", r"attorneys?", r"legal", r"law\s+(?:firm|associates|chambers|office)",
                      r"solicitors?"],
          tag_terms=["lawyer"], query_categories=["office", "service"], name_query="law"),
    _spec("tutor", "other", ["tutor", "tuition", "home teacher", "coaching cent"], "Tutor", "tutors",
          name_terms=[r"tutors?", r"tutoring", r"tuitions?", r"coaching"],
          tag_terms=["tutoring"], query_categories=["education", "service", "office"], name_query="tuition"),
    _spec("travel_agency", "other", ["travel agen", "travel agent", "tour operator", "travel and tour",
                                     "travels and tours", "ticketing agen", "visa agen", "visa consult", "umrah"],
          "Travel agency", "travel agencies",
          name_terms=[r"travels?", r"tours?", r"ticketing", r"visa"],
          tag_terms=["travel agency", "travel agent"], query_categories=["commercial", "office", "service"],
          name_query="travel"),
    _spec("photographer", "other", ["photograph", "photo studio", "photoshoot", "photo shoot"],
          "Photographer", "photographers",
          name_terms=[r"photograph(?:y|er|ers)", r"photo\s+studio", r"photos"],
          tag_terms=["photographer", "photo"], query_categories=["service", "commercial"], name_query="photo"),
    _spec("real_estate", "other", ["real estate", "property dealer", "estate agent", "realtor", "property agent"],
          "Real estate agency", "real estate agencies",
          name_terms=[r"real\s+estate", r"estate\s+agents?", r"propert(?:y|ies)", r"realtors?"],
          tag_terms=["estate agent"], query_categories=["office", "service", "commercial"], name_query="estate"),
]

# Generic labels that must not become name keywords for an unknown item.
_GENERIC_WORDS = {
    "food", "delivery", "service", "services", "repair", "shop", "store", "near", "need", "the",
    "and", "for", "home", "best", "good", "cheap", "place", "places", "restaurant", "wala", "wali",
}

# Shops never count as a tradesperson on name alone ("a hardware store is not a plumber").
_SHOP_CATEGORY_PREFIX = "commercial"

CATEGORY_LABELS = [
    ("catering.restaurant", "Restaurant"),
    ("catering.fast_food", "Fast food"),
    ("catering.cafe", "Cafe"),
    ("catering.food_court", "Food court"),
    ("catering.ice_cream", "Ice cream shop"),
    ("commercial.food_and_drink.bakery", "Bakery"),
    ("service.vehicle.repair", "Car repair shop"),
    ("service.cleaning.laundry", "Laundry"),
    ("service.cleaning.dry_cleaning", "Dry cleaner"),
    ("service.tailor", "Tailor"),
    ("service.beauty.hairdresser", "Hair salon"),
    ("service.beauty", "Beauty salon"),
    ("healthcare.pharmacy", "Pharmacy"),
    ("commercial.health_and_beauty.pharmacy", "Pharmacy"),
    ("healthcare.hospital", "Hospital"),
    ("healthcare.clinic_or_praxis", "Clinic"),
    ("commercial.supermarket", "Supermarket"),
    ("commercial.convenience", "Convenience store"),
    ("commercial.houseware_and_hardware", "Hardware store"),
    ("commercial.elektronics", "Electronics store"),
    ("commercial.clothing", "Clothing store"),
    ("commercial", "Shop"),
    ("office", "Office"),
    ("service", "Service"),
    ("healthcare", "Healthcare"),
]

CRAFT_LABELS = {
    "plumber": "Plumber",
    "electrician": "Electrician",
    "hvac": "AC repair",
    "carpenter": "Carpenter",
    "painter": "Painter",
    "locksmith": "Locksmith",
    "tailor": "Tailor",
    "key cutter": "Locksmith",
}


def _api_key() -> str | None:
    return os.getenv("GEOAPIFY_API_KEY") or None


# ─────────────────────────────────────────────────────────────
# Text helpers
# ─────────────────────────────────────────────────────────────

_LOC_ABBREVIATIONS = {
    "ph": "phase", "rd": "road", "st": "street", "isb": "islamabad", "rwp": "rawalpindi",
    "pindi": "rawalpindi", "lhr": "lahore", "khi": "karachi", "sec": "sector",
}
_LOC_STOPWORDS = {"the", "near", "in", "at", "of", "pakistan", "no", "number", "opposite", "behind"}
# Generic words a geocoder adds to names ("Sector G-13"); ignored when checking
# that a candidate's name consists of words the user wrote.
_LOC_SOFT_WORDS = {"sector", "block", "housing", "society", "scheme", "colony", "tehsil", "district",
                   "cantonment", "cantt", "city", "area", "mohallah"}


def _norm(text: str) -> str:
    return re.sub(r"\s+", " ", (text or "").lower()).strip()


def _location_tokens(text: str) -> list:
    t = (text or "").lower()
    t = re.sub(r"(?<=[a-z])(?=\d)|(?<=\d)(?=[a-z])", " ", t)  # phase8 -> phase 8, g13 -> g 13
    t = re.sub(r"[^\w\s]|_", " ", t)
    out = []
    for tok in t.split():
        tok = _LOC_ABBREVIATIONS.get(tok, tok)
        if tok not in _LOC_STOPWORDS:
            out.append(tok)
    return out


def _tokens_match(needle: str, hay: set) -> bool:
    if needle in hay:
        return True
    if needle.isdigit() or len(needle) < 5:
        return False
    # Tolerate small spelling differences in long words (villas/villaz), not different words.
    return any(len(h) >= 5 and difflib.SequenceMatcher(None, needle, h).ratio() >= 0.88 for h in hay)


def part_matches(part: str, text: str) -> bool:
    """True when every meaningful token of `part` appears in `text`."""
    needles = _location_tokens(part)
    hay = set(_location_tokens(text))
    if not needles or not hay:
        return False
    return all(_tokens_match(n, hay) for n in needles)


def split_location(location: str) -> list:
    parts = re.split(r",|;|\bnear\b|\bnazdeek\b|\bke paas\b", location or "", flags=re.IGNORECASE)
    return [p.strip(" .") for p in parts if p and p.strip(" .")]


# ─────────────────────────────────────────────────────────────
# Location resolution
# ─────────────────────────────────────────────────────────────

@lru_cache(maxsize=256)
def _geocode_candidates(text: str) -> list:
    """Raw geocoder results (format=json). Raises MapsUnavailable on HTTP failure."""
    key = _api_key()
    if not key:
        raise MapsUnavailable("missing_api_key")
    try:
        resp = requests.get(
            GEOAPIFY_GEOCODE_URL,
            params={
                "text": text,
                # No country filter or bias: the user's country is not known here.
                "limit": GEOCODE_CANDIDATES,
                "format": "json",
                "apiKey": key,
            },
            timeout=GEOCODE_TIMEOUT_SECONDS,
        )
        resp.raise_for_status()
        return resp.json().get("results", []) or []
    except requests.RequestException as exc:
        raise MapsUnavailable(f"geocode_failed: {type(exc).__name__}") from exc
    except ValueError as exc:
        raise MapsUnavailable("geocode_bad_response") from exc


def _primary_name(candidate: dict) -> str:
    name = candidate.get("name")
    if name:
        return name
    return (candidate.get("formatted") or "").split(",")[0].strip()


def _full_text(candidate: dict) -> str:
    fields = ("name", "address_line1", "street", "quarter", "neighbourhood", "suburb", "district",
              "city", "county", "state_district", "state", "formatted")
    return " , ".join(str(candidate.get(f)) for f in fields if candidate.get(f))


def _confidence(candidate: dict) -> float:
    try:
        return float((candidate.get("rank") or {}).get("confidence") or 0)
    except (TypeError, ValueError):
        return 0.0


def _display_label(candidate: dict) -> str:
    formatted = candidate.get("formatted") or _primary_name(candidate)
    segments = [s.strip() for s in formatted.split(",")]
    cleaned = []
    for s in segments:
        s = re.sub(r"\s*\b\d{5}\b", "", s).strip()  # drop postcodes
        if re.fullmatch(r"[A-Z]{2,3}", s):  # drop state codes such as "IS"
            continue
        if s and s.lower() != "pakistan" and s not in cleaned:
            cleaned.append(s)
    return ", ".join(cleaned[:3])


def _pick_validated(candidates: list, parts: list, city: str | None):
    """
    Return (candidate, matched_part) for the best candidate that agrees with the user's text:
    - the candidate's own name consists of words the user wrote
      ("Awami Villas 5" is rejected for "Punjab Villas 5"; a college named
      "... F-7/4" is rejected for "F-7"), and
    - every word the user wrote (and the city, if given) appears in the
      candidate's name or address.
    Candidates are tried in order of geocoder confidence.
    """
    user_tokens = set()
    for p in parts:
        user_tokens.update(_location_tokens(p))
    if city:
        user_tokens.update(_location_tokens(city))
    if not user_tokens:
        return None, None

    ordered = sorted(candidates, key=_confidence, reverse=True)
    for cand in ordered:
        primary = [t for t in _location_tokens(_primary_name(cand)) if t not in _LOC_SOFT_WORDS]
        full = set(_location_tokens(_full_text(cand)))
        if not primary:
            continue
        if not all(_tokens_match(t, user_tokens) for t in primary):
            continue
        if not all(_tokens_match(t, full) for t in user_tokens):
            continue
        matched_part = max(
            parts,
            key=lambda p: sum(1 for t in _location_tokens(p) if _tokens_match(t, set(primary))),
        )
        return cand, matched_part
    return None, None


def _resolved(cand: dict, precision: str, note: str | None, matched_part: str, query: str) -> dict:
    return {
        "status": "resolved",
        "lat": cand.get("lat"),
        "lng": cand.get("lon"),
        "label": _display_label(cand),
        "precision": precision,
        "note": note,
        "matched_part": matched_part,
        "query": query,
        "result_type": cand.get("result_type"),
        "confidence": _confidence(cand),
        # Geoapify gives a lowercase ISO 3166-1 alpha-2 code.
        "country_code": (cand.get("country_code") or "").upper() or None,
    }


def resolve_location(location: str, city: str | None = None) -> dict:
    """
    Geocode and validate a user's place text.

    Returns {"status": "resolved", lat, lng, label, precision, note, ...},
    {"status": "unresolved", "unmatched_parts": [...]} or raises MapsUnavailable.
    """
    parts = split_location(location)
    if not parts:
        return {"status": "unresolved", "unmatched_parts": [], "reason": "empty_location"}

    use_city = city if city and not any(part_matches(city, p) for p in parts) else None
    res = _resolve_parts(parts, use_city)
    if res["status"] != "resolved" and use_city:
        # The city came from the intent model, not the user's text: retry without it.
        res = _resolve_parts(parts, None)
    return res


def _resolve_parts(parts: list, use_city: str | None) -> dict:
    def with_city(text: str) -> str:
        return f"{text}, {use_city}" if use_city else text

    full_query = with_city(", ".join(parts))
    part_queries = [with_city(p) for p in parts] if len(parts) > 1 else []

    # Geocode the whole text and each part concurrently (1 credit each) to keep latency low.
    with ThreadPoolExecutor(max_workers=1 + len(part_queries)) as pool:
        full_future = pool.submit(_geocode_candidates, full_query)
        part_futures = [pool.submit(_geocode_candidates, q) for q in part_queries]
        full_candidates = full_future.result()  # raises MapsUnavailable if the geocoder is down
        part_candidates = []
        for fut in part_futures:
            try:
                part_candidates.append(fut.result())
            except MapsUnavailable:
                part_candidates.append([])

    # 1. Whole text: the most specific place the user gave.
    cand, matched_part = _pick_validated(full_candidates, parts, use_city)
    if cand:
        return _resolved(cand, "exact", None, matched_part, full_query)

    if len(parts) == 1:
        return {"status": "unresolved", "unmatched_parts": parts, "reason": "no_validated_match"}

    # 2. The specific place was not found: fall back to a containing area the user named.
    found = []
    for part, query, candidates in zip(parts, part_queries, part_candidates):
        cand, _ = _pick_validated(candidates, [part], use_city)
        if cand:
            found.append((part, cand, query))

    if not found:
        return {"status": "unresolved", "unmatched_parts": parts, "reason": "no_validated_match"}

    area_types = {"suburb", "district", "city", "county", "state", "postcode", "neighbourhood", "quarter"}
    found.sort(key=lambda f: (f[1].get("result_type") not in area_types, -_confidence(f[1])))
    part, cand, query = found[0]
    missing = [p for p in parts if p != part]
    note = (
        f"We couldn't find {', '.join(missing)}, so results are around {part}."
        if missing else None
    )
    res = _resolved(cand, "area", note, part, query)
    res["missing_parts"] = missing
    return res


def _geocode(location: str) -> tuple | None:
    """(lat, lng) for a validated location, or None. Kept for the mock toggle."""
    try:
        res = resolve_location(location)
    except MapsUnavailable:
        return None
    if res.get("status") != "resolved":
        return None
    return (res["lat"], res["lng"])


# ─────────────────────────────────────────────────────────────
# Item specs and evidence
# ─────────────────────────────────────────────────────────────

def _alias_hit(alias: str, text: str) -> bool:
    alias = alias.lower()
    if alias.endswith(" "):  # e.g. "ac " must be a whole word
        return re.search(r"(?<![a-z0-9])" + re.escape(alias.strip()) + r"(?![a-z0-9])", text) is not None
    return re.search(r"(?<![a-z0-9])" + re.escape(alias), text) is not None


def get_item_spec(search_item: str | None, service_type: str | None = None, category: str | None = None) -> dict:
    """Find the catalogue entry for the requested item, or build a generic one."""
    texts = [_norm(t) for t in (search_item, service_type) if t]
    for text in texts:
        for spec in ITEM_SPECS:
            if any(_alias_hit(a, text) for a in spec["aliases"]):
                return spec

    item = texts[0] if texts else ""
    words = [w for w in re.findall(r"[a-z]{3,}", item) if w not in _GENERIC_WORDS]
    category = category if category in ("food", "home_service", "retail", "other") else "other"
    label = item.capitalize() if item else "Item"
    return _spec(
        key=f"generic:{item}",
        category=category,
        aliases=[],
        label=label,
        plural=f"places for {item}" if item else "places",
        name_terms=[re.escape(w) for w in words],
        tag_terms=words,
        name_query=words[0] if words else None,
        provider_label=label if category == "home_service" else None,
    )


def _term_regex(terms: list):
    if not terms:
        return None
    return re.compile(
        r"(?<![a-z0-9])(?:" + "|".join(terms) + r")(?:s|es)?(?![a-z0-9])",
        re.IGNORECASE,
    )


def _tag_values(raw: dict, props: dict) -> dict:
    """OSM tags that describe what a place offers, normalised to lowercase words."""
    out = {}
    for key in ("cuisine", "craft", "shop", "amenity", "healthcare", "office"):
        value = raw.get(key)
        if key == "cuisine" and not value:
            value = (props.get("catering") or {}).get("cuisine")
        if not value:
            continue
        values = []
        for v in re.split(r"[;,]", str(value)):
            v = re.sub(r"[_\s]+", " ", v).strip().lower()
            if v:
                values.append(v)
        out[key] = values
    return out


def evaluate_evidence(props: dict, spec: dict) -> dict | None:
    """
    Evidence that a place offers the requested item, or None.

    {"types": ["name", "tag", "category"], "strength": 1|2, "matched_text": str,
     "tag_key": str|None, "tag_value": str|None, "category": str|None}
    """
    raw = (props.get("datasource") or {}).get("raw") or {}
    categories = props.get("categories") or []
    names = [props.get("name") or "", raw.get("name:en") or ""]

    types = []
    matched_text = None
    tag_key = tag_value = matched_category = None

    regex = _term_regex(spec["name_terms"])
    if regex:
        for n in names:
            m = regex.search(n)
            if m:
                types.append("name")
                matched_text = m.group(0).strip()
                break

    tag_terms = {re.sub(r"[_\s]+", " ", t).strip().lower() for t in spec["tag_terms"]}
    tags = _tag_values(raw, props)
    for key, values in tags.items():
        hit = next((v for v in values if v in tag_terms), None)
        if hit:
            tag_key, tag_value = key, hit
            break
    if not tag_key and tag_terms:
        # Geoapify cuisine/shop subcategories, e.g. catering.restaurant.pizza
        for c in categories:
            last = c.split(".")[-1].replace("_", " ")
            if c.count(".") >= 2 and last in tag_terms:
                tag_key, tag_value = "category_tag", last
                break
    if tag_key:
        types.append("tag")

    for ec in spec["evidence_categories"]:
        hit = next((c for c in categories if c == ec or c.startswith(ec + ".")), None)
        if hit:
            matched_category = ec
            types.append("category")
            break

    if not types:
        return None

    if spec["category"] == "home_service":
        is_shop = any(c == _SHOP_CATEGORY_PREFIX or c.startswith(_SHOP_CATEGORY_PREFIX + ".") for c in categories)
        trade_tag = tag_key == "craft" or (tag_key == "shop" and tag_value in tag_terms)
        if is_shop and not trade_tag and "category" not in types:
            return None

    # Name and tag/category are independent signals; a tag and the category
    # derived from it are the same fact and count once.
    strength = 2 if "name" in types and ("tag" in types or "category" in types) else 1
    return {
        "types": types,
        "strength": strength,
        "matched_text": matched_text,
        "tag_key": tag_key,
        "tag_value": tag_value,
        "category": matched_category,
    }


def category_label_for(props: dict, spec: dict, evidence: dict) -> str:
    raw = (props.get("datasource") or {}).get("raw") or {}
    craft = _norm(str(raw.get("craft") or "")).replace("_", " ")
    if craft in CRAFT_LABELS:
        return CRAFT_LABELS[craft]
    categories = props.get("categories") or []
    if spec["category"] == "home_service" and spec.get("provider_label") and "category" not in evidence["types"]:
        return spec["provider_label"]
    for prefix, label in CATEGORY_LABELS:
        if any(c == prefix or c.startswith(prefix + ".") for c in categories):
            return label
    return spec.get("provider_label") or "Business"


def _article(word: str) -> str:
    return "an" if word[:1].lower() in "aeiou" else "a"


def match_reason_for(spec: dict, evidence: dict, category_label: str) -> str:
    noun = {
        "Restaurant": "restaurant", "Cafe": "cafe", "Fast food": "restaurant", "Food court": "food court",
        "Bakery": "bakery", "Ice cream shop": "shop",
    }.get(category_label, "business")
    types = evidence["types"]
    item_lc = spec["label"].lower() if spec["label"] != "BBQ" else "BBQ"

    if "name" in types:
        shown = (evidence.get("matched_text") or spec["label"]).strip()
        shown = shown[:1].upper() + shown[1:].lower() if shown.lower() != "bbq" else "BBQ"
        reason = f"{shown} is in the {noun}'s name"
        if "tag" in types and spec["category"] == "food":
            reason += f", and it is listed as serving {item_lc}"
        elif "tag" in types:
            reason += f", and it is listed as {_article(category_label)} {category_label.lower()}"
        return reason

    if "tag" in types:
        if evidence.get("tag_key") in ("cuisine", "category_tag") or spec["category"] == "food":
            return f"Listed as serving {item_lc}"
        label = CRAFT_LABELS.get(evidence.get("tag_value") or "", category_label)
        return f"Listed as {_article(label)} {label.lower()}"

    return f"Listed as {_article(category_label)} {category_label.lower()}"


# ─────────────────────────────────────────────────────────────
# Places search
# ─────────────────────────────────────────────────────────────

def _places_request(origin: tuple, radius: int, categories: list, limit: int,
                    name: str | None = None, timeout: int = PLACES_TIMEOUT_SECONDS) -> list:
    lat, lng = origin
    params = {
        "categories": ",".join(categories),
        "filter": f"circle:{lng},{lat},{radius}",
        "bias": f"proximity:{lng},{lat}",
        "limit": limit,
        "apiKey": _api_key(),
    }
    if name:
        params["name"] = name
    try:
        resp = requests.get(GEOAPIFY_PLACES_URL, params=params, timeout=timeout)
        resp.raise_for_status()
        return resp.json().get("features", []) or []
    except requests.RequestException as exc:
        raise MapsUnavailable(f"places_failed: {type(exc).__name__}") from exc
    except ValueError as exc:
        raise MapsUnavailable("places_bad_response") from exc


def _safe_name_search(origin: tuple, radius: int, spec: dict, notes: list) -> list:
    if not spec.get("name_query"):
        return []
    try:
        return _places_request(
            origin, radius, spec["query_categories"], NAME_SEARCH_LIMIT,
            name=spec["name_query"].strip(), timeout=NAME_SEARCH_TIMEOUT_SECONDS,
        )
    except MapsUnavailable as exc:
        notes.append(f"name search skipped at {radius} m ({exc})")
        return []


def _search_candidates(origin: tuple, spec: dict, service_type: str, notes: list) -> tuple:
    """
    Radius steps 3 -> 6 -> 10 -> 15 km, stopping at the first step with
    MIN_RESULTS evidence-backed places.

    To keep latency and API usage low this makes at most two rounds of calls:
    the smallest radius first; if that is not enough, one fetch at the largest
    radius (plus a name search in parallel) and the remaining steps are applied
    locally on straight-line distance. Returns (candidates, radius_used, checked).
    """
    candidates = {}

    def collect(features):
        for feat in features:
            props = feat.get("properties", {})
            key = props.get("place_id") or (props.get("name"), props.get("lat"), props.get("lon"))
            if key in candidates:
                continue
            evidence = evaluate_evidence(props, spec)
            if not evidence:
                continue
            p = _build_provider(feat, origin, spec, service_type, evidence)
            if p:
                candidates[key] = p

    first, last = SEARCH_RADII_METERS[0], SEARCH_RADII_METERS[-1]

    # Round 1: smallest radius. A failure here means search is unavailable.
    features = _places_request(origin, first, spec["query_categories"], GENERAL_FETCH_LIMIT)
    checked = len(features)
    collect(features)
    if len(features) >= GENERAL_FETCH_LIMIT:
        collect(_safe_name_search(origin, first, spec, notes))
    if len(candidates) >= MIN_RESULTS:
        return list(candidates.values()), first, checked

    # Round 2: largest radius, general fetch and name search concurrently.
    with ThreadPoolExecutor(max_workers=2) as pool:
        general_future = pool.submit(
            _places_request, origin, last, spec["query_categories"], GENERAL_FETCH_LIMIT
        )
        name_future = pool.submit(_safe_name_search, origin, last, spec, notes)
        try:
            general = general_future.result()
        except MapsUnavailable as exc:
            notes.append(f"stopped expanding at {first} m ({exc})")
            general = []
        named = name_future.result()

    if len(general) >= GENERAL_FETCH_LIMIT:
        notes.append(f"{last} m fetch truncated at {GENERAL_FETCH_LIMIT} places; name search fills the gap")
    checked = max(checked, len(general))
    collect(general)
    collect(named)

    providers = list(candidates.values())
    for radius in SEARCH_RADII_METERS[1:]:
        within = [p for p in providers if p["straight_line_km"] <= radius / 1000]
        if len(within) >= MIN_RESULTS or radius == last:
            return within, radius, checked
    return providers, last, checked


def _road_distances(origin: tuple, providers: list) -> bool:
    """Fill road distance/time in place via one Route Matrix call. Returns True on success."""
    if not providers:
        return True
    lat, lng = origin
    body = {
        "mode": "drive",
        "sources": [{"location": [lng, lat]}],
        "targets": [{"location": [p["lng"], p["lat"]]} for p in providers],
    }
    try:
        resp = requests.post(
            GEOAPIFY_ROUTEMATRIX_URL,
            params={"apiKey": _api_key()},
            json=body,
            timeout=ROUTE_TIMEOUT_SECONDS,
        )
        resp.raise_for_status()
        row = (resp.json().get("sources_to_targets") or [[]])[0]
    except (requests.RequestException, ValueError, IndexError, TypeError):
        return False

    for cell in row or []:
        if not cell:
            continue
        idx = cell.get("target_index")
        if idx is None or idx >= len(providers):
            continue
        dist, secs = cell.get("distance"), cell.get("time")
        if dist is None:
            continue
        p = providers[idx]
        p["distance_km"] = round(dist / 1000, 2)
        p["distance_type"] = "road"
        p["travel_time_min"] = max(1, round(secs / 60)) if secs is not None else None
    return True


def _build_provider(feature: dict, origin: tuple, spec: dict, service_type: str, evidence: dict) -> dict | None:
    props = feature.get("properties", {})
    name = props.get("name")
    lat, lng = props.get("lat"), props.get("lon")
    if not name or lat is None or lng is None:
        return None

    raw = (props.get("datasource") or {}).get("raw") or {}
    phone = (props.get("contact") or {}).get("phone") or raw.get("phone") or raw.get("contact:phone")
    straight_km = round(geodesic(origin, (lat, lng)).km, 2)
    label = category_label_for(props, spec, evidence)

    return {
        "name": name,
        "service_type": service_type,
        "address": props.get("address_line2") or props.get("formatted", ""),
        "lat": lat,
        "lng": lng,
        # OpenStreetMap has no ratings or reviews; never invent them.
        "rating": None,
        "rating_verified": False,
        "rating_estimated": False,
        "review_count": None,
        "distance_km": straight_km,
        "straight_line_km": straight_km,
        "distance_type": "straight_line",
        "travel_time_min": None,
        "source": "geoapify",
        "place_id": props.get("place_id"),
        "phone": str(phone) if phone else None,
        "opening_hours": props.get("opening_hours") or raw.get("opening_hours"),
        "osm_categories": props.get("categories", []),
        "category_label": label,
        "match_reason": match_reason_for(spec, evidence, label),
        "evidence": evidence,
        "name_matches_service": "name" in evidence["types"],
        "metrics_estimated": False,
    }


def _rank_key(p: dict):
    return (-p["evidence"]["strength"], p["distance_km"])


def find_nearby_providers(location: str | None, service_type: str, search_item: str | None = None,
                          category: str | None = None, city: str | None = None,
                          search_location: dict | None = None) -> dict:
    """
    Evidence-backed providers near a validated location.

    search_location: the reference point resolved once by the orchestrator; when
    given, no geocoding is done here.

    status: "providers_found" | "no_providers" | "location_unresolved" | "search_unavailable"
    """
    spec = get_item_spec(search_item, service_type, category)
    result = {
        "status": "no_providers",
        "source": "geoapify",
        "fallback_used": False,
        "fallback_reason": None,
        "origin": None,
        "resolved_location": None,
        "item_spec": {"key": spec["key"], "category": spec["category"], "label": spec["label"],
                      "plural": spec["plural"]},
        "search": {},
        "providers": [],
    }

    if not _api_key():
        result.update(status="search_unavailable", fallback_reason="Maps provider not configured")
        return result

    if search_location is not None:
        loc = search_location
    else:
        try:
            loc = resolve_location(location, city)
        except MapsUnavailable as exc:
            result.update(status="search_unavailable", fallback_reason=f"Geocoding unavailable ({exc})")
            return result

        if loc.get("status") != "resolved":
            result.update(status="location_unresolved", fallback_reason="Location could not be validated",
                          resolved_location=None)
            result["search"] = {"unmatched_parts": loc.get("unmatched_parts", []), "reason": loc.get("reason")}
            return result

    origin = (loc["lat"], loc["lng"])
    result["resolved_location"] = {
        "label": loc.get("label"),
        "precision": loc.get("precision"),
        "note": loc.get("note"),
        "lat": loc["lat"],
        "lng": loc["lng"],
        "matched_part": loc.get("matched_part"),
        "missing_parts": loc.get("missing_parts", []),
        "country_code": loc.get("country_code"),
    }
    result["origin"] = {"lat": origin[0], "lng": origin[1], "location": location}

    notes = []
    try:
        found, radius_used, checked = _search_candidates(origin, spec, service_type, notes)
    except MapsUnavailable as exc:
        result.update(status="search_unavailable", fallback_reason=f"Places search unavailable ({exc})")
        return result

    providers = sorted(found, key=lambda p: (-p["evidence"]["strength"], p["straight_line_km"]))
    providers = providers[:ROUTE_CANDIDATES]

    routed = _road_distances(origin, providers)
    if not routed:
        notes.append("route matrix failed; straight-line distances used")

    providers.sort(key=_rank_key)
    providers = providers[:MAX_PROVIDERS]

    result["search"] = {
        "radius_m": radius_used,
        "places_checked": checked,
        "evidence_matches": len(found),
        "routing": "road" if routed else "straight_line",
        "notes": notes,
    }
    result["providers"] = providers
    result["status"] = "providers_found" if providers else "no_providers"
    return result


# ─────────────────────────────────────────────────────────────
# Developer toggle only: simulate_maps_failure
# ─────────────────────────────────────────────────────────────

_NOT_GIVEN = object()


def load_mock_providers(service_type: str, location: str | None = None, origin=_NOT_GIVEN) -> list:
    """
    Invented sample providers for the simulate_maps_failure toggle. Never used in normal operation.

    origin: (lat, lng) reference point resolved by the orchestrator, or None when unknown
    (distances are then estimated). When not given, the location text is geocoded (older callers).
    """
    file_path = Path(__file__).resolve().parent.parent / "data" / "mock_providers.json"

    with open(file_path, "r", encoding="utf-8") as f:
        providers = json.load(f)

    service = (service_type or "").lower().strip()
    if not service:
        return []
    matched = [
        p for p in providers
        if service in p["service_type"].lower()
        or p["service_type"].lower() in service
        or service.split()[0] in p["service_type"].lower()
    ]

    if origin is _NOT_GIVEN:
        origin = _geocode(location) if location else None

    for p in matched:
        if origin and p.get("lat") is not None and p.get("lng") is not None:
            p["distance_km"] = round(geodesic(origin, (p["lat"], p["lng"])).km, 2)
            p["distance_estimated"] = False
        else:
            p["distance_km"] = DEFAULT_DISTANCE_KM
            p["distance_estimated"] = True
        p["source"] = "mock_fallback"
        p["distance_type"] = "straight_line"
        p["travel_time_min"] = None
        p["rating_verified"] = False
        p["category_label"] = p.get("service_type")
        p["match_reason"] = "Sample listing for testing, not a real business"
        p["evidence"] = {"types": ["mock"], "strength": 1}

    matched.sort(key=lambda p: p["distance_km"])
    return matched[:MAX_PROVIDERS]

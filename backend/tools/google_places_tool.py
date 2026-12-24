"""
Provider discovery on Google Places (Text Search, Places API New).

Flow:
1. resolve_location(): one Places Text Search for the user's place text, validated
   with the same rules as maps_tool (the place name must consist of words the user
   wrote; every word the user wrote must appear in the name or address). If the
   specific place is not found, fall back to a containing area the user named
   (precision "area" plus a note), else report it as unresolved.
2. search_places(): one Text Search for the requested item, biased to the origin.
3. Skip closed businesses and far-away results; road distance from the public
   OSRM server (no Google quota), straight-line distance when routing fails.
4. Relevance and the best match are decided by agents/recommendation_agent.py.

Budget: every Google request goes through a persistent daily counter
(GOOGLE_PLACES_DAILY_LIMIT, default 100). Location lookups are cached on disk
for 30 days and searches for 6 hours, so a normal search costs at most two
requests (location lookup + search) and usually one.
"""

import hashlib
import ipaddress
import json
import logging
import os
import re
import threading
import time
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timedelta, timezone
from html.parser import HTMLParser
from pathlib import Path
from urllib.parse import urljoin, urlsplit, urlunsplit
from zoneinfo import ZoneInfo

import requests
from dotenv import load_dotenv
from geopy.distance import geodesic

from tools.maps_tool import (
    _location_tokens,
    _pick_validated,
    get_item_spec,
    part_matches,
    split_location,
)

load_dotenv()

logger = logging.getLogger(__name__)

PLACES_TEXT_SEARCH_URL = "https://places.googleapis.com/v1/places:searchText"
OSRM_TABLE_URL = "https://router.project-osrm.org/table/v1/driving/"
HTTP_USER_AGENT = "ServisAI/1.0 (local service discovery backend)"

PLACES_TIMEOUT_SECONDS = 10
OSRM_TIMEOUT_SECONDS = 6
MENU_TIMEOUT_SECONDS = 4

SEARCH_RADIUS_METERS = 10000.0
SEARCH_RESULT_COUNT = 20
LOCATION_RESULT_COUNT = 10
# Location bias is not a restriction; results further than this are not useful.
MAX_RESULT_DISTANCE_KM = 20.0

LOCATION_CACHE_TTL_SECONDS = 30 * 24 * 3600
SEARCH_CACHE_TTL_SECONDS = 6 * 3600
MENU_CACHE_TTL_SECONDS = 24 * 3600
# Cached openNow values are only trusted this long; after that open_now is
# computed from the regular weekly hours.
OPEN_NOW_FRESH_SECONDS = 30 * 60

DEFAULT_DAILY_LIMIT = 100
# Google's per-day quotas reset at midnight Pacific Time.
DEFAULT_QUOTA_TIMEZONE = "America/Los_Angeles"
# Local time of a place comes from its utcOffsetMinutes. This zone is only used for
# Pakistani places from older cached results that carry no offset.
LOCAL_TIMEZONE = ZoneInfo("Asia/Karachi")
LOCAL_TIMEZONE_COUNTRY = "PK"

MAX_MENU_SITES = 5
MENU_MAX_BYTES = 1_500_000

CACHE_DIR = Path(__file__).resolve().parent.parent / ".cache"

# Location cache entries written before addressComponents was requested carry no
# country; they are looked up again once (one request per cached location).
LOCATION_CACHE_VERSION = 2

# addressComponents and utcOffsetMinutes are in the same Text Search SKU tiers as
# the fields already requested (Pro / Enterprise), so they add no cost tier.
LOCATION_FIELD_MASK = ",".join([
    "places.id", "places.displayName", "places.formattedAddress", "places.location",
    "places.types", "places.primaryType", "places.addressComponents",
])
SEARCH_FIELD_MASK = ",".join([
    "places.id", "places.displayName", "places.formattedAddress", "places.location",
    "places.types", "places.primaryType", "places.primaryTypeDisplayName",
    "places.rating", "places.userRatingCount",
    "places.nationalPhoneNumber", "places.internationalPhoneNumber",
    "places.websiteUri", "places.googleMapsUri",
    "places.currentOpeningHours.openNow", "places.regularOpeningHours",
    "places.businessStatus", "places.priceLevel", "places.priceRange", "places.editorialSummary",
    "places.delivery", "places.takeout", "places.dineIn", "places.reservable",
    "places.addressComponents", "places.utcOffsetMinutes",
])

SKIPPED_BUSINESS_STATUSES = {"CLOSED_PERMANENTLY", "CLOSED_TEMPORARILY"}

PRICE_LEVEL_LABELS = {
    "PRICE_LEVEL_FREE": "Free",
    "PRICE_LEVEL_INEXPENSIVE": "Inexpensive",
    "PRICE_LEVEL_MODERATE": "Moderate",
    "PRICE_LEVEL_EXPENSIVE": "Expensive",
    "PRICE_LEVEL_VERY_EXPENSIVE": "Very expensive",
}

# Google types that describe an area (used to prefer areas in the fallback).
_AREA_TYPES = {
    "sublocality": "suburb", "sublocality_level_1": "suburb", "sublocality_level_2": "suburb",
    "neighborhood": "neighbourhood", "locality": "city", "administrative_area_level_3": "county",
    "administrative_area_level_2": "county", "administrative_area_level_1": "state",
    "postal_code": "postcode", "political": "suburb",
}

# Text Search query per catalogue item (maps_tool.ITEM_SPECS keys). Anything
# not listed searches for the item the user named.
QUERY_TEXT = {
    "biryani": "biryani restaurant", "karahi": "karahi restaurant", "nihari": "nihari restaurant",
    "haleem": "haleem", "bbq": "bbq restaurant", "kebab": "kebab restaurant", "shawarma": "shawarma",
    "broast": "broast fried chicken", "chinese": "chinese restaurant", "pizza": "pizza",
    "burger": "burger", "ice_cream": "ice cream", "coffee": "coffee shop", "bakery": "bakery",
    "fast_food": "fast food", "food_court": "food court", "restaurant": "restaurant", "food": "restaurant",
    "plumber": "plumber", "electrician": "electrician", "ac_repair": "ac repair service",
    "carpenter": "carpenter", "painter": "house painter", "locksmith": "locksmith",
    "pest_control": "pest control", "cleaning": "cleaning service", "mechanic": "car mechanic",
    "laundry": "laundry", "tailor": "tailor", "pharmacy": "pharmacy", "grocery": "grocery store",
    "hardware": "hardware store", "electronics": "electronics store", "clothing": "clothing store",
    "hospital": "hospital", "clinic": "clinic", "salon": "salon", "gym": "gym",
    "dentist": "dentist", "veterinarian": "veterinarian", "physiotherapist": "physiotherapist",
    "lawyer": "lawyer", "tutor": "tutor", "car_wash": "car wash", "travel_agency": "travel agency",
    "photographer": "photographer", "real_estate": "real estate agency",
}

# Broad catalogue entries: when the user asked for something more specific that
# matched one of them ("skin doctor" -> clinic, "barber" -> salon), the search
# uses the user's own words instead of the broad term.
BROAD_QUERY_KEYS = {"clinic", "hospital", "salon"}
_QUERY_FILLER_WORDS = {"near", "me", "nearby", "the", "a", "an", "best", "good", "cheap", "please", "find", "need"}

_SOCIAL_HOSTS = ("facebook.com", "fb.com", "instagram.com", "tiktok.com", "twitter.com", "x.com",
                 "youtube.com", "wa.me", "whatsapp.com", "linkedin.com", "google.com", "goo.gl")


class PlacesUnavailable(Exception):
    """Search could not be performed (not configured, network or HTTP failure)."""

    def __init__(self, reason: str):
        super().__init__(reason)
        self.reason = reason


class DailyLimitReached(PlacesUnavailable):
    """The local daily request budget is used up."""


def _api_key() -> str | None:
    return os.getenv("GOOGLE_MAPS_API_KEY") or None


def is_configured() -> bool:
    return _api_key() is not None


# ─────────────────────────────────────────────────────────────
# Daily request counter and disk cache
# ─────────────────────────────────────────────────────────────

_lock = threading.RLock()


def _atomic_write_json(path: Path, data) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(path.suffix + f".{os.getpid()}.{threading.get_ident()}.tmp")
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump(data, f, ensure_ascii=False)
    os.replace(tmp, path)


def _read_json(path: Path):
    try:
        with open(path, "r", encoding="utf-8") as f:
            return json.load(f)
    except (OSError, ValueError):
        return None


def daily_limit() -> int:
    try:
        value = int(os.getenv("GOOGLE_PLACES_DAILY_LIMIT", DEFAULT_DAILY_LIMIT))
    except ValueError:
        return DEFAULT_DAILY_LIMIT
    return max(0, value)


def _quota_day() -> str:
    tz_name = os.getenv("GOOGLE_QUOTA_TIMEZONE") or DEFAULT_QUOTA_TIMEZONE
    try:
        tz = ZoneInfo(tz_name)
    except Exception:
        tz = ZoneInfo(DEFAULT_QUOTA_TIMEZONE)
    return datetime.now(tz).date().isoformat()


def _usage_path() -> Path:
    return CACHE_DIR / "google_usage.json"


def usage_today() -> int:
    with _lock:
        data = _read_json(_usage_path()) or {}
        try:
            return int(data.get(_quota_day(), 0))
        except (TypeError, ValueError):
            return 0


def consume_quota() -> bool:
    """Count one Google request. False (and nothing counted) when the daily limit is reached."""
    with _lock:
        path = _usage_path()
        data = _read_json(path)
        if not isinstance(data, dict):
            data = {}
        day = _quota_day()
        try:
            used = int(data.get(day, 0))
        except (TypeError, ValueError):
            used = 0
        if used >= daily_limit():
            return False
        data[day] = used + 1
        # Keep a short history only.
        for old in sorted(data)[:-14]:
            data.pop(old, None)
        _atomic_write_json(path, data)
        return True


def _cache_path(namespace: str, key: str) -> Path:
    digest = hashlib.sha256(key.encode("utf-8")).hexdigest()[:32]
    return CACHE_DIR / namespace / f"{digest}.json"


def cache_get(namespace: str, key: str, ttl_seconds: float):
    """(data, stored_at) for a fresh entry, else None."""
    with _lock:
        entry = _read_json(_cache_path(namespace, key))
    if not isinstance(entry, dict) or entry.get("key") != key:
        return None
    stored_at = entry.get("stored_at") or 0
    if time.time() - stored_at > ttl_seconds:
        return None
    return entry.get("data"), stored_at


def cache_set(namespace: str, key: str, data) -> None:
    with _lock:
        try:
            _atomic_write_json(_cache_path(namespace, key),
                               {"key": key, "stored_at": time.time(), "data": data})
        except OSError as exc:
            logger.warning("Cache write failed (%s)", type(exc).__name__)


# ─────────────────────────────────────────────────────────────
# Google Places Text Search
# ─────────────────────────────────────────────────────────────

def _text_search(body: dict, field_mask: str, stats: dict) -> list:
    key = _api_key()
    if not key:
        raise PlacesUnavailable("not_configured")
    if not consume_quota():
        raise DailyLimitReached("daily_limit")
    stats["google_requests"] = stats.get("google_requests", 0) + 1
    try:
        resp = requests.post(
            PLACES_TEXT_SEARCH_URL,
            json=body,
            headers={
                "X-Goog-Api-Key": key,
                "X-Goog-FieldMask": field_mask,
                "Content-Type": "application/json",
            },
            timeout=PLACES_TIMEOUT_SECONDS,
        )
    except requests.RequestException as exc:
        raise PlacesUnavailable(f"request_failed: {type(exc).__name__}") from exc

    if resp.status_code != 200:
        status = None
        try:
            status = (resp.json().get("error") or {}).get("status")
        except (ValueError, AttributeError):
            pass
        logger.warning("Places Text Search failed: HTTP %s %s", resp.status_code, status or "")
        raise PlacesUnavailable(f"http_{resp.status_code}{'_' + status if status else ''}")
    try:
        data = resp.json()
    except ValueError as exc:
        raise PlacesUnavailable("bad_response") from exc
    return data.get("places") or []


# ─────────────────────────────────────────────────────────────
# Location resolution
# ─────────────────────────────────────────────────────────────

def _location_cache_key(query: str, region_hint: str | None = None) -> str:
    # regionCode changes Google's results, so a lookup biased with a region hint is
    # cached separately; without a hint the key is unchanged (existing entries stay valid).
    key = " ".join(_location_tokens(query))
    if key and region_hint:
        key = f"{key}|region={region_hint.upper()}"
    return key


def address_parts(place: dict) -> dict:
    """{component type: (longText, shortText)} from Google addressComponents (first of each type)."""
    out = {}
    for comp in place.get("addressComponents") or []:
        if not isinstance(comp, dict):
            continue
        for t in comp.get("types") or []:
            out.setdefault(t, (comp.get("longText") or "", comp.get("shortText") or ""))
    return out


def country_code_of(place: dict) -> str | None:
    """ISO 3166-1 alpha-2 country of a Google place (addressComponents), or None."""
    short = (address_parts(place).get("country") or ("", ""))[1].strip().upper()
    return short if re.fullmatch(r"[A-Z]{2}", short) else None


def _to_candidate(place: dict, index: int) -> dict:
    """Google place in the shape maps_tool's validation helpers expect."""
    loc = place.get("location") or {}
    types = place.get("types") or []
    result_type = next((_AREA_TYPES[t] for t in types if t in _AREA_TYPES), "amenity")
    parts = address_parts(place)

    def long_text(*keys):
        return next((parts[k][0] for k in keys if parts.get(k) and parts[k][0]), None)

    return {
        "name": (place.get("displayName") or {}).get("text"),
        "formatted": place.get("formattedAddress") or "",
        "lat": loc.get("latitude"),
        "lon": loc.get("longitude"),
        "result_type": result_type,
        # Google already orders by relevance; keep that order.
        "rank": {"confidence": round(max(0.0, 1.0 - index * 0.05), 2)},
        "place_id": place.get("id"),
        "types": types,
        # Address components also count as the place's address in validation
        # (e.g. "Times Square" has "New York" only in its components).
        "suburb": long_text("sublocality_level_1", "sublocality"),
        "neighbourhood": long_text("neighborhood"),
        "city": long_text("locality", "postal_town"),
        "county": long_text("administrative_area_level_2"),
        "state": long_text("administrative_area_level_1"),
        "country_code": country_code_of(place),
        "country_name": long_text("country"),
    }


def _location_lookup(query: str, stats: dict, cached_only: bool = False, region_hint: str | None = None):
    """Validated-shape candidates for a place text, from cache or one Text Search."""
    key = _location_cache_key(query, region_hint)
    if not key:
        return []
    hit = cache_get("location", key, LOCATION_CACHE_TTL_SECONDS)
    if hit is not None and (hit[0] or {}).get("version") != LOCATION_CACHE_VERSION:
        hit = None  # written before country data was requested
    if hit is not None:
        stats.setdefault("cache_hits", []).append(f"location:{key}")
        places = (hit[0] or {}).get("places") or []
    elif cached_only:
        return None
    else:
        # regionCode only from the device's region hint (a bias, not a filter);
        # never a fixed country.
        body = {"textQuery": query, "maxResultCount": LOCATION_RESULT_COUNT, "languageCode": "en"}
        if region_hint:
            body["regionCode"] = region_hint
        places = _text_search(body, LOCATION_FIELD_MASK, stats)
        cache_set("location", key, {"query": query, "region_hint": region_hint, "places": places,
                                    "version": LOCATION_CACHE_VERSION})
    out = []
    for i, p in enumerate(places):
        cand = _to_candidate(p, i)
        if cand["name"] and cand["lat"] is not None and cand["lon"] is not None:
            out.append(cand)
    return out


def _label(cand: dict) -> str:
    name = cand.get("name") or ""
    segments = [s.strip() for s in (cand.get("formatted") or "").split(",")]
    first = set(_location_tokens(segments[0])) if segments else set()
    if not name or not set(_location_tokens(name)) <= first:
        segments = [name] + segments
    cleaned = []
    country = (cand.get("country_name") or "").lower()
    for s in segments:
        s = re.sub(r"\s*\b\d{5}\b", "", s).strip()
        # The country name adds nothing to a short label.
        if not s or s.lower() in (country, "pakistan") or re.fullmatch(r"[A-Z]{2,3}", s):
            continue
        if any(_location_tokens(s) == _location_tokens(c) for c in cleaned):
            continue
        cleaned.append(s)
    return ", ".join(cleaned[:3])


def _resolved(cand: dict, precision: str, note: str | None, matched_part: str, query: str,
              label: str | None = None) -> dict:
    return {
        "status": "resolved",
        "lat": cand.get("lat"),
        "lng": cand.get("lon"),
        "label": label or _label(cand),
        "precision": precision,
        "note": note,
        "matched_part": matched_part,
        "query": query,
        "result_type": cand.get("result_type"),
        "confidence": (cand.get("rank") or {}).get("confidence"),
        "place_id": cand.get("place_id"),
        "country_code": cand.get("country_code"),
    }


def _area_note(missing: list, part: str) -> str | None:
    if not missing:
        return None
    return f"We couldn't find {', '.join(missing)}, so results are around {part}."


# Validated candidates further apart than this are different places (a search
# around one returns nothing near the other; results are cut at 20 km).
AMBIGUITY_DISTANCE_KM = 30.0
MAX_AMBIGUITY_OPTIONS = 3


def _option_label(cand: dict, with_country: bool) -> str:
    label = _label(cand) or cand.get("name") or ""
    country = cand.get("country_name")
    return f"{label}, {country}" if with_country and country and country.lower() not in label.lower() else label


def _disambiguate(top: dict, validated: list, region_hint: str | None):
    """
    (candidate, None) when the validated candidates name one place, else
    (None, options). Candidates within AMBIGUITY_DISTANCE_KM of each other are the
    same place. The region hint only breaks a tie (one group in that country); it
    never removes the only match.
    """
    groups = []
    for cand in [top] + [c for c in validated if c is not top]:
        point = (cand["lat"], cand["lon"])
        for g in groups:
            if geodesic((g[0]["lat"], g[0]["lon"]), point).km <= AMBIGUITY_DISTANCE_KM:
                g.append(cand)
                break
        else:
            groups.append([cand])
    if len(groups) == 1:
        return top, None
    if region_hint:
        in_region = [g for g in groups if g[0].get("country_code") == region_hint]
        if len(in_region) == 1:
            return in_region[0][0], None
    countries = {g[0].get("country_code") for g in groups}
    options = [{"label": _option_label(g[0], len(countries) > 1), "country_code": g[0].get("country_code")}
               for g in groups[:MAX_AMBIGUITY_OPTIONS]]
    return None, options


def resolve_location(location: str, city: str | None = None, stats: dict | None = None,
                     region_hint: str | None = None) -> dict:
    """
    Resolve and validate the user's place text with at most one Google request.

    region_hint: ISO alpha-2 from the device; sent as regionCode (bias only) and used to
    choose between equally valid places in different countries. Never a filter.

    Returns {"status": "resolved", lat, lng, label, precision ("exact"|"area"), note, ...},
    {"status": "ambiguous", "options": [{label, country_code}], ...} when the text names
    places in different cities or countries, or {"status": "unresolved", "unmatched_parts": [...]};
    raises PlacesUnavailable.
    """
    stats = stats if stats is not None else {}
    region_hint = region_hint.upper() if isinstance(region_hint, str) and region_hint else None
    parts = split_location(location)
    if not parts:
        return {"status": "unresolved", "unmatched_parts": [], "reason": "empty_location"}

    # The intent step only keeps a city the user stated or that is unambiguous.
    use_city = city if city and not any(part_matches(city, p) for p in parts) else None

    def with_city(text: str) -> str:
        return f"{text}, {use_city}" if use_city else text

    full_query = with_city(", ".join(parts))
    candidates = _location_lookup(full_query, stats, region_hint=region_hint)

    # 1. The whole text: the most specific place the user gave.
    cand, matched_part = _pick_validated(candidates, parts, use_city)
    if cand:
        validated = [c for c in candidates if _pick_validated([c], parts, use_city)[0] is not None]
        chosen, options = _disambiguate(cand, validated, region_hint)
        if chosen is None:
            return {"status": "ambiguous", "options": options, "unmatched_parts": [],
                    "reason": "multiple_places", "query": full_query}
        if chosen is not cand:
            cand, matched_part = chosen, _pick_validated([chosen], parts, use_city)[1]
        return _resolved(cand, "exact", None, matched_part, full_query)

    if len(parts) == 1:
        return {"status": "unresolved", "unmatched_parts": parts, "reason": "no_validated_match"}

    # 2. Fall back to a containing area the user named, without another request:
    #    a) an area result among the candidates, b) a cached lookup of that part,
    #    c) a candidate whose address lies in that part.
    found = []
    for part in parts:
        c, _ = _pick_validated(candidates, [part], use_city)
        if c:
            found.append((part, c, full_query))
            continue
        cached = _location_lookup(with_city(part), stats, cached_only=True, region_hint=region_hint)
        if cached:
            c, _ = _pick_validated(cached, [part], use_city)
            if c:
                found.append((part, c, with_city(part)))

    if found:
        found.sort(key=lambda f: (f[1].get("result_type") == "amenity",
                                  -((f[1].get("rank") or {}).get("confidence") or 0)))
        part, c, query = found[0]
        missing = [p for p in parts if p != part]
        res = _resolved(c, "area", _area_note(missing, part), part, query)
        res["missing_parts"] = missing
        return res

    for part in parts:
        inside = [c for c in candidates
                  if part_matches(part, f"{c.get('name')}, {c.get('formatted')}")
                  and (not use_city or part_matches(use_city, c.get("formatted") or ""))]
        if inside:
            missing = [p for p in parts if p != part]
            res = _resolved(inside[0], "area", _area_note(missing, part), part, full_query,
                            label=with_city(part))
            res["missing_parts"] = missing
            res["area_point"] = "address_in_area"
            return res

    return {"status": "unresolved", "unmatched_parts": parts, "reason": "no_validated_match"}


# ─────────────────────────────────────────────────────────────
# Place search
# ─────────────────────────────────────────────────────────────

def _specific_query(search_item: str | None, service_type: str | None, broad_text: str) -> str | None:
    """The user's own term when it says more than the broad catalogue query, else None."""
    raw = search_item or service_type
    words = [w for w in re.findall(r"[a-z0-9&']+", (raw or "").lower()) if w not in _QUERY_FILLER_WORDS]
    text = " ".join(words)
    if text and text != broad_text:
        return text[:80]
    return None


def query_text_for(spec: dict, search_item: str | None, service_type: str | None) -> str:
    text = QUERY_TEXT.get(spec.get("key"))
    if text and spec.get("key") in BROAD_QUERY_KEYS:
        return _specific_query(search_item, service_type, text) or text
    if text:
        return text
    return (search_item or service_type or spec.get("label") or "").strip().lower()


def _search_cache_key(text_query: str, origin: tuple) -> str:
    q = re.sub(r"\s+", " ", text_query.lower()).strip()
    return f"{q}|{origin[0]:.3f}|{origin[1]:.3f}"


def search_places(text_query: str, origin: tuple, stats: dict, region_code: str | None = None) -> tuple:
    """(raw places, fetched_at) from cache or one Text Search biased to the origin."""
    key = _search_cache_key(text_query, origin)
    hit = cache_get("search", key, SEARCH_CACHE_TTL_SECONDS)
    if hit is not None:
        stats.setdefault("cache_hits", []).append(f"search:{key}")
        return (hit[0] or {}).get("places") or [], hit[1]
    body = {
        "textQuery": text_query,
        "maxResultCount": SEARCH_RESULT_COUNT,
        "languageCode": "en",
        "locationBias": {"circle": {
            "center": {"latitude": origin[0], "longitude": origin[1]},
            "radius": SEARCH_RADIUS_METERS,
        }},
    }
    # regionCode (a bias and formatting hint, not a filter) follows the country of the
    # search location, else the device's region hint; omitted when both are unknown.
    if region_code:
        body["regionCode"] = region_code
    places = _text_search(body, SEARCH_FIELD_MASK, stats)
    # The origin can be the user's GPS point: store it no more precisely than the key (~100 m).
    cache_set("search", key, {"query": text_query, "origin": [round(origin[0], 3), round(origin[1], 3)],
                              "places": places})
    return places, time.time()


# ─────────────────────────────────────────────────────────────
# Place details
# ─────────────────────────────────────────────────────────────

def _clean_text(text):
    if not isinstance(text, str):
        return None
    text = re.sub(r"[\u202f\u2009\u00a0]", " ", text).strip()
    return text or None


def _open_from_periods(periods: list, now: datetime):
    if not periods:
        return None
    if len(periods) == 1 and not periods[0].get("close"):
        return True  # open 24 hours
    week = 7 * 1440
    current = ((now.weekday() + 1) % 7) * 1440 + now.hour * 60 + now.minute  # Google: 0 = Sunday
    for p in periods:
        o, c = p.get("open"), p.get("close")
        if not o or not c:
            continue
        try:
            start = int(o.get("day", 0)) * 1440 + int(o.get("hour", 0)) * 60 + int(o.get("minute", 0))
            end = int(c.get("day", 0)) * 1440 + int(c.get("hour", 0)) * 60 + int(c.get("minute", 0))
        except (TypeError, ValueError):
            return None
        if end <= start:
            end += week
        if start <= current < end or start <= current + week < end:
            return True
    return False


def _hours_today(descriptions: list, now: datetime | None):
    if not descriptions or now is None:
        return None
    day = now.strftime("%A")
    for line in descriptions:
        if isinstance(line, str) and line.startswith(day):
            return _clean_text(line)
    idx = now.weekday()  # weekdayDescriptions start on Monday
    return _clean_text(descriptions[idx]) if idx < len(descriptions) else None


def _format_money(money: dict):
    if not isinstance(money, dict):
        return None, None
    units = money.get("units")
    try:
        amount = int(units)
    except (TypeError, ValueError):
        return None, money.get("currencyCode")
    return f"{amount:,}", money.get("currencyCode")


def _price_range(pr: dict):
    if not isinstance(pr, dict):
        return None
    start, cur1 = _format_money(pr.get("startPrice"))
    end, cur2 = _format_money(pr.get("endPrice"))
    currency = cur1 or cur2
    if currency == "PKR":
        symbol = "Rs "
    elif currency:
        symbol = f"{currency} "
    else:
        symbol = ""  # never assume a currency
    if start and end:
        return f"{symbol}{start}-{end}"
    if start:
        return f"{symbol}{start}+"
    if end:
        return f"Up to {symbol}{end}"
    return None


def _services(place: dict) -> list:
    out = []
    if place.get("dineIn"):
        out.append("Dine-in")
    if place.get("takeout"):
        out.append("Takeaway")
    if place.get("delivery"):
        out.append("Delivery")
    if place.get("reservable"):
        out.append("Reservations")
    return out


def _pretty_type(t: str | None):
    return t.replace("_", " ").capitalize() if t else None


def _place_now(place: dict, country_code: str | None):
    """Current local time at the place, or None when its time zone is unknown."""
    offset = place.get("utcOffsetMinutes")
    if isinstance(offset, (int, float)) and not isinstance(offset, bool) and abs(offset) <= 14 * 60:
        return datetime.now(timezone(timedelta(minutes=int(offset))))
    if country_code == LOCAL_TIMEZONE_COUNTRY:
        return datetime.now(LOCAL_TIMEZONE)
    return None


def build_provider(place: dict, origin: tuple, service_type: str, fetched_at: float,
                   now: datetime | None = None, country_code: str | None = None) -> dict | None:
    """
    country_code: country of the resolved search location; used only when the place
    itself has no country or time-zone data (older cached results).
    """
    name = (place.get("displayName") or {}).get("text")
    loc = place.get("location") or {}
    lat, lng = loc.get("latitude"), loc.get("longitude")
    if not name or lat is None or lng is None or not place.get("id"):
        return None

    place_country = country_code_of(place)
    now = now or _place_now(place, place_country or country_code)
    regular = place.get("regularOpeningHours") or {}
    current = place.get("currentOpeningHours") or {}
    open_now = None
    if time.time() - fetched_at <= OPEN_NOW_FRESH_SECONDS and isinstance(current.get("openNow"), bool):
        open_now = current["openNow"]
    elif now is not None:
        open_now = _open_from_periods(regular.get("periods") or [], now)
    descriptions = [_clean_text(d) for d in regular.get("weekdayDescriptions") or [] if _clean_text(d)]

    rating = place.get("rating")
    count = place.get("userRatingCount")
    straight_km = round(geodesic(origin, (lat, lng)).km, 2)
    primary_label = (place.get("primaryTypeDisplayName") or {}).get("text") or _pretty_type(place.get("primaryType"))

    return {
        "name": name,
        "service_type": service_type,
        "address": place.get("formattedAddress") or "",
        "lat": lat,
        "lng": lng,
        "rating": float(rating) if isinstance(rating, (int, float)) else None,
        "rating_verified": isinstance(rating, (int, float)),
        "rating_estimated": False,
        "rating_count": int(count) if isinstance(count, int) else None,
        "review_count": int(count) if isinstance(count, int) else None,
        "rating_source": "google" if isinstance(rating, (int, float)) else None,
        "distance_km": straight_km,
        "straight_line_km": straight_km,
        "distance_type": "straight_line",
        "travel_time_min": None,
        "source": "google_places",
        "place_id": place["id"],
        "phone": place.get("nationalPhoneNumber") or None,
        "phone_international": place.get("internationalPhoneNumber") or None,
        "website": place.get("websiteUri") or None,
        "maps_url": place.get("googleMapsUri") or None,
        "menu_url": None,
        "open_now": open_now,
        "hours_today": _hours_today(descriptions, now),
        "opening_hours": descriptions or None,
        "price_level": PRICE_LEVEL_LABELS.get(place.get("priceLevel")),
        "price_range": _price_range(place.get("priceRange")),
        "services": _services(place),
        "summary": _clean_text((place.get("editorialSummary") or {}).get("text")),
        "primary_type": place.get("primaryType"),
        "types": place.get("types") or [],
        "category_label": primary_label or "Business",
        "match_reason": None,
        "evidence": {"types": ["search_result"], "strength": 1},
        "business_status": place.get("businessStatus"),
        # Country of the place itself (addressComponents); None for older cached results.
        "country_code": place_country,
        "metrics_estimated": False,
    }


# ─────────────────────────────────────────────────────────────
# Road distance (public OSRM server, no Google quota)
# ─────────────────────────────────────────────────────────────

def road_distances(origin: tuple, providers: list) -> bool:
    """Fill road distance/time in place with one OSRM table call. True on success."""
    if not providers:
        return True
    coords = [f"{origin[1]:.6f},{origin[0]:.6f}"] + [f"{p['lng']:.6f},{p['lat']:.6f}" for p in providers]
    url = OSRM_TABLE_URL + ";".join(coords)
    try:
        resp = requests.get(
            url,
            params={"sources": "0", "annotations": "distance,duration"},
            headers={"User-Agent": HTTP_USER_AGENT},
            timeout=OSRM_TIMEOUT_SECONDS,
        )
        resp.raise_for_status()
        data = resp.json()
        if data.get("code") != "Ok":
            return False
        distances = (data.get("distances") or [[]])[0]
        durations = (data.get("durations") or [[]])[0]
    except (requests.RequestException, ValueError, IndexError, TypeError, AttributeError):
        return False

    any_filled = False
    for i, p in enumerate(providers, start=1):
        dist = distances[i] if i < len(distances) else None
        secs = durations[i] if i < len(durations) else None
        if dist is None:
            continue
        # Snapping both points to the same road can report less than the straight line.
        p["distance_km"] = round(max(dist / 1000, p.get("straight_line_km") or 0), 2)
        p["distance_type"] = "road"
        p["travel_time_min"] = max(1, round(secs / 60)) if secs is not None else None
        any_filled = True
    return any_filled


# ─────────────────────────────────────────────────────────────
# Menu links (restaurant homepages, no Google quota)
# ─────────────────────────────────────────────────────────────

class _AnchorParser(HTMLParser):
    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.anchors = []
        self._current = None

    def handle_starttag(self, tag, attrs):
        if tag != "a":
            return
        a = dict(attrs)
        self._current = {"href": a.get("href"),
                         "text": [a.get("title") or "", a.get("aria-label") or ""]}

    def handle_data(self, data):
        if self._current is not None:
            self._current["text"].append(data)

    def handle_endtag(self, tag):
        if tag == "a" and self._current is not None:
            if len(self.anchors) < 3000:
                self.anchors.append(self._current)
            self._current = None


_MENU_WORD = re.compile(r"(?<![a-z])menus?(?![a-z])", re.IGNORECASE)
_MENU_EXACT_TEXT = {"menu", "our menu", "view menu", "food menu", "full menu", "see menu",
                    "download menu", "the menu", "menu card", "menus"}


def _strip_fragment(url: str) -> str:
    s = urlsplit(url)
    return urlunsplit((s.scheme, s.netloc.lower(), s.path.rstrip("/") or "/", s.query, ""))


def extract_menu_url(html: str, base_url: str) -> str | None:
    """Absolute URL of a link whose text or address says "menu", or None."""
    parser = _AnchorParser()
    try:
        parser.feed(html)
        parser.close()
    except Exception:
        pass
    base_page = _strip_fragment(base_url)
    best, best_score = None, 0
    for a in parser.anchors:
        href = (a.get("href") or "").strip()
        if not href or href.startswith(("#", "javascript:", "mailto:", "tel:", "whatsapp:", "sms:")):
            continue
        absolute = urljoin(base_url, href)
        parts = urlsplit(absolute)
        if parts.scheme not in ("http", "https") or not parts.netloc:
            continue
        if _strip_fragment(absolute) == base_page:
            continue  # same page (often the navigation "menu" toggle)
        text = re.sub(r"\s+", " ", " ".join(a["text"])).strip().lower()
        path = (parts.path + ("?" + parts.query if parts.query else "")).lower()
        score = 0
        if "menu" in path:
            score += 2
        if _MENU_WORD.search(text):
            score += 2
            if text in _MENU_EXACT_TEXT:
                score += 1
        if score >= 2 and path.endswith(".pdf"):
            score += 1
        if score > best_score:
            best, best_score = urlunsplit((parts.scheme, parts.netloc, parts.path, parts.query, "")), score
    return best


def _safe_public_url(url: str) -> bool:
    try:
        parts = urlsplit(url)
    except ValueError:
        return False
    host = (parts.hostname or "").lower()
    if parts.scheme not in ("http", "https") or not host or host == "localhost":
        return False
    try:
        ip = ipaddress.ip_address(host)
        if not ip.is_global:
            return False
    except ValueError:
        pass
    return not any(host == h or host.endswith("." + h) for h in _SOCIAL_HOSTS)


def _fetch_menu_url(website: str):
    hit = cache_get("menu", website, MENU_CACHE_TTL_SECONDS)
    if hit is not None:
        return (hit[0] or {}).get("menu_url")
    deadline = time.time() + MENU_TIMEOUT_SECONDS
    try:
        with requests.get(website, timeout=MENU_TIMEOUT_SECONDS, stream=True, allow_redirects=True,
                          headers={"User-Agent": HTTP_USER_AGENT, "Accept": "text/html"}) as resp:
            if resp.status_code != 200:
                return None
            if "html" not in (resp.headers.get("Content-Type") or "").lower():
                return None
            if not _safe_public_url(resp.url):
                return None
            chunks, size = [], 0
            for chunk in resp.iter_content(chunk_size=16384):
                chunks.append(chunk)
                size += len(chunk)
                if size >= MENU_MAX_BYTES or time.time() > deadline:
                    break
            html = b"".join(chunks).decode(resp.encoding or "utf-8", errors="ignore")
            final_url = resp.url
    except (requests.RequestException, LookupError):
        return None
    menu = extract_menu_url(html, final_url)
    cache_set("menu", website, {"menu_url": menu})
    return menu


def add_menu_links(providers: list) -> dict:
    """Set menu_url on up to MAX_MENU_SITES providers with a website (in parallel)."""
    targets = [p for p in providers if p.get("website") and _safe_public_url(p["website"])][:MAX_MENU_SITES]
    for p in providers:
        p.setdefault("menu_url", None)
    if not targets:
        return {"sites_checked": 0, "menus_found": 0}
    with ThreadPoolExecutor(max_workers=len(targets)) as pool:
        results = list(pool.map(lambda p: _fetch_menu_url(p["website"]), targets))
    for p, menu in zip(targets, results):
        p["menu_url"] = menu
    return {"sites_checked": len(targets), "menus_found": sum(1 for m in results if m)}


# ─────────────────────────────────────────────────────────────
# Discovery entry point
# ─────────────────────────────────────────────────────────────

def find_places(location: str | None, service_type: str, search_item: str | None = None,
                category: str | None = None, city: str | None = None,
                search_location: dict | None = None, region_hint: str | None = None) -> dict:
    """
    Candidate places near a validated location (relevance is judged later).

    search_location: the reference point resolved once by the orchestrator
    ({lat, lng, label, precision, country_code, ...}). When given, no location lookup
    is made here. Without it the place text is resolved (older callers and tests).
    region_hint: device region, used as regionCode only when the country is unknown.

    status: "providers_found" | "no_providers" | "location_unresolved" | "search_unavailable"
    """
    spec = get_item_spec(search_item, service_type, category)
    stats = {"google_requests": 0, "cache_hits": []}
    result = {
        "status": "no_providers",
        "source": "google_places",
        "fallback_used": False,
        "fallback_reason": None,
        "unavailable_reason": None,
        "origin": None,
        "resolved_location": None,
        "item_spec": {"key": spec["key"], "category": spec["category"], "label": spec["label"],
                      "plural": spec["plural"]},
        "search": {"stats": stats},
        "providers": [],
    }

    if not is_configured():
        result.update(status="search_unavailable", fallback_reason="Places search not configured",
                      unavailable_reason="not_configured")
        return result

    if search_location is not None:
        loc = search_location
    else:
        try:
            loc = resolve_location(location, city, stats, region_hint=region_hint)
        except PlacesUnavailable as exc:
            result.update(status="search_unavailable", fallback_reason=f"Location lookup unavailable ({exc.reason})",
                          unavailable_reason=exc.reason)
            return result

        if loc.get("status") != "resolved":
            result.update(status="location_unresolved", fallback_reason="Location could not be validated")
            result["search"].update(unmatched_parts=loc.get("unmatched_parts", []), reason=loc.get("reason"))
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
        "query": loc.get("query"),
        "place_id": loc.get("place_id"),
        # ISO 3166-1 alpha-2 from Google addressComponents; None when unknown.
        "country_code": loc.get("country_code"),
    }
    result["origin"] = {"lat": origin[0], "lng": origin[1], "location": location}
    country_code = loc.get("country_code")

    text_query = query_text_for(spec, search_item, service_type)
    try:
        places, fetched_at = search_places(text_query, origin, stats,
                                           region_code=country_code or region_hint)
    except PlacesUnavailable as exc:
        result.update(status="search_unavailable", fallback_reason=f"Places search unavailable ({exc.reason})",
                      unavailable_reason=exc.reason)
        return result

    skipped_closed, skipped_far, providers = [], [], []
    seen = set()
    for place in places:
        if place.get("id") in seen:
            continue
        seen.add(place.get("id"))
        name = (place.get("displayName") or {}).get("text")
        if place.get("businessStatus") in SKIPPED_BUSINESS_STATUSES:
            skipped_closed.append(name)
            continue
        p = build_provider(place, origin, service_type, fetched_at, country_code=country_code)
        if not p:
            continue
        if p["straight_line_km"] > MAX_RESULT_DISTANCE_KM:
            skipped_far.append(name)
            continue
        providers.append(p)

    routed = road_distances(origin, providers)

    result["search"].update(
        text_query=text_query,
        radius_m=int(SEARCH_RADIUS_METERS),
        places_returned=len(places),
        skipped_closed=skipped_closed,
        skipped_far=skipped_far,
        routing="road" if routed else "straight_line",
    )
    result["providers"] = providers
    result["status"] = "providers_found" if providers else "no_providers"
    return result

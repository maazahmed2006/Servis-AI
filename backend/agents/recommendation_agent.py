"""
Recommendation Agent: relevance check and best match for Google Places candidates.

1. Deterministic safety net: places whose Google type is clearly wrong for the
   item (e.g. a school for "gym") are removed before the model sees them.
2. The LLM (Groq first, Gemini fallback, same pattern as services/intent_runner.py)
   keeps only places that clearly offer the item. The best match and the order are
   decided in code by one balanced score (services/ranking.py); the model is told the
   code's rank and its best_match_reason is used only when it names that same place.
3. The output is validated in code (ids must exist, the reason may only cite
   numbers that are in the facts). On failure a deterministic filter is used instead.

Places whose Google type is the item itself (e.g. ice_cream_shop for ice cream)
are always kept, even if the model drops them.
"""

import json
import logging
import os
import re
import time

from agents.prompts import SERVIS_AI_SYSTEM_PROMPT
from services import ranking
from services.intent_runner import GROQ_MODEL, _clean_json, generate_with_gemini, groq_chat
from tools.maps_tool import _term_regex, get_item_spec

logger = logging.getLogger(__name__)

LLM_TIMEOUT_SECONDS = 12
MAX_RESULTS = 10

# Bayesian rating: prior mean and weight (in reviews). Configured in services/ranking.py
# (RANK_RATING_PRIOR, RANK_RATING_PRIOR_WEIGHT); kept here for existing imports.
RATING_PRIOR = ranking.CONFIG.rating_prior
RATING_PRIOR_WEIGHT = ranking.CONFIG.rating_prior_weight

EDUCATION_TYPES = {"school", "primary_school", "secondary_school", "university", "preschool",
                   "school_district", "educational_institution"}

_FOOD_EXTRA = {"restaurant", "meal_takeaway", "meal_delivery", "food_court", "fast_food_restaurant",
               "cafe", "diner", "food", "bar_and_grill", "deli", "buffet_restaurant"}


def _is_food_type(t: str) -> bool:
    return t in _FOOD_EXTRA or t.endswith("_restaurant")


# strong: the type is the item itself (always relevant)
# allow:  compatible types; the place still needs evidence (model or name/summary)
# food:   any restaurant-like type is compatible
TYPE_RULES = {
    "gym": {"strong": {"gym", "fitness_center"}, "allow": {"sports_club", "sports_complex", "yoga_studio"}},
    "ice_cream": {"strong": {"ice_cream_shop"}, "allow": {"dessert_shop", "dessert_restaurant", "cafe",
                                                          "confectionery", "juice_shop"}},
    "pharmacy": {"strong": {"pharmacy", "drugstore"}, "allow": set()},
    "electrician": {"strong": {"electrician"}, "allow": set()},
    "plumber": {"strong": {"plumber"}, "allow": set()},
    "painter": {"strong": {"painter"}, "allow": {"general_contractor"}},
    "locksmith": {"strong": {"locksmith"}, "allow": set()},
    "mechanic": {"strong": {"car_repair"}, "allow": {"car_dealer", "auto_parts_store", "car_wash"}},
    "laundry": {"strong": {"laundry"}, "allow": set()},
    "salon": {"strong": {"hair_salon", "beauty_salon", "barber_shop", "hair_care", "nail_salon"},
              "allow": {"spa", "beauty_salon"}},
    "hospital": {"strong": {"hospital", "general_hospital"}, "allow": {"medical_clinic", "doctor"}},
    "clinic": {"strong": {"doctor", "medical_clinic"},
               "allow": {"hospital", "physiotherapist", "medical_lab", "dentist", "dental_clinic"}},
    "dentist": {"strong": {"dentist", "dental_clinic"}, "allow": {"hospital", "medical_clinic", "doctor"}},
    "veterinarian": {"strong": {"veterinary_care"}, "allow": {"pet_store"}},
    "physiotherapist": {"strong": {"physiotherapist"}, "allow": {"hospital", "medical_clinic", "doctor"}},
    "lawyer": {"strong": {"lawyer"}, "allow": set()},
    "travel_agency": {"strong": {"travel_agency"}, "allow": set()},
    "car_wash": {"strong": {"car_wash"}, "allow": {"car_repair", "gas_station"}},
    "real_estate": {"strong": {"real_estate_agency"}, "allow": set()},
    # No dedicated Google type is relied on: the name or description is the evidence.
    "tutor": {"strong": set(), "allow": {"school", "primary_school", "secondary_school"}, "name_evidence": True},
    "photographer": {"strong": set(), "allow": set(), "name_evidence": True},
    "grocery": {"strong": {"grocery_store", "supermarket", "convenience_store"},
                "allow": {"market", "food_store", "store", "department_store"}},
    "hardware": {"strong": {"hardware_store", "home_improvement_store"}, "allow": {"store"}},
    "electronics": {"strong": {"electronics_store", "cell_phone_store"}, "allow": {"store"}},
    "clothing": {"strong": {"clothing_store"}, "allow": {"store", "shoe_store", "department_store"}},
    "bakery": {"strong": {"bakery"}, "allow": {"dessert_shop", "confectionery", "cafe"}},
    "coffee": {"strong": {"coffee_shop", "cafe"}, "allow": {"bakery", "tea_house"}, "food": True},
    "pizza": {"strong": {"pizza_restaurant"}, "allow": set(), "food": True},
    "burger": {"strong": {"hamburger_restaurant"}, "allow": set(), "food": True},
    "chinese": {"strong": {"chinese_restaurant"}, "allow": set(), "food": True},
    "bbq": {"strong": {"barbecue_restaurant"}, "allow": set(), "food": True},
    "fast_food": {"strong": {"fast_food_restaurant"}, "allow": set(), "food": True},
    "food_court": {"strong": {"food_court"}, "allow": set(), "food": True},
    "restaurant": {"strong": {"restaurant"}, "allow": set(), "food": True, "food_strong": True},
    "food": {"strong": set(), "allow": set(), "food": True, "food_strong": True},
    # Dishes: any restaurant is compatible, the dish itself needs evidence.
    "biryani": {"strong": set(), "allow": set(), "food": True},
    "karahi": {"strong": set(), "allow": set(), "food": True},
    "nihari": {"strong": set(), "allow": set(), "food": True},
    "haleem": {"strong": set(), "allow": set(), "food": True},
    "kebab": {"strong": set(), "allow": set(), "food": True},
    "shawarma": {"strong": set(), "allow": set(), "food": True},
    "broast": {"strong": set(), "allow": set(), "food": True},
}

# Service items whose results must not be another kind of business: a place whose
# primary type is the defining (strong) type of another catalogue entry, e.g. a
# travel_agency for "dentist", is rejected even when the item word is in its name
# ("Dental Visa Services"). Food and retail items are left out because eateries and
# shops often overlap (a bakery that sells ice cream).
STRICT_CATEGORY_KEYS = {
    "gym", "electrician", "plumber", "painter", "locksmith", "mechanic", "laundry", "salon",
    "hospital", "clinic", "dentist", "veterinarian", "physiotherapist", "lawyer", "travel_agency",
    "car_wash", "real_estate", "tutor", "photographer",
}
CATEGORY_DEFINING_TYPES = set().union(*(r["strong"] for r in TYPE_RULES.values()))


# Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬
# Deterministic evidence, scores and reasons
# Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬

def _item_words(item: dict) -> list:
    words = re.findall(r"[a-z]{3,}", (item.get("search_item") or item.get("label") or "").lower())
    return [w for w in words if w not in {"the", "and", "shop", "store", "service", "services", "near"}]


def _name_regex(item: dict):
    spec = get_item_spec(item.get("search_item"), item.get("service_type"), item.get("category"))
    terms = list(spec.get("name_terms") or [])
    if not terms:
        terms = [re.escape(w) for w in _item_words(item)]
    return _term_regex(terms)


def assess(provider: dict, item: dict, regex=None) -> dict:
    """Facts-based evidence for one place."""
    rules = TYPE_RULES.get(item.get("key"))
    types = set(provider.get("types") or [])
    primary = provider.get("primary_type")
    if primary:
        types.add(primary)
    regex = regex if regex is not None else _name_regex(item)
    name_hit = bool(regex and regex.search(provider.get("name") or ""))
    summary_hit = bool(regex and regex.search(provider.get("summary") or ""))

    if rules:
        strong_types = types & rules["strong"]
        strong = bool(strong_types) or (rules.get("food_strong", False) and any(map(_is_food_type, types)))
        strong_type = None
        if strong_types:
            strong_type = primary if primary in strong_types else sorted(strong_types)[0]
        compatible = strong or bool(types & rules["allow"]) or (rules.get("food", False) and any(map(_is_food_type, types)))
        wrong_primary = primary in EDUCATION_TYPES and primary not in rules["strong"] | rules["allow"]
        # The primary type clearly belongs to another category (travel_agency for dentist).
        wrong_category = (not compatible and item.get("key") in STRICT_CATEGORY_KEYS
                          and primary in CATEGORY_DEFINING_TYPES)
        # Safety net: a compatible type, or the item in the name with a non-absurd type.
        allowed = compatible or (name_hit and not wrong_primary and not wrong_category
                                 and not (types & EDUCATION_TYPES))
        # Without the LLM only facts count: the item's own type, or a compatible type plus the
        # item in the name or description (name alone for items Google has no type for).
        evidence_ok = compatible or (rules.get("name_evidence", False) and allowed)
        deterministic = strong or (evidence_ok and (name_hit or summary_hit))
    else:
        strong = False
        strong_type = None
        compatible = True
        wrong_category = False
        allowed = primary not in EDUCATION_TYPES or name_hit
        deterministic = name_hit or summary_hit

    return {
        "strong": strong,
        "strong_type": strong_type,
        "compatible": compatible,
        "name": name_hit,
        "summary": summary_hit,
        "allowed": allowed,
        "wrong_category": wrong_category,
        "deterministic": deterministic,
        "has_rules": rules is not None,
    }


def bayesian_rating(p: dict):
    return ranking.bayesian_rating(p)


def balance_score(p: dict, ev: dict | None = None) -> dict:
    """The one deterministic balanced score (services/ranking.py) with its parts."""
    return ranking.score_provider(p, ev)


def _article(word: str) -> str:
    return "an" if word[:1].lower() in "aeiou" else "a"


def _km(value) -> str:
    if value < 0.1:
        return "less than 0.1"
    return f"{round(value, 1):g}"


def facts_phrase(p: dict) -> str:
    """'Rated 4.3 from 1,541 reviews, 3.9 km by road, open now'."""
    bits = []
    if p.get("rating") is not None:
        count = p.get("rating_count")
        bits.append(f"rated {p['rating']:.1f} from {count:,} reviews" if count else f"rated {p['rating']:.1f}")
    else:
        bits.append("no ratings yet")
    if isinstance(p.get("distance_km"), (int, float)):
        if p.get("distance_type") == "road":
            text = f"{_km(p['distance_km'])} km by road"
            if p.get("travel_time_min"):
                text += f" (about {p['travel_time_min']} min drive)"
        else:
            text = f"{'about ' if p['distance_km'] >= 0.1 else ''}{_km(p['distance_km'])} km away in a straight line"
        bits.append(text)
    if p.get("open_now") is True:
        bits.append("open now")
    elif p.get("open_now") is False:
        bits.append("closed right now")
    out = ", ".join(bits)
    return out[:1].upper() + out[1:]


def relevance_phrase(p: dict, ev: dict, item: dict) -> str:
    label = item.get("label") or "the item"
    label_text = label if label.isupper() else label.lower()
    category = p.get("category_label") or "business"
    if ev.get("strong"):
        secondary = ev.get("strong_type")
        if secondary and secondary != p.get("primary_type"):
            return (f"Listed as {_article(category)} {category.lower()} and also as "
                    f"{_article(secondary)} {secondary.replace('_', ' ')}")
        return f"Listed as {_article(category)} {category.lower()}"
    if ev.get("name"):
        return f"{label} is in the name"
    if ev.get("summary"):
        return f"Its description mentions {label_text}"
    return f"Listed as {_article(category)} {category.lower()}"


def place_reason(p: dict, ev: dict, item: dict) -> str:
    return f"{relevance_phrase(p, ev, item)}. {facts_phrase(p)}."


# Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬
# LLM
# Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬

_TASK_PROMPT = """
ROLE
You are the Recommendation Agent of Servis AI. You receive the user's request and a list of
real places found near the user. You decide which places clearly offer what the user asked for,
and which one is the best match.

RULES
- Judge only from the facts given for each place (name, type, types, summary, services, rating,
  review count, distance, open now). Do not use outside knowledge about a business.
- Keep only places that clearly offer the requested item or service. A dessert shop counts for
  ice cream only if its facts support it (for example ice cream in the name or summary).
  A generic restaurant does not count for a specific item unless its facts mention that item.
  A dish such as biryani needs the dish in the name or summary, or a type that is the dish.
- Never add, rename or merge businesses. Use only the ids given.
- The ranking is already computed in code from the facts: score_rank 1 is the best balance of
  rating (corrected for review count), distance and relevance. best_match_id must be the place
  you keep that has the smallest score_rank. Do not re-rank places and do not invent scores.
  rating_adjusted is the rating corrected for the number of reviews; never cite it.
- best_match_reason: 1-2 plain, factual sentences that cite the actual facts of that place,
  for example "Rated 4.3 from 1,541 reviews, 3.9 km by road and open now." Do not mention ids,
  ranks, scores, data sources, APIs, Google, systems or agents. Do not invent facts.
- rejected: every place you did not keep, with a short reason.
- If no place clearly fits, return an empty relevant_ids list and null best_match_id.

OUTPUT
Return ONLY one JSON object, no markdown:
{"relevant_ids": ["p1", ...], "best_match_id": "p1" or null, "best_match_reason": string or null,
 "rejected": [{"id": "p2", "reason": string}]}
"""

RECOMMENDATION_AGENT_PROMPT = f"{SERVIS_AI_SYSTEM_PROMPT}\n{_TASK_PROMPT}"

_FORBIDDEN_IN_REASON = re.compile(
    r"\b(google|api|apis|geoapify|openstreetmap|osrm|pipeline|agent|agents|json|candidate|candidates)\b|\bp\d+\b",
    re.IGNORECASE,
)


def call_llm(system: str, user: str) -> tuple:
    """(text, model) from Groq, falling back to Gemini. Raises if both fail."""
    groq_error = None
    try:
        return groq_chat(
            [{"role": "system", "content": system}, {"role": "user", "content": user}],
            temperature=0.1,
            timeout=LLM_TIMEOUT_SECONDS,
            reasoning_effort=os.getenv("RECOMMENDATION_REASONING_EFFORT", "low"),
        )
    except Exception as exc:
        groq_error = f"{type(exc).__name__}: {str(exc)[:80]}"
        logger.warning("Groq recommendation call failed (%s); falling back to Gemini.", type(exc).__name__)

    try:
        return generate_with_gemini(
            f"{system}\n\n{user}",
            config={"temperature": 0.1, "response_mime_type": "application/json"},
        )
    except Exception as exc:
        raise RuntimeError(f"groq: {groq_error}; gemini: {type(exc).__name__}: {str(exc)[:80]}") from exc


def _parse_json(text: str):
    text = _clean_json(text or "")
    try:
        return json.loads(text)
    except ValueError:
        m = re.search(r"\{.*\}", text, re.DOTALL)
        if m:
            try:
                return json.loads(m.group(0))
            except ValueError:
                return None
    return None


def compact_candidate(short_id: str, p: dict, score_rank: int | None = None) -> dict:
    types = [t for t in (p.get("types") or []) if t not in ("point_of_interest", "establishment")][:6]
    adjusted = bayesian_rating(p)
    return {
        "id": short_id,
        "score_rank": score_rank,
        "name": p.get("name"),
        "primary_type": p.get("category_label") or p.get("primary_type"),
        "types": types,
        "rating": p.get("rating"),
        "rating_count": p.get("rating_count"),
        "rating_adjusted": round(adjusted, 2) if adjusted is not None else None,
        "distance_km": round(p["distance_km"], 1) if isinstance(p.get("distance_km"), (int, float)) else None,
        "distance_type": "road" if p.get("distance_type") == "road" else "straight_line",
        "travel_time_min": p.get("travel_time_min"),
        "open_now": p.get("open_now"),
        "summary": p.get("summary"),
        "services": p.get("services") or [],
    }


def _allowed_numbers(p: dict, user_message: str) -> list:
    nums = []
    for v in (p.get("rating"), p.get("rating_count"), p.get("distance_km"), p.get("travel_time_min")):
        if isinstance(v, (int, float)):
            nums.append(float(v))
    if isinstance(p.get("distance_km"), (int, float)):
        nums.append(round(p["distance_km"], 1))
    text = " ".join(str(x) for x in (p.get("name"), p.get("summary"), p.get("address"),
                                     p.get("hours_today"), user_message) if x)
    nums.extend(float(n.replace(",", "")) for n in re.findall(r"\d[\d,]*(?:\.\d+)?", text))
    return nums


def reason_is_factual(reason: str, p: dict, user_message: str) -> bool:
    if not isinstance(reason, str) or not reason.strip() or len(reason) > 400:
        return False
    if _FORBIDDEN_IN_REASON.search(reason):
        return False
    allowed = _allowed_numbers(p, user_message)
    for n in re.findall(r"\d[\d,]*(?:\.\d+)?", reason):
        value = float(n.replace(",", ""))
        if not any(abs(value - a) <= 0.051 for a in allowed):
            return False
    return True


def validate_llm_output(parsed, id_map: dict) -> tuple:
    """(relevant short ids, best short id or None, reason or None, rejected list) or raises ValueError."""
    if not isinstance(parsed, dict):
        raise ValueError("not_an_object")
    raw_ids = parsed.get("relevant_ids")
    if not isinstance(raw_ids, list):
        raise ValueError("relevant_ids_missing")
    relevant = []
    for i in raw_ids:
        if not isinstance(i, str) or i not in id_map:
            raise ValueError(f"unknown_id:{str(i)[:20]}")
        if i not in relevant:
            relevant.append(i)
    best = parsed.get("best_match_id")
    if best is not None and (not isinstance(best, str) or best not in relevant):
        raise ValueError("best_match_not_in_relevant")
    if relevant and best is None:
        raise ValueError("best_match_missing")
    reason = parsed.get("best_match_reason")
    rejected = []
    for r in parsed.get("rejected") or []:
        if isinstance(r, dict) and r.get("id") in id_map and r.get("id") not in relevant:
            rejected.append({"id": r["id"], "reason": str(r.get("reason") or "")[:200]})
    return relevant, best, reason if isinstance(reason, str) else None, rejected


# Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬
# Entry point
# Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬Ã¢â€â‚¬

def recommend(user_message: str, intent: dict, item: dict, providers: list, use_llm: bool = True,
              location_text: str | None = None) -> dict:
    """
    item: {"key", "label", "category", "search_item", "service_type"}
    location_text: the search area as the model should see it (the orchestrator's
    search location); defaults to the intent's place text.

    Returns {"relevant_ids": [place_id], "best_match_id", "best_match_reason", "rejected": [...],
             "reasons": {place_id: str}, "scores": {place_id: {...}}, "method", "model", "llm_error", ...}
    """
    start = time.time()
    regex = _name_regex(item)
    evidence = {p["place_id"]: assess(p, item, regex) for p in providers}
    rejected = []
    survivors = []
    for p in providers:
        if evidence[p["place_id"]]["allowed"]:
            survivors.append(p)
        else:
            rejected.append({"id": p["place_id"], "name": p.get("name"),
                             "reason": f"type {p.get('primary_type') or 'unknown'} does not fit"})

    by_short = {f"p{i + 1}": p for i, p in enumerate(survivors)}
    short_of = {p["place_id"]: s for s, p in by_short.items()}

    # Deterministic balanced score for every candidate that passed the type safety net.
    # It is authoritative: the best match is the top-scoring relevant place.
    scores = {p["place_id"]: balance_score(p, evidence[p["place_id"]]) for p in survivors}
    rank_of = {p["place_id"]: i + 1
               for i, p in enumerate(sorted(survivors, key=lambda p: ranking.sort_key(p, scores)))}

    method, model, llm_error = "deterministic_fallback", None, None
    relevant_short, best_short, reason = [], None, None
    llm_rejected = []

    if survivors and use_llm:
        payload = {
            "user_request": user_message,
            "requested_item": item.get("label"),
            "search_item": item.get("search_item"),
            "category": item.get("category"),
            "location": location_text if location_text is not None else intent.get("location"),
            "places": [compact_candidate(s, p, rank_of[p["place_id"]]) for s, p in by_short.items()],
        }
        try:
            text, model = call_llm(RECOMMENDATION_AGENT_PROMPT, json.dumps(payload, ensure_ascii=False))
            relevant_short, best_short, reason, llm_rejected = validate_llm_output(_parse_json(text), by_short)
            method = "llm"
        except Exception as exc:  # LLM failure or invalid output
            llm_error = f"{type(exc).__name__}: {str(exc)[:240]}"
            relevant_short, best_short, reason, llm_rejected = [], None, None, []
            method = "deterministic_fallback"

    if method == "llm":
        relevant = []
        for s in relevant_short:
            pid = by_short[s]["place_id"]
            ev = evidence[pid]
            # With a type rule, a kept place still needs a fact for the item itself.
            if ev["has_rules"] and not (ev["strong"] or ev["name"] or ev["summary"]):
                rejected.append({"id": pid, "name": by_short[s].get("name"),
                                 "reason": "no fact shows the requested item"})
                continue
            relevant.append(pid)
        if best_short and by_short[best_short]["place_id"] not in relevant:
            best_short, reason = None, None
        # Places whose type is the item itself are always relevant.
        for p in survivors:
            if evidence[p["place_id"]]["strong"] and p["place_id"] not in relevant:
                relevant.append(p["place_id"])
        for r in llm_rejected:
            pid = by_short[r["id"]]["place_id"]
            if pid not in relevant:
                rejected.append({"id": pid, "name": by_short[r["id"]].get("name"), "reason": r["reason"]})
    else:
        relevant = [p["place_id"] for p in survivors if evidence[p["place_id"]]["deterministic"]]
        for p in survivors:
            if p["place_id"] not in relevant:
                rejected.append({"id": p["place_id"], "name": p.get("name"),
                                 "reason": "no evidence for the requested item"})

    by_id = {p["place_id"]: p for p in providers}
    scores = {pid: scores[pid] for pid in relevant}

    model_pick = by_short[best_short]["place_id"] if (method == "llm" and best_short) else None
    best_id = None
    best_override = None
    if relevant:
        best_id = min(relevant, key=lambda pid: ranking.sort_key(by_id[pid], scores))
        if model_pick and model_pick != best_id:
            # The model may not choose the best match; its pick and reason are dropped.
            best_override = {"model_pick": by_id[model_pick].get("name"),
                             "score": scores.get(model_pick, {}).get("score"),
                             "balanced_pick": by_id[best_id].get("name"),
                             "balanced_score": scores[best_id]["score"]}
            reason = None
    else:
        reason = None
    reason_source = "llm" if reason else "deterministic"
    if best_id and not (reason and reason_is_factual(reason, by_id[best_id], user_message)):
        reason = place_reason(by_id[best_id], evidence[best_id], item)
        reason_source = "deterministic"

    reasons = {pid: place_reason(by_id[pid], evidence[pid], item) for pid in relevant}

    return {
        "relevant_ids": relevant,
        "best_match_id": best_id,
        "best_match_reason": reason if best_id else None,
        "reason_source": reason_source if best_id else None,
        "rejected": rejected,
        "reasons": reasons,
        "scores": scores,
        "evidence": evidence,
        "method": method,
        "best_override": best_override,
        "model": model,
        "llm_error": llm_error,
        "short_ids": short_of,
        "duration_ms": int((time.time() - start) * 1000),
    }


def order_results(providers: list, best_id: str | None, scores: dict, limit: int = MAX_RESULTS) -> dict:
    """order_best (best first, then by balanced score), order_distance, order_rating (Bayesian)."""
    by_score = sorted(providers, key=lambda p: ranking.sort_key(p, scores))
    if best_id:
        by_score.sort(key=lambda p: p["place_id"] != best_id)  # stable: best first
    top = by_score[:limit]

    def dist_key(p):
        d = p.get("distance_km")
        return (d is None, d if d is not None else 0)

    def rating_key(p):
        b = bayesian_rating(p)
        return (b is None, -(b or 0), dist_key(p))

    return {
        "top": top,
        "order_best": [p["place_id"] for p in top],
        "order_distance": [p["place_id"] for p in sorted(top, key=dist_key)],
        "order_rating": [p["place_id"] for p in sorted(top, key=rating_key)],
    }

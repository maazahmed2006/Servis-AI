"""
The search's single geographical reference point, state["search_location"].

Resolved once by the orchestrator after intent extraction and before discovery.
Discovery, relevance validation, distances, ranking, pricing and the response all
read it; no other step geocodes or picks a point.

Priority rules
 A) prompt location, use_current_location false -> resolve the prompt text (Google
    Places Text Search, region_hint as a regionCode bias only). source "prompt".
 B) prompt location, use_current_location true with coords -> the GPS point; the prompt
    text is not looked up (kept as prompt_location). source "current_location".
 C) no prompt location, use_current_location true with coords -> the GPS point.
 D) no location at all -> clarification "location_missing" (no Google calls).
 E) use_current_location true without coords -> clarification
    "current_location_unavailable" (no Google calls).
 Prompt text that matches places in different cities / countries (not separated by
 the region hint) or that fails validation -> clarification "location_ambiguous".

The GPS point is never written to Supabase (bookings store only the intent text) and
is not logged; it is returned only in this user's own response.
"""

import math
import os

from tools import google_places_tool
from tools import maps_tool

CURRENT_LOCATION_LABEL = "Your current location"
CURRENT_LOCATION_PRECISION = "current_location"

# Device locale (e.g. en_US on a phone in Pakistan) says little about where the user
# is, so a locale-derived hint is ignored; SIM / network hints (or an unspecified
# source) are used as a bias.
IGNORED_HINT_SOURCES = {"locale"}

# Clarification reasons (request_understanding.clarification_reason).
LOCATION_MISSING = "location_missing"
LOCATION_AMBIGUOUS = "location_ambiguous"
CURRENT_LOCATION_UNAVAILABLE = "current_location_unavailable"
SERVICE_MISSING = "service_missing"
REQUEST_UNCLEAR = "request_unclear"

LOCATION_MISSING_QUESTION = "Which area or neighbourhood (and city) should I search in?"
CURRENT_LOCATION_QUESTION = (
    "We couldn't get your current location. Please allow location access, "
    "or type the area and city to search in."
)

# Missing fields that never block a search once a reference point is known.
_NON_BLOCKING = {"location", "datetime_preference"}


def region_hint_of(location_request: dict | None) -> tuple:
    """(hint used as bias or None, note or None)."""
    req = location_request or {}
    hint = req.get("region_hint")
    if not hint:
        return None, None
    source = req.get("region_hint_source")
    if source in IGNORED_HINT_SOURCES:
        return None, f"region_hint from '{source}' ignored (device locale is not a reliable location signal)"
    return hint, None


def gps_point(location_request: dict | None):
    """The validated GPS point when the user chose current location, else None."""
    req = location_request or {}
    if not req.get("use_current_location"):
        return None
    cur = req.get("current_location")
    if not isinstance(cur, dict):
        return None
    lat, lng = cur.get("lat"), cur.get("lng")
    if not all(isinstance(v, (int, float)) and not isinstance(v, bool) and math.isfinite(v) for v in (lat, lng)):
        return None
    if not (-90 <= lat <= 90 and -180 <= lng <= 180):
        return None
    return {"lat": float(lat), "lng": float(lng), "accuracy_m": cur.get("accuracy_m")}


def _point(lat, lng, label, precision, source, prompt_location, country_code=None, **extra) -> dict:
    out = {
        "lat": lat,
        "lng": lng,
        "label": label,
        "precision": precision,
        "note": None,
        "matched_part": None,
        "missing_parts": [],
        "query": None,
        "place_id": None,
        "country_code": country_code,
        "country_source": "resolved_place" if country_code else None,
        "source": source,
        "prompt_location": prompt_location,
    }
    out.update(extra)
    return out


def _clarify(reason: str, question: str | None, prompt_location, **detail) -> dict:
    return {"status": "clarification_needed", "reason": reason, "question": question,
            "search_location": None, "prompt_location": prompt_location, "detail": detail}


def _ambiguous_question(location: str, options: list) -> str:
    labels = [o["label"] for o in options if o.get("label")]
    if len(labels) >= 2:
        listed = ", ".join(f"\"{label}\"" for label in labels[:-1]) + f" or \"{labels[-1]}\""
        return f"We found more than one place called \"{location}\": {listed}. Which one do you mean? Adding the city helps."
    return f"We found more than one place called \"{location}\". Could you add the city?"


def _unresolved_question(location: str) -> str:
    return (f"We couldn't find \"{location}\". Could you share the main area name, "
            f"a nearby landmark or the city?")


def _lookup_prompt_location(location: str, city: str | None, region_hint: str | None, stats: dict) -> dict:
    """Validated resolution of the prompt text (rule A). Raises LookupUnavailable."""
    if google_places_tool.is_configured():
        try:
            return google_places_tool.resolve_location(location, city, stats, region_hint=region_hint)
        except google_places_tool.PlacesUnavailable as exc:
            raise LookupUnavailable(exc.reason) from exc
    if os.getenv("GEOAPIFY_API_KEY"):
        try:
            return maps_tool.resolve_location(location, city)
        except maps_tool.MapsUnavailable as exc:
            raise LookupUnavailable(str(exc)) from exc
    raise LookupUnavailable("not_configured")


class LookupUnavailable(Exception):
    def __init__(self, reason: str):
        super().__init__(reason)
        self.reason = reason


def resolve_search_location(intent: dict, intent_status: str, location_request: dict | None,
                            simulation_flags: dict | None = None) -> dict:
    """
    Returns one of
      {"status": "resolved", "search_location": {...}, "stats": {...}, "notes": [...]}
      {"status": "clarification_needed", "reason", "question", "prompt_location", "detail"}
      {"status": "search_unavailable", "unavailable_reason", "prompt_location"}
    """
    intent = intent or {}
    flags = simulation_flags or {}
    req = location_request or {}
    prompt_location = intent.get("location")
    region_hint, hint_note = region_hint_of(req)
    notes = [hint_note] if hint_note else []
    missing = [m for m in (intent.get("missing_fields") or []) if isinstance(m, str)]

    # E) The app asked for the current location but sent no usable point.
    gps = gps_point(req)
    if req.get("use_current_location") and gps is None:
        return _clarify(CURRENT_LOCATION_UNAVAILABLE, CURRENT_LOCATION_QUESTION, prompt_location)

    # What to search for must be known before any location work.
    if "parse_error" in missing:
        return _clarify(REQUEST_UNCLEAR, intent.get("clarification_question"), prompt_location)
    if not intent.get("service_type"):
        return _clarify(SERVICE_MISSING, intent.get("clarification_question"), prompt_location)

    blocking = [m for m in missing if m not in _NON_BLOCKING]

    # B / C) The GPS point is the reference point; the prompt text is not looked up.
    if gps is not None:
        if intent_status == "clarification_needed" and blocking:
            return _clarify(REQUEST_UNCLEAR, intent.get("clarification_question"), prompt_location)
        point = _point(gps["lat"], gps["lng"], CURRENT_LOCATION_LABEL, CURRENT_LOCATION_PRECISION,
                       "current_location", prompt_location, accuracy_m=gps.get("accuracy_m"))
        point["region_hint"] = region_hint
        return {"status": "resolved", "search_location": point, "stats": {"google_requests": 0},
                "notes": notes}

    # D) No location anywhere.
    if not prompt_location:
        return _clarify(LOCATION_MISSING, intent.get("clarification_question") or LOCATION_MISSING_QUESTION,
                        prompt_location)

    if intent_status == "clarification_needed":
        return _clarify(REQUEST_UNCLEAR, intent.get("clarification_question"), prompt_location)

    # A) Developer simulations never call the maps provider.
    if flags.get("simulate_maps_failure") or flags.get("simulate_no_providers"):
        point = _point(None, None, prompt_location, None, "prompt", prompt_location)
        point["region_hint"] = region_hint
        return {"status": "resolved", "search_location": point, "stats": {"google_requests": 0},
                "notes": notes + ["simulation: location not looked up"]}

    stats = {"google_requests": 0, "cache_hits": []}
    try:
        res = _lookup_prompt_location(prompt_location, intent.get("city"), region_hint, stats)
    except LookupUnavailable as exc:
        return {"status": "search_unavailable", "unavailable_reason": exc.reason,
                "prompt_location": prompt_location, "stats": stats}

    if res.get("status") == "ambiguous":
        options = res.get("options") or []
        return _clarify(LOCATION_AMBIGUOUS, _ambiguous_question(prompt_location, options), prompt_location,
                        options=options, lookup_reason=res.get("reason"), stats=stats)
    if res.get("status") != "resolved":
        return _clarify(LOCATION_AMBIGUOUS, _unresolved_question(prompt_location), prompt_location,
                        unmatched_parts=res.get("unmatched_parts", []), lookup_reason=res.get("reason"),
                        stats=stats)

    point = _point(res["lat"], res["lng"], res.get("label"), res.get("precision"), "prompt", prompt_location,
                   country_code=res.get("country_code"))
    point.update(note=res.get("note"), matched_part=res.get("matched_part"),
                 missing_parts=res.get("missing_parts", []), query=res.get("query"),
                 place_id=res.get("place_id"), region_hint=region_hint)
    return {"status": "resolved", "search_location": point, "stats": stats, "notes": notes}


def country_from_places(providers: list) -> str | None:
    """
    Country of a GPS search from real data only: the country_code of the discovered
    places when every place with a known country agrees; otherwise None.
    """
    codes = {p.get("country_code") for p in providers or []
             if isinstance(p.get("country_code"), str) and len(p["country_code"]) == 2}
    return codes.pop() if len(codes) == 1 else None

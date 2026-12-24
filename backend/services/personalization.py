"""
Personalization for POST /orchestrate (CONTRACT.md v1, "/orchestrate response additions").

Pure functions only: no Supabase, no network. The route loads the data and passes it in.
Nothing here changes ranking scores, `selected_provider` or `recommendations.order_best`;
it only adds fields to the formatted response:

- provider["community_rating"]  {"average", "count"} or None (storage unreachable)
- provider["personal"]          {"is_saved", "my_rating", "reasons"} or None (no token)
- response["personalization"]   {"applied", "notes"} or None (no token)
- response["recommendations"]["order_for_you"]  list of place_ids or None (no token)
"""

from collections import Counter

COMMUNITY_TOP_MIN_AVERAGE = 4.0
COMMUNITY_TOP_MIN_COUNT = 2
PREFERENCE_MIN_SEARCHES = 2
FRONT_MIN_RATING = 4
BACK_MAX_RATING = 2
MAX_HISTORY_PLACE_IDS = 10
MAX_QUERY_TEXT = 2000
MAX_LABEL_TEXT = 500

EMPTY_COMMUNITY = {"average": None, "count": 0}


def _norm(value) -> str:
    return " ".join(value.split()).casefold() if isinstance(value, str) else ""


def _clean(value, limit: int = MAX_LABEL_TEXT):
    if not isinstance(value, str):
        return None
    value = " ".join(value.split())
    return value[:limit] or None


def _rating(value):
    return value if isinstance(value, int) and not isinstance(value, bool) else None


# ---------------------------------------------------------------------------
# Inputs taken from the response / pipeline state
# ---------------------------------------------------------------------------

def response_providers(response: dict) -> list:
    """selected_provider (if any) followed by top_matches, as dicts in the response."""
    out = []
    if isinstance(response.get("selected_provider"), dict):
        out.append(response["selected_provider"])
    out.extend(p for p in (response.get("top_matches") or []) if isinstance(p, dict))
    return out


def response_place_ids(response: dict) -> list:
    """Unique place_ids of all providers in the response, in order."""
    ids = []
    for p in response_providers(response):
        pid = p.get("place_id")
        if isinstance(pid, str) and pid and pid not in ids:
            ids.append(pid)
    return ids


def search_location_text(final_state: dict):
    """
    The place text the search used: the resolved label of a prompt location, else the
    prompt's location text. None when the device location was used (never GPS data).
    """
    point = final_state.get("search_location") or {}
    if point.get("source") == "current_location":
        return None
    if point.get("source") == "prompt" and _clean(point.get("label")):
        return _clean(point.get("label"))
    return _clean((final_state.get("intent") or {}).get("location"))


def service_type(final_state: dict):
    return _clean((final_state.get("intent") or {}).get("service_type"))


def history_row(user_id: str, query_text: str, final_state: dict, response: dict) -> dict:
    """search_history insert payload. No coordinates are included."""
    top_ids = []
    for p in response.get("top_matches") or []:
        pid = p.get("place_id") if isinstance(p, dict) else None
        if isinstance(pid, str) and pid and pid not in top_ids:
            top_ids.append(pid)
    return {
        "user_id": user_id,
        "query_text": (query_text or "").strip()[:MAX_QUERY_TEXT],
        "service_type": service_type(final_state),
        "location_text": search_location_text(final_state),
        "status": _clean(response.get("status"), 100),
        "result_place_ids": top_ids[:MAX_HISTORY_PLACE_IDS],
    }


# ---------------------------------------------------------------------------
# Rules
# ---------------------------------------------------------------------------

def is_community_top(community: dict | None) -> bool:
    if not community:
        return False
    average, count = community.get("average"), community.get("count") or 0
    return isinstance(average, (int, float)) and average >= COMMUNITY_TOP_MIN_AVERAGE \
        and count >= COMMUNITY_TOP_MIN_COUNT


def personal_for(place_id, context: dict, community: dict | None) -> dict:
    saved = context.get("saved_place_ids") or set()
    ratings = context.get("my_ratings") or {}
    is_saved = bool(place_id) and place_id in saved
    my_rating = _rating(ratings.get(place_id)) if place_id else None
    reasons = []
    if is_saved:
        reasons.append({"code": "saved_by_you", "text": "Previously saved by you"})
    if my_rating is not None:
        reasons.append({"code": "rated_by_you", "text": f"You rated this {my_rating}/5"})
    if place_id and is_community_top(community):
        reasons.append({"code": "community_top", "text": "Highly rated by Servis AI users"})
    return {"is_saved": is_saved, "my_rating": my_rating, "reasons": reasons}


def personalization_notes(history: list, current_service, current_location) -> list:
    """Notes from the user's previous searches (history excludes the current search)."""
    notes = []
    locations = Counter(_norm(h.get("location_text")) for h in history or [] if _norm(h.get("location_text")))
    current_loc = _norm(current_location)
    if current_loc and locations:
        top = max(locations.values())
        if top >= PREFERENCE_MIN_SEARCHES and locations.get(current_loc) == top:
            notes.append(f"Matches your preferred location: {current_location}")
    current_svc = _norm(current_service)
    if current_svc:
        count = sum(1 for h in history or [] if _norm(h.get("service_type")) == current_svc)
        if count >= PREFERENCE_MIN_SEARCHES:
            notes.append(f"Based on your previous searches for {current_service}")
    return notes


def order_for_you(order_best: list, shown_place_ids: list, context: dict) -> list:
    """
    order_best restricted to providers shown in top_matches, then:
    saved or rated >= 4 first, rated <= 2 last, the rest in between; order_best order
    is kept inside each group. A low rating outranks a save (the user's own verdict).
    """
    shown = set(shown_place_ids)
    saved = context.get("saved_place_ids") or set()
    ratings = context.get("my_ratings") or {}
    front, middle, back = [], [], []
    seen = set()
    for pid in order_best or []:
        if pid not in shown or pid in seen:
            continue
        seen.add(pid)
        rating = _rating(ratings.get(pid))
        if rating is not None and rating <= BACK_MAX_RATING:
            back.append(pid)
        elif pid in saved or (rating is not None and rating >= FRONT_MIN_RATING):
            front.append(pid)
        else:
            middle.append(pid)
    return front + middle + back


# ---------------------------------------------------------------------------
# Applying to the formatted response
# ---------------------------------------------------------------------------

def apply_community(response: dict, ratings: dict | None) -> None:
    """community_rating on every provider; None when ratings could not be loaded."""
    for p in response_providers(response):
        if ratings is None:
            p["community_rating"] = None
        else:
            p["community_rating"] = dict(ratings.get(p.get("place_id")) or EMPTY_COMMUNITY)


def apply_anonymous(response: dict) -> None:
    for p in response_providers(response):
        p["personal"] = None
    response["personalization"] = None
    if isinstance(response.get("recommendations"), dict):
        response["recommendations"]["order_for_you"] = None


def apply_personal(response: dict, final_state: dict, context: dict | None) -> None:
    """
    Signed-in user. context None = the user's data could not be loaded: personal stays None,
    personalization is {"applied": False, "notes": []} and order_for_you equals order_best.
    """
    apply_anonymous(response)
    recs = response.get("recommendations") if isinstance(response.get("recommendations"), dict) else None
    shown = [p.get("place_id") for p in response.get("top_matches") or [] if isinstance(p, dict)]
    order_best = list((recs or {}).get("order_best") or [])

    if context is None:
        response["personalization"] = {"applied": False, "notes": []}
        if recs is not None:
            recs["order_for_you"] = [pid for pid in order_best if pid in set(shown)]
        return

    has_reasons = False
    for p in response_providers(response):
        pid = p.get("place_id") if isinstance(p.get("place_id"), str) and p.get("place_id") else None
        p["personal"] = personal_for(pid, context, p.get("community_rating"))
        has_reasons = has_reasons or bool(p["personal"]["reasons"])

    notes = personalization_notes(context.get("history") or [], service_type(final_state),
                                  search_location_text(final_state))
    reordered = False
    if recs is not None:
        recs["order_for_you"] = order_for_you(order_best, shown, context)
        reordered = recs["order_for_you"] != [pid for pid in order_best if pid in set(shown)]
    response["personalization"] = {"applied": bool(notes) or has_reasons or reordered, "notes": notes}

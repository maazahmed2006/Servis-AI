"""
POST /api/compare (CONTRACT.md "AI comparison"): side-by-side pros / cons for 2-4 providers.

Uses only the facts the client sent (no Places calls). `unavailable` is always computed
here from missing values, never by the model. The LLM path (recommendation_agent.call_llm)
is validated with recommendation_agent.reason_is_factual; any failure falls back to rules.
There is no forced winner: the summary describes trade-offs.
"""

import json
import logging
import re

from agents import recommendation_agent as ra

logger = logging.getLogger(__name__)

MAX_POINTS = 4
MAX_POINT_CHARS = 200
MAX_SUMMARY_CHARS = 600
FEW_REVIEWS = 10

# Field keys reported in `unavailable` when the client did not send a value.
FIELDS = ("rating", "distance_km", "open_now", "price_range", "services", "community_rating", "phone", "website")

_WINNER = re.compile(r"\b(winner|best overall|clear choice|you should (choose|pick|book)|the best option)\b",
                     re.IGNORECASE)

COMPARE_PROMPT = """You compare local service providers for a customer.

RULES
- Use ONLY the facts given for each provider. Never invent ratings, prices, distances, services or hours.
- Do not mention data sources, APIs, ids, scores, systems or agents.
- external rating and community rating are different things: never average or merge them.
  Call the community rating "Servis AI users' rating".
- Do not pick a winner. The summary (1-3 sentences) explains the trade-offs between the providers.
- pros and cons: short factual phrases, at most 4 each per provider. Skip facts that are missing.

OUTPUT
Return ONLY one JSON object, no markdown:
{"summary": string, "providers": [{"id": "c1", "pros": [string], "cons": [string]}]}
"""


def _num(value):
    return value if isinstance(value, (int, float)) and not isinstance(value, bool) else None


def _km(value: float) -> str:
    return f"{value:.1f} km"


def _price_text(value):
    if isinstance(value, str):
        return value.strip() or None
    if isinstance(value, dict):
        parts = [str(v) for k, v in value.items() if v not in (None, "") and k in ("min", "max", "currency",
                                                                                   "label", "text")]
        return " ".join(parts) or None
    return None


def _community(p: dict):
    c = p.get("community_rating") if isinstance(p.get("community_rating"), dict) else None
    if not c:
        return None
    avg, count = _num(c.get("average")), c.get("count")
    if avg is None or not isinstance(count, int) or count <= 0:
        return None
    return {"average": round(float(avg), 1), "count": count}


def facts(p) -> dict:
    """Normalized facts for one provider (a CompareProvider model)."""
    personal = p.personal if isinstance(p.personal, dict) else {}
    my_rating = personal.get("my_rating")
    return {
        "place_id": p.place_id,
        "name": p.name,
        "category_label": p.category_label,
        "address": p.address,
        "rating": _num(p.rating),
        "rating_count": p.rating_count,
        "distance_km": _num(p.distance_km),
        "open_now": p.open_now,
        "price_range": _price_text(p.price_range),
        "services": [s.strip() for s in (p.services or []) if isinstance(s, str) and s.strip()][:8],
        "community_rating": _community({"community_rating": p.community_rating}),
        "phone": p.phone or p.phone_dial,
        "website": p.website,
        "is_saved": personal.get("is_saved") is True,
        "my_rating": my_rating if isinstance(my_rating, int) and not isinstance(my_rating, bool) else None,
    }


def unavailable(f: dict) -> list:
    return [k for k in FIELDS if f.get(k) in (None, [], "")]


# ---------------------------------------------------------------------------
# Rules
# ---------------------------------------------------------------------------

def _rating_detail(f: dict) -> str:
    text = f"{f['rating']:.1f}"
    if isinstance(f.get("rating_count"), int):
        text += f" from {f['rating_count']:,} reviews"
    return text


def _rating_text(f: dict) -> str:
    return f"Rated {_rating_detail(f)}"


def rules_points(all_facts: list) -> dict:
    """{place_id: {"pros": [...], "cons": [...]}} from comparable facts."""
    out = {f["place_id"]: {"pros": [], "cons": []} for f in all_facts}
    rated = [f for f in all_facts if f["rating"] is not None]
    if len(rated) >= 2:
        hi, lo = max(f["rating"] for f in rated), min(f["rating"] for f in rated)
        for f in rated:
            if hi != lo and f["rating"] == hi:
                out[f["place_id"]]["pros"].append(f"Highest rating here ({_rating_detail(f)})")
            elif hi != lo and f["rating"] == lo:
                out[f["place_id"]]["cons"].append(f"Lowest rating here ({_rating_detail(f)})")
            else:
                out[f["place_id"]]["pros"].append(_rating_text(f))
    else:
        for f in rated:
            out[f["place_id"]]["pros"].append(_rating_text(f))
    for f in rated:
        count = f.get("rating_count")
        if isinstance(count, int) and count < FEW_REVIEWS:
            out[f["place_id"]]["cons"].append(f"Only {count} reviews")

    near = [f for f in all_facts if f["distance_km"] is not None]
    if len(near) >= 2:
        lo, hi = min(f["distance_km"] for f in near), max(f["distance_km"] for f in near)
        for f in near:
            if lo != hi and f["distance_km"] == lo:
                out[f["place_id"]]["pros"].append(f"Closest ({_km(f['distance_km'])} away)")
            elif lo != hi and f["distance_km"] == hi:
                out[f["place_id"]]["cons"].append(f"Farthest ({_km(f['distance_km'])} away)")

    for f in all_facts:
        points = out[f["place_id"]]
        if f["open_now"] is True:
            points["pros"].append("Open now")
        elif f["open_now"] is False:
            points["cons"].append("Closed now")
        c = f["community_rating"]
        if c:
            text = f"Servis AI users rate it {c['average']:.1f}/5 ({c['count']} reviews)"
            (points["pros"] if c["average"] >= 3.5 else points["cons"]).append(text)
        if f["is_saved"]:
            points["pros"].append("Saved by you")
        if f["my_rating"] is not None:
            (points["pros"] if f["my_rating"] >= 3 else points["cons"]).append(f"You rated it {f['my_rating']}/5")
        if f["price_range"]:
            points["pros"].append(f"Price range listed: {f['price_range']}")
        if f["services"]:
            points["pros"].append("Lists services: " + ", ".join(f["services"][:3]))
        points["pros"] = points["pros"][:MAX_POINTS]
        points["cons"] = points["cons"][:MAX_POINTS]
    return out


def rules_summary(all_facts: list, points: dict) -> str:
    strengths = []
    for f in all_facts:
        pros = points[f["place_id"]]["pros"]
        if any(p.startswith("Highest rating") for p in pros):
            strengths.append(f"{f['name']} has the highest rating")
        if any(p.startswith("Closest") for p in pros):
            strengths.append(f"{f['name']} is the closest")
    if len(strengths) >= 2:
        return "; ".join(strengths) + ". Each option has trade-offs, so pick what matters most to you."
    if strengths:
        return (strengths[0] + ". The others may still suit you better on price, hours or services; "
                "check the details for each.")
    return "These providers are close on the facts available. Compare the details that matter most to you."


# ---------------------------------------------------------------------------
# LLM
# ---------------------------------------------------------------------------

def _check_dict(f: dict, pool: list) -> dict:
    """A provider dict for reason_is_factual: allowed numbers come only from the facts in `pool`."""
    extra = []
    for g in pool:
        c = g["community_rating"]
        extra += [g["name"] or "", g["price_range"] or "", " ".join(g["services"])]
        if c:
            extra += [str(c["average"]), str(c["count"])]
        if g["my_rating"] is not None:
            extra.append(str(g["my_rating"]))
        for key in ("rating", "rating_count", "distance_km"):
            if g[key] is not None:
                extra.append(str(g[key]))
    return {"name": f["name"], "rating": f["rating"], "rating_count": f["rating_count"],
            "distance_km": f["distance_km"], "address": f["address"], "summary": " ".join(extra)}


def _clean_points(values, f: dict, query_text: str) -> list:
    if not isinstance(values, list):
        raise ValueError("points_not_list")
    check = _check_dict(f, [f])  # a provider's points may cite only its own numbers
    out = []
    for v in values[:MAX_POINTS]:
        if not isinstance(v, str) or not v.strip() or len(v) > MAX_POINT_CHARS:
            raise ValueError("bad_point")
        if not ra.reason_is_factual(v.strip(), check, query_text):
            raise ValueError("point_not_factual")
        out.append(v.strip())
    return out


def llm_compare(all_facts: list, query_text: str) -> tuple:
    """(summary, {place_id: {"pros", "cons"}}). Raises on any failure or invalid output."""
    id_map = {f"c{i + 1}": f for i, f in enumerate(all_facts)}
    payload = {
        "customer_request": query_text or None,
        "providers": [
            {"id": short, **{k: v for k, v in f.items() if k not in ("place_id", "phone", "website")},
             "phone_listed": bool(f["phone"]), "website_listed": bool(f["website"])}
            for short, f in id_map.items()
        ],
    }
    text, _model = ra.call_llm(COMPARE_PROMPT, json.dumps(payload, ensure_ascii=False))
    parsed = ra._parse_json(text)
    if not isinstance(parsed, dict) or not isinstance(parsed.get("providers"), list):
        raise ValueError("bad_shape")
    summary = parsed.get("summary")
    if not isinstance(summary, str) or not summary.strip() or len(summary) > MAX_SUMMARY_CHARS:
        raise ValueError("bad_summary")
    if _WINNER.search(summary):
        raise ValueError("forced_winner")
    merged = {"name": "", "summary": _check_dict(all_facts[0], all_facts)["summary"]}
    if not ra.reason_is_factual(summary.strip()[:400], merged, query_text):
        raise ValueError("summary_not_factual")
    points = {}
    for item in parsed["providers"]:
        if not isinstance(item, dict) or item.get("id") not in id_map or item["id"] in points:
            raise ValueError("unknown_id")
        f = id_map[item["id"]]
        points[item["id"]] = {"pros": _clean_points(item.get("pros") or [], f, query_text),
                              "cons": _clean_points(item.get("cons") or [], f, query_text)}
    if set(points) != set(id_map):
        raise ValueError("missing_provider")
    return summary.strip(), {id_map[k]["place_id"]: v for k, v in points.items()}


# ---------------------------------------------------------------------------
# Entry point
# ---------------------------------------------------------------------------

def compare(providers: list, query_text: str | None = None, use_llm: bool = True) -> dict:
    all_facts = [facts(p) for p in providers]
    query_text = (query_text or "").strip()
    generated_by = "rules"
    summary, points = None, None
    if use_llm:
        try:
            summary, points = llm_compare(all_facts, query_text)
            generated_by = "llm"
        except Exception as exc:
            logger.warning("Compare LLM output rejected or failed (%s); using rules.", type(exc).__name__)
            summary, points = None, None
    if points is None:
        points = rules_points(all_facts)
        summary = rules_summary(all_facts, points)
    return {
        "summary": summary,
        "providers": [{"place_id": f["place_id"], "pros": points[f["place_id"]]["pros"],
                       "cons": points[f["place_id"]]["cons"], "unavailable": unavailable(f)}
                      for f in all_facts],
        "generated_by": generated_by,
    }

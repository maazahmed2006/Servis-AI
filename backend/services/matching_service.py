import logging

from db.supabase_client import supabase

logger = logging.getLogger(__name__)


def get_reputation_adjustment(provider_name: str) -> dict:
    try:
        result = (
            supabase
            .table("provider_reputation")
            .select("*")
            .eq("provider_name", provider_name)
            .execute()
        )
    except Exception:
        logger.warning("Reputation lookup failed; using default reputation.")
        return {
            "reputation_score": 0.75,
            "future_matching_impact": 0
        }

    if not result.data:
        return {
            "reputation_score": 0.75,
            "future_matching_impact": 0
        }

    row = result.data[0]

    return {
        "reputation_score": row.get("reputation_score", 0.75),
        "future_matching_impact": row.get("future_matching_impact", 0)
    }


def normalize(value, min_value, max_value):
    if max_value == min_value:
        return 1.0
    return (value - min_value) / (max_value - min_value)


def calculate_budget_score(provider, budget_sensitivity):
    """
    Lower base_rate preferred if user is highly budget sensitive.
    """

    base_rate = provider.get("base_rate", 500)

    if budget_sensitivity == "high":
        if base_rate <= 400:
            return 1.0
        elif base_rate <= 600:
            return 0.7
        return 0.3

    if budget_sensitivity == "medium":
        if base_rate <= 700:
            return 1.0
        return 0.6

    return 1.0 


def calculate_complexity_score(provider, job_complexity):
    provider_level = provider.get("complexity_level", "basic")

    hierarchy = {
        "basic": 1,
        "intermediate": 2,
        "complex": 3
    }

    provider_score = hierarchy.get(provider_level, 1)
    required_score = hierarchy.get(job_complexity, 1)

    if provider_score >= required_score:
        return 1.0

    return 0.4
        

def rank_providers(providers, intent, context: dict | None = None):
    """
    Live places (Geoapify): ranked by evidence strength, then distance.
    Mock providers (developer toggle simulate_maps_failure only): legacy weighted ranking.
    """
    if not providers:
        return {
            "status": "no_providers",
            "selected_provider": None,
            "top_matches": [],
            "ranking_summary": "No providers available."
        }

    if all(p.get("source") == "mock_fallback" for p in providers):
        return _rank_mock_providers(providers, intent)

    if all(p.get("source") == "google_places" for p in providers):
        return _rank_google_providers(providers, intent, context or {})

    return _rank_live_providers(providers, intent, context or {})


def _rank_google_providers(providers, intent, context: dict):
    """
    Google Places candidates: the Recommendation Agent keeps the relevant places and
    picks the best match; up to 10 results in three orders (best, distance, rating).
    """
    from agents.recommendation_agent import MAX_RESULTS, order_results, recommend
    from tools.google_places_tool import add_menu_links

    item = context.get("item") or {}
    rec = recommend(
        user_message=context.get("user_message") or "",
        intent=intent,
        item=item,
        providers=providers,
        location_text=context.get("location_text"),
    )

    trace = {
        "method": rec["method"],
        "model": rec["model"],
        "llm_error": rec["llm_error"],
        "reason_source": rec["reason_source"],
        "best_override": rec["best_override"],
        "candidates": len(providers),
        "relevant": len(rec["relevant_ids"]),
        "rejected": rec["rejected"],
        "duration_ms": rec["duration_ms"],
    }

    by_id = {p["place_id"]: dict(p) for p in providers}
    relevant = [by_id[pid] for pid in rec["relevant_ids"] if pid in by_id]
    if not relevant:
        return {
            "status": "no_providers",
            "selected_provider": None,
            "top_matches": [],
            "recommendations": None,
            "recommendation_trace": trace,
            "ranking_summary": "No places clearly offer the requested item.",
        }

    for p in relevant:
        pid = p["place_id"]
        score = rec["scores"].get(pid) or {}
        p["final_matching_score"] = score.get("score")
        p["matching_scores"] = {k: v for k, v in score.items() if k != "score"}
        p["match_reason"] = rec["reasons"].get(pid)
        ev = rec["evidence"].get(pid) or {}
        p["evidence"] = {
            "types": [k for k in ("strong", "name", "summary") if ev.get(k)] or ["recommendation_agent"],
            "strength": 2 if ev.get("strong") or ev.get("name") else 1,
        }
        p["name_matches_service"] = bool(ev.get("name"))

    orders = order_results(relevant, rec["best_match_id"], rec["scores"], limit=MAX_RESULTS)
    top = orders["top"]

    if context.get("request_category") == "food":
        trace["menu_links"] = add_menu_links(top)

    winner = top[0]
    reason = rec["best_match_reason"]
    return {
        "status": "provider_selected",
        "decision_factors": ["relevance", "rating", "review_count", "distance", "open_now"],
        "selected_provider": winner,
        "top_matches": top,
        "recommendations": {
            "best_match_id": winner["place_id"],
            "best_match_reason": reason,
            "order_best": orders["order_best"],
            "order_distance": orders["order_distance"],
            "order_rating": orders["order_rating"],
            "attribution": "Google",
        },
        "recommendation_trace": trace,
        "ranking_summary": reason,
    }


def get_verified_ratings(provider_names: list) -> dict:
    """
    Ratings from real Servis AI user feedback (provider_reputation rows).
    Returns {name: {"rating", "review_count"}} only for rows with feedback.
    """
    names = [n for n in provider_names if n]
    if not names:
        return {}
    try:
        result = (
            supabase
            .table("provider_reputation")
            .select("provider_name,average_rating,total_feedback_count")
            .in_("provider_name", names)
            .execute()
        )
    except Exception:
        logger.warning("Reputation lookup failed; ratings left empty.")
        return {}

    out = {}
    for row in result.data or []:
        count = row.get("total_feedback_count") or 0
        avg = row.get("average_rating")
        if count > 0 and avg is not None:
            out[row["provider_name"]] = {"rating": round(float(avg), 1), "review_count": int(count)}
    return out


def _distance_phrase(p: dict) -> str:
    km = p.get("distance_km")
    if km is None:
        return ""
    km = round(km, 1)
    if p.get("distance_type") == "road":
        text = f"about {km:g} km away by road"
        if p.get("travel_time_min"):
            text += f" (around {p['travel_time_min']} min drive)"
        return text
    return f"about {km:g} km away in a straight line"


def singular_phrase(plural: str) -> str:
    words = plural.split()
    if "places" in words:
        words[words.index("places")] = "place"
        return " ".join(words)
    last = words[-1]
    if last.endswith("ies"):
        words[-1] = last[:-3] + "y"
    elif last.endswith("s"):
        words[-1] = last[:-1]
    return " ".join(words)


def _rank_live_providers(providers, intent, context: dict):
    ranked = [dict(p) for p in providers]
    ranked.sort(key=lambda p: (-(p.get("evidence") or {}).get("strength", 1), p.get("distance_km", 999)))
    ranked = ranked[:5]

    verified = get_verified_ratings([p.get("name") for p in ranked])

    for p in ranked:
        strength = (p.get("evidence") or {}).get("strength", 1)
        distance_score = 1 - min(p.get("distance_km") or 15, 15) / 15
        # Mirrors the sort order: evidence strength first, then distance.
        p["final_matching_score"] = round((strength - 1) * 0.5 + 0.5 * distance_score, 3)
        p["matching_scores"] = {
            "evidence_score": round(strength / 2, 2),
            "distance_score": round(distance_score, 2),
        }
        v = verified.get(p.get("name"))
        if v:
            p["rating"] = v["rating"]
            p["review_count"] = v["review_count"]
            p["rating_verified"] = True
            p["rating_source"] = "servis_ai_user_feedback"
        else:
            p["rating"] = None
            p["rating_verified"] = False

    winner = ranked[0]
    plural = context.get("plural") or "matching places"
    area = context.get("area")
    count = len(ranked)
    noun = plural if count > 1 else singular_phrase(plural)

    first = (
        f"We found {count} {noun} near {area} that we can confirm."
        if area else
        f"We found {count} {noun} that we can confirm."
    )
    reason = (winner.get("match_reason") or "").rstrip(".")
    reason = reason[:1].lower() + reason[1:] if reason and not reason[:2].isupper() else reason
    if reason.startswith("listed as"):
        reason = f"it is {reason}"
    distance = _distance_phrase(winner)
    second = f"{winner['name']} is {distance}" if distance else winner["name"]
    second += f"; {reason}." if reason else "."

    return {
        "status": "provider_selected",
        "decision_factors": ["evidence_of_requested_item", "distance"],
        "selected_provider": winner,
        "top_matches": ranked,
        "ranking_summary": f"{first} {second}",
    }


def _rank_mock_providers(providers, intent):
    normalized_providers = []

    for provider in providers:
        normalized = {
            **provider,
            "name": provider.get("name", "Unknown Provider"),
            "rating": provider.get("rating", 0),
            "review_count": provider.get("review_count", 0),
            "distance_km": provider.get("distance_km", 999),
            "review_recency": provider.get("review_recency", 0.5),
            "on_time_score": provider.get("on_time_score", 0.5),
            "cancellation_rate": provider.get("cancellation_rate", 0.5),
            "base_rate": provider.get("base_rate", 500),
            "per_km_rate": provider.get("per_km_rate", 30),
            "complexity_level": provider.get("complexity_level", "intermediate"),
        }

        normalized_providers.append(normalized)

    providers = normalized_providers

    distances = [p.get("distance_km", 3.0) for p in providers]
    ratings = [p.get("rating", 0) for p in providers]
    reviews = [p.get("review_count", 0) for p in providers]

    min_distance = min(distances)
    max_distance = max(distances)

    min_rating = min(ratings)
    max_rating = max(ratings)

    min_reviews = min(reviews)
    max_reviews = max(reviews)

    ranked = []

    for provider in providers:

        distance_score = 1 - normalize(
            provider.get("distance_km", 3.0),
            min_distance,
            max_distance
        )

        rating_score = normalize(
            provider.get("rating", 0),
            min_rating,
            max_rating
        )

        review_score = normalize(
            provider.get("review_count", 0),
            min_reviews,
            max_reviews
        )

        review_recency_score = provider.get(
            "review_recency",
            0.8
        )

        on_time_score = provider.get("on_time_score", 0.8)

        cancellation_score = 1 - provider.get(
            "cancellation_rate",
            0.1
        )

        budget_score = calculate_budget_score(
            provider,
            intent.get("budget_sensitivity")
        )

        complexity_score = calculate_complexity_score(
            provider,
            intent.get("job_complexity")
        )

        reputation = get_reputation_adjustment(
            provider.get("name")
        )

        reputation_score = reputation["reputation_score"]
        future_matching_impact = reputation["future_matching_impact"]

        final_score = (
            distance_score * 0.20 +
            rating_score * 0.16 +
            review_score * 0.09 +
            review_recency_score * 0.08 +
            on_time_score * 0.14 +
            cancellation_score * 0.09 +
            budget_score * 0.09 +
            complexity_score * 0.06 +
            reputation_score * 0.07 +
            future_matching_impact * 0.02
        )

        provider["matching_scores"] = {
            "distance_score": round(distance_score, 2),
            "rating_score": round(rating_score, 2),
            "review_score": round(review_score, 2),
            "review_recency_score": round(review_recency_score, 2),
            "on_time_score": round(on_time_score, 2),
            "cancellation_score": round(cancellation_score, 2),
            "budget_score": round(budget_score, 2),
            "complexity_score": round(complexity_score, 2),
            "reputation_score": round(reputation_score, 2),
            "future_matching_impact": round(future_matching_impact, 2),
        }

        provider["final_matching_score"] = round(final_score, 3)

        ranked.append(provider)

    ranked.sort(
        key=lambda x: x["final_matching_score"],
        reverse=True
    )

    winner = ranked[0]

    summary = (
        f"Sample data for testing: {winner['name']} is listed first based on "
        f"distance, sample ratings and price fit. These are not real businesses."
    )

    return {
        "status": "provider_selected",

        "decision_factors": [
            "distance",
            "rating",
            "review_count",
            "review_recency",
            "on_time_score",
            "cancellation_rate",
            "budget_compatibility",
            "complexity_compatibility",
            "provider_reputation_memory"
        ],

        "selected_provider": winner,

        "top_matches": ranked[:5],

        "ranking_summary": summary
    }
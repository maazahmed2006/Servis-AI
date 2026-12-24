from utils.phone import phone_fields


def format_trace_timeline(agent_trace: list) -> list:
    timeline = []

    for step in agent_trace or []:
        timeline.append({
            "step": step.get("step"),
            "tool_called": step.get("tool_called"),
            "duration_ms": step.get("duration_ms"),
            "summary": (
                step.get("output", {}).get("summary")
                or step.get("output", {}).get("status")
            ),
            "input": step.get("input"),
            "output": step.get("output"),
        })

    return timeline


def _verified_rating(p: dict):
    """Ratings are shown only when they come from real data."""
    return p.get("rating") if p.get("rating_verified") else None


def _travel_time(p: dict):
    value = p.get("travel_time_min")
    return int(value) if isinstance(value, (int, float)) else None


def _opening_hours(p: dict):
    value = p.get("opening_hours")
    if isinstance(value, str):
        return [value] if value.strip() else None
    if isinstance(value, list):
        return [str(v) for v in value if v] or None
    return None


def _rating_count(p: dict):
    value = p.get("rating_count")
    if value is None and p.get("source") == "google_places":
        value = p.get("review_count")
    return int(value) if isinstance(value, (int, float)) else None


def _provider_extras(p: dict, search_country: str | None = None) -> dict:
    # Phone fields are recomputed from phone / phone_international (passed through
    # unchanged): phone_dial is always E.164, phone_national_dial the national digits,
    # phone_region the number's own region. Local vs international dialing is decided
    # by the app from the device's SIM / network country, not here.
    own_country = p.get("country_code") if isinstance(p.get("country_code"), str) else None
    phones = phone_fields(
        p.get("phone_international") or None,
        p.get("phone") or None,
        # Only to place a national-only number: the place's own country, else the
        # search location's country (places are at most 20 km from it).
        number_region=own_country or search_country,
    )
    return {
        "category_label": p.get("category_label"),
        "match_reason": p.get("match_reason"),
        "distance_type": p.get("distance_type"),
        "travel_time_min": _travel_time(p),
        "rating_verified": bool(p.get("rating_verified")),
        "phone": p.get("phone") or None,
        "phone_dial": phones["phone_dial"],
        "phone_national_dial": phones["phone_national_dial"],
        "phone_region": phones["phone_region"],
        "country_code": own_country,
        "place_id": str(p["place_id"]) if p.get("place_id") is not None else None,
        "rating_count": _rating_count(p),
        "phone_international": p.get("phone_international") or None,
        "website": p.get("website") or None,
        "maps_url": p.get("maps_url") or None,
        "menu_url": p.get("menu_url") or None,
        "open_now": p.get("open_now") if isinstance(p.get("open_now"), bool) else None,
        "hours_today": p.get("hours_today") or None,
        "opening_hours": _opening_hours(p),
        "price_level": p.get("price_level") or None,
        "price_range": p.get("price_range") or None,
        "services": list(p.get("services") or []),
        "summary": p.get("summary") or None,
    }


def _matching_score(p: dict):
    value = p.get("final_matching_score")
    return value if value is not None else p.get("matching_score")


def _recommendations(final_state: dict):
    recs = (final_state.get("matching") or {}).get("recommendations")
    if not recs:
        return None
    return {
        "best_match_id": recs.get("best_match_id"),
        "best_match_reason": recs.get("best_match_reason"),
        "order_best": list(recs.get("order_best") or []),
        "order_distance": list(recs.get("order_distance") or []),
        "order_rating": list(recs.get("order_rating") or []),
        "attribution": recs.get("attribution") or "Google",
    }


def _resolved_location(final_state: dict):
    # The orchestrator's single reference point first; discovery's copy for older states.
    point = final_state.get("search_location") or {}
    loc = point if point.get("lat") is not None else (final_state.get("discovery") or {}).get("resolved_location")
    if not loc:
        return None
    return {
        "label": loc.get("label"),
        "precision": loc.get("precision"),
        "note": loc.get("note"),
        "lat": loc.get("lat"),
        "lng": loc.get("lng"),
        "country_code": loc.get("country_code"),
    }


def _search_country(final_state: dict):
    """Country of the search location (ISO 3166-1 alpha-2) or None."""
    value = (final_state.get("search_location") or {}).get("country_code") \
        or (final_state.get("discovery") or {}).get("country_code")
    return value if isinstance(value, str) and value else None


def _location_source(final_state: dict):
    """'prompt' | 'current_location' | None (no reference point was used)."""
    value = (final_state.get("search_location") or {}).get("source")
    return value if value in ("prompt", "current_location") else None


def _fallback_reason(intent: dict) -> str:
    """Reason for a clarification state that carries none (states built outside the pipeline)."""
    missing = intent.get("missing_fields") or []
    if "service_type" in missing:
        return "service_missing"
    if "location" in missing:
        return "location_missing"
    return "request_unclear"


def _pricing(pricing: dict | None):
    if not pricing:
        return None
    price_range = pricing.get("price_range") or {}
    return {
        "price": pricing.get("price"),
        # ISO 4217; every emitted quote names its currency.
        "currency": pricing.get("currency") or price_range.get("currency"),
        "range": pricing.get("price_range"),
        "summary": pricing.get("pricing_summary"),
        "breakdown": pricing.get("breakdown"),
    }


def format_orchestration_response(final_state: dict) -> dict:
    selected_provider = None

    if final_state.get("matching"):
        selected_provider = (
            final_state.get("selected_provider")
            or final_state
                .get("matching", {})
                .get("selected_provider")
        )

    pricing = final_state.get("pricing")
    search_country = _search_country(final_state)
    booking = final_state.get("booking")
    lifecycle = final_state.get("lifecycle")
    intent = final_state.get("intent") or {}
    clarifying = final_state.get("pipeline_status") == "clarification_needed"

    return {
        "status": final_state.get("pipeline_status"),
        "fallback_response": final_state.get("fallback_response"),

        "completion_evidence": final_state.get("completion_evidence"),
        "cancellation_fallback": final_state.get("cancellation_fallback"),
        "payment_fallback": final_state.get("payment_fallback"),

        "request_understanding": {
            "service_type": final_state.get("intent", {}).get("service_type"),
            "issue_description": final_state.get("intent", {}).get("issue_description"),
            "location": final_state.get("intent", {}).get("location"),
            "datetime_preference": final_state.get("intent", {}).get("datetime_preference"),
            "urgency": final_state.get("intent", {}).get("urgency"),
            "language_detected": final_state.get("intent", {}).get("language_detected"),
            "confidence": final_state.get("intent", {}).get("confidence"),
            "missing_fields": final_state.get("intent", {}).get("missing_fields"),
            "clarification_question": final_state.get("intent", {}).get("clarification_question"),
            # Why clarification is needed (only with status clarification_needed):
            # "location_missing" | "location_ambiguous" | "current_location_unavailable"
            # | "service_missing" | "request_unclear"; null otherwise.
            "clarification_reason": (final_state.get("clarification_reason") or _fallback_reason(intent))
            if clarifying else None,
            "category": final_state.get("request_category") or final_state.get("intent", {}).get("category"),
            "search_item": final_state.get("intent", {}).get("search_item"),
            "resolved_location": _resolved_location(final_state),
            # Which reference point was searched around: "prompt" | "current_location" | null.
            "location_source": _location_source(final_state),
            # The place text from the prompt, kept when the current location was used instead.
            "prompt_location": final_state.get("prompt_location", intent.get("location")),
        },

        "selected_provider": {
            "name": selected_provider.get("name") if selected_provider else None,
            "address": selected_provider.get("address") if selected_provider else None,
            "rating": _verified_rating(selected_provider),
            "distance_km": selected_provider.get("distance_km") if selected_provider else None,
            "matching_score": _matching_score(selected_provider) if selected_provider else None,
            "source": selected_provider.get("source") if selected_provider else None,
            "rating_estimated": selected_provider.get("rating_estimated") if selected_provider else None,
            "metrics_estimated": selected_provider.get("metrics_estimated") if selected_provider else None,
            **_provider_extras(selected_provider, search_country),
        } if selected_provider else None,

        "top_matches": [
            {
                "name": p.get("name"),
                "rating": _verified_rating(p),
                "distance_km": p.get("distance_km"),
                "matching_score": _matching_score(p),
                "address": p.get("address"),
                "matching_scores": p.get("matching_scores"),
                "source": p.get("source"),
                **_provider_extras(p, search_country),
            }
            for p in (final_state.get("matching", {}).get("top_matches") or [])[:10]
        ],

        "matching_reason": final_state.get("matching", {}).get("ranking_summary"),

        "recommendations": _recommendations(final_state),

        "pricing": _pricing(pricing),
        # Why pricing is null: "not_home_service" | "country_not_supported" | "country_unknown";
        # null when a price is given or the search stopped before pricing.
        "pricing_unavailable_reason": final_state.get("pricing_unavailable_reason") if not pricing else None,

        "booking": {
            "booking_id": booking.get("booking_id") if booking else None,
            "status": booking.get("booking_status") if booking else None,
            "eta_minutes": booking.get("estimated_eta_minutes") if booking else None,
            "scheduling": booking.get("scheduling") if booking else None,

            "calendar": booking.get("calendar") if booking else None,
            "notifications": booking.get("notifications") if booking else None,
            "provider_optimization": booking.get("provider_optimization") if booking else None,
            "payment": booking.get("payment") if booking else None,
            "summary": booking.get("booking_summary") if booking else None,
            "database_inserted": booking.get("database_inserted") if booking else None,
        } if booking else None,

        "lifecycle": {
            "status": lifecycle.get("status") if lifecycle else None,
            "final_status": lifecycle.get("final_status") if lifecycle else None,
            "events": lifecycle.get("events") if lifecycle else [],
            "summary": lifecycle.get("summary") if lifecycle else None,
        } if lifecycle else None,

        "agent_trace": format_trace_timeline(
            final_state.get("agent_trace", [])
        ),
    }
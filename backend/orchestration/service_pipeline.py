import time

from services.intent_runner import run_intent_agent
from agents.discovery_agent import DiscoveryAgent
from tools.maps_tool import get_item_spec
from services.matching_service import singular_phrase
from agents.matching_agent import MatchingAgent
from agents.pricing_agent import PricingAgent
from agents.booking_agent import BookingAgent
from utils.trace import make_trace
from tools.lifecycle_tool import simulate_booking_lifecycle
from tools.evidence_tool import create_completion_evidence_placeholder
from tools.cancellation_recovery_tool import recover_from_provider_cancellation
from tools.pricing_tool import pricing_supported
from orchestration import search_location as sl

discovery_agent = DiscoveryAgent()
matching_agent = MatchingAgent()
pricing_agent = PricingAgent()
booking_agent = BookingAgent()


class ServisAIOrchestrationPipeline:
    """
    Antigravity / Google ADK-style orchestration controller.

    This pipeline centrally manages:
    - agent sequencing
    - shared state propagation
    - tool execution
    - fallback flow
    - trace logging

    Individual LLM agents are defined with Google ADK LlmAgent.
    Deterministic agents are wrapped as orchestration steps.
    """

    name = "ServisAIOrchestrationPipeline"

    @staticmethod
    def _no_providers_response(state: dict) -> dict:
        """User-facing, honest no-results message with user actions only."""
        item = state.get("item_spec") or {}
        plural = item.get("plural") or "matching places"
        singular = singular_phrase(plural)
        search_location = state.get("search_location") or {}
        at_gps = search_location.get("source") == "current_location"
        resolved = (state.get("discovery") or {}).get("resolved_location") or {}
        if at_gps:
            area, missing = "your current location", []
        else:
            area = resolved.get("matched_part") or state.get("intent", {}).get("location")
            missing = resolved.get("missing_parts") or []

        if missing and area:
            message = (
                f"We couldn't find {', '.join(missing)}, so we searched around {area}. "
                f"We couldn't find any {plural} nearby that we can confirm."
            )
        elif area:
            message = f"We couldn't find any {plural} near {area} that we can confirm."
        else:
            message = f"We couldn't find any {plural} that we can confirm."

        alternatives = ["Try a nearby area or a well-known landmark"]
        if state.get("request_category") == "home_service":
            alternatives.append(
                f"Ask your housing society office or neighbours for a trusted {singular}"
            )
        elif state.get("request_category") == "food":
            alternatives.append("Try a broader search, for example \"restaurant\" or \"fast food\"")
        else:
            alternatives.append("Try a broader search term")
        if not at_gps:
            alternatives.append("Check the spelling of the area name")

        return {
            "status": "no_providers",
            "message": message,
            "alternatives": alternatives,
        }

    @staticmethod
    def _results_without_pricing(state: dict, reason: str, summary: str) -> dict:
        """Stop at results_ready with no price and no booking (machine-readable reason)."""
        state["pricing"] = None
        state["pricing_unavailable_reason"] = reason
        state["pipeline_status"] = "results_ready"
        state["agent_trace"].append(
            make_trace(
                step_name="pricing",
                input_data={
                    "request_category": state.get("request_category"),
                    "country_code": (state.get("search_location") or {}).get("country_code"),
                },
                output_data={"status": "skipped", "reason": reason, "summary": summary},
                tool_called=None,
                start_time=time.time(),
                trace_type="decision",
            )
        )
        return state

    @staticmethod
    def _search_unavailable(state: dict, reason: str | None) -> dict:
        state["pipeline_status"] = "search_unavailable"
        if reason == "daily_limit":
            state["fallback_response"] = {
                "status": "search_unavailable",
                "message": "We've reached today's search limit. Please try again tomorrow.",
                "alternatives": ["Try again tomorrow"],
            }
            return state
        state["fallback_response"] = {
            "status": "search_unavailable",
            "message": "We can't search for places right now. Please try again in a few minutes.",
            "alternatives": [
                "Try again in a few minutes",
            ],
        }
        return state

    @staticmethod
    def _clarification(state: dict, reason: str, question: str | None) -> dict:
        """Stop with clarification_needed and a machine-readable reason."""
        state["pipeline_status"] = "clarification_needed"
        state["clarification_reason"] = reason
        intent = state.setdefault("intent", {})
        if question:
            intent["clarification_question"] = question
        if reason in (sl.LOCATION_MISSING, sl.LOCATION_AMBIGUOUS):
            missing = intent.setdefault("missing_fields", [])
            if "location" not in missing:
                missing.append("location")
            try:
                confidence = float(intent.get("confidence") or 0)
            except (TypeError, ValueError):
                confidence = 0.0
            intent["confidence"] = min(confidence, 0.79)
        return state

    @staticmethod
    def _search_location_trace(state: dict, outcome: dict, start: float) -> None:
        point = outcome.get("search_location") or {}
        req = state.get("location_request") or {}
        output = {
            "status": outcome["status"],
            "source": point.get("source"),
            "label": point.get("label"),
            "precision": point.get("precision"),
            # Returned only to this user; never logged or stored.
            "lat": point.get("lat"),
            "lng": point.get("lng"),
            "accuracy_m": point.get("accuracy_m"),
            "country_code": point.get("country_code"),
            "prompt_location": outcome.get("prompt_location", point.get("prompt_location")),
            "prompt_location_looked_up": point.get("source") == "prompt" and point.get("lat") is not None,
            "region_hint": req.get("region_hint"),
            "region_hint_source": req.get("region_hint_source"),
            "region_hint_used": point.get("region_hint"),
            "clarification_reason": outcome.get("reason"),
            "unavailable_reason": outcome.get("unavailable_reason"),
            "google_requests": (outcome.get("stats") or (outcome.get("detail") or {}).get("stats") or {})
            .get("google_requests", 0),
            "notes": outcome.get("notes") or [],
        }
        options = (outcome.get("detail") or {}).get("options")
        if options:
            output["options"] = options
        state["agent_trace"].append(
            make_trace(
                step_name="search_location",
                input_data={
                    "prompt_location": state.get("intent", {}).get("location"),
                    "city": state.get("intent", {}).get("city"),
                    "use_current_location": bool(req.get("use_current_location")),
                    "current_location_sent": req.get("current_location") is not None,
                },
                output_data=output,
                tool_called=(
                    "google_places_text_search (location lookup)"
                    if output["prompt_location_looked_up"] else "orchestrator_location_rules"
                ),
                start_time=start,
                trace_type="decision",
            )
        )

    @staticmethod
    def _finish_search_location_country(state: dict) -> None:
        """
        After discovery: the country of a current-location search comes only from the
        discovered places (every place with a known country must agree); mock data keeps
        its fixed sample country. The pipeline state stays consistent with search_location.
        """
        point = state.get("search_location") or {}
        discovery = state.get("discovery") or {}
        if discovery.get("source") == "mock_fallback":
            if not point.get("country_code"):
                point["country_code"] = discovery.get("country_code")
                point["country_source"] = "sample_data"
        elif point.get("source") == "current_location":
            country = sl.country_from_places(discovery.get("providers") or [])
            point["country_code"] = country
            point["country_source"] = "discovered_places" if country else None
        discovery["country_code"] = point.get("country_code")
        if discovery.get("resolved_location"):
            discovery["resolved_location"]["country_code"] = point.get("country_code")

    def run(self, initial_state: dict) -> dict:
        """
        Full pipeline (backward compat / testing).
        Runs Intent -> Discovery -> Matching -> Pricing -> Booking -> Lifecycle.
        """
        state = self.run_pre_booking(initial_state)

        if state["pipeline_status"] != "awaiting_booking_confirmation":
            return state

        return self.run_booking(state)

    # ────────────────────────────────────────────────────────
    # Phase 1: Pre-Booking (Intent → Discovery → Matching → Pricing)
    # ────────────────────────────────────────────────────────

    def run_pre_booking(self, initial_state: dict) -> dict:
        state = initial_state
        state.setdefault("agent_trace", [])

        # 1. Intent Agent
        intent_result = run_intent_agent(state["user_message"])

        state["intent"] = intent_result["intent"]
        state["pipeline_status"] = intent_result["status"]
        state["agent_trace"].extend(intent_result["agent_trace"])

        # 2. Search location: the single reference point, resolved once here.
        location_start = time.time()
        outcome = sl.resolve_search_location(
            state["intent"], intent_result["status"], state.get("location_request"),
            state.get("simulation_flags", {}),
        )
        state["prompt_location"] = state["intent"].get("location")
        self._search_location_trace(state, outcome, location_start)

        if outcome["status"] == "clarification_needed":
            return self._clarification(state, outcome["reason"], outcome.get("question"))

        if outcome["status"] == "search_unavailable":
            state["discovery"] = {"status": "search_unavailable", "providers": [], "providers_count": 0,
                                  "unavailable_reason": outcome.get("unavailable_reason")}
            state["providers"] = []
            return self._search_unavailable(state, outcome.get("unavailable_reason"))

        state["search_location"] = outcome["search_location"]
        if state["pipeline_status"] == "clarification_needed":
            # Only the place was missing and the current location supplies it (rule C).
            state["pipeline_status"] = "intent_extracted"
            state["intent"]["missing_fields"] = [
                m for m in state["intent"].get("missing_fields") or [] if m != "location"
            ]
            state["intent"]["clarification_question"] = None

        # 3. Discovery Agent
        discovery_start = time.time()
        flags = state.get("simulation_flags", {})

        if flags.get("simulate_no_providers"):
            spec = get_item_spec(
                state["intent"].get("search_item"),
                state["intent"].get("service_type"),
                state["intent"].get("category"),
            )
            state["request_category"] = (
                spec["category"] if not spec["key"].startswith("generic:")
                else state["intent"].get("category") or "other"
            )
            state["item_spec"] = {"key": spec["key"], "label": spec["label"], "plural": spec["plural"]}
            state["discovery"] = {
                "status": "no_providers",
                "providers_count": 0,
                "source": "simulation",
                "fallback_used": False,
                "fallback_reason": "Simulated no providers found",
                "providers": [],
            }
            state["providers"] = []
        else:
            state = discovery_agent.run(state)

        self._finish_search_location_country(state)

        discovery_trace_output = {
            "status": state["discovery"]["status"],
            "providers_count": state["discovery"].get("providers_count", 0),
            "source": state["discovery"].get("source"),
            "fallback_used": state["discovery"].get("fallback_used"),
            "fallback_reason": state["discovery"].get("fallback_reason"),
            "request_category": state.get("request_category"),
            "item_spec": state.get("item_spec"),
            "resolved_location": state["discovery"].get("resolved_location"),
            "search": state["discovery"].get("search"),
            "providers": [
                {
                    "name": p.get("name"),
                    "distance_km": p.get("distance_km"),
                    "distance_type": p.get("distance_type"),
                    "evidence": p.get("evidence"),
                }
                for p in state["discovery"].get("providers", [])
            ],
        }

        state["agent_trace"].append(
            make_trace(
                step_name="discovery",
                input_data={
                    "service_type": state["intent"].get("service_type"),
                    "search_item": state["intent"].get("search_item"),
                    "category": state["intent"].get("category"),
                    "location": state["intent"].get("location"),
                    "city": state["intent"].get("city"),
                    "search_location_source": (state.get("search_location") or {}).get("source"),
                },
                output_data=discovery_trace_output,
                tool_called=(
                    "mock_provider_dataset"
                    if state["discovery"].get("fallback_used")
                    else "google_places_text_search + osrm_route_table"
                    if state["discovery"].get("source") == "google_places"
                    else "geoapify_geocoding_api + geoapify_places_api + geoapify_route_matrix_api"
                ),
                start_time=discovery_start,
                trace_type="tool_execution",
            )
        )

        discovery_status = state["discovery"]["status"]

        if discovery_status in ("location_unresolved", "skipped"):
            # Defensive: the orchestrator resolves the location before discovery, so
            # discovery should never report this.
            location = state["intent"].get("location")
            return self._clarification(
                state,
                sl.LOCATION_AMBIGUOUS if location else sl.LOCATION_MISSING,
                f"We couldn't find \"{location}\". Could you share the main area name, "
                f"a nearby landmark or the city?"
                if location else sl.LOCATION_MISSING_QUESTION,
            )

        if discovery_status == "search_unavailable":
            return self._search_unavailable(state, state["discovery"].get("unavailable_reason"))

        if discovery_status == "no_providers":
            state["pipeline_status"] = "no_providers"
            state["fallback_response"] = self._no_providers_response(state)
            return state

        # 4. Matching Agent
        matching_start = time.time()
        state = matching_agent.run(state)

        selected = state["matching"].get("selected_provider")

        matching_trace_output = {
            "status": state["matching"]["status"],
            "selected_provider": selected.get("name") if selected else None,
            "matching_score": selected.get("final_matching_score") if selected else None,
            "decision_factors": state["matching"].get("decision_factors", []),
            "summary": state["matching"].get("ranking_summary"),
        }
        if state["matching"].get("recommendation_trace") is not None:
            matching_trace_output["recommendation"] = state["matching"]["recommendation_trace"]
        recs = state["matching"].get("recommendations")
        if recs:
            names = {p.get("place_id"): p.get("name") for p in state["matching"].get("top_matches") or []}
            matching_trace_output["orders"] = {
                key: [names.get(pid) for pid in recs.get(key) or []]
                for key in ("order_best", "order_distance", "order_rating")
            }

        state["agent_trace"].append(
            make_trace(
                step_name="matching",
                input_data={
                    "providers_count": len(state.get("providers", []))
                },
                output_data=matching_trace_output,
                tool_called=(
                    "recommendation_agent ("
                    + (state["matching"]["recommendation_trace"].get("model") or "deterministic_fallback")
                    + ") + type_safety_net + balanced_score"
                    if state["matching"].get("recommendation_trace") is not None
                    else "weighted_provider_ranking_algorithm"
                ),
                start_time=matching_start,
                trace_type="decision",
            )
        )

        if state["matching"]["status"] != "provider_selected":
            state["pipeline_status"] = state["matching"]["status"]
            if state["pipeline_status"] == "no_providers":
                state["fallback_response"] = self._no_providers_response(state)
            return state

        # Food, retail and other places: show results only. No price estimate, no booking.
        if state.get("request_category") != "home_service":
            return self._results_without_pricing(
                state, "not_home_service", "Pricing and booking apply to home services only.")

        # The price estimate uses Pakistani rates in PKR. For any other or unknown
        # country no price is shown (no invented foreign rates, no currency guess).
        # The country is the search location's (for current location: from the
        # discovered places only).
        country = (state.get("search_location") or {}).get("country_code")
        if not pricing_supported(country):
            reason = "country_unknown" if not country else "country_not_supported"
            return self._results_without_pricing(
                state, reason,
                f"No price estimate: local rates are not available for country {country or 'unknown'}.")

        # 4. Pricing Agent
        pricing_start = time.time()
        state = pricing_agent.run(state)

        pricing_trace_output = {
            "status": state["pricing"]["status"],
            "provider_name": state["pricing"].get("provider_name"),
            "price": state["pricing"].get("price"),
            "price_range": state["pricing"].get("price_range"),
            "decision_factors": state["pricing"].get("decision_factors", []),
            "summary": state["pricing"].get("pricing_summary"),
        }

        state["agent_trace"].append(
            make_trace(
                step_name="pricing",
                input_data={
                    "provider": state["pricing"].get("provider_name")
                },
                output_data=pricing_trace_output,
                tool_called="adk_pricing_agent + calculate_service_price_tool",
                start_time=pricing_start,
                trace_type="calculation",
            )
        )

        state["pipeline_status"] = "awaiting_booking_confirmation"

        flags = state.get("simulation_flags", {})

        if flags.get("simulate_payment_failure"):
            state["pipeline_status"] = "payment_confirmation_failed"

            state["payment_fallback"] = {
                "status": "payment_confirmation_failed",
                "message": "Payment confirmation failed. Booking was not finalized.",
                "recommended_action": "Retry payment or switch to cash-on-service."
            }

            state["agent_trace"].append(
                make_trace(
                    step_name="payment_failure",
                    input_data={
                        "price": state["pricing"]["price"]
                    },
                    output_data=state["payment_fallback"],
                    tool_called="payment_confirmation_simulation",
                    start_time=time.time(),
                    trace_type="fallback",
                )
            )

        return state

    # ────────────────────────────────────────────────────────
    # Phase 2: Booking (Booking → Evidence → Lifecycle)
    # Called ONLY after user confirms via /api/book
    # ────────────────────────────────────────────────────────

    def run_booking(self, state: dict) -> dict:
        state.setdefault("agent_trace", [])

        # 5. Booking Agent
        booking_start = time.time()

        state = booking_agent.run(state)

        booking_trace_output = {
            "status": state["booking"]["status"],
            "booking_id": state["booking"].get("booking_id"),
            "booking_status": state["booking"].get(
                "booking_status"
            ),
            "eta_minutes": state["booking"].get(
                "estimated_eta_minutes"
            ),
            "database_inserted": state["booking"].get(
                "database_inserted"
            ),
            "scheduling": state["booking"].get("scheduling"),
            "summary": state["booking"].get(
                "booking_summary"
            ),
        }

        state["agent_trace"].append(
            make_trace(
                step_name="booking",
                input_data={
                    "provider": state["selected_provider"]["name"],
                    "price": state["pricing"]["price"],
                },
                output_data=booking_trace_output,
                tool_called=(
                    "adk_booking_agent + "
                    "supabase_booking_tool"
                ),
                start_time=booking_start,
                trace_type="worflow_execution",
            )
        )

        state["pipeline_status"] = "booking_confirmed"

        if state["booking"]["status"] == "booking_pending_local_fallback":
            state["pipeline_status"] = "booking_pending_local_fallback"
            return state

        if state["booking"]["booking_status"] == "pending_reschedule":
            state["pipeline_status"] = "pending_reschedule"
            return state

        evidence_start = time.time()

        state["completion_evidence"] = create_completion_evidence_placeholder(
            booking=state["booking"]
        )

        state["agent_trace"].append(
            make_trace(
                step_name="completion_evidence",
                input_data={
                    "booking_id": state["booking"]["booking_id"]
                },
                output_data=state["completion_evidence"],
                tool_called="service_completion_evidence_placeholder_tool",
                start_time=evidence_start,
                trace_type="workflow_execution",
            )
        )

        flags = state.get("simulation_flags", {})

        if flags.get("simulate_provider_cancellation"):
            cancellation_start = time.time()

            state["cancellation_fallback"] = (
                recover_from_provider_cancellation(state)
            )

            if state["cancellation_fallback"].get("replacement_provider"):
                replacement = state["cancellation_fallback"]["replacement_provider"]

                state["selected_provider"] = replacement

                state["booking"]["provider"] = {
                    "name": replacement.get("name"),
                    "rating": replacement.get("rating"),
                    "distance_km": replacement.get("distance_km"),
                }

                state["booking"]["booking_summary"] = (
                    f"Original provider cancelled. "
                    f"Booking reassigned to {replacement.get('name')}."
                )

                if state["booking"].get("notifications"):
                    state["booking"]["notifications"]["notifications"].append({
                        "booking_id": state["booking"].get("booking_id"),
                        "recipient_type": "user",
                        "channel": "in_app",
                        "title": "Provider reassigned",
                        "message": (
                            f"Original provider cancelled. "
                            f"Your booking has been reassigned to "
                            f"{replacement.get('name')}."
                        ),
                        "status": "simulated",
                        "database_inserted": False,
                    })

            state["pipeline_status"] = state["cancellation_fallback"]["status"]

            state["agent_trace"].append(
                make_trace(
                    step_name="provider_cancellation_recovery",
                    input_data={
                        "cancelled_provider": state["cancellation_fallback"].get(
                            "cancelled_provider"
                        ),
                        "original_booking_id": state.get("booking", {}).get(
                            "booking_id"
                        ),
                    },
                    output_data={
                        "status": state["cancellation_fallback"]["status"],
                        "replacement_provider": (
                            state["cancellation_fallback"]
                            .get("replacement_provider", {})
                            .get("name")
                            if state["cancellation_fallback"].get("replacement_provider")
                            else None
                        ),
                        "database_inserted": state["cancellation_fallback"].get(
                            "database_inserted"
                        ),
                        "message": state["cancellation_fallback"].get("message"),
                    },
                    tool_called="antigravity_provider_cancellation_recovery + waitlist_queue_tool",
                    start_time=cancellation_start,
                    trace_type="fallback",
                )
            )

            return state

        # 6. Lifecycle / Follow-up Simulation
        lifecycle_start = time.time()

        state["lifecycle"] = simulate_booking_lifecycle(
            booking=state["booking"]
        )

        lifecycle_trace_output = {
            "status": state["lifecycle"]["status"],
            "booking_id": state["lifecycle"]["booking_id"],
            "final_status": state["lifecycle"]["final_status"],
            "events_count": len(state["lifecycle"]["events"]),
            "summary": state["lifecycle"]["summary"],
        }

        state["agent_trace"].append(
            make_trace(
                step_name="lifecycle_followup",
                input_data={
                    "booking_id": state["booking"]["booking_id"],
                    "booking_status": state["booking"]["booking_status"],
                },
                output_data=lifecycle_trace_output,
                tool_called=(
                    "antigravity_lifecycle_orchestration + "
                    "supabase_booking_events_tool"
                ),
                start_time=lifecycle_start,
                trace_type="lifecycle"
            )
        )

        state["pipeline_status"] = "lifecycle_completed"

        return state


service_pipeline = ServisAIOrchestrationPipeline()
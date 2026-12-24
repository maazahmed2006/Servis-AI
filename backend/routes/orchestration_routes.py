from fastapi import APIRouter

from schemas.request_schemas import IntentRequest, BookRequest
from orchestration.service_pipeline import service_pipeline
from utils.response_formatter import format_orchestration_response

router = APIRouter(prefix="/api", tags=["orchestration"])


@router.post("/orchestrate")
def orchestrate(body: IntentRequest):
    initial_state = {
        "user_message": body.message,
        "user_id": body.user_id,
        "agent_trace": [],
        "simulation_flags": {
            "simulate_maps_failure": body.simulate_maps_failure,
            "simulate_no_providers": body.simulate_no_providers,
            "simulate_booking_failure": body.simulate_booking_failure,
            "simulate_payment_failure": body.simulate_payment_failure,
            "simulate_provider_cancellation": body.simulate_provider_cancellation,
        },
        # Read once by the orchestrator to resolve state["search_location"].
        # The GPS point is never persisted (bookings store only intent text).
        "location_request": {
            "use_current_location": body.use_current_location,
            "current_location": body.current_location.model_dump() if body.current_location else None,
            "region_hint": body.region_hint,
            "region_hint_source": body.region_hint_source,
        },
    }

    final_state = service_pipeline.run_pre_booking(initial_state)

    return format_orchestration_response(final_state)


@router.post("/book")
def book(body: BookRequest):
    """
    Phase 2: User-confirmed booking.
    Receives the pre-booking state and runs BookingAgent + Lifecycle.
    """
    state = {
        "user_id": body.user_id,
        "intent": body.intent,
        "selected_provider": body.selected_provider,
        "pricing": body.pricing,
        "agent_trace": body.agent_trace,
        "simulation_flags": body.simulation_flags,
        "matching": {"top_matches": body.top_matches},
    }

    final_state = service_pipeline.run_booking(state)

    return format_orchestration_response(final_state)
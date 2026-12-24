import logging

from fastapi import APIRouter, BackgroundTasks, Depends

from db import customer_store as store
from schemas.request_schemas import IntentRequest, BookRequest
from orchestration.service_pipeline import service_pipeline
from services import personalization
from utils.auth import AuthUser, optional_user
from utils.response_formatter import format_orchestration_response

logger = logging.getLogger(__name__)

router = APIRouter(prefix="/api", tags=["orchestration"])


def _client_or_none():
    try:
        return store.get_client()
    except store.StorageUnavailable:
        return None


def _write_history(client, row: dict) -> None:
    """Best effort; runs after the response is sent."""
    try:
        store.insert_history(client, row)
    except Exception as exc:
        logger.warning("Search history write skipped (%s).", type(exc).__name__)


def _personalize(response: dict, final_state: dict, user: AuthUser | None, query_text: str,
                 background: BackgroundTasks) -> None:
    """
    Adds community_rating, personal, personalization and order_for_you (CONTRACT.md).
    Never raises: a failure leaves the search response intact with these fields null.
    """
    try:
        client = _client_or_none()

        ratings = None
        if client is not None:
            try:
                ratings = store.community_ratings(client, personalization.response_place_ids(response))
            except store.StorageUnavailable:
                ratings = None
        personalization.apply_community(response, ratings)

        if user is None:
            personalization.apply_anonymous(response)
            return

        context = None
        if client is not None:
            try:
                context = store.load_user_context(client, user.id)
            except store.StorageUnavailable:
                context = None
        personalization.apply_personal(response, final_state, context)

        if client is not None:
            row = personalization.history_row(user.id, query_text, final_state, response)
            if row["query_text"]:
                background.add_task(_write_history, client, row)
    except Exception as exc:
        logger.warning("Personalization skipped (%s).", type(exc).__name__)
        try:
            for p in personalization.response_providers(response):
                p.setdefault("community_rating", None)
                p["personal"] = None
            response["personalization"] = None if user is None else {"applied": False, "notes": []}
            if isinstance(response.get("recommendations"), dict):
                response["recommendations"]["order_for_you"] = None
        except Exception:
            pass


@router.post("/orchestrate")
def orchestrate(body: IntentRequest, background: BackgroundTasks,
                user: AuthUser | None = Depends(optional_user)):
    initial_state = {
        "user_message": body.message,
        # A valid token's user wins over the body user_id.
        "user_id": user.id if user else body.user_id,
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

    response = format_orchestration_response(final_state)
    _personalize(response, final_state, user, body.message, background)
    return response


@router.post("/book")
def book(body: BookRequest, user: AuthUser | None = Depends(optional_user)):
    """
    Phase 2: User-confirmed booking.
    Receives the pre-booking state and runs BookingAgent + Lifecycle.
    """
    state = {
        # A valid token's user wins over the body user_id (backward compatible without one).
        "user_id": user.id if user else body.user_id,
        "intent": body.intent,
        "selected_provider": body.selected_provider,
        "pricing": body.pricing,
        "agent_trace": body.agent_trace,
        "simulation_flags": body.simulation_flags,
        "matching": {"top_matches": body.top_matches},
    }

    final_state = service_pipeline.run_booking(state)

    return format_orchestration_response(final_state)

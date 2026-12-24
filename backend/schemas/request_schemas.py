import math
import re

from pydantic import BaseModel, Field, field_validator

# Device-side sources of region_hint. Unknown values are ignored (treated as null).
REGION_HINT_SOURCES = {"sim", "network", "locale"}


class CurrentLocation(BaseModel):
    """GPS point from the device. Out-of-range or non-finite lat/lng -> HTTP 422."""

    lat: float = Field(ge=-90, le=90, allow_inf_nan=False)
    lng: float = Field(ge=-180, le=180, allow_inf_nan=False)
    # Optional accuracy radius in metres. Negative or non-finite values (iOS reports
    # a negative accuracy for an invalid fix) are not an error; they become null.
    accuracy_m: float | None = None

    @field_validator("accuracy_m", mode="before")
    @classmethod
    def _accuracy(cls, value):
        if value is None or isinstance(value, bool):
            return None
        try:
            value = float(value)
        except (TypeError, ValueError):
            return None
        return value if math.isfinite(value) and value >= 0 else None


class IntentRequest(BaseModel):
    message: str
    user_id: str = "anonymous"

    simulate_maps_failure: bool = False
    simulate_no_providers: bool = False
    simulate_booking_failure: bool = False
    simulate_payment_failure: bool = False
    simulate_provider_cancellation: bool = False

    # Location priority (all optional; old clients keep working).
    use_current_location: bool = False
    current_location: CurrentLocation | None = None
    # ISO 3166-1 alpha-2 from the device (SIM, network or locale). A secondary
    # geographical bias only: never a filter and never the user's location.
    region_hint: str | None = None
    region_hint_source: str | None = None

    @field_validator("region_hint", mode="before")
    @classmethod
    def _region_hint(cls, value):
        if isinstance(value, str) and re.fullmatch(r"[A-Za-z]{2}", value.strip()):
            return value.strip().upper()
        return None  # ignored when not two letters

    @field_validator("region_hint_source", mode="before")
    @classmethod
    def _region_hint_source(cls, value):
        if isinstance(value, str) and value.strip().lower() in REGION_HINT_SOURCES:
            return value.strip().lower()
        return None


class FeedbackRequest(BaseModel):
    booking_id: str
    rating: int
    feedback_text: str


class BookRequest(BaseModel):
    user_id: str = "anonymous"
    intent: dict
    selected_provider: dict
    pricing: dict
    agent_trace: list = []
    simulation_flags: dict = {}
    top_matches: list = []


class SelectSlotRequest(BaseModel):
    selected_slot: str

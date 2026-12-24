"""Request bodies for the customer-feature routes (CONTRACT.md v1)."""

from typing import Literal

from pydantic import BaseModel, ConfigDict, Field, field_validator

MAX_PLACE_ID = 512
MAX_TEXT_FIELD = 500
MAX_URL = 2048
MAX_QUERY = 2000

REPORT_REASONS = ("incorrect_phone", "incorrect_address", "permanently_closed",
                  "incorrect_category", "duplicate_listing")
VERDICTS = ("relevant", "partly_relevant", "not_suitable")


def _blank_to_none(value):
    if isinstance(value, str):
        value = value.strip()
        return value or None
    return value


class _Body(BaseModel):
    # Unknown keys (e.g. extra provider fields from the results) are ignored.
    model_config = ConfigDict(extra="ignore")


class ProviderRef(_Body):
    place_id: str = Field(min_length=1, max_length=MAX_PLACE_ID)
    name: str = Field(min_length=1, max_length=MAX_TEXT_FIELD)
    category_label: str | None = Field(default=None, max_length=MAX_TEXT_FIELD)
    address: str | None = Field(default=None, max_length=MAX_TEXT_FIELD)
    phone: str | None = Field(default=None, max_length=64)
    phone_dial: str | None = Field(default=None, max_length=64)
    website: str | None = Field(default=None, max_length=MAX_URL)
    maps_url: str | None = Field(default=None, max_length=MAX_URL)
    rating: float | None = Field(default=None, ge=0, le=5, allow_inf_nan=False)
    rating_count: int | None = Field(default=None, ge=0)
    source: str = Field(default="google_places", max_length=64)

    @field_validator("place_id", "name", mode="before")
    @classmethod
    def _strip_required(cls, value):
        return value.strip() if isinstance(value, str) else value

    @field_validator("category_label", "address", "phone", "phone_dial", "website", "maps_url", mode="before")
    @classmethod
    def _strip_optional(cls, value):
        return _blank_to_none(value)

    @field_validator("source", mode="before")
    @classmethod
    def _source(cls, value):
        return _blank_to_none(value) or "google_places"


class FavoritePut(_Body):
    provider: ProviderRef
    notes: str | None = Field(default=None, max_length=1000)


class FavoritePatch(_Body):
    notes: str = Field(max_length=1000)


Score = int | None


class ReviewPut(_Body):
    provider: ProviderRef
    overall: int = Field(ge=1, le=5)
    quality: int | None = Field(default=None, ge=1, le=5)
    professionalism: int | None = Field(default=None, ge=1, le=5)
    punctuality: int | None = Field(default=None, ge=1, le=5)
    pricing_fairness: int | None = Field(default=None, ge=1, le=5)
    problem_resolved: bool | None = None
    body: str | None = Field(default=None, max_length=2000)

    @field_validator("overall", "quality", "professionalism", "punctuality", "pricing_fairness", mode="before")
    @classmethod
    def _no_bool_or_float(cls, value):
        # Ratings are whole numbers; reject True/False and 4.5 instead of coercing.
        if isinstance(value, bool) or (isinstance(value, float) and not value.is_integer()):
            raise ValueError("rating must be an integer 1-5")
        return value


class SavedSearchCreate(_Body):
    query_text: str = Field(min_length=1, max_length=MAX_QUERY)
    label: str | None = Field(default=None, max_length=200)

    @field_validator("query_text", mode="before")
    @classmethod
    def _query(cls, value):
        return value.strip() if isinstance(value, str) else value

    @field_validator("label", mode="before")
    @classmethod
    def _label(cls, value):
        return _blank_to_none(value)


class RecommendationFeedbackCreate(_Body):
    query_text: str = Field(min_length=1, max_length=MAX_QUERY)
    service_type: str | None = Field(default=None, max_length=MAX_TEXT_FIELD)
    location_text: str | None = Field(default=None, max_length=MAX_TEXT_FIELD)
    verdict: Literal["relevant", "partly_relevant", "not_suitable"]
    comment: str | None = Field(default=None, max_length=1000)
    place_ids: list[str] = Field(default_factory=list, max_length=20)

    @field_validator("query_text", mode="before")
    @classmethod
    def _query(cls, value):
        return value.strip() if isinstance(value, str) else value

    @field_validator("service_type", "location_text", "comment", mode="before")
    @classmethod
    def _optional(cls, value):
        return _blank_to_none(value)

    @field_validator("place_ids")
    @classmethod
    def _place_ids(cls, value):
        out = []
        for pid in value:
            pid = pid.strip()
            if not pid or len(pid) > MAX_PLACE_ID:
                raise ValueError("invalid place_id")
            if pid not in out:
                out.append(pid)
        return out


class ProviderReportCreate(_Body):
    provider: ProviderRef
    reason: Literal["incorrect_phone", "incorrect_address", "permanently_closed",
                    "incorrect_category", "duplicate_listing"]
    details: str | None = Field(default=None, max_length=1000)

    @field_validator("details", mode="before")
    @classmethod
    def _details(cls, value):
        return _blank_to_none(value)


# ---------------------------------------------------------------------------
# POST /compare (stretch)
# ---------------------------------------------------------------------------

class CompareProvider(ProviderRef):
    distance_km: float | None = Field(default=None, ge=0, allow_inf_nan=False)
    price_range: dict | str | None = None
    services: list[str] | None = None
    open_now: bool | None = None
    community_rating: dict | None = None
    personal: dict | None = None


class CompareRequest(_Body):
    query_text: str | None = Field(default=None, max_length=MAX_QUERY)
    providers: list[CompareProvider] = Field(min_length=2, max_length=4)

    @field_validator("providers")
    @classmethod
    def _unique(cls, value):
        ids = [p.place_id for p in value]
        if len(set(ids)) != len(ids):
            raise ValueError("duplicate place_id")
        return value

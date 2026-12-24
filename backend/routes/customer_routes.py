"""
Customer features (CONTRACT.md v1): favorites, community reviews, search history,
saved searches, recommendation feedback and provider reports.

All routes need `Authorization: Bearer <Supabase access token>` except
GET /providers/{place_id}/reviews (token optional). Errors are {"detail": "<code>"}:
auth_required (401), not_found (404), invalid_input (422), storage_unavailable (503).
"""

from typing import Callable

from fastapi import APIRouter, Depends, HTTPException, Path, Query, Request, Response
from fastapi.exceptions import RequestValidationError
from fastapi.responses import JSONResponse
from fastapi.routing import APIRoute

from db import customer_store as store
from schemas.customer_schemas import (
    MAX_PLACE_ID,
    CompareRequest,
    FavoritePatch,
    FavoritePut,
    ProviderReportCreate,
    RecommendationFeedbackCreate,
    ReviewPut,
    SavedSearchCreate,
)
from utils.auth import AuthUser, optional_user, require_user


class ContractRoute(APIRoute):
    """Validation errors become 422 {"detail": "invalid_input"} (no echo of the input)."""

    def get_route_handler(self) -> Callable:
        handler = super().get_route_handler()

        async def route_handler(request: Request) -> Response:
            try:
                return await handler(request)
            except RequestValidationError:
                return JSONResponse(status_code=422, content={"detail": "invalid_input"})

        return route_handler


router = APIRouter(prefix="/api", tags=["customer"], route_class=ContractRoute)


def get_db():
    """The Supabase client. Overridden in tests with a fake."""
    return _storage(store.get_client)


def _storage(fn, *args):
    try:
        return fn(*args)
    except store.StorageUnavailable:
        raise HTTPException(status_code=503, detail="storage_unavailable")


def _invalid():
    return HTTPException(status_code=422, detail="invalid_input")


PlaceId = Path(min_length=1, max_length=MAX_PLACE_ID)
ItemId = Path(ge=1)


def _check_place(place_id: str, provider_place_id: str) -> str:
    place_id = place_id.strip()
    if not place_id or place_id != provider_place_id:
        raise _invalid()
    return place_id


# ---------------------------------------------------------------------------
# Favorites
# ---------------------------------------------------------------------------

@router.get("/favorites")
def list_favorites(user: AuthUser = Depends(require_user), db=Depends(get_db)):
    return {"items": _storage(store.list_favorites, db, user.id)}


@router.put("/favorites/{place_id}")
def put_favorite(body: FavoritePut, place_id: str = PlaceId,
                 user: AuthUser = Depends(require_user), db=Depends(get_db)):
    _check_place(place_id, body.provider.place_id)
    return _storage(store.upsert_favorite, db, user.id, body.provider, body.notes)


@router.patch("/favorites/{place_id}")
def patch_favorite(body: FavoritePatch, place_id: str = PlaceId,
                   user: AuthUser = Depends(require_user), db=Depends(get_db)):
    favorite = _storage(store.update_favorite_notes, db, user.id, place_id.strip(), body.notes)
    if favorite is None:
        raise HTTPException(status_code=404, detail="not_found")
    return favorite


@router.delete("/favorites/{place_id}")
def delete_favorite(place_id: str = PlaceId, user: AuthUser = Depends(require_user), db=Depends(get_db)):
    _storage(store.delete_favorite, db, user.id, place_id.strip())
    return {"deleted": True}


# ---------------------------------------------------------------------------
# Community reviews
# ---------------------------------------------------------------------------

@router.get("/providers/{place_id}/reviews")
def get_provider_reviews(place_id: str = PlaceId, user: AuthUser | None = Depends(optional_user),
                         db=Depends(get_db)):
    return _storage(store.provider_reviews, db, place_id.strip(), user.id if user else None)


@router.put("/providers/{place_id}/reviews/me")
def put_my_review(body: ReviewPut, place_id: str = PlaceId,
                  user: AuthUser = Depends(require_user), db=Depends(get_db)):
    _check_place(place_id, body.provider.place_id)
    return _storage(store.upsert_review, db, user.id, body)


@router.delete("/providers/{place_id}/reviews/me")
def delete_my_review(place_id: str = PlaceId, user: AuthUser = Depends(require_user), db=Depends(get_db)):
    _storage(store.delete_review, db, user.id, place_id.strip())
    return {"deleted": True}


@router.get("/me/reviews")
def list_my_reviews(user: AuthUser = Depends(require_user), db=Depends(get_db)):
    return {"items": _storage(store.my_reviews, db, user.id)}


# ---------------------------------------------------------------------------
# Search history (rows are written by POST /orchestrate)
# ---------------------------------------------------------------------------

@router.get("/history")
def list_history(limit: int = Query(50, ge=1, le=200), user: AuthUser = Depends(require_user),
                 db=Depends(get_db)):
    return {"items": _storage(store.list_history, db, user.id, limit)}


@router.delete("/history/{item_id}")
def delete_history_item(item_id: int = ItemId, user: AuthUser = Depends(require_user), db=Depends(get_db)):
    _storage(store.delete_history_item, db, user.id, item_id)
    return {"deleted": True}


@router.delete("/history")
def clear_history(user: AuthUser = Depends(require_user), db=Depends(get_db)):
    return {"deleted": _storage(store.clear_history, db, user.id)}


# ---------------------------------------------------------------------------
# Saved searches
# ---------------------------------------------------------------------------

@router.get("/saved-searches")
def list_saved_searches(user: AuthUser = Depends(require_user), db=Depends(get_db)):
    return {"items": _storage(store.list_saved_searches, db, user.id)}


@router.post("/saved-searches")
def create_saved_search(body: SavedSearchCreate, user: AuthUser = Depends(require_user), db=Depends(get_db)):
    return _storage(store.create_saved_search, db, user.id, body.query_text, body.label)


@router.delete("/saved-searches/{item_id}")
def delete_saved_search(item_id: int = ItemId, user: AuthUser = Depends(require_user), db=Depends(get_db)):
    _storage(store.delete_saved_search, db, user.id, item_id)
    return {"deleted": True}


# ---------------------------------------------------------------------------
# Recommendation feedback and provider reports
# ---------------------------------------------------------------------------

@router.post("/recommendation-feedback")
def create_recommendation_feedback(body: RecommendationFeedbackCreate, user: AuthUser = Depends(require_user),
                                   db=Depends(get_db)):
    return _storage(store.create_recommendation_feedback, db, user.id, body)


@router.get("/recommendation-feedback")
def list_recommendation_feedback(user: AuthUser = Depends(require_user), db=Depends(get_db)):
    return {"items": _storage(store.list_recommendation_feedback, db, user.id)}


@router.post("/providers/{place_id}/reports")
def create_report(body: ProviderReportCreate, place_id: str = PlaceId,
                  user: AuthUser = Depends(require_user), db=Depends(get_db)):
    _check_place(place_id, body.provider.place_id)
    return _storage(store.create_report, db, user.id, body)


# ---------------------------------------------------------------------------
# AI comparison (stretch). Token required like the other new routes; no storage access.
# ---------------------------------------------------------------------------

@router.post("/compare")
def compare_providers(body: CompareRequest, user: AuthUser = Depends(require_user)):
    from services import compare
    return compare.compare(body.providers, body.query_text)

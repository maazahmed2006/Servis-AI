"""
Supabase access for the customer features (tables from db/migrations/002_customer_features.sql).

Every function takes the Supabase client as its first argument so tests can pass a fake.
Any Supabase / network failure raises StorageUnavailable; callers map it to
HTTP 503 {"detail": "storage_unavailable"} or skip the feature. Exception text is never
returned to clients (it is logged by type only).
"""

import logging
from datetime import datetime, timezone

logger = logging.getLogger(__name__)

DEFAULT_AUTHOR = "Servis AI user"
REVIEW_SCORE_FIELDS = ("quality", "professionalism", "punctuality", "pricing_fairness")
MAX_REVIEW_ITEMS = 50
MAX_SUMMARY_ROWS = 1000


class StorageUnavailable(Exception):
    pass


def get_client():
    """The shared Supabase client (db/supabase_client.py). Raises StorageUnavailable if it cannot load."""
    try:
        from db.supabase_client import supabase
    except Exception as exc:  # missing / invalid SUPABASE_URL or key, import error
        logger.warning("Supabase client unavailable (%s).", type(exc).__name__)
        raise StorageUnavailable("client") from exc
    return supabase


def now_iso() -> str:
    return datetime.now(timezone.utc).isoformat()


def execute(query, what: str = "query"):
    """Run a postgrest query; return its rows (list)."""
    try:
        response = query.execute()
    except Exception as exc:
        logger.warning("Supabase %s failed (%s).", what, type(exc).__name__)
        raise StorageUnavailable(what) from exc
    data = getattr(response, "data", None)
    if data is None:
        return []
    return data if isinstance(data, list) else [data]


# ---------------------------------------------------------------------------
# Shared helpers
# ---------------------------------------------------------------------------

def community_ratings(client, place_ids: list) -> dict:
    """{place_id: {"average": float|None, "count": int}} for every requested id (one query)."""
    ids = sorted({str(p) for p in place_ids if p})
    if not ids:
        return {}
    rows = execute(
        client.table("provider_reviews").select("place_id,overall").in_("place_id", ids),
        "community_ratings",
    )
    sums: dict = {pid: [0, 0] for pid in ids}
    for row in rows:
        pid = row.get("place_id")
        overall = row.get("overall")
        if pid in sums and isinstance(overall, (int, float)):
            sums[pid][0] += overall
            sums[pid][1] += 1
    return {pid: {"average": round(total / count, 1) if count else None, "count": count}
            for pid, (total, count) in sums.items()}


def usernames(client, user_ids: list) -> dict:
    """{user_id: username}. Best effort: a failure returns {} (authors show the default name)."""
    ids = sorted({str(u) for u in user_ids if u})
    if not ids:
        return {}
    try:
        rows = execute(client.table("profiles").select("id,username").in_("id", ids), "profiles")
    except StorageUnavailable:
        return {}
    return {str(r["id"]): r["username"] for r in rows
            if r.get("id") and isinstance(r.get("username"), str) and r["username"].strip()}


def provider_snapshot(provider) -> dict:
    return provider.model_dump()


# ---------------------------------------------------------------------------
# Favorites
# ---------------------------------------------------------------------------

def _favorite_row(user_id: str, provider) -> dict:
    return {
        "user_id": user_id,
        "place_id": provider.place_id,
        "name": provider.name,
        "category_label": provider.category_label,
        "address": provider.address,
        "phone": provider.phone,
        "phone_dial": provider.phone_dial,
        "website": provider.website,
        "maps_url": provider.maps_url,
        "external_rating": provider.rating,
        "external_rating_count": provider.rating_count,
        "source": provider.source,
        "updated_at": now_iso(),
    }


def format_favorite(row: dict, my_rating, community: dict | None) -> dict:
    return {
        "id": row.get("id"),
        "place_id": row.get("place_id"),
        "name": row.get("name"),
        "category_label": row.get("category_label"),
        "address": row.get("address"),
        "phone": row.get("phone"),
        "phone_dial": row.get("phone_dial"),
        "website": row.get("website"),
        "maps_url": row.get("maps_url"),
        "external_rating": row.get("external_rating"),
        "external_rating_count": row.get("external_rating_count"),
        "source": row.get("source") or "google_places",
        "notes": row.get("notes") or "",
        "my_rating": my_rating,
        "community_rating": community or {"average": None, "count": 0},
        "created_at": row.get("created_at"),
        "updated_at": row.get("updated_at"),
    }


def _my_ratings(client, user_id: str, place_ids: list) -> dict:
    if not place_ids:
        return {}
    rows = execute(
        client.table("provider_reviews").select("place_id,overall")
        .eq("user_id", user_id).in_("place_id", sorted(set(place_ids))),
        "my_ratings",
    )
    return {r["place_id"]: r.get("overall") for r in rows if r.get("place_id")}


def _decorate_favorites(client, user_id: str, rows: list) -> list:
    ids = [r["place_id"] for r in rows if r.get("place_id")]
    mine = _my_ratings(client, user_id, ids)
    community = community_ratings(client, ids)
    return [format_favorite(r, mine.get(r.get("place_id")), community.get(r.get("place_id"))) for r in rows]


def list_favorites(client, user_id: str) -> list:
    rows = execute(
        client.table("favorites").select("*").eq("user_id", user_id).order("created_at", desc=True),
        "list_favorites",
    )
    return _decorate_favorites(client, user_id, rows)


def get_favorite_row(client, user_id: str, place_id: str) -> dict | None:
    rows = execute(
        client.table("favorites").select("*").eq("user_id", user_id).eq("place_id", place_id).limit(1),
        "get_favorite",
    )
    return rows[0] if rows else None


def upsert_favorite(client, user_id: str, provider, notes: str | None) -> dict:
    row = _favorite_row(user_id, provider)
    if notes is not None:
        row["notes"] = notes
    # Columns absent from the payload (notes, created_at) keep their stored values on conflict.
    execute(client.table("favorites").upsert(row, on_conflict="user_id,place_id"), "upsert_favorite")
    saved = get_favorite_row(client, user_id, provider.place_id)
    if not saved:
        raise StorageUnavailable("upsert_favorite")
    return _decorate_favorites(client, user_id, [saved])[0]


def update_favorite_notes(client, user_id: str, place_id: str, notes: str) -> dict | None:
    rows = execute(
        client.table("favorites").update({"notes": notes, "updated_at": now_iso()})
        .eq("user_id", user_id).eq("place_id", place_id),
        "update_favorite",
    )
    if not rows:
        return None
    return _decorate_favorites(client, user_id, rows[:1])[0]


def delete_favorite(client, user_id: str, place_id: str) -> None:
    execute(client.table("favorites").delete().eq("user_id", user_id).eq("place_id", place_id),
            "delete_favorite")


# ---------------------------------------------------------------------------
# Reviews
# ---------------------------------------------------------------------------

def format_review(row: dict, viewer_id: str | None, names: dict) -> dict:
    author = row.get("user_id")
    return {
        "id": row.get("id"),
        "place_id": row.get("place_id"),
        "provider_name": row.get("provider_name"),
        "category_label": row.get("category_label"),
        "author_name": names.get(str(author)) or DEFAULT_AUTHOR,
        "is_mine": bool(viewer_id) and str(author) == str(viewer_id),
        "overall": row.get("overall"),
        "quality": row.get("quality"),
        "professionalism": row.get("professionalism"),
        "punctuality": row.get("punctuality"),
        "pricing_fairness": row.get("pricing_fairness"),
        "problem_resolved": row.get("problem_resolved"),
        "body": row.get("body") or "",
        "verification": "self_reported",
        "created_at": row.get("created_at"),
        "updated_at": row.get("updated_at"),
    }


def _avg(values: list):
    values = [v for v in values if isinstance(v, (int, float)) and not isinstance(v, bool)]
    return round(sum(values) / len(values), 1) if values else None


def review_summary(rows: list) -> dict:
    summary = {
        "average": _avg([r.get("overall") for r in rows]),
        "count": len(rows),
        "resolved_yes": sum(1 for r in rows if r.get("problem_resolved") is True),
        "resolved_no": sum(1 for r in rows if r.get("problem_resolved") is False),
    }
    for field in REVIEW_SCORE_FIELDS:
        summary[field] = _avg([r.get(field) for r in rows])
    return summary


def provider_reviews(client, place_id: str, viewer_id: str | None) -> dict:
    rows = execute(
        client.table("provider_reviews").select("*").eq("place_id", place_id)
        .order("created_at", desc=True).limit(MAX_SUMMARY_ROWS),
        "provider_reviews",
    )
    items_rows = rows[:MAX_REVIEW_ITEMS]
    mine_row = next((r for r in rows if viewer_id and str(r.get("user_id")) == str(viewer_id)), None)
    names = usernames(client, [r.get("user_id") for r in items_rows] + ([viewer_id] if mine_row else []))
    return {
        "summary": review_summary(rows),
        "items": [format_review(r, viewer_id, names) for r in items_rows],
        "my_review": format_review(mine_row, viewer_id, names) if mine_row else None,
    }


def upsert_review(client, user_id: str, body) -> dict:
    row = {
        "user_id": user_id,
        "place_id": body.provider.place_id,
        "provider_name": body.provider.name,
        "category_label": body.provider.category_label,
        "overall": body.overall,
        # PUT replaces the whole review: omitted optional fields are cleared.
        "quality": body.quality,
        "professionalism": body.professionalism,
        "punctuality": body.punctuality,
        "pricing_fairness": body.pricing_fairness,
        "problem_resolved": body.problem_resolved,
        "body": body.body or "",
        "verification": "self_reported",
        "updated_at": now_iso(),
    }
    execute(client.table("provider_reviews").upsert(row, on_conflict="user_id,place_id"), "upsert_review")
    rows = execute(
        client.table("provider_reviews").select("*").eq("user_id", user_id)
        .eq("place_id", body.provider.place_id).limit(1),
        "get_review",
    )
    if not rows:
        raise StorageUnavailable("upsert_review")
    return format_review(rows[0], user_id, usernames(client, [user_id]))


def delete_review(client, user_id: str, place_id: str) -> None:
    execute(client.table("provider_reviews").delete().eq("user_id", user_id).eq("place_id", place_id),
            "delete_review")


def my_reviews(client, user_id: str) -> list:
    rows = execute(
        client.table("provider_reviews").select("*").eq("user_id", user_id).order("created_at", desc=True),
        "my_reviews",
    )
    names = usernames(client, [user_id]) if rows else {}
    return [format_review(r, user_id, names) for r in rows]


# ---------------------------------------------------------------------------
# Search history
# ---------------------------------------------------------------------------

HISTORY_FIELDS = "id,query_text,service_type,location_text,status,created_at"


def list_history(client, user_id: str, limit: int) -> list:
    return execute(
        client.table("search_history").select(HISTORY_FIELDS).eq("user_id", user_id)
        .order("created_at", desc=True).limit(limit),
        "list_history",
    )


def delete_history_item(client, user_id: str, item_id: int) -> None:
    execute(client.table("search_history").delete().eq("user_id", user_id).eq("id", item_id),
            "delete_history_item")


def clear_history(client, user_id: str) -> int:
    rows = execute(client.table("search_history").delete().eq("user_id", user_id), "clear_history")
    return len(rows)


def insert_history(client, row: dict) -> None:
    execute(client.table("search_history").insert(row), "insert_history")


# ---------------------------------------------------------------------------
# Saved searches
# ---------------------------------------------------------------------------

SAVED_FIELDS = "id,query_text,label,created_at"


def list_saved_searches(client, user_id: str) -> list:
    return execute(
        client.table("saved_searches").select(SAVED_FIELDS).eq("user_id", user_id)
        .order("created_at", desc=True),
        "list_saved_searches",
    )


def _find_saved(client, user_id: str, query_text: str):
    rows = execute(
        client.table("saved_searches").select(SAVED_FIELDS).eq("user_id", user_id)
        .eq("query_text", query_text).limit(1),
        "find_saved_search",
    )
    return rows[0] if rows else None


def create_saved_search(client, user_id: str, query_text: str, label: str | None) -> dict:
    existing = _find_saved(client, user_id, query_text)
    if existing:
        return existing
    try:
        rows = execute(
            client.table("saved_searches").insert({"user_id": user_id, "query_text": query_text, "label": label}),
            "create_saved_search",
        )
    except StorageUnavailable:
        # A concurrent insert may have hit the unique constraint; return that row if so.
        existing = _find_saved(client, user_id, query_text)
        if existing:
            return existing
        raise
    row = rows[0] if rows else _find_saved(client, user_id, query_text)
    if not row:
        raise StorageUnavailable("create_saved_search")
    return {k: row.get(k) for k in ("id", "query_text", "label", "created_at")}


def delete_saved_search(client, user_id: str, item_id: int) -> None:
    execute(client.table("saved_searches").delete().eq("user_id", user_id).eq("id", item_id),
            "delete_saved_search")


# ---------------------------------------------------------------------------
# Recommendation feedback and provider reports
# ---------------------------------------------------------------------------

def create_recommendation_feedback(client, user_id: str, body) -> dict:
    rows = execute(
        client.table("recommendation_feedback").insert({
            "user_id": user_id,
            "query_text": body.query_text,
            "service_type": body.service_type,
            "location_text": body.location_text,
            "verdict": body.verdict,
            "comment": body.comment,
            "place_ids": body.place_ids,
        }),
        "create_recommendation_feedback",
    )
    if not rows:
        raise StorageUnavailable("create_recommendation_feedback")
    return {"id": rows[0].get("id"), "verdict": rows[0].get("verdict"), "created_at": rows[0].get("created_at")}


def list_recommendation_feedback(client, user_id: str) -> list:
    return execute(
        client.table("recommendation_feedback").select("id,query_text,verdict,comment,created_at")
        .eq("user_id", user_id).order("created_at", desc=True),
        "list_recommendation_feedback",
    )


def create_report(client, user_id: str, body) -> dict:
    rows = execute(
        client.table("provider_reports").insert({
            "user_id": user_id,
            "place_id": body.provider.place_id,
            "provider_name": body.provider.name,
            "provider_snapshot": provider_snapshot(body.provider),
            "reason": body.reason,
            "details": body.details,
            "status": "open",
        }),
        "create_report",
    )
    if not rows:
        raise StorageUnavailable("create_report")
    return {"id": rows[0].get("id"), "status": rows[0].get("status") or "open"}


# ---------------------------------------------------------------------------
# Personalization context for /orchestrate
# ---------------------------------------------------------------------------

HISTORY_CONTEXT_LIMIT = 50


def load_user_context(client, user_id: str) -> dict:
    """The user's favorites (place ids), own ratings and recent history. Raises StorageUnavailable."""
    favorites = execute(
        client.table("favorites").select("place_id").eq("user_id", user_id), "context_favorites")
    reviews = execute(
        client.table("provider_reviews").select("place_id,overall").eq("user_id", user_id), "context_reviews")
    history = execute(
        client.table("search_history").select("service_type,location_text,created_at").eq("user_id", user_id)
        .order("created_at", desc=True).limit(HISTORY_CONTEXT_LIMIT),
        "context_history",
    )
    return {
        "saved_place_ids": {r["place_id"] for r in favorites if r.get("place_id")},
        "my_ratings": {r["place_id"]: r.get("overall") for r in reviews if r.get("place_id")},
        "history": history,
    }

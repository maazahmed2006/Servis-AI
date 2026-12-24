"""
Supabase access-token verification for FastAPI routes.

`require_user`  -> AuthUser or HTTP 401 {"detail": "auth_required"}
`optional_user` -> AuthUser or None (missing / invalid token = anonymous)

The token is checked with the existing Supabase client (`auth.get_user(token)`).
Verified users are cached in memory for a few minutes, keyed by a SHA-256 hash of
the token. The token itself is never logged or stored.
"""

import hashlib
import logging
import os
import threading
import time
from dataclasses import dataclass

from fastapi import Depends, HTTPException, Request

logger = logging.getLogger(__name__)

AUTH_CACHE_TTL_SECONDS = float(os.getenv("AUTH_CACHE_TTL_SECONDS", "300"))
_CACHE_MAX_ENTRIES = 2048


@dataclass(frozen=True)
class AuthUser:
    id: str
    email: str | None = None


class AuthUnavailable(Exception):
    """Supabase Auth could not be reached (network error, 5xx)."""


_cache: dict[str, tuple[float, AuthUser]] = {}
_cache_lock = threading.Lock()


def _token_key(token: str) -> str:
    return hashlib.sha256(token.encode("utf-8")).hexdigest()


def clear_cache() -> None:
    with _cache_lock:
        _cache.clear()


def _cache_get(key: str) -> AuthUser | None:
    now = time.monotonic()
    with _cache_lock:
        hit = _cache.get(key)
        if not hit:
            return None
        if hit[0] <= now:
            _cache.pop(key, None)
            return None
        return hit[1]


def _cache_put(key: str, user: AuthUser) -> None:
    now = time.monotonic()
    with _cache_lock:
        if len(_cache) >= _CACHE_MAX_ENTRIES:
            for k in [k for k, (exp, _) in _cache.items() if exp <= now]:
                _cache.pop(k, None)
            if len(_cache) >= _CACHE_MAX_ENTRIES:
                _cache.clear()
        _cache[key] = (now + AUTH_CACHE_TTL_SECONDS, user)


def _get_client():
    from db.supabase_client import supabase
    return supabase


def _fetch_user(token: str) -> AuthUser | None:
    """AuthUser for a valid token, None for an invalid one. Raises AuthUnavailable."""
    try:
        from supabase_auth.errors import AuthError, AuthRetryableError
    except ImportError:  # pragma: no cover - older client layout
        AuthError = AuthRetryableError = ()  # type: ignore[assignment]

    try:
        response = _get_client().auth.get_user(token)
    except Exception as exc:
        if AuthRetryableError and isinstance(exc, AuthRetryableError):
            raise AuthUnavailable() from exc
        if AuthError and isinstance(exc, AuthError):
            return None
        logger.warning("Supabase auth check failed (%s).", type(exc).__name__)
        raise AuthUnavailable() from exc

    user = getattr(response, "user", None)
    user_id = getattr(user, "id", None)
    if not user_id:
        return None
    return AuthUser(id=str(user_id), email=getattr(user, "email", None))


def verify_token(token: str) -> AuthUser | None:
    """Cached token check. None = invalid. Raises AuthUnavailable."""
    key = _token_key(token)
    cached = _cache_get(key)
    if cached:
        return cached
    user = _fetch_user(token)
    if user:
        _cache_put(key, user)
    return user


def bearer_token(request: Request) -> str | None:
    header = request.headers.get("authorization") or ""
    scheme, _, value = header.partition(" ")
    if scheme.lower() != "bearer":
        return None
    value = value.strip()
    return value or None


def optional_user(request: Request) -> AuthUser | None:
    token = bearer_token(request)
    if not token:
        return None
    try:
        return verify_token(token)
    except AuthUnavailable:
        return None


def require_user(request: Request) -> AuthUser:
    token = bearer_token(request)
    if not token:
        raise HTTPException(status_code=401, detail="auth_required")
    try:
        user = verify_token(token)
    except AuthUnavailable:
        raise HTTPException(status_code=503, detail="storage_unavailable")
    if not user:
        raise HTTPException(status_code=401, detail="auth_required")
    return user


OptionalUser = Depends(optional_user)
RequiredUser = Depends(require_user)

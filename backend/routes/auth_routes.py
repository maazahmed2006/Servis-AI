"""
POST /api/auth/signup (CONTRACT.md "Sign-up without email confirmation").

Creates a confirmed user with the Supabase admin API (service-role client), so no
confirmation email is sent. The client then signs in with signInWithPassword.

Responses: 201 {"user_id", "email"}; 409 email_exists; 422 invalid_email | weak_password |
invalid_input; 429 too_many_requests; 503 storage_unavailable.

The request body is parsed here (not by a Pydantic model) so a rejected request is
never echoed back, and the password is never logged or returned. Existing accounts
are never modified: only admin.create_user is called.
"""

import logging
import threading
import time
from collections import deque

from fastapi import APIRouter, Depends, Request
from fastapi.responses import JSONResponse
from starlette.concurrency import run_in_threadpool

from db import customer_store as store

logger = logging.getLogger(__name__)

router = APIRouter(prefix="/api/auth", tags=["auth"])

PASSWORD_MIN_LENGTH = 8
USERNAME_MAX_LENGTH = 64
EMAIL_MAX_LENGTH = 320
RATE_LIMIT_REQUESTS = 10
RATE_LIMIT_WINDOW_SECONDS = 600.0
_RATE_MAX_IPS = 10000

# Supabase Auth error codes.
_EXISTS_CODES = {"email_exists", "user_already_exists"}
_WEAK_CODES = {"weak_password"}
_BAD_EMAIL_CODES = {"email_address_invalid"}


class RateLimiter:
    """In-memory sliding window per key (client IP). Per process; resets on restart."""

    def __init__(self, limit: int, window_seconds: float, clock=time.monotonic):
        self.limit, self.window, self.clock = limit, window_seconds, clock
        self._hits: dict[str, deque] = {}
        self._lock = threading.Lock()

    def allow(self, key: str) -> bool:
        now = self.clock()
        with self._lock:
            hits = self._hits.get(key)
            if hits is None:
                if len(self._hits) >= _RATE_MAX_IPS:
                    self._prune(now)
                hits = self._hits.setdefault(key, deque())
            while hits and hits[0] <= now - self.window:
                hits.popleft()
            if len(hits) >= self.limit:
                return False
            hits.append(now)
            return True

    def _prune(self, now: float) -> None:
        for k in [k for k, h in self._hits.items() if not h or h[-1] <= now - self.window]:
            self._hits.pop(k, None)
        if len(self._hits) >= _RATE_MAX_IPS:
            self._hits.clear()

    def reset(self) -> None:
        with self._lock:
            self._hits.clear()


signup_limiter = RateLimiter(RATE_LIMIT_REQUESTS, RATE_LIMIT_WINDOW_SECONDS)


def valid_email(email) -> bool:
    """Exactly one "@" with text on both sides (the contract's only email rule)."""
    if not isinstance(email, str) or len(email) > EMAIL_MAX_LENGTH:
        return False
    local, sep, domain = email.partition("@")
    return bool(sep) and "@" not in domain and bool(local.strip()) and bool(domain.strip())


def strong_password(password) -> bool:
    """At least 8 characters with an uppercase letter, a lowercase letter, a digit and a symbol."""
    if not isinstance(password, str) or len(password) < PASSWORD_MIN_LENGTH:
        return False
    return (any(c.isupper() for c in password)
            and any(c.islower() for c in password)
            and any(c.isdigit() for c in password)
            and any(not c.isalnum() and not c.isspace() for c in password))


def get_auth_admin():
    """Supabase Auth admin API of the service-role client. Overridden in tests."""
    try:
        return store.get_client().auth.admin
    except store.StorageUnavailable:
        return None


def _error(status: int, code: str) -> JSONResponse:
    return JSONResponse(status_code=status, content={"detail": code})


def _client_ip(request: Request) -> str:
    # The direct peer only: X-Forwarded-For is client-controlled unless a trusted proxy sets it.
    return request.client.host if request.client else "unknown"


def _map_auth_error(exc: Exception) -> JSONResponse:
    try:
        from supabase_auth.errors import AuthApiError, AuthRetryableError, AuthWeakPasswordError
    except ImportError:  # pragma: no cover - older client layout
        AuthApiError = AuthRetryableError = AuthWeakPasswordError = ()  # type: ignore[assignment]

    if AuthWeakPasswordError and isinstance(exc, AuthWeakPasswordError):
        return _error(422, "weak_password")
    if AuthApiError and isinstance(exc, AuthApiError) and not (
            AuthRetryableError and isinstance(exc, AuthRetryableError)):
        code = getattr(exc, "code", None)
        status = getattr(exc, "status", None)
        message = str(getattr(exc, "message", "") or "").lower()
        if code in _EXISTS_CODES or "already been registered" in message or "already exists" in message:
            return _error(409, "email_exists")
        if code in _WEAK_CODES:
            return _error(422, "weak_password")
        if code in _BAD_EMAIL_CODES:
            return _error(422, "invalid_email")
        if isinstance(status, int) and 400 <= status < 500:
            logger.warning("Signup rejected by Supabase Auth (status %s, code %s).", status, code)
            return _error(422, "invalid_input")
    logger.warning("Signup failed (%s).", type(exc).__name__)
    return _error(503, "storage_unavailable")


@router.post("/signup", status_code=201)
async def signup(request: Request, admin=Depends(get_auth_admin)):
    if not signup_limiter.allow(_client_ip(request)):
        return _error(429, "too_many_requests")

    try:
        body = await request.json()
    except Exception:
        return _error(422, "invalid_input")
    if not isinstance(body, dict):
        return _error(422, "invalid_input")

    email = body.get("email")
    email = email.strip() if isinstance(email, str) else email
    if not valid_email(email):
        return _error(422, "invalid_email")
    password = body.get("password")
    if not strong_password(password):
        return _error(422, "weak_password")
    username = body.get("username")
    if username is not None:
        if not isinstance(username, str) or len(username.strip()) > USERNAME_MAX_LENGTH:
            return _error(422, "invalid_input")
        username = username.strip() or None

    if admin is None:
        return _error(503, "storage_unavailable")

    attributes = {"email": email, "password": password, "email_confirm": True}
    if username:
        attributes["user_metadata"] = {"username": username}
    try:
        response = await run_in_threadpool(admin.create_user, attributes)
    except Exception as exc:
        return _map_auth_error(exc)

    user = getattr(response, "user", None)
    user_id = getattr(user, "id", None)
    if not user_id:
        logger.warning("Signup returned no user id.")
        return _error(503, "storage_unavailable")
    return JSONResponse(status_code=201,
                        content={"user_id": str(user_id), "email": getattr(user, "email", None) or email})

"""utils/auth.py: bearer parsing, Supabase token check (mocked), cache, 401 / 503 mapping."""

import sys
import unittest
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
sys.path.insert(0, str(Path(__file__).resolve().parent))

from fastapi import HTTPException  # noqa: E402
from starlette.requests import Request  # noqa: E402

from fakes import USER_A, TOKENS, FakeAuthClient  # noqa: E402
from utils import auth  # noqa: E402


def request(header=None):
    headers = [(b"authorization", header.encode())] if header is not None else []
    return Request({"type": "http", "method": "GET", "path": "/", "headers": headers})


class AuthTests(unittest.TestCase):
    def setUp(self):
        auth.clear_cache()
        self.client = FakeAuthClient(TOKENS)
        patcher = mock.patch.object(auth, "_get_client", return_value=self.client)
        patcher.start()
        self.addCleanup(patcher.stop)
        self.addCleanup(auth.clear_cache)

    def test_bearer_parsing(self):
        self.assertEqual(auth.bearer_token(request("Bearer token-a")), "token-a")
        self.assertEqual(auth.bearer_token(request("bearer   token-a ")), "token-a")
        for header in (None, "", "Bearer", "Bearer   ", "Basic abc", "token-a"):
            self.assertIsNone(auth.bearer_token(request(header)), header)

    def test_require_user_valid_token(self):
        user = auth.require_user(request("Bearer token-a"))
        self.assertEqual(user.id, USER_A)

    def test_require_user_missing_or_invalid_is_401(self):
        for header in (None, "Basic x", "Bearer nope"):
            with self.assertRaises(HTTPException) as ctx:
                auth.require_user(request(header))
            self.assertEqual((ctx.exception.status_code, ctx.exception.detail), (401, "auth_required"))

    def test_auth_service_down_is_503(self):
        with self.assertRaises(HTTPException) as ctx:
            auth.require_user(request("Bearer down"))
        self.assertEqual((ctx.exception.status_code, ctx.exception.detail), (503, "storage_unavailable"))
        self.assertIsNone(auth.optional_user(request("Bearer down")))

    def test_unexpected_client_error_is_unavailable(self):
        with mock.patch.object(auth, "_get_client", side_effect=ValueError("SUPABASE_URL missing")):
            self.assertIsNone(auth.optional_user(request("Bearer token-a")))
            with self.assertRaises(HTTPException) as ctx:
                auth.require_user(request("Bearer token-a"))
        self.assertEqual(ctx.exception.status_code, 503)

    def test_optional_user(self):
        self.assertIsNone(auth.optional_user(request()))
        self.assertIsNone(auth.optional_user(request("Bearer nope")))
        self.assertEqual(auth.optional_user(request("Bearer token-a")).id, USER_A)

    def test_valid_tokens_are_cached_invalid_are_not(self):
        auth.require_user(request("Bearer token-a"))
        auth.require_user(request("Bearer token-a"))
        self.assertEqual(self.client.auth.calls, 1)
        auth.optional_user(request("Bearer nope"))
        auth.optional_user(request("Bearer nope"))
        self.assertEqual(self.client.auth.calls, 3)

    def test_cache_does_not_store_raw_token(self):
        auth.require_user(request("Bearer token-a"))
        self.assertNotIn("token-a", auth._cache)
        self.assertTrue(all(len(k) == 64 for k in auth._cache))

    def test_cache_expiry(self):
        with mock.patch.object(auth, "AUTH_CACHE_TTL_SECONDS", 0):
            auth.require_user(request("Bearer token-a"))
            auth.require_user(request("Bearer token-a"))
        self.assertEqual(self.client.auth.calls, 2)


if __name__ == "__main__":
    unittest.main()

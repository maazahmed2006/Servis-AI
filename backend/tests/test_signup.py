"""
POST /api/auth/signup (routes/auth_routes.py) with a fake Supabase admin client. No network.
"""

import logging
import sys
import unittest
from pathlib import Path
from types import SimpleNamespace

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from fastapi.testclient import TestClient  # noqa: E402
from supabase_auth.errors import AuthApiError, AuthRetryableError  # noqa: E402

import main  # noqa: E402
from routes import auth_routes  # noqa: E402

GOOD_PASSWORD = "Secur3!pass"


class FakeAdmin:
    """auth.admin.create_user: refuses a second account for the same email, like Supabase."""

    def __init__(self, existing=("taken@example.com",)):
        self.users = {e: {"id": f"existing-{i}", "password": "OldPassw0rd!"} for i, e in enumerate(existing)}
        self.calls = []
        self.fail_with = None

    def create_user(self, attributes):
        self.calls.append(dict(attributes))
        if self.fail_with:
            raise self.fail_with
        email = attributes["email"].lower()
        if email in self.users:
            raise AuthApiError("A user with this email address has already been registered", 422, "email_exists")
        uid = f"new-{len(self.users)}"
        self.users[email] = {"id": uid, "password": attributes["password"]}
        return SimpleNamespace(user=SimpleNamespace(id=uid, email=email))

    # Methods that must never be called by signup.
    def update_user_by_id(self, *a, **k):  # pragma: no cover
        raise AssertionError("signup must not modify existing users")


class SignupTests(unittest.TestCase):
    def setUp(self):
        self.admin = FakeAdmin()
        main.app.dependency_overrides[auth_routes.get_auth_admin] = lambda: self.admin
        self.addCleanup(main.app.dependency_overrides.clear)
        auth_routes.signup_limiter.reset()
        self.addCleanup(auth_routes.signup_limiter.reset)
        self.client = TestClient(main.app)

    def post(self, body, **kw):
        return self.client.post("/api/auth/signup", json=body, **kw)

    def test_creates_confirmed_user_with_username(self):
        r = self.post({"email": "new@example.com", "password": GOOD_PASSWORD, "username": " hamza "})
        self.assertEqual(r.status_code, 201)
        self.assertEqual(r.json(), {"user_id": "new-1", "email": "new@example.com"})
        self.assertEqual(self.admin.calls, [{"email": "new@example.com", "password": GOOD_PASSWORD,
                                             "email_confirm": True, "user_metadata": {"username": "hamza"}}])

    def test_username_optional(self):
        r = self.post({"email": "a@b", "password": GOOD_PASSWORD})
        self.assertEqual(r.status_code, 201)
        self.assertNotIn("user_metadata", self.admin.calls[0])
        self.assertTrue(self.admin.calls[0]["email_confirm"])

    def test_existing_email_409_and_password_unchanged(self):
        r = self.post({"email": "taken@example.com", "password": GOOD_PASSWORD})
        self.assertEqual((r.status_code, r.json()), (409, {"detail": "email_exists"}))
        self.assertEqual(self.admin.users["taken@example.com"]["password"], "OldPassw0rd!")

    def test_email_rule(self):
        for email in ("", "no-at-sign", "@example.com", "user@", "a@b@c", " @ ", None, 42):
            r = self.post({"email": email, "password": GOOD_PASSWORD})
            self.assertEqual((r.status_code, r.json()), (422, {"detail": "invalid_email"}), email)
        for email in ("a@b", "x.y+z@example.co", "user@localhost"):
            self.assertTrue(auth_routes.valid_email(email), email)
        self.assertEqual(self.admin.calls, [])

    def test_password_rule(self):
        for pw in ("Sh0rt!", "alllower1!", "ALLUPPER1!", "NoDigits!!", "NoSymbol12", "        ", None, 12345678):
            r = self.post({"email": "p@example.com", "password": pw})
            self.assertEqual((r.status_code, r.json()), (422, {"detail": "weak_password"}), pw)
        self.assertTrue(auth_routes.strong_password("Abcdef1!"))
        self.assertEqual(self.admin.calls, [])

    def test_bad_body_and_no_echo(self):
        r = self.client.post("/api/auth/signup", content="not json", headers={"Content-Type": "application/json"})
        self.assertEqual((r.status_code, r.json()), (422, {"detail": "invalid_input"}))
        r = self.post(["list"])
        self.assertEqual((r.status_code, r.json()), (422, {"detail": "invalid_input"}))
        r = self.post({"email": "a@b", "password": "weakpass1"})
        self.assertNotIn("weakpass1", r.text)

    def test_supabase_errors(self):
        self.admin.fail_with = AuthApiError("Password should contain...", 422, "weak_password")
        self.assertEqual(self.post({"email": "w@x", "password": GOOD_PASSWORD}).json(), {"detail": "weak_password"})
        self.admin.fail_with = AuthApiError("Unable to validate email address", 400, "email_address_invalid")
        self.assertEqual(self.post({"email": "w@x", "password": GOOD_PASSWORD}).json(), {"detail": "invalid_email"})
        self.admin.fail_with = AuthRetryableError("unreachable", 503)
        r = self.post({"email": "w@x", "password": GOOD_PASSWORD})
        self.assertEqual((r.status_code, r.json()), (503, {"detail": "storage_unavailable"}))
        self.admin.fail_with = RuntimeError("password=hunter2 host=secret")
        r = self.post({"email": "w@x", "password": GOOD_PASSWORD})
        self.assertEqual((r.status_code, r.json()), (503, {"detail": "storage_unavailable"}))
        self.assertNotIn("hunter2", r.text)

    def test_client_not_configured(self):
        main.app.dependency_overrides[auth_routes.get_auth_admin] = lambda: None
        r = self.post({"email": "a@b", "password": GOOD_PASSWORD})
        self.assertEqual((r.status_code, r.json()), (503, {"detail": "storage_unavailable"}))

    def test_rate_limit_per_ip(self):
        for i in range(auth_routes.RATE_LIMIT_REQUESTS):
            self.assertNotEqual(self.post({"email": f"u{i}@x", "password": "weak"}).status_code, 429)
        r = self.post({"email": "late@x", "password": GOOD_PASSWORD})
        self.assertEqual((r.status_code, r.json()), (429, {"detail": "too_many_requests"}))
        self.assertNotIn("late@x", self.admin.users)

    def test_rate_limiter_window_and_keys(self):
        now = [0.0]
        limiter = auth_routes.RateLimiter(2, 600, clock=lambda: now[0])
        self.assertTrue(limiter.allow("1.1.1.1"))
        self.assertTrue(limiter.allow("1.1.1.1"))
        self.assertFalse(limiter.allow("1.1.1.1"))
        self.assertTrue(limiter.allow("2.2.2.2"))  # another IP has its own budget
        now[0] = 601.0
        self.assertTrue(limiter.allow("1.1.1.1"))

    def test_password_never_logged(self):
        self.admin.fail_with = RuntimeError("boom")
        with self.assertLogs(auth_routes.logger, level=logging.WARNING) as logs:
            self.post({"email": "log@x", "password": GOOD_PASSWORD})
        self.assertFalse(any(GOOD_PASSWORD in line for line in logs.output))


if __name__ == "__main__":
    unittest.main()

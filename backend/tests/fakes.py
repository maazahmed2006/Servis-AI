"""
In-memory stand-ins for the Supabase client used by the customer-feature tests.

FakeSupabase supports the postgrest calls made by db/customer_store.py:
table().select/insert/upsert/update/delete, eq, in_, order, limit, execute.
Unique keys mirror db/migrations/002_customer_features.sql.
"""

import itertools
from types import SimpleNamespace

UNIQUE_KEYS = {
    "favorites": ("user_id", "place_id"),
    "provider_reviews": ("user_id", "place_id"),
    "saved_searches": ("user_id", "query_text"),
}
DEFAULTS = {
    "favorites": {"notes": "", "source": "google_places"},
    "provider_reviews": {"body": "", "verification": "self_reported"},
    "search_history": {"result_place_ids": []},
    "recommendation_feedback": {"place_ids": []},
    "provider_reports": {"status": "open", "provider_snapshot": {}},
}
SECRET_ERROR_TEXT = "connection to db.secret-host failed: password=hunter2"


class FakeQuery:
    def __init__(self, db, table):
        self.db, self.table = db, table
        self.op, self.payload, self.on_conflict = "select", None, None
        self.cols, self.filters, self.orders, self.max_rows = "*", [], [], None

    # builders
    def select(self, cols="*"):
        self.op, self.cols = "select", cols
        return self

    def insert(self, payload):
        self.op, self.payload = "insert", payload
        return self

    def upsert(self, payload, on_conflict=None):
        self.op, self.payload, self.on_conflict = "upsert", payload, on_conflict
        return self

    def update(self, payload):
        self.op, self.payload = "update", payload
        return self

    def delete(self):
        self.op = "delete"
        return self

    def eq(self, col, value):
        self.filters.append(lambda r: r.get(col) == value)
        return self

    def in_(self, col, values):
        values = list(values)
        self.filters.append(lambda r: r.get(col) in values)
        return self

    def order(self, col, desc=False):
        self.orders.append((col, desc))
        return self

    def limit(self, n):
        self.max_rows = n
        return self

    # execution
    def _match(self, row):
        return all(f(row) for f in self.filters)

    def _project(self, row):
        if self.cols == "*":
            return dict(row)
        return {c: row.get(c) for c in self.cols.split(",")}

    def _new_row(self, payload):
        row = dict(DEFAULTS.get(self.table, {}))
        row.update(payload)
        row["id"] = next(self.db.ids)
        row.setdefault("created_at", self.db.tick())
        row.setdefault("updated_at", row["created_at"])
        return row

    def _conflict(self, payload, keys):
        rows = self.db.tables.setdefault(self.table, [])
        return next((r for r in rows if keys and all(r.get(k) == payload.get(k) for k in keys)), None)

    def execute(self):
        self.db.calls.append((self.table, self.op))
        if self.db.fail:
            raise RuntimeError(SECRET_ERROR_TEXT)
        rows = self.db.tables.setdefault(self.table, [])
        if self.op == "select":
            out = [r for r in rows if self._match(r)]
            for col, desc in reversed(self.orders):
                out.sort(key=lambda r: r.get(col) or "", reverse=desc)
            if self.max_rows is not None:
                out = out[: self.max_rows]
            return SimpleNamespace(data=[self._project(r) for r in out])
        if self.op == "insert":
            if self._conflict(self.payload, UNIQUE_KEYS.get(self.table)):
                raise RuntimeError("duplicate key value violates unique constraint")
            row = self._new_row(self.payload)
            rows.append(row)
            return SimpleNamespace(data=[dict(row)])
        if self.op == "upsert":
            keys = tuple(self.on_conflict.split(",")) if self.on_conflict else UNIQUE_KEYS.get(self.table)
            existing = self._conflict(self.payload, keys)
            if existing:
                existing.update(self.payload)  # merge-duplicates: only sent columns change
                return SimpleNamespace(data=[dict(existing)])
            row = self._new_row(self.payload)
            rows.append(row)
            return SimpleNamespace(data=[dict(row)])
        if self.op == "update":
            out = [r for r in rows if self._match(r)]
            for r in out:
                r.update(self.payload)
            return SimpleNamespace(data=[dict(r) for r in out])
        if self.op == "delete":
            out = [r for r in rows if self._match(r)]
            self.db.tables[self.table] = [r for r in rows if not self._match(r)]
            return SimpleNamespace(data=[dict(r) for r in out])
        raise AssertionError(self.op)


class FakeSupabase:
    def __init__(self):
        self.tables, self.calls, self.fail = {}, [], False
        self.ids = itertools.count(1)
        self._clock = itertools.count(1)

    def tick(self):
        return f"2025-01-01T00:00:{next(self._clock):02d}+00:00"

    def table(self, name):
        return FakeQuery(self, name)


class FakeAuth:
    """auth.get_user(token): known tokens -> user, others -> AuthApiError, 'down' -> retryable."""

    def __init__(self, users: dict):
        self.users, self.calls = users, 0

    def get_user(self, token):
        from supabase_auth.errors import AuthApiError, AuthRetryableError
        self.calls += 1
        if token == "down":
            raise AuthRetryableError("unreachable", 503)
        if token not in self.users:
            raise AuthApiError("invalid JWT", 401, "bad_jwt")
        return SimpleNamespace(user=SimpleNamespace(id=self.users[token], email=None))


class FakeAuthClient:
    def __init__(self, users: dict):
        self.auth = FakeAuth(users)


USER_A = "11111111-1111-1111-1111-111111111111"
USER_B = "22222222-2222-2222-2222-222222222222"
TOKENS = {"token-a": USER_A, "token-b": USER_B}


def bearer(token):
    return {"Authorization": f"Bearer {token}"}


def provider_ref(place_id="ChIJ_a", name="Ali Electric", **extra):
    ref = {"place_id": place_id, "name": name, "category_label": "Electrician", "address": "F-8, Islamabad",
           "phone": "0300 1234567", "phone_dial": "+923001234567", "website": None, "maps_url": None,
           "rating": 4.6, "rating_count": 120, "source": "google_places"}
    ref.update(extra)
    return ref

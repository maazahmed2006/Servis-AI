"""
Customer-feature routes (routes/customer_routes.py) and the /orchestrate and /book
integration, against an in-memory Supabase fake. No network.
"""

import sys
import unittest
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
sys.path.insert(0, str(Path(__file__).resolve().parent))

from fastapi.testclient import TestClient  # noqa: E402

import main  # noqa: E402
from db import customer_store as store  # noqa: E402
from fakes import (SECRET_ERROR_TEXT, TOKENS, USER_A, USER_B, FakeAuthClient,  # noqa: E402
                   FakeSupabase, bearer, provider_ref)
from routes import customer_routes, orchestration_routes  # noqa: E402
from utils import auth  # noqa: E402

A, B = bearer("token-a"), bearer("token-b")


class RouteTestCase(unittest.TestCase):
    def setUp(self):
        self.db = FakeSupabase()
        auth.clear_cache()
        main.app.dependency_overrides[customer_routes.get_db] = lambda: self.db
        patchers = [
            mock.patch.object(auth, "_get_client", return_value=FakeAuthClient(TOKENS)),
            mock.patch.object(store, "get_client", side_effect=lambda: self.db),
        ]
        for p in patchers:
            p.start()
            self.addCleanup(p.stop)
        self.addCleanup(main.app.dependency_overrides.clear)
        self.addCleanup(auth.clear_cache)
        self.client = TestClient(main.app)

    def put_fav(self, place_id="ChIJ_a", headers=A, **body):
        payload = {"provider": provider_ref(place_id), **body}
        return self.client.put(f"/api/favorites/{place_id}", json=payload, headers=headers)

    def put_review(self, place_id="ChIJ_a", headers=A, **fields):
        payload = {"provider": provider_ref(place_id), "overall": 4, **fields}
        return self.client.put(f"/api/providers/{place_id}/reviews/me", json=payload, headers=headers)


class AuthRequiredTests(RouteTestCase):
    CASES = [
        ("get", "/api/favorites", None), ("put", "/api/favorites/x", {"provider": provider_ref("x")}),
        ("patch", "/api/favorites/x", {"notes": "n"}), ("delete", "/api/favorites/x", None),
        ("put", "/api/providers/x/reviews/me", {"provider": provider_ref("x"), "overall": 3}),
        ("delete", "/api/providers/x/reviews/me", None), ("get", "/api/me/reviews", None),
        ("get", "/api/history", None), ("delete", "/api/history/1", None), ("delete", "/api/history", None),
        ("get", "/api/saved-searches", None), ("post", "/api/saved-searches", {"query_text": "q"}),
        ("delete", "/api/saved-searches/1", None),
        ("post", "/api/recommendation-feedback", {"query_text": "q", "verdict": "relevant"}),
        ("get", "/api/recommendation-feedback", None),
        ("post", "/api/providers/x/reports", {"provider": provider_ref("x"), "reason": "incorrect_phone"}),
    ]

    def test_missing_or_invalid_token_is_401(self):
        for method, path, body in self.CASES:
            for headers in ({}, bearer("bad-token"), {"Authorization": "Basic abc"}):
                kwargs = {"headers": headers}
                if body is not None:
                    kwargs["json"] = body
                r = self.client.request(method.upper(), path, **kwargs)
                self.assertEqual((r.status_code, r.json()), (401, {"detail": "auth_required"}), (method, path))
        self.assertEqual(self.db.calls, [])

    def test_401_before_validation(self):
        r = self.client.put("/api/favorites/x", json={"bad": 1})
        self.assertEqual(r.status_code, 401)

    def test_provider_reviews_token_optional(self):
        self.assertEqual(self.client.get("/api/providers/x/reviews").status_code, 200)
        self.assertEqual(self.client.get("/api/providers/x/reviews", headers=bearer("bad")).status_code, 200)


class FavoritesTests(RouteTestCase):
    def test_upsert_is_idempotent_and_keeps_notes(self):
        r1 = self.put_fav(notes="good guy")
        self.assertEqual(r1.status_code, 200)
        fav = r1.json()
        self.assertEqual((fav["place_id"], fav["notes"], fav["external_rating"], fav["external_rating_count"]),
                         ("ChIJ_a", "good guy", 4.6, 120))
        self.assertEqual(fav["community_rating"], {"average": None, "count": 0})
        self.assertIsNone(fav["my_rating"])
        # Same provider again with a new snapshot and no notes: one row, notes kept, snapshot refreshed.
        payload = {"provider": provider_ref("ChIJ_a", name="Ali Electric & Sons", rating=4.7)}
        r2 = self.client.put("/api/favorites/ChIJ_a", json=payload, headers=A)
        self.assertEqual(r2.status_code, 200)
        self.assertEqual(len(self.db.tables["favorites"]), 1)
        self.assertEqual((r2.json()["id"], r2.json()["notes"], r2.json()["name"], r2.json()["external_rating"]),
                         (fav["id"], "good guy", "Ali Electric & Sons", 4.7))
        self.assertEqual(r2.json()["created_at"], fav["created_at"])
        r3 = self.put_fav(notes="")
        self.assertEqual(r3.json()["notes"], "")

    def test_list_newest_first_and_per_user(self):
        self.put_fav("p1")
        self.put_fav("p2")
        self.put_fav("p3", headers=B)
        items = self.client.get("/api/favorites", headers=A).json()["items"]
        self.assertEqual([i["place_id"] for i in items], ["p2", "p1"])
        self.assertEqual([i["place_id"] for i in self.client.get("/api/favorites", headers=B).json()["items"]],
                         ["p3"])

    def test_my_rating_and_community_rating(self):
        self.put_fav("p1")
        self.put_review("p1", overall=5)
        self.put_review("p1", headers=B, overall=2)
        fav = self.client.get("/api/favorites", headers=A).json()["items"][0]
        self.assertEqual(fav["my_rating"], 5)
        self.assertEqual(fav["community_rating"], {"average": 3.5, "count": 2})

    def test_patch_and_delete(self):
        self.assertEqual(self.client.patch("/api/favorites/p1", json={"notes": "x"}, headers=A).json(),
                         {"detail": "not_found"})
        self.put_fav("p1")
        r = self.client.patch("/api/favorites/p1", json={"notes": "call after 5"}, headers=A)
        self.assertEqual((r.status_code, r.json()["notes"]), (200, "call after 5"))
        # Another user cannot patch or delete it.
        self.assertEqual(self.client.patch("/api/favorites/p1", json={"notes": "x"}, headers=B).status_code, 404)
        self.assertEqual(self.client.delete("/api/favorites/p1", headers=B).json(), {"deleted": True})
        self.assertEqual(len(self.db.tables["favorites"]), 1)
        self.assertEqual(self.client.delete("/api/favorites/p1", headers=A).json(), {"deleted": True})
        self.assertEqual(self.db.tables["favorites"], [])
        self.assertEqual(self.client.delete("/api/favorites/p1", headers=A).json(), {"deleted": True})

    def test_validation(self):
        bad = [
            {"provider": provider_ref("other")},                       # path / body place_id mismatch
            {"provider": {"place_id": "ChIJ_a"}},                      # name missing
            {"provider": provider_ref("ChIJ_a", name="  ")},
            {"provider": provider_ref("ChIJ_a", rating=7)},
            {"provider": provider_ref("ChIJ_a"), "notes": "x" * 1001},
            {},
        ]
        for body in bad:
            r = self.client.put("/api/favorites/ChIJ_a", json=body, headers=A)
            self.assertEqual((r.status_code, r.json()), (422, {"detail": "invalid_input"}), body)
        r = self.client.patch("/api/favorites/ChIJ_a", json={"notes": "x" * 1001}, headers=A)
        self.assertEqual(r.status_code, 422)
        self.assertNotIn("favorites", self.db.tables)


class ReviewTests(RouteTestCase):
    def test_create_edit_one_per_user(self):
        r = self.put_review(overall=4, quality=5, problem_resolved=True, body="Fixed it fast")
        self.assertEqual(r.status_code, 200)
        review = r.json()
        self.assertEqual((review["overall"], review["quality"], review["verification"], review["is_mine"],
                          review["author_name"]), (4, 5, "self_reported", True, "Servis AI user"))
        r2 = self.put_review(overall=2)
        self.assertEqual(len(self.db.tables["provider_reviews"]), 1)
        self.assertEqual((r2.json()["id"], r2.json()["overall"], r2.json()["quality"], r2.json()["body"]),
                         (review["id"], 2, None, ""))

    def test_summary_items_and_my_review(self):
        self.db.tables["profiles"] = [{"id": USER_B, "username": "hamza"}]
        self.put_review(overall=5, quality=4, problem_resolved=True)
        self.put_review(headers=B, overall=2, problem_resolved=False)
        anon = self.client.get("/api/providers/ChIJ_a/reviews").json()
        self.assertEqual(anon["summary"], {"average": 3.5, "count": 2, "resolved_yes": 1, "resolved_no": 1,
                                           "quality": 4.0, "professionalism": None, "punctuality": None,
                                           "pricing_fairness": None})
        self.assertIsNone(anon["my_review"])
        self.assertFalse(any(i["is_mine"] for i in anon["items"]))
        self.assertEqual([i["author_name"] for i in anon["items"]], ["hamza", "Servis AI user"])
        mine = self.client.get("/api/providers/ChIJ_a/reviews", headers=A).json()
        self.assertEqual(mine["my_review"]["overall"], 5)
        self.assertTrue(mine["my_review"]["is_mine"])
        self.assertTrue(all(i["verification"] == "self_reported" for i in mine["items"]))

    def test_every_users_reviews_visible_to_each_viewer(self):
        self.db.tables["profiles"] = [{"id": USER_A, "username": "alia"}, {"id": USER_B, "username": "hamza"}]
        self.put_review(overall=5, body="A's review")
        self.put_review(headers=B, overall=3, body="B's review")  # newer
        for headers, mine_body in ((A, "A's review"), (B, "B's review")):
            data = self.client.get("/api/providers/ChIJ_a/reviews", headers=headers).json()
            items = data["items"]
            # Both users' reviews, newest first, the viewer's own one included in items.
            self.assertEqual([i["body"] for i in items], ["B's review", "A's review"])
            self.assertEqual([i["author_name"] for i in items], ["hamza", "alia"])
            self.assertEqual([i["is_mine"] for i in items], [i["body"] == mine_body for i in items])
            self.assertEqual(data["my_review"]["body"], mine_body)
            self.assertTrue(data["my_review"]["is_mine"])
            self.assertEqual(data["summary"]["count"], 2)
        # The query is by place only, never by the caller.
        anon = self.client.get("/api/providers/ChIJ_a/reviews").json()
        self.assertEqual(len(anon["items"]), 2)
        self.assertFalse(any(i["is_mine"] for i in anon["items"]))

    def test_items_capped_at_50_newest_first(self):
        self.put_review(overall=4, body="mine, oldest")
        rows = self.db.tables["provider_reviews"]
        for i in range(55):
            rows.append({"id": 1000 + i, "user_id": f"other-{i}", "place_id": "ChIJ_a", "overall": 3,
                         "body": f"r{i}", "created_at": f"2025-02-01T00:{i:02d}:00+00:00"})
        data = self.client.get("/api/providers/ChIJ_a/reviews", headers=A).json()
        self.assertEqual(len(data["items"]), 50)
        self.assertEqual(data["items"][0]["body"], "r54")
        self.assertEqual(data["summary"]["count"], 56)
        # The viewer's review is outside the newest 50 but still returned as my_review.
        self.assertEqual(data["my_review"]["body"], "mine, oldest")

    def test_delete_only_own(self):
        self.put_review()
        self.assertEqual(self.client.delete("/api/providers/ChIJ_a/reviews/me", headers=B).json(),
                         {"deleted": True})
        self.assertEqual(len(self.db.tables["provider_reviews"]), 1)
        self.client.delete("/api/providers/ChIJ_a/reviews/me", headers=A)
        self.assertEqual(self.db.tables["provider_reviews"], [])

    def test_me_reviews(self):
        self.put_review("p1")
        self.put_review("p2", headers=B)
        items = self.client.get("/api/me/reviews", headers=A).json()["items"]
        self.assertEqual([i["place_id"] for i in items], ["p1"])

    def test_validation(self):
        for fields in ({"overall": 0}, {"overall": 6}, {"overall": 4.5}, {"overall": True}, {"overall": "4x"},
                       {"quality": 9}, {"body": "x" * 2001}, {"problem_resolved": "maybe"}):
            r = self.put_review(**fields)
            self.assertEqual((r.status_code, r.json()), (422, {"detail": "invalid_input"}), fields)
        r = self.client.put("/api/providers/ChIJ_a/reviews/me", json={"provider": provider_ref("ChIJ_a")},
                            headers=A)
        self.assertEqual(r.status_code, 422)


class HistoryAndSavedTests(RouteTestCase):
    def seed_history(self, user, n):
        for i in range(n):
            store.insert_history(self.db, {"user_id": user, "query_text": f"q{i}", "service_type": "s",
                                           "location_text": "F-8", "status": "results_ready",
                                           "result_place_ids": []})

    def test_history_list_delete_clear(self):
        self.seed_history(USER_A, 3)
        self.seed_history(USER_B, 2)
        items = self.client.get("/api/history?limit=2", headers=A).json()["items"]
        self.assertEqual([i["query_text"] for i in items], ["q2", "q1"])
        self.assertEqual(set(items[0]), {"id", "query_text", "service_type", "location_text", "status",
                                         "created_at"})
        b_id = self.client.get("/api/history", headers=B).json()["items"][0]["id"]
        self.assertEqual(self.client.delete(f"/api/history/{b_id}", headers=A).json(), {"deleted": True})
        self.assertEqual(len(self.client.get("/api/history", headers=B).json()["items"]), 2)
        self.assertEqual(self.client.delete(f"/api/history/{items[0]['id']}", headers=A).json(), {"deleted": True})
        self.assertEqual(self.client.delete("/api/history", headers=A).json(), {"deleted": 2})
        self.assertEqual(len(self.client.get("/api/history", headers=B).json()["items"]), 2)
        for bad in ("/api/history?limit=0", "/api/history?limit=abc"):
            self.assertEqual(self.client.get(bad, headers=A).status_code, 422)
        self.assertEqual(self.client.delete("/api/history/abc", headers=A).status_code, 422)

    def test_saved_searches_unique(self):
        r1 = self.client.post("/api/saved-searches", json={"query_text": " electrician in F-8 ", "label": "Home"},
                              headers=A)
        r2 = self.client.post("/api/saved-searches", json={"query_text": "electrician in F-8"}, headers=A)
        self.assertEqual(r1.json(), r2.json())
        self.assertEqual(set(r1.json()), {"id", "query_text", "label", "created_at"})
        self.client.post("/api/saved-searches", json={"query_text": "electrician in F-8"}, headers=B)
        self.assertEqual(len(self.client.get("/api/saved-searches", headers=A).json()["items"]), 1)
        self.client.delete(f"/api/saved-searches/{r1.json()['id']}", headers=B)
        self.assertEqual(len(self.client.get("/api/saved-searches", headers=A).json()["items"]), 1)
        self.client.delete(f"/api/saved-searches/{r1.json()['id']}", headers=A)
        self.assertEqual(self.client.get("/api/saved-searches", headers=A).json()["items"], [])
        self.assertEqual(self.client.post("/api/saved-searches", json={"query_text": "  "}, headers=A).status_code,
                         422)


class FeedbackAndReportTests(RouteTestCase):
    def test_recommendation_feedback(self):
        r = self.client.post("/api/recommendation-feedback", headers=A, json={
            "query_text": "plumber", "verdict": "partly_relevant", "comment": "too far", "place_ids": ["p1", "p1"]})
        self.assertEqual(r.status_code, 200)
        self.assertEqual(set(r.json()), {"id", "verdict", "created_at"})
        self.assertEqual(self.db.tables["recommendation_feedback"][0]["place_ids"], ["p1"])
        items = self.client.get("/api/recommendation-feedback", headers=A).json()["items"]
        self.assertEqual(set(items[0]), {"id", "query_text", "verdict", "comment", "created_at"})
        self.assertEqual(self.client.get("/api/recommendation-feedback", headers=B).json()["items"], [])
        for body in ({"query_text": "q", "verdict": "great"}, {"query_text": "q", "verdict": "relevant",
                                                               "comment": "x" * 1001}):
            self.assertEqual(self.client.post("/api/recommendation-feedback", json=body, headers=A).status_code,
                             422)

    def test_report(self):
        r = self.client.post("/api/providers/ChIJ_a/reports", headers=A,
                             json={"provider": provider_ref(), "reason": "permanently_closed", "details": "shut"})
        self.assertEqual(r.status_code, 200)
        self.assertEqual(set(r.json()), {"id", "status"})
        self.assertEqual(r.json()["status"], "open")
        row = self.db.tables["provider_reports"][0]
        self.assertEqual((row["user_id"], row["place_id"], row["provider_snapshot"]["name"]),
                         (USER_A, "ChIJ_a", "Ali Electric"))
        bad = self.client.post("/api/providers/ChIJ_a/reports", headers=A,
                               json={"provider": provider_ref(), "reason": "rude"})
        self.assertEqual(bad.status_code, 422)


class StorageFailureTests(RouteTestCase):
    def test_503_without_leaking(self):
        self.db.fail = True
        for method, path, body in AuthRequiredTests.CASES + [("get", "/api/providers/x/reviews", None)]:
            kwargs = {"headers": A}
            if body is not None:
                kwargs["json"] = body
            r = self.client.request(method.upper(), path, **kwargs)
            self.assertEqual((r.status_code, r.json()), (503, {"detail": "storage_unavailable"}), (method, path))
            self.assertNotIn(SECRET_ERROR_TEXT, r.text)

    def test_client_not_configured(self):
        main.app.dependency_overrides.clear()
        with mock.patch.object(store, "get_client", side_effect=store.StorageUnavailable("client")):
            r = self.client.get("/api/favorites", headers=A)
        self.assertEqual((r.status_code, r.json()), (503, {"detail": "storage_unavailable"}))


# ---------------------------------------------------------------------------
# /orchestrate and /book
# ---------------------------------------------------------------------------

def pipeline_state(state):
    providers = [
        {"name": "Alpha", "place_id": "p1", "source": "google_places", "rating": 4.5, "rating_verified": True},
        {"name": "Beta", "place_id": "p2", "source": "google_places", "rating": 4.2, "rating_verified": True},
        {"name": "Gamma", "place_id": "p3", "source": "google_places", "rating": 4.0, "rating_verified": True},
    ]
    state.update({
        "pipeline_status": "results_ready",
        "intent": {"service_type": "Electrician", "location": "f8"},
        "search_location": {"source": "prompt", "label": "F-8, Islamabad", "lat": 33.7, "lng": 73.04,
                            "country_code": "PK"},
        "matching": {"selected_provider": providers[0], "top_matches": providers,
                     "recommendations": {"best_match_id": "p1", "order_best": ["p1", "p2", "p3"],
                                         "order_distance": [], "order_rating": []}},
    })
    return state


class OrchestrateTests(RouteTestCase):
    def orchestrate(self, headers=None, body=None, seen=None):
        def fake_run(state):
            if seen is not None:
                seen.append(dict(state))
            return pipeline_state(state)
        with mock.patch("routes.orchestration_routes.service_pipeline.run_pre_booking", side_effect=fake_run):
            return self.client.post("/api/orchestrate", json=body or {"message": "electrician in f8"},
                                    headers=headers or {})

    def test_anonymous_gets_community_only(self):
        self.put_review("p2", overall=5)
        self.put_review("p2", headers=B, overall=4)
        self.db.calls.clear()
        r = self.orchestrate()
        self.assertEqual(r.status_code, 200)
        data = r.json()
        self.assertEqual(data["top_matches"][1]["community_rating"], {"average": 4.5, "count": 2})
        self.assertEqual(data["selected_provider"]["community_rating"], {"average": None, "count": 0})
        self.assertIsNone(data["personalization"])
        self.assertIsNone(data["recommendations"]["order_for_you"])
        self.assertTrue(all(p["personal"] is None for p in data["top_matches"]))
        self.assertEqual(self.db.calls, [("provider_reviews", "select")])  # one batched query, no history

    def test_signed_in(self):
        self.put_fav("p3")
        self.put_review("p1", overall=2)
        self.put_review("p2", overall=5)
        self.put_review("p2", headers=B, overall=4)
        for _ in range(2):
            store.insert_history(self.db, {"user_id": USER_A, "query_text": "old", "service_type": "Electrician",
                                           "location_text": "F-8, Islamabad", "status": "results_ready",
                                           "result_place_ids": []})
        seen = []
        r = self.orchestrate(A, {"message": "electrician in f8", "user_id": "spoofed"}, seen)
        data = r.json()
        self.assertEqual(seen[0]["user_id"], USER_A)
        self.assertEqual(data["selected_provider"]["name"], "Alpha")
        self.assertEqual(data["recommendations"]["order_best"], ["p1", "p2", "p3"])
        self.assertEqual(data["recommendations"]["order_for_you"], ["p2", "p3", "p1"])
        p2 = data["top_matches"][1]["personal"]
        self.assertEqual([x["code"] for x in p2["reasons"]], ["rated_by_you", "community_top"])
        self.assertEqual(data["top_matches"][2]["personal"]["is_saved"], True)
        self.assertEqual(data["personalization"], {"applied": True, "notes": [
            "Matches your preferred location: F-8, Islamabad",
            "Based on your previous searches for Electrician"]})
        rows = [h for h in self.db.tables["search_history"] if h["query_text"] == "electrician in f8"]
        self.assertEqual(len(rows), 1)
        self.assertEqual((rows[0]["user_id"], rows[0]["location_text"], rows[0]["result_place_ids"]),
                         (USER_A, "F-8, Islamabad", ["p1", "p2", "p3"]))
        self.assertNotIn("lat", rows[0])

    def test_invalid_token_is_anonymous(self):
        seen = []
        r = self.orchestrate(bearer("expired"), {"message": "x", "user_id": "u9"}, seen)
        self.assertEqual(r.status_code, 200)
        self.assertEqual(seen[0]["user_id"], "u9")
        self.assertIsNone(r.json()["personalization"])
        self.assertNotIn("search_history", self.db.tables)

    def test_storage_failure_never_breaks_search(self):
        self.db.fail = True
        for headers in ({}, A):
            r = self.orchestrate(headers)
            self.assertEqual(r.status_code, 200)
            data = r.json()
            self.assertEqual(data["selected_provider"]["name"], "Alpha")
            self.assertIsNone(data["top_matches"][0]["community_rating"])
        self.assertEqual(data["personalization"], {"applied": False, "notes": []})
        self.assertEqual(data["recommendations"]["order_for_you"], ["p1", "p2", "p3"])

    def test_unexpected_error_never_breaks_search(self):
        with mock.patch.object(orchestration_routes.personalization, "apply_personal",
                               side_effect=KeyError("boom")):
            r = self.orchestrate(A)
        self.assertEqual(r.status_code, 200)
        data = r.json()
        self.assertEqual(data["personalization"], {"applied": False, "notes": []})
        self.assertIsNone(data["recommendations"]["order_for_you"])
        self.assertIsNone(data["top_matches"][0]["personal"])

    def test_book_token_user_wins(self):
        seen = []

        def fake_booking(state):
            seen.append(state["user_id"])
            state["pipeline_status"] = "booking_confirmed"
            return state
        body = {"user_id": "spoofed", "intent": {}, "selected_provider": {"name": "A"}, "pricing": {}}
        with mock.patch("routes.orchestration_routes.service_pipeline.run_booking", side_effect=fake_booking):
            self.client.post("/api/book", json=body, headers=A)
            self.client.post("/api/book", json=body)
            self.client.post("/api/book", json=body, headers=bearer("bad"))
        self.assertEqual(seen, [USER_A, "spoofed", "spoofed"])


if __name__ == "__main__":
    unittest.main()

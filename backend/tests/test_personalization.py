"""services/personalization.py: reasons, thresholds, notes, order_for_you, history rows."""

import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from services import personalization as pz  # noqa: E402


def ctx(saved=(), ratings=None, history=None):
    return {"saved_place_ids": set(saved), "my_ratings": dict(ratings or {}), "history": list(history or [])}


class ReasonTests(unittest.TestCase):
    def test_no_data_no_reasons(self):
        self.assertEqual(pz.personal_for("p1", ctx(), {"average": None, "count": 0}),
                         {"is_saved": False, "my_rating": None, "reasons": []})

    def test_saved_and_rated(self):
        out = pz.personal_for("p1", ctx(saved=["p1"], ratings={"p1": 4}), None)
        self.assertEqual(out["is_saved"], True)
        self.assertEqual(out["my_rating"], 4)
        self.assertEqual(out["reasons"], [{"code": "saved_by_you", "text": "Previously saved by you"},
                                          {"code": "rated_by_you", "text": "You rated this 4/5"}])

    def test_community_top_thresholds(self):
        def codes(community):
            return [r["code"] for r in pz.personal_for("p1", ctx(), community)["reasons"]]
        self.assertEqual(codes({"average": 4.0, "count": 2}), ["community_top"])
        self.assertEqual(codes({"average": 4.8, "count": 10}), ["community_top"])
        self.assertEqual(codes({"average": 3.9, "count": 10}), [])
        self.assertEqual(codes({"average": 5.0, "count": 1}), [])
        self.assertEqual(codes({"average": None, "count": 0}), [])
        self.assertEqual(codes(None), [])

    def test_community_top_text(self):
        out = pz.personal_for("p1", ctx(), {"average": 4.5, "count": 3})
        self.assertEqual(out["reasons"], [{"code": "community_top", "text": "Highly rated by Servis AI users"}])

    def test_provider_without_place_id(self):
        out = pz.personal_for(None, ctx(saved=[None], ratings={None: 5}), {"average": 5.0, "count": 9})
        self.assertEqual(out, {"is_saved": False, "my_rating": None, "reasons": []})


class NotesTests(unittest.TestCase):
    def hist(self, *pairs):
        return [{"service_type": s, "location_text": l} for s, l in pairs]

    def test_service_note_needs_two_previous(self):
        one = self.hist(("Electrician", "F-8"))
        two = self.hist(("Electrician", "F-8"), ("electrician ", "G-9"))
        self.assertEqual(pz.personalization_notes(one, "Electrician", None), [])
        self.assertEqual(pz.personalization_notes(two, "Electrician", None),
                         ["Based on your previous searches for Electrician"])

    def test_location_note_needs_most_frequent_with_two(self):
        h = self.hist(("a", "F-8, Islamabad"), ("b", "f-8,  islamabad"), ("c", "G-9"))
        self.assertEqual(pz.personalization_notes(h, None, "F-8, Islamabad"),
                         ["Matches your preferred location: F-8, Islamabad"])
        self.assertEqual(pz.personalization_notes(h, None, "G-9"), [])
        once = self.hist(("a", "F-8"))
        self.assertEqual(pz.personalization_notes(once, None, "F-8"), [])

    def test_location_not_most_frequent(self):
        h = self.hist(("a", "F-8"), ("a", "F-8"), ("a", "G-9"), ("a", "G-9"), ("a", "G-9"))
        self.assertEqual(pz.personalization_notes(h, None, "F-8"), [])
        self.assertEqual(pz.personalization_notes(h, None, "G-9"), ["Matches your preferred location: G-9"])

    def test_no_current_values(self):
        h = self.hist(("a", "F-8"), ("a", "F-8"))
        self.assertEqual(pz.personalization_notes(h, None, None), [])
        self.assertEqual(pz.personalization_notes([], "a", "F-8"), [])


class OrderForYouTests(unittest.TestCase):
    BEST = ["p1", "p2", "p3", "p4", "p5"]

    def test_no_data_keeps_order_best(self):
        self.assertEqual(pz.order_for_you(self.BEST, self.BEST, ctx()), self.BEST)

    def test_saved_and_high_rated_first_low_rated_last(self):
        c = ctx(saved=["p4"], ratings={"p5": 4, "p1": 2, "p3": 3})
        self.assertEqual(pz.order_for_you(self.BEST, self.BEST, c), ["p4", "p5", "p2", "p3", "p1"])

    def test_low_rating_outranks_save(self):
        c = ctx(saved=["p2"], ratings={"p2": 1})
        self.assertEqual(pz.order_for_you(self.BEST, self.BEST, c), ["p1", "p3", "p4", "p5", "p2"])

    def test_only_shown_providers(self):
        c = ctx(saved=["p9"], ratings={"p9": 5})
        self.assertEqual(pz.order_for_you(self.BEST + ["p9"], self.BEST, c), self.BEST)
        self.assertEqual(pz.order_for_you(self.BEST, ["p2", "p1"], ctx()), ["p1", "p2"])


class ApplyTests(unittest.TestCase):
    def response(self):
        return {
            "status": "results_ready",
            "selected_provider": {"name": "A", "place_id": "p1"},
            "top_matches": [{"name": "A", "place_id": "p1"}, {"name": "B", "place_id": "p2"},
                            {"name": "Mock", "place_id": None}],
            "recommendations": {"order_best": ["p1", "p2"]},
        }

    def state(self):
        return {"intent": {"service_type": "Electrician", "location": "f8"},
                "search_location": {"source": "prompt", "label": "F-8, Islamabad", "lat": 33.7, "lng": 73.0}}

    def test_anonymous(self):
        r = self.response()
        pz.apply_community(r, {"p1": {"average": 4.5, "count": 2}})
        pz.apply_anonymous(r)
        self.assertEqual(r["selected_provider"]["community_rating"], {"average": 4.5, "count": 2})
        self.assertEqual(r["top_matches"][1]["community_rating"], {"average": None, "count": 0})
        self.assertEqual(r["top_matches"][2]["community_rating"], {"average": None, "count": 0})
        self.assertTrue(all(p["personal"] is None for p in pz.response_providers(r)))
        self.assertIsNone(r["personalization"])
        self.assertIsNone(r["recommendations"]["order_for_you"])
        self.assertEqual(r["recommendations"]["order_best"], ["p1", "p2"])

    def test_community_unavailable(self):
        r = self.response()
        pz.apply_community(r, None)
        self.assertTrue(all(p["community_rating"] is None for p in pz.response_providers(r)))

    def test_signed_in(self):
        r = self.response()
        pz.apply_community(r, {})
        history = [{"service_type": "electrician", "location_text": "F-8, Islamabad"}] * 2
        pz.apply_personal(r, self.state(), ctx(saved=["p2"], ratings={"p1": 2}, history=history))
        self.assertEqual(r["recommendations"]["order_for_you"], ["p2", "p1"])
        self.assertEqual(r["recommendations"]["order_best"], ["p1", "p2"])
        self.assertEqual(r["selected_provider"]["personal"]["my_rating"], 2)
        self.assertTrue(r["top_matches"][1]["personal"]["is_saved"])
        self.assertEqual(r["top_matches"][2]["personal"], {"is_saved": False, "my_rating": None, "reasons": []})
        self.assertEqual(r["personalization"], {"applied": True, "notes": [
            "Matches your preferred location: F-8, Islamabad",
            "Based on your previous searches for Electrician"]})

    def test_signed_in_nothing_to_apply(self):
        r = self.response()
        pz.apply_community(r, {})
        pz.apply_personal(r, self.state(), ctx())
        self.assertEqual(r["personalization"], {"applied": False, "notes": []})
        self.assertEqual(r["recommendations"]["order_for_you"], ["p1", "p2"])

    def test_signed_in_context_unavailable(self):
        r = self.response()
        pz.apply_personal(r, self.state(), None)
        self.assertEqual(r["personalization"], {"applied": False, "notes": []})
        self.assertEqual(r["recommendations"]["order_for_you"], ["p1", "p2"])
        self.assertIsNone(r["selected_provider"]["personal"])

    def test_no_recommendations_block(self):
        r = self.response()
        r["recommendations"] = None
        pz.apply_personal(r, self.state(), ctx(saved=["p1"]))
        self.assertIsNone(r["recommendations"])
        self.assertTrue(r["personalization"]["applied"])


class HistoryRowTests(unittest.TestCase):
    def test_prompt_location_label(self):
        state = {"intent": {"service_type": "Electrician", "location": "f8"},
                 "search_location": {"source": "prompt", "label": "F-8, Islamabad", "lat": 33.7, "lng": 73.0}}
        response = {"status": "results_ready",
                    "top_matches": [{"place_id": f"p{i}"} for i in range(12)] + [{"place_id": None}]}
        row = pz.history_row("u1", "  electrician in f8  ", state, response)
        self.assertEqual(row, {"user_id": "u1", "query_text": "electrician in f8", "service_type": "Electrician",
                               "location_text": "F-8, Islamabad", "status": "results_ready",
                               "result_place_ids": [f"p{i}" for i in range(10)]})

    def test_current_location_never_stored(self):
        state = {"intent": {"service_type": "Plumber", "location": "near me"},
                 "search_location": {"source": "current_location", "label": "Your current location",
                                     "lat": 33.71, "lng": 73.03}}
        row = pz.history_row("u1", "plumber near me", state, {"status": "results_ready", "top_matches": []})
        self.assertIsNone(row["location_text"])
        self.assertNotIn("33.71", repr(row))

    def test_clarification_uses_prompt_text(self):
        state = {"intent": {"service_type": None, "location": "Bahria Town"}}
        row = pz.history_row("u1", "help", state, {"status": "clarification_needed", "top_matches": []})
        self.assertEqual((row["location_text"], row["service_type"], row["result_place_ids"]),
                         ("Bahria Town", None, []))


if __name__ == "__main__":
    unittest.main()

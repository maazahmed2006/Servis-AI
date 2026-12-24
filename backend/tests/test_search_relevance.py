"""
Search relevance: the Google query matches what the user asked for, relevance tiers come
before the balanced score, and the deterministic (LLM failed or skipped) path is strict.

Fixture: tests/fixtures/search_health_and_services_mixed.json (synthetic, no key inside).
No network: the LLM call is replaced with fakes.
Run from backend/:  python -m unittest discover tests
"""

import copy
import json
import sys
import unittest
from datetime import datetime
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from agents import recommendation_agent as ra  # noqa: E402
from services import ranking  # noqa: E402
from tools import google_places_tool as gp  # noqa: E402
from tools.maps_tool import get_item_spec  # noqa: E402

FIXTURE = Path(__file__).resolve().parent / "fixtures" / "search_health_and_services_mixed.json"
ORIGIN = (33.4786425, 73.0789)
NOW = datetime(2025, 6, 3, 15, 0, tzinfo=gp.LOCAL_TIMEZONE)


def load_providers() -> list:
    with open(FIXTURE, "r", encoding="utf-8") as f:
        places = json.load(f)["response"]["places"]
    return [gp.build_provider(p, ORIGIN, "service", fetched_at=0, now=NOW) for p in places]


def item_for(search_item: str) -> dict:
    spec = get_item_spec(search_item, search_item, "other")
    return {"key": spec["key"], "label": spec["label"], "category": "other",
            "search_item": search_item, "service_type": search_item}


def names(rec: dict, provs: list) -> list:
    by_id = {p["place_id"]: p["name"] for p in provs}
    return [by_id[i] for i in rec["relevant_ids"]]


def llm_reply(rec_probe: dict, keep_ids: list, best_id: str) -> str:
    short = rec_probe["short_ids"]
    return json.dumps({"relevant_ids": [short[i] for i in keep_ids], "best_match_id": short[best_id],
                       "best_match_reason": "Close by.", "rejected": []})


class QueryTextTests(unittest.TestCase):
    def query(self, search_item, service_type=None):
        service_type = service_type or search_item
        spec = get_item_spec(search_item, service_type, "other")
        return spec["key"], gp.query_text_for(spec, search_item, service_type)

    def test_dentist_queries_dentist_not_clinic(self):
        self.assertEqual(self.query("dentist"), ("dentist", "dentist"))
        self.assertEqual(self.query("Dentist near me"), ("dentist", "dentist"))

    def test_teeth_doctor_is_a_dentist(self):
        self.assertEqual(self.query("teeth doctor"), ("dentist", "dentist"))
        self.assertEqual(self.query("teeth cleaning"), ("dentist", "dentist"))

    def test_other_new_catalogue_entries(self):
        self.assertEqual(self.query("vet"), ("veterinarian", "veterinarian"))
        self.assertEqual(self.query("pet clinic"), ("veterinarian", "veterinarian"))
        self.assertEqual(self.query("lawyer"), ("lawyer", "lawyer"))
        self.assertEqual(self.query("advocate"), ("lawyer", "lawyer"))
        self.assertEqual(self.query("travel agent"), ("travel_agency", "travel agency"))
        self.assertEqual(self.query("car wash"), ("car_wash", "car wash"))
        self.assertEqual(self.query("tutor"), ("tutor", "tutor"))
        self.assertEqual(self.query("photographer"), ("photographer", "photographer"))
        self.assertEqual(self.query("physiotherapist"), ("physiotherapist", "physiotherapist"))

    def test_broad_entries_query_the_users_term(self):
        self.assertEqual(self.query("skin doctor"), ("clinic", "skin doctor"))
        self.assertEqual(self.query("barber"), ("salon", "barber"))
        self.assertEqual(self.query("clinic"), ("clinic", "clinic"))
        self.assertEqual(self.query("doctor near me"), ("clinic", "doctor"))

    def test_existing_queries_unchanged(self):
        self.assertEqual(self.query("biryani"), ("biryani", "biryani restaurant"))
        self.assertEqual(self.query("plumber"), ("plumber", "plumber"))
        self.assertEqual(self.query("gym"), ("gym", "gym"))
        self.assertEqual(self.query("car service"), ("mechanic", "car mechanic"))


class DentistRelevanceTests(unittest.TestCase):
    def setUp(self):
        self.provs = load_providers()
        self.item = item_for("dentist")

    def test_strict_fallback_keeps_only_dental_evidence(self):
        rec = ra.recommend("Dentist near me", {}, self.item, self.provs, use_llm=False)
        kept = names(rec, self.provs)
        self.assertEqual(rec["method"], "deterministic_fallback")
        self.assertEqual(set(kept), {"Smile Dental Care", "Spring North Hospital", "Bright Teeth Clinic"})
        for bad in ("City Care Medical Clinic", "Derma Skin Clinic", "Paws Pet Clinic", "Visa Clinic",
                    "Dental Visa Services", "Al Shifa Pharmacy"):
            self.assertNotIn(bad, kept)

    def test_llm_failure_uses_strict_path(self):
        with mock.patch.object(ra, "call_llm", side_effect=RuntimeError("429 rate limit")):
            rec = ra.recommend("Dentist near me", {}, self.item, self.provs)
        self.assertEqual(rec["method"], "deterministic_fallback")
        self.assertIn("RuntimeError", rec["llm_error"])
        self.assertNotIn("Visa Clinic", names(rec, self.provs))
        self.assertNotIn("Dental Visa Services", names(rec, self.provs))
        self.assertNotIn("City Care Medical Clinic", names(rec, self.provs))

    def test_travel_agency_rejected_even_with_item_in_name(self):
        by_name = {p["name"]: p for p in self.provs}
        ev = ra.assess(by_name["Dental Visa Services"], self.item)
        self.assertTrue(ev["name"])
        self.assertTrue(ev["wrong_category"])
        self.assertFalse(ev["allowed"])
        self.assertFalse(ra.assess(by_name["Visa Clinic"], self.item)["allowed"])
        # Not sent to the model either.
        with mock.patch.object(ra, "call_llm", side_effect=RuntimeError("down")):
            rec = ra.recommend("dentist", {}, self.item, self.provs)
        self.assertNotIn(by_name["Dental Visa Services"]["place_id"], rec["short_ids"])
        self.assertIn("Dental Visa Services", [r["name"] for r in rec["rejected"]])

    def test_visa_clinic_rejected_for_clinic_too(self):
        by_name = {p["name"]: p for p in self.provs}
        ev = ra.assess(by_name["Visa Clinic"], item_for("clinic"))
        self.assertTrue(ev["name"])
        self.assertFalse(ev["allowed"])

    def test_llm_cannot_keep_generic_clinic_without_dental_fact(self):
        probe = ra.recommend("dentist", {}, self.item, self.provs, use_llm=False)
        by_name = {p["name"]: p["place_id"] for p in self.provs}
        keep = [by_name["City Care Medical Clinic"], by_name["Spring North Hospital"]]
        reply = llm_reply(probe, keep, by_name["Spring North Hospital"])
        with mock.patch.object(ra, "call_llm", return_value=(reply, "fake-model")):
            rec = ra.recommend("Dentist near me", {}, self.item, self.provs)
        self.assertEqual(rec["method"], "llm")
        kept = names(rec, self.provs)
        self.assertNotIn("City Care Medical Clinic", kept)
        self.assertIn("Spring North Hospital", kept)
        # The best match is a place whose Google type is dental.
        best = next(p for p in self.provs if p["place_id"] == rec["best_match_id"])
        self.assertTrue({"dentist", "dental_clinic"} & set(best["types"]))

    def test_strong_type_ranks_above_name_only_match(self):
        # Bright Teeth Clinic (medical_clinic, "teeth" in the name) has the best rating;
        # the dental-type places still come first.
        rec = ra.recommend("dentist", {}, self.item, self.provs, use_llm=False)
        relevant = [p for p in self.provs if p["place_id"] in rec["relevant_ids"]]
        orders = ra.order_results(relevant, rec["best_match_id"], rec["scores"])
        by_id = {p["place_id"]: p["name"] for p in self.provs}
        order = [by_id[i] for i in orders["order_best"]]
        self.assertEqual(order[-1], "Bright Teeth Clinic")
        self.assertEqual(set(order[:2]), {"Smile Dental Care", "Spring North Hospital"})
        self.assertEqual(by_id[rec["best_match_id"]], order[0])
        bright = by_id_key(self.provs, "Bright Teeth Clinic")
        smile = by_id_key(self.provs, "Smile Dental Care")
        self.assertGreater(rec["scores"][bright]["score"], rec["scores"][smile]["score"])
        self.assertEqual(rec["scores"][bright]["relevance_tier"], 1)
        self.assertEqual(rec["scores"][smile]["relevance_tier"], 0)


def by_id_key(provs, name):
    return next(p["place_id"] for p in provs if p["name"] == name)


class OtherServicesTests(unittest.TestCase):
    def setUp(self):
        self.provs = load_providers()

    def kept(self, search_item):
        return names(ra.recommend(search_item, {}, item_for(search_item), self.provs, use_llm=False), self.provs)

    def test_vet(self):
        self.assertEqual(self.kept("vet"), ["Paws Pet Clinic"])

    def test_lawyer(self):
        self.assertEqual(self.kept("lawyer"), ["Khan & Co Law Associates"])

    def test_travel_agent(self):
        self.assertEqual(set(self.kept("travel agent")), {"Visa Clinic", "Dental Visa Services"})

    def test_car_wash(self):
        self.assertEqual(self.kept("car wash"), ["Sparkle Car Wash"])

    def test_teeth_doctor_matches_dentist_results(self):
        self.assertEqual(set(self.kept("teeth doctor")),
                         {"Smile Dental Care", "Spring North Hospital", "Bright Teeth Clinic"})


class RankingTierTests(unittest.TestCase):
    def mk(self, pid, rating, count, km):
        return {"place_id": pid, "name": pid, "rating": rating, "rating_count": count, "distance_km": km,
                "open_now": True, "types": [], "primary_type": None}

    def test_tier_beats_score(self):
        strong = self.mk("strong", 3.9, 30, 8.0)
        compat = self.mk("compat", 4.9, 2000, 0.5)
        other = self.mk("other", 5.0, 5000, 0.2)
        scores = {
            "strong": ranking.score_provider(strong, {"strong": True, "compatible": True}),
            "compat": ranking.score_provider(compat, {"compatible": True, "name": True}),
            "other": ranking.score_provider(other, {"compatible": False, "name": True}),
        }
        self.assertGreater(scores["compat"]["score"], scores["strong"]["score"])
        order = [p["place_id"] for p in sorted([other, compat, strong], key=lambda p: ranking.sort_key(p, scores))]
        self.assertEqual(order, ["strong", "compat", "other"])

    def test_same_tier_keeps_balanced_score(self):
        a = self.mk("a", 4.8, 900, 1.0)
        b = self.mk("b", 4.0, 10, 9.0)
        ev = {"strong": True, "compatible": True}
        scores = {"a": ranking.score_provider(a, ev), "b": ranking.score_provider(b, ev)}
        order = [p["place_id"] for p in sorted([b, a], key=lambda p: ranking.sort_key(p, scores))]
        self.assertEqual(order, ["a", "b"])

    def test_no_evidence_means_one_tier(self):
        self.assertEqual(ranking.relevance_tier(None), 0)
        self.assertEqual(ranking.relevance_tier({}), 0)


if __name__ == "__main__":
    unittest.main()

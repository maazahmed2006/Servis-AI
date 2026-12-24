"""
Offline tests for Google Places discovery, the Recommendation Agent, ordering,
menu links and the response shape.

Fixtures in tests/fixtures/ are real Places Text Search responses (no key inside).
No network: requests.post/get and the LLM call are replaced with fakes.
Run from backend/:  python -m unittest discover -s tests
"""

import copy
import json
import os
import re
import shutil
import sys
import tempfile
import unittest
from datetime import datetime
from pathlib import Path
from unittest import mock

import requests

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from agents import recommendation_agent as ra  # noqa: E402
from services import intent_runner  # noqa: E402
from services import matching_service  # noqa: E402
from tools import google_places_tool as gp  # noqa: E402
from utils.response_formatter import format_orchestration_response  # noqa: E402

FIXTURES = Path(__file__).resolve().parent / "fixtures"
KARACHI = gp.LOCAL_TIMEZONE


def fixture_places(name: str) -> list:
    with open(FIXTURES / name, "r", encoding="utf-8") as f:
        return json.load(f)["response"]["places"]


LOC_PHASE_8 = fixture_places("location_bahria_town_phase_8.json")
LOC_PUNJAB_VILLAS = fixture_places("location_bahria_town_phase_8_punjab_villas_5.json")
SEARCH = {
    "ice cream": fixture_places("search_ice_cream.json"),
    "gym": fixture_places("search_gym.json"),
    "biryani restaurant": fixture_places("search_biryani_restaurant.json"),
    "electrician": fixture_places("search_electrician.json"),
}
ORIGIN = (LOC_PHASE_8[0]["location"]["latitude"], LOC_PHASE_8[0]["location"]["longitude"])

# The orchestrator observed Google returning this for "Punjab Villas 5, Bahria Town Phase 8".
AWAMI_VILLAS_5 = {
    "id": "awami-villas-5",
    "displayName": {"text": "Awami villas 5", "languageCode": "en"},
    "formattedAddress": "Awami Villas 5, Bahria Town Phase 8, Rawalpindi, Pakistan",
    "location": {"latitude": 33.4805, "longitude": 73.0839},
    "types": ["point_of_interest", "establishment"],
}


class FakeResponse:
    def __init__(self, payload=None, status=200, text=None, headers=None, url=None):
        self._payload = payload
        self.status_code = status
        self.text = text if text is not None else ""
        self.headers = headers or {"Content-Type": "application/json"}
        self.url = url
        self.encoding = "utf-8"

    def json(self):
        if self._payload is None:
            raise ValueError("no json")
        return self._payload

    def raise_for_status(self):
        if self.status_code >= 400:
            raise requests.HTTPError(f"HTTP {self.status_code}")

    def iter_content(self, chunk_size=1024):
        data = self.text.encode("utf-8")
        for i in range(0, len(data), chunk_size):
            yield data[i:i + chunk_size]

    def __enter__(self):
        return self

    def __exit__(self, *exc):
        return False


class FakeGoogle:
    """Answers Text Search from fixtures and counts requests."""

    def __init__(self, locations=None):
        self.calls = []
        self.locations = locations or {}

    def __call__(self, url, json=None, headers=None, timeout=None):
        assert url == gp.PLACES_TEXT_SEARCH_URL
        assert headers["X-Goog-Api-Key"] == "test-key"
        assert timeout
        self.calls.append(json)
        if "locationBias" in json:
            assert json["maxResultCount"] == 20 and json["locationBias"]["circle"]["radius"] <= 50000
            assert "places.websiteUri" in headers["X-Goog-FieldMask"]
            return FakeResponse({"places": copy.deepcopy(SEARCH.get(json["textQuery"], []))})
        key = " ".join(gp._location_tokens(json["textQuery"]))
        return FakeResponse({"places": copy.deepcopy(self.locations.get(key, []))})


def osrm_ok(url, params=None, headers=None, timeout=None):
    """OSRM table: road distance = 1.3 x straight line, 2 min per km."""
    assert url.startswith(gp.OSRM_TABLE_URL) and headers.get("User-Agent")
    coords = [tuple(map(float, c.split(","))) for c in url[len(gp.OSRM_TABLE_URL):].split(";")]
    from geopy.distance import geodesic
    o = (coords[0][1], coords[0][0])
    dists = [geodesic(o, (lat, lon)).m * 1.3 for lon, lat in coords]
    return FakeResponse({"code": "Ok", "distances": [dists], "durations": [[d / 1000 * 120 for d in dists]]})


class TempCacheMixin:
    def setUp(self):
        self.tmp = tempfile.mkdtemp(prefix="servis-cache-")
        self.patches = [
            mock.patch.object(gp, "CACHE_DIR", Path(self.tmp)),
            mock.patch.dict(os.environ, {"GOOGLE_MAPS_API_KEY": "test-key", "GOOGLE_PLACES_DAILY_LIMIT": "100"}),
        ]
        for p in self.patches:
            p.start()

    def tearDown(self):
        for p in reversed(self.patches):
            p.stop()
        shutil.rmtree(self.tmp, ignore_errors=True)


# ─────────────────────────────────────────────────────────────
# Quota guard and caches
# ─────────────────────────────────────────────────────────────

class QuotaAndCacheTests(TempCacheMixin, unittest.TestCase):
    def test_normal_search_costs_two_then_one_then_zero(self):
        fake = FakeGoogle({"bahria town phase 8": LOC_PHASE_8})
        with mock.patch.object(gp.requests, "post", side_effect=fake), \
             mock.patch.object(gp.requests, "get", side_effect=osrm_ok):
            first = gp.find_places("Bahria Town Phase 8", "ice cream", "ice cream", "food")
            self.assertEqual(len(fake.calls), 2)  # location + search
            second = gp.find_places("Bahria Town Phase 8", "gym", "gym", "other")
            self.assertEqual(len(fake.calls), 3)  # location cached, one search
            again = gp.find_places("bahria town ph 8", "ice cream", "ice cream", "food")
            self.assertEqual(len(fake.calls), 3)  # both cached
        self.assertEqual(first["status"], "providers_found")
        self.assertEqual(second["status"], "providers_found")
        self.assertEqual(len(again["providers"]), len(first["providers"]))
        self.assertEqual(gp.usage_today(), 3)
        usage = json.loads((Path(self.tmp) / "google_usage.json").read_text())
        self.assertEqual(list(usage.values()), [3])

    def test_limit_refuses_calls_and_reports_search_unavailable(self):
        fake = FakeGoogle({"bahria town phase 8": LOC_PHASE_8})
        with mock.patch.dict(os.environ, {"GOOGLE_PLACES_DAILY_LIMIT": "1"}), \
             mock.patch.object(gp.requests, "post", side_effect=fake), \
             mock.patch.object(gp.requests, "get", side_effect=osrm_ok):
            res = gp.find_places("Bahria Town Phase 8", "ice cream", "ice cream", "food")
            res2 = gp.find_places("G-13", "plumber", "plumber", "home_service")
        self.assertEqual(len(fake.calls), 1)  # the search call was refused
        self.assertEqual(res["status"], "search_unavailable")
        self.assertEqual(res["unavailable_reason"], "daily_limit")
        self.assertEqual(res2["unavailable_reason"], "daily_limit")
        self.assertEqual(gp.usage_today(), 1)

    def test_pipeline_message_at_limit(self):
        from orchestration.service_pipeline import service_pipeline
        intent = {"status": "intent_extracted", "agent_trace": [], "intent": {
            "category": "food", "search_item": "ice cream", "service_type": "ice cream",
            "location": "Bahria Town Phase 8", "city": None, "confidence": 0.9, "missing_fields": []}}
        with mock.patch.dict(os.environ, {"GOOGLE_PLACES_DAILY_LIMIT": "0"}), \
             mock.patch("orchestration.service_pipeline.run_intent_agent", return_value=intent), \
             mock.patch.object(gp.requests, "post", side_effect=AssertionError("no call at the limit")):
            state = service_pipeline.run_pre_booking({"user_message": "ice cream", "agent_trace": [],
                                                      "simulation_flags": {}})
        out = format_orchestration_response(state)
        self.assertEqual(out["status"], "search_unavailable")
        self.assertEqual(out["fallback_response"]["message"],
                         "We've reached today's search limit. Please try again tomorrow.")

    def test_cache_ttl_and_key(self):
        gp.cache_set("search", "k", {"places": [1]})
        self.assertEqual(gp.cache_get("search", "k", 60)[0], {"places": [1]})
        self.assertIsNone(gp.cache_get("search", "k", -1))
        self.assertIsNone(gp.cache_get("search", "other", 60))
        self.assertEqual(gp._search_cache_key("Ice  Cream", (33.47864, 73.07889)), "ice cream|33.479|73.079")

    def test_http_error_is_unavailable_and_not_cached(self):
        with mock.patch.object(gp.requests, "post", return_value=FakeResponse({"error": {"status": "PERMISSION_DENIED"}},
                                                                             status=403)):
            with self.assertRaises(gp.PlacesUnavailable) as ctx:
                gp.resolve_location("Bahria Town Phase 8")
        self.assertIn("403", ctx.exception.reason)
        self.assertIsNone(gp.cache_get("location", "bahria town phase 8", 1e9))

    def test_missing_key(self):
        with mock.patch.dict(os.environ, {"GOOGLE_MAPS_API_KEY": ""}):
            res = gp.find_places("Bahria Town Phase 8", "gym", "gym", "other")
        self.assertEqual(res["status"], "search_unavailable")


# ─────────────────────────────────────────────────────────────
# Location validation with Google results
# ─────────────────────────────────────────────────────────────

class LocationValidationTests(TempCacheMixin, unittest.TestCase):
    def resolve(self, text, locations, city=None):
        fake = FakeGoogle(locations)
        with mock.patch.object(gp.requests, "post", side_effect=fake):
            res = gp.resolve_location(text, city)
        return res, fake

    def test_exact_area(self):
        res, fake = self.resolve("Bahria Town Phase 8", {"bahria town phase 8": LOC_PHASE_8})
        self.assertEqual(res["precision"], "exact")
        self.assertEqual(res["label"], "Phase 8 Bahria Town, Rawalpindi")
        self.assertEqual(len(fake.calls), 1)

    def test_awami_villas_rejected_for_punjab_villas_uses_cached_area(self):
        self.resolve("Bahria Town Phase 8", {"bahria town phase 8": LOC_PHASE_8})  # cached now
        res, fake = self.resolve("Bahria Town Phase 8, Punjab Villas 5",
                                 {"bahria town phase 8 punjab villas 5": [AWAMI_VILLAS_5]})
        self.assertEqual(len(fake.calls), 1)  # only the full text was looked up
        self.assertEqual(res["precision"], "area")
        self.assertEqual(res["matched_part"], "Bahria Town Phase 8")
        self.assertEqual(res["note"], "We couldn't find Punjab Villas 5, so results are around Bahria Town Phase 8.")
        self.assertEqual((res["lat"], res["lng"]), ORIGIN)

    def test_awami_villas_rejected_without_cache_uses_address_in_area(self):
        res, fake = self.resolve("Bahria Town Phase 8, Punjab Villas 5",
                                 {"bahria town phase 8 punjab villas 5": [AWAMI_VILLAS_5]})
        self.assertEqual(len(fake.calls), 1)
        self.assertEqual(res["precision"], "area")
        self.assertEqual(res["area_point"], "address_in_area")
        self.assertIn("Punjab Villas 5", res["note"])

    def test_real_fixture_lodging_results_are_not_taken_for_punjab_villas(self):
        res, _ = self.resolve("Bahria Town Phase 8, Punjab Villas 5",
                              {"bahria town phase 8 punjab villas 5": LOC_PUNJAB_VILLAS})
        # None of the villas is "Punjab Villas 5"; one lodging lies in Phase 8 -> area only.
        self.assertEqual(res["status"], "resolved")
        self.assertEqual(res["precision"], "area")
        self.assertEqual(res["matched_part"], "Bahria Town Phase 8")

    def test_single_unknown_place_is_unresolved(self):
        res, _ = self.resolve("Punjab Villas 5", {"punjab villas 5": [AWAMI_VILLAS_5]})
        self.assertEqual(res["status"], "unresolved")

    def test_city_from_user_is_required_in_address(self):
        res, fake = self.resolve("Bahria Town Phase 8", {"bahria town phase 8 karachi": LOC_PHASE_8}, city="Karachi")
        self.assertEqual(fake.calls[0]["textQuery"], "Bahria Town Phase 8, Karachi")
        self.assertEqual(res["status"], "unresolved")  # the Rawalpindi result does not match Karachi


class IntentCityGuardTests(unittest.TestCase):
    def test_guessed_city_is_dropped(self):
        city, note = intent_runner._guard_city("Karachi", "Bahria Town Phase 8", "I want ice cream in Bahria Town Phase 8")
        self.assertIsNone(city)
        self.assertIn("Karachi", note)

    def test_stated_or_unambiguous_city_is_kept(self):
        self.assertEqual(intent_runner._guard_city("Rawalpindi", "Bahria Town Phase 8",
                                                   "biryani in bahria town phase 8 pindi")[0], "Rawalpindi")
        self.assertEqual(intent_runner._guard_city("Islamabad", "G-13", "plumber in G-13")[0], "Islamabad")


# ─────────────────────────────────────────────────────────────
# Provider building, closed places, routing
# ─────────────────────────────────────────────────────────────

class ProviderBuildTests(TempCacheMixin, unittest.TestCase):
    def test_fields_from_fixture(self):
        place = next(p for p in SEARCH["ice cream"] if p["displayName"]["text"] == "Chefi N Juicery")
        now = datetime(2025, 6, 3, 15, 0, tzinfo=KARACHI)  # a Tuesday
        p = gp.build_provider(place, ORIGIN, "ice cream", fetched_at=0, now=now)
        self.assertEqual(p["source"], "google_places")
        self.assertEqual(p["rating"], 4.7)
        self.assertEqual(p["rating_count"], 96)
        self.assertTrue(p["rating_verified"])
        self.assertEqual(p["price_level"], "Moderate")
        self.assertEqual(p["price_range"], "Rs 1,000-2,000")
        self.assertEqual(p["services"], ["Dine-in", "Takeaway", "Delivery", "Reservations"])
        self.assertTrue(p["hours_today"].startswith("Tuesday:"))
        self.assertNotIn("\u202f", p["hours_today"])
        self.assertEqual(len(p["opening_hours"]), 7)
        self.assertTrue(p["maps_url"].startswith("https://maps.google.com/"))
        self.assertIsInstance(p["open_now"], bool)  # stale cache -> computed from weekly hours

    def test_open_from_periods(self):
        periods = [{"open": {"day": 2, "hour": 11, "minute": 0}, "close": {"day": 3, "hour": 2, "minute": 0}}]
        self.assertTrue(gp._open_from_periods(periods, datetime(2025, 6, 3, 23, 0)))   # Tue 23:00
        self.assertTrue(gp._open_from_periods(periods, datetime(2025, 6, 4, 1, 0)))    # Wed 01:00
        self.assertFalse(gp._open_from_periods(periods, datetime(2025, 6, 4, 3, 0)))   # Wed 03:00
        self.assertTrue(gp._open_from_periods([{"open": {"day": 0, "hour": 0}}], datetime(2025, 6, 4)))
        self.assertIsNone(gp._open_from_periods([], datetime(2025, 6, 4)))

    def test_closed_skipped_and_route_failure_is_straight_line(self):
        places = copy.deepcopy(SEARCH["gym"])
        places[0]["businessStatus"] = "CLOSED_PERMANENTLY"
        places[1]["businessStatus"] = "CLOSED_TEMPORARILY"
        SEARCH["gym-closed"] = places
        fake = FakeGoogle({"bahria town phase 8": LOC_PHASE_8})
        with mock.patch.object(gp, "query_text_for", return_value="gym-closed"), \
             mock.patch.object(gp.requests, "post", side_effect=fake), \
             mock.patch.object(gp.requests, "get", side_effect=requests.Timeout("slow")):
            res = gp.find_places("Bahria Town Phase 8", "gym", "gym", "other")
        del SEARCH["gym-closed"]
        self.assertEqual(len(res["search"]["skipped_closed"]), 2)
        self.assertEqual(len(res["providers"]), 18)
        self.assertEqual(res["search"]["routing"], "straight_line")
        self.assertTrue(all(p["distance_type"] == "straight_line" and p["travel_time_min"] is None
                            for p in res["providers"]))

    def test_road_distance(self):
        fake = FakeGoogle({"bahria town phase 8": LOC_PHASE_8})
        with mock.patch.object(gp.requests, "post", side_effect=fake), \
             mock.patch.object(gp.requests, "get", side_effect=osrm_ok):
            res = gp.find_places("Bahria Town Phase 8", "electrician", "electrician", "home_service")
        self.assertEqual(res["search"]["routing"], "road")
        p = res["providers"][0]
        self.assertEqual(p["distance_type"], "road")
        self.assertAlmostEqual(p["distance_km"], round(p["straight_line_km"] * 1.3, 2), delta=0.02)


# ─────────────────────────────────────────────────────────────
# Recommendation agent: safety net, validation, fallback, ordering
# ─────────────────────────────────────────────────────────────

def providers_for(query: str, origin=ORIGIN, km_step=None) -> list:
    out = []
    for i, place in enumerate(SEARCH[query]):
        p = gp.build_provider(place, origin, query, fetched_at=0,
                              now=datetime(2025, 6, 3, 15, 0, tzinfo=KARACHI))
        if p:
            out.append(p)
    return out


def item(key, label, category, search_item):
    return {"key": key, "label": label, "category": category, "search_item": search_item,
            "service_type": search_item}


ICE = item("ice_cream", "Ice cream", "food", "ice cream")
GYM = item("gym", "Gym", "other", "gym")
BIRYANI = item("biryani", "Biryani", "food", "biryani")

SCHOOL = {
    "id": "school-1", "displayName": {"text": "Gymkhana Grammar School"},
    "formattedAddress": "Phase 8, Bahria Town, Rawalpindi", "location": {"latitude": 33.48, "longitude": 73.08},
    "types": ["school", "point_of_interest", "establishment"], "primaryType": "school",
    "primaryTypeDisplayName": {"text": "School"}, "rating": 4.9, "userRatingCount": 300,
}
UNIVERSITY = {
    "id": "uni-1", "displayName": {"text": "Fitness Sciences University"},
    "formattedAddress": "Rawalpindi", "location": {"latitude": 33.47, "longitude": 73.07},
    "types": ["university", "point_of_interest", "establishment"], "primaryType": "university",
    "rating": 4.8, "userRatingCount": 900,
}


def build(place):
    return gp.build_provider(place, ORIGIN, "gym", fetched_at=0)


class SafetyNetTests(unittest.TestCase):
    def test_school_and_university_rejected_for_gym(self):
        provs = providers_for("gym") + [build(SCHOOL), build(UNIVERSITY)]
        for use_llm in (False, True):
            llm = json.dumps({"relevant_ids": ["p1"], "best_match_id": "p1", "best_match_reason": "Close by.",
                              "rejected": []})
            with mock.patch.object(ra, "call_llm", return_value=(llm, "fake-model")):
                rec = ra.recommend("I need a gym", {}, GYM, provs, use_llm=use_llm)
            self.assertNotIn("school-1", rec["relevant_ids"])
            self.assertNotIn("uni-1", rec["relevant_ids"])
            self.assertIn("school-1", [r["id"] for r in rec["rejected"]])

    def test_off_target_results_rejected_for_ice_cream(self):
        provs = providers_for("ice cream")
        rec = ra.recommend("I want ice cream", {}, ICE, provs, use_llm=False)
        names = {p["place_id"]: p["name"] for p in provs}
        kept = [names[i] for i in rec["relevant_ids"]]
        self.assertNotIn("pinkies", kept)                    # fast food restaurant
        self.assertNotIn("Sweet Creme - Bahria Phase 7, Rawalpindi", kept)  # dessert shop, no ice cream fact
        self.assertNotIn("City Ice Land", kept)              # juice shop
        self.assertIn("Soft Swirl", kept)
        self.assertIn("Chefi N Juicery", kept)               # also listed as an ice cream shop


class RecommendationValidationTests(unittest.TestCase):
    def setUp(self):
        self.provs = providers_for("ice cream")
        for i, p in enumerate(self.provs):
            p["distance_km"], p["distance_type"], p["travel_time_min"] = 1.0 + i, "road", 3 + i

    def run_llm(self, payload, provs=None, it=ICE):
        text = payload if isinstance(payload, str) else json.dumps(payload)
        with mock.patch.object(ra, "call_llm", return_value=(text, "fake-model")):
            return ra.recommend("I want it in Bahria Town Phase 8", {}, it, provs or self.provs)

    def test_invalid_json_falls_back(self):
        rec = self.run_llm("not json at all")
        self.assertEqual(rec["method"], "deterministic_fallback")
        self.assertTrue(rec["relevant_ids"])
        self.assertIn(rec["best_match_id"], rec["relevant_ids"])

    def test_llm_error_falls_back(self):
        with mock.patch.object(ra, "call_llm", side_effect=RuntimeError("down")):
            rec = ra.recommend("ice cream", {}, ICE, self.provs)
        self.assertEqual(rec["method"], "deterministic_fallback")
        self.assertIn("RuntimeError", rec["llm_error"])

    def test_unknown_id_falls_back(self):
        rec = self.run_llm({"relevant_ids": ["p1", "p999"], "best_match_id": "p1", "best_match_reason": "x"})
        self.assertEqual(rec["method"], "deterministic_fallback")

    def test_best_not_in_relevant_falls_back(self):
        rec = self.run_llm({"relevant_ids": ["p1"], "best_match_id": "p2", "best_match_reason": "x"})
        self.assertEqual(rec["method"], "deterministic_fallback")

    def test_valid_output_is_used_and_strong_types_kept(self):
        rec = self.run_llm({"relevant_ids": ["p1"], "best_match_id": "p1",
                            "best_match_reason": "Rated 4.8 from 46 reviews, 1 km by road and open now.",
                            "rejected": [{"id": "p2", "reason": "not sure"}]})
        self.assertEqual(rec["method"], "llm")
        first = self.provs[0]
        self.assertEqual(first["name"], "Soft Scoop")
        self.assertEqual(rec["best_match_id"], first["place_id"])
        self.assertEqual(rec["reason_source"], "llm")
        # p2 (Soft Swirl) is an ice cream shop: kept even though the model dropped it.
        self.assertIn(self.provs[1]["place_id"], rec["relevant_ids"])

    def test_invented_numbers_or_tech_words_replace_reason(self):
        for reason in ("Rated 4.9 from 2,000 reviews.", "Best result from the Google API.", "p1 is best."):
            rec = self.run_llm({"relevant_ids": ["p1"], "best_match_id": "p1", "best_match_reason": reason})
            self.assertEqual(rec["method"], "llm")
            self.assertEqual(rec["reason_source"], "deterministic")
            self.assertEqual(rec["best_match_reason"],
                             "Listed as an ice cream shop. Rated 4.8 from 46 reviews, 1 km by road "
                             "(about 3 min drive), open now.")

    def test_clearly_worse_best_is_overridden(self):
        provs = copy.deepcopy(self.provs[:2])
        provs[0].update(rating=5.0, rating_count=3, distance_km=19.0, open_now=False)
        provs[1].update(rating=4.5, rating_count=1500, distance_km=1.0, open_now=True)
        rec = self.run_llm({"relevant_ids": ["p1", "p2"], "best_match_id": "p1",
                            "best_match_reason": "Rated 5.0 from 3 reviews."}, provs)
        self.assertEqual(rec["best_match_id"], provs[1]["place_id"])
        self.assertIsNotNone(rec["best_override"])

    def test_llm_cannot_keep_dish_place_without_evidence(self):
        provs = providers_for("biryani restaurant")
        survivors = [p for p in provs if ra.assess(p, BIRYANI)["allowed"]]
        names = [p["name"] for p in survivors]
        cuizine = "p" + str(names.index("Karachi Cuizine") + 1)
        taj = "p" + str(names.index("Taj Mahal Restaurant & Biryani House") + 1)
        rec = self.run_llm({"relevant_ids": [cuizine, taj], "best_match_id": cuizine,
                            "best_match_reason": "Rated 4.5 from 239 reviews."}, provs, BIRYANI)
        by_id = {p["place_id"]: p["name"] for p in provs}
        self.assertEqual(rec["method"], "llm")
        self.assertEqual([by_id[i] for i in rec["relevant_ids"]], ["Taj Mahal Restaurant & Biryani House"])
        self.assertEqual(by_id[rec["best_match_id"]], "Taj Mahal Restaurant & Biryani House")
        self.assertIn("Karachi Cuizine", [r["name"] for r in rec["rejected"]])

    def test_deterministic_dish_needs_evidence(self):
        provs = providers_for("biryani restaurant")
        rec = ra.recommend("biryani", {}, BIRYANI, provs, use_llm=False)
        names = {p["place_id"]: p["name"] for p in provs}
        kept = [names[i] for i in rec["relevant_ids"]]
        self.assertTrue(kept)
        self.assertTrue(all(re.search(r"biry?ani", n, re.I) for n in kept))
        self.assertNotIn("Rice Hub", kept)


class OrderingTests(unittest.TestCase):
    def mk(self, pid, rating, count, km, open_now=True):
        return {"place_id": pid, "name": pid, "rating": rating, "rating_count": count, "distance_km": km,
                "open_now": open_now, "types": [], "primary_type": None}

    def test_bayesian_rating_order(self):
        few = self.mk("few", 5.0, 3, 1.0)
        many = self.mk("many", 4.5, 1500, 2.0)
        none = self.mk("none", None, None, 0.5)
        mid = self.mk("mid", 4.1, 40, 3.0)
        provs = [few, many, none, mid]
        scores = {p["place_id"]: ra.balance_score(p) for p in provs}
        orders = ra.order_results(provs, "mid", scores)
        self.assertEqual(orders["order_rating"], ["many", "few", "mid", "none"])
        self.assertEqual(orders["order_distance"], ["none", "few", "many", "mid"])
        self.assertEqual(orders["order_best"][0], "mid")
        self.assertEqual(sorted(orders["order_best"]), sorted(orders["order_rating"]))
        self.assertLess(ra.bayesian_rating(few), ra.bayesian_rating(many))

    def test_limit_ten(self):
        provs = [self.mk(f"x{i}", 4.0, 10, i) for i in range(15)]
        scores = {p["place_id"]: ra.balance_score(p) for p in provs}
        orders = ra.order_results(provs, None, scores)
        self.assertEqual(len(orders["order_best"]), 10)
        self.assertEqual(set(orders["order_best"]), set(orders["order_distance"]))


# ─────────────────────────────────────────────────────────────
# Menu links
# ─────────────────────────────────────────────────────────────

class MenuLinkTests(TempCacheMixin, unittest.TestCase):
    BASE = "https://example-restaurant.pk/"

    def test_extraction(self):
        html = """
        <nav><a href="#" class="toggle">Menu</a><a href="#menu">Menu</a><a href="/">Home</a></nav>
        <a href="/about">About us</a>
        <a href="/our-menu/">View Menu</a>
        """
        self.assertEqual(gp.extract_menu_url(html, self.BASE), "https://example-restaurant.pk/our-menu/")
        pdf = '<a href="files/Menu-2025.pdf">Download</a><a href="/contact">Contact</a>'
        self.assertEqual(gp.extract_menu_url(pdf, self.BASE), "https://example-restaurant.pk/files/Menu-2025.pdf")
        self.assertIsNone(gp.extract_menu_url('<a href="/about">About</a><a href="#menu">Menu</a>', self.BASE))
        self.assertIsNone(gp.extract_menu_url('<a href="/menumaker">x</a>'.replace("menu", "men"), self.BASE))
        self.assertIsNone(gp.extract_menu_url("<html><body>no links</body></html>", self.BASE))
        self.assertEqual(gp.extract_menu_url('<a href="https://order.example.com/x"><span>Our menu</span></a>',
                                             self.BASE), "https://order.example.com/x")

    def test_add_menu_links_parallel_max_five_and_skips_social(self):
        provs = [{"name": f"R{i}", "website": f"https://r{i}.pk/"} for i in range(7)]
        provs.insert(0, {"name": "FB", "website": "https://www.facebook.com/somepage"})
        provs.append({"name": "None", "website": None})
        fetched = []

        def fake_get(url, **kw):
            fetched.append(url)
            assert kw["timeout"] == gp.MENU_TIMEOUT_SECONDS
            html = '<a href="/menu">Menu</a>' if url.startswith("https://r1.") else '<a href="/x">x</a>'
            return FakeResponse(text=html, headers={"Content-Type": "text/html"}, url=url)

        with mock.patch.object(gp.requests, "get", side_effect=fake_get):
            stats = gp.add_menu_links(provs)
        self.assertEqual(stats["sites_checked"], 5)
        self.assertNotIn("https://www.facebook.com/somepage", fetched)
        self.assertEqual(len(fetched), 5)
        by_name = {p["name"]: p["menu_url"] for p in provs}
        self.assertEqual(by_name["R1"], "https://r1.pk/menu")
        self.assertIsNone(by_name["R0"])
        self.assertIsNone(by_name["R6"])  # beyond the 5-site limit
        self.assertIsNone(by_name["FB"])

    def test_fetch_failure_gives_null(self):
        provs = [{"name": "A", "website": "https://a.pk/"}]
        with mock.patch.object(gp.requests, "get", side_effect=requests.Timeout("slow")):
            gp.add_menu_links(provs)
        self.assertIsNone(provs[0]["menu_url"])


# ─────────────────────────────────────────────────────────────
# Matching service + formatter shape
# ─────────────────────────────────────────────────────────────

PROVIDER_FIELDS = {
    "name": (str,), "address": (str,), "distance_km": (float, int), "source": (str,),
    "category_label": (str,), "match_reason": (str,), "distance_type": (str,),
    "rating_verified": (bool,), "place_id": (str,), "services": (list,),
}
NULLABLE_FIELDS = {
    "rating": (float, int), "matching_score": (float, int), "travel_time_min": (int,), "phone": (str,),
    "rating_count": (int,), "phone_international": (str,), "website": (str,), "maps_url": (str,),
    "menu_url": (str,), "open_now": (bool,), "hours_today": (str,), "opening_hours": (list,),
    "price_level": (str,), "price_range": (str,), "summary": (str,),
}
FORBIDDEN_USER_TEXT = re.compile(r"google places|\bapis?\b|geoapify|openstreetmap|osrm|pipeline|\bagents?\b", re.I)


class FormatterShapeTests(TempCacheMixin, unittest.TestCase):
    def state_for(self, query, it, category, message):
        provs = providers_for(query)
        for i, p in enumerate(provs):
            p["distance_km"], p["distance_type"], p["travel_time_min"] = round(1 + i * 0.7, 2), "road", 2 + i
        context = {"user_message": message, "request_category": category, "item": it,
                   "plural": "places", "area": "Bahria Town Phase 8"}
        site = '<a href="/menu.pdf">Our Menu</a>'
        with mock.patch.object(ra, "call_llm", side_effect=RuntimeError("offline")), \
             mock.patch.object(gp.requests, "get", return_value=FakeResponse(
                 text=site, headers={"Content-Type": "text/html"}, url="https://www.hico.pk/")):
            matching = matching_service.rank_providers(provs, {"location": "Bahria Town Phase 8"}, context)
        return {
            "pipeline_status": "results_ready", "intent": {"location": "Bahria Town Phase 8"},
            "request_category": category, "matching": matching, "selected_provider": matching["selected_provider"],
            "discovery": {"resolved_location": {"label": "Phase 8 Bahria Town, Rawalpindi", "precision": "exact",
                                                "note": None, "lat": ORIGIN[0], "lng": ORIGIN[1]}},
            "agent_trace": [],
        }

    def check_provider(self, p):
        for key, types in PROVIDER_FIELDS.items():
            self.assertIsInstance(p[key], types, key)
        for key, types in NULLABLE_FIELDS.items():
            self.assertIn(key, p)
            if p[key] is not None:
                self.assertIsInstance(p[key], types, key)
        self.assertEqual(p["source"], "google_places")
        self.assertEqual(p["rating_verified"], p["rating"] is not None)
        if p["price_level"] is not None:
            self.assertIn(p["price_level"], {"Inexpensive", "Moderate", "Expensive", "Very expensive", "Free"})
        self.assertFalse(FORBIDDEN_USER_TEXT.search(p["match_reason"]))

    def test_food_shape(self):
        out = format_orchestration_response(self.state_for("ice cream", ICE, "food", "I want ice cream"))
        recs = out["recommendations"]
        self.assertEqual(set(recs), {"best_match_id", "best_match_reason", "order_best", "order_distance",
                                     "order_rating", "attribution"})
        self.assertEqual(recs["attribution"], "Google")
        ids = [p["place_id"] for p in out["top_matches"]]
        self.assertLessEqual(len(ids), 10)
        self.assertEqual(ids, recs["order_best"])
        self.assertEqual(sorted(ids), sorted(recs["order_distance"]))
        self.assertEqual(sorted(ids), sorted(recs["order_rating"]))
        self.assertEqual(out["selected_provider"]["place_id"], recs["best_match_id"])
        self.assertEqual(ids[0], recs["best_match_id"])
        self.assertEqual(out["matching_reason"], recs["best_match_reason"])
        self.assertIsNone(out["pricing"])
        self.check_provider(out["selected_provider"])
        for p in out["top_matches"]:
            self.check_provider(p)
        self.assertFalse(FORBIDDEN_USER_TEXT.search(out["matching_reason"]))
        hico = next((p for p in out["top_matches"] if p["website"] == "https://www.hico.pk/"), None)
        self.assertIsNotNone(hico)
        self.assertEqual(hico["menu_url"], "https://www.hico.pk/menu.pdf")
        distances = [next(p for p in out["top_matches"] if p["place_id"] == i)["distance_km"]
                     for i in recs["order_distance"]]
        self.assertEqual(distances, sorted(distances))

    def test_home_service_has_no_menu_fetch(self):
        with mock.patch.object(gp, "add_menu_links", side_effect=AssertionError("menus for home services")):
            state = self.state_for("electrician", item("electrician", "Electrician", "home_service", "electrician"),
                                   "home_service", "I need an electrician")
        out = format_orchestration_response(state)
        self.assertTrue(out["top_matches"])
        self.assertTrue(all(p["menu_url"] is None for p in out["top_matches"]))

    def test_formatted_provider_round_trips_for_booking(self):
        """/api/book receives the formatted provider; formatting it again keeps the fields."""
        out = format_orchestration_response(self.state_for("gym", GYM, "other", "I need a gym"))
        sel = out["selected_provider"]
        again = format_orchestration_response({"matching": {"top_matches": out["top_matches"]},
                                               "selected_provider": sel, "pipeline_status": "booking_confirmed"})
        for key in ("place_id", "rating_count", "maps_url", "services", "matching_score", "opening_hours"):
            self.assertEqual(again["selected_provider"][key], sel[key], key)
        self.assertIsNone(again["recommendations"])

    def test_no_relevant_places_means_no_providers(self):
        provs = [build(SCHOOL)]
        res = matching_service.rank_providers(provs, {}, {"user_message": "gym", "item": GYM,
                                                          "request_category": "other"})
        self.assertEqual(res["status"], "no_providers")
        self.assertEqual(res["top_matches"], [])


if __name__ == "__main__":
    unittest.main()

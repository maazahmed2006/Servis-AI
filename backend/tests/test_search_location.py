"""
Single search location (state["search_location"]): priority rules A-E, ambiguity,
region_hint as a bias only, request validation, location cache key, and that
discovery, distances, ranking, relevance check, pricing and the response all use
the same point. Bookings store the provider phone in E.164.

No network: Google, OSRM, the LLMs and Supabase are replaced with fakes.
"""

import copy
import os
import shutil
import sys
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest import mock

from geopy.distance import geodesic

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from agents import recommendation_agent as ra  # noqa: E402
from orchestration import search_location as sl  # noqa: E402
from orchestration import service_pipeline as sp  # noqa: E402
from services import ranking  # noqa: E402
from tools import google_places_tool as gp  # noqa: E402
from utils.response_formatter import format_orchestration_response  # noqa: E402

F8_GPS = (33.7106, 73.0379)          # F-8 Markaz, Islamabad (the device's point)
BAHRIA_PHASE_8 = (33.4977, 73.1136)  # Bahria Town Phase 8, Rawalpindi (the prompt's place)


def components(country_long, country_short, locality=None):
    out = [{"longText": country_long, "shortText": country_short, "types": ["country", "political"]}]
    if locality:
        out.insert(0, {"longText": locality, "shortText": locality, "types": ["locality", "political"]})
    return out


def area(pid, name, address, point, country=("Pakistan", "PK"), city=None):
    return {"id": pid, "displayName": {"text": name}, "formattedAddress": address,
            "location": {"latitude": point[0], "longitude": point[1]},
            "types": ["sublocality_level_1", "sublocality", "political"],
            "addressComponents": components(*country, city)}


PHASE_8 = area("phase8", "Phase 8", "Phase 8 Bahria Town, Rawalpindi, Pakistan", BAHRIA_PHASE_8, city="Rawalpindi")
F_8 = area("f8", "F-8", "F-8, Islamabad, Pakistan", (33.7090, 73.0370), city="Islamabad")
G_13 = area("g13", "G-13", "G-13, Islamabad, Pakistan", (33.6480, 72.9630), city="Islamabad")
MODEL_TOWN_LHR = area("mt-lhr", "Model Town", "Model Town, Lahore, Pakistan", (31.4830, 74.3260), city="Lahore")
MODEL_TOWN_GB = area("mt-gb", "Model Town", "Model Town, Leicester, UK", (52.6369, -1.1398),
                     country=("United Kingdom", "GB"), city="Leicester")


def plumber(pid, name, point, country="PK", rating=4.5, count=100, phone=("0300 1234567", "+92 300 1234567")):
    return {"id": pid, "displayName": {"text": name}, "formattedAddress": f"{name} address",
            "location": {"latitude": point[0], "longitude": point[1]},
            "types": ["plumber", "point_of_interest"], "primaryType": "plumber",
            "primaryTypeDisplayName": {"text": "Plumber"}, "rating": rating, "userRatingCount": count,
            "nationalPhoneNumber": phone[0], "internationalPhoneNumber": phone[1],
            "addressComponents": components("Pakistan", country) if country else [],
            "utcOffsetMinutes": 300}


# Plumbers around F-8 (GPS) and around Bahria Town Phase 8 (prompt place).
NEAR_F8 = [plumber("f8-a", "F8 Plumbing", (33.7150, 73.0400)),
           plumber("f8-b", "Markaz Plumbers", (33.7050, 73.0300), rating=4.8, count=300),
           plumber("f8-c", "Blue Area Pipe Fix", (33.7200, 73.0600), rating=4.1, count=40)]
NEAR_BAHRIA = [plumber("bt-a", "Bahria Plumbing", (33.5000, 73.1150))]


class FakeResponse:
    def __init__(self, payload, status=200):
        self._payload, self.status_code = payload, status

    def json(self):
        return self._payload

    def raise_for_status(self):
        pass


class FakeGoogle:
    """Location lookups (by token key) and searches (by nearest result set to the bias centre)."""

    def __init__(self, locations=None, searches=None):
        self.calls = []
        self.locations = locations or {}
        self.searches = searches or []  # [(center, places)]

    def location_calls(self):
        return [c for c in self.calls if "locationBias" not in c]

    def search_calls(self):
        return [c for c in self.calls if "locationBias" in c]

    def __call__(self, url, json=None, headers=None, timeout=None):
        self.calls.append(copy.deepcopy(json))
        if "locationBias" in json:
            c = json["locationBias"]["circle"]["center"]
            center = (c["latitude"], c["longitude"])
            near = [places for point, places in self.searches if geodesic(center, point).km < 15]
            return FakeResponse({"places": copy.deepcopy(near[0] if near else [])})
        key = " ".join(gp._location_tokens(json["textQuery"]))
        if json.get("regionCode"):
            key += f"|region={json['regionCode']}"
        return FakeResponse({"places": copy.deepcopy(self.locations.get(key, []))})


def osrm_fail(*a, **k):
    raise gp.requests.Timeout("no routing in tests")


def intent_result(location, service="plumber", category="home_service", status=None, missing=None,
                  confidence=None, question=None):
    missing = list(missing if missing is not None else ([] if location else ["location"]))
    if confidence is None:
        confidence = 0.9 if location else 0.6
    if status is None:
        status = "intent_extracted" if confidence >= 0.8 else "clarification_needed"
    if question is None and not location:
        question = "Which area or neighbourhood (and city) should I search in?"
    return {"status": status, "agent_trace": [], "intent": {
        "category": category, "search_item": service, "service_type": service, "location": location,
        "city": None, "confidence": confidence, "missing_fields": missing, "urgency": "scheduled",
        "clarification_question": question}}


class Env(unittest.TestCase):
    """Temporary cache, test key, no real HTTP, no real LLM."""

    def setUp(self):
        self.tmp = tempfile.mkdtemp(prefix="servis-cache-")
        self.llm_payloads = []

        def no_llm(system, user):
            self.llm_payloads.append(user)
            raise RuntimeError("no LLM in tests")

        self.patches = [
            mock.patch.object(gp, "CACHE_DIR", Path(self.tmp)),
            mock.patch.dict(os.environ, {"GOOGLE_MAPS_API_KEY": "test-key", "GOOGLE_PLACES_DAILY_LIMIT": "100"}),
            mock.patch.object(gp.requests, "get", side_effect=osrm_fail),
            mock.patch.object(ra, "call_llm", side_effect=no_llm),
        ]
        for p in self.patches:
            p.start()

    def tearDown(self):
        for p in reversed(self.patches):
            p.stop()
        shutil.rmtree(self.tmp, ignore_errors=True)

    def run_pipeline(self, intent, location_request=None, google=None, flags=None):
        google = google or FakeGoogle()
        with mock.patch.object(sp, "run_intent_agent", return_value=copy.deepcopy(intent)), \
             mock.patch.object(gp.requests, "post", side_effect=google):
            state = sp.service_pipeline.run_pre_booking({
                "user_message": "I need a plumber", "agent_trace": [], "simulation_flags": flags or {},
                "location_request": location_request or {},
            })
        return state, format_orchestration_response(state), google


def gps_request(point=F8_GPS, hint=None, source=None, accuracy=20.0):
    return {"use_current_location": True,
            "current_location": {"lat": point[0], "lng": point[1], "accuracy_m": accuracy},
            "region_hint": hint, "region_hint_source": source}


# ─────────────────────────────────────────────────────────────
# Rules A-E
# ─────────────────────────────────────────────────────────────

class PriorityRuleTests(Env):
    def google(self):
        return FakeGoogle({"bahria town phase 8": [PHASE_8], "bahria town phase 8|region=PK": [PHASE_8]},
                          [(F8_GPS, NEAR_F8), (BAHRIA_PHASE_8, NEAR_BAHRIA)])

    def test_a_prompt_location_with_region_hint_bias(self):
        state, out, g = self.run_pipeline(intent_result("Bahria Town Phase 8"),
                                          {"region_hint": "PK", "region_hint_source": "sim"}, self.google())
        self.assertEqual(len(g.location_calls()), 1)
        self.assertEqual(g.location_calls()[0]["regionCode"], "PK")  # bias in the lookup
        ru = out["request_understanding"]
        self.assertEqual(ru["location_source"], "prompt")
        self.assertEqual(ru["prompt_location"], "Bahria Town Phase 8")
        self.assertEqual(ru["resolved_location"]["country_code"], "PK")
        self.assertEqual((ru["resolved_location"]["lat"], ru["resolved_location"]["lng"]), BAHRIA_PHASE_8)
        center = g.search_calls()[0]["locationBias"]["circle"]["center"]
        self.assertEqual((center["latitude"], center["longitude"]), BAHRIA_PHASE_8)
        self.assertEqual(out["selected_provider"]["name"], "Bahria Plumbing")
        self.assertEqual(out["status"], "awaiting_booking_confirmation")  # PK -> pricing
        self.assertEqual(out["pricing"]["currency"], "PKR")

    def test_b_current_location_overrides_prompt_location(self):
        state, out, g = self.run_pipeline(intent_result("Bahria Town Phase 8"), gps_request(), self.google())
        # The prompt place is not looked up (no Google call for it).
        self.assertEqual(g.location_calls(), [])
        self.assertEqual(len(g.search_calls()), 1)
        center = g.search_calls()[0]["locationBias"]["circle"]["center"]
        self.assertEqual((center["latitude"], center["longitude"]), F8_GPS)
        self.assertNotIn("regionCode", g.search_calls()[0])  # no hint, country unknown before search

        ru = out["request_understanding"]
        self.assertEqual(ru["location_source"], "current_location")
        self.assertEqual(ru["prompt_location"], "Bahria Town Phase 8")
        self.assertEqual(ru["resolved_location"]["label"], "Your current location")
        self.assertEqual(ru["resolved_location"]["precision"], "current_location")
        self.assertEqual((ru["resolved_location"]["lat"], ru["resolved_location"]["lng"]), F8_GPS)
        self.assertEqual(ru["resolved_location"]["country_code"], "PK")  # from the discovered places

        # Distances (and the ranking's distance part) are from the GPS point, not Bahria Town.
        names = {p["name"] for p in out["top_matches"]}
        self.assertEqual(names, {"F8 Plumbing", "Markaz Plumbers", "Blue Area Pipe Fix"})
        for p in out["top_matches"]:
            place = next(x for x in NEAR_F8 if x["displayName"]["text"] == p["name"])
            point = (place["location"]["latitude"], place["location"]["longitude"])
            self.assertAlmostEqual(p["distance_km"], round(geodesic(F8_GPS, point).km, 2), places=2)
            self.assertLess(p["distance_km"], 5)
            self.assertGreater(geodesic(BAHRIA_PHASE_8, point).km, 20)
            self.assertAlmostEqual(p["matching_scores"]["distance_score"],
                                   round(ranking.proximity_score(p["distance_km"]), 3), places=3)
        # The relevance check is told the real search area, not the prompt's place.
        self.assertTrue(self.llm_payloads)
        self.assertIn("near the user's current location", self.llm_payloads[0])
        self.assertNotIn("Bahria", self.llm_payloads[0].split('"location"')[1][:60])
        # PK from real data -> pricing.
        self.assertEqual(out["status"], "awaiting_booking_confirmation")
        self.assertEqual(state["search_location"]["country_source"], "discovered_places")
        # The intent itself carries no coordinates (bookings store intent fields).
        self.assertNotIn("33.71", str(state["intent"]))

    def test_c_no_prompt_location_uses_gps(self):
        state, out, g = self.run_pipeline(intent_result(None), gps_request(), self.google())
        self.assertNotEqual(out["status"], "clarification_needed")
        self.assertEqual(g.location_calls(), [])
        ru = out["request_understanding"]
        self.assertEqual(ru["location_source"], "current_location")
        self.assertIsNone(ru["prompt_location"])
        self.assertIsNone(ru["clarification_question"])
        self.assertIsNone(ru["clarification_reason"])
        self.assertNotIn("location", ru["missing_fields"])
        self.assertTrue(out["top_matches"])

    def test_d_no_location_asks_where_without_google(self):
        g = FakeGoogle()
        with mock.patch.object(gp, "_text_search", side_effect=AssertionError("no Google call")):
            state, out, _ = self.run_pipeline(intent_result(None), {}, g)
        self.assertEqual(out["status"], "clarification_needed")
        ru = out["request_understanding"]
        self.assertEqual(ru["clarification_reason"], "location_missing")
        self.assertTrue(ru["clarification_question"])
        self.assertIsNone(ru["location_source"])
        self.assertEqual(g.calls, [])

    def test_e_current_location_requested_but_missing(self):
        for req in ({"use_current_location": True},
                    {"use_current_location": True, "current_location": None}):
            g = FakeGoogle()
            with mock.patch.object(gp, "_text_search", side_effect=AssertionError("no Google call")):
                _, out, _ = self.run_pipeline(intent_result("Bahria Town Phase 8"), req, g)
            self.assertEqual(out["status"], "clarification_needed")
            self.assertEqual(out["request_understanding"]["clarification_reason"], "current_location_unavailable")
            self.assertEqual(out["request_understanding"]["prompt_location"], "Bahria Town Phase 8")
            self.assertEqual(g.calls, [])

    def test_coords_ignored_when_use_current_location_false(self):
        req = gps_request()
        req["use_current_location"] = False
        _, out, g = self.run_pipeline(intent_result("Bahria Town Phase 8"), req, self.google())
        self.assertEqual(out["request_understanding"]["location_source"], "prompt")
        self.assertEqual(len(g.location_calls()), 1)

    def test_service_missing_reason(self):
        intent = intent_result("Bahria Town Phase 8", service=None, missing=["service_type"], confidence=0.5,
                               question="What service or item are you looking for?")
        _, out, g = self.run_pipeline(intent, gps_request(), self.google())
        self.assertEqual(out["request_understanding"]["clarification_reason"], "service_missing")
        self.assertEqual(g.calls, [])

    def test_gps_with_region_hint_sets_region_code_bias_only(self):
        _, out, g = self.run_pipeline(intent_result(None), gps_request(hint="GB", source="network"), self.google())
        self.assertEqual(g.search_calls()[0]["regionCode"], "GB")
        # Bias only: the places found are Pakistani and are kept; the country comes from them.
        self.assertTrue(out["top_matches"])
        self.assertEqual(out["request_understanding"]["resolved_location"]["country_code"], "PK")

    def test_locale_region_hint_is_ignored(self):
        _, _, g = self.run_pipeline(intent_result(None), gps_request(hint="US", source="locale"), self.google())
        self.assertNotIn("regionCode", g.search_calls()[0])

    def test_mock_toggle_measures_from_gps(self):
        from services import matching_service
        with mock.patch.object(matching_service, "get_reputation_adjustment",
                               return_value={"reputation_score": 0.75, "future_matching_impact": 0}):
            _, out, g = self.run_pipeline(intent_result(None), gps_request(), FakeGoogle(),
                                          flags={"simulate_maps_failure": True})
        self.assertEqual(g.calls, [])
        self.assertTrue(out["top_matches"])
        self.assertTrue(all(p["source"] == "mock_fallback" for p in out["top_matches"]))
        self.assertTrue(all(p["distance_km"] != 5.0 for p in out["top_matches"]))


class CurrentLocationCountryTests(Env):
    def run_with(self, places):
        g = FakeGoogle({}, [(F8_GPS, places)])
        return self.run_pipeline(intent_result(None), gps_request(), g)

    def test_mixed_countries_give_country_unknown(self):
        places = [plumber("a", "A Plumbing", (33.7150, 73.0400), country="PK"),
                  plumber("b", "B Plumbing", (33.7050, 73.0300), country="IN")]
        _, out, _ = self.run_with(places)
        self.assertIsNone(out["request_understanding"]["resolved_location"]["country_code"])
        self.assertIsNone(out["pricing"])
        self.assertEqual(out["pricing_unavailable_reason"], "country_unknown")

    def test_places_without_country_give_country_unknown(self):
        _, out, _ = self.run_with([plumber("a", "A Plumbing", (33.7150, 73.0400), country=None)])
        self.assertEqual(out["pricing_unavailable_reason"], "country_unknown")

    def test_no_places_message_names_current_location(self):
        _, out, _ = self.run_with([])
        self.assertEqual(out["status"], "no_providers")
        self.assertIn("your current location", out["fallback_response"]["message"])


# ─────────────────────────────────────────────────────────────
# Prompt location resolution: ambiguity, bias, cache, regressions
# ─────────────────────────────────────────────────────────────

class PromptResolutionTests(Env):
    def resolve(self, location, locations, hint=None, source="sim", city=None):
        g = FakeGoogle(locations)
        intent = intent_result(location)["intent"]
        intent["city"] = city
        with mock.patch.object(gp.requests, "post", side_effect=g):
            res = sl.resolve_search_location(intent, "intent_extracted",
                                             {"region_hint": hint, "region_hint_source": source})
        return res, g

    def test_candidates_in_different_countries_are_ambiguous(self):
        res, _ = self.resolve("Model Town", {"model town": [MODEL_TOWN_LHR, MODEL_TOWN_GB]})
        self.assertEqual(res["status"], "clarification_needed")
        self.assertEqual(res["reason"], "location_ambiguous")
        self.assertIn("Model Town, Lahore", res["question"])
        self.assertIn("Leicester", res["question"])

    def test_region_hint_separates_candidates(self):
        res, g = self.resolve("Model Town", {"model town|region=PK": [MODEL_TOWN_LHR, MODEL_TOWN_GB]}, hint="PK")
        self.assertEqual(res["status"], "resolved")
        self.assertEqual(res["search_location"]["country_code"], "PK")
        self.assertEqual(g.calls[0]["regionCode"], "PK")

    def test_region_hint_is_not_a_filter(self):
        # A hint matching neither candidate does not pick one and does not drop them.
        res, _ = self.resolve("Model Town", {"model town|region=US": [MODEL_TOWN_LHR, MODEL_TOWN_GB]}, hint="US")
        self.assertEqual(res["reason"], "location_ambiguous")
        # A hint for another country does not reject the only match.
        res, _ = self.resolve("Bahria Town Phase 8", {"bahria town phase 8|region=GB": [PHASE_8]}, hint="GB")
        self.assertEqual(res["status"], "resolved")
        self.assertEqual(res["search_location"]["country_code"], "PK")

    def test_candidates_in_same_area_are_not_ambiguous(self):
        f8_b = copy.deepcopy(F_8)
        f8_b["id"], f8_b["location"] = "f8-b", {"latitude": 33.7150, "longitude": 73.0450}
        res, _ = self.resolve("F-8", {"f 8 islamabad": [F_8, f8_b]}, city="Islamabad")
        self.assertEqual(res["status"], "resolved")
        self.assertEqual(res["search_location"]["place_id"], "f8")

    def test_validation_failure_is_location_ambiguous(self):
        awami = area("awami", "Awami villas 5", "Phase 8 Bahria Town, Rawalpindi", (33.48, 73.08))
        res, _ = self.resolve("Punjab Villas 5", {"punjab villas 5": [awami]})
        self.assertEqual(res["status"], "clarification_needed")
        self.assertEqual(res["reason"], "location_ambiguous")
        self.assertIn("Punjab Villas 5", res["question"])

    def test_pakistani_sectors_still_resolve(self):
        res, _ = self.resolve("F-8", {"f 8 islamabad": [F_8]}, city="Islamabad")
        self.assertEqual(res["status"], "resolved")
        self.assertEqual(res["search_location"]["label"], "F-8, Islamabad")
        self.assertEqual(res["search_location"]["source"], "prompt")
        res, _ = self.resolve("G-13", {"g 13 islamabad": [G_13]}, city="Islamabad")
        self.assertEqual(res["status"], "resolved")
        self.assertEqual(res["search_location"]["country_code"], "PK")

    def test_daily_limit_is_search_unavailable(self):
        with mock.patch.dict(os.environ, {"GOOGLE_PLACES_DAILY_LIMIT": "0"}):
            res, g = self.resolve("F-8", {"f 8": [F_8]})
        self.assertEqual(res["status"], "search_unavailable")
        self.assertEqual(res["unavailable_reason"], "daily_limit")
        self.assertEqual(g.calls, [])


class LocationCacheKeyTests(Env):
    def test_key_includes_region_hint(self):
        self.assertEqual(gp._location_cache_key("Bahria Town Ph 8"), "bahria town phase 8")
        self.assertEqual(gp._location_cache_key("Bahria Town Ph 8", "pk"), "bahria town phase 8|region=PK")
        self.assertEqual(gp._location_cache_key("", "PK"), "")

    def test_hinted_and_unhinted_lookups_are_cached_separately(self):
        g = FakeGoogle({"bahria town phase 8": [PHASE_8], "bahria town phase 8|region=PK": [PHASE_8]})
        with mock.patch.object(gp.requests, "post", side_effect=g):
            gp.resolve_location("Bahria Town Phase 8")
            gp.resolve_location("Bahria Town Phase 8", region_hint="PK")
            self.assertEqual(len(g.calls), 2)
            self.assertNotIn("regionCode", g.calls[0])
            self.assertEqual(g.calls[1]["regionCode"], "PK")
            gp.resolve_location("bahria town ph 8", region_hint="PK")
            gp.resolve_location("bahria town ph 8")
            self.assertEqual(len(g.calls), 2)  # both cached

    def test_search_cache_stores_rounded_origin(self):
        g = FakeGoogle({}, [(F8_GPS, NEAR_F8)])
        with mock.patch.object(gp.requests, "post", side_effect=g):
            gp.search_places("plumber", (33.710612, 73.037934), {})
        entry = gp.cache_get("search", gp._search_cache_key("plumber", (33.710612, 73.037934)), 60)
        self.assertEqual(entry[0]["origin"], [33.711, 73.038])


# ─────────────────────────────────────────────────────────────
# Request validation (HTTP 422) and route wiring
# ─────────────────────────────────────────────────────────────

class RequestValidationTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        from fastapi.testclient import TestClient
        import main
        cls.client = TestClient(main.app)

    def post(self, body, capture=None):
        def fake_run(state):
            if capture is not None:
                capture.append(copy.deepcopy(state))
            state["pipeline_status"] = "clarification_needed"
            state["intent"] = {}
            return state
        with mock.patch("routes.orchestration_routes.service_pipeline.run_pre_booking", side_effect=fake_run):
            return self.client.post("/api/orchestrate", json=body)

    def test_invalid_coordinates_are_422(self):
        bad = [{"lat": 91, "lng": 0}, {"lat": -90.5, "lng": 0}, {"lat": 0, "lng": 180.1},
               {"lat": "x", "lng": 0}, {"lng": 0}, {"lat": 0}]
        for loc in bad:
            r = self.post({"message": "plumber", "use_current_location": True, "current_location": loc})
            self.assertEqual(r.status_code, 422, loc)

    def test_non_finite_coordinates_are_422(self):
        body = '{"message": "plumber", "use_current_location": true, "current_location": {"lat": NaN, "lng": 0}}'
        with mock.patch("routes.orchestration_routes.service_pipeline.run_pre_booking",
                        side_effect=AssertionError("not reached")):
            r = self.client.post("/api/orchestrate", content=body, headers={"Content-Type": "application/json"})
        self.assertEqual(r.status_code, 422)

    def test_old_clients_and_new_fields(self):
        seen = []
        self.assertEqual(self.post({"message": "plumber in F-8"}, seen).status_code, 200)
        self.assertEqual(seen[0]["location_request"], {"use_current_location": False, "current_location": None,
                                                       "region_hint": None, "region_hint_source": None})
        r = self.post({"message": "plumber", "use_current_location": True,
                       "current_location": {"lat": 33.7106, "lng": 73.0379, "accuracy_m": -1},
                       "region_hint": "pk", "region_hint_source": "SIM"}, seen)
        self.assertEqual(r.status_code, 200)
        req = seen[1]["location_request"]
        self.assertEqual(req["current_location"], {"lat": 33.7106, "lng": 73.0379, "accuracy_m": None})
        self.assertEqual((req["region_hint"], req["region_hint_source"]), ("PK", "sim"))
        self.post({"message": "x", "region_hint": "PAK", "region_hint_source": "gps"}, seen)
        self.assertEqual((seen[2]["location_request"]["region_hint"],
                          seen[2]["location_request"]["region_hint_source"]), (None, None))
        self.assertEqual(r.json()["request_understanding"]["clarification_reason"], "request_unclear")


# ─────────────────────────────────────────────────────────────
# Bookings store E.164
# ─────────────────────────────────────────────────────────────

class FakeTable:
    def __init__(self, name, log):
        self.name, self.log, self.rows = name, log, None

    def insert(self, row):
        self.rows = row
        self.log.append((self.name, row))
        return self

    def __getattr__(self, _):
        return lambda *a, **k: self

    def execute(self):
        return SimpleNamespace(data=[self.rows] if self.rows else [])


class FakeSupabase:
    def __init__(self):
        self.log = []

    def table(self, name):
        return FakeTable(name, self.log)


class BookingPhoneTests(unittest.TestCase):
    def book(self, provider):
        from tools import booking_tool, notification_tool, scheduling_tool
        fake = FakeSupabase()
        with mock.patch.object(booking_tool, "supabase", fake), \
             mock.patch.object(notification_tool, "supabase", fake), \
             mock.patch.object(scheduling_tool, "supabase", fake):
            booking_tool.create_booking_record(
                user_id="test", intent={"service_type": "plumber", "location": "Bahria Town Phase 8",
                                        "datetime_preference": "tomorrow morning"},
                selected_provider=provider, pricing={"price": 500, "price_range": {"currency": "PKR"}})
        return next(row for table, row in fake.log if table == "bookings")

    def test_booking_stores_e164(self):
        row = self.book({"name": "P", "phone": "0300 1234567", "phone_international": "+92 300 1234567",
                         "country_code": "PK", "phone_dial": "+10000000000", "distance_km": 2.0})
        self.assertEqual(row["provider_phone"], "+923001234567")
        # Only the intent's text location is stored, never coordinates.
        self.assertEqual(row["location"], "Bahria Town Phase 8")
        self.assertFalse({"lat", "lng", "latitude", "longitude"} & set(row))

    def test_unparseable_phone_is_stored_unchanged(self):
        row = self.book({"name": "P", "phone": "ask at reception", "distance_km": 2.0})
        self.assertEqual(row["provider_phone"], "ask at reception")

    def test_mock_provider_phone(self):
        row = self.book({"name": "Ali AC Services", "phone": "+92-300-1111111", "source": "mock_fallback",
                         "distance_km": 2.0})
        self.assertEqual(row["provider_phone"], "+923001111111")


if __name__ == "__main__":
    unittest.main()

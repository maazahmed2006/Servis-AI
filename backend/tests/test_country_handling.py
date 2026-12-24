"""
Country handling: no hidden Pakistan restriction, country_code detection, phone_dial
in responses, and pricing only where local rates exist (PK, PKR).
No network: requests and the LLM are replaced with fakes.
"""

import copy
import os
import shutil
import sys
import tempfile
import unittest
from datetime import datetime, timedelta, timezone
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from orchestration import service_pipeline as sp  # noqa: E402
from tools import google_places_tool as gp  # noqa: E402
from utils.response_formatter import format_orchestration_response  # noqa: E402


def components(country_long, country_short, locality=None):
    out = [{"longText": country_long, "shortText": country_short, "types": ["country", "political"]}]
    if locality:
        out.insert(0, {"longText": locality, "shortText": locality, "types": ["locality", "political"]})
    return out


TIMES_SQUARE = {
    "id": "ts", "displayName": {"text": "Times Square"}, "formattedAddress": "Manhattan, NY 10036, USA",
    "location": {"latitude": 40.758, "longitude": -73.9855}, "types": ["tourist_attraction"],
    "addressComponents": components("United States", "US", "New York"),
}
SHOREDITCH = {
    "id": "sh", "displayName": {"text": "Shoreditch"}, "formattedAddress": "London, UK",
    "location": {"latitude": 51.5265, "longitude": -0.0795}, "types": ["neighborhood", "political"],
    "addressComponents": components("United Kingdom", "GB", "London"),
}
PIZZA = {
    "id": "pz1", "displayName": {"text": "Joe's Pizza"}, "formattedAddress": "1435 Broadway, New York, NY, USA",
    "location": {"latitude": 40.7547, "longitude": -73.9870}, "types": ["pizza_restaurant", "restaurant"],
    "primaryType": "pizza_restaurant", "rating": 4.5, "userRatingCount": 9000,
    "nationalPhoneNumber": "(646) 559-4878", "internationalPhoneNumber": "+1 646-559-4878",
    "addressComponents": components("United States", "US", "New York"), "utcOffsetMinutes": -240,
    "regularOpeningHours": {"periods": [{"open": {"day": 0, "hour": 0, "minute": 0}}],
                            "weekdayDescriptions": ["Monday: Open 24 hours"]},
}


class FakeResponse:
    def __init__(self, payload, status=200):
        self._payload, self.status_code = payload, status

    def json(self):
        return self._payload

    def raise_for_status(self):
        pass


class FakeGoogle:
    def __init__(self, locations, search):
        self.calls, self.locations, self.search = [], locations, search

    def __call__(self, url, json=None, headers=None, timeout=None):
        self.calls.append({"body": json, "mask": headers["X-Goog-FieldMask"]})
        if "locationBias" in json:
            return FakeResponse({"places": copy.deepcopy(self.search)})
        key = " ".join(gp._location_tokens(json["textQuery"]))
        return FakeResponse({"places": copy.deepcopy(self.locations.get(key, []))})


def osrm_fail(*a, **k):
    raise gp.requests.Timeout("no routing in tests")


class TempCache(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp(prefix="servis-cache-")
        self.patches = [mock.patch.object(gp, "CACHE_DIR", Path(self.tmp)),
                        mock.patch.dict(os.environ, {"GOOGLE_MAPS_API_KEY": "test-key",
                                                     "GOOGLE_PLACES_DAILY_LIMIT": "100"})]
        for p in self.patches:
            p.start()

    def tearDown(self):
        for p in reversed(self.patches):
            p.stop()
        shutil.rmtree(self.tmp, ignore_errors=True)


class GooglePlacesCountryTests(TempCache):
    def test_international_search_has_no_pk_restriction(self):
        fake = FakeGoogle({"times square new york": [TIMES_SQUARE]}, [PIZZA])
        with mock.patch.object(gp.requests, "post", side_effect=fake), \
             mock.patch.object(gp.requests, "get", side_effect=osrm_fail):
            res = gp.find_places("Times Square New York", "pizza", "pizza", "food")
        self.assertEqual(res["status"], "providers_found")
        self.assertEqual(res["resolved_location"]["country_code"], "US")
        location_call, search_call = fake.calls
        self.assertNotIn("regionCode", location_call["body"])
        self.assertIn("places.addressComponents", location_call["mask"])
        self.assertEqual(search_call["body"]["regionCode"], "US")
        self.assertIn("places.utcOffsetMinutes", search_call["mask"])
        p = res["providers"][0]
        self.assertEqual(p["country_code"], "US")
        self.assertEqual(p["phone"], "(646) 559-4878")  # stored values unchanged
        self.assertEqual(p["phone_international"], "+1 646-559-4878")
        self.assertTrue(p["open_now"])  # from the place's own UTC offset

    def test_unknown_country_omits_region_code(self):
        loc = copy.deepcopy(SHOREDITCH)
        del loc["addressComponents"]
        fake = FakeGoogle({"shoreditch london": [loc]}, [])
        with mock.patch.object(gp.requests, "post", side_effect=fake):
            res = gp.find_places("Shoreditch, London", "plumber", "plumber", "home_service")
        self.assertIsNone(res["resolved_location"]["country_code"])
        self.assertNotIn("regionCode", fake.calls[1]["body"])

    def test_old_location_cache_without_country_is_refetched_once(self):
        gp.cache_set("location", "shoreditch london", {"query": "Shoreditch, London", "places": [SHOREDITCH]})
        fake = FakeGoogle({"shoreditch london": [SHOREDITCH]}, [])
        with mock.patch.object(gp.requests, "post", side_effect=fake):
            first = gp.resolve_location("Shoreditch, London")
            second = gp.resolve_location("Shoreditch, London")
        self.assertEqual(len(fake.calls), 1)
        self.assertEqual(first["country_code"], "GB")
        self.assertEqual(second["country_code"], "GB")
        self.assertEqual(first["label"], "Shoreditch, London")

    def test_place_time_zone(self):
        place = copy.deepcopy(PIZZA)
        place["regularOpeningHours"] = {"periods": [{"open": {"day": d, "hour": 9}, "close": {"day": d, "hour": 17}}
                                                    for d in range(7)]}
        p = gp.build_provider(place, (40.758, -73.9855), "pizza", fetched_at=0)
        local_hour = datetime.now(timezone(timedelta(minutes=-240))).hour
        self.assertEqual(p["open_now"], 9 <= local_hour < 17)
        # No offset and not a Pakistani place: time zone unknown -> open_now unknown.
        del place["utcOffsetMinutes"], place["addressComponents"]
        self.assertIsNone(gp.build_provider(place, (40.758, -73.9855), "pizza", fetched_at=0)["open_now"])
        # Older cached Pakistani result without an offset keeps the Pakistan time zone.
        self.assertIsNotNone(gp.build_provider(place, (40.758, -73.9855), "pizza", fetched_at=0,
                                               country_code="PK")["open_now"])

    def test_price_range_never_assumes_currency(self):
        self.assertEqual(gp._price_range({"startPrice": {"units": "10"}, "endPrice": {"units": "20"}}), "10-20")
        self.assertEqual(gp._price_range({"startPrice": {"units": "10", "currencyCode": "USD"}}), "USD 10+")
        self.assertEqual(gp._price_range({"startPrice": {"units": "1000", "currencyCode": "PKR"},
                                          "endPrice": {"units": "2000", "currencyCode": "PKR"}}), "Rs 1,000-2,000")


def provider(country="PK", intl="+92 300 1234567", national="0300 1234567"):
    return {"name": "Test Plumber", "address": "x", "rating": 4.6, "rating_verified": True, "rating_count": 50,
            "distance_km": 2.0, "distance_type": "road", "source": "google_places", "place_id": "t1",
            "phone": national, "phone_international": intl, "country_code": country,
            "final_matching_score": 0.8, "match_reason": "Listed as a plumber.", "category_label": "Plumber"}


def pipeline_state(country, category="home_service"):
    intent = {"status": "intent_extracted", "agent_trace": [], "intent": {
        "category": category, "search_item": "plumber", "service_type": "plumber", "location": "Somewhere",
        "city": None, "confidence": 0.9, "missing_fields": [], "urgency": "scheduled"}}
    p = provider(country)
    point = {"lat": 1.0, "lng": 2.0, "label": "Somewhere", "precision": "exact", "note": None,
             "matched_part": "Somewhere", "missing_parts": [], "country_code": country,
             "source": "prompt", "prompt_location": "Somewhere"}

    def fake_discovery(state):
        assert state["search_location"] is point  # discovery reads the orchestrator's point
        state["request_category"] = category
        state["item_spec"] = {"key": "plumber", "label": "Plumber", "plural": "plumbers"}
        state["discovery"] = {"status": "providers_found", "source": "google_places", "providers": [p],
                              "providers_count": 1, "country_code": country,
                              "resolved_location": {"label": "Somewhere", "precision": "exact", "note": None,
                                                    "lat": 1.0, "lng": 2.0, "country_code": country}}
        state["providers"] = [p]
        return state

    def fake_matching(state):
        state["matching"] = {"status": "provider_selected", "selected_provider": p, "top_matches": [p],
                             "ranking_summary": "x"}
        state["selected_provider"] = p
        return state

    with mock.patch.object(sp, "run_intent_agent", return_value=intent), \
         mock.patch.object(sp.sl, "resolve_search_location",
                           return_value={"status": "resolved", "search_location": point, "stats": {}}), \
         mock.patch.object(gp.requests, "post", side_effect=AssertionError("no network in tests")), \
         mock.patch.object(sp.discovery_agent, "run", side_effect=fake_discovery), \
         mock.patch.object(sp.matching_agent, "run", side_effect=fake_matching):
        state = sp.service_pipeline.run_pre_booking({"user_message": "plumber", "agent_trace": [],
                                                     "simulation_flags": {}})
    return format_orchestration_response(state)


class PipelineCountryTests(unittest.TestCase):
    def assert_phone_fields(self, provider_out):
        # The backend no longer chooses local vs international dialing: always E.164,
        # plus the national digits and the number's region for the app to decide.
        self.assertEqual(provider_out["phone_dial"], "+923001234567")
        self.assertEqual(provider_out["phone_national_dial"], "03001234567")
        self.assertEqual(provider_out["phone_region"], "PK")
        self.assertEqual(provider_out["phone"], "0300 1234567")
        self.assertEqual(provider_out["phone_international"], "+92 300 1234567")

    def test_pakistan_keeps_pkr_pricing(self):
        out = pipeline_state("PK")
        self.assertEqual(out["status"], "awaiting_booking_confirmation")
        self.assertEqual(out["pricing"]["currency"], "PKR")
        self.assertEqual(out["pricing"]["range"]["currency"], "PKR")
        self.assertEqual(out["pricing"]["breakdown"]["currency"], "PKR")
        self.assertIsNone(out["pricing_unavailable_reason"])
        self.assertEqual(out["request_understanding"]["resolved_location"]["country_code"], "PK")
        self.assertEqual(out["request_understanding"]["location_source"], "prompt")
        self.assertEqual(out["request_understanding"]["prompt_location"], "Somewhere")
        self.assertIsNone(out["request_understanding"]["clarification_reason"])
        self.assert_phone_fields(out["selected_provider"])
        self.assert_phone_fields(out["top_matches"][0])

    def test_other_country_has_no_price(self):
        out = pipeline_state("GB")
        self.assertEqual(out["status"], "results_ready")
        self.assertIsNone(out["pricing"])
        self.assertEqual(out["pricing_unavailable_reason"], "country_not_supported")
        # The search country no longer changes the phone fields.
        self.assert_phone_fields(out["selected_provider"])
        trace = [t for t in out["agent_trace"] if t["step"] == "pricing"][-1]
        self.assertEqual(trace["output"]["reason"], "country_not_supported")

    def test_unknown_country_has_no_price(self):
        out = pipeline_state(None)
        self.assertEqual(out["status"], "results_ready")
        self.assertIsNone(out["pricing"])
        self.assertEqual(out["pricing_unavailable_reason"], "country_unknown")
        self.assert_phone_fields(out["selected_provider"])

    def test_food_reason(self):
        out = pipeline_state("PK", category="food")
        self.assertIsNone(out["pricing"])
        self.assertEqual(out["pricing_unavailable_reason"], "not_home_service")

    def test_invalid_number_gives_null_dial(self):
        p = provider("PK", intl=None, national="123")
        out = format_orchestration_response({"matching": {"top_matches": [p]}, "selected_provider": p,
                                             "discovery": {"country_code": "PK"}})
        self.assertIsNone(out["selected_provider"]["phone_dial"])
        self.assertIsNone(out["selected_provider"]["phone_national_dial"])
        self.assertIsNone(out["selected_provider"]["phone_region"])
        self.assertEqual(out["selected_provider"]["phone"], "123")

    def test_national_only_number_uses_place_country_then_search_country(self):
        p = provider(None, intl=None, national="0300 1234567")
        out = format_orchestration_response({"matching": {"top_matches": [p]}, "selected_provider": p,
                                             "search_location": {"country_code": "PK", "source": "prompt"}})
        self.assertEqual(out["selected_provider"]["phone_dial"], "+923001234567")
        unknown = format_orchestration_response({"matching": {"top_matches": [p]}, "selected_provider": p})
        self.assertIsNone(unknown["selected_provider"]["phone_dial"])


if __name__ == "__main__":
    unittest.main()

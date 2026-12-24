"""
Evidence filter and geocode validation for tools/maps_tool.py.

No network: requests.get/post are replaced with fakes.
Run from backend/:  python -m pytest tests   (or: python -m unittest discover tests)
"""

import os
import sys
import unittest
from pathlib import Path
from unittest import mock

import requests

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from tools import maps_tool  # noqa: E402


class FakeResponse:
    def __init__(self, payload, status=200):
        self._payload = payload
        self.status_code = status

    def json(self):
        return self._payload

    def raise_for_status(self):
        if self.status_code >= 400:
            raise requests.HTTPError(f"HTTP {self.status_code}")


def geo(name, formatted, lat, lon, result_type="amenity", confidence=0.0, **extra):
    return {"name": name, "formatted": formatted, "lat": lat, "lon": lon,
            "result_type": result_type, "rank": {"confidence": confidence}, **extra}


AWAMI = geo(None, "Awami Villas 5, Bahria Town Phase 8, Rawalpindi 47310, Pakistan", 33.4805, 73.0839,
            suburb="Bahria Town Phase 8", city="Rawalpindi", state="Punjab")
BAHRIA = geo("Bahria Town Phase-8", "Bahria Town Phase-8, Rawalpindi Cantonment Tehsil 46220, Pakistan",
             33.5013, 73.0873, result_type="suburb", confidence=1, suburb="Bahria Town Phase-8")

GEOCODE_BY_TEXT = {
    "Bahria Town Phase 8, Punjab Villas 5": [AWAMI],
    "Punjab Villas 5": [AWAMI],
    "Bahria Town Phase 8": [BAHRIA],
    "F-7 Islamabad": [
        geo("Islamabad Model College for Girls F-7/4", "Islamabad Model College for Girls F-7/4, Sector F-7, Islamabad",
            33.7204, 73.0640, confidence=1, city="Islamabad"),
        geo("Sector F-7", "Sector F-7, Islamabad 44000, Pakistan", 33.7214, 73.0533,
            result_type="suburb", confidence=0.9, city="Islamabad"),
    ],
}


def place(name, categories, lat=33.495, lon=33.0, raw=None, **props):
    p = {"name": name, "categories": categories, "lat": lat, "lon": lon,
         "place_id": f"id-{name}", "datasource": {"raw": raw or {}}, **props}
    return {"properties": p}


def props(name, categories, raw=None):
    return place(name, categories, raw=raw)["properties"]


class EvidenceFilterTests(unittest.TestCase):
    def setUp(self):
        self.biryani = maps_tool.get_item_spec("biryani", "biryani", "food")
        self.pizza = maps_tool.get_item_spec("pizza", "pizza", "food")
        self.plumber = maps_tool.get_item_spec("plumber", "plumber", "home_service")

    def test_name_match_with_spelling_variants(self):
        for name in ("Student biryani", "Zam Zam Karachi Biryani", "Biriyani House", "Briyani Point"):
            ev = maps_tool.evaluate_evidence(props(name, ["catering", "catering.restaurant"]), self.biryani)
            self.assertIsNotNone(ev, name)
            self.assertIn("name", ev["types"])

    def test_unrelated_places_are_rejected(self):
        for name, cats in (("Pindi Plaza", ["commercial.houseware_and_hardware"]),
                           ("ChenOne", ["commercial.houseware_and_hardware"]),
                           ("Daleem E Khas", ["catering.restaurant"])):
            self.assertIsNone(maps_tool.evaluate_evidence(props(name, cats), self.biryani), name)

    def test_word_boundary(self):
        self.assertIsNone(maps_tool.evaluate_evidence(props("Pizzazz Salon", ["service.beauty"]), self.pizza))
        self.assertIsNone(maps_tool.evaluate_evidence(props("Biryaniwala", ["catering.restaurant"]), self.biryani))

    def test_cuisine_tag_and_subcategory_evidence(self):
        tagged = props("Cheezious", ["catering.fast_food"], raw={"cuisine": "burger;pizza;regional"})
        ev = maps_tool.evaluate_evidence(tagged, self.pizza)
        self.assertEqual(ev["types"], ["tag"])
        self.assertEqual(maps_tool.match_reason_for(self.pizza, ev, "Fast food"), "Listed as serving pizza")

        sub = props("Oxygen", ["catering.restaurant", "catering.restaurant.pizza"])
        self.assertIn("tag", maps_tool.evaluate_evidence(sub, self.pizza)["types"])

        both = props("Pizza Max", ["catering.fast_food", "catering.fast_food.pizza"])
        self.assertEqual(maps_tool.evaluate_evidence(both, self.pizza)["strength"], 2)

    def test_hardware_store_is_not_a_plumber(self):
        shop = props("Solar, Electrical, Plumbing & AC Solutions by FAIRTECH",
                     ["commercial", "commercial.houseware_and_hardware"])
        self.assertIsNone(maps_tool.evaluate_evidence(shop, self.plumber))
        self.assertIsNone(maps_tool.evaluate_evidence(props("Kashmir Hardware", ["commercial"]), self.plumber))

    def test_trade_name_and_craft_tag_are_evidence(self):
        named = maps_tool.evaluate_evidence(props("Ahmed Plumbing Services", ["office", "office.company"]), self.plumber)
        self.assertEqual(named["types"], ["name"])
        craft = maps_tool.evaluate_evidence(props("Ali & Sons", ["commercial"], raw={"craft": "plumber"}), self.plumber)
        self.assertEqual(craft["tag_key"], "craft")
        self.assertEqual(maps_tool.category_label_for(props("Ali & Sons", ["commercial"], raw={"craft": "plumber"}),
                                                      self.plumber, craft), "Plumber")

    def test_generic_restaurant_uses_category_evidence(self):
        spec = maps_tool.get_item_spec("restaurant", "restaurant", "food")
        ev = maps_tool.evaluate_evidence(props("Daleem E Khas", ["catering", "catering.restaurant"]), spec)
        self.assertEqual(ev["types"], ["category"])


class GeocodeValidationTests(unittest.TestCase):
    def setUp(self):
        maps_tool._geocode_candidates.cache_clear()
        self.env = mock.patch.dict(os.environ, {"GEOAPIFY_API_KEY": "test-key"})
        self.env.start()

    def tearDown(self):
        self.env.stop()
        maps_tool._geocode_candidates.cache_clear()

    @staticmethod
    def fake_get(url, params=None, timeout=None):
        assert url == maps_tool.GEOAPIFY_GEOCODE_URL
        assert "filter" not in params and "bias" not in params  # no hidden country restriction
        return FakeResponse({"results": GEOCODE_BY_TEXT.get(params["text"], [])})

    def test_part_matching(self):
        self.assertFalse(maps_tool.part_matches("Punjab Villas 5", "Awami Villas 5"))
        self.assertTrue(maps_tool.part_matches("Bahria Town Phase 8", "Bahria Town Phase-8"))
        self.assertTrue(maps_tool.part_matches("bahria town ph8", "Bahria Town Phase-8"))
        self.assertFalse(maps_tool.part_matches("Bahria Town Phase 7", "Bahria Town Phase-8"))

    def test_wrong_named_place_falls_back_to_area(self):
        with mock.patch.object(maps_tool.requests, "get", side_effect=self.fake_get):
            res = maps_tool.resolve_location("Bahria Town Phase 8, Punjab Villas 5")
        self.assertEqual(res["status"], "resolved")
        self.assertEqual(res["precision"], "area")
        self.assertEqual((res["lat"], res["lng"]), (BAHRIA["lat"], BAHRIA["lon"]))
        self.assertIn("Punjab Villas 5", res["note"])

    def test_exact_match(self):
        with mock.patch.object(maps_tool.requests, "get", side_effect=self.fake_get):
            res = maps_tool.resolve_location("Bahria Town Phase 8")
        self.assertEqual(res["precision"], "exact")
        self.assertIsNone(res["note"])

    def test_unknown_single_place_is_unresolved(self):
        with mock.patch.object(maps_tool.requests, "get", side_effect=self.fake_get):
            res = maps_tool.resolve_location("Punjab Villas 5")
        self.assertEqual(res["status"], "unresolved")

    def test_landmark_with_extra_words_is_not_taken_for_the_area(self):
        with mock.patch.object(maps_tool.requests, "get", side_effect=self.fake_get):
            res = maps_tool.resolve_location("F-7 Islamabad")
        self.assertEqual(res["status"], "resolved")
        self.assertEqual(res["label"], "Sector F-7, Islamabad")

    def test_geocoder_failure_raises(self):
        with mock.patch.object(maps_tool.requests, "get", side_effect=requests.ConnectionError("down")):
            with self.assertRaises(maps_tool.MapsUnavailable):
                maps_tool.resolve_location("Bahria Town Phase 8")


class FindProvidersTests(unittest.TestCase):
    """End-to-end discovery with fake HTTP; mock data must never be used."""

    def setUp(self):
        maps_tool._geocode_candidates.cache_clear()
        self.env = mock.patch.dict(os.environ, {"GEOAPIFY_API_KEY": "test-key"})
        self.env.start()
        self.no_mock = mock.patch.object(maps_tool, "load_mock_providers",
                                         side_effect=AssertionError("mock data used"))
        self.no_mock.start()

    def tearDown(self):
        self.no_mock.stop()
        self.env.stop()
        maps_tool._geocode_candidates.cache_clear()

    def fake_get_factory(self, features):
        def fake_get(url, params=None, timeout=None):
            if url == maps_tool.GEOAPIFY_GEOCODE_URL:
                return FakeResponse({"results": GEOCODE_BY_TEXT.get(params["text"], [])})
            return FakeResponse({"features": features})
        return fake_get

    def test_only_evidence_backed_places_with_road_distance(self):
        features = [
            place("Pindi Plaza", ["commercial.houseware_and_hardware"], lat=33.50, lon=73.09),
            place("Student biryani", ["catering", "catering.restaurant"], lat=33.4916, lon=73.0968),
            place("Zam Zam Karachi Biryani", ["catering", "catering.restaurant"], lat=33.4910, lon=73.0979),
        ]
        route = {"sources_to_targets": [[
            {"distance": 2926, "time": 239, "target_index": 0},
            {"distance": 3270, "time": 300, "target_index": 1},
        ]]}
        with mock.patch.object(maps_tool.requests, "get", side_effect=self.fake_get_factory(features)), \
             mock.patch.object(maps_tool.requests, "post", return_value=FakeResponse(route)):
            res = maps_tool.find_nearby_providers("Bahria Town Phase 8", "biryani", "biryani", "food")

        names = [p["name"] for p in res["providers"]]
        self.assertEqual(res["status"], "providers_found")
        self.assertNotIn("Pindi Plaza", names)
        self.assertEqual(len(names), 2)
        for p in res["providers"]:
            self.assertEqual(p["distance_type"], "road")
            self.assertIsNone(p["rating"])
            self.assertFalse(p["rating_verified"])
            self.assertEqual(p["match_reason"], "Biryani is in the restaurant's name")
        self.assertEqual(res["providers"][0]["travel_time_min"], 4)

    def test_no_evidence_means_no_providers(self):
        features = [place("Pindi Plaza", ["commercial.houseware_and_hardware"], lat=33.50, lon=73.09)]
        with mock.patch.object(maps_tool.requests, "get", side_effect=self.fake_get_factory(features)), \
             mock.patch.object(maps_tool.requests, "post", return_value=FakeResponse({"sources_to_targets": [[]]})):
            res = maps_tool.find_nearby_providers("Bahria Town Phase 8", "biryani", "biryani", "food")
        self.assertEqual(res["status"], "no_providers")
        self.assertEqual(res["providers"], [])

    def test_route_failure_is_labelled_straight_line(self):
        features = [place("Pizza Max", ["catering.fast_food", "catering.fast_food.pizza"], lat=33.49, lon=73.10)]
        with mock.patch.object(maps_tool.requests, "get", side_effect=self.fake_get_factory(features)), \
             mock.patch.object(maps_tool.requests, "post", side_effect=requests.Timeout("slow")):
            res = maps_tool.find_nearby_providers("Bahria Town Phase 8", "pizza", "pizza", "food")
        self.assertEqual(res["providers"][0]["distance_type"], "straight_line")
        self.assertIsNone(res["providers"][0]["travel_time_min"])
        self.assertEqual(res["search"]["routing"], "straight_line")

    def test_unresolved_location_and_missing_key(self):
        with mock.patch.object(maps_tool.requests, "get", side_effect=self.fake_get_factory([])):
            res = maps_tool.find_nearby_providers("Punjab Villas 5", "plumber", "plumber", "home_service")
        self.assertEqual(res["status"], "location_unresolved")

        with mock.patch.dict(os.environ, {"GEOAPIFY_API_KEY": ""}):
            res = maps_tool.find_nearby_providers("Bahria Town Phase 8", "biryani", "biryani", "food")
        self.assertEqual(res["status"], "search_unavailable")
        self.assertEqual(res["providers"], [])


if __name__ == "__main__":
    unittest.main()

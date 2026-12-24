"""
Phone fields: phone_dial always E.164, phone_national_dial national digits that reach the
same number, phone_region the number's region; None when invalid. storage_phone for bookings.
"""

import json
import sys
import unittest
from pathlib import Path

import phonenumbers

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from utils.phone import phone_dial, phone_fields, storage_phone  # noqa: E402


def fields(intl, national=None, region=None):
    return phone_fields(intl, national, number_region=region)


class PhoneDialTests(unittest.TestCase):
    def test_always_e164(self):
        self.assertEqual(phone_dial("+92 300 1234567", "0300 1234567"), "+923001234567")
        self.assertEqual(phone_dial("+44 20 7946 0958", "020 7946 0958"), "+442079460958")
        self.assertEqual(phone_dial("+1 650-253-0000", "(650) 253-0000"), "+16502530000")

    def test_national_only_needs_the_place_country(self):
        self.assertEqual(phone_dial(None, "0300 1234567", number_region="PK"), "+923001234567")
        self.assertEqual(phone_dial(None, "03001234567", number_region="pk"), "+923001234567")
        self.assertIsNone(phone_dial(None, "0300 1234567"))

    def test_caller_country_is_not_a_parameter(self):
        # The backend no longer receives a caller country; a third positional value is rejected.
        with self.assertRaises(TypeError):
            phone_dial("+92 300 1234567", None, "PK")

    def test_invalid_inputs_are_none(self):
        for value in ("123", "", None, "abc", "+92 12", "   ", 12345, "+" + "9" * 80):
            self.assertIsNone(phone_dial(value, value, number_region="PK"), repr(value))
            self.assertIsNone(phone_dial(value, value), repr(value))
            self.assertEqual(fields(value, value, "PK"),
                             {"phone_dial": None, "phone_national_dial": None, "phone_region": None})

    def test_spaces_dashes_parentheses(self):
        self.assertEqual(phone_dial("+92-300-123-4567"), "+923001234567")
        self.assertEqual(phone_dial(None, "(051) 234-5678", number_region="PK"), "+92512345678")
        self.assertEqual(phone_dial("+1 (650) 253-0000"), "+16502530000")
        self.assertEqual(phone_dial("+44 (0)20 7946 0958"), "+442079460958")

    def test_international_preferred_over_national(self):
        self.assertEqual(phone_dial("+92 300 1234567", "garbage", number_region="PK"), "+923001234567")

    def test_invalid_international_falls_back_to_national(self):
        self.assertEqual(phone_dial("+92 12", "0300 1234567", number_region="PK"), "+923001234567")

    def test_extension_is_dropped(self):
        self.assertEqual(phone_dial("+44 20 7946 0958 ext. 12"), "+442079460958")


class PhoneFieldsTests(unittest.TestCase):
    def test_national_digits_and_region(self):
        self.assertEqual(fields("+92 300 1234567", "0300 1234567"),
                         {"phone_dial": "+923001234567", "phone_national_dial": "03001234567",
                          "phone_region": "PK"})
        self.assertEqual(fields("+44 20 7946 0958"),
                         {"phone_dial": "+442079460958", "phone_national_dial": "02079460958",
                          "phone_region": "GB"})
        # US: no trunk zero.
        self.assertEqual(fields("+1 650-253-0000")["phone_national_dial"], "6502530000")
        self.assertEqual(fields("+1 650-253-0000")["phone_region"], "US")

    def test_pk_landline_has_single_zero(self):
        self.assertEqual(fields(None, "(051) 234-5678", "PK")["phone_national_dial"], "0512345678")

    def test_shared_country_code_gives_own_region(self):
        # +1 613 is Canada, not the US.
        self.assertEqual(fields("+1 613-992-4211")["phone_region"], "CA")
        self.assertEqual(fields("+1 613-992-4211")["phone_national_dial"], "6139924211")

    def test_extension_is_not_in_national_digits(self):
        self.assertEqual(fields("+44 20 7946 0958 ext. 12")["phone_national_dial"], "02079460958")

    def test_non_geographic_number_has_no_region_or_national_form(self):
        out = fields("+800 1234 5678")
        self.assertEqual(out["phone_dial"], "+80012345678")
        self.assertIsNone(out["phone_region"])
        self.assertIsNone(out["phone_national_dial"])

    def test_national_digits_reach_the_same_number(self):
        cases = ["+92 300 1234567", "+44 20 7946 0958", "+1 650-253-0000", "+39 06 1234 5678",
                 "+92 51 2345678", "+49 30 123456", "+971 4 222 2222", "+33 1 42 68 53 00"]
        for intl in cases:
            out = fields(intl)
            expected = phonenumbers.format_number(phonenumbers.parse(intl), phonenumbers.PhoneNumberFormat.E164)
            self.assertEqual(out["phone_dial"], expected)
            if out["phone_national_dial"] is not None:
                again = phonenumbers.parse(out["phone_national_dial"], out["phone_region"])
                self.assertEqual(phonenumbers.format_number(again, phonenumbers.PhoneNumberFormat.E164), expected)


class StoragePhoneTests(unittest.TestCase):
    def test_e164_from_international_ignoring_client_phone_dial(self):
        p = {"phone": "0300 1234567", "phone_international": "+92 300 1234567", "country_code": "PK",
             "phone_dial": "+15555550123"}
        self.assertEqual(storage_phone(p), "+923001234567")

    def test_national_only_uses_place_country(self):
        self.assertEqual(storage_phone({"phone": "051 2345678", "country_code": "PK"}), "+92512345678")

    def test_unparseable_is_stored_unchanged(self):
        self.assertEqual(storage_phone({"phone": "call reception", "phone_international": None}), "call reception")
        self.assertEqual(storage_phone({"phone": "0300 1234567"}), "0300 1234567")  # country unknown
        self.assertEqual(storage_phone({}), "N/A")  # existing default
        self.assertIsNone(storage_phone({"phone": None}))

    def test_mock_provider_numbers_parse(self):
        path = Path(__file__).resolve().parent.parent / "data" / "mock_providers.json"
        providers = json.loads(path.read_text(encoding="utf-8"))
        self.assertTrue(providers)
        for p in providers:
            out = phone_fields(None, p["phone"])
            self.assertTrue(out["phone_dial"] and out["phone_dial"].startswith("+92"), p["phone"])
            self.assertEqual(out["phone_region"], "PK")
            self.assertTrue(out["phone_national_dial"].startswith("03"), p["phone"])
            self.assertEqual(storage_phone(p), out["phone_dial"])


if __name__ == "__main__":
    unittest.main()

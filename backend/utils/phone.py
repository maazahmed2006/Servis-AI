"""
Provider phone numbers for calling and storage, using the `phonenumbers` library
(Python port of Google's libphonenumber).

Response fields (derived; `phone` / `phone_international` are never modified):
- phone_dial:          always E.164 (e.g. +923001234567) or None. The safe default to dial.
- phone_national_dial: national dialing digits (PK 03001234567, GB 02079460958,
                       US 6502530000) or None. Only given when the digits, parsed again
                       in the number's own region, reach the same E.164 number.
- phone_region:        ISO 3166-1 alpha-2 region of the number or None.

The backend does not decide between local and international dialing; the app does
that on the device from its SIM / network country.

Parsing: the international form first; a national-form number is parsed with the
place's country (number_region). Unparseable or invalid numbers give None.
"""

import copy
import re

import phonenumbers
from phonenumbers import NumberParseException, PhoneNumberFormat

_MAX_INPUT_LENGTH = 64


def _region(code) -> str | None:
    if isinstance(code, str) and re.fullmatch(r"[A-Za-z]{2}", code.strip()):
        return code.strip().upper()
    return None


def _parse(text, region: str | None):
    if not isinstance(text, str):
        return None
    text = text.strip()
    if not text or len(text) > _MAX_INPUT_LENGTH:
        return None
    if not text.startswith("+") and region is None:
        return None  # a national number without a known country cannot be placed
    try:
        number = phonenumbers.parse(text, region)
    except NumberParseException:
        return None
    return number if phonenumbers.is_valid_number(number) else None


def parse_provider_number(international=None, national=None, number_region=None):
    """Valid PhoneNumber from the international form, else the national form, else None."""
    region = _region(number_region)
    return _parse(international, None) or _parse(national, region)


def _e164(number) -> str:
    return phonenumbers.format_number(number, PhoneNumberFormat.E164)


def _number_region(number) -> str | None:
    # Non-geographic numbers (e.g. +800) have region "001": not a country.
    return _region(phonenumbers.region_code_for_number(number))


def _national_digits(number) -> str | None:
    """National dialing digits that reach the same number from inside its region, or None."""
    region = _number_region(number)
    if region is None:
        return None
    plain = copy.deepcopy(number)
    plain.extension = None  # an extension cannot be dialled as part of the number
    digits = re.sub(r"\D", "", phonenumbers.format_number(plain, PhoneNumberFormat.NATIONAL))
    if not digits:
        return None
    # Recipient safety check: re-parsed in its own region it must give the same E.164.
    try:
        again = phonenumbers.parse(digits, region)
    except NumberParseException:
        return None
    return digits if _e164(again) == _e164(number) else None


def phone_dial(international=None, national=None, *, number_region=None) -> str | None:
    """E.164 number to put in a tel: link, or None when no valid number is known."""
    number = parse_provider_number(international, national, number_region)
    return _e164(number) if number is not None else None


def phone_fields(international=None, national=None, *, number_region=None) -> dict:
    """{"phone_dial", "phone_national_dial", "phone_region"}; all None for an invalid number."""
    number = parse_provider_number(international, national, number_region)
    if number is None:
        return {"phone_dial": None, "phone_national_dial": None, "phone_region": None}
    return {
        "phone_dial": _e164(number),
        "phone_national_dial": _national_digits(number),
        "phone_region": _number_region(number),
    }


def storage_phone(provider: dict | None):
    """
    Provider phone for the bookings table: E.164 recomputed from the provider's
    phone_international / phone (a client-sent phone_dial is never used); when no
    valid number can be derived, the original `phone` value unchanged (no data loss).
    """
    provider = provider or {}
    original = provider.get("phone", "N/A")
    country = provider.get("country_code") if isinstance(provider.get("country_code"), str) else None
    e164 = phone_dial(
        provider.get("phone_international") or None,
        provider.get("phone") or None,
        number_region=country,
    )
    return e164 if e164 else original

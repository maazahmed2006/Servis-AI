import json
import os
import re
import time
from google import genai
from openai import OpenAI
from dotenv import load_dotenv

from agents.intent_agent import INTENT_AGENT_PROMPT
from utils.trace import make_trace

load_dotenv()

GROQ_MODEL = os.getenv("GROQ_MODEL", "openai/gpt-oss-120b")
GEMINI_MODEL = os.getenv("GEMINI_MODEL", "gemini-flash-latest")
# Tried when GEMINI_MODEL fails. gemini-2.5-flash answers 404 "no longer available to new
# users" for this project's key, so the defaults use the flash aliases.
GEMINI_BACKUP_MODEL = os.getenv("GEMINI_BACKUP_MODEL", "gemini-flash-lite-latest")
GEMINI_TIMEOUT_MS = 12000
# Groq's free tier rate-limits gpt-oss-120b per minute. Waiting out a 429
# (the client's default) made searches take 35-45 s, past the app's timeout,
# so a failed or rate-limited Groq call falls through to Gemini immediately.
GROQ_INTENT_TIMEOUT_SECONDS = 15
INTENT_REASONING_EFFORT = os.getenv("INTENT_REASONING_EFFORT", "low")

client = OpenAI(
    api_key=os.getenv("GROQ_API_KEY"),
    base_url="https://api.groq.com/openai/v1",
    max_retries=0,
)
# Same provider, separate per-minute limit: tried when GROQ_MODEL is
# rate-limited or fails, before the slower Gemini fallback.
GROQ_FALLBACK_MODEL = os.getenv("GROQ_FALLBACK_MODEL", "openai/gpt-oss-20b")


def groq_chat(messages: list, *, temperature: float, timeout: float,
              reasoning_effort: str | None = None) -> tuple[str, str]:
    """(text, model) from GROQ_MODEL, then GROQ_FALLBACK_MODEL. Raises if both fail."""
    last_error = None
    for model in dict.fromkeys(m for m in (GROQ_MODEL, GROQ_FALLBACK_MODEL) if m):
        extra = {"reasoning_effort": reasoning_effort} if reasoning_effort and "gpt-oss" in model else {}
        try:
            response = client.chat.completions.create(
                model=model, messages=messages, temperature=temperature, timeout=timeout, **extra,
            )
            text = response.choices[0].message.content
            if text and text.strip():
                return text, model
            last_error = ValueError(f"{model} returned no text")
        except Exception as exc:
            print(f"Groq model {model} failed ({type(exc).__name__}).")
            last_error = exc
    raise last_error or RuntimeError("No Groq model configured")


def generate_with_gemini(contents: str, config: dict | None = None) -> tuple[str, str]:
    """(text, model) from GEMINI_MODEL, then GEMINI_BACKUP_MODEL. Raises if both fail."""
    gemini_client = genai.Client(
        api_key=os.getenv("GEMINI_API_KEY") or os.getenv("GOOGLE_API_KEY"),
        http_options={"timeout": GEMINI_TIMEOUT_MS},
    )
    last_error = None
    for model in dict.fromkeys(m for m in (GEMINI_MODEL, GEMINI_BACKUP_MODEL) if m):
        try:
            response = gemini_client.models.generate_content(model=model, contents=contents, config=config)
            if response.text:
                return response.text, model
            last_error = ValueError(f"{model} returned no text")
        except Exception as exc:
            print(f"Gemini model {model} failed ({type(exc).__name__}).")
            last_error = exc
    raise last_error or RuntimeError("No Gemini model configured")

def generate_intent_with_llm(message: str, prompt: str) -> tuple[str, str]:
    """Returns (response_text, model_name_that_produced_it)."""
    try:
        return groq_chat(
            [
                {"role": "system", "content": INTENT_AGENT_PROMPT},
                {"role": "user", "content": message},
            ],
            temperature=0.2,
            timeout=GROQ_INTENT_TIMEOUT_SECONDS,
            reasoning_effort=INTENT_REASONING_EFFORT,
        )

    except Exception as exc:
        print(f"Groq intent call failed ({type(exc).__name__}); falling back to Gemini.")

        return generate_with_gemini(prompt)


def _clean_json(text: str) -> str:
    text = text.strip()

    if text.startswith("```json"):
        text = text.replace("```json", "", 1).strip()

    if text.startswith("```"):
        text = text.replace("```", "", 1).strip()

    if text.endswith("```"):
        text = text[:-3].strip()

    return text

VALID_CATEGORIES = {"food", "home_service", "retail", "other"}

# Labels too generic to search for; replaced by search_item when it is more specific.
GENERIC_SERVICE_TYPES = {"food delivery", "food", "delivery", "service", "home service", "shop"}

MISSING_LOCATION_QUESTION = "Which area or neighbourhood (and city) should I search in?"

# Ways users write city names; a city counts as "stated" when one of these appears.
_CITY_ALIASES = {
    "rawalpindi": ["rawalpindi", "pindi", "rwp"],
    "islamabad": ["islamabad", "isb", "isl"],
    "lahore": ["lahore", "lhr"],
    "karachi": ["karachi", "khi"],
    "peshawar": ["peshawar", "pesh"],
    "faisalabad": ["faisalabad", "fsd"],
    "multan": ["multan"],
}
# Islamabad sectors such as G-13, F-7/2, I-8 belong to exactly one city.
_ISLAMABAD_SECTOR = re.compile(r"\b[a-i]\s?-?\s?\d{1,2}(?:/\d)?\b", re.IGNORECASE)


def _guard_city(city: str | None, location: str | None, message: str | None) -> tuple:
    """
    Keep the model's city only when the user stated it or it is unambiguous.
    Returns (city or None, note or None). The location lookup decides otherwise.
    """
    if not city or message is None:
        return city, None
    text = f" {message} {location or ''} ".lower()
    key = city.lower().strip()
    aliases = _CITY_ALIASES.get(key, [key])
    if any(re.search(r"(?<![a-z])" + re.escape(a) + r"(?![a-z])", text) for a in aliases):
        return city, None
    if key == "islamabad" and location and _ISLAMABAD_SECTOR.search(location):
        return city, None
    return None, f"city '{city}' dropped: not stated by the user"


def _clean_str(value) -> str | None:
    if not isinstance(value, str):
        return None
    value = value.strip()
    return value or None


def _enforce_intent_rules(parsed: dict, message: str | None = None) -> dict:
    """
    Deterministic guards on top of the LLM output, so the pipeline does not
    depend on the model following every prompt rule.
    """
    category = _clean_str(parsed.get("category"))
    parsed["category"] = category.lower() if category and category.lower() in VALID_CATEGORIES else "other"

    service_type = _clean_str(parsed.get("service_type"))
    search_item = _clean_str(parsed.get("search_item"))

    if search_item:
        search_item = search_item.lower()
    elif service_type and service_type.lower() not in GENERIC_SERVICE_TYPES:
        search_item = service_type.lower()

    if search_item and (not service_type or service_type.lower() in GENERIC_SERVICE_TYPES):
        service_type = search_item

    parsed["search_item"] = search_item
    parsed["service_type"] = service_type
    parsed["location"] = _clean_str(parsed.get("location"))
    parsed["city"], city_note = _guard_city(_clean_str(parsed.get("city")), parsed["location"], message)
    if city_note:
        parsed["city_note"] = city_note

    missing = parsed.get("missing_fields")
    missing = [m for m in missing if isinstance(m, str)] if isinstance(missing, list) else []

    # A time preference is irrelevant for finding a restaurant or shop.
    if parsed["category"] != "home_service":
        missing = [m for m in missing if m != "datetime_preference"]

    if not parsed["location"] and "location" not in missing:
        missing.append("location")
    if not service_type and "service_type" not in missing:
        missing.append("service_type")

    parsed["missing_fields"] = missing

    # Never search without a place or a thing to search for: ask the user.
    if not parsed["location"] or not service_type:
        parsed["confidence"] = min(parsed["confidence"], 0.79)
        if not _clean_str(parsed.get("clarification_question")):
            parsed["clarification_question"] = (
                MISSING_LOCATION_QUESTION
                if not parsed["location"]
                else "What service or item are you looking for?"
            )

    return parsed


def run_intent_agent(message: str) -> dict:
    start = time.time()

    prompt = f"""
{INTENT_AGENT_PROMPT}

User message:
{message}
"""

    raw_response, model_used = generate_intent_with_llm(message, prompt)
    raw = _clean_json(raw_response)

    try:
        parsed = json.loads(raw)
    except Exception:
        parsed = {
            "service_type": None,
            "issue_description": None,
            "location": None,
            "datetime_preference": None,
            "urgency": "unknown",
            "budget_sensitivity": "unknown",
            "job_complexity": "unknown",
            "constraints": [],
            "user_preferences": [],
            "language_detected": "unknown",
            "missing_fields": ["parse_error"],
            "confidence": 0.0,
            "clarification_question": "Please repeat the service, location, and preferred time.",
            "raw_model_output": raw,
        }

    if not isinstance(parsed, dict):
        parsed = {"confidence": 0.0, "missing_fields": ["parse_error"]}
    try:
        confidence = float(parsed.get("confidence", 0.0))
    except (TypeError, ValueError):
        confidence = 0.0
    parsed["confidence"] = confidence

    parsed = _enforce_intent_rules(parsed, message)
    confidence = parsed["confidence"]

    trace = make_trace(
        step_name="intent",
        input_data={"message": message},
        output_data=parsed,
        tool_called=model_used,
        start_time=start,
        trace_type="reasoning"
    )

    return {
        "status": (
            "clarification_needed"
            if confidence < 0.80
            else "intent_extracted"
        ),
        "intent": parsed,
        "agent_trace": [trace],
    }
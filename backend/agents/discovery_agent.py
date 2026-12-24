import os

from tools import google_places_tool
from tools.maps_tool import find_nearby_providers, get_item_spec, load_mock_providers

MOCK_DATA_COUNTRY = "PK"


def find_discovery_results(location: str | None, service_type: str, search_item: str | None,
                           category: str | None, city: str | None,
                           search_location: dict | None = None, region_hint: str | None = None) -> dict:
    """
    Google Places when configured; the older OpenStreetMap search only when its key is set.
    search_location is the orchestrator's reference point; no location lookup happens here.
    """
    if google_places_tool.is_configured() or not os.getenv("GEOAPIFY_API_KEY"):
        return google_places_tool.find_places(
            location=location, service_type=service_type, search_item=search_item,
            category=category, city=city, search_location=search_location, region_hint=region_hint,
        )
    return find_nearby_providers(
        location=location, service_type=service_type, search_item=search_item,
        category=category, city=city, search_location=search_location,
    )


def _has_point(search_location: dict | None) -> bool:
    return bool(search_location) and search_location.get("lat") is not None and search_location.get("lng") is not None


class DiscoveryAgent:
    name = "DiscoveryAgent"

    def run(self, state: dict) -> dict:
        intent = state.get("intent", {})

        service_type = intent.get("service_type")
        search_item = intent.get("search_item") or service_type
        location = intent.get("location")
        # The single reference point resolved by the orchestrator (search_location.py).
        search_location = state.get("search_location")

        spec = get_item_spec(search_item, service_type, intent.get("category"))
        # The catalogue category wins over the model's guess for known items
        # (e.g. "AC repair" is always a home service).
        state["request_category"] = (
            spec["category"] if not spec["key"].startswith("generic:")
            else intent.get("category") or "other"
        )
        state["item_spec"] = {"key": spec["key"], "label": spec["label"], "plural": spec["plural"]}

        if not service_type or not search_location:
            state["discovery"] = {
                "status": "skipped",
                "reason": "Missing service_type or search location",
                "providers": []
            }
            state["providers"] = []
            return state

        flags = state.get("simulation_flags", {})

        if flags.get("simulate_maps_failure"):
            # Developer toggle only: invented sample data, labelled mock_fallback.
            origin = (search_location["lat"], search_location["lng"]) if _has_point(search_location) else None
            providers = load_mock_providers(service_type, location, origin=origin)

            state["discovery"] = {
                "status": "providers_found" if providers else "no_providers",
                "service_type": service_type,
                "location": location,
                "source": "mock_fallback",
                "fallback_used": True,
                "fallback_reason": "Simulated maps failure",
                "origin": None,
                "resolved_location": None,
                # data/mock_providers.json holds Islamabad sample providers with PKR rate cards.
                "country_code": MOCK_DATA_COUNTRY,
                "providers_count": len(providers),
                "providers": providers,
            }

            state["providers"] = providers
            return state

        if not _has_point(search_location):
            state["discovery"] = {
                "status": "skipped",
                "reason": "Search location has no coordinates",
                "providers": []
            }
            state["providers"] = []
            return state

        discovery_result = find_discovery_results(
            location=location,
            service_type=service_type,
            search_item=search_item,
            category=intent.get("category"),
            city=intent.get("city"),
            search_location=search_location,
            region_hint=search_location.get("region_hint"),
        )

        providers = discovery_result.get("providers", [])

        state["discovery"] = {
            "status": discovery_result.get("status") or ("providers_found" if providers else "no_providers"),
            "service_type": service_type,
            "search_item": search_item,
            "location": location,
            "source": discovery_result.get("source"),
            "fallback_used": discovery_result.get("fallback_used"),
            "fallback_reason": discovery_result.get("fallback_reason"),
            "unavailable_reason": discovery_result.get("unavailable_reason"),
            "origin": discovery_result.get("origin"),
            "resolved_location": discovery_result.get("resolved_location"),
            # Country of the search location (ISO 3166-1 alpha-2) or None.
            "country_code": (discovery_result.get("resolved_location") or {}).get("country_code"),
            "search": discovery_result.get("search"),
            "providers_count": len(providers),
            "providers": providers
        }

        state["providers"] = providers

        return state

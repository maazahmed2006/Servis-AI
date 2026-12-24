from services.matching_service import rank_providers


class MatchingAgent:
    name = "MatchingAgent"

    def run(self, state: dict) -> dict:

        providers = state.get("providers", [])
        intent = state.get("intent", {})

        resolved = (state.get("discovery") or {}).get("resolved_location") or {}
        search_location = state.get("search_location") or {}
        at_gps = search_location.get("source") == "current_location"
        item_spec = state.get("item_spec") or {}
        context = {
            "plural": item_spec.get("plural"),
            "area": "your current location" if at_gps else resolved.get("matched_part"),
            # What the relevance check is told about the search area. For a current-location
            # search the prompt's place text is not where the places were searched.
            "location_text": "near the user's current location" if at_gps else intent.get("location"),
            "user_message": state.get("user_message"),
            "request_category": state.get("request_category"),
            "item": {
                "key": item_spec.get("key"),
                "label": item_spec.get("label"),
                "category": state.get("request_category"),
                "search_item": intent.get("search_item") or intent.get("service_type"),
                "service_type": intent.get("service_type"),
            },
        }

        ranking_result = rank_providers(
            providers=providers,
            intent=intent,
            context=context,
        )

        state["matching"] = ranking_result

        if ranking_result.get("selected_provider"):
            state["selected_provider"] = ranking_result[
                "selected_provider"
            ]

        return state
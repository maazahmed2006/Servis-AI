# Servis AI customer features: API contract v1

Owner: Orchestrator. Backend and frontend both build to this file. Change it only through the Orchestrator.
All paths are under `/api`. JSON everywhere. Timestamps are ISO 8601 UTC strings.

## Decisions (fixed for this sprint)

- Not a marketplace. Providers are external (Google Places). Identity = `place_id` (string). Providers without `place_id` (mock only) cannot be saved, reviewed or reported; the UI hides those actions.
- Auth: header `Authorization: Bearer <Supabase access token>`. Backend verifies it with Supabase (`auth.get_user`) and uses the token's user id. A `user_id` in a request body is ignored when a valid token is present.
  - New routes below: token required. Missing/invalid token -> HTTP 401 `{"detail": "auth_required"}`.
  - `POST /orchestrate`: token optional. Without it, behaviour is exactly as today (no personalization, no history).
  - `POST /book`: uses the token user when present, else the body `user_id` (backward compatible).
- Community ratings and personal data never change `services/ranking.py` scores, `selected_provider` or `recommendations.order_best`.
- Every community review is labelled `verification: "self_reported"`. Nothing is labelled verified.
- External rating (Google) and community rating are always separate fields. Never averaged together.
- Errors on new routes: 4xx/5xx with `{"detail": "<code>"}`. Codes: `auth_required`, `not_found`, `invalid_input`, `storage_unavailable`.

## Shared objects

`ProviderRef` (sent by the client when saving / reviewing / reporting; a snapshot of what the results showed):
```
{ "place_id": "ChIJ...",            // required
  "name": "Ali Electric",           // required
  "category_label": "Electrician" | null,
  "address": "..." | null,
  "phone": "..." | null,            // display form
  "phone_dial": "..." | null,
  "website": "..." | null,
  "maps_url": "..." | null,
  "rating": 4.6 | null,             // external (Google) rating at save time
  "rating_count": 120 | null,
  "source": "google_places" }
```

`CommunityRating`: `{ "average": 4.3 | null, "count": 0 }` (average null when count is 0; one decimal).

## Favorites (trusted providers)

`Favorite`:
```
{ "id": 1, "place_id": "...", "name": "...", "category_label": ..., "address": ..., "phone": ..., "phone_dial": ...,
  "website": ..., "maps_url": ..., "external_rating": ..., "external_rating_count": ..., "source": "google_places",
  "notes": "" , "my_rating": 4 | null,          // from the user's own review, null if none
  "community_rating": CommunityRating,
  "created_at": "...", "updated_at": "..." }
```
- `GET /favorites` -> `{ "items": [Favorite] }` newest first.
- `PUT /favorites/{place_id}` body `{ "provider": ProviderRef, "notes"?: string }` -> `Favorite`. Idempotent upsert (unique user + place_id). Refreshes the snapshot; keeps existing notes unless `notes` is sent.
- `PATCH /favorites/{place_id}` body `{ "notes": string }` (max 1000 chars) -> `Favorite`. 404 if not saved.
- `DELETE /favorites/{place_id}` -> `{ "deleted": true }` (also true if it did not exist).

## Community reviews

`Review`:
```
{ "id": 1, "place_id": "...", "provider_name": "...", "category_label": ...,
  "author_name": "hamza" ,                     // profiles.username, else "Servis AI user"
  "is_mine": true,
  "overall": 1-5,                              // required int
  "quality": 1-5|null, "professionalism": 1-5|null, "punctuality": 1-5|null, "pricing_fairness": 1-5|null,
  "problem_resolved": true|false|null,
  "body": "..." ,                              // max 2000 chars, may be ""
  "verification": "self_reported",
  "created_at": "...", "updated_at": "..." }
```
- `GET /providers/{place_id}/reviews` (token optional) -> `{ "summary": { "average", "count", "resolved_yes", "resolved_no", "quality", "professionalism", "punctuality", "pricing_fairness" }, "items": [Review] (newest first, max 50), "my_review": Review|null }`. Sub-score averages are null when no review has them.
- `PUT /providers/{place_id}/reviews/me` body `{ "provider": ProviderRef, "overall", "quality"?, "professionalism"?, "punctuality"?, "pricing_fairness"?, "problem_resolved"?, "body"? }` -> `Review`. One review per user per provider (create or edit). Only the owner can change it (enforced by user id from the token).
- `DELETE /providers/{place_id}/reviews/me` -> `{ "deleted": true }`.
- `GET /me/reviews` -> `{ "items": [Review] }`.
- Review images: NOT in v1.

## Search history

- Written server-side by `POST /orchestrate` when the token is valid and the request produced a response (any status except a server error). Stored: `query_text`, `service_type`, `location_text` (prompt/resolved location label only, never GPS coordinates), `status`, `result_place_ids` (up to 10).
- `GET /history?limit=50` -> `{ "items": [ { "id", "query_text", "service_type", "location_text", "status", "created_at" } ] }` newest first.
- `DELETE /history/{id}` -> `{ "deleted": true }`; `DELETE /history` -> `{ "deleted": <count> }`.
- Repeat a search = client calls `POST /orchestrate` with `{"message": <history query_text>}` (always fresh results). `/orchestrate` has no `query_text` field.
- History is written for every returned response (including `clarification_needed`); `location_text` is null when device location was used.
- Recently viewed providers: frontend-only (local storage) in v1.

## Saved searches

- `GET /saved-searches` -> `{ "items": [ { "id", "query_text", "label", "created_at" } ] }`.
- `POST /saved-searches` body `{ "query_text", "label"? }` -> item. Unique per user + query_text (returns the existing item).
- `DELETE /saved-searches/{id}` -> `{ "deleted": true }`.
- Running one = `POST /orchestrate` with `{"message": query_text}` (fresh results).

## Recommendation feedback (separate from reviews)

- `POST /recommendation-feedback` body `{ "query_text", "service_type"?, "location_text"?, "verdict": "relevant"|"partly_relevant"|"not_suitable", "comment"? (max 1000), "place_ids": [string] }` -> `{ "id", "verdict", "created_at" }`.
- `GET /recommendation-feedback` -> `{ "items": [ { "id", "query_text", "verdict", "comment", "created_at" } ] }`.
- v1 stores feedback only; it does not change ranking.

## Provider reports

- `POST /providers/{place_id}/reports` body `{ "provider": ProviderRef, "reason": "incorrect_phone"|"incorrect_address"|"permanently_closed"|"incorrect_category"|"duplicate_listing", "details"? (max 1000) }` -> `{ "id", "status": "open" }`.
- Reports never change provider data.

## /orchestrate response additions (additive only)

On every provider object in `selected_provider` and `top_matches[]`:
- `community_rating`: `CommunityRating` (always present when Supabase is reachable; omitted/null otherwise).
- `personal`: present only with a valid token, else null:
  `{ "is_saved": bool, "my_rating": int|null, "reasons": [ { "code", "text" } ] }`
  Reason codes and exact texts (only emitted when the data supports them):
  - `saved_by_you` -> "Previously saved by you"
  - `rated_by_you` -> "You rated this {n}/5"
  - `community_top` -> "Highly rated by Servis AI users" (community average >= 4.0 and count >= 2)

Top level:
- `personalization`: null without token, else `{ "applied": bool, "notes": [string] }`. Notes (only when true):
  - "Matches your preferred location: {location}" when the current search location matches the user's most frequent history location (>= 2 previous searches there).
  - "Based on your previous searches for {service}" when the user searched this service type >= 2 times before.
- `recommendations.order_for_you`: null without token, else a list of `place_id`s. Built from `order_best` (already relevance-filtered): providers the user saved or rated >= 4 move to the front (keeping order_best order among them); providers the user rated <= 2 move to the end; the rest keep order_best order. Irrelevant providers never enter (only providers already in `top_matches`).

## Sign-up without email confirmation (hackathon decision by the user)

- `POST /auth/signup` (no token) body `{ "email", "password", "username"? }`.
  - Email rule: must contain one `@` with text on both sides (no other format checks, no confirmation email).
  - Password rule (backend enforces, frontend shows): at least 8 characters, with an uppercase letter, a lowercase letter, a digit and a symbol.
  - The backend creates the user with the Supabase admin API, `email_confirm: true`, so no email is sent.
  - 201 `{ "user_id", "email" }`.
  - 409 `{"detail":"email_exists"}`.
  - 422 `{"detail":"invalid_email"}` or `{"detail":"weak_password"}`.
  - 429 `{"detail":"too_many_requests"}` (simple in-memory limit per IP).
- The client then signs in with `supabase.auth.signInWithPassword` as today.

## AI Provider Comparison (stretch, Priority 4)

- `POST /compare` body `{ "query_text"?: string, "providers": [2..4 objects with ProviderRef fields plus "distance_km", "price_range", "services", "open_now", "community_rating", "personal"] }`.
- Response `{ "summary": string, "providers": [ { "place_id", "pros": [string], "cons": [string], "unavailable": [string] } ], "generated_by": "llm"|"rules" }`.
- Token required; every provider needs `place_id`. `unavailable` holds field keys from: `rating`, `distance_km`, `open_now`, `price_range`, `services`, `community_rating`, `phone`, `website` (map them to labels in the UI).
- Validation errors on new routes: HTTP 422 `{"detail": "invalid_input"}`. `community_rating` is null when storage is unreachable; `{average:null,count:0}` for providers without `place_id`. A saved provider the user rated <= 2 goes to the end of `order_for_you`.
- Uses the facts sent by the client (no extra Places calls). Missing values are listed in `unavailable`, never invented. No forced winner; the summary explains trade-offs.

## Frontend integration notes (from backend review)

- Repeating a search sends only `message`. Simulation toggles are not stored. A search first made with device location comes back as `location_missing` unless the current-location toggle is on.
- Recommendation feedback `place_ids`: remove duplicates first, then cut to 20 (the backend checks the 20 limit before removing duplicates).
- ProviderRef limits: `name` and `address` <= 500 characters, `phone` and `phone_dial` <= 64. Send `rating` / `rating_count` only when the external rating is real (`rating_verified` true), never estimated defaults.
- Show the "For you" tab only when `personalization.applied` is true and `order_for_you` differs from `order_best`.
- `confirmBooking` merges the booking response. Keep `recommendations`, `personalization` and per-provider `community_rating` / `personal` from the search response so tabs don't vanish after booking.
- No on-screen text may contain "fallback", "api" or "place_id" (existing results-screen tests check this). Labels: `generated_by` llm -> "AI summary", rules -> "Summary from available facts".
- Recently viewed providers: on device (shared_preferences), max 20.

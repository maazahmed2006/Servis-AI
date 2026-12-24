# Servis AI - Progress Log

Maintained by the Orchestrator. Update after every fix. Newest entries go at the top of the Changelog.
No secret values are ever recorded here, only variable names.

## Current task: frontend visual redesign (stage 1 of 7)

Reference: Korvex.ai Dribbble shot (page not accessible to the agents) and `image.png` in the repo root (viewed).
Palette: primary #B54F28, secondary #E97836, white, background #F7F5F1, surface #F0EDE7, text #252522 / #77736D, border #E8E4DE.
Stage 1: DONE (change 6). PAUSED by user. Stage 2 and the leftovers below are deferred to the next session. textMuted decision still pending.
Stage 2 starting list (hard-coded styles found in stage 1):
1. Lavender header gradient `[0xFFF3F0FF, Colors.white]` in `results_screen.dart`, `agent_trace_screen.dart`, `feedback_screen.dart`, `reschedule_screen.dart` (visible above the new loader).
2. `login_page.dart` fully hard-coded white/purple (`kPurple*`).
3. `results_screen.dart`: purple notification overlay, green booking gradient/text, red error state, Poppins header, ~37 `Colors.*`.
4. Widgets: `booking_card.dart` (24 `Colors.*`), `request_understanding_card.dart` (11), `lifecycle_timeline.dart` (5), `selected_provider_card.dart`.
5. `username_screen.dart` uses Archivo Black.
6. `colorScheme.secondary` (#E97836, 2.91:1) used as small text in `results_screen.dart` and `provider_feed_card.dart`; must switch to secondary text colour.
Open decision: added `textMuted #6E6A64` because `#77736D` fails AA for small text on the canvas (4.33:1) and surface (4.03:1).
Later stages (need approval): results, provider cards, provider details, remaining pages, responsive refinements, animation polish.
Data limits for the design: no provider photos (use initials), no verification data (never show "Verified"), ratings/metrics often estimated (show as estimated), progress is one HTTP call (no fake per-stage progress).

## Changelog

| # | Date | Area | Change | Status |
|---|------|------|--------|--------|
| 12 | Customer features (hackathon) | backend + frontend + db | Contract: `CONTRACT.md`. Auth: backend verifies `Authorization: Bearer` Supabase token (`utils/auth.py`); optional on /orchestrate and /book, required on new routes; frontend sends the token and the real user id (demo_user removed). DB: `backend/db/migrations/002_customer_features.sql` (favorites, provider_reviews, search_history, saved_searches, recommendation_feedback, provider_reports; uuid user_id -> auth.users cascade, unique per user+place, own-row RLS), run by the user. Routes in `routes/customer_routes.py`; personalization in `services/personalization.py` (community_rating, personal reasons, personalization notes, recommendations.order_for_you; ranking.py / order_best unchanged); compare in `services/compare.py` (LLM with rules fallback). Frontend: 5-tab MainShell (Home = RequestScreen, Explore, My Providers, Activity, Profile), save buttons, full detail page (From Google vs Servis AI community, self-reported reviews, share via share_plus, report sheet), review form, activity (history, saved searches, my reviews, recently viewed, feedback), For-you tab, feedback card, compare screen. Results: backend 194/194, frontend 131/131, analyze 4 (old files), web build OK. Live E2E with a temporary user (deleted after): search, favorite upsert (no duplicate), notes, review create/edit, summary, history, personal reasons + For-you on repeat, saved search, feedback, report, compare (rules path), deletes all OK. Not tested: UI on a real device/browser with sign-in. | Done |
| 11 | Current location + caller-region dialing | backend + frontend | Location: request fields `use_current_location`, `current_location {lat,lng,accuracy_m}` (only sent when ticked), `region_hint` + `region_hint_source` (sim/network/locale; locale ignored by backend; bias only, never a filter). Backend `orchestration/search_location.py` resolves one `search_location` after intent, before discovery (rules A-E, ambiguity if candidates > 30 km apart); discovery, LLM relevance filter, distances, ranking, pricing gate and response all read it; GPS country only from discovered places. Response: `request_understanding.location_source`, `prompt_location`, `clarification_reason` (location_missing / location_ambiguous / current_location_unavailable / service_missing / request_unclear). Coordinates never stored; bookings from GPS-only searches store location null. Phone: `phone_dial` always E.164, plus `phone_national_dial`, `phone_region`; bookings store E.164 (unparseable stored unchanged). App dials national only when Android SIM and network country both equal `phone_region` (MethodChannel `servis_ai/telephony`), else E.164. Frontend: `geolocator ^14.0.2`, location permissions (Android, iOS), first-launch explanation once on RequestScreen, "Use my current location" checkbox (unticked by default) with indicator, Case E dialog (Enable / Enter manually / Cancel), location_missing card with "Use my current location" retry, "Used your current location instead of X". Results: backend 126/126, frontend 114/114, analyze 4 (old files), web build OK, Android debug APK OK. Live: A Bahria Phase 8 via prompt; B GPS at F-8 -> all results in Islamabad; D clarification; null hints accepted. Not tested on a real device/browser. | Done (device test pending) |
| 10 | Phone dialing, international support, balanced ranking | backend + frontend | Phone: new derived `phone_dial` on `selected_provider` / `top_matches[]` (backend `utils/phone.py`, `phonenumbers==9.0.46` added). National digits when the provider's country equals the search location's country, else E.164, null if invalid; re-parse check guarantees same recipient. `phone` / `phone_international` and Supabase `provider_phone` unchanged. Frontend `provider_actions.dart` dials `phone_dial`, falls back to cleaned international (7-15 digits, never adds/removes digits), hides Call if invalid. Country: forced `regionCode: PK` removed (location lookup) and derived from resolved location (place search); Geoapify `countrycode:pk` filter removed; per-place `utcOffsetMinutes` replaces Asia/Karachi; intent prompt no longer says Pakistan (Urdu / Roman Urdu and PK examples kept). New `request_understanding.resolved_location.country_code`, provider `country_code`. Pricing only when country is PK (`PRICING_COUNTRIES`); otherwise `results_ready`, `pricing: null`, top-level `pricing_unavailable_reason` (`not_home_service` / `country_not_supported` / `country_unknown`). Frontend pricing card uses response currency, no PKR default. Ranking: new `services/ranking.py`, one deterministic score = weighted rating (Bayesian, prior 4.0 x 20 reviews) 0.55 + proximity `1/(1+(km/4)^2)` 0.35 + relevance 0.05 + open now 0.05, minus poor-rating penalty below 3.5; missing rating 0.35, missing distance 0.25; all `RANK_*` env vars. Review count no longer double counted. LLM can no longer override the best match (only relevance filter + reason text). `review_score` removed from `matching_scores`. Results: backend 92/92, frontend 83/83, analyze 4 (old files). Live: London plumber (GB, national dial, no pricing), NYC pizza (US), F-8 Islamabad plumber (PK, PKR 539, dial 03...). | Done. Open: caller-country source, close-call weights (see chat). |
| 9 | Google Places + best match | backend + frontend | GEOAPIFY key removed by user, GOOGLE_MAPS_API_KEY added (Places API New works; Geocoding and Routes need billing, so locations resolve via Places Text Search and road distance comes from the public OSRM server). Backend: `tools/google_places_tool.py` (daily quota guard `GOOGLE_PLACES_DAILY_LIMIT`=100 in `.cache/google_usage.json`, disk caches, location validation, menu link from the place's own website), `agents/recommendation_agent.py` (LLM keeps only relevant places and picks the best match from Google's list, checked in code; type safety net; Bayesian rating order), `recommendations` block with order_best / order_distance / order_rating, new provider fields (phone, website, maps_url, menu_url, open_now, hours, price, services). Models: Groq `openai/gpt-oss-120b`, then `openai/gpt-oss-20b`, then Gemini `gemini-flash-latest` / `gemini-flash-lite-latest` (`gemini-2.5-flash` is 404 for this key). Groq client retries off (429 waits made searches 35-45 s). Frontend: best match card + Best match / Nearest / Top rated tabs, Call / Menu / Website / Directions buttons, details sheet, Google attribution line, `url_launcher` direct dep, login/sign-up/username screens restyled to the design system. App timeout for search 45 s. Results: backend 55 tests OK, frontend 69 tests OK (incl. `test/live_contract_test.dart` rendering 4 real backend responses), analyze 4 warnings (old files). | Done |
| 8 | Recommendation accuracy | backend + frontend | Causes: intent turned "biryani" into "food delivery"; unknown services searched hardware shops and returned all of them when nothing matched; "Punjab Villas 5" geocoded to a different place (Awami Villas 5); straight-line distances; 38 invented mock providers and a default 3.5 rating shown as real. Backend: evidence filter (name / cuisine / craft tags) in `tools/maps_tool.py`, geocode name check with area fallback or clarification, Route Matrix road distance, mock data only for `simulate_maps_failure`, ranking by evidence then distance, new `agents/prompts.py` system prompt, food/retail stop at `results_ready` (no price, no booking), additive response fields. Frontend: results screen rebuilt (no pipeline/data-source/score/trace text), new models, empty and clarification states, dark mode. Results: backend unittest 17/17, frontend tests 32/32, analyze 11 (no errors), acceptance tests run live. Also fixed `auth_gate.dart` setState-returns-Future bug. | Done. Open decisions listed in chat. |
| 7 | Auth fix | frontend + db | Root causes found on the live Supabase project: Google provider disabled, email confirmation on with a mobile-only redirect (`com.servis.ai://`) so web users could never confirm, `profiles` has no GRANTs (42501). Code: `auth_gate.dart` rewritten (stateful, uses restored session, shows profile errors with retry/sign out, saves sign-up username automatically). `username_screen.dart` no longer replaces the root route (sign-out was stuck). `supabase_services.dart`: platform redirect URL (web origin / deep link), duplicate-email detection, resend confirmation, Google pre-check. `login_page.dart`: clear messages for "email not confirmed" (with Resend) and disabled Google. `schema.sql`: GRANTs added. Results: analyze 0 errors on changed files, tests 22/22, web build OK. | Code done. Needs Supabase dashboard steps. |
| 6 | Redesign stage 1 | frontend | New `lib/design/` (colour tokens light+dark, type scale Instrument Serif + Inter, spacing, radii, shadows, breakpoints, `AppCard`, `PillButton`, `IconTileButton`, `StatusPill`, `PromptInput`, `BrandMark`). `themepage.dart` rebuilt from tokens. `homepage.dart` rewritten (hero, example request, how-it-works, 2-column desktop). `request_screen.dart` restyled (greeting with username, prompt centerpiece, 4 suggestions, developer options icon for simulation toggles). Loader replaced by `widgets/agent_stages.dart` (4 plain-language stages, one indeterminate bar, no fake progress). `auth_gate.dart`, `username_screen.dart` pass existing username. New `test/redesign_layout_test.dart` (3 sizes x light/dark). Results: analyze 20 (was 32), tests 22/22, web build OK. | Done (not checked visually on a real browser) |
| 5 | Run readiness | backend | `services/matching_service.py`: reputation lookup wrapped in try/except (default 0.75). `utils/response_formatter.py`: `rating_estimated`, `metrics_estimated` passed on `selected_provider`; `source` on each `top_matches` item. `main.py`: CORS (env `CORS_ALLOW_ORIGINS`, else localhost/127.0.0.1 any port). Supabase: all 8 tables pass. HTTP: health, orchestrate, book, booking-status, booking-events, notifications, feedback all 200; CORS preflight OK. Test booking `SRV-E11321D5` (user_id `test_orchestrator`). | Done. App runs end to end. |
| 4 | Run readiness | frontend | `services/api_service.dart`: base URL now `--dart-define=API_BASE_URL` (default `http://localhost:8000/api`), 30 s / 60 s timeouts, readable timeout and connection errors. `AndroidManifest.xml`: `usesCleartextTraffic="true"`. `test/widget_test.dart`: replaced failing counter template with a `Pricing.fromJson` test. Results: `pub get` OK, `analyze` 32 (unchanged), `flutter test` 1/1 pass, `build web` OK, `build windows` FAILS (Visual Studio not installed). | Done |
| 3 | LLM models | backend | `services/intent_runner.py` only: models now `GROQ_MODEL` (default `openai/gpt-oss-20b`) and `GEMINI_MODEL` (default `gemini-flash-lite-latest`), both env-overridable. Trace `tool_called` names the model that answered. Raw exception printing removed. Stray `from dns import message` removed. `confidence` coerced to float (default 0.0). | Done. Groq and Gemini tested with real calls. Gemini fallback path inside the runner not exercised. |
| 2 | Geoapify labels | frontend | `results_screen.dart`: live detection now `tool.contains('geoapify')`, label "Geoapify (OpenStreetMap, Live)", `isGoogleMapsData` renamed `isLiveMapsData`. `selected_provider_card.dart`: `source == 'geoapify'` shows "Geoapify", mock still "Fallback", new orange "Estimated" chip. `models/provider.dart`: nullable `ratingEstimated`, `metricsEstimated` on `SelectedProvider`. `flutter analyze`: 32 issues, unchanged. | Done (static analysis only, not run visually) |
| 1 | Geoapify | backend | `tools/maps_tool.py` rewritten to use Geoapify geocoding and Places (8 s timeouts, mock fallback, generic `fallback_reason`). Random provider metrics replaced by named neutral constants, flagged `metrics_estimated`/`rating_estimated`. Mock providers now get real geodesic `distance_km` (fixes flaw 1 and 4). `googlemaps` removed from `requirements.txt`. Trace label in `orchestration/service_pipeline.py:102` and text in `agents/discovery_agent.py:35` updated. | Done, tested on 3 queries |
| 0 | baseline | all | Initial read-only assessment by frontend-dev and backend-dev. No files changed. | Done |

## How to run (verified)

1. Backend: `cd backend` then `uvicorn main:app --host 0.0.0.0 --port 8000 --reload`
2. Frontend (Chrome): `cd frontend` then `flutter run -d chrome --web-port 5000`
3. Windows desktop needs Visual Studio "Desktop development with C++". Phone: add `--dart-define=API_BASE_URL=http://<PC LAN IP>:8000/api`.
4. Sign in with email/password (Google sign-in works only on Android).

Test data in Supabase: booking `SRV-E11321D5` plus its 5 booking_events, 2 notifications, 1 service_feedback, 1 completion evidence row, and a provider_reputation row for "Sicro Fax Maintenance Electric and Hardware Store" (score 0.85).

## Known issues after change 5 (open)

0. Android build fails on every second run: the project path has a space (`Hamza 2`), Flutter's Gradle plugin reads `build/app/intermediates/flutter/debug/flutter_build.d` back as `C:\Users\Hamza\ 2\...`, and `C:\Users\Hamza` is a stray VC++ installer log file (admin needed to remove). Workaround: `.vscode/tasks.json` deletes the depfile before each phone launch (`preLaunchTask`). Permanent fix: move the project to a path without spaces. Android debug key is `C:\.android\.android\debug.keystore` (ANDROID_SDK_HOME), SHA-1 `81:15:9F:D5:43:74:8B:CC:E4:99:51:72:C4:1A:9B:31:E2:3E:B0:4A`.
1. Frontend `/book` hard-codes `user_id: 'demo_user'` (`frontend/lib/providers/orchestration_provider.dart` ~line 138). Bookings from the app are stored under demo_user.
2. Every provider with estimated metrics scores exactly 0.909 when nearest. Cause: `normalize()` in `services/matching_service.py` returns 1.0 when all values are equal, plus constant defaults in `tools/maps_tool.py`. Ranking is effectively distance-only, and the summary text claims "high reliability". Proposed fix: neutral 0.5 on equal values, or neutral scores for estimated metrics. Not implemented.
3. `routes/booking_routes.py` handlers have no Supabase error handling (500 on DB failure).
4. `/book` takes about 18 s (lifecycle simulation sleeps).
5. Google sign-in fails on web and Windows.
6. Windows desktop build needs Visual Studio.
7. Remaining baseline flaws 2, 3, 5 (backend tests), 8, 10-24 still open unless marked resolved above.

## Open items from change 1

- RESOLVED by change 5: `selected_provider` estimated flags now passed through.
- RESOLVED by change 2: frontend Google Maps checks.
- NEW (contract gap): `backend/utils/response_formatter.py` builds `selected_provider` with a fixed field list (name, address, rating, distance_km, matching_score, source) and drops `rating_estimated` / `metrics_estimated`, so the frontend "Estimated" chip never appears. Needs a 2-line backend change. `top_matches` also lacks these flags and `source`.
- RESOLVED (flaw 9): the formatter maps internal `final_matching_score` to `matching_score` in responses. The frontend sends `final_matching_score` back to `/book`, which matches the backend's internal name. No mismatch.
- (superseded) Frontend still checks for Google Maps. `results_screen.dart:282` tests `toolCalled.contains('google_maps')` and `selected_provider_card.dart:129,132` test `source == 'google_maps'`. With the new `geoapify` values, live results will be labelled "Mock / Fallback Data" and "Fallback". Texts at `results_screen.dart:283,493` also say Google Maps.
- Geoapify returns shops (hardware, sanitary, electric stores), not verified trades providers. No real ratings or reliability data. Treat as leads.
- `fallback_reason` on the frontend now shows one of four fixed strings.
- Not tested: full pipeline end to end, `simulate_maps_failure` path, matching and pricing with the new provider fields.

## Blockers found by connectivity checks (backend-dev, read-only)

Status after change 3:
- Groq: FIXED (change 3).
- Gemini: FIXED (change 3).
- Intent extraction: WORKING. Tested on 3 messages; ambiguous message correctly returns `clarification_needed`.
- Raw exception printing in `intent_runner.py`: FIXED (change 3).
- Supabase: STILL BLOCKED. All 8 tables return 42501 `permission denied` after the user ran `schema.sql`. `schema.sql` contains no GRANT statements, so `service_role` has no table privileges. User must run grants in the SQL editor.
- NEW crash: `services/matching_service.py:10` (`get_reputation_adjustment`, called from line 160) raises an unhandled `APIError` when Supabase fails, which kills `/api/orchestrate` for every request that reaches matching. Proposed: try/except with default reputation. Awaiting authorization.
- NEW quality concern: with stubbed reputation, both test runs picked hardware stores scoring exactly 0.909 with estimated rating 3.5. Possibly flat estimated metrics dominating. Not investigated.
- Pipeline result with stubbed reputation: "AC repair chahiye G-13 mein" -> 3 providers, PKR 513 (462-590). "plumber chahiye F-8 mein kal subah" -> 4 providers, PKR 568 (511-653). Distance-based pricing now sane (flaw 1 confirmed fixed).
- Not run: real booking, `/api/orchestrate` over HTTP, Gemini fallback inside the runner.

Original findings (for history):
1. Supabase: every table returns `permission denied` with the configured key (an `sb_secret_` key). Tables exist or not is unknown. Not fixed.
2. Groq: model `llama-3.1-8b-instant` returns 404 `model_not_found`. Key authenticates. Not fixed.
3. Gemini: `gemini-2.0-flash-lite`, `gemini-2.0-flash`, `gemini-2.5-flash` return 404. Key authenticates. Candidates listed by the API: `gemini-flash-latest`, `gemini-flash-lite-latest`, `gemini-2.5-flash-lite`, `gemini-3-flash-preview` (not yet tested for generation).
4. Intent extraction is therefore broken end to end (`run_intent_agent` raises).
5. `services/intent_runner.py` prints raw Groq exceptions to stdout (leak risk). Not fixed.

## Environment status (names only)

| Variable | Where | Status |
|----------|-------|--------|
| SUPABASE_URL | backend/.env | Set. Same project as the frontend. |
| SUPABASE_KEY | backend/.env | Set (matches the name the code reads). Validity against live project not yet tested. |
| GROQ_API_KEY | backend/.env | Set. Not yet tested against the API. |
| GEMINI_API_KEY | backend/.env | Set. Not yet tested against the API. |
| GEOAPIFY_API_KEY | backend/.env | Set and working (geocoding and Places tested). |
| GOOGLE_MAPS_API_KEY | backend/.env | Not set and no longer used by the code. |
| Supabase key type | backend/.env | `sb_secret_` key, but table access is denied (see blockers). |

## Baseline: what exists

### Frontend (Flutter, `frontend/`)
- Riverpod 3 for state, `http` for API calls, `supabase_flutter` for auth, `google_fonts`.
- Flow: `AuthGate` -> `HomePage` -> `LoginScreen` (email/password and Google OAuth) -> `UsernameScreen` (profiles table) -> `RequestScreen` -> `ResultsScreen` -> `AgentTraceScreen` / `FeedbackScreen`.
- Calls only `POST /api/orchestrate` and `POST /api/book` (`frontend/lib/services/api_service.dart`).
- Results screen renders understanding, selected provider, top matches, pricing, booking, lifecycle timeline, notifications, completion evidence, and the agent trace.
- Light/dark theme toggle. Five simulation toggles in a bottom sheet.

### Backend (FastAPI, `backend/`)
- Endpoints (prefix `/api`): `GET /health`, `POST /orchestrate`, `POST /book`, `GET /booking-status/{id}`, `GET /booking-events/{id}`, `GET /notifications/{id}`, `POST /booking/{id}/select-slot`, `POST /feedback`.
- Pipeline (`orchestration/service_pipeline.py`): Intent -> Discovery -> Matching -> Pricing (phase 1, `/orchestrate`), then Booking -> Evidence -> optional cancellation recovery -> Lifecycle (phase 2, `/book`).
- Only live LLM call: `services/intent_runner.py` (Groq `llama-3.1-8b-instant`, Gemini fallback). Google ADK `LlmAgent` objects exist but never run.
- Matching is a deterministic weighted score (`services/matching_service.py`). Pricing is deterministic (`tools/pricing_tool.py`).
- Supabase tables used: bookings, booking_events, notifications, provider_reputation, service_feedback, service_completion_evidence, waitlist_queue, profiles. `backend/db/schema.sql` was reconstructed from code and is not authoritative.
- Mock data: `backend/data/mock_providers.json` (38 providers).

## Baseline: known flaws

### High severity
1. Mock providers have no `distance_km`. Matching defaults it to 999, so the distance weight does nothing and `calculate_service_price` adds a travel fee of roughly Rs 25,000+ to every mock quote.
2. No backend authentication or authorization. `user_id` is free text. Frontend hard-codes `demo_user` and sends no token. Any caller can read or modify any booking.
3. `/api/book` trusts client-supplied `selected_provider`, `pricing`, `intent`, so prices can be tampered with.
4. Maps provider metrics (on_time_score, cancellation_rate, review_recency, base_rate, per_km_rate) are random per request. Results are not repeatable. No relevance filter on discovered places.
5. No automated tests. `frontend/test/widget_test.dart` is the default template and will fail.

### Medium severity
6. `/api/book` blocks about 15 seconds (`time.sleep(3)` x 5 in `tools/lifecycle_tool.py`).
7. Frontend base URL is hard-coded to a LAN IP (`http://192.168.18.11:8000/api`). Supabase URL and anon key are hard-coded in `main.dart`.
8. Feedback screen makes no API call. Reschedule screen is unreachable and has no API. Alternate slots are read-only. Booking status, events and notifications endpoints are never called by the frontend.
9. Possible field mismatch: frontend sends `final_matching_score` to `/book` but reads `matching_score` from responses. Backend expectation not yet confirmed.
10. No CORS middleware (blocks Flutter web).
11. `ranking_summary` and `decision_factors` are fixed text and do not reflect actual scores. Trace labels mention ADK/Antigravity, but the code does not use ADK.
12. Supabase calls have no error handling. One Supabase query per provider during ranking.
13. `/book` can raise `KeyError`/`AttributeError` on missing body fields. `confidence` as a string raises `TypeError`.
14. Simulation flags are client-controlled in production and visible in the UI.
15. Provider identity is the display name, so same-name providers collide in reputation and slot checks.
16. Slot conflict check is exact string equality. `resolve_slot` handles few keywords, uses UTC, and falls back to a random slot.
17. `simulate_booking_failure` creates a fake `LOCAL-FALLBACK` booking that is never retried. Payment, calendar, SMS/WhatsApp are simulated. ETA is random.

### Low severity
18. Unused/odd imports: `from dns import message` (`intent_runner.py`), `cryptography` constant_time (discovery and booking agents), `google.cloud.aiplatform` (`booking_tool.py`), circular import `notification_tool` <-> `booking_agent`.
19. Misspelled trace type `"worflow_execution"`.
20. `requirements.txt` is a full pip freeze (~170 pins, many unused). SQLAlchemy and Alembic installed but unused.
21. `flutter analyze`: 32 non-error issues (unused imports, deprecated `withOpacity`/`activeColor`, async-gap context use, missing braces).
22. Unused frontend dependencies/code: `AuthService`, `email_validator`, `shared_preferences`, `intl`. Stray `fix_theme*.py` scripts. Untracked `schema.sql` and `.kiro`.
23. `rating` and `selected_slot` have no validation. Unknown booking returns HTTP 200 with null instead of 404.
24. Possible leak: `fallback_reason` returns `str(e)` to clients, and failed intent parses return raw LLM output in the trace.

### Unverified (not yet run)
- Whether the backend starts, and whether endpoints behave as read.
- Whether live Supabase matches `schema.sql`, and whether the Supabase key is valid.
- Whether the Groq and Gemini keys work.
- Handling of `no_providers`, `clarification_needed` and `booking_pending_local_fallback` in the frontend.

## Feature inventory (for brainstorming new features)

Status key: LIVE = real and working, SIM = simulated or mocked, PARTIAL = exists but incomplete, MISSING = not built.

| Capability | Status | Where | Notes |
|---|---|---|---|
| Sign-up / login (email+password) | LIVE | `frontend/lib/login_page.dart`, Supabase Auth | |
| Google sign-in | PARTIAL | `login_page.dart` (OAuth redirect), unused `services/auth_service.dart` | Works only on Android (deep link `com.servis.ai://login-callback`). Fails on web and Windows: needs `redirectTo` null on web plus Supabase redirect URL, and a Windows scheme registration. Email confirmation links also point to the app scheme. |
| Username profile | LIVE | `username_screen.dart`, `profiles` table | |
| Natural-language request (Urdu / Roman Urdu / English) | LIVE | `services/intent_runner.py` | Groq `openai/gpt-oss-20b`, Gemini fallback |
| Clarification when request is vague | LIVE | pipeline `clarification_needed` | Single question, no multi-turn chat |
| Provider discovery | LIVE (weak data) | `tools/maps_tool.py` (Geoapify) | Returns shops, not verified technicians; no ratings |
| Mock provider catalogue | LIVE | `data/mock_providers.json` (38 providers) | Not in Supabase |
| Ranking with 10 weighted factors | LIVE | `services/matching_service.py` | Explanation text is fixed, not score-driven |
| Price quote (PKR, range, breakdown) | LIVE | `tools/pricing_tool.py` | Uses estimated base/per-km rates for map results |
| Booking creation | LIVE (HTTP tested) | `tools/booking_tool.py`, `bookings` table | Trusts client-sent price |
| Slot resolution / conflict check | PARTIAL | `tools/scheduling_tool.py` | Few keywords, UTC, exact-match conflicts |
| Alternate slot selection | PARTIAL | `POST /api/booking/{id}/select-slot` | Backend only; frontend shows read-only chips |
| Reschedule screen | PARTIAL | `screens/reschedule_screen.dart` | Unreachable, no API call |
| Payment | SIM | `booking_tool.py` | Always "confirmed" |
| Calendar event | SIM | `tools/calendar_tool.py` | |
| Customer / provider notifications | SIM | `tools/notification_tool.py`, `notifications` table | Stored only; no SMS/WhatsApp/push |
| Job lifecycle timeline | SIM | `tools/lifecycle_tool.py` | 5 fixed events, blocks /book ~15s |
| Completion evidence | SIM | `tools/evidence_tool.py` | Placeholder checklist |
| Provider cancellation recovery + waitlist | SIM | `tools/cancellation_recovery_tool.py` | Triggered only by a simulation flag |
| Feedback analysis + disputes | LIVE backend, MISSING frontend | `POST /api/feedback`, `tools/feedback_tool.py` | Keyword rules; feedback screen never calls API |
| Provider reputation updates | LIVE backend | `tools/reputation_tool.py`, `provider_reputation` | Feeds ranking |
| Booking status / history | LIVE backend, MISSING frontend | `GET /api/booking-status`, `/booking-events`, `/notifications` | No "My bookings" screen |
| Agent trace viewer | LIVE | `screens/agent_trace_screen.dart` | Labels mention ADK, which is not used |
| Simulation toggles (5 failure modes) | LIVE | `request_screen.dart` | Visible to all users |
| Light/dark theme | LIVE | `providers/theme_provider.dart` | |
| Backend auth / per-user data | MISSING | | `user_id` is free text |
| Provider-side app / onboarding | MISSING | | |
| Chat with provider, live tracking, maps view | MISSING | | |
| Admin dashboard | MISSING | | |
| Automated tests | MISSING | | |

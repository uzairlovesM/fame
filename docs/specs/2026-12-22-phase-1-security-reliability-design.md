# Fame Phase 1 — Security and Core Reliability Design

**Date:** 2026-12-22  
**Status:** User-approved design; Phase 1 source changes prepared, Flutter build verification pending environment prerequisites.  
**Scope:** Authentication enforcement, privacy consent, local account isolation, Cloudflare Worker hardening, and live voice reliability.

## 1. Goals

Phase 1 establishes a reliable security and runtime foundation for the existing Fame Flutter application and its Cloudflare Worker. It fixes release-blocking authentication bypasses, prevents cross-account exposure of local records, makes privacy consent enforceable, hardens the Worker request boundary, and addresses high-impact live voice lifecycle/data-loss defects.

This phase does not redesign the visual identity, add new AI product capabilities, introduce cloud synchronization, or perform a broad architectural rewrite.

## 2. Confirmed product decisions

### 2.1 Authentication methods

The application supports three Firebase Authentication methods:

1. **Guest:** Firebase Anonymous Authentication. A guest is an authenticated Firebase user and must receive a valid Firebase ID token.
2. **Google:** Google Sign-In exchanged for a Firebase credential and Firebase ID token.
3. **Email/Password:** Firebase email/password sign-up and sign-in, with the existing password-strength policy retained unless a separate product decision changes it.

All three methods use the same Firebase identity and Worker authorization contract. There is no unauthenticated fallback for protected voice, generation, or summary operations.

### 2.2 Legacy local data policy — Quarantine

Existing SQLite rows created before account-scoped storage are **legacy/unassigned**. They must be preserved and must not be automatically assigned to:

- the first account that signs in;
- a newly created anonymous guest;
- a Google account; or
- an Email/Password account.

Normal account-scoped profile, bond, and call-history queries must exclude legacy rows. No destructive migration or automatic deletion is allowed. A future explicit user-directed recovery/migration workflow is outside Phase 1.

### 2.3 Guest account linking

When a Firebase anonymous user adds Google or email credentials that are not already attached to another Firebase user, link the credential to the current anonymous Firebase user. This preserves the Firebase UID and therefore preserves the account's UID-scoped records.

If the credential already belongs to a different Firebase account, do not silently switch accounts, merge records, or overwrite data. Keep the current guest session active and present a clear collision outcome. A separate explicit account-switch flow may be used only after warning that guest-owned data will not be merged in Phase 1. Automatic cross-UID data merging is out of scope.

## 3. Target architecture and interfaces

### 3.1 Flutter authentication boundary

`AuthService` remains the single authentication boundary for the UI and network clients. It owns Firebase initialization state, current-user observation, anonymous sign-in, Google sign-in/linking, email sign-in/linking, sign-out, and ID-token retrieval.

The app must distinguish at least these runtime states:

- Firebase initializing;
- Firebase unavailable/configuration failure;
- signed out;
- authenticated anonymous user;
- authenticated permanent/provider-linked user.

A Firebase initialization failure is an explicit unavailable/error state. It must never be interpreted as an authenticated session or allow the protected app subtree to bypass the auth gate.

The network authorization interface supplies a fresh Firebase ID token through the HTTP `Authorization: Bearer <ID_TOKEN>` header or the supported WebSocket handshake authorization mechanism. ID tokens must not be placed in URL query parameters, logs, analytics, or user-visible errors.

### 3.2 Firebase configuration

The Android application must have valid Firebase Android configuration for the deployed Firebase project and matching application ID. Build configuration must fail clearly for a production/release build if required Firebase configuration is absent. Local unit tests may use an injected/mock auth boundary; they must not require production credentials.

Firebase project identity must match the Worker `FIREBASE_PROJECT_ID` binding. The Worker secret remains configured as a Cloudflare secret and is never embedded in the Flutter package.

### 3.3 Worker authorization contract

Every protected route (`/live`, `/generate`, `/summarize`, and any other non-public application route) requires a valid Firebase ID token. The Worker validates signature using Firebase public keys and validates issuer, audience/project, subject, and expiration. It must handle public-key rotation safely and fail closed when verification cannot be completed.

The Worker does not accept a token from a query parameter. Authorization is read from the request header. Anonymous Firebase users are accepted as authenticated users; authorization does not imply that an account is permanent or trusted for higher quotas.

Public health checks return only operationally necessary status. They do not disclose API-key presence, project identifiers, internal model allowlists, or other configuration details.

## 4. Privacy and consent

Onboarding consent is an explicit user decision. Skipping onboarding must not set consent to accepted. Consent state is independent of Firebase authentication state.

Microphone capture and voice-call initiation require the applicable privacy consent to be accepted. The consent record stores the policy/version identifier and acceptance timestamp. If the policy version changes and renewed consent is required, the app must gate microphone/call initiation until the user accepts the current version.

The exact legal wording and policy-versioning scheme should remain aligned with the shipped privacy policy; this design does not invent new legal promises or claim that local consent replaces Android runtime microphone permission.

## 5. Local persistence and account isolation

### 5.1 Data ownership

Account-owned records must be scoped by Firebase UID. The database layer, rather than individual screens, enforces the active UID scope for profiles, bonds, call history, and other user-owned records.

A record without a valid owner UID is legacy/unassigned and quarantined. Queries for an authenticated UID must not return these rows. A sign-out or account change must invalidate account-scoped in-memory state before another account's UI is rendered.

### 5.2 Migration strategy

The migration must be non-destructive and repeat-safe:

1. Run the schema upgrade transactionally.
2. Rename the pre-account tables to `legacy_character_bonds`, `legacy_call_history`, and `legacy_user_profile` without copying, updating, or deleting their rows.
3. Create new account-scoped tables with Firebase UID ownership as a required key for all new writes.
4. Ensure every normal read/update/delete path filters by the active UID; normal app APIs never query the legacy tables.
5. Verify that a newly created account starts with its own default state and cannot read or mutate quarantined rows.

The legacy tables are the quarantine boundary: every pre-existing row remains unassigned and is excluded from normal account queries. No automatic legacy-data deletion is permitted. No cloud sync or Firestore migration is part of this phase.

## 6. Cloudflare Worker hardening

### 6.1 HTTP and CORS

A CORS preflight response uses a body-less `204` response. It must include the intended CORS headers and must not pass a JSON body to a 204 response.

### 6.2 Rate limiting

The existing isolate-local in-memory `Map` is not a globally consistent rate limiter. Phase 1 must not describe or rely on it as a global per-user/IP quota. Select a shared Cloudflare-supported coordination mechanism appropriate to the deployed plan and traffic pattern, or explicitly constrain the limiter's guarantee to a single isolate. The implementation must document the actual guarantee and failure mode. It must not silently fail open if the chosen shared limiter is unavailable.

### 6.3 WebSocket lifecycle

The Worker validates the first setup message, requires exactly one valid setup before forwarding session traffic, rejects malformed/duplicate/mismatched setup, and closes both client and upstream sockets on setup failure, error, timeout, or peer close. Frame-size and frame-rate limits remain enforced. Connection duration/concurrency and backpressure controls must be bounded and documented.

### 6.4 Upstream HTTP calls

`/generate` and `/summarize` calls use explicit timeouts/abort handling, bounded request bodies, safe upstream error mapping, and secret redaction. Model and payload validation remain aligned with the supported Gemini API contract.

## 7. Live voice client reliability

The live voice client must:

- preserve and process every audio `inlineData` part in a server event, in order;
- close a locally created WebSocket if handshake readiness times out or fails before ownership transfers to the client object;
- stop microphone capture, playback, and network transport before awaiting end-of-call summary persistence;
- bound transcript accumulation while preserving the configured summary context;
- make model failover deterministic and terminate with a clear failure when no further model exists;
- handle quota/rate-limit and transient network failures with bounded retry/backoff, not an infinite retry loop;
- avoid claiming automatic session resumption unless the Gemini Live protocol path is actually implemented and tested.

The model allowlist and failover order must be verified against the current official Gemini Live API documentation before code changes. Models for transcription/translation-only use must not be treated as conversational voice models unless their protocol compatibility is confirmed.

## 8. Proposed code responsibilities

| Path | Responsibility in Phase 1 |
|---|---|
| `lib/core/auth/auth_service.dart` | Explicit Firebase initialization state; anonymous, Google, and email auth; guest credential linking; token retrieval; safe sign-out. |
| `lib/features/auth/auth_gate_screen.dart` | Render initializing, unavailable, signed-out, and authenticated states; never bypass on Firebase failure. |
| `lib/features/onboarding/onboarding_screen.dart` | Record consent only after explicit acceptance; skip does not imply acceptance. |
| `lib/core/persistence/fame_database.dart` | UID-scoped persistence and non-destructive legacy quarantine migration. |
| `lib/features/call/live_voice_call_screen.dart` | Consent gate, lifecycle cleanup, bounded transcript, correct stop-before-summary ordering. |
| `lib/domain/engine/gemini_live_client.dart` | Header-based token delivery, multi-part audio preservation, handshake cleanup, bounded retries/session handling. |
| `lib/domain/engine/model_router.dart` | Verified model allowlist and deterministic finite failover. |
| `worker/worker.js` | Strict Firebase token verification, header-only token contract, CORS correctness, request bounds/timeouts, WebSocket lifecycle, honest rate-limit guarantee. |
| `worker/wrangler.toml` | Declare only the bindings/resources required by the selected Worker implementation; do not place secrets in source. |
| `test/` and Worker test files | Behavioural tests for auth gating, quarantine isolation, consent, routing/audio handling, Worker auth/CORS/limits/lifecycle. |
| Android Firebase configuration/build files | Ensure production Firebase config is present and release builds fail safely when it is missing. |

Paths are based on the supplied ZIP layout. New Worker test-file paths are proposed because the ZIP currently contains no Worker test suite.

## 9. Error and failure behaviour

- Firebase unavailable: show a recoverable configuration/network error; do not enter authenticated UI or open protected voice calls.
- ID token unavailable/refresh failure: do not open a protected request; show an authentication retry path.
- Worker token invalid/expired: return a generic 401 response; client refreshes once when appropriate, then returns to auth/error state rather than retrying indefinitely.
- Guest credential collision: retain current guest session; no silent merge or switch.
- Database migration failure: roll back transaction and preserve the original database; do not partially expose rows.
- Consent missing/outdated: block microphone/call initiation and show the consent screen.
- Worker shared rate-limit backend unavailable: enforce the documented fail-closed or explicitly approved degraded policy; never claim global enforcement if only isolate-local enforcement is active.
- Gemini upstream unavailable/rate-limited: bounded retry where safe, then return a clear recoverable call error and release audio/network resources.

## 10. Verification and acceptance criteria

### Authentication

- Anonymous sign-in creates a Firebase anonymous user and obtains a non-empty ID token.
- Google sign-in and Email/Password sign-in produce Firebase ID tokens.
- Linking a new Google/email credential to a guest preserves the Firebase UID.
- A credential already used by another account does not silently switch or merge identities.
- Firebase initialization failure never bypasses the auth gate.
- Token refresh failure prevents protected network access.

### Worker

- `OPTIONS` returns status 204 with no response body.
- Missing, malformed, expired, wrong-issuer, and wrong-audience tokens are rejected.
- Valid anonymous and permanent-user tokens are accepted.
- Query-string tokens are rejected and never logged.
- Rate-limit tests demonstrate the actual documented scope and backend failure behaviour.
- Invalid/duplicate WebSocket setup closes both sides and does not forward application frames.
- Upstream timeout and error paths return bounded safe responses and release resources.

### Privacy and database

- Skipping onboarding does not mark consent accepted.
- Microphone/call start is blocked until current consent is accepted.
- Legacy rows remain present and unassigned after migration.
- A new user sees only rows scoped to that user's Firebase UID.
- Switching users invalidates in-memory state; one user cannot read/update/delete another user's records.
- Migration is repeat-safe and rollback preserves the original data on failure.

### Voice and release

- Multiple audio parts in one event are all delivered in order.
- Handshake timeout closes the pending socket.
- Ending a call stops mic/playback/socket before summary persistence.
- Transcript storage remains bounded.
- Failover stops at the end of the verified list and reports a controlled error.
- Focused Flutter and Worker tests pass; Flutter analysis and Android release build are run where the required SDK/configuration is available. Any unavailable check is reported as not run, not as passed.

## 11. Out of scope

- Firestore cloud sync or server-side user data migration.
- Automatic merging of data between two different Firebase UIDs.
- New AI characters, new model capabilities, new monetization, or visual redesign.
- Full CI/CD, signing-key rotation, store release, and distribution pipeline work; these belong in a separate release-readiness phase.
- Claiming end-to-end encryption for the SQLite database without a separate encryption design and key-management review.

## 12. Implementation gates

1. User reviews and approves this design document.
2. A repository-aligned implementation plan is prepared with independently testable tasks.
3. Tests are written and observed failing before the corresponding production fixes (red-green-refactor).
4. Each change is verified with focused tests before proceeding to the next behaviour.
5. No Cloudflare production deployment or destructive database operation occurs without explicit approval and a verified rollback/backup path.

## 13. Remaining implementation-time checks

These are engineering verification items, not unresolved product choices:

- Confirm the exact Firebase project/application ID and Android package registration; do not copy credentials into public source control.
- Confirm which Cloudflare shared rate-limit primitive is available and suitable for the deployed account/plan.
- Confirm the currently supported Gemini Live conversational model IDs and protocol details from official documentation immediately before implementation.
- Confirm the available Flutter/Dart/Android SDK versions and whether the project can be built in the supplied environment.

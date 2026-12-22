# Fame Phase 1 Implementation Plan

> **For agentic workers:** Use the host's available task-by-task implementation workflow. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Implement the approved Phase 1 security and reliability design for Fame, preserving legacy SQLite records in quarantine and requiring Firebase-authenticated identities for all protected Worker operations.

**Architecture:** Keep `AuthService` as the single Firebase auth boundary, scope all account-owned SQLite data by Firebase UID, and make the Worker fail closed on protected routes. Harden the existing WebSocket/HTTP proxy and Flutter audio lifecycle without redesigning the app or introducing cloud sync. Preserve the existing source layout and add focused Node built-in tests for the Worker plus Flutter tests where the SDK is available.

**Tech Stack:** Dart/Flutter, Firebase Core/Auth, SQLite via sqflite, Cloudflare Workers JavaScript, Node.js built-in test runner, Wrangler TOML.

## Global Constraints

- Authentication methods are Firebase Anonymous, Google, and Email/Password; all must provide Firebase ID tokens.
- Linking a new provider to an anonymous user preserves the Firebase UID. Credential collisions do not silently switch accounts or merge distinct UIDs.
- Firebase initialization failure never bypasses authentication or protected-call gates.
- Existing SQLite records remain unassigned/quarantined; they are never assigned to the first or any later user automatically and are never deleted by migration.
- Consent is independent of authentication. Skip does not imply consent; microphone/call start requires current explicit consent.
- Worker protected routes require a valid Firebase ID token in the Authorization header. URL query tokens are forbidden.
- Worker production deployment is not part of this task. Only source/config files in the deliverable ZIP are changed.
- No secrets, Firebase private credentials, signing keystores, or Base64 keystore backups may be included in the output ZIP.
- Do not claim Flutter tests/build passed unless Flutter/Dart SDK and required Firebase Android configuration are available and the commands actually pass.

---

### Task 1: Worker authentication, CORS, and request-boundary hardening

**Files:**
- Modify: `worker/worker.js`
- Modify: `worker/wrangler.toml` only if a tested binding/configuration is required
- Create: `worker/test/worker.test.mjs`
- Create: `worker/package.json` with a Node test script and no runtime dependency if needed

**Interfaces:**
- Consumes: default Worker export `{ fetch(request, env, ctx) }`; Firebase project binding `FIREBASE_PROJECT_ID`; Gemini key secret `GEMINI_API_KEY`.
- Produces: deterministic HTTP status/body/header contract; header-only Firebase bearer auth; explicit rate-limit guarantee; safe WebSocket lifecycle.

- [x] **Step 1: Add focused failing tests**

Test `OPTIONS` status 204 with zero-length body; `/health` does not disclose `authEnforced`, API-key presence, project ID, or model allowlists; protected routes reject missing, malformed, and query-only tokens; `/health` and `/config` remain public; JSON endpoints enforce body bounds and timeout mapping. Use an injected/fake `fetch` for JWKS and Gemini upstream calls.

- [x] **Step 2: Verify the relevant failures**

Run: `cd worker && npm test`
Expected: tests fail against current code, especially the 204 response constructor and query-token fallback.

- [x] **Step 3: Implement the minimum behavior**

Return `new Response(null, { status: 204, headers })` for preflight. Require a Bearer header on protected routes; if Firebase project binding is absent, fail closed for protected routes rather than allowing unauthenticated access. Add JWKS fetch timeout and refresh once on unknown `kid`; validate `iat`, `exp`, `auth_time` and Firebase issuer/audience/sub. Use bounded `AbortSignal.timeout` for upstream HTTP calls. Validate first WebSocket setup, reject duplicate/malformed setup, and close both sockets on setup failure/error/peer close. Remove query token fallback and keep token values out of logs.

For rate limiting, do not silently imply global enforcement from a process-local Map. Implement the strongest mechanism supported by the actual checked-in Wrangler bindings and account availability; if no shared primitive is configured, expose a clearly named isolate-local best-effort limit and document that it is not a global security boundary. Do not introduce an unprovisioned Durable Object binding that would make deployment fail.

- [x] **Step 4: Verify the focused pass**

Run: `cd worker && npm test`
Expected: all Worker tests pass; preflight body is empty; query token is rejected; protected routes fail closed without project configuration.

- [ ] **Step 5: Run integration checks**

Run: `node --check worker/worker.js` (PASS, exit 0). Wrangler dry-run was not run because the Wrangler CLI is unavailable.
Expected: syntax passes; a future Wrangler dry-run bundles the Worker without publishing it.

- [x] **Step 6: Preserve changes without a commit (archive has no Git metadata)**

No Git repository exists in the supplied archive; retain the independently verified changes without inventing commit history.

### Task 2: UID-scoped SQLite with non-destructive legacy quarantine

**Files:**
- Modify: `lib/core/persistence/fame_database.dart`
- Modify: `lib/features/call/live_voice_call_screen.dart` and any existing history/profile callers that use the repository
- Modify: `test/fame_core_test.dart`

**Interfaces:**
- Consumes: `FameDatabase.instance`; authenticated Firebase UID supplied by `AuthService.currentUser?.uid`.
- Produces: UID-required profile/bond/history APIs; legacy rows remain `owner_uid IS NULL` and are excluded from account queries.

- [ ] **Step 1: Add focused failing tests**

Create an old-version database fixture with existing profile, bond, and call rows. Verify migration preserves every legacy row with null owner; two distinct UIDs see separate default profiles/bonds/history; one UID cannot update/delete another UID's rows; writes without a UID are rejected; reopening/migrating twice preserves data.

- [ ] **Step 2: Verify the relevant failures**

Run: `flutter test test/fame_core_test.dart`
Expected: current repository lacks UID-scoped APIs and the migration assertions fail. If Flutter SDK is absent, record the exact command failure and do not claim red was observed.

- [x] **Step 3: Implement the minimum behavior**

In the schema-upgrade transaction, rename the old tables to `legacy_character_bonds`, `legacy_call_history`, and `legacy_user_profile`, preserving their rows unchanged. Create new `user_profile`, `character_bonds`, and `call_history` tables with required `owner_uid` columns; use UID primary/composite keys and owner-scoped indexes. Require a non-empty UID for all new writes. Every query/update/delete filters by `owner_uid = ?`. Keep legacy tables inaccessible to normal app APIs.

- [ ] **Step 4: Verify the focused pass**

Run: `flutter test test/fame_core_test.dart`
Expected: all migration, isolation, repeat-open, and no-owner-write tests pass. Not run: Flutter SDK is unavailable; no sqflite runtime migration test could be executed.

- [ ] **Step 5: Run integration checks**

Run: `flutter analyze`
Expected: no new analyzer errors; fix all errors introduced by changed repository signatures.

- [x] **Step 6: Preserve the implementation without a commit**

No Git repository exists in the supplied archive; no commit history was invented.

### Task 3: Explicit Firebase auth lifecycle, provider linking, and consent gate

**Files:**
- Modify: `lib/core/auth/auth_service.dart`
- Modify: `lib/features/auth/auth_gate_screen.dart`
- Modify: `lib/features/onboarding/onboarding_screen.dart`
- Modify: `lib/core/persistence/fame_database.dart` if consent persistence needs a version/timestamp
- Modify: `lib/main.dart` only where auth initialization/state wiring requires it
- Modify: `test/fame_core_test.dart`

**Interfaces:**
- Consumes: Firebase Core/Auth and Google Sign-In; `AuthService.instance`.
- Produces: explicit auth availability/error state; `signInAnonymously`, `signInWithGoogle`, `signInWithEmail`, `createAccountWithEmail`, guest provider-link methods, and non-null token retrieval for authenticated users.

- [ ] **Step 1: Add focused failing tests**

Test that Firebase initialization failure renders unavailable state rather than protected app; anonymous sign-in requires Firebase availability; provider linking preserves UID; credential collision leaves guest UID unchanged; sign-out clears provider session; skip leaves consent false; microphone/call guard rejects missing or stale consent.

- [ ] **Step 2: Verify the relevant failures**

Run: `flutter test test/fame_core_test.dart`
Expected: auth/consent contract tests fail against current behaviour. If SDK is unavailable, record not run.

- [x] **Step 3: Implement the minimum behavior**

Replace silent nullable auth outcomes with explicit initialization/result errors. Expose an auth-state stream that distinguishes unavailable from signed out. When current user is anonymous, link Google/email credentials with `linkWithCredential`; handle `credential-already-in-use` and account collision without changing current user. Permanent account sign-in remains explicit. Token retrieval throws a typed auth error instead of returning null silently. Onboarding skip saves `privacyAccepted=false`; only explicit checkbox acceptance records policy version and timestamp. Enforce consent at the shared call-start boundary, not only in the onboarding button.

- [ ] **Step 4: Verify the focused pass**

Run: `flutter test test/fame_core_test.dart`
Expected: auth and consent tests pass. Not run: Flutter SDK is unavailable.

- [ ] **Step 5: Run integration checks**

Run: `flutter analyze`
Expected: no new analyzer errors; all auth callers handle explicit unavailable/error states.

- [x] **Step 6: Preserve the implementation without a commit**

No Git repository exists in the supplied archive; no commit history was invented.

### Task 4: Live voice data integrity, teardown, and finite model failover

**Files:**
- Modify: `lib/domain/engine/gemini_live_client.dart`
- Modify: `lib/domain/engine/model_router.dart`
- Modify: `lib/features/call/live_voice_call_screen.dart`
- Modify: `lib/domain/engine/voice_state_machine.dart` only if the existing state contract requires it
- Modify: `test/fame_core_test.dart`

**Interfaces:**
- Consumes: authenticated token provider from `AuthService`; current verified Gemini Live conversational model IDs.
- Produces: ordered audio-event delivery; deterministic socket ownership/cleanup; bounded transcript; bounded retry/failover; stop-before-summary lifecycle.

- [ ] **Step 1: Add focused failing tests**

Test multiple audio `inlineData` parts in one server message are all emitted in order; handshake timeout closes pending channel; failover returns no model after last candidate and handles unknown model deterministically; transcript retention stays within its configured bound; call end stops recorder/socket before summary persistence.

- [ ] **Step 2: Verify the relevant failures**

Run: `flutter test test/fame_core_test.dart`
Expected: current multi-part audio, failover and teardown behaviour fails focused assertions. If SDK unavailable, record not run.

- [x] **Step 3: Implement the minimum behavior**

Accumulate and enqueue all audio parts without overwriting. Give the connection attempt explicit ownership until readiness succeeds; close it on timeout/exception. Make failover finite and return an explicit exhausted result. Keep transcript context bounded during accumulation. Stop microphone, playback, and WebSocket before awaiting summary persistence. Add bounded retry only for retryable network/429 outcomes. Restrict voice conversation models to IDs verified against the current official Gemini Live API; do not use transcription/translation-only models as conversation fallbacks.

- [ ] **Step 4: Verify the focused pass**

Run: `flutter test test/fame_core_test.dart`
Expected: all voice reliability assertions pass. Not run: Flutter SDK is unavailable.

- [ ] **Step 5: Run integration checks**

Run: `flutter analyze`
Expected: no new analyzer errors and all changed interfaces compile.

- [x] **Step 6: Preserve the implementation without a commit**

No Git repository exists in the supplied archive; no commit history was invented.

### Task 5: Release-safe source packaging and final verification

**Files:**
- Modify: `android/app/build.gradle.kts` only to enforce Firebase config for release and prevent debug signing fallback
- Modify: `.gitignore` (create if absent)
- Remove from deliverable: `keystore_backup/upload-keystore.jks`, `keystore_backup/keystore.b64`
- Create: `docs/phase-1-verification.md`
- Create: final ZIP from sanitized project tree

**Interfaces:**
- Consumes: completed source tree; externally supplied Firebase Android config and signing credentials remain outside the ZIP.
- Produces: sanitized source ZIP; verification report listing actual pass/fail/not-run commands and environment blockers.

- [ ] **Step 1: Add focused failing checks**

Add packaging checks that fail if the output contains JKS/keystore/Base64 signing backup, `.env` secrets, Firebase service credentials, or a debug signing fallback for release. Add a check that a production Firebase Android config is explicitly required rather than silently bypassed.

- [ ] **Step 2: Verify the relevant failures**

Run the packaging test against the original tree and confirm it detects the included keystore artifacts.

- [x] **Step 3: Implement the minimum behavior**

Remove both keystore artifacts from the deliverable tree; add ignore rules for local secrets/signing files. Configure release signing to fail with a clear message when signing properties are absent rather than falling back to debug. Configure Firebase Android plugin only if the matching Google Services Gradle plugin and application registration are available in project metadata; do not fabricate `google-services.json` or Firebase options. Keep a documented local setup requirement for the Firebase project matching Worker `FIREBASE_PROJECT_ID`.

- [x] **Step 4: Verify the focused pass**

Manual source-tree and final-archive inspection confirmed no signing material, Firebase service credentials, `.env`, or other secrets in the output ZIP.

- [ ] **Step 5: Run final verification**

Run: `node --check worker/worker.js`; `cd worker && npm test`; `flutter test`; `flutter analyze`; Android release build only when Flutter/Gradle wrapper/Firebase Android configuration are available.
Expected: report each command's actual result; never label an unavailable command as passed.

- [x] **Step 6: Produce final ZIP**

Create `/mnt/data/fame_phase1_fixed.zip` from the sanitized project tree and verify it can be listed and extracted. Include the approved design, this plan, source, tests, and verification report. Exclude local build outputs, credentials, and signing material.

## Unresolved external prerequisites

- The ZIP does not contain `google-services.json` or generated Firebase options. The exact Firebase Android application registration/configuration must be supplied by the owner before an authenticated Android runtime build can be verified. No credential is fabricated.
- A production Cloudflare deployment is intentionally excluded. The updated Worker source must be deployed separately after a deployment-specific approval and post-deploy smoke test.
- The supplied project has no Git metadata, Flutter SDK, Dart SDK, Gradle wrapper scripts/JAR, or `pubspec.lock`; these absence checks must be reflected accurately in the final report.

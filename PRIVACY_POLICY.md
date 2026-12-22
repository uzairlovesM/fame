# Privacy Policy — Fame

Last updated: December 22, 2026

**Fame** provides real-time multilingual voice conversations with original AI-generated characters.

## 1. Original Artwork & AI Disclosure
All character portraits, icons, and visual assets in Fame are original AI-generated artwork created specifically for this app. Voices are synthesized in real time through the Google Gemini Live API.

## 2. Accounts, Proxy Architecture & Processing
- Fame supports Firebase Anonymous (guest), Google, and Email/Password authentication. Guest sessions are Firebase-authenticated and use Firebase ID tokens for protected proxy requests.
- Protected requests routed through Fame's Cloudflare Worker require a valid Firebase ID token in the Authorization header. The Worker rejects URL query-string tokens.
- The Worker applies request-size limits and an isolate-local best-effort rate limiter. That in-memory limiter is not a globally consistent per-user/IP quota; actual enforcement can vary by Worker isolate and location.
- The developer's Gemini API key is held as a Cloudflare secret and is not embedded in the client app.
- If you enable optional **Bring Your Own Key (BYOK)** mode in Settings, your personal API key is stored locally using encrypted device storage (`flutter_secure_storage`) and sent directly to Google's Gemini endpoint.
- Google processes prompts and audio to provide Gemini Live. Google's applicable terms and data-use settings govern that processing. Do not share passwords, financial credentials, or government IDs during calls.

## 3. Microphone, Consent & Local Storage
- Microphone access (`RECORD_AUDIO`) is requested for active voice-call sessions. Fame requires explicit acceptance of the current privacy policy before starting a call.
- Audio, prompts, and transcripts are sent to Google Gemini during an active call. Fame stores call summaries and character bond scores locally in SQLite on the device.
- Existing local records created before account-scoped storage are retained in a legacy quarantine and are not automatically assigned to a guest or another signed-in account.
- New profiles, bond scores, and call summaries are scoped to the current Firebase UID on the device. Cloud sync to Firebase Firestore is not implemented in this phase.

## 4. Data Deletion
You can clear the current account's local call history and character bond scores or remove any saved personal API key from Settings. Legacy quarantined records are not exposed through normal account history and are preserved by the migration; a separate recovery/deletion workflow is not part of this release.

## 5. Logging
The Cloudflare Worker emits structured operational logs such as event type, model ID, authentication state, and timestamp. It does not intentionally log API keys, Firebase ID tokens, or raw audio payloads. Request errors are redacted before logging.

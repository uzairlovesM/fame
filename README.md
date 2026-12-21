# Fame

Real-time multilingual AI voice call companion Flutter app featuring **8 original anime characters** (4 female, 4 male), distinct gender-matched Gemini Live prebuilt voices, and a hardened **Cloudflare Worker proxy (`fame-live-proxy` v2.0.0)**.

## Architecture
- **Flutter Client (`lib/`)**
  - `lib/domain/engine/gemini_live_client.dart`: WebSocket client with `setupComplete` gating, `LiveSessionPhase` state machine, full server event parsing (`inputTranscription`, `outputTranscription`, `goAway`, `sessionResumptionUpdate`, `error`, `interrupted`, `turnComplete`, 24 kHz PCM `inlineData`), optional Firebase ID token auth, and optional BYOK direct mode.
  - `lib/domain/engine/model_router.dart`: Free-tier Unlimited RPM model priority (`gemini-4-live` → `gemini-3.8-live-extended-thinking` → `gemini-3.8-live` → `gemini-2.5-flash-native-audio-dialog`).
  - `lib/core/persistence/fame_database.dart`: Local SQLite storage (`sqflite`) for `character_bonds` (0–100) and `call_history`, plus `clearAllHistory()`.
- **Cloudflare Worker Proxy (`worker/worker.js`)**
  - Keeps `GEMINI_API_KEY` server-side in Cloudflare Encrypted Secrets.
  - Optional RS256 Firebase ID token verification (active once `FIREBASE_PROJECT_ID` is set in Worker Variables).
  - Rolling per-user/IP rate limits (`10/min` on `/live`, `30/min` on `/generate`), 64 KB body cap on `/generate`, and strict model allowlist enforcement inside the WebSocket `setup.model` payload.

## Local Development
```bash
flutter pub get
flutter analyze --no-fatal-infos
flutter test
```

## Remaining Setup Checklist (Manual / Console)
1. Set `FIREBASE_PROJECT_ID` in Cloudflare Worker `fame-live-proxy` → **Settings → Variables** to enforce strict RS256 Firebase ID token verification on `/live` and `/generate`.
2. Commit the generated `android/` platform directory so `INTERNET`, `RECORD_AUDIO`, and `MODIFY_AUDIO_SETTINGS` permissions live permanently in `android/app/src/main/AndroidManifest.xml`.
3. Add `firebase_core`, `firebase_auth`, and `google_sign_in` + run `flutterfire configure` if enabling Firebase login and Firestore cloud sync.
4. Wire live 16 kHz microphone PCM capture and 24 kHz PCM audio playback in `LiveVoiceCallScreen` (and add an Android microphone foreground service if background calls are required).

## Security
- Never commit keystores, `keystore.b64`, `google-services.json`, or raw API keys.
- See `PRIVACY_POLICY.md` for data handling and Free-Tier Google AI Studio disclosures.

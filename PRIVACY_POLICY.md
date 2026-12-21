# Privacy Policy — Fame

Last updated: December 21, 2026

**Fame** provides real-time multilingual voice conversations with original AI-generated anime characters.

## 1. Original Artwork & AI Disclosure
All character portraits, icons, and visual assets in Fame are original AI-generated artwork created specifically for this app. They do not depict real people or copyrighted franchises. Voices are synthesized in real time through the Google Gemini Live API.

## 2. Proxy Architecture & Free-Tier Processing
- The developer's Gemini API key is never embedded in the client app. By default, requests route through Fame's Cloudflare Worker proxy (`fame-live-proxy`), which applies per-user/IP rate limiting, payload size caps, and a server-side model allowlist.
- When `FIREBASE_PROJECT_ID` is configured on the proxy, callers must present a valid RS256 Firebase ID token.
- If you enable optional **Bring Your Own Key (BYOK)** mode in Settings, your personal API key is stored locally using encrypted device storage (`flutter_secure_storage`) and sent only to Google's Gemini endpoint.
- On the **Free Tier** of Google AI Studio, prompts, transcripts, and audio may be processed by Google to improve its products. Do not share passwords, financial credentials, or government IDs during calls.

## 3. Microphone & Local Storage
- Microphone access (`RECORD_AUDIO`) is intended strictly for active voice-call sessions.
- Character bond scores (0–100) and call summaries are stored locally on your device using SQLite (`fame_local.db`). Cloud sync to Firebase Firestore (`users/{uid}`) is planned and is not enabled until Firebase Authentication and `flutterfire configure` are completed in the client build.

## 4. Data Deletion
You can clear local call history and character bond scores (`FameDatabase.clearAllHistory()`) or remove any saved personal API key directly on your device at any time.

## 5. Logging
The Cloudflare Worker proxy emits structured operational logs (event type, model ID, authentication state, and timestamp). It does not log API keys, auth tokens, or raw audio payloads.

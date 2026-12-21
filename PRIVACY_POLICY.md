# Privacy Policy — Fame

Last updated: December 21, 2026

**Fame** provides real-time multilingual voice conversations with original AI-generated anime characters.

## 1. Original Artwork & AI Disclosure
All character portraits, icons, and visual assets in Fame are 100% original AI-generated artwork created specifically for this app. They do not depict real people or copyrighted franchises. Voices are synthesized in real time by Google Gemini Live API.

## 2. Audio & Free-Tier Processing
- Microphone audio (`RECORD_AUDIO`) is streamed strictly while you are in an active voice call.
- On the **Free Tier** of Google AI Studio, prompts and audio may be processed by Google to improve its products. Do not share passwords, financial credentials, or government IDs during calls.
- Your API key is never embedded in the public app; voice traffic routes securely through our Cloudflare Worker proxy.

## 3. Local & Cloud Data
- Call summaries and relationship bond scores are stored locally on your device (`SQLite`) and optionally synced to your private Firebase account (`users/{uid}`) protected by strict ownership security rules.
- Optional personal API keys are stored encrypted inside Android Keystore (`flutter_secure_storage`).

## 4. Data Deletion
You can clear local call history, sign out, or delete your saved account records at any time from Settings.

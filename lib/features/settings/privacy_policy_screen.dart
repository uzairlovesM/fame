import 'package:flutter/material.dart';

import '../../core/config/app_config.dart';
import '../../core/theme/fame_theme.dart';

/// In-app privacy notice aligned with the shipped policy and current behavior.
class PrivacyPolicyScreen extends StatelessWidget {
  const PrivacyPolicyScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Privacy Policy & AI Notice')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _section(
            '1. AI-generated voices and artwork',
            'All characters in ${AppConfig.appName} use original AI-generated artwork and real-time voice synthesis powered by Google Gemini Live. They are not real people.',
          ),
          _section(
            '2. Accounts and proxy security',
            'Fame supports Firebase Anonymous (guest), Google, and Email/Password accounts. Guest sessions are authenticated Firebase users. Protected Cloudflare proxy requests require a Firebase ID token in the Authorization header. BYOK calls connect directly to Google using your personal key.',
          ),
          _section(
            '3. Audio and AI processing',
            'During an active call, microphone audio, prompts, and transcripts are sent to Google Gemini for processing. On Google AI Studio Free Tier, prompts, transcripts, and audio may be processed by Google to improve its services. Do not share passwords, government IDs, or financial credentials.',
          ),
          _section(
            '4. Microphone access',
            'Fame requires explicit acceptance of the current privacy notice before a call. Android microphone permission is requested when a call starts. Microphone capture is stopped when the call ends.',
          ),
          _section(
            '5. Local data and account separation',
            'New profiles, character bond scores, and call summaries are stored in SQLite on this device and scoped to your Firebase UID. They are not synchronized to Firestore in this phase. Existing records from earlier app versions are preserved in a legacy quarantine and are not automatically assigned to any account.',
          ),
          _section(
            '6. Rate limits and operational logs',
            'The Cloudflare Worker enforces request-size limits and an isolate-local best-effort rate limiter. The in-memory limiter is not a globally consistent quota across all Worker locations. Operational logs contain event metadata and are designed not to include API keys, Firebase ID tokens, or raw audio.',
          ),
          _section(
            '7. Data deletion and guest accounts',
            'You can clear the current account\'s call history and bond scores or remove your saved personal API key in Settings. A guest account can be preserved by linking Google or Email before signing out. Credentials already attached to another Firebase account are not merged automatically. Legacy quarantined records are retained separately.',
          ),
        ],
      ),
    );
  }

  Widget _section(String title, String body) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  color: FameTheme.accentCyan,
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                body,
                style: const TextStyle(
                  color: FameTheme.ink,
                  fontSize: 13,
                  height: 1.45,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

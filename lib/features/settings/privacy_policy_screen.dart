import 'package:flutter/material.dart';

import '../../core/config/app_config.dart';
import '../../core/theme/fame_theme.dart';

/// In-app readable Privacy Policy & AI Disclosure matching shipped behavior.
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
            '1. AI-Generated Voices & Artwork',
            'All characters in ${AppConfig.appName} use original AI-generated artwork and real-time voice synthesis powered by Google Gemini Live API. They are not real people.',
          ),
          _section(
            '2. Proxy Security & Authentication',
            'Your calls route through Fame\'s Cloudflare Worker proxy using HTTPS/WSS (port 443). Firebase ID tokens are sent in the Authorization header during connection handshake and are never intentionally displayed in the UI.',
          ),
          _section(
            '3. Free-Tier Processing Notice',
            'On Google AI Studio\'s Free Tier, prompts, transcripts, and audio may be processed by Google to improve its services. Never share passwords, government IDs, or financial details during calls.',
          ),
          _section(
            '4. Microphone Access',
            'Microphone permission (RECORD_AUDIO) is requested in-context when you start a call and is used strictly while an active call is running.',
          ),
          _section(
            '5. Local Data & Deletion',
            'Your onboarding preferences, bond scores (0–100), and call summaries are stored locally on your device in SQLite (fame_local.db). You can delete individual memories in Call History or wipe all records from Settings at any time.',
          ),
          _section(
            '6. Optional Personal API Key (BYOK)',
            'If you save a personal Gemini API key in Settings, it is stored encrypted via flutter_secure_storage inside Android Keystore and sent directly to Google\'s Gemini endpoint.',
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

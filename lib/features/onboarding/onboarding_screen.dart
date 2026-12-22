import 'package:flutter/material.dart';

import '../../core/auth/auth_service.dart';
import '../../core/persistence/fame_database.dart';
import '../../core/theme/fame_theme.dart';
import '../settings/privacy_policy_screen.dart';

/// 3-step post-auth onboarding guided by Exa UX research:
/// - Clear step progress indicator & Skip option.
/// - Personalization only (name, preferred language, vibe, voice preference).
/// - No raw OS mic prompt here; explains data/privacy before first call.
class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({
    super.key,
    required this.onCompleted,
  });

  final VoidCallback onCompleted;

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  static const List<String> _languages = <String>[
    'Roman Urdu',
    'Urdu',
    'English',
    'Hindi',
    'Punjabi',
    'Arabic',
  ];
  static const List<String> _vibes = <String>[
    'Friendly Chat',
    'Late-Night Listener',
    'Career & Study Mentor',
    'Language Practice',
  ];
  static const List<String> _voicePrefs = <String>['All', 'Female', 'Male'];

  final PageController _pageCtrl = PageController();
  final TextEditingController _nameCtrl = TextEditingController();

  int _step = 0;
  String _selectedLanguage = 'Roman Urdu';
  String _selectedVibe = 'Friendly Chat';
  String _voicePreference = 'All';
  bool _privacyAccepted = false;
  bool _saving = false;

  @override
  void dispose() {
    _pageCtrl.dispose();
    _nameCtrl.dispose();
    super.dispose();
  }

  Future<void> _finish({bool skipped = false}) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final uid = AuthService.instance.requireCurrentUid();
      final existing = await FameDatabase.instance.getUserProfile(uid);
      final acceptedNow = !skipped && _privacyAccepted;
      final enteredName = _nameCtrl.text.trim();
      final prefs = skipped
          ? existing.copyWith(onboardingCompleted: true)
          : existing.copyWith(
              displayName: enteredName.isNotEmpty ? enteredName : existing.displayName,
              preferredLanguage: _selectedLanguage,
              callVibe: _selectedVibe,
              voicePreference: _voicePreference,
              privacyAccepted: acceptedNow || existing.privacyAccepted,
              privacyPolicyVersion: acceptedNow
                  ? UserProfilePrefs.currentPrivacyPolicyVersion
                  : existing.privacyPolicyVersion,
              privacyAcceptedAtMs: acceptedNow
                  ? DateTime.now().millisecondsSinceEpoch
                  : existing.privacyAcceptedAtMs,
              onboardingCompleted: true,
            );
      await FameDatabase.instance.saveUserProfile(uid, prefs);
    } on Object catch (_) {}
    if (!mounted) return;
    widget.onCompleted();
  }

  void _next() {
    if (_step < 2) {
      setState(() => _step++);
      _pageCtrl.animateToPage(
        _step,
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOutCubic,
      );
    } else if (_privacyAccepted) {
      _finish();
    }
  }

  void _back() {
    if (_step > 0) {
      setState(() => _step--);
      _pageCtrl.animateToPage(
        _step,
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOutCubic,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final canContinue = _step < 2 || _privacyAccepted;
    return Scaffold(
      backgroundColor: FameTheme.bg,
      body: Stack(
        fit: StackFit.expand,
        children: [
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: Alignment(0.3, -0.75),
                radius: 1.3,
                colors: [
                  Color(0x444CD4E8),
                  Color(0x288B6CFF),
                  FameTheme.bg,
                ],
              ),
            ),
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
              child: Column(
                children: [
                  Row(
                    children: [
                      if (_step > 0)
                        IconButton(
                          onPressed: _back,
                          icon: const Icon(Icons.arrow_back_rounded, color: FameTheme.ink),
                        )
                      else
                        const SizedBox(width: 48),
                      Expanded(
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: LinearProgressIndicator(
                            value: (_step + 1) / 3,
                            minHeight: 6,
                            backgroundColor: FameTheme.surfaceAlt,
                            color: FameTheme.accentCyan,
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: () => _finish(skipped: true),
                        child: const Text('Skip'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Expanded(
                    child: PageView(
                      controller: _pageCtrl,
                      physics: const NeverScrollableScrollPhysics(),
                      children: [
                        _buildStep1NameAndLanguage(),
                        _buildStep2VibeAndVoice(),
                        _buildStep3PrivacyNotice(),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  SizedBox(
                    width: double.infinity,
                    height: 50,
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: FameTheme.accentViolet,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                      ),
                      onPressed: canContinue && !_saving ? _next : null,
                      child: Text(
                        _step == 2 ? 'Start Calling' : 'Continue',
                        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStep1NameAndLanguage() {
    return ListView(
      children: [
        const Text(
          'What should we call you?',
          style: TextStyle(
            color: FameTheme.ink,
            fontSize: 24,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 6),
        const Text(
          'Characters use this naturally during voice calls.',
          style: TextStyle(color: FameTheme.muted, fontSize: 13),
        ),
        const SizedBox(height: 18),
        TextField(
          controller: _nameCtrl,
          textCapitalization: TextCapitalization.words,
          decoration: InputDecoration(
            hintText: 'Your name or nickname (optional)',
            filled: true,
            fillColor: FameTheme.surface,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: BorderSide.none,
            ),
          ),
        ),
        const SizedBox(height: 24),
        const Text(
          'Preferred language',
          style: TextStyle(
            color: FameTheme.ink,
            fontSize: 15,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: _languages.map((lang) {
            final selected = _selectedLanguage == lang;
            return ChoiceChip(
              label: Text(lang),
              selected: selected,
              selectedColor: FameTheme.accentCyan.withValues(alpha: 0.25),
              backgroundColor: FameTheme.surface,
              onSelected: (_) => setState(() => _selectedLanguage = lang),
            );
          }).toList(),
        ),
      ],
    );
  }

  Widget _buildStep2VibeAndVoice() {
    return ListView(
      children: [
        const Text(
          'Choose your call vibe',
          style: TextStyle(
            color: FameTheme.ink,
            fontSize: 24,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 6),
        const Text(
          'Sets how companions open and guide your conversations.',
          style: TextStyle(color: FameTheme.muted, fontSize: 13),
        ),
        const SizedBox(height: 16),
        ..._vibes.map((vibe) {
          final selected = _selectedVibe == vibe;
          return Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: ListTile(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: BorderSide(
                  color: selected
                      ? FameTheme.accentViolet
                      : Colors.white.withValues(alpha: 0.08),
                ),
              ),
              tileColor: selected
                  ? FameTheme.accentViolet.withValues(alpha: 0.16)
                  : FameTheme.surface,
              title: Text(vibe, style: const TextStyle(fontWeight: FontWeight.w600)),
              trailing: Icon(
                selected ? Icons.check_circle_rounded : Icons.circle_outlined,
                color: selected ? FameTheme.accentCyan : FameTheme.muted,
              ),
              onTap: () => setState(() => _selectedVibe = vibe),
            ),
          );
        }),
        const SizedBox(height: 16),
        const Text(
          'Default voice filter',
          style: TextStyle(
            color: FameTheme.ink,
            fontSize: 15,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          children: _voicePrefs.map((pref) {
            final selected = _voicePreference == pref;
            return ChoiceChip(
              label: Text(pref),
              selected: selected,
              selectedColor: FameTheme.accentGold.withValues(alpha: 0.25),
              backgroundColor: FameTheme.surface,
              onSelected: (_) => setState(() => _voicePreference = pref),
            );
          }).toList(),
        ),
      ],
    );
  }

  Widget _buildStep3PrivacyNotice() {
    return ListView(
      children: [
        const Icon(Icons.verified_user_outlined, color: FameTheme.accentCyan, size: 44),
        const SizedBox(height: 12),
        const Text(
          'Before your first call',
          textAlign: TextAlign.center,
          style: TextStyle(
            color: FameTheme.ink,
            fontSize: 24,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 18),
        _infoRow(
          Icons.mic_none_rounded,
          'Microphone only when calling',
          'Android asks for mic access only when you tap to start a live voice call.',
        ),
        const SizedBox(height: 12),
        _infoRow(
          Icons.storage_rounded,
          'Local memories you control',
          'New call summaries and bond scores are stored locally under your Firebase account. Older records remain quarantined and are not assigned to a new account.',
        ),
        const SizedBox(height: 12),
        _infoRow(
          Icons.shield_outlined,
          'Free-Tier AI notice',
          'Audio, prompts, and transcripts are sent to Google Gemini during calls. On the Free Tier, Google may process them to improve its services. Never share passwords, IDs, or banking info.',
        ),
        const SizedBox(height: 18),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const PrivacyPolicyScreen()),
            ),
            child: const Text('Read the full Privacy Policy'),
          ),
        ),
        CheckboxListTile(
          value: _privacyAccepted,
          onChanged: (v) => setState(() => _privacyAccepted = v ?? false),
          controlAffinity: ListTileControlAffinity.leading,
          activeColor: FameTheme.accentCyan,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          tileColor: FameTheme.surface,
          title: const Text(
            'I have read and agree to the current Fame Privacy Policy.',
            style: TextStyle(fontSize: 13),
          ),
        ),
      ],
    );
  }

  Widget _infoRow(IconData icon, String title, String desc) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: FameTheme.surface,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: FameTheme.accentGold, size: 22),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                Text(desc, style: const TextStyle(color: FameTheme.muted, fontSize: 12)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

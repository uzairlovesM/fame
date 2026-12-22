import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/auth/auth_service.dart';
import 'core/config/app_config.dart';
import 'core/config/remote_config_service.dart';
import 'core/persistence/fame_database.dart';
import 'core/theme/fame_theme.dart';
import 'features/auth/auth_gate_screen.dart';
import 'features/gallery/character_gallery_screen.dart';
import 'features/intro/cinematic_intro_screen.dart';
import 'features/onboarding/onboarding_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AuthService.instance.initializeSafely();
  // Warm up remote config non-blockingly so feature flags apply quickly.
  RemoteConfigService.instance.fetch();
  runApp(const ProviderScope(child: FameApp()));
}

class FameApp extends StatefulWidget {
  const FameApp({super.key});

  @override
  State<FameApp> createState() => _FameAppState();
}

class _FameAppState extends State<FameApp> {
  bool _showIntro = true;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: AppConfig.appName,
      debugShowCheckedModeBanner: false,
      theme: FameTheme.dark(),
      home: _showIntro
          ? CinematicIntroScreen(
              onFinished: () => setState(() => _showIntro = false),
            )
          : const AuthGateScreen(
              child: _OnboardingGate(
                child: CharacterGalleryScreen(),
              ),
            ),
    );
  }
}

class _OnboardingGate extends StatefulWidget {
  const _OnboardingGate({required this.child});

  final Widget child;

  @override
  State<_OnboardingGate> createState() => _OnboardingGateState();
}

class _OnboardingGateState extends State<_OnboardingGate> {
  bool _loading = true;
  bool _completed = false;
  String? _loadError;

  @override
  void initState() {
    super.initState();
    _check();
  }

  Future<void> _check() async {
    setState(() {
      _loading = true;
      _loadError = null;
    });
    try {
      final prefs = await FameDatabase.instance.getUserProfile(
        AuthService.instance.requireCurrentUid(),
      );
      if (!mounted) return;
      setState(() {
        _completed = prefs.onboardingCompleted;
        _loading = false;
      });
    } on Object catch (_) {
      if (!mounted) return;
      setState(() {
        _loadError = 'Could not load your local profile. Please retry.';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(
        backgroundColor: FameTheme.bg,
        body: Center(child: CircularProgressIndicator()),
      );
    }
    if (_loadError != null) {
      return Scaffold(
        backgroundColor: FameTheme.bg,
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.storage_rounded,
                  color: FameTheme.accentGold,
                  size: 40,
                ),
                const SizedBox(height: 12),
                Text(
                  _loadError!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: FameTheme.ink),
                ),
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: _check,
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('Retry'),
                ),
              ],
            ),
          ),
        ),
      );
    }
    if (!_completed) {
      return OnboardingScreen(
        onCompleted: () => setState(() => _completed = true),
      );
    }
    return widget.child;
  }
}

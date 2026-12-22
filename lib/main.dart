import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/auth/auth_service.dart';
import 'core/config/app_config.dart';
import 'core/persistence/fame_database.dart';
import 'core/theme/fame_theme.dart';
import 'features/auth/auth_gate_screen.dart';
import 'features/gallery/character_gallery_screen.dart';
import 'features/intro/cinematic_intro_screen.dart';
import 'features/onboarding/onboarding_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AuthService.instance.initializeSafely();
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

  @override
  void initState() {
    super.initState();
    _check();
  }

  Future<void> _check() async {
    bool done = false;
    try {
      final prefs = await FameDatabase.instance.getUserProfile(AuthService.instance.requireCurrentUid());
      done = prefs.onboardingCompleted;
    } on Object catch (_) {
      done = false;
    }
    if (!mounted) return;
    setState(() {
      _completed = done;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(
        backgroundColor: FameTheme.bg,
        body: Center(child: CircularProgressIndicator()),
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

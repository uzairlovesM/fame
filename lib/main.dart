import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/config/app_config.dart';
import 'core/theme/fame_theme.dart';
import 'features/gallery/character_gallery_screen.dart';
import 'features/intro/cinematic_intro_screen.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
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
          : const CharacterGalleryScreen(),
    );
  }
}

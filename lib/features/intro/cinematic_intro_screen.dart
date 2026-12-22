import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme/fame_theme.dart';

/// 4-Act single-controller movie-opening intro (< 1.8s) powered by
/// shaders/fame_aura.frag with Tap-to-Skip, graceful fallback, and
/// reduced-motion accessibility support.
class CinematicIntroScreen extends StatefulWidget {
  const CinematicIntroScreen({
    super.key,
    required this.onFinished,
  });

  final VoidCallback onFinished;

  @override
  State<CinematicIntroScreen> createState() => _CinematicIntroScreenState();
}

class _CinematicIntroScreenState extends State<CinematicIntroScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _scale;
  late final Animation<double> _fade;
  late final Animation<double> _titleFade;
  ui.FragmentProgram? _program;
  bool _started = false;
  bool _completed = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1650),
    );
    _scale = Tween<double>(begin: 1.18, end: 1.0).animate(
      CurvedAnimation(
        parent: _controller,
        curve: const Interval(0.10, 0.58, curve: Curves.easeOutQuart),
      ),
    );
    _fade = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(
        parent: _controller,
        curve: const Interval(0.0, 0.35, curve: Curves.easeOut),
      ),
    );
    _titleFade = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(
        parent: _controller,
        curve: const Interval(0.55, 0.90, curve: Curves.easeOutCubic),
      ),
    );

    _controller.addStatusListener((status) {
      if (status == AnimationStatus.completed) {
        HapticFeedback.lightImpact();
        _finish();
      }
    });
    _loadShader();
  }

  Future<void> _loadShader() async {
    try {
      final loaded = await ui.FragmentProgram.fromAsset('shaders/fame_aura.frag');
      if (!mounted) return;
      setState(() => _program = loaded);
    } on Object catch (_) {
      // Fallback gradient renders smoothly when shader compilation is unavailable.
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (MediaQuery.disableAnimationsOf(context)) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _finish());
    } else {
      _controller.forward();
    }
  }

  void _finish() {
    if (_completed || !mounted) return;
    _completed = true;
    _controller.stop();
    widget.onFinished();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final program = _program;
    return GestureDetector(
      onTap: _finish,
      child: Scaffold(
        backgroundColor: FameTheme.bg,
        body: Stack(
          fit: StackFit.expand,
          children: [
            if (program != null)
              RepaintBoundary(
                child: CustomPaint(
                  painter: _FameAuraPainter(
                    program: program,
                    animation: _controller,
                  ),
                ),
              )
            else
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    radius: 1.15,
                    colors: [
                      Color(0x448B6CFF),
                      Color(0x184CD4E8),
                      FameTheme.bg,
                    ],
                  ),
                ),
              ),
            Center(
              child: AnimatedBuilder(
                animation: _controller,
                builder: (_, child) => Opacity(
                  opacity: _fade.value,
                  child: Transform.scale(
                    scale: _scale.value,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        child!,
                        const SizedBox(height: 20),
                        Opacity(
                          opacity: _titleFade.value,
                          child: const Column(
                            children: [
                              Text(
                                'FAME',
                                style: TextStyle(
                                  color: FameTheme.ink,
                                  fontSize: 32,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 6.0,
                                ),
                              ),
                              SizedBox(height: 6),
                              Text(
                                'Real Voices · Gemini 4 Live · Tap to skip',
                                style: TextStyle(
                                  color: FameTheme.muted,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(48),
                  child: Image.asset(
                    'assets/icon/app_icon.jpg',
                    width: 152,
                    height: 152,
                    cacheWidth: 304,
                    cacheHeight: 304,
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => const Icon(
                      Icons.graphic_eq_rounded,
                      color: FameTheme.accentCyan,
                      size: 84,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FameAuraPainter extends CustomPainter {
  _FameAuraPainter({
    required this.program,
    required this.animation,
  }) : super(repaint: animation);

  final ui.FragmentProgram program;
  final Animation<double> animation;

  @override
  void paint(Canvas canvas, Size size) {
    final shader = program.fragmentShader();
    // uSize (vec2)
    shader.setFloat(0, size.width);
    shader.setFloat(1, size.height);
    // uTime (float)
    shader.setFloat(2, animation.value * 2.2);
    // uBase (#0C0D14)
    shader.setFloat(3, 12 / 255.0);
    shader.setFloat(4, 13 / 255.0);
    shader.setFloat(5, 20 / 255.0);
    // uAccentA (#8B6CFF)
    shader.setFloat(6, 139 / 255.0);
    shader.setFloat(7, 108 / 255.0);
    shader.setFloat(8, 255 / 255.0);
    // uAccentB (#4CD4E8)
    shader.setFloat(9, 76 / 255.0);
    shader.setFloat(10, 212 / 255.0);
    shader.setFloat(11, 232 / 255.0);

    canvas.drawRect(
      Offset.zero & size,
      Paint()..shader = shader,
    );
  }

  @override
  bool shouldRepaint(covariant _FameAuraPainter oldDelegate) =>
      oldDelegate.program != program;
}

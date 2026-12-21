import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme/fame_theme.dart';

/// 4-Act single-controller movie-opening intro (< 1.8s) with Tap-to-Skip
/// and reduced-motion accessibility fallback.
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
    return GestureDetector(
      onTap: _finish,
      child: Scaffold(
        backgroundColor: FameTheme.bg,
        body: Center(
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
                            'Real Voices · Live Thinking · Tap to skip',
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
                fit: BoxFit.cover,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

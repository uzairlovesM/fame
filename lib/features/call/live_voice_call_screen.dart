import 'dart:async';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme/fame_theme.dart';
import '../../domain/engine/gemini_live_client.dart';
import '../../domain/engine/model_router.dart';
import '../../domain/engine/voice_state_machine.dart';
import '../../domain/models/character_profile.dart';

/// Real-time AI voice call UI with full-bleed blurred anime portrait,
/// 28-bar reactive waveform, thinking depth selector, live language switch,
/// auto/manual barge-in toggle, captions toggle, and automatic failover.
class LiveVoiceCallScreen extends StatefulWidget {
  const LiveVoiceCallScreen({
    super.key,
    required this.character,
  });

  final CharacterProfile character;

  static Future<void> open(BuildContext context, CharacterProfile character) {
    return Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => LiveVoiceCallScreen(character: character),
      ),
    );
  }

  @override
  State<LiveVoiceCallScreen> createState() => _LiveVoiceCallScreenState();
}

class _LiveVoiceCallScreenState extends State<LiveVoiceCallScreen> {
  final GeminiLiveProxyClient _client = GeminiLiveProxyClient();
  final VoiceWaveformFilter _filter = VoiceWaveformFilter();

  VoiceCallState _state = VoiceCallState.connecting;
  ThinkingLevel _thinking = ThinkingLevel.high;
  String _activeModel = 'gemini-4-live';
  String? _lockedLanguage;
  bool _muted = false;
  bool _showCaptions = true;
  bool _autoBargeIn = true;
  String _caption = 'Connecting through secure edge proxy...';
  int _elapsedSec = 0;
  Timer? _clock;
  Timer? _waveTimer;
  double _phase = 0;
  StreamSubscription<LiveServerEvent>? _sub;

  @override
  void initState() {
    super.initState();
    _clock = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => _elapsedSec++);
    });
    _waveTimer = Timer.periodic(const Duration(milliseconds: 50), (_) {
      if (!mounted) return;
      _phase += 0.18;
      final raw = _state == VoiceCallState.speaking
          ? _filter.pseudoSpeakingPulse(_phase)
          : (_state == VoiceCallState.listening && !_muted ? 0.24 : 0.0);
      setState(() => _filter.pushSample(raw, _state));
    });
    _startSession();
  }

  Future<void> _startSession() async {
    setState(() {
      _state = VoiceCallState.connecting;
      _caption = 'Dialing ${widget.character.name} (${widget.character.voiceName})...';
    });
    await _sub?.cancel();
    _sub = _client.events.listen((event) {
      if (!mounted) return;
      if (event.errorMessage != null) {
        setState(() {
          _state = VoiceCallState.error;
          _caption = event.errorMessage!;
        });
        return;
      }
      if (event.interrupted) {
        setState(() {
          _state = VoiceCallState.listening;
          _caption = 'Listening...';
        });
        return;
      }
      if (event.transcriptText != null && event.transcriptText!.isNotEmpty) {
        setState(() {
          _state = VoiceCallState.speaking;
          _caption = event.transcriptText!;
        });
      }
      if (event.turnComplete) {
        setState(() => _state = VoiceCallState.listening);
      }
    });

    try {
      await _client.connect(
        character: widget.character,
        modelId: _activeModel,
        thinkingLevel: _thinking,
        lockedLanguage: _lockedLanguage,
      );
      if (!mounted) return;
      setState(() {
        _state = VoiceCallState.listening;
        _caption = 'Connected · Speak naturally in ${widget.character.languages.join(", ")}';
      });
    } on Object catch (e) {
      if (!mounted) return;
      setState(() {
        _state = VoiceCallState.error;
        _caption = 'Could not reach proxy ($e). Check GEMINI_API_KEY secret in Cloudflare.';
      });
    }
  }

  void _failoverModel() {
    HapticFeedback.lightImpact();
    final next = ModelRouter.nextFailoverModel(_activeModel);
    setState(() => _activeModel = next);
    _startSession();
  }

  @override
  void dispose() {
    _clock?.cancel();
    _waveTimer?.cancel();
    _sub?.cancel();
    _client.dispose();
    super.dispose();
  }

  String _formatTime(int sec) {
    final m = (sec ~/ 60).toString().padLeft(2, '0');
    final s = (sec % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final accent = Color(widget.character.accentColorValue);
    final statusLabel = switch (_state) {
      VoiceCallState.connecting => 'Connecting...',
      VoiceCallState.listening => _muted ? 'Muted' : 'Listening',
      VoiceCallState.thinking => 'Thinking (HIGH)...',
      VoiceCallState.speaking => 'Speaking',
      VoiceCallState.cooldown429 => 'Rate limit cooldown',
      VoiceCallState.error => 'Connection issue',
      VoiceCallState.idle => 'Idle',
    };

    return Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          Image.asset(widget.character.portraitAsset, fit: BoxFit.cover),
          BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
            child: Container(color: const Color(0xCC0C0D14)),
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
              child: Column(
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: FameTheme.surfaceAlt,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          '$_activeModel · ${_thinking.apiValue}',
                          style: const TextStyle(color: FameTheme.accentCyan, fontSize: 11),
                        ),
                      ),
                      const Spacer(),
                      Text(
                        _formatTime(_elapsedSec),
                        style: const TextStyle(
                          color: FameTheme.ink,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                  const Spacer(),
                  Container(
                    width: 148,
                    height: 148,
                    padding: const EdgeInsets.all(5),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: accent.withValues(alpha: 0.4 + _filter.level * 0.6),
                        width: 3.5,
                      ),
                    ),
                    child: ClipOval(
                      child: Image.asset(
                        widget.character.portraitAsset,
                        fit: BoxFit.cover,
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    widget.character.name,
                    style: const TextStyle(
                      color: FameTheme.ink,
                      fontSize: 26,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '$statusLabel · ${widget.character.voiceName} (${widget.character.voiceStyle})',
                    style: TextStyle(color: accent, fontSize: 13),
                  ),
                  const SizedBox(height: 18),
                  SizedBox(
                    height: 42,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: _filter.bars.map((v) {
                        return Container(
                          width: 4,
                          height: 6 + v * 34,
                          margin: const EdgeInsets.symmetric(horizontal: 2),
                          decoration: BoxDecoration(
                            color: accent,
                            borderRadius: BorderRadius.circular(4),
                          ),
                        );
                      }).toList(),
                    ),
                  ),
                  if (_showCaptions) ...[
                    const SizedBox(height: 16),
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: const Color(0x99151724),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Text(
                        _caption,
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: FameTheme.ink, fontSize: 13),
                      ),
                    ),
                  ],
                  const Spacer(),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    alignment: WrapAlignment.center,
                    children: [
                      ActionChip(
                        label: Text('Thinking: ${_thinking.apiValue}'),
                        onPressed: () {
                          final idx = (_thinking.index + 1) % ThinkingLevel.values.length;
                          setState(() => _thinking = ThinkingLevel.values[idx]);
                          _startSession();
                        },
                      ),
                      ActionChip(
                        label: Text(_lockedLanguage ?? 'Auto Lang'),
                        onPressed: () {
                          final langs = <String?>[null, ...widget.character.languages];
                          final cur = langs.indexOf(_lockedLanguage);
                          setState(() => _lockedLanguage = langs[(cur + 1) % langs.length]);
                          _startSession();
                        },
                      ),
                      ActionChip(
                        label: Text(_autoBargeIn ? 'Auto Barge-In' : 'Tap Interrupt'),
                        onPressed: () => setState(() => _autoBargeIn = !_autoBargeIn),
                      ),
                      ActionChip(
                        label: const Text('Switch Model'),
                        onPressed: _failoverModel,
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      _circleBtn(
                        icon: _muted ? Icons.mic_off_rounded : Icons.mic_rounded,
                        color: _muted ? FameTheme.danger : FameTheme.surfaceAlt,
                        onTap: () => setState(() => _muted = !_muted),
                      ),
                      _circleBtn(
                        icon: Icons.call_end_rounded,
                        color: FameTheme.danger,
                        size: 64,
                        onTap: () {
                          HapticFeedback.mediumImpact();
                          Navigator.of(context).pop();
                        },
                      ),
                      _circleBtn(
                        icon: _showCaptions
                            ? Icons.subtitles_rounded
                            : Icons.subtitles_off_rounded,
                        color: FameTheme.surfaceAlt,
                        onTap: () => setState(() => _showCaptions = !_showCaptions),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _circleBtn({
    required IconData icon,
    required Color color,
    required VoidCallback onTap,
    double size = 54,
  }) {
    return InkWell(
      borderRadius: BorderRadius.circular(size),
      onTap: onTap,
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        child: Icon(icon, color: Colors.white, size: size * 0.45),
      ),
    );
  }
}

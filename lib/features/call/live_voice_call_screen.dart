import 'dart:async';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_pcm_sound/flutter_pcm_sound.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:record/record.dart';

import '../../core/auth/auth_service.dart';
import '../../core/config/app_config.dart';
import '../../core/persistence/fame_database.dart';
import '../../core/theme/fame_theme.dart';
import '../../domain/engine/gemini_live_client.dart';
import '../../domain/engine/model_router.dart';
import '../../domain/engine/voice_state_machine.dart';
import '../../domain/models/character_profile.dart';

/// Real-time AI voice call UI wired to GeminiLiveProxyClient, AudioRecorder
/// (16 kHz PCM capture), FlutterPcmSound (24 kHz PCM playback), FameDatabase
/// (memories, bonds, user onboarding profile), AuthService JWT, and BYOK key.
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
  static const String _byokStorageKey = 'optional_byok_gemini_key';

  final GeminiLiveProxyClient _client = GeminiLiveProxyClient();
  final AudioRecorder _recorder = AudioRecorder();
  final FlutterSecureStorage _storage = const FlutterSecureStorage();
  final VoiceWaveformFilter _filter = VoiceWaveformFilter();

  VoiceCallState _state = VoiceCallState.connecting;
  ThinkingLevel _thinking = ThinkingLevel.high;
  String _activeModel = 'gemini-4-live';
  String? _lockedLanguage;
  bool _muted = false;
  bool _showCaptions = true;
  bool _autoBargeIn = true;
  bool _usingByokDirect = false;
  bool _pcmOutputReady = false;
  String _caption = 'Connecting through secure edge proxy...';
  String _lastTranscriptSnippet = '';
  int _elapsedSec = 0;
  int _receivedPcmBytes = 0;
  bool _savedCallRecord = false;
  bool _disposed = false;

  Timer? _clock;
  Timer? _waveTimer;
  double _phase = 0;
  StreamSubscription<LiveServerEvent>? _sub;
  StreamSubscription<Uint8List>? _micSub;

  @override
  void initState() {
    super.initState();
    _clock = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      final active = _state == VoiceCallState.listening ||
          _state == VoiceCallState.thinking ||
          _state == VoiceCallState.speaking;
      if (active) {
        setState(() => _elapsedSec++);
      }
    });
    _waveTimer = Timer.periodic(const Duration(milliseconds: 50), (_) {
      if (!mounted) return;
      _phase += 0.18;
      final raw = _state == VoiceCallState.speaking
          ? _filter.pseudoSpeakingPulse(_phase)
          : (_state == VoiceCallState.listening && !_muted ? 0.24 : 0.0);
      setState(() => _filter.pushSample(raw, _state));
    });
    _startSession(resetResumption: true);
  }

  Future<void> _initPcmOutput() async {
    if (_pcmOutputReady || _disposed) return;
    try {
      await FlutterPcmSound.setup(
        sampleRate: AppConfig.outputSampleRateHz,
        channelCount: 1,
      );
      _pcmOutputReady = true;
    } on Object catch (_) {
      _pcmOutputReady = false;
    }
  }

  bool _isTinyZeroChunk(Uint8List bytes) {
    if (bytes.length > 4) return false;
    for (final b in bytes) {
      if (b != 0) return false;
    }
    return true;
  }

  Future<void> _feedPcmOutput(Uint8List bytes) async {
    if (!_pcmOutputReady || _disposed || bytes.length < 2 || _isTinyZeroChunk(bytes)) {
      return;
    }
    try {
      final evenLen = bytes.length & ~1;
      final view = ByteData.sublistView(bytes, 0, evenLen);
      await FlutterPcmSound.feed(PcmArrayInt16(bytes: view));
    } on Object catch (_) {}
  }

  Future<void> _resetPcmOutput() async {
    if (!_pcmOutputReady) return;
    try {
      await FlutterPcmSound.release();
    } on Object catch (_) {}
    _pcmOutputReady = false;
    if (!_disposed) {
      await _initPcmOutput();
    }
  }

  Future<void> _stopMicCapture() async {
    await _micSub?.cancel();
    _micSub = null;
    try {
      if (!_disposed && await _recorder.isRecording()) {
        await _recorder.stop();
      }
    } on Object catch (_) {}
  }

  Future<void> _startMicCapture() async {
    await _stopMicCapture();
    if (_disposed) return;
    try {
      final granted = await _recorder.hasPermission();
      if (!granted) {
        if (!mounted) return;
        setState(() {
          _caption = 'Microphone permission denied. Grant mic access in app settings.';
        });
        return;
      }
      final stream = await _recorder.startStream(
        const RecordConfig(
          encoder: AudioEncoder.pcm16bits,
          sampleRate: AppConfig.micSampleRateHz,
          numChannels: 1,
        ),
      );
      _micSub = stream.listen(
        (chunk) {
          if (_muted || !_client.isReadyForAudio) return;
          _client.sendPcm16kAudio(chunk);
        },
        onError: (Object error) {
          if (!mounted) return;
          setState(() {
            _caption = 'Microphone error: ${GeminiLiveProxyClient.sanitizeErrorMessage(error)}';
          });
        },
      );
    } on Object catch (e) {
      if (!mounted) return;
      setState(() {
        _caption = 'Could not start microphone (${GeminiLiveProxyClient.sanitizeErrorMessage(e)}).';
      });
    }
  }

  Future<void> _startSession({bool resetResumption = false}) async {
    await _stopMicCapture();
    if (!mounted) return;
    setState(() {
      _state = VoiceCallState.connecting;
      _caption = 'Dialing ${widget.character.name} (${widget.character.voiceName})...';
    });

    await _sub?.cancel();
    _sub = _client.events.listen((event) {
      if (!mounted) return;
      if (event.errorMessage != null) {
        _stopMicCapture();
        setState(() {
          _state = VoiceCallState.error;
          _caption = GeminiLiveProxyClient.sanitizeErrorMessage(event.errorMessage!);
        });
        return;
      }
      if (event.setupComplete) {
        setState(() {
          _state = VoiceCallState.listening;
          _caption =
              'Connected · Speak naturally in ${widget.character.languages.join(", ")}';
        });
        _initPcmOutput();
        _startMicCapture();
        return;
      }
      if (event.goAwayTimeLeft != null) {
        setState(() {
          _caption = 'Session renewing soon (${event.goAwayTimeLeft} left)...';
        });
      }
      if (event.audioPcm24k != null && event.audioPcm24k!.isNotEmpty) {
        _receivedPcmBytes += event.audioPcm24k!.length;
        _feedPcmOutput(event.audioPcm24k!);
        if (_state != VoiceCallState.speaking) {
          setState(() => _state = VoiceCallState.speaking);
        }
      }
      if (event.interrupted) {
        _resetPcmOutput();
        setState(() {
          _state = VoiceCallState.listening;
          _caption = 'Listening...';
        });
        return;
      }
      if (event.inputTranscription != null &&
          event.inputTranscription!.trim().isNotEmpty) {
        _lastTranscriptSnippet = event.inputTranscription!.trim();
      }
      if (event.transcriptText != null && event.transcriptText!.isNotEmpty) {
        _lastTranscriptSnippet = event.transcriptText!.trim();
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
      String? byokKey;
      try {
        byokKey = await _storage.read(key: _byokStorageKey);
      } on Object catch (_) {}
      final isByok = byokKey != null && byokKey.trim().isNotEmpty;

      final firebaseIdToken =
          isByok ? null : await AuthService.instance.getIdToken();

      List<String> recentMemories = const <String>[];
      UserProfilePrefs profile = const UserProfilePrefs();
      try {
        recentMemories =
            await FameDatabase.instance.recentMemoriesFor(widget.character.id);
        profile = await FameDatabase.instance.getUserProfile();
      } on Object catch (_) {}

      final effectiveLanguage = _lockedLanguage ??
          (profile.preferredLanguage.trim().isNotEmpty
              ? profile.preferredLanguage
              : null);

      await _client.connect(
        character: widget.character,
        modelId: _activeModel,
        thinkingLevel: _thinking,
        lockedLanguage: effectiveLanguage,
        callerName: profile.displayName,
        callVibe: profile.callVibe,
        recentMemories: recentMemories,
        firebaseIdToken: firebaseIdToken,
        directByokApiKey: byokKey,
        resetResumption: resetResumption,
      );
      if (!mounted) return;
      setState(() {
        _usingByokDirect = isByok;
        _caption = 'Waiting for Live session setup confirmation...';
      });
    } on Object catch (e) {
      if (!mounted) return;
      setState(() {
        _state = VoiceCallState.error;
        _caption =
            'Could not connect (${GeminiLiveProxyClient.sanitizeErrorMessage(e)}).';
      });
    }
  }

  Future<void> _persistCallSummaryIfNeeded() async {
    if (_savedCallRecord || _elapsedSec < 5) return;
    _savedCallRecord = true;
    final summary = _lastTranscriptSnippet.isNotEmpty
        ? _lastTranscriptSnippet.length > 180
            ? _lastTranscriptSnippet.substring(0, 180)
            : _lastTranscriptSnippet
        : 'Voice call with ${widget.character.name} (${_formatTime(_elapsedSec)})';
    final bondDelta = (_elapsedSec ~/ 60 + 1).clamp(1, 5);
    try {
      await FameDatabase.instance.insertCall(
        CallHistoryRecord(
          characterId: widget.character.id,
          modelId: _activeModel,
          summary: summary,
          durationSec: _elapsedSec,
          createdAtMs: DateTime.now().millisecondsSinceEpoch,
        ),
      );
      await FameDatabase.instance.updateBond(widget.character.id, bondDelta);
    } on Object catch (_) {}
  }

  void _failoverModel() {
    HapticFeedback.lightImpact();
    final next = ModelRouter.nextFailoverModel(_activeModel);
    setState(() => _activeModel = next);
    _startSession(resetResumption: true);
  }

  @override
  void dispose() {
    _disposed = true;
    _clock?.cancel();
    _waveTimer?.cancel();
    _sub?.cancel();
    final micSub = _micSub;
    _micSub = null;
    micSub?.cancel();
    _recorder.stop().catchError((Object _) => null).whenComplete(() {
      _recorder.dispose();
    });
    if (_pcmOutputReady) {
      _pcmOutputReady = false;
      FlutterPcmSound.release().catchError((Object _) {});
    }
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
      VoiceCallState.thinking => 'Thinking (${_thinking.apiValue})...',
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
                          '$_activeModel · ${_thinking.apiValue} · ${_usingByokDirect ? 'BYOK' : 'Proxy'}',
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
                  if (_receivedPcmBytes > 0) ...[
                    const SizedBox(height: 4),
                    Text(
                      'Audio stream: ${(_receivedPcmBytes / 1024).toStringAsFixed(1)} KB PCM received',
                      style: const TextStyle(color: FameTheme.muted, fontSize: 10),
                    ),
                  ],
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
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 136),
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: const Color(0x99151724),
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: SingleChildScrollView(
                          child: Text(
                            _caption,
                            textAlign: TextAlign.center,
                            style: const TextStyle(color: FameTheme.ink, fontSize: 13),
                          ),
                        ),
                      ),
                    ),
                  ],
                  if (_state == VoiceCallState.error) ...[
                    const SizedBox(height: 10),
                    FilledButton.icon(
                      onPressed: () => _startSession(resetResumption: true),
                      icon: const Icon(Icons.refresh_rounded, size: 18),
                      label: const Text('Retry Call'),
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
                          _startSession(resetResumption: true);
                        },
                      ),
                      ActionChip(
                        label: Text(_lockedLanguage ?? 'Auto Lang'),
                        onPressed: () {
                          final langs = <String?>[null, ...widget.character.languages];
                          final cur = langs.indexOf(_lockedLanguage);
                          setState(() => _lockedLanguage = langs[(cur + 1) % langs.length]);
                          _startSession(resetResumption: true);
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
                        onTap: () async {
                          HapticFeedback.mediumImpact();
                          await _persistCallSummaryIfNeeded();
                          if (context.mounted) {
                            Navigator.of(context).pop();
                          }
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

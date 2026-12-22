import 'dart:async';
import 'dart:convert';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_pcm_sound/flutter_pcm_sound.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:record/record.dart';

import '../../core/auth/auth_service.dart';
import '../../core/config/app_config.dart';
import '../../core/persistence/fame_database.dart';
import '../../core/theme/fame_theme.dart';
import '../../domain/engine/gemini_live_client.dart';
import '../../domain/engine/model_router.dart';
import '../../domain/engine/voice_state_machine.dart';
import '../../domain/models/character_profile.dart';
import '../settings/privacy_policy_screen.dart';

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
  ThinkingLevel _thinking = ThinkingLevel.low;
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
  bool _dropAudio = false;
  bool _ending = false;
  int _serverRetryCount = 0;
  Timer? _serverRetryTimer;
  DateTime _playUntil = DateTime.fromMillisecondsSinceEpoch(0);
  String _transcript = '';
  static const int _maxTranscriptChars = 12000;
  String _lastSpeaker = '';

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
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _startSession(resetResumption: true);
    });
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
          echoCancel: true,
          noiseSuppress: true,
          autoGain: true,
        ),
      );
      _micSub = stream.listen(
        (chunk) {
          if (_muted || !_client.isReadyForAudio) return;
          if (!_autoBargeIn && DateTime.now().isBefore(_playUntil)) return;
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

  Future<bool> _ensurePrivacyConsent() async {
    final uid = AuthService.instance.requireCurrentUid();
    final current = await FameDatabase.instance.getUserProfile(uid);
    if (current.hasCurrentPrivacyConsent(UserProfilePrefs.currentPrivacyPolicyVersion)) {
      return true;
    }
    var checked = false;
    final accepted = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Privacy consent required'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Fame uses your microphone only during an active voice call. Audio, prompts and transcripts are sent to Google Gemini for processing. Call summaries and character bonds are stored locally on this device.'),
              TextButton(
                onPressed: () => Navigator.of(dialogContext).push(
                  MaterialPageRoute<void>(builder: (_) => const PrivacyPolicyScreen()),
                ),
                child: const Text('Read full Privacy Policy'),
              ),
              const SizedBox(height: 12),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: checked,
                onChanged: (value) => setDialogState(() => checked = value ?? false),
                title: const Text('I have read and agree to the Fame Privacy Policy.'),
                controlAffinity: ListTileControlAffinity.leading,
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(dialogContext).pop(false), child: const Text('Not now')),
            FilledButton(onPressed: checked ? () => Navigator.of(dialogContext).pop(true) : null, child: const Text('Accept and continue')),
          ],
        ),
      ),
    );
    if (accepted != true) return false;
    await FameDatabase.instance.saveUserProfile(
      uid,
      current.copyWith(
        privacyAccepted: true,
        privacyPolicyVersion: UserProfilePrefs.currentPrivacyPolicyVersion,
        privacyAcceptedAtMs: DateTime.now().millisecondsSinceEpoch,
      ),
    );
    return true;
  }

  Future<void> _startSession({bool resetResumption = false}) async {
    _serverRetryTimer?.cancel();
    _serverRetryTimer = null;
    bool consentGranted;
    try {
      consentGranted = await _ensurePrivacyConsent();
    } on Object catch (error) {
      if (mounted) {
        setState(() {
          _state = VoiceCallState.error;
          _caption = 'Cannot verify privacy consent or account: ${GeminiLiveProxyClient.sanitizeErrorMessage(error)}';
        });
      }
      return;
    }
    if (!consentGranted) {
      if (mounted) Navigator.of(context).maybePop();
      return;
    }
    await _stopMicCapture();
    if (!mounted) return;
    setState(() {
      _state = VoiceCallState.connecting;
      _caption = 'Dialing ${widget.character.name} (${widget.character.voiceName})...';
    });

    _dropAudio = false;
    _playUntil = DateTime.now();
    await _sub?.cancel();
    _sub = _client.events.listen((event) {
      if (!mounted) return;
      if (event.errorMessage != null) {
        _stopMicCapture();
        final safeMessage = GeminiLiveProxyClient.sanitizeErrorMessage(event.errorMessage!);
        if (safeMessage.contains('429') && _serverRetryCount < 2 && !_ending) {
          final retry = ++_serverRetryCount;
          setState(() {
            _state = VoiceCallState.cooldown429;
            _caption = 'Rate limited. Retrying safely (${retry}/2)...';
          });
          unawaited(_client.disconnect());
          _serverRetryTimer = Timer(
            Duration(milliseconds: 600 * (1 << (retry - 1))),
            () {
              if (mounted && !_ending) {
                unawaited(_startSession(resetResumption: true));
              }
            },
          );
          return;
        }
        setState(() {
          _state = VoiceCallState.error;
          _caption = safeMessage;
        });
        return;
      }
      if (event.setupComplete) {
        _serverRetryCount = 0;
        setState(() {
          _state = VoiceCallState.listening;
          _caption =
              'Connected · Speak naturally in ${widget.character.languages.join(", ")}';
        });
        _initPcmOutput().then((_) {
          if (_disposed) return;
          _client.sendTextUtterance(
            '(The call just connected. Greet the caller first, briefly.)',
          );
        });
        _startMicCapture();
        return;
      }
      if (event.goAwayTimeLeft != null) {
        setState(() {
          _caption = 'Session ending soon (${event.goAwayTimeLeft} left). Reconnect may be required.';
        });
      }
      _addTranscript('Caller', event.inputTranscription);
      _addTranscript(widget.character.name, event.outputTranscription);
      if (event.turnComplete) _dropAudio = false;
      if (!_dropAudio &&
          event.audioPcm24k != null &&
          event.audioPcm24k!.isNotEmpty) {
        final now = DateTime.now();
        final base = _playUntil.isAfter(now) ? _playUntil : now;
        _playUntil = base.add(
          Duration(microseconds: event.audioPcm24k!.length * 1000000 ~/ 48000),
        );
        _receivedPcmBytes += event.audioPcm24k!.length;
        _feedPcmOutput(event.audioPcm24k!);
        if (_state != VoiceCallState.speaking) {
          setState(() => _state = VoiceCallState.speaking);
        }
      }
      if (event.interrupted) {
        _playUntil = DateTime.now();
        _dropAudio = false;
        _resetPcmOutput();
        setState(() {
          _state = VoiceCallState.listening;
          _caption = 'Listening...';
        });
        return;
      }
      if (event.inputTranscription != null &&
          event.inputTranscription!.trim().isNotEmpty) {
        final value = event.inputTranscription!.trim();
        _lastTranscriptSnippet = value.length > 1200 ? value.substring(value.length - 1200) : value;
      }
      if (!_dropAudio &&
          event.transcriptText != null &&
          event.transcriptText!.isNotEmpty) {
        final value = event.transcriptText!.trim();
        _lastTranscriptSnippet = value.length > 1200 ? value.substring(value.length - 1200) : value;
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
            await FameDatabase.instance.recentMemoriesFor(
              AuthService.instance.requireCurrentUid(),
              widget.character.id,
            );
        profile = await FameDatabase.instance.getUserProfile(AuthService.instance.requireCurrentUid());
      } on Object catch (_) {}

      final effectiveLanguage = _lockedLanguage;

      var token = firebaseIdToken;
      for (var attempt = 0; attempt < 3; attempt++) {
        try {
          await _client.connect(
            character: widget.character,
            modelId: _activeModel,
            thinkingLevel: _thinking,
            lockedLanguage: effectiveLanguage,
            callerName: profile.displayName,
            callVibe: profile.callVibe,
            recentMemories: recentMemories,
            firebaseIdToken: token,
            directByokApiKey: byokKey,
            resetResumption: resetResumption,
          );
          break;
        } on Object catch (error) {
          final message = error.toString().toLowerCase();
          final retryable = message.contains('429') ||
              message.contains('401') ||
              message.contains('timed out') ||
              message.contains('timeout') ||
              message.contains('socketexception') ||
              message.contains('connection reset') ||
              message.contains('connection refused');
          if (!retryable || attempt == 2) rethrow;
          if (attempt == 0 && !isByok && message.contains('401')) {
            token = await AuthService.instance.getIdToken(forceRefresh: true);
          }
          await Future<void>.delayed(Duration(milliseconds: 500 * (1 << attempt)));
        }
      }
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

  void _addTranscript(String speaker, String? text) {
    if (text == null || text.isEmpty) return;
    if (speaker != _lastSpeaker) {
      _transcript += '\n$speaker: ';
      _lastSpeaker = speaker;
    }
    _transcript += text;
    if (_transcript.length > _maxTranscriptChars) {
      final excess = _transcript.length - _maxTranscriptChars;
      final nextLine = _transcript.indexOf('\n', excess);
      _transcript = _transcript.substring(nextLine >= 0 ? nextLine + 1 : excess);
    }
  }

  void _tapInterrupt() {
    if (_state != VoiceCallState.speaking &&
        !DateTime.now().isBefore(_playUntil)) {
      return;
    }
    HapticFeedback.selectionClick();
    _dropAudio = _state == VoiceCallState.speaking;
    _playUntil = DateTime.now();
    _resetPcmOutput();
    setState(() {
      _state = VoiceCallState.listening;
      _caption = 'Listening...';
    });
  }

  Future<String?> _fetchSummary() async {
    var text = _transcript.trim();
    if (text.isEmpty || _usingByokDirect) return null;
    if (text.length > 3000) text = text.substring(text.length - 3000);
    try {
      final token = await AuthService.instance.getIdToken();
      final res = await http
          .post(
            Uri.parse(AppConfig.proxySummarizeUrl),
            headers: <String, String>{
              'Content-Type': 'application/json',
              'Authorization': 'Bearer $token',
            },
            body: jsonEncode(<String, String>{'transcript': text}),
          )
          .timeout(const Duration(seconds: 4));
      if (res.statusCode != 200) return null;
      final body = jsonDecode(utf8.decode(res.bodyBytes));
      return (body as Map<String, dynamic>)['summary'] as String?;
    } on Object catch (_) {
      return null;
    }
  }

  Future<void> _persistCallSummaryIfNeeded() async {
    if (_savedCallRecord || _elapsedSec < 5) return;
    _savedCallRecord = true;
    final fallback = _lastTranscriptSnippet.isNotEmpty
        ? _lastTranscriptSnippet.length > 180
            ? _lastTranscriptSnippet.substring(0, 180)
            : _lastTranscriptSnippet
        : 'Voice call with ${widget.character.name} (${_formatTime(_elapsedSec)})';
    final summary = await _fetchSummary() ?? fallback;
    final bondDelta = (_elapsedSec ~/ 60 + 1).clamp(1, 5);
    try {
      await FameDatabase.instance.insertCall(
        AuthService.instance.requireCurrentUid(),
        CallHistoryRecord(
          characterId: widget.character.id,
          modelId: _activeModel,
          summary: summary,
          durationSec: _elapsedSec,
          createdAtMs: DateTime.now().millisecondsSinceEpoch,
        ),
      );
      await FameDatabase.instance.updateBond(
        AuthService.instance.requireCurrentUid(),
        widget.character.id,
        bondDelta,
        initialScore: widget.character.relationshipBond,
      );
    } on Object catch (_) {}
  }

  void _failoverModel() {
    final next = ModelRouter.nextFailoverModel(_activeModel);
    if (next == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No other verified Live model is configured.')),
      );
      return;
    }
    HapticFeedback.lightImpact();
    setState(() => _activeModel = next);
    _startSession(resetResumption: true);
  }

  @override
  void dispose() {
    _disposed = true;
    _serverRetryTimer?.cancel();
    _serverRetryTimer = null;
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
          RepaintBoundary(
            child: ImageFiltered(
              imageFilter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
              child: Image.asset(
                widget.character.portraitAsset,
                fit: BoxFit.cover,
              ),
            ),
          ),
          const ColoredBox(color: Color(0xCC0C0D14)),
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
                  GestureDetector(
                    onTap: _tapInterrupt,
                    child: Container(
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
                        onPressed: ModelRouter.nextFailoverModel(_activeModel) == null
                            ? null
                            : _failoverModel,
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
                          if (_ending) return;
                          _ending = true;
                          _serverRetryTimer?.cancel();
                          _serverRetryTimer = null;
                          HapticFeedback.mediumImpact();
                          setState(() {
                            _caption = 'Ending call...';
                            _state = VoiceCallState.idle;
                          });
                          await _stopMicCapture();
                          await _sub?.cancel();
                          _sub = null;
                          try {
                            await _client.disconnect();
                          } on Object catch (_) {}
                          if (_pcmOutputReady) {
                            _pcmOutputReady = false;
                            try { await FlutterPcmSound.release(); } on Object catch (_) {}
                          }
                          if (mounted) setState(() => _caption = 'Saving call memory...');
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

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:web_socket_channel/io.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../../core/config/app_config.dart';
import '../models/character_profile.dart';
import 'human_prompt_builder.dart';
import 'model_router.dart';

enum LiveSessionPhase {
  idle,
  connecting,
  awaitingSetup,
  active,
  closing,
  closed,
  error,
}

class LiveServerEvent {
  const LiveServerEvent({
    this.audioPcm24k,
    this.transcriptText,
    this.inputTranscription,
    this.outputTranscription,
    this.setupComplete = false,
    this.interrupted = false,
    this.turnComplete = false,
    this.interactionStatus,
    this.goAwayTimeLeft,
    this.sessionResumptionHandle,
    this.sessionResumable,
    this.errorMessage,
  });

  final Uint8List? audioPcm24k;
  final String? transcriptText;
  final String? inputTranscription;
  final String? outputTranscription;
  final bool setupComplete;
  final bool interrupted;
  final bool turnComplete;
  final String? interactionStatus; // IN_PROGRESS | IDLE on thinking models
  final String? goAwayTimeLeft;
  final String? sessionResumptionHandle;
  final bool? sessionResumable;
  final String? errorMessage;
}

/// Real-time WebSocket client communicating through Fame's Cloudflare Worker
/// proxy so the developer's GEMINI_API_KEY never touches the client APK.
/// Sends Firebase ID tokens via Authorization Bearer header (never in URL).
class GeminiLiveProxyClient {
  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _subscription;
  LiveSessionPhase _phase = LiveSessionPhase.idle;
  String? _resumptionHandle;
  Timer? _setupTimer;

  final StreamController<LiveServerEvent> _events =
      StreamController<LiveServerEvent>.broadcast();

  Stream<LiveServerEvent> get events => _events.stream;
  LiveSessionPhase get phase => _phase;
  String? get resumptionHandle => _resumptionHandle;
  bool get isConnected => _channel != null;
  bool get isReadyForAudio => _phase == LiveSessionPhase.active;

  void clearResumptionHandle() {
    _resumptionHandle = null;
  }

  /// Strips JWTs, API keys, and sensitive query parameters before showing errors.
  static String sanitizeErrorMessage(Object error) {
    var msg = error.toString();
    msg = msg.replaceAll(
      RegExp(r'eyJ[A-Za-z0-9\-_]+\.[A-Za-z0-9\-_]+\.[A-Za-z0-9\-_]+'),
      '[REDACTED_TOKEN]',
    );
    msg = msg.replaceAll(
      RegExp(r'([?&](?:token|key)=)[^&\s\x27"]+'),
      r'$1[REDACTED]',
    );
    if (msg.length > 220) {
      msg = '${msg.substring(0, 220)}...';
    }
    return msg;
  }

  /// Maps user-facing language labels to BCP-47 speechConfig language codes.
  static String resolveLanguageCode(
    CharacterProfile character,
    String? lockedLanguage,
  ) {
    final raw = lockedLanguage?.trim().toLowerCase() ?? '';
    if (raw.isEmpty) return character.defaultLanguageCode;
    return switch (raw) {
      'urdu' || 'roman urdu' => 'ur-PK',
      'english' => character.defaultLanguageCode.startsWith('en-')
          ? character.defaultLanguageCode
          : 'en-US',
      'hindi' => 'hi-IN',
      'punjabi' => 'pa-PK',
      'arabic' => 'ar-SA',
      _ => character.defaultLanguageCode,
    };
  }

  /// Ensures `wss://` / `ws://` URIs always carry an explicit port (443/80)
  /// to avoid the Dart SDK `:0` port bug in `io.WebSocket.connect`.
  static Uri ensureExplicitPort(Uri uri) {
    if (uri.hasPort) return uri;
    final defaultPort = uri.scheme == 'wss' || uri.scheme == 'https' ? 443 : 80;
    return uri.replace(port: defaultPort);
  }

  /// Builds the WebSocket URI for proxy mode (default, token sent via header)
  /// or BYOK direct mode.
  static Uri buildWebSocketUri({
    required String modelId,
    String? directByokApiKey,
  }) {
    final trimmedByok = directByokApiKey?.trim() ?? '';
    if (trimmedByok.isNotEmpty) {
      return ensureExplicitPort(
        Uri(
          scheme: 'wss',
          host: 'generativelanguage.googleapis.com',
          port: 443,
          path:
              '/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent',
          queryParameters: <String, String>{'key': trimmedByok},
        ),
      );
    }
    final base = ensureExplicitPort(Uri.parse(AppConfig.proxyLiveWsUrl));
    final params = <String, String>{'model': modelId};
    return base.replace(port: 443, queryParameters: params);
  }

  /// Pure JSON parser exposed for deterministic unit testing of Live API fixtures.
  static LiveServerEvent? parseServerMessage(String raw) {
    try {
      final map = jsonDecode(raw) as Map<String, dynamic>;

      final topError = map['error'];
      if (topError is Map<String, dynamic>) {
        final code = topError['code'];
        final message = (topError['message'] as String?) ?? 'Unknown server error';
        return LiveServerEvent(
          errorMessage: sanitizeErrorMessage(
            code != null ? 'Server error ($code): $message' : message,
          ),
        );
      }

      if (map.containsKey('setupComplete')) {
        return const LiveServerEvent(setupComplete: true);
      }

      final goAway = map['goAway'];
      if (goAway is Map<String, dynamic>) {
        return LiveServerEvent(
          goAwayTimeLeft: goAway['timeLeft']?.toString() ?? 'unknown',
        );
      }

      final resumption = map['sessionResumptionUpdate'];
      if (resumption is Map<String, dynamic>) {
        return LiveServerEvent(
          sessionResumptionHandle: resumption['newHandle'] as String?,
          sessionResumable: resumption['resumable'] as bool?,
        );
      }

      final content = map['serverContent'] as Map<String, dynamic>?;
      if (content == null) return null;

      final interrupted = (content['interrupted'] as bool?) ?? false;
      final turnComplete = (content['turnComplete'] as bool?) ?? false;
      final interactionStatus = content['interactionStatus'] as String? ??
          content['interaction_status'] as String?;

      final inputTxMap = content['inputTranscription'] as Map<String, dynamic>?;
      final inputTx = inputTxMap?['text'] as String?;

      final outputTxMap = content['outputTranscription'] as Map<String, dynamic>?;
      final outputTx = outputTxMap?['text'] as String?;

      final modelTurn = content['modelTurn'] as Map<String, dynamic>?;
      final parts = (modelTurn?['parts'] as List<dynamic>?) ?? const <dynamic>[];

      final audioBuilder = BytesBuilder(copy: false);
      var hasAudio = false;
      String? transcript;
      for (final p in parts) {
        if (p is! Map<String, dynamic>) continue;
        final inline = p['inlineData'] as Map<String, dynamic>?;
        if (inline != null && inline['data'] is String) {
          audioBuilder.add(base64Decode(inline['data'] as String));
          hasAudio = true;
        }
        if (p['text'] is String) {
          transcript = (transcript ?? '') + (p['text'] as String);
        }
      }

      final effectiveTranscript =
          (outputTx != null && outputTx.isNotEmpty) ? outputTx : transcript;
      final audioBytes = hasAudio ? audioBuilder.takeBytes() : null;

      return LiveServerEvent(
        audioPcm24k: audioBytes,
        transcriptText: effectiveTranscript,
        inputTranscription: inputTx,
        outputTranscription: outputTx,
        interrupted: interrupted,
        turnComplete: turnComplete,
        interactionStatus: interactionStatus,
      );
    } on Object catch (e) {
      return LiveServerEvent(
        errorMessage: 'Malformed server frame: ${sanitizeErrorMessage(e)}',
      );
    }
  }

  Future<void> connect({
    required CharacterProfile character,
    String modelId = 'gemini-4-live',
    ThinkingLevel thinkingLevel = ThinkingLevel.minimal,
    String? lockedLanguage,
    String? callerName,
    String? callVibe,
    List<String> recentMemories = const <String>[],
    String? firebaseIdToken,
    String? directByokApiKey,
    String? resumeHandle,
    bool resetResumption = false,
    bool allowBargeIn = false,
    Duration handshakeTimeout = const Duration(seconds: 12),
  }) async {
    await disconnect();
    if (resetResumption) {
      _resumptionHandle = null;
    }
    _phase = LiveSessionPhase.connecting;

    final trimmedByok = directByokApiKey?.trim() ?? '';
    final isByok = trimmedByok.isNotEmpty;
    final trimmedToken = firebaseIdToken?.trim() ?? '';

    final wsUri = buildWebSocketUri(
      modelId: modelId,
      directByokApiKey: isByok ? trimmedByok : null,
    );

    final headers = <String, dynamic>{
      if (!isByok && trimmedToken.isNotEmpty)
        'Authorization': 'Bearer $trimmedToken',
    };

    final channel = IOWebSocketChannel.connect(
      wsUri,
      headers: headers.isEmpty ? null : headers,
      connectTimeout: handshakeTimeout,
    );
    try {
      await channel.ready.timeout(handshakeTimeout);
    } on Object {
      try {
        await channel.sink.close();
      } on Object catch (_) {}
      _phase = LiveSessionPhase.error;
      rethrow;
    }
    _channel = channel;

    final systemText = HumanPromptBuilder.buildForCharacter(
      character,
      lockedLanguage: lockedLanguage,
      callerName: callerName,
      callVibe: callVibe,
      recentMemories: recentMemories,
    );
    final activeResumeHandle =
        resetResumption ? null : (resumeHandle ?? _resumptionHandle);

    final setupPayload = <String, dynamic>{
      'setup': <String, dynamic>{
        'model': 'models/$modelId',
        'generationConfig': <String, dynamic>{
          'responseModalities': <String>['AUDIO'],
          'speechConfig': <String, dynamic>{
            'voiceConfig': <String, dynamic>{
              'prebuiltVoiceConfig': <String, dynamic>{
                'voiceName': character.voiceName,
              },
            },
          },
          if (modelId == 'gemini-4-live' || modelId == 'gemini-live-1')
            'thinkingConfig': <String, dynamic>{
              'thinkingLevel': thinkingLevel.apiValue,
            },
        },
        'systemInstruction': <String, dynamic>{
          'parts': <Map<String, String>>[
            <String, String>{'text': systemText},
          ],
        },
        'inputAudioTranscription': <String, dynamic>{},
        'outputAudioTranscription': <String, dynamic>{},
        'sessionResumption': <String, dynamic>{
          if (activeResumeHandle != null && activeResumeHandle.isNotEmpty)
            'handle': activeResumeHandle,
        },
        'realtimeInputConfig': <String, dynamic>{
          'activityHandling': allowBargeIn
              ? 'START_OF_ACTIVITY_INTERRUPTS'
              : 'NO_INTERRUPTION',
          'turnCoverage': 'TURN_INCLUDES_ONLY_ACTIVITY',
        },
        'contextWindowCompression': <String, dynamic>{
          'slidingWindow': <String, dynamic>{},
        },
      },
    };

    _phase = LiveSessionPhase.awaitingSetup;
    try {
      channel.sink.add(jsonEncode(setupPayload));
    } on Object {
      await disconnect();
      rethrow;
    }

    _subscription = channel.stream.listen(
      _handleMessage,
      onError: (Object error) {
        _phase = LiveSessionPhase.error;
        final failedChannel = _channel;
        _channel = null;
        failedChannel?.sink.close().catchError((Object _) {});
        if (!_events.isClosed) {
          final fallbackModel = ModelRouter.nextFailoverModel(modelId);
          final fallbackMessage = fallbackModel == null
              ? 'No verified fallback model is available.'
              : 'Try failover to $fallbackModel.';
          _events.add(
            LiveServerEvent(
              errorMessage:
                  'Connection error (${sanitizeErrorMessage(error)}). $fallbackMessage',
            ),
          );
        }
      },
      onDone: () {
        _setupTimer?.cancel();
        _channel = null;
        if (_phase != LiveSessionPhase.error) {
          _phase = LiveSessionPhase.closed;
          if (!_events.isClosed) {
            _events.add(
              LiveServerEvent(
                errorMessage: sanitizeErrorMessage(
                  'Session closed (${channel.closeCode ?? 'no code'}) '
                  '${channel.closeReason ?? ''}',
                ),
              ),
            );
          }
        }
      },
    );

    _setupTimer = Timer(const Duration(seconds: 15), () {
      if (_phase != LiveSessionPhase.awaitingSetup || _events.isClosed) return;
      _phase = LiveSessionPhase.error;
      final pendingChannel = _channel;
      _channel = null;
      pendingChannel?.sink.close().catchError((Object _) {});
      _events.add(
        const LiveServerEvent(
          errorMessage:
              'Setup timed out. The connection was closed; tap Retry or Switch Model.',
        ),
      );
    });
  }

  /// Streams 16 kHz PCM audio only after the server confirms `setupComplete`.
  void sendPcm16kAudio(Uint8List pcmBytes) {
    final ch = _channel;
    if (ch == null || !isReadyForAudio) return;
    ch.sink.add(jsonEncode(<String, dynamic>{
      'realtimeInput': <String, dynamic>{
        'audio': <String, String>{
          'mimeType': 'audio/pcm;rate=${AppConfig.micSampleRateHz}',
          'data': base64Encode(pcmBytes),
        },
      },
    }));
  }

  /// Flushes cached server-side VAD audio when mic pauses/mutes (>1s).
  void sendAudioStreamEnd() {
    final ch = _channel;
    if (ch == null || !isReadyForAudio) return;
    ch.sink.add(jsonEncode(const <String, dynamic>{
      'realtimeInput': <String, dynamic>{'audioStreamEnd': true},
    }));
  }

  /// Sends a text utterance only after the server confirms `setupComplete`.
  void sendTextUtterance(String text) {
    final ch = _channel;
    if (ch == null || !isReadyForAudio || text.trim().isEmpty) return;
    ch.sink.add(jsonEncode(<String, dynamic>{
      'realtimeInput': <String, String>{
        'text': text.trim(),
      },
    }));
  }

  void _handleMessage(dynamic raw) {
    final String text;
    if (raw is String) {
      text = raw;
    } else if (raw is List<int>) {
      text = utf8.decode(raw, allowMalformed: true);
    } else {
      return;
    }
    final event = parseServerMessage(text);
    if (event == null) return;

    if (event.setupComplete) {
      _setupTimer?.cancel();
      _phase = LiveSessionPhase.active;
    }
    if (event.sessionResumptionHandle != null) {
      _resumptionHandle = event.sessionResumptionHandle;
    }
    if (event.errorMessage != null) {
      _phase = LiveSessionPhase.error;
    }

    if (!_events.isClosed) {
      _events.add(event);
    }
  }

  Future<void> disconnect() async {
    _phase = LiveSessionPhase.closing;
    _setupTimer?.cancel();
    await _subscription?.cancel();
    _subscription = null;
    await _channel?.sink.close();
    _channel = null;
    _phase = LiveSessionPhase.closed;
  }

  Future<void> dispose() async {
    await disconnect();
    await _events.close();
  }
}

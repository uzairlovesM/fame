import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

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
  final String? goAwayTimeLeft;
  final String? sessionResumptionHandle;
  final bool? sessionResumable;
  final String? errorMessage;
}

/// Real-time WebSocket client communicating through Fame's Cloudflare Worker
/// proxy so the developer's GEMINI_API_KEY never touches the client APK.
/// Supports optional Firebase ID token auth and optional BYOK direct mode.
class GeminiLiveProxyClient {
  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _subscription;
  LiveSessionPhase _phase = LiveSessionPhase.idle;
  String? _resumptionHandle;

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

  /// Builds the WebSocket URI for either proxy mode (default) or BYOK direct mode.
  static Uri buildWebSocketUri({
    required String modelId,
    String? firebaseIdToken,
    String? directByokApiKey,
  }) {
    final trimmedByok = directByokApiKey?.trim() ?? '';
    if (trimmedByok.isNotEmpty) {
      return Uri.parse(
        'wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent'
        '?key=${Uri.encodeQueryComponent(trimmedByok)}',
      );
    }
    final params = <String, String>{
      'model': modelId,
      if (firebaseIdToken != null && firebaseIdToken.trim().isNotEmpty)
        'token': firebaseIdToken.trim(),
    };
    return Uri.parse(AppConfig.proxyLiveWsUrl).replace(queryParameters: params);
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
          errorMessage: code != null ? 'Server error ($code): $message' : message,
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

      final inputTxMap = content['inputTranscription'] as Map<String, dynamic>?;
      final inputTx = inputTxMap?['text'] as String?;

      final outputTxMap = content['outputTranscription'] as Map<String, dynamic>?;
      final outputTx = outputTxMap?['text'] as String?;

      final modelTurn = content['modelTurn'] as Map<String, dynamic>?;
      final parts = (modelTurn?['parts'] as List<dynamic>?) ?? const [];

      Uint8List? audioBytes;
      String? transcript;
      for (final p in parts) {
        if (p is! Map<String, dynamic>) continue;
        final inline = p['inlineData'] as Map<String, dynamic>?;
        if (inline != null && inline['data'] is String) {
          audioBytes = base64Decode(inline['data'] as String);
        }
        if (p['text'] is String) {
          transcript = (transcript ?? '') + (p['text'] as String);
        }
      }

      final effectiveTranscript =
          (outputTx != null && outputTx.isNotEmpty) ? outputTx : transcript;

      return LiveServerEvent(
        audioPcm24k: audioBytes,
        transcriptText: effectiveTranscript,
        inputTranscription: inputTx,
        outputTranscription: outputTx,
        interrupted: interrupted,
        turnComplete: turnComplete,
      );
    } on Object catch (e) {
      return LiveServerEvent(errorMessage: 'Malformed server frame: $e');
    }
  }

  Future<void> connect({
    required CharacterProfile character,
    String modelId = 'gemini-4-live',
    ThinkingLevel thinkingLevel = ThinkingLevel.high,
    String? lockedLanguage,
    List<String> recentMemories = const [],
    String? firebaseIdToken,
    String? directByokApiKey,
    String? resumeHandle,
    bool resetResumption = false,
    Duration handshakeTimeout = const Duration(seconds: 12),
  }) async {
    await disconnect();
    if (resetResumption) {
      _resumptionHandle = null;
    }
    _phase = LiveSessionPhase.connecting;

    final wsUri = buildWebSocketUri(
      modelId: modelId,
      firebaseIdToken: firebaseIdToken,
      directByokApiKey: directByokApiKey,
    );
    final channel = WebSocketChannel.connect(wsUri);
    await channel.ready.timeout(handshakeTimeout);
    _channel = channel;

    final systemText = HumanPromptBuilder.buildForCharacter(
      character,
      lockedLanguage: lockedLanguage,
      recentMemories: recentMemories,
    );
    final languageCode = resolveLanguageCode(character, lockedLanguage);
    final activeResumeHandle = resetResumption ? null : (resumeHandle ?? _resumptionHandle);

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
            'languageCode': languageCode,
          },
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
        'contextWindowCompression': <String, dynamic>{
          'slidingWindow': <String, dynamic>{},
        },
      },
    };

    _phase = LiveSessionPhase.awaitingSetup;
    channel.sink.add(jsonEncode(setupPayload));

    _subscription = channel.stream.listen(
      _handleMessage,
      onError: (Object error) {
        _phase = LiveSessionPhase.error;
        if (!_events.isClosed) {
          _events.add(
            LiveServerEvent(
              errorMessage:
                  'Connection error ($error). Try failover to ${ModelRouter.nextFailoverModel(modelId)}.',
            ),
          );
        }
      },
      onDone: () {
        _channel = null;
        if (_phase != LiveSessionPhase.error) {
          _phase = LiveSessionPhase.closed;
        }
      },
    );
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
    if (raw is! String) return;
    final event = parseServerMessage(raw);
    if (event == null) return;

    if (event.setupComplete) {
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

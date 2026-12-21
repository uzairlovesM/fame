import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:web_socket_channel/web_socket_channel.dart';

import '../../core/config/app_config.dart';
import '../models/character_profile.dart';
import 'human_prompt_builder.dart';
import 'model_router.dart';

class LiveServerEvent {
  const LiveServerEvent({
    this.audioPcm24k,
    this.transcriptText,
    this.interrupted = false,
    this.turnComplete = false,
    this.errorMessage,
  });

  final Uint8List? audioPcm24k;
  final String? transcriptText;
  final bool interrupted;
  final bool turnComplete;
  final String? errorMessage;
}

/// Real-time WebSocket client communicating through Fame's Cloudflare Worker
/// proxy so the developer's GEMINI_API_KEY never touches the client APK.
class GeminiLiveProxyClient {
  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _subscription;
  final StreamController<LiveServerEvent> _events =
      StreamController<LiveServerEvent>.broadcast();

  Stream<LiveServerEvent> get events => _events.stream;
  bool get isConnected => _channel != null;

  Future<void> connect({
    required CharacterProfile character,
    String modelId = 'gemini-4-live',
    ThinkingLevel thinkingLevel = ThinkingLevel.high,
    String? lockedLanguage,
    List<String> recentMemories = const [],
  }) async {
    await disconnect();
    final wsUri = Uri.parse(
      '${AppConfig.proxyLiveWsUrl}?model=${Uri.encodeQueryComponent(modelId)}',
    );
    final channel = WebSocketChannel.connect(wsUri);
    _channel = channel;

    final systemText = HumanPromptBuilder.buildForCharacter(
      character,
      lockedLanguage: lockedLanguage,
      recentMemories: recentMemories,
    );

    final setupPayload = <String, dynamic>{
      'setup': {
        'model': 'models/$modelId',
        'generationConfig': {
          'responseModalities': ['AUDIO'],
          'speechConfig': {
            'voiceConfig': {
              'prebuiltVoiceConfig': {
                'voiceName': character.voiceName,
              },
            },
            'languageCode': character.defaultLanguageCode,
          },
          'thinkingConfig': {
            'thinkingLevel': thinkingLevel.apiValue,
          },
        },
        'systemInstruction': {
          'parts': [
            {'text': systemText},
          ],
        },
        'contextWindowCompression': {
          'slidingWindow': <String, dynamic>{},
        },
      },
    };

    channel.sink.add(jsonEncode(setupPayload));

    _subscription = channel.stream.listen(
      _handleMessage,
      onError: (Object error) {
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
      },
    );
  }

  void sendPcm16kAudio(Uint8List pcmBytes) {
    final ch = _channel;
    if (ch == null) return;
    ch.sink.add(jsonEncode({
      'realtimeInput': {
        'audio': {
          'mimeType': 'audio/pcm;rate=${AppConfig.micSampleRateHz}',
          'data': base64Encode(pcmBytes),
        },
      },
    }));
  }

  void sendTextUtterance(String text) {
    final ch = _channel;
    if (ch == null || text.trim().isEmpty) return;
    ch.sink.add(jsonEncode({
      'realtimeInput': {
        'text': text.trim(),
      },
    }));
  }

  void _handleMessage(dynamic raw) {
    if (raw is! String) return;
    try {
      final map = jsonDecode(raw) as Map<String, dynamic>;
      final content = map['serverContent'] as Map<String, dynamic>?;
      if (content == null) return;

      final interrupted = (content['interrupted'] as bool?) ?? false;
      final turnComplete = (content['turnComplete'] as bool?) ?? false;
      final modelTurn = content['modelTurn'] as Map<String, dynamic>?;
      final parts = (modelTurn?['parts'] as List<dynamic>?) ?? const [];

      Uint8List? audioBytes;
      String? transcript;
      for (final p in parts) {
        final part = p as Map<String, dynamic>;
        final inline = part['inlineData'] as Map<String, dynamic>?;
        if (inline != null && inline['data'] is String) {
          audioBytes = base64Decode(inline['data'] as String);
        }
        if (part['text'] is String) {
          transcript = (transcript ?? '') + (part['text'] as String);
        }
      }

      if (!_events.isClosed) {
        _events.add(
          LiveServerEvent(
            audioPcm24k: audioBytes,
            transcriptText: transcript,
            interrupted: interrupted,
            turnComplete: turnComplete,
          ),
        );
      }
    } on Object catch (_) {}
  }

  Future<void> disconnect() async {
    await _subscription?.cancel();
    _subscription = null;
    await _channel?.sink.close();
    _channel = null;
  }

  Future<void> dispose() async {
    await disconnect();
    await _events.close();
  }
}

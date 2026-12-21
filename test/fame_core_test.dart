import 'dart:convert';
import 'dart:typed_data';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fame/core/auth/auth_service.dart';
import 'package:fame/domain/engine/character_roster.dart';
import 'package:fame/domain/engine/gemini_live_client.dart';
import 'package:fame/domain/engine/human_prompt_builder.dart';
import 'package:fame/domain/engine/model_router.dart';
import 'package:fame/domain/engine/voice_state_machine.dart';
import 'package:fame/domain/models/character_profile.dart';

void main() {
  test('All 8 characters have distinct voices and exact gender match', () {
    final chars = CharacterRoster.defaults;
    expect(chars.length, 8);
    expect(chars.where((c) => c.gender == VoiceGender.female).length, 4);
    expect(chars.where((c) => c.gender == VoiceGender.male).length, 4);
    expect(chars.map((c) => c.voiceName).toSet().length, 8);
  });

  test('ModelRouter excludes 0/0 locked models and prioritizes Unlimited RPM', () {
    final ids = ModelRouter.liveVoiceModels.map((m) => m.id).toSet();
    expect(ids.first, 'gemini-4-live');
    for (final blocked in ModelRouter.blockedLockedModels) {
      expect(ids.contains(blocked), isFalse);
    }
    expect(
      ModelRouter.nextFailoverModel('gemini-4-live'),
      'gemini-3.8-live-extended-thinking',
    );
  });

  test('HumanPromptBuilder includes anti-robotic XML blocks and language lock', () {
    final prompt = HumanPromptBuilder.buildForCharacter(
      CharacterRoster.defaults.first,
      lockedLanguage: 'Urdu',
      callerName: 'Uzair',
      callVibe: 'Late-Night Listener',
      recentMemories: const ['Talked about late-night coding'],
    );
    expect(prompt.contains('<audible_behaviors>'), isTrue);
    expect(prompt.contains('<contrasting_examples>'), isTrue);
    expect(prompt.contains('<recap>'), isTrue);
    expect(prompt.contains('Caller name: Uzair'), isTrue);
    expect(prompt.contains('Late-Night Listener'), isTrue);
    expect(prompt.contains('UNMISTAKABLY IN Urdu'), isTrue);
    expect(prompt.contains('late-night coding'), isTrue);
    expect(prompt.indexOf('<identity>'), lessThan(prompt.indexOf('<recap>')));
  });

  test('VoiceWaveformFilter pre-fills bars and ignores noise while thinking', () {
    final f = VoiceWaveformFilter();
    expect(f.bars.length, 28);
    expect(f.pushSample(0.9, VoiceCallState.thinking), 0.0);
    expect(f.pushSample(1.0, VoiceCallState.speaking), greaterThan(0.0));
  });

  test('GeminiLiveProxyClient parses setupComplete, goAway, resumption, and errors', () {
    final setupEvent =
        GeminiLiveProxyClient.parseServerMessage('{"setupComplete": {}}');
    expect(setupEvent?.setupComplete, isTrue);

    final goAwayEvent = GeminiLiveProxyClient.parseServerMessage(
      '{"goAway": {"timeLeft": "30s"}}',
    );
    expect(goAwayEvent?.goAwayTimeLeft, '30s');

    final resumeEvent = GeminiLiveProxyClient.parseServerMessage(
      '{"sessionResumptionUpdate": {"newHandle": "handle-123", "resumable": true}}',
    );
    expect(resumeEvent?.sessionResumptionHandle, 'handle-123');
    expect(resumeEvent?.sessionResumable, isTrue);

    final errorEvent = GeminiLiveProxyClient.parseServerMessage(
      '{"error": {"code": 429, "message": "Quota exceeded"}}',
    );
    expect(errorEvent?.errorMessage, 'Server error (429): Quota exceeded');
  });

  test('GeminiLiveProxyClient parses transcriptions, PCM audio, and turn signals', () {
    final samplePcm = base64Encode(Uint8List.fromList(<int>[1, 2, 3, 4]));
    final raw = jsonEncode(<String, dynamic>{
      'serverContent': <String, dynamic>{
        'interrupted': true,
        'turnComplete': true,
        'inputTranscription': <String, dynamic>{'text': 'Salam Aiman'},
        'outputTranscription': <String, dynamic>{'text': 'Wa Alaikum Assalam'},
        'modelTurn': <String, dynamic>{
          'parts': <Map<String, dynamic>>[
            <String, dynamic>{
              'inlineData': <String, dynamic>{
                'mimeType': 'audio/pcm;rate=24000',
                'data': samplePcm,
              },
            },
          ],
        },
      },
    });
    final event = GeminiLiveProxyClient.parseServerMessage(raw);
    expect(event?.interrupted, isTrue);
    expect(event?.turnComplete, isTrue);
    expect(event?.inputTranscription, 'Salam Aiman');
    expect(event?.outputTranscription, 'Wa Alaikum Assalam');
    expect(event?.transcriptText, 'Wa Alaikum Assalam');
    expect(event?.audioPcm24k?.length, 4);
  });

  test('GeminiLiveProxyClient enforces explicit port 443, keeps JWT out of URL, and sanitizes errors', () {
    final aiman = CharacterRoster.byId('aiman');
    expect(GeminiLiveProxyClient.resolveLanguageCode(aiman, null), 'ur-PK');
    expect(GeminiLiveProxyClient.resolveLanguageCode(aiman, 'English'), 'en-US');
    expect(GeminiLiveProxyClient.resolveLanguageCode(aiman, 'Arabic'), 'ar-SA');

    final proxyUri = GeminiLiveProxyClient.buildWebSocketUri(
      modelId: 'gemini-4-live',
      firebaseIdToken: 'jwt-abc',
    );
    expect(proxyUri.host, 'fame-live-proxy.waheed786dar.workers.dev');
    expect(proxyUri.port, 443);
    expect(proxyUri.queryParameters['model'], 'gemini-4-live');
    expect(proxyUri.queryParameters.containsKey('token'), isFalse);

    final byokUri = GeminiLiveProxyClient.buildWebSocketUri(
      modelId: 'gemini-4-live',
      directByokApiKey: 'AIzaTestKey123',
    );
    expect(byokUri.host, 'generativelanguage.googleapis.com');
    expect(byokUri.port, 443);
    expect(byokUri.queryParameters['key'], 'AIzaTestKey123');

    final sanitized = GeminiLiveProxyClient.sanitizeErrorMessage(
      'WebSocketException: wss://example.com/live?token=eyJhbGciOiJSUzI1NiJ9.eyJzdWIiOiIxMjMifQ.sig123',
    );
    expect(sanitized.contains('eyJhbGci'), isFalse);
    expect(sanitized.contains('[REDACTED'), isTrue);
  });

  test('AuthService enforces password strength and anti-enumeration error mapping', () {
    expect(AuthService.isPasswordStrong('weak'), isFalse);
    expect(AuthService.isPasswordStrong('lowercase1'), isFalse);
    expect(AuthService.isPasswordStrong('UPPERCASE1'), isFalse);
    expect(AuthService.isPasswordStrong('NoDigitsHere'), isFalse);
    expect(AuthService.isPasswordStrong('StrongPass1'), isTrue);

    final userNotFound =
        AuthService.genericAuthErrorMessage(FirebaseAuthException(code: 'user-not-found'));
    final wrongPass =
        AuthService.genericAuthErrorMessage(FirebaseAuthException(code: 'wrong-password'));
    expect(userNotFound, wrongPass);
    expect(userNotFound, 'Invalid email or password.');
  });
}

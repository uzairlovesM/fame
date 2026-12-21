import 'package:flutter_test/flutter_test.dart';
import 'package:fame/domain/engine/character_roster.dart';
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
      recentMemories: const ['Talked about late-night coding'],
    );
    expect(prompt.contains('<voice_and_style>'), isTrue);
    expect(prompt.contains('RESPOND UNMISTAKABLY IN Urdu'), isTrue);
    expect(prompt.contains('late-night coding'), isTrue);
  });

  test('VoiceWaveformFilter ignores noise while thinking and smooths speech', () {
    final f = VoiceWaveformFilter();
    expect(f.pushSample(0.9, VoiceCallState.thinking), 0.0);
    expect(f.pushSample(1.0, VoiceCallState.speaking), greaterThan(0.0));
  });
}

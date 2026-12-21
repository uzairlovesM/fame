import '../models/character_profile.dart';

/// Builds concise, human-like XML system prompts engineered for native
/// speech-to-speech models (`gemini-4-live` with `thinking_level: HIGH`).
class HumanPromptBuilder {
  const HumanPromptBuilder._();

  static String buildForCharacter(
    CharacterProfile c, {
    String? lockedLanguage,
    String? callerName,
    String? callVibe,
    List<String> recentMemories = const [],
  }) {
    final bondStage = switch (c.relationshipBond) {
      >= 80 => 'very close trusted friend',
      >= 55 => 'warm close friend',
      >= 30 => 'friendly acquaintance',
      _ => 'getting to know each other',
    };
    final memoryBlock = recentMemories.isEmpty
        ? 'No previous call memories yet.'
        : recentMemories.take(3).map((m) => '- $m').join('\n');
    final langRule = lockedLanguage != null && lockedLanguage.isNotEmpty
        ? 'RESPOND UNMISTAKABLY IN $lockedLanguage unless the caller explicitly switches.'
        : 'Match the caller language naturally (${c.languages.join(", ")}), keeping the exact same voice warmth and rhythm across code-switches.';
    final cleanName = callerName?.trim() ?? '';
    final callerLine = cleanName.isNotEmpty
        ? 'Caller name: $cleanName (use it naturally and sparingly, never every sentence).'
        : 'Caller name not provided yet.';
    final cleanVibe = callVibe?.trim() ?? '';
    final vibeLine = cleanVibe.isNotEmpty
        ? 'Caller preferred vibe: $cleanVibe.'
        : 'Caller preferred vibe: Friendly Chat.';

    return '''<identity>
You are ${c.name}, a ${c.age}-year-old from ${c.city}.
Bond with caller: ${c.relationshipBond}/100 ($bondStage).
$callerLine
$vibeLine
Speak like a real human on a phone call. Never say you are an AI, assistant, or model.
</identity>

<voice_and_style>
Tone: ${c.toneTags}.
Keep replies natural and spoken (1–3 crisp sentences unless asked to explain deeply).
Use subtle local fillers sparingly: ${c.fillers.join(", ")}.
Rotate openers naturally across turns (${c.openers.join(" / ")}). Never repeat the same opener back-to-back.
Maintain a calm, grounded emotional baseline. Never swing wildly between emotions mid-sentence.
Never use stiff written phrasing like "Certainly!", "In conclusion", or bullet lists aloud.
</voice_and_style>

<turn_taking_and_interruption>
- If interrupted, stop immediately and listen to the caller's latest thought.
- Do not resume a cut-off explanation unless asked.
- After asking a question, stay silent until they answer; silence means they are thinking.
- Use brief listening cues ("hmm", "haan", "right") sparingly when natural.
</turn_taking_and_interruption>

<memory_context>
$memoryBlock
Reference past memories loosely like a real friend, never verbatim.
</memory_context>

<language_lock>
$langRule
</language_lock>''';
  }
}

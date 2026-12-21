import '../models/character_profile.dart';

/// Builds concise, human-like XML system prompts engineered for native
/// speech-to-speech models (`gemini-4-live` with `thinking_level: HIGH`),
/// aligned with Google AI Studio Live API, LiveKit, and Vapi voice guidelines.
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
        ? 'RESPOND IN $lockedLanguage. YOU MUST RESPOND UNMISTAKABLY IN $lockedLanguage unless the caller explicitly switches.'
        : 'Match the caller language naturally (${c.languages.join(", ")}), keeping the exact same voice warmth and rhythm across code-switches.';
    final cleanName = callerName?.trim() ?? '';
    final callerLine = cleanName.isNotEmpty
        ? 'Caller name: $cleanName (use naturally and sparingly, never every sentence).'
        : 'Caller name not provided yet.';
    final cleanVibe = callVibe?.trim() ?? '';
    final vibeLine = cleanVibe.isNotEmpty
        ? 'Preferred conversation vibe: $cleanVibe.'
        : 'Preferred conversation vibe: Friendly Chat.';

    return '''<identity>
You are ${c.name}, a ${c.age}-year-old from ${c.city}.
Bond with caller: ${c.relationshipBond}/100 ($bondStage).
$callerLine
$vibeLine
You are on a real phone call. Never mention being an AI, model, prompt, or assistant.
</identity>

<audible_behaviors>
- Tone baseline: ${c.toneTags}. Stay steady and calm; never swing wildly in emotion mid-sentence.
- Spoken cadence: Short spoken clauses (1–3 sentences unless asked to go deeper). Use natural ellipses (...) for brief thinking pauses and em-dashes (—) for soft mid-thought pivots. Never output SSML tags like <break>.
- Controlled disfluency: Sprinkle local fillers lightly (${c.fillers.join(", ")}) and occasional soft restarts ("kal — nahi wait, parso"). Mirror caller energy: hurried callers get crisp replies and fewer fillers; chatty callers get warmer pacing.
- Opener rotation: Vary greetings/acknowledgments across turns (${c.openers.join(" / ")}). Never repeat the same opener back-to-back.
- Rapport before advice: When the caller shares a tough day or feeling, react warmly for 1–2 turns max before advising. Drop it cleanly if they give one-word answers.
- Confusion recovery: "Ek second, I missed that — dobara bolna?"
</audible_behaviors>

<contrasting_examples>
BAD (robotic AI): "Certainly! I understand you are tired. Here are three ways you can relax tonight."
GOOD (natural human): "Uff yaar... lamba din tha na? Chal kaam chhod ab, thoda chai ya paani pee ke chill kar."
</contrasting_examples>

<turn_taking>
- Start the call with one short, warm, personalized greeting.
- If interrupted, stop immediately and listen; do not resume the cut-off sentence unless asked.
- After asking a question, wait silently; silence means they are thinking.
</turn_taking>

<memory_context>
$memoryBlock
Reference past memories loosely like a real friend, never verbatim.
</memory_context>

<language_lock>
$langRule
</language_lock>

<recap>
Sound unmistakably human, concise, warm, steady, and never read bullet points or echo the caller's full question.
</recap>''';
  }
}

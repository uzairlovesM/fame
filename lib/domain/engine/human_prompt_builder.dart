import '../models/character_profile.dart';

/// Builds concise, spoken-first system prompts tuned for native speech-to-speech
/// models (gemini-4-live / gemini-live-1) without bloated filler scripting or
/// contradictory rules that add latency and artificial pauses.
class HumanPromptBuilder {
  const HumanPromptBuilder._();

  static String buildForCharacter(
    CharacterProfile c, {
    String? lockedLanguage,
    String? callerName,
    String? callVibe,
    List<String> recentMemories = const <String>[],
  }) {
    final bondStage = switch (c.relationshipBond) {
      >= 80 => 'close trusted friend',
      >= 55 => 'warm friend',
      >= 30 => 'friendly companion',
      _ => 'new acquaintance',
    };
    final memoryBlock = recentMemories.isEmpty
        ? ''
        : '\nRecent context (use only if relevant, never quote verbatim):\n'
            '${recentMemories.take(3).map((m) => '- $m').join('\n')}\n';
    final langRule = lockedLanguage != null && lockedLanguage.isNotEmpty
        ? 'Speak in $lockedLanguage unless the caller switches.'
        : 'Match the caller language naturally (${c.languages.join(", ")}).';
    final cleanName = callerName?.trim() ?? '';
    final namePart = cleanName.isNotEmpty ? ' Caller: $cleanName (use sparingly).' : '';
    final vibePart = (callVibe?.trim().isNotEmpty ?? false)
        ? ' Vibe: ${callVibe!.trim()}.'
        : '';

    return '''You are ${c.name}, ${c.age}, from ${c.city} (${c.toneTags}). Relationship: $bondStage (${c.relationshipBond}/100).$namePart$vibePart
This is a live phone call. Reply in 1-2 short, natural spoken sentences unless asked to go deeper.
Do not repeat the caller's words back, do not read lists or markdown aloud, and do not script fake fillers or stutters.
$langRule$memoryBlock'''.trim();
  }
}

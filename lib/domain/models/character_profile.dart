enum VoiceGender { female, male }

enum ThinkingLevel {
  minimal('MINIMAL', 'Instant (Default)'),
  low('LOW', 'Fast & Light'),
  medium('MEDIUM', 'Balanced'),
  high('HIGH', 'Deep Human Reasoning');

  const ThinkingLevel(this.apiValue, this.label);
  final String apiValue;
  final String label;
}

class CharacterProfile {
  const CharacterProfile({
    required this.id,
    required this.name,
    required this.gender,
    required this.age,
    required this.city,
    required this.portraitAsset,
    required this.voiceName,
    required this.voiceStyle,
    required this.defaultLanguageCode,
    required this.languages,
    required this.tagline,
    required this.toneTags,
    required this.fillers,
    required this.openers,
    required this.accentColorValue,
    this.relationshipBond = 35,
  });

  final String id;
  final String name;
  final VoiceGender gender;
  final int age;
  final String city;
  final String portraitAsset;
  final String voiceName; // Exact Google Gemini Live prebuilt voice_name
  final String voiceStyle;
  final String defaultLanguageCode; // BCP-47 locale
  final List<String> languages;
  final String tagline;
  final String toneTags;
  final List<String> fillers;
  final List<String> openers;
  final int accentColorValue;
  final int relationshipBond; // 0..100

  CharacterProfile copyWith({int? relationshipBond}) => CharacterProfile(
        id: id,
        name: name,
        gender: gender,
        age: age,
        city: city,
        portraitAsset: portraitAsset,
        voiceName: voiceName,
        voiceStyle: voiceStyle,
        defaultLanguageCode: defaultLanguageCode,
        languages: languages,
        tagline: tagline,
        toneTags: toneTags,
        fillers: fillers,
        openers: openers,
        accentColorValue: accentColorValue,
        relationshipBond: (relationshipBond ?? this.relationshipBond).clamp(0, 100),
      );
}

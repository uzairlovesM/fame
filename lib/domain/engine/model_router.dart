/// Conversational Gemini Live models verified for the BidiGenerateContent flow.
class FameModelSpec {
  const FameModelSpec({
    required this.id,
    required this.displayName,
    required this.quotaLabel,
    required this.supportsHighThinking,
  });

  final String id;
  final String displayName;
  final String quotaLabel;
  final bool supportsHighThinking;
}

class ModelRouter {
  const ModelRouter._();

  static const List<FameModelSpec> liveVoiceModels = [
    FameModelSpec(
      id: 'gemini-4-live',
      displayName: 'Gemini 4 Live',
      quotaLabel: 'Quota depends on project and region',
      supportsHighThinking: true,
    ),
    FameModelSpec(
      id: 'gemini-live-1',
      displayName: 'Gemini Live 1',
      quotaLabel: 'Quota depends on project and region',
      supportsHighThinking: false,
    ),
  ];

  static const String captionsModel = 'gemini-transcribe-live-1';
  static const String translateModel = 'gemini-4-live-translate';
  static const String summaryModel = 'gemini-3.5-flash-lite';
  static const String summaryFallbackModel = 'gemma-4-31b';
  static const String routerModel = 'gemini-decision-2';
  static const String embeddingModel = 'gemini-embedding-2';

  static const Set<String> blockedLockedModels = {
    'gemini-4-carbon',
    'gemini-4-neon',
    'lyria-4',
    'nano-banana-3',
  };

  /// Returns null when no further verified conversational model exists.
  static String? nextFailoverModel(String currentModelId) {
    final idx = liveVoiceModels.indexWhere((model) => model.id == currentModelId);
    if (idx < 0 || idx >= liveVoiceModels.length - 1) return null;
    return liveVoiceModels[idx + 1].id;
  }
}

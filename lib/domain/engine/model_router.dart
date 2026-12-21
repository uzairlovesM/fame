/// Verified Free-Tier multi-model catalog & automatic failover chain.
/// Strictly excludes 0/0 locked models (Carbon, Neon, Lyria 4, Nano Banana 3).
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

  // Live voice models ranked by Unlimited RPM priority
  static const List<FameModelSpec> liveVoiceModels = [
    FameModelSpec(
      id: 'gemini-4-live',
      displayName: 'Gemini 4 Live',
      quotaLabel: 'Unlimited RPM · 65K TPM',
      supportsHighThinking: true,
    ),
    FameModelSpec(
      id: 'gemini-3.8-live-extended-thinking',
      displayName: 'Gemini 3.8 Live Thinking',
      quotaLabel: 'Unlimited RPM · 65K TPM',
      supportsHighThinking: true,
    ),
    FameModelSpec(
      id: 'gemini-3.8-live',
      displayName: 'Gemini 3.8 Live',
      quotaLabel: 'Unlimited RPM · 65K TPM',
      supportsHighThinking: false,
    ),
    FameModelSpec(
      id: 'gemini-2.5-flash-native-audio-dialog',
      displayName: 'Gemini 2.5 Native Audio',
      quotaLabel: 'Unlimited RPM · 1M TPM',
      supportsHighThinking: false,
    ),
  ];

  // Utility models for captions, translation, memory summaries, and routing
  static const String captionsModel = 'gemini-transcribe-live-1'; // Unlimited RPM, 50K TPM
  static const String translateModel = 'gemini-4-live-translate'; // Unlimited RPM, 20K TPM
  static const String summaryModel = 'gemini-3.5-flash-lite'; // 15 RPM, 250K TPM, 500 RPD
  static const String summaryFallbackModel = 'gemma-4-31b'; // 30 RPM, 16K TPM, 14.4K RPD
  static const String routerModel = 'gemini-decision-2'; // 200 RPM, 50K TPM, 10K RPD
  static const String embeddingModel = 'gemini-embedding-2'; // 100 RPM, 30K TPM, 1K RPD

  static const Set<String> blockedLockedModels = {
    'gemini-4-carbon',
    'gemini-4-neon',
    'lyria-4',
    'nano-banana-3',
  };

  /// Returns the next failover live voice model if a TPM / 429 error occurs.
  static String nextFailoverModel(String currentModelId) {
    final idx = liveVoiceModels.indexWhere((m) => m.id == currentModelId);
    if (idx < 0 || idx >= liveVoiceModels.length - 1) {
      return liveVoiceModels.last.id;
    }
    return liveVoiceModels[idx + 1].id;
  }
}

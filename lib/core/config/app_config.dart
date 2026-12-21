/// Single source of truth for Fame versioning, live Cloudflare Worker proxy,
/// and Free Tier audio/AEC parameters.
class AppConfig {
  const AppConfig._();

  static const String appName = 'Fame';
  static const String version = '1.0.0';
  static const int buildNumber = 1;
  static const String tag = 'v$version';
  static const String packageId = 'com.uzair.fame';

  // Live Cloudflare Worker proxy (GEMINI_API_KEY stays encrypted in Cloudflare Secrets)
  static const String proxyBaseUrl =
      'https://fame-live-proxy.waheed786dar.workers.dev';
  static const String proxyLiveWsUrl =
      'wss://fame-live-proxy.waheed786dar.workers.dev/live';
  static const String proxyHealthUrl = '$proxyBaseUrl/health';
  static const String proxyConfigUrl = '$proxyBaseUrl/config';
  static const String proxyGenerateUrl = '$proxyBaseUrl/generate';
  static const String proxySummarizeUrl = '$proxyBaseUrl/summarize';

  // Audio PCM specs required by Gemini Live API
  static const int micSampleRateHz = 16000;
  static const int outputSampleRateHz = 24000;

  // Android AEC & barge-in lockout timings (prevents self-interruption on echo)
  static const int aecWarmupMs = 250;
  static const int interruptInitialLockoutMs = 1000;
  static const int interruptMinPlaybackMs = 250;
  static const int interruptMinSpeechMs = 600;
  static const int aecPlaybackGateTailMs = 80;
}

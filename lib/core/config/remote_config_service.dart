import 'dart:convert';

import 'package:http/http.dart' as http;

import 'app_config.dart';

class FameRemoteConfig {
  const FameRemoteConfig({
    this.configVersion = 'local-default',
    this.promptVersion = 'local-default',
    this.maintenanceMode = false,
    this.maintenanceMessage = '',
    this.announcementBanner = '',
    this.defaultModel = 'gemini-4-live',
    this.defaultThinkingLevel = 'MINIMAL',
    this.activeModels = const <String>['gemini-4-live', 'gemini-live-1'],
    this.enableByok = true,
    this.enableGuestLogin = true,
    this.enableCallHistory = true,
    this.autoFailover = true,
  });

  final String configVersion;
  final String promptVersion;
  final bool maintenanceMode;
  final String maintenanceMessage;
  final String announcementBanner;
  final String defaultModel;
  final String defaultThinkingLevel;
  final List<String> activeModels;
  final bool enableByok;
  final bool enableGuestLogin;
  final bool enableCallHistory;
  final bool autoFailover;

  static FameRemoteConfig fromJson(Map<String, dynamic> map) {
    final flags = map['featureFlags'] as Map<String, dynamic>?;
    final rawModels = map['activeModels'];
    final models = rawModels is List
        ? rawModels.whereType<String>().where((m) => m.trim().isNotEmpty).toList()
        : const <String>['gemini-4-live', 'gemini-live-1'];
    return FameRemoteConfig(
      configVersion: (map['configVersion'] as String?) ?? 'local-default',
      promptVersion: (map['promptVersion'] as String?) ?? 'local-default',
      maintenanceMode: (map['maintenanceMode'] as bool?) ?? false,
      maintenanceMessage: (map['maintenanceMessage'] as String?) ?? '',
      announcementBanner: (map['announcementBanner'] as String?) ?? '',
      defaultModel: (map['defaultModel'] as String?) ?? 'gemini-4-live',
      defaultThinkingLevel: (map['defaultThinkingLevel'] as String?) ?? 'MINIMAL',
      activeModels: models.isEmpty ? const <String>['gemini-4-live', 'gemini-live-1'] : models,
      enableByok: (flags?['enableByok'] as bool?) ?? true,
      enableGuestLogin: (flags?['enableGuestLogin'] as bool?) ?? true,
      enableCallHistory: (flags?['enableCallHistory'] as bool?) ?? true,
      autoFailover: (flags?['autoFailover'] as bool?) ?? true,
    );
  }
}

/// Fetches zero-APK-update remote config from Fame's Cloudflare Worker (`/config`)
/// with a short timeout and safe offline fallback.
class RemoteConfigService {
  RemoteConfigService._();

  static final RemoteConfigService instance = RemoteConfigService._();

  FameRemoteConfig _current = const FameRemoteConfig();
  DateTime? _lastFetched;

  FameRemoteConfig get current => _current;

  Future<FameRemoteConfig> fetch({bool force = false}) async {
    final last = _lastFetched;
    if (!force && last != null && DateTime.now().difference(last).inMinutes < 5) {
      return _current;
    }
    try {
      final resp = await http
          .get(Uri.parse(AppConfig.proxyConfigUrl))
          .timeout(const Duration(seconds: 5));
      if (resp.statusCode == 200) {
        final decoded = jsonDecode(resp.body);
        if (decoded is Map<String, dynamic>) {
          _current = FameRemoteConfig.fromJson(decoded);
          _lastFetched = DateTime.now();
        }
      }
    } on Object catch (_) {}
    return _current;
  }
}

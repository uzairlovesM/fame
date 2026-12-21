import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import '../../core/config/app_config.dart';
import '../../core/theme/fame_theme.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final _storage = const FlutterSecureStorage();
  final _keyCtrl = TextEditingController();
  String _healthStatus = 'Tap to verify Cloudflare Worker proxy.';

  @override
  void dispose() {
    _keyCtrl.dispose();
    super.dispose();
  }

  Future<void> _checkProxyHealth() async {
    setState(() => _healthStatus = 'Checking ${AppConfig.proxyHealthUrl}...');
    try {
      final res = await http.get(Uri.parse(AppConfig.proxyHealthUrl));
      if (!mounted) return;
      setState(() => _healthStatus = 'HTTP ${res.statusCode}: ${res.body}');
    } on Object catch (e) {
      if (!mounted) return;
      setState(() => _healthStatus = 'Error: $e');
    }
  }

  Future<void> _saveOptionalByok() async {
    final val = _keyCtrl.text.trim();
    if (val.isEmpty) return;
    await _storage.write(key: 'optional_byok_gemini_key', value: val);
    if (!mounted) return;
    _keyCtrl.clear();
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Personal key saved securely on device.')),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Settings & Privacy')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Cloudflare Edge Proxy (Hidden Key)',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    _healthStatus,
                    style: const TextStyle(color: FameTheme.muted, fontSize: 12),
                  ),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: _checkProxyHealth,
                    icon: const Icon(Icons.health_and_safety_outlined),
                    label: const Text('Check Proxy Health'),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Optional Personal API Key (Encrypted)',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'By default all users connect via the hidden Cloudflare proxy. Power users may store an optional personal key inside Android Keystore.',
                    style: TextStyle(color: FameTheme.muted, fontSize: 12),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _keyCtrl,
                    obscureText: true,
                    decoration: const InputDecoration(
                      hintText: 'AIza... (optional)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  OutlinedButton(
                    onPressed: _saveOptionalByok,
                    child: const Text('Save to Secure Storage'),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          ListTile(
            leading: const Icon(Icons.description_outlined, color: FameTheme.accentGold),
            title: const Text('Open-Source Licenses'),
            subtitle: Text('${AppConfig.appName} v${AppConfig.version}'),
            onTap: () => showLicensePage(
              context: context,
              applicationName: AppConfig.appName,
              applicationVersion: AppConfig.version,
            ),
          ),
        ],
      ),
    );
  }
}

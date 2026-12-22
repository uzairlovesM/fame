import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import '../../core/auth/auth_service.dart';
import '../../core/config/app_config.dart';
import '../../core/config/remote_config_service.dart';
import '../../core/persistence/fame_database.dart';
import '../../core/theme/fame_theme.dart';
import '../history/call_history_screen.dart';
import 'privacy_policy_screen.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  static const String _byokStorageKey = 'optional_byok_gemini_key';

  final _storage = const FlutterSecureStorage();
  final _keyCtrl = TextEditingController();
  String _healthStatus = 'Tap to verify Cloudflare Worker proxy.';
  bool _hasSavedByok = false;
  bool _obscureKey = true;

  @override
  void initState() {
    super.initState();
    _loadByokStatus();
  }

  @override
  void dispose() {
    _keyCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadByokStatus() async {
    try {
      final saved = await _storage.read(key: _byokStorageKey);
      if (!mounted) return;
      setState(() => _hasSavedByok = saved != null && saved.trim().isNotEmpty);
    } on Object catch (_) {}
  }

  Future<void> _checkProxyHealth() async {
    setState(() => _healthStatus = 'Checking ${AppConfig.proxyHealthUrl}...');
    try {
      final res = await http
          .get(Uri.parse(AppConfig.proxyHealthUrl))
          .timeout(const Duration(seconds: 10));
      if (!mounted) return;
      setState(() => _healthStatus = 'HTTP ${res.statusCode}: ${res.body}');
    } on Object catch (e) {
      if (!mounted) return;
      setState(() => _healthStatus = 'Error: $e');
    }
  }

  Future<void> _saveOptionalByok() async {
    final val = _keyCtrl.text.trim();
    if (!val.startsWith('AIza') || val.length < 30) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please enter a valid Gemini API key starting with AIza.'),
        ),
      );
      return;
    }
    await _storage.write(key: _byokStorageKey, value: val);
    if (!mounted) return;
    _keyCtrl.clear();
    setState(() => _hasSavedByok = true);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Personal key saved securely on device.')),
    );
  }

  Future<void> _removeOptionalByok() async {
    await _storage.delete(key: _byokStorageKey);
    if (!mounted) return;
    setState(() => _hasSavedByok = false);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Personal API key removed. Using proxy mode.')),
    );
  }

  Future<void> _confirmClearHistory() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Clear Call History & Bonds?'),
        content: const Text(
          "This permanently deletes this account's local call summaries and resets its character bond scores on this device.",
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Clear All'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await FameDatabase.instance.clearAllHistory(AuthService.instance.requireCurrentUid());
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text("This account's local call history and bonds were cleared.")),
    );
  }

  Future<void> _signOut() async {
    final user = AuthService.instance.currentUser;
    if (user?.isAnonymous == true) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Sign out of guest account?'),
          content: const Text('This anonymous Firebase account cannot be recovered with a password. Its local records will remain tied to its UID and will not be transferred to another account. Link Google or Email first to keep access.'),
          actions: [
            TextButton(onPressed: () => Navigator.of(dialogContext).pop(false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.of(dialogContext).pop(true), child: const Text('Sign Out')),
          ],
        ),
      );
      if (confirmed != true) return;
    }
    await AuthService.instance.signOut();
    if (!mounted) return;
    Navigator.of(context).popUntil((route) => route.isFirst);
  }

  Future<void> _linkGuestGoogle() async {
    try {
      final result = await AuthService.instance.signInWithGoogle();
      if (!mounted || result == null) return;
      setState(() {});
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Google sign-in linked to this guest account.')),
      );
    } on Object catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(AuthService.genericAuthErrorMessage(error))),
      );
    }
  }

  Future<void> _linkGuestEmail() async {
    final emailController = TextEditingController();
    final passwordController = TextEditingController();
    final details = await showDialog<(String, String)>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Add email sign-in'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: emailController, keyboardType: TextInputType.emailAddress, decoration: const InputDecoration(labelText: 'Email')),
            TextField(controller: passwordController, obscureText: true, decoration: const InputDecoration(labelText: 'Password', helperText: '8+ chars, uppercase, lowercase & number')),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(dialogContext).pop(), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.of(dialogContext).pop((emailController.text, passwordController.text)), child: const Text('Link email')),
        ],
      ),
    );
    emailController.dispose();
    passwordController.dispose();
    if (details == null) return;
    try {
      await AuthService.instance.createAccountWithEmail(details.$1, details.$2);
      if (!mounted) return;
      setState(() {});
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Email sign-in linked to this guest account.')),
      );
    } on Object catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(AuthService.genericAuthErrorMessage(error))),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = AuthService.instance.currentUser;
    final accountLabel = user == null
        ? 'Not signed in'
        : (user.isAnonymous ? 'Guest session' : (user.email ?? 'Signed in'));

    return Scaffold(
      appBar: AppBar(title: const Text('Settings & Privacy')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (AuthService.instance.isAvailable) ...[
            Card(
              child: ListTile(
                leading: const Icon(Icons.account_circle_outlined, color: FameTheme.accentCyan),
                title: const Text('Account'),
                subtitle: Text(accountLabel),
                trailing: user != null
                    ? TextButton(
                        onPressed: _signOut,
                        child: const Text(
                          'Sign Out',
                          style: TextStyle(color: FameTheme.danger),
                        ),
                      )
                    : null,
              ),
            ),
            if (user?.isAnonymous == true) ...[
              const SizedBox(height: 8),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Keep this guest account', style: TextStyle(fontWeight: FontWeight.w700)),
                      const SizedBox(height: 4),
                      const Text('Link a provider to this same Firebase UID. If the credential belongs to another account, Fame will not merge or replace either account.', style: TextStyle(color: FameTheme.muted, fontSize: 12)),
                      const SizedBox(height: 8),
                      Wrap(spacing: 8, children: [
                        OutlinedButton.icon(onPressed: _linkGuestGoogle, icon: const Icon(Icons.g_mobiledata), label: const Text('Link Google')),
                        OutlinedButton.icon(onPressed: _linkGuestEmail, icon: const Icon(Icons.email_outlined), label: const Text('Link Email')),
                      ]),
                    ],
                  ),
                ),
              ),
            ],
            const SizedBox(height: 12),
          ],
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
          if (RemoteConfigService.instance.current.enableByok) ...[
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _hasSavedByok
                        ? 'Personal API Key (Active · Encrypted)'
                        : 'Optional Personal API Key (Encrypted)',
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'By default all users connect via the hidden Cloudflare proxy. Power users may store an optional personal key inside Android Keystore.',
                    style: TextStyle(color: FameTheme.muted, fontSize: 12),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _keyCtrl,
                    obscureText: _obscureKey,
                    decoration: InputDecoration(
                      hintText: 'AIza... (optional)',
                      border: const OutlineInputBorder(),
                      suffixIcon: IconButton(
                        onPressed: () => setState(() => _obscureKey = !_obscureKey),
                        icon: Icon(
                          _obscureKey ? Icons.visibility_outlined : Icons.visibility_off_outlined,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      OutlinedButton(
                        onPressed: _saveOptionalByok,
                        child: const Text('Save to Secure Storage'),
                      ),
                      if (_hasSavedByok)
                        TextButton(
                          onPressed: _removeOptionalByok,
                          child: const Text(
                            'Remove Saved Key',
                            style: TextStyle(color: FameTheme.danger),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          ],
          const SizedBox(height: 12),
          Card(
            child: ListTile(
              leading: const Icon(Icons.history_rounded, color: FameTheme.accentCyan),
              title: const Text('Call History & Memories'),
              subtitle: const Text('Search or delete individual saved call memories'),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const CallHistoryScreen()),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: ListTile(
              leading: const Icon(Icons.privacy_tip_outlined, color: FameTheme.accentGold),
              title: const Text('Privacy Policy & AI Notice'),
              subtitle: const Text('How audio, tokens, and local memories are handled'),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const PrivacyPolicyScreen()),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: ListTile(
              leading: const Icon(Icons.delete_outline_rounded, color: FameTheme.danger),
              title: const Text('Clear Call History & Bonds'),
              subtitle: const Text('Deletes local SQLite summaries and bond scores'),
              onTap: _confirmClearHistory,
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

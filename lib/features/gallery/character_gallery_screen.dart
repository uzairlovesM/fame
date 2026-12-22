import 'package:flutter/material.dart';

import '../../core/auth/auth_service.dart';
import '../../core/config/remote_config_service.dart';
import '../../core/persistence/fame_database.dart';
import '../../core/theme/fame_theme.dart';
import '../../domain/engine/character_roster.dart';
import '../../domain/models/character_profile.dart';
import '../call/live_voice_call_screen.dart';
import '../history/call_history_screen.dart';
import '../settings/settings_screen.dart';

enum _GenderFilter { all, female, male }

class CharacterGalleryScreen extends StatefulWidget {
  const CharacterGalleryScreen({super.key});

  @override
  State<CharacterGalleryScreen> createState() => _CharacterGalleryScreenState();
}

class _CharacterGalleryScreenState extends State<CharacterGalleryScreen> {
  _GenderFilter _filter = _GenderFilter.all;
  Map<String, int> _bondOverrides = const <String, int>{};
  FameRemoteConfig _remoteConfig = const FameRemoteConfig();
  bool _appliedInitialVoicePref = false;
  bool _bannerDismissed = false;

  @override
  void initState() {
    super.initState();
    _loadState();
  }

  Future<void> _loadState() async {
    try {
      final stored = await FameDatabase.instance.allBonds(AuthService.instance.requireCurrentUid());
      final prefs = await FameDatabase.instance.getUserProfile(AuthService.instance.requireCurrentUid());
      final rc = await RemoteConfigService.instance.fetch();
      if (!mounted) return;
      setState(() {
        _bondOverrides = stored;
        _remoteConfig = rc;
        if (!_appliedInitialVoicePref) {
          _appliedInitialVoicePref = true;
          _filter = switch (prefs.voicePreference) {
            'Female' => _GenderFilter.female,
            'Male' => _GenderFilter.male,
            _ => _GenderFilter.all,
          };
        }
      });
    } on Object catch (_) {}
  }

  Future<void> _showCharacterSheet(CharacterProfile character) async {
    List<String> memories = const <String>[];
    try {
      memories = await FameDatabase.instance.recentMemoriesFor(
          AuthService.instance.requireCurrentUid(),
          character.id,
          limit: 3,
        );
    } on Object catch (_) {}
    if (!mounted) return;

    final accent = Color(character.accentColorValue);
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: FameTheme.surface,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Colors.white24,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(18),
                      child: Image.asset(
                        character.portraitAsset,
                        width: 76,
                        height: 92,
                        cacheWidth: 228,
                        fit: BoxFit.cover,
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${character.name}, ${character.age}',
                            style: const TextStyle(
                              color: FameTheme.ink,
                              fontSize: 21,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          Text(
                            '${character.city} · ${character.voiceName} (${character.voiceStyle})',
                            style: TextStyle(color: accent, fontSize: 12),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            character.tagline,
                            style: const TextStyle(color: FameTheme.muted, fontSize: 12),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Text(
                  'Bond ${character.relationshipBond}/100',
                  style: TextStyle(color: accent, fontSize: 12, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 6),
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: LinearProgressIndicator(
                    value: character.relationshipBond / 100.0,
                    minHeight: 7,
                    backgroundColor: FameTheme.surfaceAlt,
                    color: accent,
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: character.languages
                      .map((lang) => Chip(
                            label: Text(lang, style: const TextStyle(fontSize: 11)),
                            visualDensity: VisualDensity.compact,
                            backgroundColor: FameTheme.surfaceAlt,
                          ))
                      .toList(),
                ),
                if (memories.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  const Text(
                    'Recent memories',
                    style: TextStyle(
                      color: FameTheme.ink,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 6),
                  ...memories.map(
                    (m) => Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Text(
                        '• $m',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: FameTheme.muted, fontSize: 12),
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                SizedBox(
                  height: 48,
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: FameTheme.success,
                      foregroundColor: FameTheme.bg,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    onPressed: _remoteConfig.maintenanceMode
                        ? null
                        : () async {
                            Navigator.of(ctx).pop();
                            await LiveVoiceCallScreen.open(context, character);
                            await _loadState();
                          },
                    icon: const Icon(Icons.call_rounded),
                    label: Text(
                      _remoteConfig.maintenanceMode
                          ? 'Service Under Maintenance'
                          : 'Start Voice Call with ${character.name}',
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final chars = CharacterRoster.defaults
        .map((c) => _bondOverrides.containsKey(c.id)
            ? c.copyWith(relationshipBond: _bondOverrides[c.id])
            : c)
        .where((c) {
      return switch (_filter) {
        _GenderFilter.all => true,
        _GenderFilter.female => c.gender == VoiceGender.female,
        _GenderFilter.male => c.gender == VoiceGender.male,
      };
    }).toList();

    final bannerText = _remoteConfig.maintenanceMode
        ? (_remoteConfig.maintenanceMessage.isNotEmpty
            ? _remoteConfig.maintenanceMessage
            : 'Service is temporarily under maintenance.')
        : (!_bannerDismissed ? _remoteConfig.announcementBanner : '');

    return Scaffold(
      appBar: AppBar(
        title: const Row(
          children: [
            Icon(Icons.graphic_eq_rounded, color: FameTheme.accentCyan, size: 22),
            SizedBox(width: 8),
            Text(
              'Fame',
              style: TextStyle(fontWeight: FontWeight.w800, letterSpacing: 1.2),
            ),
          ],
        ),
        actions: [
          if (_remoteConfig.enableCallHistory)
            IconButton(
              tooltip: 'Call History & Memories',
              onPressed: () async {
                await Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => const CallHistoryScreen()),
                );
                await _loadState();
              },
              icon: const Icon(Icons.history_rounded, color: FameTheme.accentCyan),
            ),
          IconButton(
            tooltip: 'Settings & Proxy Health',
            onPressed: () async {
              await Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const SettingsScreen()),
              );
              await _loadState();
            },
            icon: const Icon(Icons.tune_rounded, color: FameTheme.accentGold),
          ),
        ],
      ),
      body: Column(
        children: [
          if (bannerText.trim().isNotEmpty)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.fromLTRB(14, 4, 14, 6),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: _remoteConfig.maintenanceMode
                    ? FameTheme.danger.withValues(alpha: 0.2)
                    : FameTheme.accentViolet.withValues(alpha: 0.2),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: _remoteConfig.maintenanceMode
                      ? FameTheme.danger.withValues(alpha: 0.5)
                      : FameTheme.accentViolet.withValues(alpha: 0.5),
                ),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      bannerText,
                      style: const TextStyle(color: FameTheme.ink, fontSize: 12),
                    ),
                  ),
                  if (!_remoteConfig.maintenanceMode)
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      onPressed: () => setState(() => _bannerDismissed = true),
                      icon: const Icon(Icons.close_rounded, size: 16, color: FameTheme.muted),
                    ),
                ],
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Row(
              children: [
                _chip(_GenderFilter.all, 'All (8)'),
                const SizedBox(width: 8),
                _chip(_GenderFilter.female, 'Female (4)'),
                const SizedBox(width: 8),
                _chip(_GenderFilter.male, 'Male (4)'),
              ],
            ),
          ),
          Expanded(
            child: GridView.builder(
              padding: const EdgeInsets.all(14),
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                mainAxisExtent: MediaQuery.textScalerOf(context).scale(14) > 18 ? 292 : 256,
                crossAxisSpacing: 12,
                mainAxisSpacing: 12,
              ),
              itemCount: chars.length,
              itemBuilder: (_, index) => _CharacterCard(
                character: chars[index],
                onTap: () => _showCharacterSheet(chars[index]),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _chip(_GenderFilter value, String label) {
    final selected = _filter == value;
    return ChoiceChip(
      selected: selected,
      label: Text(label),
      selectedColor: FameTheme.accentViolet.withValues(alpha: 0.28),
      backgroundColor: FameTheme.surface,
      labelStyle: TextStyle(
        color: selected ? FameTheme.ink : FameTheme.muted,
        fontSize: 12,
        fontWeight: selected ? FontWeight.w700 : FontWeight.w400,
      ),
      onSelected: (_) => setState(() => _filter = value),
    );
  }
}

class _CharacterCard extends StatelessWidget {
  const _CharacterCard({
    required this.character,
    required this.onTap,
  });

  final CharacterProfile character;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final accent = Color(character.accentColorValue);
    return GestureDetector(
      onTap: onTap,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(20),
        child: Stack(
          fit: StackFit.expand,
          children: [
            Image.asset(
              character.portraitAsset,
              cacheWidth: 420,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => Container(color: FameTheme.surfaceAlt),
            ),
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Color(0x22000000),
                    Color(0x00000000),
                    Color(0xE60C0D14),
                  ],
                ),
              ),
            ),
            Positioned(
              top: 10,
              left: 10,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: const Color(0xBB0C0D14),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: accent.withValues(alpha: 0.7)),
                ),
                child: Text(
                  '${character.voiceName} · ${character.voiceStyle}',
                  style: TextStyle(
                    color: accent,
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
            Positioned(
              left: 12,
              right: 12,
              bottom: 12,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${character.name}, ${character.age}',
                    style: const TextStyle(
                      color: FameTheme.ink,
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  Text(
                    character.languages.join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: FameTheme.muted, fontSize: 11),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Bond ${character.relationshipBond}/100',
                          style: TextStyle(
                            color: accent,
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.all(7),
                        decoration: const BoxDecoration(
                          color: FameTheme.success,
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.call_rounded,
                          color: FameTheme.bg,
                          size: 16,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

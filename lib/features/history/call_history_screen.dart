import 'package:flutter/material.dart';

import '../../core/auth/auth_service.dart';
import '../../core/persistence/fame_database.dart';
import '../../core/theme/fame_theme.dart';
import '../../domain/engine/character_roster.dart';

/// Call history & memory control screen guided by Exa UX research:
/// Every stored memory is readable in plain text and individually deletable
/// with a confirmation dialog quoting the full entry.
class CallHistoryScreen extends StatefulWidget {
  const CallHistoryScreen({super.key});

  @override
  State<CallHistoryScreen> createState() => _CallHistoryScreenState();
}

class _CallHistoryScreenState extends State<CallHistoryScreen> {
  final TextEditingController _searchCtrl = TextEditingController();
  List<CallHistoryRecord> _calls = const <CallHistoryRecord>[];
  String _query = '';
  bool _loading = true;
  String? _loadError;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _loadError = null;
    });
    try {
      final rows = await FameDatabase.instance.listCalls(
        AuthService.instance.requireCurrentUid(),
        limit: 100,
      );
      if (!mounted) return;
      setState(() {
        _calls = rows;
        _loading = false;
      });
    } on Object catch (_) {
      if (!mounted) return;
      setState(() {
        _loadError = 'Could not load call history from local storage.';
        _loading = false;
      });
    }
  }

  Future<void> _confirmDelete(CallHistoryRecord record) async {
    final id = record.id;
    if (id == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Forget this memory?'),
        content: Text(
          '"${record.summary}"\n\nThis memory will be permanently removed from your device.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: FameTheme.danger),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await FameDatabase.instance.deleteCall(AuthService.instance.requireCurrentUid(), id);
    await _load();
  }

  String _formatDuration(int sec) {
    final m = sec ~/ 60;
    final s = (sec % 60).toString().padLeft(2, '0');
    return '${m}m ${s}s';
  }

  String _formatDate(int ms) {
    final dt = DateTime.fromMillisecondsSinceEpoch(ms);
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    return '${dt.day}/${dt.month}/${dt.year} · $hh:$mm';
  }

  @override
  Widget build(BuildContext context) {
    final q = _query.trim().toLowerCase();
    final filtered = _calls.where((c) {
      if (q.isEmpty) return true;
      final ch = CharacterRoster.byId(c.characterId);
      return ch.name.toLowerCase().contains(q) ||
          c.summary.toLowerCase().contains(q) ||
          c.modelId.toLowerCase().contains(q);
    }).toList();

    return Scaffold(
      appBar: AppBar(title: const Text('Call History & Memories')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: TextField(
              controller: _searchCtrl,
              onChanged: (v) => setState(() => _query = v),
              decoration: InputDecoration(
                hintText: 'Search by character or memory...',
                prefixIcon: const Icon(Icons.search_rounded),
                filled: true,
                fillColor: FameTheme.surface,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _loadError != null
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(_loadError!, textAlign: TextAlign.center, style: const TextStyle(color: FameTheme.danger)),
                              const SizedBox(height: 12),
                              FilledButton.icon(onPressed: _load, icon: const Icon(Icons.refresh_rounded), label: const Text('Retry')),
                            ],
                          ),
                        ),
                      )
                    : filtered.isEmpty
                    ? const Center(
                        child: Padding(
                          padding: EdgeInsets.all(24),
                          child: Text(
                            'No saved call memories yet. Calls longer than 5 seconds appear here automatically.',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: FameTheme.muted, fontSize: 13),
                          ),
                        ),
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.all(14),
                        itemCount: filtered.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 10),
                        itemBuilder: (_, idx) {
                          final record = filtered[idx];
                          final ch = CharacterRoster.byId(record.characterId);
                          return Card(
                            child: ListTile(
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 8,
                              ),
                              leading: CircleAvatar(
                                radius: 22,
                                backgroundImage: AssetImage(ch.portraitAsset),
                              ),
                              title: Text(
                                '${ch.name} · ${_formatDuration(record.durationSec)}',
                                style: const TextStyle(fontWeight: FontWeight.w700),
                              ),
                              subtitle: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const SizedBox(height: 4),
                                  Text(
                                    record.summary,
                                    maxLines: 3,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 12),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    '${_formatDate(record.createdAtMs)} · ${record.modelId}',
                                    style: const TextStyle(
                                      color: FameTheme.muted,
                                      fontSize: 10,
                                    ),
                                  ),
                                ],
                              ),
                              trailing: IconButton(
                                tooltip: 'Delete memory',
                                onPressed: () => _confirmDelete(record),
                                icon: const Icon(
                                  Icons.delete_outline_rounded,
                                  color: FameTheme.danger,
                                ),
                              ),
                            ),
                          );
                        },
                      ),
          ),
        ],
      ),
    );
  }
}

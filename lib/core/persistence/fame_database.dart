import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

class CallHistoryRecord {
  const CallHistoryRecord({
    this.id,
    required this.characterId,
    required this.modelId,
    required this.summary,
    required this.durationSec,
    required this.createdAtMs,
  });

  final int? id;
  final String characterId;
  final String modelId;
  final String summary;
  final int durationSec;
  final int createdAtMs;

  Map<String, Object?> toMap() => <String, Object?>{
        if (id != null) 'id': id,
        'character_id': characterId,
        'model_id': modelId,
        'summary': summary,
        'duration_sec': durationSec,
        'created_at_ms': createdAtMs,
      };

  static CallHistoryRecord fromMap(Map<String, Object?> map) {
    return CallHistoryRecord(
      id: map['id'] as int?,
      characterId: (map['character_id'] as String?) ?? '',
      modelId: (map['model_id'] as String?) ?? 'gemini-4-live',
      summary: (map['summary'] as String?) ?? '',
      durationSec: (map['duration_sec'] as int?) ?? 0,
      createdAtMs: (map['created_at_ms'] as int?) ?? 0,
    );
  }
}

class UserProfilePrefs {
  const UserProfilePrefs({
    this.displayName = '',
    this.preferredLanguage = 'Roman Urdu',
    this.callVibe = 'Friendly Chat',
    this.voicePreference = 'All',
    this.privacyAccepted = false,
    this.onboardingCompleted = false,
  });

  final String displayName;
  final String preferredLanguage;
  final String callVibe;
  final String voicePreference;
  final bool privacyAccepted;
  final bool onboardingCompleted;

  UserProfilePrefs copyWith({
    String? displayName,
    String? preferredLanguage,
    String? callVibe,
    String? voicePreference,
    bool? privacyAccepted,
    bool? onboardingCompleted,
  }) {
    return UserProfilePrefs(
      displayName: displayName ?? this.displayName,
      preferredLanguage: preferredLanguage ?? this.preferredLanguage,
      callVibe: callVibe ?? this.callVibe,
      voicePreference: voicePreference ?? this.voicePreference,
      privacyAccepted: privacyAccepted ?? this.privacyAccepted,
      onboardingCompleted: onboardingCompleted ?? this.onboardingCompleted,
    );
  }

  Map<String, Object> toMap() => <String, Object>{
        'id': 1,
        'display_name': displayName,
        'preferred_language': preferredLanguage,
        'call_vibe': callVibe,
        'voice_preference': voicePreference,
        'privacy_accepted': privacyAccepted ? 1 : 0,
        'onboarding_completed': onboardingCompleted ? 1 : 0,
      };

  static UserProfilePrefs fromMap(Map<String, Object?> map) {
    return UserProfilePrefs(
      displayName: (map['display_name'] as String?) ?? '',
      preferredLanguage: (map['preferred_language'] as String?) ?? 'Roman Urdu',
      callVibe: (map['call_vibe'] as String?) ?? 'Friendly Chat',
      voicePreference: (map['voice_preference'] as String?) ?? 'All',
      privacyAccepted: ((map['privacy_accepted'] as int?) ?? 0) == 1,
      onboardingCompleted: ((map['onboarding_completed'] as int?) ?? 0) == 1,
    );
  }
}

/// Local SQLite repository for Fame character bond scores (0-100),
/// call history summaries, and post-auth user onboarding preferences.
class FameDatabase {
  FameDatabase._();

  static final FameDatabase instance = FameDatabase._();

  static const int _schemaVersion = 2;
  static const String _dbName = 'fame_local.db';

  Database? _db;

  Future<void> _createUserProfileTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS user_profile (
        id INTEGER PRIMARY KEY CHECK (id = 1),
        display_name TEXT NOT NULL DEFAULT '',
        preferred_language TEXT NOT NULL DEFAULT 'Roman Urdu',
        call_vibe TEXT NOT NULL DEFAULT 'Friendly Chat',
        voice_preference TEXT NOT NULL DEFAULT 'All',
        privacy_accepted INTEGER NOT NULL DEFAULT 0,
        onboarding_completed INTEGER NOT NULL DEFAULT 0
      )
    ''');
  }

  Future<Database> get database async {
    final existing = _db;
    if (existing != null) return existing;
    final dbDir = await getDatabasesPath();
    final dbPath = p.join(dbDir, _dbName);
    final opened = await openDatabase(
      dbPath,
      version: _schemaVersion,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE character_bonds (
            character_id TEXT PRIMARY KEY,
            bond_score INTEGER NOT NULL DEFAULT 10,
            updated_at_ms INTEGER NOT NULL
          )
        ''');
        await db.execute('''
          CREATE TABLE call_history (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            character_id TEXT NOT NULL,
            model_id TEXT NOT NULL,
            summary TEXT NOT NULL,
            duration_sec INTEGER NOT NULL DEFAULT 0,
            created_at_ms INTEGER NOT NULL
          )
        ''');
        await db.execute(
          'CREATE INDEX idx_call_history_char_time ON call_history (character_id, created_at_ms DESC)',
        );
        await _createUserProfileTable(db);
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) {
          await _createUserProfileTable(db);
        }
      },
    );
    _db = opened;
    return opened;
  }

  Future<UserProfilePrefs> getUserProfile() async {
    final db = await database;
    final rows = await db.query(
      'user_profile',
      where: 'id = 1',
      limit: 1,
    );
    if (rows.isEmpty) return const UserProfilePrefs();
    return UserProfilePrefs.fromMap(rows.first);
  }

  Future<void> saveUserProfile(UserProfilePrefs prefs) async {
    final db = await database;
    await db.insert(
      'user_profile',
      prefs.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<int> getBond(String characterId) async {
    final db = await database;
    final rows = await db.query(
      'character_bonds',
      columns: <String>['bond_score'],
      where: 'character_id = ?',
      whereArgs: <Object>[characterId],
      limit: 1,
    );
    if (rows.isEmpty) return 10;
    return (rows.first['bond_score'] as int?) ?? 10;
  }

  Future<int> updateBond(String characterId, int delta) async {
    final db = await database;
    final current = await getBond(characterId);
    final next = (current + delta).clamp(0, 100);
    await db.insert(
      'character_bonds',
      <String, Object>{
        'character_id': characterId,
        'bond_score': next,
        'updated_at_ms': DateTime.now().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    return next;
  }

  Future<Map<String, int>> allBonds() async {
    final db = await database;
    final rows = await db.query('character_bonds');
    final result = <String, int>{};
    for (final row in rows) {
      final id = row['character_id'] as String?;
      if (id != null) {
        result[id] = (row['bond_score'] as int?) ?? 10;
      }
    }
    return result;
  }

  Future<int> insertCall(CallHistoryRecord record) async {
    final db = await database;
    return db.insert('call_history', record.toMap());
  }

  Future<int> deleteCall(int id) async {
    final db = await database;
    return db.delete(
      'call_history',
      where: 'id = ?',
      whereArgs: <Object>[id],
    );
  }

  Future<List<String>> recentMemoriesFor(
    String characterId, {
    int limit = 6,
  }) async {
    final db = await database;
    final rows = await db.query(
      'call_history',
      columns: <String>['summary'],
      where: 'character_id = ?',
      whereArgs: <Object>[characterId],
      orderBy: 'created_at_ms DESC',
      limit: limit,
    );
    return rows
        .map((r) => (r['summary'] as String?) ?? '')
        .where((s) => s.trim().isNotEmpty)
        .toList();
  }

  Future<List<CallHistoryRecord>> listCalls({int limit = 50}) async {
    final db = await database;
    final rows = await db.query(
      'call_history',
      orderBy: 'created_at_ms DESC',
      limit: limit,
    );
    return rows.map(CallHistoryRecord.fromMap).toList();
  }

  Future<void> clearAllHistory() async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.delete('call_history');
      await txn.delete('character_bonds');
    });
  }

  Future<void> close() async {
    final existing = _db;
    if (existing != null) {
      await existing.close();
      _db = null;
    }
  }
}

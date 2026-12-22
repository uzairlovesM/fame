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
  static const String currentPrivacyPolicyVersion = '2026-12-22-v1';
  const UserProfilePrefs({
    this.displayName = '',
    this.preferredLanguage = 'Roman Urdu',
    this.callVibe = 'Friendly Chat',
    this.voicePreference = 'All',
    this.privacyAccepted = false,
    this.privacyPolicyVersion = '',
    this.privacyAcceptedAtMs,
    this.onboardingCompleted = false,
    this.autoBargeIn = false,
  });

  final String displayName;
  final String preferredLanguage;
  final String callVibe;
  final String voicePreference;
  final bool privacyAccepted;
  final String privacyPolicyVersion;
  final int? privacyAcceptedAtMs;
  final bool onboardingCompleted;
  final bool autoBargeIn;

  bool hasCurrentPrivacyConsent(String requiredVersion) =>
      privacyAccepted &&
      privacyPolicyVersion == requiredVersion &&
      privacyAcceptedAtMs != null &&
      privacyAcceptedAtMs! > 0;

  UserProfilePrefs copyWith({
    String? displayName,
    String? preferredLanguage,
    String? callVibe,
    String? voicePreference,
    bool? privacyAccepted,
    String? privacyPolicyVersion,
    int? privacyAcceptedAtMs,
    bool clearPrivacyAcceptedAt = false,
    bool? onboardingCompleted,
    bool? autoBargeIn,
  }) => UserProfilePrefs(
        displayName: displayName ?? this.displayName,
        preferredLanguage: preferredLanguage ?? this.preferredLanguage,
        callVibe: callVibe ?? this.callVibe,
        voicePreference: voicePreference ?? this.voicePreference,
        privacyAccepted: privacyAccepted ?? this.privacyAccepted,
        privacyPolicyVersion: privacyPolicyVersion ?? this.privacyPolicyVersion,
        privacyAcceptedAtMs: clearPrivacyAcceptedAt
            ? null
            : (privacyAcceptedAtMs ?? this.privacyAcceptedAtMs),
        onboardingCompleted: onboardingCompleted ?? this.onboardingCompleted,
        autoBargeIn: autoBargeIn ?? this.autoBargeIn,
      );

  Map<String, Object?> toMap() => <String, Object?>{
        'display_name': displayName,
        'preferred_language': preferredLanguage,
        'call_vibe': callVibe,
        'voice_preference': voicePreference,
        'privacy_accepted': privacyAccepted ? 1 : 0,
        'privacy_policy_version': privacyPolicyVersion,
        'privacy_accepted_at_ms': privacyAcceptedAtMs,
        'onboarding_completed': onboardingCompleted ? 1 : 0,
        'auto_barge_in': autoBargeIn ? 1 : 0,
      };

  static UserProfilePrefs fromMap(Map<String, Object?> map) {
    return UserProfilePrefs(
      displayName: (map['display_name'] as String?) ?? '',
      preferredLanguage: (map['preferred_language'] as String?) ?? 'Roman Urdu',
      callVibe: (map['call_vibe'] as String?) ?? 'Friendly Chat',
      voicePreference: (map['voice_preference'] as String?) ?? 'All',
      privacyAccepted: ((map['privacy_accepted'] as int?) ?? 0) == 1,
      privacyPolicyVersion: (map['privacy_policy_version'] as String?) ?? '',
      privacyAcceptedAtMs: map['privacy_accepted_at_ms'] as int?,
      onboardingCompleted: ((map['onboarding_completed'] as int?) ?? 0) == 1,
      autoBargeIn: ((map['auto_barge_in'] as int?) ?? 0) == 1,
    );
  }
}

/// Account-scoped SQLite repository. Pre-account tables are renamed to
/// legacy_* during migration and intentionally never queried by normal APIs.
class FameDatabase {
  FameDatabase._();

  static final FameDatabase instance = FameDatabase._();

  static const int _schemaVersion = 4;
  static const String _dbName = 'fame_local.db';

  Database? _db;

  static String _uid(String value) {
    final uid = value.trim();
    if (uid.isEmpty) throw ArgumentError.value(value, 'userId', 'Firebase UID is required');
    return uid;
  }

  Future<void> _createAccountTables(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS user_profile (
        owner_uid TEXT PRIMARY KEY NOT NULL,
        display_name TEXT NOT NULL DEFAULT '',
        preferred_language TEXT NOT NULL DEFAULT 'Roman Urdu',
        call_vibe TEXT NOT NULL DEFAULT 'Friendly Chat',
        voice_preference TEXT NOT NULL DEFAULT 'All',
        privacy_accepted INTEGER NOT NULL DEFAULT 0,
        privacy_policy_version TEXT NOT NULL DEFAULT '',
        privacy_accepted_at_ms INTEGER,
        onboarding_completed INTEGER NOT NULL DEFAULT 0,
        auto_barge_in INTEGER NOT NULL DEFAULT 0
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS character_bonds (
        owner_uid TEXT NOT NULL,
        character_id TEXT NOT NULL,
        bond_score INTEGER NOT NULL DEFAULT 10,
        updated_at_ms INTEGER NOT NULL,
        PRIMARY KEY (owner_uid, character_id)
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS call_history (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        owner_uid TEXT NOT NULL,
        character_id TEXT NOT NULL,
        model_id TEXT NOT NULL,
        summary TEXT NOT NULL,
        duration_sec INTEGER NOT NULL DEFAULT 0,
        created_at_ms INTEGER NOT NULL
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_call_history_owner_char_time ON call_history (owner_uid, character_id, created_at_ms DESC)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_call_history_owner_time ON call_history (owner_uid, created_at_ms DESC)',
    );
  }

  Future<void> _quarantineLegacyTables(DatabaseExecutor db) async {
    final tables = <String>[
      'character_bonds',
      'call_history',
      'user_profile',
    ];
    for (final table in tables) {
      final legacy = 'legacy_$table';
      final currentExists = await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type='table' AND name=?",
        <Object>[table],
      );
      final legacyExists = await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type='table' AND name=?",
        <Object>[legacy],
      );
      if (currentExists.isNotEmpty && legacyExists.isEmpty) {
        await db.execute('ALTER TABLE "$table" RENAME TO "$legacy"');
      }
    }
  }

  Future<Database> get database async {
    final existing = _db;
    if (existing != null) return existing;
    final dbDir = await getDatabasesPath();
    final dbPath = p.join(dbDir, _dbName);
    final opened = await openDatabase(
      dbPath,
      version: _schemaVersion,
      onCreate: (db, version) async => _createAccountTables(db),
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 3) {
          await _quarantineLegacyTables(db);
          await _createAccountTables(db);
        }
        if (oldVersion < 4) {
          final cols = await db.rawQuery('PRAGMA table_info(user_profile)');
          final hasAutoBargeIn = cols.any((c) => c['name'] == 'auto_barge_in');
          if (!hasAutoBargeIn) {
            await db.execute(
              'ALTER TABLE user_profile ADD COLUMN auto_barge_in INTEGER NOT NULL DEFAULT 0',
            );
          }
        }
      },
    );
    _db = opened;
    return opened;
  }

  Future<UserProfilePrefs> getUserProfile(String userId) async {
    final db = await database;
    final rows = await db.query(
      'user_profile',
      where: 'owner_uid = ?',
      whereArgs: <Object>[_uid(userId)],
      limit: 1,
    );
    if (rows.isEmpty) return const UserProfilePrefs();
    return UserProfilePrefs.fromMap(rows.first);
  }

  Future<void> saveUserProfile(String userId, UserProfilePrefs prefs) async {
    final db = await database;
    await db.insert(
      'user_profile',
      <String, Object?>{'owner_uid': _uid(userId), ...prefs.toMap()},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<bool> hasCurrentPrivacyConsent(
    String userId, {
    required String policyVersion,
  }) async {
    final prefs = await getUserProfile(userId);
    return prefs.hasCurrentPrivacyConsent(policyVersion);
  }

  Future<int> getBond(String userId, String characterId) async {
    final db = await database;
    final rows = await db.query(
      'character_bonds',
      columns: <String>['bond_score'],
      where: 'owner_uid = ? AND character_id = ?',
      whereArgs: <Object>[_uid(userId), characterId],
      limit: 1,
    );
    if (rows.isEmpty) return 10;
    return (rows.first['bond_score'] as int?) ?? 10;
  }

  Future<int> updateBond(
    String userId,
    String characterId,
    int delta, {
    int initialScore = 10,
  }) async {
    final db = await database;
    final owner = _uid(userId);
    return db.transaction((txn) async {
      final rows = await txn.query(
        'character_bonds',
        columns: <String>['bond_score'],
        where: 'owner_uid = ? AND character_id = ?',
        whereArgs: <Object>[owner, characterId],
        limit: 1,
      );
      final current = rows.isEmpty
          ? initialScore.clamp(0, 100).toInt()
          : (rows.first['bond_score'] as int? ?? initialScore);
      final next = (current + delta).clamp(0, 100).toInt();
      await txn.insert(
        'character_bonds',
        <String, Object>{
          'owner_uid': owner,
          'character_id': characterId,
          'bond_score': next,
          'updated_at_ms': DateTime.now().millisecondsSinceEpoch,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      return next;
    });
  }

  Future<Map<String, int>> allBonds(String userId) async {
    final db = await database;
    final rows = await db.query(
      'character_bonds',
      where: 'owner_uid = ?',
      whereArgs: <Object>[_uid(userId)],
    );
    final result = <String, int>{};
    for (final row in rows) {
      final id = row['character_id'] as String?;
      if (id != null) result[id] = (row['bond_score'] as int?) ?? 10;
    }
    return result;
  }

  Future<int> insertCall(String userId, CallHistoryRecord record) async {
    final db = await database;
    return db.insert(
      'call_history',
      <String, Object?>{'owner_uid': _uid(userId), ...record.toMap()},
    );
  }

  Future<int> deleteCall(String userId, int id) async {
    final db = await database;
    return db.delete(
      'call_history',
      where: 'owner_uid = ? AND id = ?',
      whereArgs: <Object>[_uid(userId), id],
    );
  }

  Future<List<String>> recentMemoriesFor(
    String userId,
    String characterId, {
    int limit = 6,
  }) async {
    final db = await database;
    final rows = await db.query(
      'call_history',
      columns: <String>['summary'],
      where: 'owner_uid = ? AND character_id = ?',
      whereArgs: <Object>[_uid(userId), characterId],
      orderBy: 'created_at_ms DESC',
      limit: limit.clamp(1, 100).toInt(),
    );
    return rows
        .map((r) => (r['summary'] as String?) ?? '')
        .where((s) => s.trim().isNotEmpty)
        .toList();
  }

  Future<List<CallHistoryRecord>> listCalls(
    String userId, {
    int limit = 50,
  }) async {
    final db = await database;
    final rows = await db.query(
      'call_history',
      where: 'owner_uid = ?',
      whereArgs: <Object>[_uid(userId)],
      orderBy: 'created_at_ms DESC',
      limit: limit.clamp(1, 500).toInt(),
    );
    return rows.map(CallHistoryRecord.fromMap).toList();
  }

  Future<void> clearAllHistory(String userId) async {
    final db = await database;
    final owner = _uid(userId);
    await db.transaction((txn) async {
      await txn.delete('call_history', where: 'owner_uid = ?', whereArgs: <Object>[owner]);
      await txn.delete('character_bonds', where: 'owner_uid = ?', whereArgs: <Object>[owner]);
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

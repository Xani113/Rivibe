import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import '../models/music_models.dart';
import 'seed_catalog.dart';

class AccountAuthException implements Exception {
  const AccountAuthException(this.message);
  final String message;

  @override
  String toString() => message;
}

@immutable
class AccountSnapshot {
  const AccountSnapshot({
    required this.tasteProfile,
    required this.playlists,
    required this.tracks,
    required this.updatedAtMs,
  });

  final TasteProfile tasteProfile;
  final List<Playlist> playlists;
  final List<Track> tracks;
  final int updatedAtMs;
}

class AccountDb {
  AccountDb({bool forceInMemory = false}) : _useMemoryOnly = forceInMemory;

  AccountDb.inMemory() : _useMemoryOnly = true;

  static const _dbName = 'rivibe_accounts.db';
  final bool _useMemoryOnly;

  Database? _db;
  Completer<Database>? _openCompleter;

  // In-memory store for widget/unit tests when sqflite plugin isn't registered.
  final Map<String, _MemoryUserRecord> _memUsersByEmail = {};
  final Map<String, AccountSnapshot> _memSnapshots = {};

  static String _generateSalt() {
    final rng = Random.secure();
    final bytes = List<int>.generate(16, (_) => rng.nextInt(256));
    return base64UrlEncode(bytes);
  }

  static String _hashPassword(String password, String salt) {
    final key = utf8.encode(salt);
    List<int> digestBytes = utf8.encode('$salt:$password');
    final hmac = Hmac(sha256, key);
    for (var i = 0; i < 2500; i++) {
      digestBytes = hmac.convert(digestBytes).bytes;
    }
    return base64UrlEncode(digestBytes);
  }

  static bool _constantTimeEquals(String a, String b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return diff == 0;
  }

  Future<Database> _getDb() async {
    if (_db != null) return _db!;
    if (_openCompleter != null) return _openCompleter!.future;
    final completer = Completer<Database>();
    _openCompleter = completer;
    try {
      final dir = await getApplicationDocumentsDirectory();
      final dbPath = p.join(dir.path, _dbName);
      final db = await openDatabase(
        dbPath,
        version: 1,
        onConfigure: (db) async {
          await db.execute('PRAGMA foreign_keys = ON');
        },
        onCreate: (db, _) async {
          await db.execute('''
            CREATE TABLE users(
              id TEXT PRIMARY KEY,
              email TEXT NOT NULL UNIQUE,
              display_name TEXT NOT NULL,
              password_hash TEXT NOT NULL,
              salt TEXT NOT NULL,
              created_at INTEGER NOT NULL
            )
          ''');
          await db.execute('''
            CREATE TABLE account_snapshots(
              user_id TEXT PRIMARY KEY,
              taste_json TEXT NOT NULL,
              playlists_json TEXT NOT NULL,
              tracks_json TEXT NOT NULL,
              updated_at INTEGER NOT NULL,
              FOREIGN KEY(user_id) REFERENCES users(id) ON DELETE CASCADE
            )
          ''');
        },
      );
      _db = db;
      completer.complete(db);
      return db;
    } catch (e, st) {
      _openCompleter = null;
      completer.completeError(e, st);
      rethrow;
    }
  }

  Future<UserAccount> signUp({
    required String displayName,
    required String email,
    required String password,
    String? preferredId,
  }) async {
    final normEmail = email.trim().toLowerCase();
    final cleanName = displayName.trim();
    if (cleanName.isEmpty) {
      throw const AccountAuthException('Display name is required.');
    }
    if (!normEmail.contains('@') || !normEmail.contains('.')) {
      throw const AccountAuthException('Enter a valid email address.');
    }
    if (password.length < 6) {
      throw const AccountAuthException('Password must be at least 6 characters.');
    }

    final salt = _generateSalt();
    final hash = _hashPassword(password, salt);
    final now = DateTime.now().millisecondsSinceEpoch;
    final id = preferredId ?? 'usr-$now-${Random.secure().nextInt(99999)}';

    if (_useMemoryOnly) {
      if (_memUsersByEmail.containsKey(normEmail)) {
        throw const AccountAuthException('An account with that email already exists.');
      }
      final account = UserAccount(
        id: id,
        email: normEmail,
        displayName: cleanName,
        createdAtMs: now,
      );
      _memUsersByEmail[normEmail] = _MemoryUserRecord(
        account: account,
        salt: salt,
        passwordHash: hash,
      );
      return account;
    }

    final db = await _getDb();
    final existing = await db.query(
      'users',
      columns: ['id'],
      where: 'email = ?',
      whereArgs: [normEmail],
      limit: 1,
    );
    if (existing.isNotEmpty) {
      throw const AccountAuthException('An account with that email already exists.');
    }

    await db.insert('users', {
      'id': id,
      'email': normEmail,
      'display_name': cleanName,
      'password_hash': hash,
      'salt': salt,
      'created_at': now,
    });

    return UserAccount(
      id: id,
      email: normEmail,
      displayName: cleanName,
      createdAtMs: now,
    );
  }

  Future<UserAccount> login({
    required String email,
    required String password,
  }) async {
    final normEmail = email.trim().toLowerCase();
    if (normEmail.isEmpty || password.isEmpty) {
      throw const AccountAuthException('Email and password are required.');
    }

    if (_useMemoryOnly) {
      final rec = _memUsersByEmail[normEmail];
      if (rec == null) {
        throw AccountAuthException(
          'No account found for "$normEmail" on this device. Uninstalling deletes local-only accounts—create an account, restore a recovery file, or connect a Sync Server.',
        );
      }
      if (!_constantTimeEquals(_hashPassword(password, rec.salt), rec.passwordHash)) {
        throw const AccountAuthException('Incorrect password.');
      }
      return rec.account;
    }

    final db = await _getDb();
    final rows = await db.query(
      'users',
      where: 'email = ?',
      whereArgs: [normEmail],
      limit: 1,
    );
    if (rows.isEmpty) {
      throw AccountAuthException(
        'No account found for "$normEmail" on this device. Uninstalling deletes local-only accounts—create an account, restore a recovery file, or connect a Sync Server.',
      );
    }
    final row = rows.first;
    final salt = row['salt'] as String? ?? '';
    final expectedHash = row['password_hash'] as String? ?? '';
    if (!_constantTimeEquals(_hashPassword(password, salt), expectedHash)) {
      throw const AccountAuthException('Incorrect password.');
    }

    return UserAccount(
      id: row['id'] as String,
      email: row['email'] as String,
      displayName: row['display_name'] as String,
      createdAtMs: (row['created_at'] as num?)?.toInt() ?? 0,
    );
  }

  Future<bool> upsertMirrorUser({
    required UserAccount account,
    required String password,
  }) async {
    final normEmail = account.email.trim().toLowerCase();
    final salt = _generateSalt();
    final hash = _hashPassword(password, salt);

    if (_useMemoryOnly) {
      final existingByEmail = _memUsersByEmail[normEmail];
      final migrated =
          existingByEmail != null && existingByEmail.account.id != account.id;
      if (migrated) {
        final oldSnap = _memSnapshots.remove(existingByEmail.account.id);
        if (oldSnap != null && !_memSnapshots.containsKey(account.id)) {
          _memSnapshots[account.id] = oldSnap;
        }
      }
      _memUsersByEmail.removeWhere(
        (key, rec) => rec.account.id == account.id && key != normEmail,
      );
      _memUsersByEmail[normEmail] = _MemoryUserRecord(
        account: account,
        salt: salt,
        passwordHash: hash,
      );
      return migrated;
    }

    final db = await _getDb();
    return db.transaction((txn) async {
      var migrated = false;
      AccountSnapshot? migratedSnapshot;

      final existingByEmail = await txn.query(
        'users',
        columns: ['id'],
        where: 'email = ?',
        whereArgs: [normEmail],
        limit: 1,
      );
      if (existingByEmail.isNotEmpty) {
        final oldId = (existingByEmail.first['id'] ?? '').toString();
        if (oldId.isNotEmpty && oldId != account.id) {
          migrated = true;
          final oldSnapRows = await txn.query(
            'account_snapshots',
            where: 'user_id = ?',
            whereArgs: [oldId],
            limit: 1,
          );
          if (oldSnapRows.isNotEmpty) {
            migratedSnapshot = _decodeSnapshotRow(oldSnapRows.first);
          }
          // Free the UNIQUE email constraint before inserting the cloud user ID.
          await txn.delete('users', where: 'id = ?', whereArgs: [oldId]);
        }
      }

      final updated = await txn.update(
        'users',
        {
          'email': normEmail,
          'display_name': account.displayName,
          'password_hash': hash,
          'salt': salt,
        },
        where: 'id = ?',
        whereArgs: [account.id],
      );
      if (updated == 0) {
        await txn.insert(
          'users',
          {
            'id': account.id,
            'email': normEmail,
            'display_name': account.displayName,
            'password_hash': hash,
            'salt': salt,
            'created_at': account.createdAtMs,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }

      if (migratedSnapshot != null) {
        final existingTargetSnap = await txn.query(
          'account_snapshots',
          columns: ['user_id'],
          where: 'user_id = ?',
          whereArgs: [account.id],
          limit: 1,
        );
        if (existingTargetSnap.isEmpty) {
          await txn.insert(
            'account_snapshots',
            _encodeSnapshotRow(account.id, migratedSnapshot),
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
      }

      return migrated;
    });
  }

  static Map<String, Object?> _encodeSnapshotRow(
    String userId,
    AccountSnapshot snapshot,
  ) {
    return {
      'user_id': userId,
      'taste_json': jsonEncode(snapshot.tasteProfile.toJson()),
      'playlists_json': jsonEncode(
        snapshot.playlists.map((p) => p.toJson()).toList(),
      ),
      'tracks_json': jsonEncode(
        snapshot.tracks.map((t) => t.toJson()).toList(),
      ),
      'updated_at': snapshot.updatedAtMs,
    };
  }

  static AccountSnapshot? _decodeSnapshotRow(Map<String, Object?> row) {
    try {
      final tasteMap =
          jsonDecode(row['taste_json'] as String) as Map<String, dynamic>;
      final plList = jsonDecode(row['playlists_json'] as String) as List<dynamic>;
      final trList = jsonDecode(row['tracks_json'] as String) as List<dynamic>;
      final playlists = plList
          .whereType<Map>()
          .map((m) => Playlist.fromJson(Map<String, dynamic>.from(m)))
          .toList(growable: false);
      final tracks = trList
          .whereType<Map>()
          .map((m) => Track.fromJson(Map<String, dynamic>.from(m)))
          .toList(growable: false);
      return AccountSnapshot(
        tasteProfile: TasteProfile.fromJson(tasteMap),
        playlists: playlists.isNotEmpty ? playlists : defaultPlaylists,
        tracks: tracks,
        updatedAtMs: (row['updated_at'] as num?)?.toInt() ?? 0,
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> saveSnapshot({
    required String userId,
    required TasteProfile tasteProfile,
    required List<Playlist> playlists,
    required List<Track> tracks,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final snap = AccountSnapshot(
      tasteProfile: tasteProfile,
      playlists: playlists,
      tracks: tracks,
      updatedAtMs: now,
    );

    if (_useMemoryOnly) {
      _memSnapshots[userId] = snap;
      return;
    }

    final db = await _getDb();
    await db.insert(
      'account_snapshots',
      _encodeSnapshotRow(userId, snap),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<AccountSnapshot?> loadSnapshot(String userId) async {
    if (_useMemoryOnly) {
      return _memSnapshots[userId];
    }

    final db = await _getDb();
    final rows = await db.query(
      'account_snapshots',
      where: 'user_id = ?',
      whereArgs: [userId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return _decodeSnapshotRow(rows.first);
  }

  Future<Map<String, dynamic>> exportVaultMap() async {
    final entries = <Map<String, dynamic>>[];

    if (_useMemoryOnly) {
      for (final rec in _memUsersByEmail.values) {
        final snap = _memSnapshots[rec.account.id];
        entries.add({
          'id': rec.account.id,
          'email': rec.account.email,
          'displayName': rec.account.displayName,
          'passwordHash': rec.passwordHash,
          'salt': rec.salt,
          'createdAtMs': rec.account.createdAtMs,
          if (snap != null)
            'snapshot': {
              'tasteProfile': snap.tasteProfile.toJson(),
              'playlists': snap.playlists.map((p) => p.toJson()).toList(),
              'tracks': snap.tracks.map((t) => t.toJson()).toList(),
              'updatedAtMs': snap.updatedAtMs,
            },
        });
      }
      return {
        'schema': 'rivibe_accounts_vault_v1',
        'version': 1,
        'exportedAtMs': DateTime.now().millisecondsSinceEpoch,
        'accounts': entries,
      };
    }

    final db = await _getDb();
    final userRows = await db.query('users');
    for (final row in userRows) {
      final userId = (row['id'] ?? '').toString();
      final snap = await loadSnapshot(userId);
      entries.add({
        'id': userId,
        'email': (row['email'] ?? '').toString(),
        'displayName': (row['display_name'] ?? '').toString(),
        'passwordHash': (row['password_hash'] ?? '').toString(),
        'salt': (row['salt'] ?? '').toString(),
        'createdAtMs': (row['created_at'] as num?)?.toInt() ?? 0,
        if (snap != null)
          'snapshot': {
            'tasteProfile': snap.tasteProfile.toJson(),
            'playlists': snap.playlists.map((p) => p.toJson()).toList(),
            'tracks': snap.tracks.map((t) => t.toJson()).toList(),
            'updatedAtMs': snap.updatedAtMs,
          },
      });
    }

    return {
      'schema': 'rivibe_accounts_vault_v1',
      'version': 1,
      'exportedAtMs': DateTime.now().millisecondsSinceEpoch,
      'accounts': entries,
    };
  }

  Future<int> importVaultMap(Map<String, dynamic> decoded) async {
    final List<dynamic> rawAccounts;
    if (decoded['schema'] == 'rivibe_accounts_vault_v1') {
      rawAccounts = decoded['accounts'] as List<dynamic>? ?? const [];
    } else if (decoded['accountsVault'] is Map<String, dynamic>) {
      rawAccounts =
          (decoded['accountsVault'] as Map<String, dynamic>)['accounts'] as List<dynamic>? ??
              const [];
    } else {
      throw const AccountAuthException('Selected file does not contain a RiVibe account vault.');
    }

    var restored = 0;
    for (final item in rawAccounts) {
      if (item is! Map) continue;
      final map = Map<String, dynamic>.from(item);
      final id = (map['id'] ?? '').toString().trim();
      final email = (map['email'] ?? '').toString().trim().toLowerCase();
      final displayName = (map['displayName'] ?? '').toString().trim();
      final passwordHash = (map['passwordHash'] ?? '').toString();
      final salt = (map['salt'] ?? '').toString();
      final createdAtMs = (map['createdAtMs'] as num?)?.toInt() ?? 0;
      if (id.isEmpty || email.isEmpty || passwordHash.isEmpty || salt.isEmpty) continue;

      final account = UserAccount(
        id: id,
        email: email,
        displayName: displayName.isEmpty ? email.split('@').first : displayName,
        createdAtMs: createdAtMs,
      );

      if (_useMemoryOnly) {
        _memUsersByEmail[email] = _MemoryUserRecord(
          account: account,
          salt: salt,
          passwordHash: passwordHash,
        );
      } else {
        final db = await _getDb();
        await db.insert(
          'users',
          {
            'id': id,
            'email': email,
            'display_name': account.displayName,
            'password_hash': passwordHash,
            'salt': salt,
            'created_at': createdAtMs,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }

      final rawSnap = map['snapshot'];
      if (rawSnap is Map) {
        final snapMap = Map<String, dynamic>.from(rawSnap);
        final taste = TasteProfile.fromJson(
          snapMap['tasteProfile'] is Map
              ? Map<String, dynamic>.from(snapMap['tasteProfile'] as Map)
              : const {},
        );
        final pls = (snapMap['playlists'] as List<dynamic>? ?? const [])
            .whereType<Map>()
            .map((m) => Playlist.fromJson(Map<String, dynamic>.from(m)))
            .toList(growable: false);
        final tracks = (snapMap['tracks'] as List<dynamic>? ?? const [])
            .whereType<Map>()
            .map((m) => Track.fromJson(Map<String, dynamic>.from(m)))
            .toList(growable: false);
        await saveSnapshot(
          userId: id,
          tasteProfile: taste,
          playlists: pls.isNotEmpty ? pls : defaultPlaylists,
          tracks: tracks,
        );
      }
      restored += 1;
    }
    return restored;
  }
}

class _MemoryUserRecord {
  const _MemoryUserRecord({
    required this.account,
    required this.salt,
    required this.passwordHash,
  });

  final UserAccount account;
  final String salt;
  final String passwordHash;
}

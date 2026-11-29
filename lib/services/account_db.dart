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
      if (rec == null ||
          !_constantTimeEquals(_hashPassword(password, rec.salt), rec.passwordHash)) {
        throw const AccountAuthException('Invalid email or password.');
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
      throw const AccountAuthException('Invalid email or password.');
    }
    final row = rows.first;
    final salt = row['salt'] as String? ?? '';
    final expectedHash = row['password_hash'] as String? ?? '';
    if (!_constantTimeEquals(_hashPassword(password, salt), expectedHash)) {
      throw const AccountAuthException('Invalid email or password.');
    }

    return UserAccount(
      id: row['id'] as String,
      email: row['email'] as String,
      displayName: row['display_name'] as String,
      createdAtMs: (row['created_at'] as num?)?.toInt() ?? 0,
    );
  }

  Future<void> upsertMirrorUser({
    required UserAccount account,
    required String password,
  }) async {
    final normEmail = account.email.trim().toLowerCase();
    final salt = _generateSalt();
    final hash = _hashPassword(password, salt);

    if (_useMemoryOnly) {
      _memUsersByEmail[normEmail] = _MemoryUserRecord(
        account: account,
        salt: salt,
        passwordHash: hash,
      );
      return;
    }

    final db = await _getDb();
    await db.insert(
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
      {
        'user_id': userId,
        'taste_json': jsonEncode(tasteProfile.toJson()),
        'playlists_json': jsonEncode(playlists.map((p) => p.toJson()).toList()),
        'tracks_json': jsonEncode(tracks.map((t) => t.toJson()).toList()),
        'updated_at': now,
      },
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
    final row = rows.first;
    try {
      final tasteMap = jsonDecode(row['taste_json'] as String) as Map<String, dynamic>;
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

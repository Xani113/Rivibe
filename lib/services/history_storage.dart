import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import '../models/music_models.dart';

@immutable
class PlayHistoryEntry {
  final int? id;
  final String trackId;
  final String title;
  final String artist;
  final String artworkUrl;
  final int durationSec;
  final int playedAtMs; // epoch ms
  final int listenedSec;
  final String sourceType; // 'stream' | 'local'

  const PlayHistoryEntry({
    this.id,
    required this.trackId,
    required this.title,
    required this.artist,
    required this.artworkUrl,
    required this.durationSec,
    required this.playedAtMs,
    required this.listenedSec,
    required this.sourceType,
  });

  PlayHistoryEntry copyWith({
    int? id,
    String? trackId,
    String? title,
    String? artist,
    String? artworkUrl,
    int? durationSec,
    int? playedAtMs,
    int? listenedSec,
    String? sourceType,
  }) {
    return PlayHistoryEntry(
      id: id ?? this.id,
      trackId: trackId ?? this.trackId,
      title: title ?? this.title,
      artist: artist ?? this.artist,
      artworkUrl: artworkUrl ?? this.artworkUrl,
      durationSec: durationSec ?? this.durationSec,
      playedAtMs: playedAtMs ?? this.playedAtMs,
      listenedSec: listenedSec ?? this.listenedSec,
      sourceType: sourceType ?? this.sourceType,
    );
  }

  Map<String, dynamic> toMap() => {
        if (id != null) 'id': id,
        'trackId': trackId,
        'title': title,
        'artist': artist,
        'artworkUrl': artworkUrl,
        'durationSec': durationSec,
        'playedAtMs': playedAtMs,
        'listenedSec': listenedSec,
        'sourceType': sourceType,
      };

  factory PlayHistoryEntry.fromMap(Map<String, dynamic> m) => PlayHistoryEntry(
        id: (m['id'] as num?)?.toInt(),
        trackId: m['trackId'] as String? ?? '',
        title: m['title'] as String? ?? '',
        artist: m['artist'] as String? ?? '',
        artworkUrl: m['artworkUrl'] as String? ?? '',
        durationSec: (m['durationSec'] as num?)?.toInt() ?? 0,
        playedAtMs: (m['playedAtMs'] as num?)?.toInt() ?? 0,
        listenedSec: (m['listenedSec'] as num?)?.toInt() ?? 0,
        sourceType: m['sourceType'] as String? ?? 'stream',
      );
}

class HistoryStorage {
  HistoryStorage({bool forceInMemory = false}) : _useMemoryOnly = forceInMemory;

  HistoryStorage.inMemory() : _useMemoryOnly = true;

  static const _dbName = 'rivibe_history.db';
  static const _version = 1;
  Database? _db;
  Completer<Database?>? _openCompleter;
  bool _useMemoryOnly;
  final List<PlayHistoryEntry> _memoryEntries = [];
  int _nextMemoryId = 1;
  bool _migrated = false;

  Future<Database?> _getDbOrFallback() async {
    if (_useMemoryOnly) return null;
    if (_db != null) return _db;
    if (_openCompleter != null) return _openCompleter!.future;
    final completer = Completer<Database?>();
    _openCompleter = completer;
    try {
      final dir = await getApplicationDocumentsDirectory();
      final path = p.join(dir.path, _dbName);
      final db = await openDatabase(
        path,
        version: _version,
        onCreate: (db, v) => db.execute('''
          CREATE TABLE play_history (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            trackId TEXT NOT NULL,
            title TEXT NOT NULL,
            artist TEXT NOT NULL,
            artworkUrl TEXT NOT NULL,
            durationSec INTEGER NOT NULL DEFAULT 0,
            playedAtMs INTEGER NOT NULL,
            listenedSec INTEGER NOT NULL DEFAULT 0,
            sourceType TEXT NOT NULL DEFAULT "stream"
          )
        '''),
      );
      _db = db;
      completer.complete(db);
      return db;
    } catch (_) {
      // Fall back to in-memory storage in unit/widget test environments without platform plugins.
      _useMemoryOnly = true;
      _openCompleter = null;
      completer.complete(null);
      return null;
    }
  }

  Future<void> insert(PlayHistoryEntry e) async {
    final d = await _getDbOrFallback();
    if (d == null) {
      final assigned = e.id != null ? e : e.copyWith(id: _nextMemoryId++);
      _memoryEntries.insert(0, assigned);
      _memoryEntries.sort((a, b) => b.playedAtMs.compareTo(a.playedAtMs));
      return;
    }
    final data = e.toMap()..remove('id');
    await d.insert('play_history', data, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<List<PlayHistoryEntry>> fetchAll({int limit = 500}) async {
    final d = await _getDbOrFallback();
    if (d == null) {
      return _memoryEntries.take(limit).toList(growable: false);
    }
    final rows = await d.query(
      'play_history',
      orderBy: 'playedAtMs DESC',
      limit: limit,
    );
    return rows.map(PlayHistoryEntry.fromMap).toList(growable: false);
  }

  Future<List<PlayHistoryEntry>> fetchSince(int sinceMs) async {
    final d = await _getDbOrFallback();
    if (d == null) {
      return _memoryEntries
          .where((e) => e.playedAtMs >= sinceMs)
          .toList(growable: false);
    }
    final rows = await d.query(
      'play_history',
      where: 'playedAtMs >= ?',
      whereArgs: [sinceMs],
      orderBy: 'playedAtMs DESC',
    );
    return rows.map(PlayHistoryEntry.fromMap).toList(growable: false);
  }

  Future<void> deleteEntry(PlayHistoryEntry entry) async {
    final d = await _getDbOrFallback();
    if (d == null) {
      _memoryEntries.removeWhere(
        (e) =>
            (entry.id != null && e.id == entry.id) ||
            (e.trackId == entry.trackId && e.playedAtMs == entry.playedAtMs),
      );
      return;
    }
    if (entry.id != null) {
      await d.delete('play_history', where: 'id = ?', whereArgs: [entry.id]);
    } else {
      await d.delete(
        'play_history',
        where: 'trackId = ? AND playedAtMs = ?',
        whereArgs: [entry.trackId, entry.playedAtMs],
      );
    }
  }

  Future<void> clear() async {
    final d = await _getDbOrFallback();
    if (d == null) {
      _memoryEntries.clear();
      return;
    }
    await d.delete('play_history');
  }

  /// Migrates legacy `TasteProfile.recentTrackIds` into initial ledger rows once when DB is empty.
  Future<bool> migrateFromRecentTracks(List<Track> recentTracks) async {
    if (_migrated || recentTracks.isEmpty) return false;
    _migrated = true;
    final existing = await fetchAll(limit: 1);
    if (existing.isNotEmpty) return false;

    final baseMs = DateTime.now().millisecondsSinceEpoch;
    for (var i = 0; i < recentTracks.length; i++) {
      final t = recentTracks[i];
      if (t.id.isEmpty) continue;
      await insert(
        PlayHistoryEntry(
          trackId: t.id,
          title: t.title,
          artist: t.artist,
          artworkUrl: t.artworkUrl,
          durationSec: t.durationSec,
          playedAtMs: baseMs - ((i + 1) * 60000),
          listenedSec: t.durationSec > 0 ? t.durationSec : 180,
          sourceType: (t.source == MusicProviderId.local ||
                  (t.audioUrl?.startsWith('file:') ?? false) ||
                  (t.audioUrl?.startsWith('content:') ?? false))
              ? 'local'
              : 'stream',
        ),
      );
    }
    return true;
  }
}

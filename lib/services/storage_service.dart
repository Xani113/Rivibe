import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/music_models.dart';
import 'seed_catalog.dart';

class PersistedQueueState {
  const PersistedQueueState({required this.queue, required this.queueIndex});
  final List<Track> queue;
  final int queueIndex;
}

class StorageService {
  StorageService(this._prefs);

  final SharedPreferences _prefs;

  static const _keyTaste = 'rivibe_taste_profile_v1';
  static const _keyVault = 'rivibe_api_vault_v1';
  static const _keyPlaylists = 'rivibe_playlists_v1';
  static const _keyTracks = 'rivibe_saved_tracks_v1';
  static const _keyQueue = 'rivibe_queue_v1';
  static const _keyRecentSearches = 'rivibe_recent_searches_v1';

  TasteProfile loadTasteProfile() {
    try {
      final raw = _prefs.getString(_keyTaste);
      if (raw == null || raw.isEmpty) return const TasteProfile();
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic> && decoded['version'] == 1) {
        return TasteProfile.fromJson(decoded);
      }
    } catch (_) {}
    return const TasteProfile();
  }

  Future<void> saveTasteProfile(TasteProfile profile) async {
    try {
      await _prefs.setString(_keyTaste, jsonEncode(profile.toJson()));
    } catch (_) {}
  }

  ApiVault loadApiVault() {
    try {
      final raw = _prefs.getString(_keyVault);
      if (raw == null || raw.isEmpty) return const ApiVault();
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic> && decoded['version'] == 1) {
        return ApiVault.fromJson(decoded);
      }
    } catch (_) {}
    return const ApiVault();
  }

  Future<void> saveApiVault(ApiVault vault) async {
    try {
      await _prefs.setString(_keyVault, jsonEncode(vault.toJson()));
    } catch (_) {}
  }

  List<Playlist> loadPlaylists() {
    try {
      final raw = _prefs.getString(_keyPlaylists);
      if (raw == null || raw.isEmpty) return defaultPlaylists;
      final decoded = jsonDecode(raw);
      if (decoded is List && decoded.isNotEmpty) {
        return decoded.whereType<Map<String, dynamic>>().map(Playlist.fromJson).toList();
      }
    } catch (_) {}
    return defaultPlaylists;
  }

  Future<void> savePlaylists(List<Playlist> playlists) async {
    try {
      await _prefs.setString(
        _keyPlaylists,
        jsonEncode(playlists.map((p) => p.toJson()).toList()),
      );
    } catch (_) {}
  }

  List<Track> loadSavedTracks() {
    final byId = <String, Track>{for (final t in seedTracks) t.id: t};
    try {
      final raw = _prefs.getString(_keyTracks);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          for (final entry in decoded.whereType<Map<String, dynamic>>()) {
            final t = Track.fromJson(entry);
            if (t.id.isNotEmpty) byId[t.id] = t;
          }
        }
      }
    } catch (_) {}
    return byId.values.toList();
  }

  Future<void> saveTracksCache(List<Track> tracks) async {
    try {
      await _prefs.setString(
        _keyTracks,
        jsonEncode(tracks.take(140).map((t) => t.toJson()).toList()),
      );
    } catch (_) {}
  }

  PersistedQueueState? loadSavedQueue() {
    try {
      final raw = _prefs.getString(_keyQueue);
      if (raw == null || raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return null;
      final rawQueue = decoded['queue'] as List<dynamic>? ?? const [];
      final safeQueue = rawQueue
          .whereType<Map<String, dynamic>>()
          .map(Track.fromJson)
          .where((t) => t.id.isNotEmpty && t.title.isNotEmpty)
          .toList();
      if (safeQueue.isEmpty) return null;
      final idxRaw = (decoded['queueIndex'] as num?)?.toInt() ?? 0;
      final idx = idxRaw >= 0 && idxRaw < safeQueue.length ? idxRaw : 0;
      return PersistedQueueState(queue: safeQueue, queueIndex: idx);
    } catch (_) {
      return null;
    }
  }

  Future<void> saveQueueState(List<Track> queue, int queueIndex) async {
    try {
      final safeIdx = queue.isEmpty ? 0 : queueIndex.clamp(0, queue.length - 1);
      await _prefs.setString(
        _keyQueue,
        jsonEncode({
          'queue': queue.take(100).map((t) => t.toJson()).toList(),
          'queueIndex': safeIdx,
        }),
      );
    } catch (_) {}
  }

  List<String> loadRecentSearches() {
    try {
      final raw = _prefs.getString(_keyRecentSearches);
      if (raw == null || raw.isEmpty) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded
            .map((e) => e.toString())
            .where((q) => q.trim().isNotEmpty)
            .toList();
      }
    } catch (_) {}
    return const [];
  }

  Future<void> saveRecentSearches(List<String> queries) async {
    try {
      await _prefs.setString(_keyRecentSearches, jsonEncode(queries.take(10).toList()));
    } catch (_) {}
  }
}

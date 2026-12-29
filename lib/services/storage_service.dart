import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/music_models.dart';
import 'seed_catalog.dart';

class PersistedQueueState {
  const PersistedQueueState({required this.queue, required this.queueIndex});
  final List<Track> queue;
  final int queueIndex;
}

class BackupImportResult {
  const BackupImportResult({
    required this.playlistCount,
    required this.likedCount,
    required this.trackCount,
    required this.restoredSettings,
    required this.playHistoryCount,
  });

  final int playlistCount;
  final int likedCount;
  final int trackCount;
  final bool restoredSettings;
  final int playHistoryCount;
}

class StorageService {
  StorageService(this._prefs);

  final SharedPreferences _prefs;

  static const backupSchema = 'rivibe_backup_v1';

  static const _keyTaste = 'rivibe_taste_profile_v1';
  static const _keyVault = 'rivibe_api_vault_v1';
  static const _keyPlaylists = 'rivibe_playlists_v1';
  static const _keyTracks = 'rivibe_saved_tracks_v1';
  static const _keyQueue = 'rivibe_queue_v1';
  static const _keyRecentSearches = 'rivibe_recent_searches_v1';
  static const _keySettings = 'rivibe_player_settings_v1';
  static const _keyActiveAccount = 'rivibe_active_account_v1';
  static const _keyOnboardingDone = 'rivibe_onboarding_done_v1';

  bool loadOnboardingCompleted() {
    try {
      return _prefs.getBool(_keyOnboardingDone) ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<void> saveOnboardingCompleted(bool completed) async {
    try {
      await _prefs.setBool(_keyOnboardingDone, completed);
    } catch (_) {}
  }

  UserAccount? loadActiveAccount() {
    try {
      final raw = _prefs.getString(_keyActiveAccount);
      if (raw == null || raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        final acc = UserAccount.fromJson(decoded);
        return acc.id.isNotEmpty ? acc : null;
      }
    } catch (_) {}
    return null;
  }

  Future<void> saveActiveAccount(UserAccount? account) async {
    try {
      if (account == null) {
        await _prefs.remove(_keyActiveAccount);
      } else {
        await _prefs.setString(_keyActiveAccount, jsonEncode(account.toJson()));
      }
    } catch (_) {}
  }

  PlayerSettings loadPlayerSettings() {
    try {
      final raw = _prefs.getString(_keySettings);
      if (raw == null || raw.isEmpty) return const PlayerSettings();
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return PlayerSettings.fromJson(decoded);
      }
    } catch (_) {}
    return const PlayerSettings();
  }

  Future<void> savePlayerSettings(PlayerSettings settings) async {
    try {
      await _prefs.setString(_keySettings, jsonEncode(settings.toJson()));
    } catch (_) {}
  }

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
    final byId = <String, Track>{};
    try {
      final raw = _prefs.getString(_keyTracks);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          for (final entry in decoded.whereType<Map<String, dynamic>>()) {
            final t = Track.fromJson(entry);
            if (t.id.isNotEmpty &&
                t.source != MusicProviderId.seed &&
                t.source != MusicProviderId.itunes) {
              byId[t.id] = t;
            }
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
        jsonEncode(tracks.take(1200).map((t) => t.toJson()).toList()),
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
          .where((t) =>
              t.id.isNotEmpty &&
              t.title.isNotEmpty &&
              t.source != MusicProviderId.seed &&
              t.source != MusicProviderId.itunes)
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

  String exportBackupJson({
    List<Map<String, dynamic>> playHistory = const [],
    Map<String, dynamic>? accountsVault,
  }) {
    final savedTracks = loadSavedTracks()
        .where((t) => t.source != MusicProviderId.seed)
        .take(1000)
        .map((t) => t.toJson())
        .toList();

    return jsonEncode({
      'schema': backupSchema,
      'version': 1,
      'exportedAtMs': DateTime.now().millisecondsSinceEpoch,
      'settings': loadPlayerSettings().toJson(),
      'tasteProfile': loadTasteProfile().toJson(),
      'playlists': loadPlaylists().map((p) => p.toJson()).toList(),
      'savedTracks': savedTracks,
      'apiVault': loadApiVault().toJson(),
      'recentSearches': loadRecentSearches(),
      'playHistory': playHistory,
      'accountsVault': ?accountsVault,
    });
  }

  Future<BackupImportResult> importBackupJson(String rawJson) async {
    final dynamic decoded;
    try {
      // Offload large backup JSON decoding off the UI thread to prevent jank.
      decoded = rawJson.length > 48 * 1024
          ? await compute(jsonDecode, rawJson)
          : jsonDecode(rawJson);
    } catch (_) {
      throw const FormatException('Invalid JSON backup file.');
    }

    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Backup root must be a JSON object.');
    }

    if (decoded['schema'] != backupSchema) {
      throw const FormatException('Unsupported backup schema.');
    }
    final rawVersion = decoded['version'];
    if (rawVersion is! num || !rawVersion.isFinite || rawVersion.toInt() != 1) {
      throw const FormatException('Unsupported backup version.');
    }

    // Validate top-level section types before parsing.
    final rawSettings = decoded['settings'];
    if (rawSettings != null && rawSettings is! Map) {
      throw const FormatException('Invalid settings section in backup.');
    }
    final rawTaste = decoded['tasteProfile'];
    if (rawTaste != null && rawTaste is! Map) {
      throw const FormatException('Invalid tasteProfile section in backup.');
    }
    final rawPlaylists = decoded['playlists'];
    if (rawPlaylists != null && rawPlaylists is! List) {
      throw const FormatException('Invalid playlists section in backup.');
    }
    final rawSavedTracks = decoded['savedTracks'];
    if (rawSavedTracks != null && rawSavedTracks is! List) {
      throw const FormatException('Invalid savedTracks section in backup.');
    }
    final rawVault = decoded['apiVault'];
    if (rawVault != null && rawVault is! Map) {
      throw const FormatException('Invalid apiVault section in backup.');
    }
    final rawSearches = decoded['recentSearches'];
    if (rawSearches != null && rawSearches is! List) {
      throw const FormatException('Invalid recentSearches section in backup.');
    }
    final rawHistory = decoded['playHistory'];
    if (rawHistory != null && rawHistory is! List) {
      throw const FormatException('Invalid playHistory section in backup.');
    }

    // Parse and validate ALL sections into local variables before any SharedPreferences writes.
    PlayerSettings? parsedSettings;
    TasteProfile? parsedTaste;
    List<Playlist>? finalPlaylists;
    List<Track>? parsedTracks;
    ApiVault? parsedVault;
    List<String>? parsedSearches;
    var likedCount = 0;
    var playlistCount = 0;
    var trackCount = 0;
    var historyCount = 0;

    try {
      if (rawSettings is Map) {
        parsedSettings = PlayerSettings.fromJson(Map<String, dynamic>.from(rawSettings));
      }

      if (rawTaste is Map) {
        parsedTaste = TasteProfile.fromJson(Map<String, dynamic>.from(rawTaste));
        likedCount = parsedTaste.likedTrackIds.length;
      }

      if (rawPlaylists is List) {
        final parsedPlaylists = <Playlist>[];
        for (final entry in rawPlaylists) {
          if (entry is! Map) {
            throw const FormatException('Invalid playlist entry in backup.');
          }
          final playlist = Playlist.fromJson(Map<String, dynamic>.from(entry));
          if (playlist.id.isNotEmpty) {
            parsedPlaylists.add(playlist);
          }
        }
        final hasLiked = parsedPlaylists.any((p) => p.id == 'pl-liked');
        finalPlaylists = hasLiked
            ? parsedPlaylists
            : [...defaultPlaylists, ...parsedPlaylists];
        playlistCount = finalPlaylists.length;
      }

      if (rawSavedTracks is List) {
        final tracks = <Track>[];
        for (final entry in rawSavedTracks) {
          if (entry is! Map) {
            throw const FormatException('Invalid track entry in backup.');
          }
          final track = Track.fromJson(Map<String, dynamic>.from(entry));
          if (track.id.isNotEmpty && track.title.isNotEmpty) {
            tracks.add(track);
          }
        }
        parsedTracks = tracks;
        trackCount = parsedTracks.length;
      }

      if (rawVault is Map) {
        parsedVault = ApiVault.fromJson(Map<String, dynamic>.from(rawVault));
      }

      if (rawSearches is List) {
        final searches = <String>[];
        for (final entry in rawSearches) {
          if (entry is! String) {
            throw const FormatException('Invalid search entry in backup.');
          }
          final trimmed = entry.trim();
          if (trimmed.isNotEmpty) {
            searches.add(trimmed);
          }
        }
        parsedSearches = searches;
      }

      if (rawHistory is List) {
        for (final entry in rawHistory) {
          if (entry is! Map) {
            throw const FormatException('Invalid playHistory entry in backup.');
          }
        }
        historyCount = rawHistory.length;
      }
    } on FormatException {
      rethrow;
    } catch (e) {
      throw FormatException('Malformed backup section: $e');
    }

    // Commit mutations only after all sections parse cleanly.
    var restoredSettings = false;
    if (parsedSettings != null) {
      await savePlayerSettings(parsedSettings);
      restoredSettings = true;
    }
    if (parsedTaste != null) {
      await saveTasteProfile(parsedTaste);
    }
    if (finalPlaylists != null) {
      await savePlaylists(finalPlaylists);
    }
    if (parsedTracks != null) {
      await saveTracksCache(parsedTracks);
    }
    if (parsedVault != null) {
      await saveApiVault(parsedVault);
    }
    if (parsedSearches != null) {
      await saveRecentSearches(parsedSearches);
    }

    return BackupImportResult(
      playlistCount: playlistCount,
      likedCount: likedCount,
      trackCount: trackCount,
      restoredSettings: restoredSettings,
      playHistoryCount: historyCount,
    );
  }
}

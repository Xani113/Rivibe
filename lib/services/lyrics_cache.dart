import 'dart:collection';
import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/music_models.dart';

/// Persistent per-track lyrics cache backed by an in-memory LRU map + SharedPreferences.
/// Caches successful lyrics for 14 days and unavailable results for 6 hours so repeat
/// plays render instantly with zero network traffic.
class LyricsCache {
  LyricsCache._();
  static final LyricsCache instance = LyricsCache._();

  static const String _prefsKey = 'rivibe_lyrics_cache_v1';
  static const int _maxEntries = 100;
  static const Duration _hitTtl = Duration(days: 14);
  static const Duration _missTtl = Duration(hours: 6);

  final LinkedHashMap<String, _CacheEntry> _mem = LinkedHashMap();
  bool _hydrated = false;

  static String keyFor({
    required String artist,
    required String title,
    String? youtubeVideoId,
  }) {
    final cleanVid = (youtubeVideoId ?? '').replaceFirst('yt-', '').trim();
    if (cleanVid.isNotEmpty) {
      return 'v:$cleanVid';
    }
    final normArtist = artist.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
    final normTitle = title.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
    return 't:$normArtist::$normTitle';
  }

  Future<void> _ensureHydrated() async {
    if (_hydrated) return;
    _hydrated = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return;
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      decoded.forEach((key, value) {
        if (value is Map) {
          final map = Map<String, dynamic>.from(value);
          final expiresAtMs = (map['exp'] as num?)?.toInt() ?? 0;
          final data = map['res'];
          if (expiresAtMs > nowMs && data is Map) {
            _mem[key] = _CacheEntry(
              result: LyricsResult.fromJson(Map<String, dynamic>.from(data)),
              expiresAtMs: expiresAtMs,
            );
          }
        }
      });
    } catch (_) {
      // Corrupt cache entry safely ignored.
    }
  }

  Future<LyricsResult?> get(String key) async {
    await _ensureHydrated();
    final entry = _mem.remove(key);
    if (entry == null) return null;
    if (entry.expiresAtMs <= DateTime.now().millisecondsSinceEpoch) {
      return null;
    }
    // Promote to MRU.
    _mem[key] = entry;
    return entry.result;
  }

  Future<void> put(String key, LyricsResult result) async {
    await _ensureHydrated();
    final ttl = result.source == 'unavailable' ? _missTtl : _hitTtl;
    final expiresAtMs = DateTime.now().add(ttl).millisecondsSinceEpoch;
    _mem.remove(key);
    _mem[key] = _CacheEntry(result: result, expiresAtMs: expiresAtMs);
    while (_mem.length > _maxEntries) {
      _mem.remove(_mem.keys.first);
    }
    await _persist();
  }

  Future<void> clear() async {
    _mem.clear();
    _hydrated = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_prefsKey);
    } catch (_) {}
  }

  Future<void> _persist() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final payload = <String, dynamic>{};
      _mem.forEach((key, entry) {
        payload[key] = {
          'exp': entry.expiresAtMs,
          'res': entry.result.toJson(),
        };
      });
      await prefs.setString(_prefsKey, jsonEncode(payload));
    } catch (_) {
      // Storage pressure must never disrupt playback.
    }
  }
}

class _CacheEntry {
  const _CacheEntry({required this.result, required this.expiresAtMs});
  final LyricsResult result;
  final int expiresAtMs;
}

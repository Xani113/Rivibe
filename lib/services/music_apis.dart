import 'dart:convert';
import 'package:http/http.dart' as http;
import '../core/format_utils.dart';
import '../models/music_models.dart';
import 'native_audio_bridge.dart';
import 'seed_catalog.dart';

class MusicApiService {
  MusicApiService(this._bridge, [http.Client? client]) : _client = client ?? http.Client();

  final NativeAudioBridge _bridge;
  final http.Client _client;
  final Map<String, ({DateTime expiresAt, dynamic data})> _cache = {};

  static const Map<MoodId, String> _moodQueryMap = {
    MoodId.all: 'Troye Sivan Porter Robinson Miles Davis',
    MoodId.forYou: 'synth pop chill indie electronic',
    MoodId.chill: 'chill indie electronic acoustic',
    MoodId.focus: 'ambient lo-fi instrumental study',
    MoodId.lateNight: 'nocturnal r&b synthwave jazz',
    MoodId.workout: 'upbeat electronic dance pop',
    MoodId.indie: 'indie alternative bedroom pop',
    MoodId.jazz: 'miles davis modern jazz fusion',
  };

  Future<dynamic> _fetchJson(String url, {Duration timeout = const Duration(seconds: 6)}) async {
    final hit = _cache[url];
    if (hit != null && hit.expiresAt.isAfter(DateTime.now())) {
      return hit.data;
    }
    try {
      final res = await _client.get(Uri.parse(url)).timeout(timeout);
      if (res.statusCode < 200 || res.statusCode >= 300) return null;
      final decoded = jsonDecode(res.body);
      _cache[url] = (expiresAt: DateTime.now().add(const Duration(minutes: 5)), data: decoded);
      return decoded;
    } catch (_) {
      return null;
    }
  }

  Future<List<Track>> searchAudius(String query, {int limit = 10}) async {
    final url =
        'https://discoveryprovider.audius.co/v1/tracks/search?query=${Uri.encodeQueryComponent(query)}&app_name=RiVibe&limit=$limit';
    final json = await _fetchJson(url);
    if (json is! Map<String, dynamic>) return const [];
    final data = json['data'] as List<dynamic>? ?? const [];
    return data
        .whereType<Map<String, dynamic>>()
        .where((item) => item['id'] != null && item['title'] != null)
        .map((item) {
          final id = item['id'].toString();
          final art = item['artwork'] as Map<String, dynamic>?;
          final user = item['user'] as Map<String, dynamic>?;
          return Track(
            id: 'audius-$id',
            title: item['title'].toString(),
            artist: user?['name']?.toString() ?? 'Independent Artist',
            album: 'Audius',
            artworkUrl: art?['480x480']?.toString() ?? art?['150x150']?.toString() ?? '',
            audioUrl:
                'https://discoveryprovider.audius.co/v1/tracks/${Uri.encodeComponent(id)}/stream?app_name=RiVibe',
            streamType: StreamType.full,
            durationSec: (item['duration'] as num?)?.round() ?? 210,
            genres: [item['genre']?.toString() ?? 'Electronic'],
            moods: const ['for-you', 'chill'],
            source: MusicProviderId.audius,
            popularity: 78,
          );
        })
        .toList();
  }

  Future<List<Track>> searchItunes(String query, {int limit = 14}) async {
    final url =
        'https://itunes.apple.com/search?term=${Uri.encodeQueryComponent(query)}&entity=song&limit=$limit';
    final json = await _fetchJson(url);
    if (json is! Map<String, dynamic>) return const [];
    final results = json['results'] as List<dynamic>? ?? const [];
    return results
        .whereType<Map<String, dynamic>>()
        .where((i) => i['trackName'] != null && i['artistName'] != null)
        .map((i) {
          final art = (i['artworkUrl100']?.toString() ?? '').replaceAll('100x100bb', '600x600bb');
          final genre = i['primaryGenreName']?.toString() ?? 'Pop';
          final preview = i['previewUrl']?.toString();
          return Track(
            id: 'itunes-${i['trackId'] ?? '${i['artistName']}-${i['trackName']}'}',
            title: i['trackName'].toString(),
            artist: i['artistName'].toString(),
            album: i['collectionName']?.toString() ?? i['trackName'].toString(),
            artworkUrl: art,
            audioUrl: preview,
            streamType: (preview != null && preview.isNotEmpty) ? StreamType.preview : StreamType.none,
            durationSec: i['trackTimeMillis'] != null
                ? ((i['trackTimeMillis'] as num) / 1000).round()
                : 180,
            genres: [genre],
            moods: const ['for-you'],
            source: MusicProviderId.itunes,
            popularity: 82,
          );
        })
        .toList();
  }

  List<Track> _mergeDeduplicate(List<List<Track>> lists) {
    int rank(Track t) => switch (t.streamType) {
          StreamType.full => 3,
          StreamType.youtube => 2,
          StreamType.preview => 1,
          StreamType.none => 0,
        };

    final byKey = <String, Track>{};
    for (final list in lists) {
      for (final track in list) {
        final key = '${normalizeText(track.title)}::${normalizeText(track.artist)}';
        final existing = byKey[key];
        if (existing == null || rank(track) > rank(existing)) {
          byKey[key] = track;
        }
      }
    }
    final merged = byKey.values.toList()..sort((a, b) => rank(b).compareTo(rank(a)));
    return merged;
  }

  Future<List<Track>> searchAllMusic(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return seedTracks;

    if (_bridge.isNativeAvailable) {
      final nativeTracks = await _bridge.searchCatalog(trimmed, limit: 16);
      if (nativeTracks.isNotEmpty) return _mergeDeduplicate([nativeTracks]);
    }

    final (audiusTracks, itunesTracks) = await (
      searchAudius(trimmed, limit: 10),
      searchItunes(trimmed, limit: 14),
    ).wait;

    final merged = _mergeDeduplicate([audiusTracks, itunesTracks]);
    if (merged.isNotEmpty) return merged;

    final q = normalizeText(trimmed);
    return seedTracks
        .where((t) =>
            normalizeText(t.title).contains(q) ||
            normalizeText(t.artist).contains(q) ||
            normalizeText(t.album).contains(q))
        .toList();
  }

  Future<List<Track>> fetchDiscoveryTracks(MoodId mood) async {
    final query = _moodQueryMap[mood] ?? _moodQueryMap[MoodId.all]!;
    if (_bridge.isNativeAvailable) {
      final nativeTracks = await _bridge.getRecommendations(mood: mood.id, limit: 24);
      if (nativeTracks.isNotEmpty) return nativeTracks;
    }

    final (audius, itunes) = await (
      searchAudius(query, limit: 12),
      searchItunes(query, limit: 12),
    ).wait;

    final merged = _mergeDeduplicate([audius, itunes]);
    return merged.isNotEmpty ? merged : seedTracks;
  }

  Future<List<Track>> fetchPersonalizedRecommendations(Track seedTrack, MoodId mood) async {
    final primaryArtist = splitArtistNames(seedTrack.artist).firstOrNull ?? seedTrack.artist;
    final primaryGenre = seedTrack.genres
            .where((g) => normalizeText(g) != 'youtube music')
            .firstOrNull ??
        '';
    final similarityQuery = primaryGenre.isNotEmpty ? '$primaryArtist $primaryGenre' : primaryArtist;

    final (nativeRecs, audiusMatches, itunesMatches) = await (
      _bridge.isNativeAvailable
          ? _bridge.getRecommendations(
              videoId: seedTrack.youtubeVideoId,
              artist: primaryArtist,
              title: seedTrack.title,
              mood: mood.id,
              limit: 45,
            )
          : Future<List<Track>>.value(const []),
      searchAudius(primaryArtist, limit: 12),
      searchItunes(similarityQuery, limit: 16),
    ).wait;

    final seedKey = '${normalizeText(seedTrack.title)}::${normalizeText(seedTrack.artist)}';
    final seedVid = (seedTrack.youtubeVideoId ?? '').trim();
    final byKey = <String, Track>{};

    for (final list in [nativeRecs, audiusMatches, itunesMatches]) {
      for (final track in list) {
        if (seedVid.isNotEmpty && track.youtubeVideoId == seedVid) continue;
        final key = '${normalizeText(track.title)}::${normalizeText(track.artist)}';
        if (key == seedKey) continue;
        byKey.putIfAbsent(key, () => track);
      }
    }

    final result = byKey.values.toList();
    if (result.length >= 25) return result.take(50).toList();

    final fallback = await fetchDiscoveryTracks(mood);
    for (final track in fallback) {
      final key = '${normalizeText(track.title)}::${normalizeText(track.artist)}';
      if (key == seedKey || (seedVid.isNotEmpty && track.youtubeVideoId == seedVid)) continue;
      byKey.putIfAbsent(key, () => track);
    }
    return byKey.values.take(50).toList();
  }

  Future<Track> resolveFullSongTrack(Track track) async {
    if (track.streamType == StreamType.full ||
        (track.streamType == StreamType.youtube && (track.youtubeVideoId?.isNotEmpty ?? false))) {
      return track;
    }
    if (_bridge.isNativeAvailable) {
      final hits = await _bridge.searchCatalog('${track.artist} ${track.title} official audio', limit: 3);
      final hit = hits.firstOrNull;
      if (hit != null && (hit.youtubeVideoId?.isNotEmpty ?? false)) {
        return track.copyWith(
          youtubeVideoId: hit.youtubeVideoId,
          streamType: StreamType.youtube,
          durationSec: hit.durationSec > 0 ? hit.durationSec : track.durationSec,
          artworkUrl: track.artworkUrl.isNotEmpty ? track.artworkUrl : hit.artworkUrl,
        );
      }
    }
    return track;
  }

  bool _isLikelyMusicianWiki(dynamic data) {
    if (data is! Map<String, dynamic>) return false;
    if (data['type'] != 'standard' || data['extract'] == null) return false;
    final combined = '${data['description'] ?? ''} ${data['extract'] ?? ''}'.toLowerCase();
    return RegExp(
      r'(singer|musician|songwriter|rapper|dj|producer|band|composer|vocalist|music|recording artist|performer)',
    ).hasMatch(combined);
  }

  Future<ArtistProfileInfo> fetchArtistProfile(
    String artistName, {
    List<Track> catalogFallback = const [],
  }) async {
    final clean = artistName.trim();
    final wikiUrls = [
      'https://en.wikipedia.org/api/rest_v1/page/summary/${Uri.encodeComponent('$clean (musician)')}',
      'https://en.wikipedia.org/api/rest_v1/page/summary/${Uri.encodeComponent('$clean (singer)')}',
      'https://en.wikipedia.org/api/rest_v1/page/summary/${Uri.encodeComponent(clean)}',
    ];

    final (searched, w1, w2, w3) = await (
      searchAllMusic(clean),
      _fetchJson(wikiUrls[0], timeout: const Duration(seconds: 5)),
      _fetchJson(wikiUrls[1], timeout: const Duration(seconds: 5)),
      _fetchJson(wikiUrls[2], timeout: const Duration(seconds: 5)),
    ).wait;

    final normArtist = normalizeText(clean);
    bool matchesArtist(Track t) => splitArtistNames(t.artist).any((a) {
          final na = normalizeText(a);
          return na == normArtist || na.contains(normArtist) || normArtist.contains(na);
        });

    final catMatches = catalogFallback.where(matchesArtist).toList();
    final combined = _mergeDeduplicate([searched, catMatches]);
    final artistOnly = combined.where(matchesArtist).toList();
    final topTracks = (artistOnly.length >= 3 ? artistOnly : combined).take(20).toList();

    final wiki = [w1, w2, w3].where(_isLikelyMusicianWiki).firstOrNull as Map<String, dynamic>?;
    final genres = topTracks
        .expand((t) => t.genres)
        .where((g) => g.isNotEmpty && normalizeText(g) != 'youtube music')
        .toSet()
        .take(5)
        .toList();

    final thumb = (wiki?['thumbnail'] as Map<String, dynamic>?)?['source']?.toString();
    final artworkUrl = (thumb != null && thumb.isNotEmpty)
        ? thumb
        : topTracks.map((t) => t.artworkUrl).where((u) => u.isNotEmpty).firstOrNull ?? '';

    final bio = wiki?['extract']?.toString() ??
        (topTracks.isNotEmpty
            ? '$clean has ${topTracks.length} tracks available across ${genres.isNotEmpty ? genres.join(', ') : 'live music streams'}.'
            : 'Artist details and tracks for $clean.');

    return ArtistProfileInfo(
      name: clean,
      subtitle: wiki?['description']?.toString() ?? genres.firstOrNull ?? 'Recording Artist',
      bio: bio,
      artworkUrl: artworkUrl,
      genres: genres,
      topTracks: topTracks,
    );
  }

  List<LyricLine>? _parseLrc(String? synced) {
    if (synced == null || synced.isEmpty) return null;
    final lines = <LyricLine>[];
    final pattern = RegExp(r'^\[(\d{1,2}):(\d{2})(?:\.(\d{1,3}))?\]\s*(.*)$');
    for (final raw in synced.split(RegExp(r'\r?\n'))) {
      final m = pattern.firstMatch(raw.trim());
      if (m == null) continue;
      final mins = int.tryParse(m.group(1) ?? '0') ?? 0;
      final secs = int.tryParse(m.group(2) ?? '0') ?? 0;
      final fracStr = (m.group(3) ?? '').padRight(3, '0');
      final frac = (int.tryParse(fracStr) ?? 0) / 1000.0;
      final text = (m.group(4) ?? '').trim();
      if (text.isEmpty) continue;
      lines.add(LyricLine(timeSec: mins * 60 + secs + frac, text: text));
    }
    return lines.isEmpty ? null : lines;
  }

  Future<LyricsResult> fetchLyrics(String artist, String title) async {
    final cleanTitle = title.replaceAll(RegExp(r'\s*\([^)]*\)'), '').trim();
    final lrcUrl =
        'https://lrclib.net/api/get?artist_name=${Uri.encodeQueryComponent(artist)}&track_name=${Uri.encodeQueryComponent(cleanTitle)}';
    final lrc = await _fetchJson(lrcUrl, timeout: const Duration(seconds: 6));
    if (lrc is Map<String, dynamic>) {
      final synced = _parseLrc(lrc['syncedLyrics']?.toString());
      final plain = (lrc['plainLyrics']?.toString() ?? '').trim();
      final text = plain.isNotEmpty
          ? plain
          : (synced?.map((l) => l.text).join('\n') ?? '');
      if (text.isNotEmpty) {
        return LyricsResult(
          artist: artist,
          title: title,
          lyrics: text,
          syncedLines: synced,
          source: 'lrclib',
        );
      }
    }

    final ovhUrl =
        'https://api.lyrics.ovh/v1/${Uri.encodeComponent(artist)}/${Uri.encodeComponent(cleanTitle)}';
    final ovh = await _fetchJson(ovhUrl, timeout: const Duration(seconds: 6));
    if (ovh is Map<String, dynamic>) {
      final text = (ovh['lyrics']?.toString() ?? '').trim();
      if (text.isNotEmpty) {
        return LyricsResult(artist: artist, title: title, lyrics: text, source: 'lyricsovh');
      }
    }

    return LyricsResult(
      artist: artist,
      title: title,
      lyrics: 'Lyrics are not available for this track right now.',
      source: 'unavailable',
    );
  }
}

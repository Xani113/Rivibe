import 'dart:convert';
import 'dart:math' as math;
import 'package:http/http.dart' as http;
import '../core/diag_log.dart';
import '../core/format_utils.dart';
import '../models/music_models.dart';
import 'lyrics_cache.dart';
import 'native_audio_bridge.dart';

class SearchArtistMatch {
  const SearchArtistMatch({
    required this.name,
    required this.popularityScore,
    required this.maxTrackPopularity,
    required this.tracks,
    this.artworkUrl = '',
    this.isVerified = false,
  });

  final String name;
  final int popularityScore;
  final int maxTrackPopularity;
  final List<Track> tracks;
  final String artworkUrl;
  final bool isVerified;
}

sealed class UnifiedSearchItem {
  const UnifiedSearchItem(this.score);
  final int score;
}

class UnifiedArtistSearchItem extends UnifiedSearchItem {
  const UnifiedArtistSearchItem({
    required this.artist,
    required int score,
  }) : super(score);

  final SearchArtistMatch artist;
}

class UnifiedTrackSearchItem extends UnifiedSearchItem {
  const UnifiedTrackSearchItem({
    required this.track,
    required int score,
  }) : super(score);

  final Track track;
}

class MusicApiService {
  MusicApiService(this._bridge, [http.Client? client]) : _client = client ?? http.Client();

  final NativeAudioBridge _bridge;
  final http.Client _client;

  bool get isNativeAvailable => _bridge.isNativeAvailable;
  final Map<String, ({DateTime expiresAt, dynamic data})> _cache = {};
  final Map<String, ({DateTime expiresAt, NativeSearchSummary summary})> _summaryMetaCache = {};
  final Map<String, String> _artistImageCache = {};
  final _ProviderBreaker _lrclibBreaker = _ProviderBreaker('lrclib');
  final _ProviderBreaker _wordSyncBreaker = _ProviderBreaker('word-sync');
  final _ProviderBreaker _ytmusicLyricsBreaker = _ProviderBreaker('ytmusic');
  final _ProviderBreaker _lyricsOvhBreaker = _ProviderBreaker('lyricsovh');

  /// Optional custom word-synced lyrics endpoint (e.g. LyricsPlus-compatible JSON API).
  /// Pass via `--dart-define=RIVIBE_WORDSYNC_URL=https://...` or override in tests.
  static const String wordSyncEndpoint = String.fromEnvironment(
    'RIVIBE_WORDSYNC_URL',
    defaultValue: '',
  );

  /// Fetches a deeper catalog page for Search "Load more results".
  Future<List<Track>> searchMoreMusic(String query, {int limit = 40}) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty || !_bridge.isNativeAvailable) return const [];
    final summary = await _bridge.searchCatalogSummary(trimmed, limit: limit);
    if (summary.tracks.isEmpty) return const [];
    return rankSearchTracks(trimmed, summary.tracks, sortByPopularity: true);
  }

  String? peekCorrectedSearchQuery(String query) {
    final key = query.trim().toLowerCase();
    final hit = _summaryMetaCache[key];
    if (hit == null || !hit.expiresAt.isAfter(DateTime.now())) return null;
    final cq = hit.summary.correctedQuery.trim();
    return cq.isEmpty ? null : cq;
  }

  Future<dynamic> _fetchJson(String url, {Duration timeout = const Duration(seconds: 6)}) async {
    final now = DateTime.now();
    final hit = _cache[url];
    if (hit != null && hit.expiresAt.isAfter(now)) {
      return hit.data;
    }
    try {
      final res = await _client.get(Uri.parse(url)).timeout(timeout);
      if (res.statusCode < 200 || res.statusCode >= 300) return null;
      final decoded = jsonDecode(res.body);
      if (_cache.length >= 120) {
        _cache.removeWhere((_, entry) => !entry.expiresAt.isAfter(now));
        while (_cache.length >= 120) {
          _cache.remove(_cache.keys.first);
        }
      }
      _cache[url] = (expiresAt: now.add(const Duration(minutes: 5)), data: decoded);
      return decoded;
    } catch (_) {
      return null;
    }
  }

  static final RegExp _derivativeTrackRe = RegExp(
    r'\b(cover|karaoke|made famous|originally performed|in the style of|tribute|fingerstyle|slowed|reverb|8d audio|nightcore|sped up|bass boosted|tutorial|lesson|reaction|chords|instrumental version|acoustic cover|piano version|guitar version|vocal cover|drum cover)\b',
    caseSensitive: false,
  );
  static final RegExp _videoVersionRe = RegExp(
    r'\b(official video|music video|official music video|official mv|full video|lyric video|lyrics video|visualizer|live at|live performance|live session|4k video|hd video|video song)\b',
    caseSensitive: false,
  );

  /// Ranks tracks for search relevance and popularity so official/famous
  /// hits appear ahead of amateur covers, karaoke, or unrelated remixes.
  static final RegExp _noisyChannelSuffixRe = RegExp(
    r'\b(music|official|records|entertainment|production|productions|studio|studios|topic|vevo|channel|tv|media)\b',
    caseSensitive: false,
  );

  static bool isNoisyChannelVariant(String candidate, String query) {
    final nc = _cleanSearchWords(candidate);
    final nq = _cleanSearchWords(query);
    if (nc.isEmpty || nc == nq) return false;
    return _noisyChannelSuffixRe.hasMatch(nc);
  }

  static String _coreArtistKey(String raw) => _cleanSearchWords(
        raw.replaceAll(_noisyChannelSuffixRe, ' '),
      );

  static String _cleanSearchWords(String s) => s
      .toLowerCase()
      .replaceAll(RegExp(r'[^\p{L}\p{N}\s]+', unicode: true), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  static bool isSemanticOrLyricQuery(String query, List<Track> tracks) {
    final nq = _cleanSearchWords(query);
    if (nq.isEmpty) return false;
    if (nq.contains(' lyrics')) return true;
    final tokens = nq.split(' ').where((w) => w.length >= 2).toList(growable: false);
    if (tokens.length < 3 || nq.length < 12 || tracks.isEmpty) return false;
    final inspectLimit = math.min(tracks.length, 4);
    for (var i = 0; i < inspectLimit; i++) {
      final t = tracks[i];
      final nt = _cleanSearchWords(t.title);
      final na = _cleanSearchWords(t.artist);
      if (nt == nq || na == nq || nt.contains(nq) || na.contains(nq)) {
        return false;
      }
      final combined = '$nt $na';
      if (tokens.every(combined.contains)) return false;
    }
    return true;
  }

  static List<Track> rankSearchTracks(
    String query,
    List<Track> tracks, {
    bool sortByPopularity = false,
  }) {
    if (tracks.length <= 1) return tracks;

    final nq = _cleanSearchWords(query);
    if (nq.isEmpty) return tracks;
    final qTokens = nq.split(' ').where((w) => w.length >= 2).toList(growable: false);
    final requestedDerivatives = _derivativeTrackRe
        .allMatches(nq)
        .map((m) => m.group(0)!.toLowerCase())
        .toSet();
    final wantsDerivative = requestedDerivatives.isNotEmpty;
    final wantsVideo = _videoVersionRe.hasMatch(nq) ||
        RegExp(r'\b(video|mv|live|visualizer)\b', caseSensitive: false).hasMatch(nq);
    final isSemantic = !wantsDerivative && isSemanticOrLyricQuery(query, tracks);

    int scoreFor(Track track, int idx) {
      final nt = _cleanSearchWords(track.title);
      final na = _cleanSearchWords(track.artist);
      final artistParts = splitArtistNames(track.artist)
          .map(_cleanSearchWords)
          .where((a) => a.isNotEmpty)
          .toList(growable: false);

      final popWeight = isSemantic ? 0.45 : (sortByPopularity ? 1.55 : 0.75);
      var score = ((track.popularity ?? 50) * popWeight).round();
      score += isSemantic
          ? math.max(0, 260 - idx * 18)
          : math.max(0, 80 - idx * 4);

      if (!isSemantic) {
        if (nt == nq) {
          score += sortByPopularity ? 115 : 150;
        } else if (nt.startsWith('$nq ')) {
          score += sortByPopularity ? 65 : 100;
        } else if (nt.contains(nq)) {
          score += sortByPopularity ? 35 : 45;
        }

        if (artistParts.any((a) => a == nq)) {
          score += sortByPopularity ? 95 : 130;
        } else if (artistParts.any((a) => a.startsWith(nq))) {
          score += sortByPopularity ? 55 : 75;
        } else if (na.contains(nq)) {
          score += 25;
        }

        for (final token in qTokens) {
          if (nt.contains(token) || na.contains(token)) {
            score += 12;
          }
        }
      }

      if (track.source == MusicProviderId.youtube) {
        score += 14;
      }
      if (track.streamType == StreamType.none) {
        score -= 45;
      } else {
        score += 10;
      }

      final combinedRaw = '${track.title} ${track.artist}';
      if (!wantsDerivative && _derivativeTrackRe.hasMatch(combinedRaw)) {
        score -= 130;
      } else if (wantsDerivative) {
        final combinedClean = '$nt $na';
        final matchesAllRequested = requestedDerivatives.every(combinedClean.contains);
        score += matchesAllRequested ? 100 : -50;
      }
      if (!wantsDerivative && track.title.contains('|') && !query.contains('|')) {
        score -= 35;
      }
      // Prefer clean studio/album audio over music video uploads (which often have
      // extra intro sounds, dialogue, skits, or pauses) unless explicitly requested.
      if (!wantsVideo && _videoVersionRe.hasMatch(combinedRaw)) {
        score -= 48;
      } else if (!wantsVideo &&
          track.album.trim().isNotEmpty &&
          track.album.trim().toLowerCase() != 'single' &&
          !_videoVersionRe.hasMatch(track.album)) {
        score += 12;
      }
      return score;
    }

    final indexed = [
      for (var i = 0; i < tracks.length; i++) (idx: i, track: tracks[i], score: scoreFor(tracks[i], i)),
    ];
    indexed.sort((a, b) {
      final cmp = b.score.compareTo(a.score);
      return cmp != 0 ? cmp : a.idx.compareTo(b.idx);
    });
    return indexed.map((e) => e.track).toList(growable: false);
  }

  static List<SearchArtistMatch> rankArtistsByPopularity({
    required String query,
    required List<Track> tracks,
    ArtistProfileInfo? matchedProfile,
  }) {
    final nq = normalizeText(query);
    final grouped = <String, ({String displayName, List<Track> tracks})>{};

    for (final track in tracks) {
      for (final rawName in splitArtistNames(track.artist)) {
        final clean = rawName.trim();
        final norm = normalizeText(clean);
        if (clean.isEmpty || norm == 'youtube music' || norm == 'music') continue;
        final bucket = grouped.putIfAbsent(
          norm,
          () => (displayName: clean, tracks: <Track>[]),
        );
        bucket.tracks.add(track);
      }
    }

    if (matchedProfile != null && matchedProfile.name.trim().isNotEmpty) {
      final clean = matchedProfile.name.trim();
      final norm = normalizeText(clean);
      final bucket = grouped.putIfAbsent(
        norm,
        () => (displayName: clean, tracks: <Track>[]),
      );
      final seenIds = bucket.tracks.map((t) => t.id).toSet();
      for (final t in matchedProfile.topTracks) {
        if (seenIds.add(t.id)) {
          bucket.tracks.add(t);
        }
      }
    }

    final out = <SearchArtistMatch>[];
    for (final entry in grouped.entries) {
      final norm = entry.key;
      final name = entry.value.displayName;
      final sortedTracks = rankSearchTracks(query, entry.value.tracks, sortByPopularity: true);
      final maxPop = sortedTracks.fold<int>(
        50,
        (best, t) => math.max<int>(best, t.popularity ?? 50),
      );
      final isMatchedProfile =
          matchedProfile != null && normalizeText(matchedProfile.name) == norm;
      final isVerifiedProfile = isMatchedProfile && matchedProfile.isVerified;

      var score = maxPop * 2 + math.min<int>(60, sortedTracks.length * 10);
      if (nq.isNotEmpty) {
        if (norm == nq) {
          score += 140;
        } else if (norm.startsWith(nq)) {
          score += 80;
        } else if (norm.contains(nq)) {
          score += 40;
        }
      }
      if (isMatchedProfile) {
        score += isVerifiedProfile ? 45 : 15;
      }

      // Only attach a verified profile avatar at ranking stage so unverified
      // synthetic buckets don't display unrelated album covers as artist portraits.
      final art = isVerifiedProfile && matchedProfile.artworkUrl.isNotEmpty
          ? matchedProfile.artworkUrl
          : '';

      out.add(
        SearchArtistMatch(
          name: name,
          popularityScore: score,
          maxTrackPopularity: maxPop,
          tracks: sortedTracks,
          artworkUrl: art,
          isVerified: isVerifiedProfile,
        ),
      );
    }

    out.sort((a, b) => b.popularityScore.compareTo(a.popularityScore));
    return out;
  }

  /// Spotify-style unified search algorithm combining prefix/token relevance,
  /// track/artist popularity, and derivative suppression into a single mixed list
  /// of verified artists and tracks sorted together by descending score.
  static List<UnifiedSearchItem> buildUnifiedSearchResults({
    required String query,
    required List<Track> tracks,
    ArtistProfileInfo? matchedProfile,
  }) {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const [];

    final nq = _cleanSearchWords(trimmed);
    if (nq.isEmpty) return const [];
    final qTokens = nq.split(' ').where((w) => w.length >= 2).toList(growable: false);
    final wantsDerivative = _derivativeTrackRe.hasMatch(nq);
    final isSemantic = !wantsDerivative && isSemanticOrLyricQuery(trimmed, tracks);

    int trackScoreFor(Track track, int idx) {
      final nt = _cleanSearchWords(track.title);
      final na = _cleanSearchWords(track.artist);
      final artistParts = splitArtistNames(track.artist)
          .map(_cleanSearchWords)
          .where((a) => a.isNotEmpty)
          .toList(growable: false);
      final titleWords = nt.split(' ').where((w) => w.isNotEmpty).toList(growable: false);

      final wantsVideo = _videoVersionRe.hasMatch(nq) ||
          RegExp(r'\b(video|mv|live|visualizer)\b', caseSensitive: false).hasMatch(nq);
      var score = ((track.popularity ?? 55) * (isSemantic ? 0.45 : 2.35)).round();
      score += isSemantic
          ? math.max(0, 260 - idx * 18)
          : math.max(0, 32 - idx * 3);

      if (!isSemantic) {
        if (nt == nq) {
          score += 245;
        } else if (nt.startsWith('$nq ') || nt.startsWith(nq)) {
          score += 120;
        } else if (titleWords.any((w) => w.startsWith(nq))) {
          score += 75;
        } else if (nt.contains(nq)) {
          score += 45;
        }

        if (artistParts.any((a) => a == nq)) {
          score += 120;
        } else if (artistParts.any((a) => a.startsWith(nq))) {
          score += 85;
        } else if (na.contains(nq)) {
          score += 35;
        }

        for (final token in qTokens) {
          if (nt.contains(token) || na.contains(token)) {
            score += 14;
          }
        }
      }

      if (track.streamType == StreamType.none) {
        score -= 40;
      }
      final combinedRaw = '${track.title} ${track.artist}';
      if (!wantsDerivative && _derivativeTrackRe.hasMatch(combinedRaw)) {
        score -= 130;
      }
      if (!wantsVideo && _videoVersionRe.hasMatch(combinedRaw)) {
        score -= 40;
      } else if (!wantsVideo &&
          track.album.trim().isNotEmpty &&
          track.album.trim().toLowerCase() != 'single' &&
          !_videoVersionRe.hasMatch(track.album)) {
        score += 12;
      }
      return score;
    }

    final rankedTracks = rankSearchTracks(trimmed, tracks, sortByPopularity: true);
    final items = <UnifiedSearchItem>[
      for (var i = 0; i < rankedTracks.length; i++)
        UnifiedTrackSearchItem(
          track: rankedTracks[i],
          score: trackScoreFor(rankedTracks[i], i),
        ),
    ];

    if (isSemantic) {
      items.sort((a, b) => b.score.compareTo(a.score));
      return items;
    }

    final artists = rankArtistsByPopularity(
      query: trimmed,
      tracks: rankedTracks,
      matchedProfile: matchedProfile,
    );
    var promotedArtists = 0;
    final seenArtistCores = <String>{};
    for (final artist in artists) {
      final na = _cleanSearchWords(artist.name);
      if (na.isEmpty) continue;
      final isDirectProfile =
          matchedProfile != null && _cleanSearchWords(matchedProfile.name) == na;
      final isVerifiedDirect = isDirectProfile && matchedProfile.isVerified;

      // Reject YouTube uploader wrappers like "<query> Music" or "<query> Official"
      // unless it's a verified artist profile or the user explicitly searched it.
      if (!isVerifiedDirect && isNoisyChannelVariant(artist.name, trimmed)) {
        continue;
      }

      final nameWords = na.split(' ').where((w) => w.isNotEmpty).toList(growable: false);
      final strongNameMatch = na == nq ||
          na.startsWith('$nq ') ||
          (nq.length >= 4 && na.startsWith(nq));
      if (!isVerifiedDirect && !strongNameMatch) continue;

      // Require multi-track non-derivative evidence (or exact/prefix high-authority artist match)
      // so one-off uploads or song titles don't invent bogus artist rows.
      if (!isVerifiedDirect) {
        final originalTrackCount = artist.tracks
            .where((t) => !_derivativeTrackRe.hasMatch('${t.title} ${t.artist}'))
            .length;
        final highAuthorityArtistTrack = originalTrackCount >= 1 &&
            (na == nq || na.startsWith('$nq ')) &&
            artist.maxTrackPopularity >= 90;
        if (originalTrackCount < 2 && !highAuthorityArtistTrack) continue;
      }

      final coreKey = _coreArtistKey(artist.name);
      if (coreKey.isNotEmpty && !seenArtistCores.add(coreKey)) {
        continue;
      }
      if (promotedArtists >= 2) break;

      final hasCompetingExactSong = rankedTracks.any((t) {
        final tTitle = _cleanSearchWords(t.title);
        final tArtistParts = splitArtistNames(t.artist).map(_cleanSearchWords);
        final nonDerivative = !_derivativeTrackRe.hasMatch('${t.title} ${t.artist}');
        return tTitle == nq &&
            nonDerivative &&
            t.streamType != StreamType.none &&
            !tArtistParts.any((a) => a == na);
      });

      var artistScore = (artist.maxTrackPopularity * (hasCompetingExactSong ? 2.35 : 2.55)).round() +
          math.min<int>(hasCompetingExactSong ? 50 : 60, artist.tracks.length * 10);
      if (na == nq) {
        artistScore += hasCompetingExactSong ? 165 : 190;
      } else if (na.startsWith(nq)) {
        artistScore += 135;
      } else if (nameWords.any((w) => w.startsWith(nq))) {
        artistScore += 95;
      } else {
        artistScore += 55;
      }
      if (isVerifiedDirect) artistScore += hasCompetingExactSong ? 20 : 50;

      items.add(UnifiedArtistSearchItem(artist: artist, score: artistScore));
      promotedArtists++;
    }

    items.sort((a, b) => b.score.compareTo(a.score));
    return items;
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
        if (existing == null) {
          byKey[key] = track;
        } else {
          final incomingWins = rank(track) > rank(existing);
          final winner = incomingWins ? track : existing;
          final runnerUp = incomingWins ? existing : track;
          final mergedPop = math.max<int>(winner.popularity ?? 0, runnerUp.popularity ?? 0);
          byKey[key] = winner.copyWith(
            popularity: mergedPop > 0 ? mergedPop : winner.popularity,
            artworkUrl: winner.artworkUrl.isNotEmpty ? winner.artworkUrl : runnerUp.artworkUrl,
            explicit: winner.explicit || runnerUp.explicit,
            genres: winner.genres.isNotEmpty ? winner.genres : runnerUp.genres,
          );
        }
      }
    }
    final merged = byKey.values.toList()..sort((a, b) => rank(b).compareTo(rank(a)));
    return merged;
  }

  Future<List<String>> fetchSearchSuggestions(
    String query, {
    List<String> recentSearches = const [],
    List<Track> catalog = const [],
  }) async {
    final clean = query.trim();
    if (clean.isEmpty) return const [];

    final nativeSuggestions = _bridge.isNativeAvailable
        ? await _bridge.getSearchSuggestions(clean)
        : const <String>[];

    final nq = normalizeText(clean);
    final localMatches = <String>[];
    for (final r in recentSearches) {
      if (normalizeText(r).contains(nq)) localMatches.add(r.trim());
    }
    final suggestionPool = _bridge.isNativeAvailable
        ? catalog.where((t) => t.source == MusicProviderId.local)
        : catalog;
    for (final t in suggestionPool) {
      if (normalizeText(t.artist).startsWith(nq) || normalizeText(t.artist).contains(nq)) {
        final primary = splitArtistNames(t.artist).firstOrNull;
        if (primary != null && primary.trim().isNotEmpty) localMatches.add(primary.trim());
      }
      if (normalizeText(t.title).startsWith(nq)) {
        localMatches.add(t.title.trim());
      }
      if (localMatches.length >= 12) break;
    }

    final seen = <String>{};
    final out = <String>[];
    for (final candidate in [...nativeSuggestions, ...localMatches]) {
      final key = normalizeText(candidate);
      if (key.isEmpty || !seen.add(key)) continue;
      out.add(candidate);
      if (out.length >= 5) break;
    }
    return out;
  }

  Future<List<Track>> searchAllMusic(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty || !_bridge.isNativeAvailable) return const [];

    final key = trimmed.toLowerCase();
    final now = DateTime.now();
    final cached = _summaryMetaCache[key];
    NativeSearchSummary summary;
    if (cached != null && cached.expiresAt.isAfter(now) && cached.summary.tracks.isNotEmpty) {
      summary = cached.summary;
    } else {
      summary = await _bridge.searchCatalogSummary(trimmed, limit: 18);
      if (summary.tracks.isNotEmpty) {
        if (_summaryMetaCache.length >= 40) {
          _summaryMetaCache.removeWhere((_, e) => !e.expiresAt.isAfter(now));
          while (_summaryMetaCache.length >= 40) {
            _summaryMetaCache.remove(_summaryMetaCache.keys.first);
          }
        }
        _summaryMetaCache[key] = (
          expiresAt: now.add(const Duration(minutes: 2)),
          summary: summary,
        );
      }
    }
    if (summary.tracks.isNotEmpty) {
      return rankSearchTracks(trimmed, summary.tracks, sortByPopularity: true);
    }
    return const [];
  }

  String _normalizeBackendBaseUrl(String backendUrl) =>
      backendUrl.trim().replaceAll(RegExp(r'/+$'), '');

  List<Track> _extractTracksFromResultRows(List<dynamic> rawRows) {
    final out = <Track>[];
    for (final row in rawRows) {
      if (row is! Map<String, dynamic>) continue;
      final t = row['track'] as Map<String, dynamic>?;
      if (t != null) out.add(Track.fromJson(t));
    }
    return out;
  }

  /// Queries the optional RiVibe backend `/api/search/instant` endpoint for typo-recovered songs.
  Future<({String? correctedQuery, List<Track> tracks})> fetchBackendInstantSearch(
    String backendUrl,
    String query, {
    int limit = 10,
  }) async {
    final cleanUrl = _normalizeBackendBaseUrl(backendUrl);
    final cleanQ = query.trim();
    if (cleanUrl.isEmpty || cleanQ.isEmpty) {
      return (correctedQuery: null, tracks: const <Track>[]);
    }
    try {
      final res = await _client
          .get(
            Uri.parse(
              '$cleanUrl/api/search/instant?q=${Uri.encodeQueryComponent(cleanQ)}&limit=$limit',
            ),
          )
          .timeout(const Duration(seconds: 3));
      if (res.statusCode < 200 || res.statusCode >= 300) {
        return (correctedQuery: null, tracks: const <Track>[]);
      }
      final body = jsonDecode(res.body);
      if (body is! Map<String, dynamic>) {
        return (correctedQuery: null, tracks: const <Track>[]);
      }
      final corrected = body['correctedQuery']?.toString();
      final cats = body['categories'] as Map<String, dynamic>?;
      final rawSongs = cats?['songs'] as List<dynamic>? ?? const [];
      return (correctedQuery: corrected, tracks: _extractTracksFromResultRows(rawSongs));
    } catch (_) {
      return (correctedQuery: null, tracks: const <Track>[]);
    }
  }

  /// Sends real-time 30-second rule telemetry to the backend `/api/queue/feedback` RL loop.
  Future<void> sendQueueFeedback(
    String backendUrl, {
    required String sessionId,
    required String trackId,
    required double listenedSec,
    required bool completed,
    required bool explicitlySkipped,
  }) async {
    final cleanUrl = _normalizeBackendBaseUrl(backendUrl);
    if (cleanUrl.isEmpty || sessionId.isEmpty || trackId.isEmpty) return;
    try {
      await _client
          .post(
            Uri.parse('$cleanUrl/api/queue/feedback'),
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode({
              'sessionId': sessionId,
              'trackId': trackId,
              'listenedSec': listenedSec.clamp(0.0, 86400.0),
              'completed': completed,
              'explicitlySkipped': explicitlySkipped,
            }),
          )
          .timeout(const Duration(seconds: 3));
    } catch (_) {
      // Offline-first resilience: telemetry failure never blocks local queue adaptation.
    }
  }

  Future<List<Track>> fetchDiscoveryTracks(MoodId mood) async {
    if (!_bridge.isNativeAvailable) return const [];
    return _bridge.getRecommendations(mood: mood.id, limit: 24);
  }

  Future<List<Track>> fetchPersonalizedRecommendations(Track seedTrack, MoodId mood) async {
    if (!_bridge.isNativeAvailable) return const [];
    final primaryArtist = splitArtistNames(seedTrack.artist).firstOrNull ?? seedTrack.artist;

    final nativeRecs = await _bridge.getRecommendations(
      videoId: seedTrack.youtubeVideoId,
      artist: primaryArtist,
      title: seedTrack.title,
      mood: mood.id,
      limit: 45,
    );

    final seedKey = '${normalizeText(seedTrack.title)}::${normalizeText(seedTrack.artist)}';
    final seedVid = (seedTrack.youtubeVideoId ?? '').trim();
    final seedArtists = splitArtistNames(seedTrack.artist)
        .map(_canonicalArtistKey)
        .where((a) => a.isNotEmpty)
        .toSet();
    final byKey = <String, Track>{};

    bool matchesSeedArtist(Track t) {
      if (seedArtists.isEmpty) return false;
      return splitArtistNames(t.artist)
          .map(_canonicalArtistKey)
          .any((a) => a.isNotEmpty && seedArtists.contains(a));
    }

    void addTracks(List<Track> list, {bool requireArtistMatch = false}) {
      for (final track in list) {
        if (seedVid.isNotEmpty && track.youtubeVideoId == seedVid) continue;
        if (requireArtistMatch && !matchesSeedArtist(track)) continue;
        final key = '${normalizeText(track.title)}::${normalizeText(track.artist)}';
        if (key == seedKey) continue;
        byKey.putIfAbsent(key, () => track);
      }
    }

    addTracks(nativeRecs);

    final result = byKey.values.toList();
    if (result.length >= 16) return result.take(50).toList();

    final artistList = splitArtistNames(seedTrack.artist);
    final secondaryArtist = artistList.length > 1 ? artistList[1] : '';
    final cleanTitle = seedTrack.title
        .replaceAll(RegExp(r'\s*[\(\[].*?[\)\]]'), '')
        .replaceAll(RegExp(r'\s*-\s*Single$', caseSensitive: false), '')
        .trim();
    final vibeQuery = secondaryArtist.isNotEmpty
        ? '$secondaryArtist songs'
        : (cleanTitle.isNotEmpty ? '$primaryArtist $cleanTitle' : primaryArtist);

    final extraTracks = await _bridge.searchCatalog(vibeQuery, limit: 24);
    addTracks(extraTracks, requireArtistMatch: byKey.length >= 6);
    return byKey.values.take(50).toList();
  }

  Future<Track> resolveFullSongTrack(Track track) async {
    if (track.source == MusicProviderId.local ||
        track.streamType == StreamType.full ||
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
          source: MusicProviderId.youtube,
          durationSec: hit.durationSec > 0 ? hit.durationSec : track.durationSec,
          artworkUrl: track.artworkUrl.isNotEmpty ? track.artworkUrl : hit.artworkUrl,
        );
      }
    }
    return track;
  }

  static final RegExp _wikiAttributionRe = RegExp(
    r'(?:\s*\n+\s*|\s+)From Wikipedia\s*(?:\([^)]*\)|,[^\n]*)?\s*under Creative Commons[\s\S]*$',
    caseSensitive: false,
  );
  static final RegExp _artistTitleNoiseRe = RegExp(r'\s*\([^)]*\)');
  static final RegExp _ytBannerSizeRe = RegExp(r'=w\d+-h\d+-p(?:-l\d+-rj)?$');

  /// Removes Wikipedia/Creative Commons attribution footers from artist bios.
  static String cleanArtistBio(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    return trimmed.replaceFirst(_wikiAttributionRe, '').trim();
  }

  /// Normalizes wide Google User Content `-p-` artist banners into square portraits.
  static String normalizeArtistAvatarUrl(String url) {
    final clean = url.trim();
    if (clean.isEmpty) return '';
    if ((clean.contains('lh3.googleusercontent.com') || clean.contains('yt3.googleusercontent.com')) &&
        _ytBannerSizeRe.hasMatch(clean)) {
      return clean.replaceFirst(_ytBannerSizeRe, '=w544-h544-p-l90-rj');
    }
    return clean;
  }

  static String _canonicalArtistKey(String name) {
    return name
        .replaceAll(_artistTitleNoiseRe, ' ')
        .toLowerCase()
        .replaceAll(RegExp(r'[^\p{L}\p{N}\s]+', unicode: true), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  static bool _isWithinOneEdit(String a, String b) {
    if (a == b) return true;
    if ((a.length - b.length).abs() > 1) return false;
    var i = 0;
    var j = 0;
    var edits = 0;
    while (i < a.length && j < b.length) {
      if (a.codeUnitAt(i) == b.codeUnitAt(j)) {
        i++;
        j++;
        continue;
      }
      if (++edits > 1) return false;
      if (a.length > b.length) {
        i++;
      } else if (b.length > a.length) {
        j++;
      } else {
        i++;
        j++;
      }
    }
    if (i < a.length || j < b.length) edits++;
    return edits <= 1;
  }

  static bool _isCloseArtistName(String candidate, String target) {
    final nc = _canonicalArtistKey(candidate);
    final nt = _canonicalArtistKey(target);
    if (nc.isEmpty || nt.isEmpty) return false;
    if (nc == nt || nc.replaceAll(' ', '') == nt.replaceAll(' ', '')) return true;

    final cWords = nc.split(' ');
    final tWords = nt.split(' ');
    if (cWords.length != tWords.length || nt.length < 5) return false;

    var diffWords = 0;
    for (var i = 0; i < cWords.length; i++) {
      final cw = cWords[i];
      final tw = tWords[i];
      if (cw == tw) continue;
      if (cw.isEmpty || tw.isEmpty || cw[0] != tw[0] || !_isWithinOneEdit(cw, tw)) {
        return false;
      }
      diffWords++;
      if (diffWords > 1) return false;
    }
    return diffWords == 1;
  }

  bool _isLikelyMusicianWiki(dynamic data, {String? expectedName}) {
    if (data is! Map<String, dynamic>) return false;
    if (data['type'] != 'standard' || data['extract'] == null) return false;
    if (expectedName != null) {
      final title = (data['title'] ?? '').toString();
      if (!_isCloseArtistName(title, expectedName)) return false;
    }
    final extract = (data['extract'] ?? '').toString();
    final intro = extract.length > 260 ? extract.substring(0, 260) : extract;
    final combined = '${data['description'] ?? ''} $intro'.toLowerCase();
    return RegExp(
      r'\b(singer|musician|songwriter|rapper|dj|record producer|music producer|music director|band|composer|vocalist|playback singer|recording artist|performer|lyricist)s?\b',
    ).hasMatch(combined);
  }

  Future<String> _fetchDeezerArtistImage(String cleanName) async {
    final normTarget = _canonicalArtistKey(cleanName);
    if (normTarget.isEmpty) return '';
    final url =
        'https://api.deezer.com/search/artist?q=${Uri.encodeQueryComponent(cleanName)}&limit=6';
    final json = await _fetchJson(url, timeout: const Duration(seconds: 4));
    final items = (json is Map<String, dynamic> ? json['data'] : null) as List<dynamic>? ?? const [];

    String extractPic(Map<String, dynamic> raw) {
      final pic = (raw['picture_big'] ??
              raw['picture_medium'] ??
              raw['picture_xl'] ??
              raw['picture'] ??
              '')
          .toString();
      if (!pic.startsWith('http') ||
          pic.contains('/artist//') ||
          pic.contains('d41d8cd98f00b204e9800998ecf8427e')) {
        return '';
      }
      return pic;
    }

    String exactPic = '';
    var exactFans = -1;
    String closePic = '';
    var closeFans = -1;

    for (final raw in items) {
      if (raw is! Map<String, dynamic>) continue;
      final candidate = (raw['name'] ?? '').toString();
      final pic = extractPic(raw);
      if (pic.isEmpty) continue;
      final rawFans = raw['nb_fan'];
      final fans = rawFans is num ? rawFans.toInt() : 0;
      if (rawFans is num && fans < 25) continue;
      final nc = _canonicalArtistKey(candidate);
      if (nc == normTarget || nc.replaceAll(' ', '') == normTarget.replaceAll(' ', '')) {
        if (exactPic.isEmpty || fans > exactFans) {
          exactPic = pic;
          exactFans = fans;
        }
      } else if (_isCloseArtistName(candidate, cleanName)) {
        if (closePic.isEmpty || fans > closeFans) {
          closePic = pic;
          closeFans = fans;
        }
      }
    }
    return exactPic.isNotEmpty ? exactPic : closePic;
  }

  Future<Map<String, dynamic>?> _fetchMusicianWiki(
    String cleanName, {
    Duration timeout = const Duration(seconds: 4),
  }) async {
    final wikiUrls = [
      'https://en.wikipedia.org/api/rest_v1/page/summary/${Uri.encodeComponent('$cleanName (musician)')}',
      'https://en.wikipedia.org/api/rest_v1/page/summary/${Uri.encodeComponent('$cleanName (singer)')}',
      'https://en.wikipedia.org/api/rest_v1/page/summary/${Uri.encodeComponent(cleanName)}',
    ];
    final (w1, w2, w3) = await (
      _fetchJson(wikiUrls[0], timeout: timeout),
      _fetchJson(wikiUrls[1], timeout: timeout),
      _fetchJson(wikiUrls[2], timeout: timeout),
    ).wait;
    return [w1, w2, w3]
        .where((entry) => _isLikelyMusicianWiki(entry, expectedName: cleanName))
        .firstOrNull as Map<String, dynamic>?;
  }

  Future<String> fetchArtistImageUrl(String artistName) async {
    final clean = artistName.trim();
    final norm = _canonicalArtistKey(clean);
    if (norm.isEmpty || norm == 'unknown' || norm == 'unknown artist') {
      return '';
    }
    final cached = _artistImageCache[norm];
    if (cached != null) return cached;

    final (deezerImg, wiki) = await (
      _fetchDeezerArtistImage(clean),
      _fetchMusicianWiki(clean, timeout: const Duration(seconds: 4)),
    ).wait;

    final wikiThumb = (wiki?['thumbnail'] as Map<String, dynamic>?)?['source']?.toString() ?? '';
    final resolved = deezerImg.startsWith('http')
        ? deezerImg
        : (wikiThumb.startsWith('http') ? wikiThumb : '');

    if (resolved.isNotEmpty) {
      _artistImageCache[norm] = resolved;
    }
    return resolved;
  }

  Future<ArtistProfileInfo> fetchArtistProfile(
    String artistName, {
    List<Track> catalogFallback = const [],
  }) async {
    final clean = artistName.trim();
    final (nativeProfile, searched, deezerImg, wiki) = await (
      _bridge.isNativeAvailable
          ? _bridge.fetchArtistProfile(clean)
          : Future<ArtistProfileInfo?>.value(null),
      searchAllMusic(clean),
      _fetchDeezerArtistImage(clean),
      _fetchMusicianWiki(clean, timeout: const Duration(seconds: 5)),
    ).wait;

    final normArtist = _canonicalArtistKey(clean);
    bool matchesArtist(Track t) => splitArtistNames(t.artist).any((a) {
          final na = _canonicalArtistKey(a);
          if (na == normArtist) return true;
          return normArtist.length >= 4 &&
              na.length >= 4 &&
              (na.contains(normArtist) || normArtist.contains(na));
        });

    final catMatches = catalogFallback.where(matchesArtist).toList();
    final combined = _mergeDeduplicate([
      nativeProfile?.topTracks ?? const [],
      searched,
      catMatches,
    ]);
    final artistOnly = combined.where(matchesArtist).toList();
    final scopedTracks = artistOnly.isNotEmpty
        ? artistOnly
        : (nativeProfile?.topTracks ?? const <Track>[]);
    final topTracks = rankSearchTracks(
      clean,
      scopedTracks,
      sortByPopularity: true,
    ).take(25).toList();

    final genres = topTracks
        .expand((t) => t.genres)
        .where((g) => g.isNotEmpty && normalizeText(g) != 'youtube music')
        .toSet()
        .take(5)
        .toList();

    final thumb = (wiki?['thumbnail'] as Map<String, dynamic>?)?['source']?.toString() ?? '';
    final nativeArt = nativeProfile?.artworkUrl ?? '';
    final hasOfficialAudience =
        (nativeProfile?.monthlyAudience ?? '').toLowerCase().contains('monthly audience');
    final verifiedNativeArt =
        nativeArt.contains('lh3.googleusercontent.com') &&
                (hasOfficialAudience || nativeArt.contains('-p-'))
            ? normalizeArtistAvatarUrl(nativeArt)
            : '';
    final hasVerifiedNative = nativeProfile != null &&
        (nativeProfile.monthlyAudience.trim().isNotEmpty ||
            cleanArtistBio(nativeProfile.bio).isNotEmpty ||
            verifiedNativeArt.isNotEmpty);
    final isVerifiedProfile = hasVerifiedNative || deezerImg.isNotEmpty || wiki != null;

    final artworkUrl = deezerImg.isNotEmpty
        ? deezerImg
        : verifiedNativeArt.isNotEmpty
            ? verifiedNativeArt
            : thumb.isNotEmpty
                ? thumb
                : nativeArt.isNotEmpty
                    ? normalizeArtistAvatarUrl(nativeArt)
                    : '';
    if (artworkUrl.isNotEmpty && normArtist.isNotEmpty) {
      _artistImageCache[normArtist] = artworkUrl;
    }

    final monthlyAudience = nativeProfile?.monthlyAudience ?? '';
    final nativeBio = cleanArtistBio(nativeProfile?.bio ?? '');
    final rawBio = nativeBio.isNotEmpty
        ? nativeBio
        : wiki?['extract']?.toString() ??
            (topTracks.isNotEmpty
                ? '$clean has ${topTracks.length} tracks available across ${genres.isNotEmpty ? genres.join(', ') : 'live music streams'}.'
                : 'Artist details and tracks for $clean.');
    final bio = cleanArtistBio(rawBio);

    var albums = nativeProfile?.albums ?? const <RemotePlaylistSummary>[];
    var singles = nativeProfile?.singles ?? const <RemotePlaylistSummary>[];
    if (albums.isEmpty && topTracks.isNotEmpty) {
      final seenAlbums = <String>{};
      final derivedAlbums = <RemotePlaylistSummary>[];
      final derivedSingles = <RemotePlaylistSummary>[];
      for (final t in topTracks) {
        final albumTitle = t.album.trim();
        final normAlb = normalizeText(albumTitle);
        if (albumTitle.isEmpty ||
            normAlb == 'youtube music' ||
            normAlb == 'audius' ||
            normAlb == 'single' ||
            !seenAlbums.add(normAlb)) {
          continue;
        }
        final yearText = t.releaseYear != null ? '${t.releaseYear}' : '';
        final item = RemotePlaylistSummary(
          id: 'alb-${t.id}',
          title: albumTitle,
          subtitle: normAlb.contains('single') || normalizeText(t.title) == normAlb
              ? (yearText.isNotEmpty ? 'Single • $yearText' : 'Single')
              : yearText,
          artworkUrl: t.artworkUrl,
          youtubeVideoId: t.youtubeVideoId ?? '',
          itemType: (t.youtubeVideoId?.isNotEmpty ?? false) ? 'track' : 'playlist',
          explicit: t.explicit,
        );
        if (normAlb.contains('single') || normalizeText(t.title) == normAlb) {
          derivedSingles.add(item);
        } else {
          derivedAlbums.add(item);
        }
      }
      albums = derivedAlbums.take(10).toList(growable: false);
      if (singles.isEmpty) singles = derivedSingles.take(10).toList(growable: false);
    }

    return ArtistProfileInfo(
      name: nativeProfile?.name.isNotEmpty == true ? nativeProfile!.name : clean,
      subtitle: monthlyAudience.isNotEmpty
          ? monthlyAudience
          : (wiki?['description']?.toString() ?? genres.firstOrNull ?? 'Recording Artist'),
      bio: bio,
      artworkUrl: artworkUrl,
      genres: genres,
      topTracks: topTracks,
      monthlyAudience: monthlyAudience,
      albums: albums,
      singles: singles,
      playlists: nativeProfile?.playlists ?? const [],
      relatedArtists: nativeProfile?.relatedArtists ?? const [],
      albumsMoreBrowseId: nativeProfile?.albumsMoreBrowseId ?? '',
      singlesMoreBrowseId: nativeProfile?.singlesMoreBrowseId ?? '',
      playlistsMoreBrowseId: nativeProfile?.playlistsMoreBrowseId ?? '',
      isVerified: isVerifiedProfile,
    );
  }

  List<LyricLine>? _parseLrc(String? synced) {
    if (synced == null || synced.isEmpty) return null;
    final lines = <LyricLine>[];
    final linePattern = RegExp(r'^\[(\d{1,2}):(\d{2})(?:\.(\d{1,3}))?\]\s*(.*)$');
    final wordTagPattern = RegExp(r'<(\d{1,2}):(\d{2})(?:\.(\d{1,3}))?>\s*([^<]*)');

    double parseStamp(String? mStr, String? sStr, String? fStr) {
      final mins = int.tryParse(mStr ?? '0') ?? 0;
      final secs = int.tryParse(sStr ?? '0') ?? 0;
      final frac = (int.tryParse((fStr ?? '').padRight(3, '0')) ?? 0) / 1000.0;
      return mins * 60 + secs + frac;
    }

    for (final raw in synced.split(RegExp(r'\r?\n'))) {
      final m = linePattern.firstMatch(raw.trim());
      if (m == null) continue;
      final lineTime = parseStamp(m.group(1), m.group(2), m.group(3));
      final body = (m.group(4) ?? '').trim();
      if (body.isEmpty) continue;

      final wordMatches = wordTagPattern.allMatches(body).toList(growable: false);
      if (wordMatches.isNotEmpty) {
        final rawWords = <({double t, String text})>[];
        final cleanBuf = StringBuffer();
        for (final wm in wordMatches) {
          final wt = parseStamp(wm.group(1), wm.group(2), wm.group(3));
          final wText = (wm.group(4) ?? '').trim();
          if (wText.isEmpty) continue;
          if (cleanBuf.isNotEmpty) cleanBuf.write(' ');
          cleanBuf.write(wText);
          rawWords.add((t: wt, text: wText));
        }
        final cleanLine = cleanBuf.toString().trim();
        if (cleanLine.isEmpty) continue;
        final words = <LyricWord>[
          for (var i = 0; i < rawWords.length; i++)
            LyricWord(
              timeSec: rawWords[i].t,
              endSec: i + 1 < rawWords.length
                  ? rawWords[i + 1].t
                  : rawWords[i].t + 0.45,
              text: rawWords[i].text,
            ),
        ];
        lines.add(LyricLine(timeSec: lineTime, text: cleanLine, words: words));
      } else {
        lines.add(LyricLine(timeSec: lineTime, text: body));
      }
    }
    return lines.isEmpty ? null : lines;
  }

  double _scoreLrclibCandidate(
    Map<String, dynamic> item, {
    required String artist,
    required String cleanTitle,
    int? durationSec,
  }) {
    final candTitle = normalizeText((item['trackName'] ?? item['name'] ?? '').toString());
    final candArtist = normalizeText((item['artistName'] ?? '').toString());
    final normTitle = normalizeText(cleanTitle);
    final normArtist = normalizeText(artist);

    double score = 0;
    if (candTitle == normTitle) {
      score += 50;
    } else if (normTitle.isNotEmpty &&
        (candTitle.contains(normTitle) || normTitle.contains(candTitle))) {
      score += 30;
    }
    if (candArtist == normArtist) {
      score += 35;
    } else if (normArtist.isNotEmpty &&
        (candArtist.contains(normArtist) || normArtist.contains(candArtist))) {
      score += 20;
    }

    final candDur = (item['duration'] as num?)?.toDouble();
    if (durationSec != null && durationSec > 0 && candDur != null && candDur > 0) {
      final diff = (candDur - durationSec).abs();
      if (diff <= 3) {
        score += 25;
      } else if (diff <= 8) {
        score += 12;
      } else if (diff > 20) {
        score -= 18;
      }
    }

    final synced = (item['syncedLyrics']?.toString() ?? '').trim();
    final plain = (item['plainLyrics']?.toString() ?? '').trim();
    if (synced.isNotEmpty) score += 20;
    if (plain.isEmpty && synced.isEmpty) score -= 100;
    return score;
  }

  LyricsResult? _resultFromLrclibMap(
    Map<String, dynamic> map, {
    required String artist,
    required String title,
    required String source,
  }) {
    final synced = _parseLrc(map['syncedLyrics']?.toString());
    final plain = (map['plainLyrics']?.toString() ?? '').trim();
    final text = plain.isNotEmpty
        ? plain
        : (synced?.map((l) => l.text).join('\n') ?? '');
    if (text.isEmpty) return null;
    return LyricsResult(
      artist: artist,
      title: title,
      lyrics: text,
      syncedLines: synced,
      source: source,
    );
  }

  Future<LyricsResult?> _fetchWordSyncedLyrics({
    required String artist,
    required String cleanTitle,
    required String originalTitle,
    int? durationSec,
    String? endpointOverride,
  }) async {
    final endpoint = (endpointOverride ?? wordSyncEndpoint).trim().replaceAll(RegExp(r'/+$'), '');
    if (endpoint.isEmpty || !_wordSyncBreaker.isAllowing()) return null;

    final query = StringBuffer(
      '$endpoint?artist=${Uri.encodeQueryComponent(artist)}&title=${Uri.encodeQueryComponent(cleanTitle)}',
    );
    if (durationSec != null && durationSec > 0) {
      query.write('&duration=$durationSec');
    }
    final data = await _fetchJson(query.toString(), timeout: const Duration(milliseconds: 3500));
    if (data is! Map<String, dynamic>) {
      _wordSyncBreaker.recordFailure();
      return null;
    }
    _wordSyncBreaker.recordSuccess();

    final rawLines = data['lyrics'];
    if (rawLines is! List || rawLines.isEmpty) return null;
    final parsed = <LyricLine>[];
    final plainBuf = StringBuffer();

    for (final raw in rawLines) {
      if (raw is! Map) continue;
      final m = Map<String, dynamic>.from(raw);
      final text = (m['text'] ?? '').toString().trim();
      final startMs = (m['time'] as num?)?.toDouble() ?? (m['startTimeMs'] as num?)?.toDouble() ?? 0.0;
      if (text.isEmpty) continue;

      final rawWords = m['syllabus'] ?? m['words'];
      List<LyricWord>? words;
      if (rawWords is List && rawWords.isNotEmpty) {
        final wl = <LyricWord>[];
        for (final wRaw in rawWords) {
          if (wRaw is! Map) continue;
          final wm = Map<String, dynamic>.from(wRaw);
          final wt = (wm['text'] ?? '').toString().trim();
          final ws = (wm['time'] as num?)?.toDouble() ?? (wm['startTimeMs'] as num?)?.toDouble() ?? startMs;
          final wd = (wm['duration'] as num?)?.toDouble() ?? (wm['durationMs'] as num?)?.toDouble() ?? 350.0;
          if (wt.isEmpty) continue;
          wl.add(LyricWord(
            timeSec: ws / 1000.0,
            endSec: (ws + math.max(80.0, wd)) / 1000.0,
            text: wt,
          ));
        }
        if (wl.isNotEmpty) words = wl;
      }
      parsed.add(LyricLine(timeSec: startMs / 1000.0, text: text, words: words));
      if (plainBuf.isNotEmpty) plainBuf.write('\n');
      plainBuf.write(text);
    }
    if (parsed.isEmpty) return null;
    return LyricsResult(
      artist: artist,
      title: originalTitle,
      lyrics: plainBuf.toString(),
      syncedLines: parsed,
      source: 'word-sync',
    );
  }

  Future<LyricsResult> fetchLyrics(
    String artist,
    String title, {
    String? youtubeVideoId,
    int? durationSec,
    bool forceRefresh = false,
    String? wordSyncEndpointOverride,
  }) async {
    final stripped = title.replaceAll(RegExp(r'\s*\([^)]*\)'), '').trim();
    final cleanTitle = stripped.isNotEmpty ? stripped : title.trim();
    final cacheKey = LyricsCache.keyFor(
      artist: artist,
      title: cleanTitle,
      youtubeVideoId: youtubeVideoId,
    );

    if (!forceRefresh) {
      final cached = await LyricsCache.instance.get(cacheKey);
      if (cached != null) return cached;
    }

    LyricsResult? bestPlain;

    // 1. Optional word-synced provider (if configured & circuit closed).
    final wordSyncResult = await _fetchWordSyncedLyrics(
      artist: artist,
      cleanTitle: cleanTitle,
      originalTitle: title,
      durationSec: durationSec,
      endpointOverride: wordSyncEndpointOverride,
    );
    if (wordSyncResult != null) {
      await LyricsCache.instance.put(cacheKey, wordSyncResult);
      return wordSyncResult;
    }

    // 2. LRCLIB /api/get (exact match with optional duration).
    if (_lrclibBreaker.isAllowing()) {
      final getUrl = StringBuffer(
        'https://lrclib.net/api/get?artist_name=${Uri.encodeQueryComponent(artist)}&track_name=${Uri.encodeQueryComponent(cleanTitle)}',
      );
      if (durationSec != null && durationSec > 0) {
        getUrl.write('&duration=$durationSec');
      }
      final lrc = await _fetchJson(getUrl.toString(), timeout: const Duration(seconds: 6));
      if (lrc is Map<String, dynamic>) {
        _lrclibBreaker.recordSuccess();
        final res = _resultFromLrclibMap(
          lrc,
          artist: artist,
          title: title,
          source: 'lrclib',
        );
        if (res != null && res.syncedLines != null && res.syncedLines!.isNotEmpty) {
          await LyricsCache.instance.put(cacheKey, res);
          return res;
        }
        if (res != null) bestPlain = res;
      } else {
        _lrclibBreaker.recordFailure();
      }
    }

    // 3. LRCLIB /api/search fallback (finds synced matches missed by /api/get).
    if (_lrclibBreaker.isAllowing()) {
      final searchUrl =
          'https://lrclib.net/api/search?q=${Uri.encodeQueryComponent('$artist $cleanTitle')}';
      final list = await _fetchJson(searchUrl, timeout: const Duration(seconds: 6));
      if (list is List) {
        _lrclibBreaker.recordSuccess();
        if (list.isNotEmpty) {
          Map<String, dynamic>? bestMap;
          var bestScore = -1.0;
          for (final entry in list) {
            if (entry is! Map) continue;
            final map = Map<String, dynamic>.from(entry);
            final score = _scoreLrclibCandidate(
              map,
              artist: artist,
              cleanTitle: cleanTitle,
              durationSec: durationSec,
            );
            if (score > bestScore) {
              bestScore = score;
              bestMap = map;
            }
          }
          if (bestMap != null && bestScore >= 40) {
            final res = _resultFromLrclibMap(
              bestMap,
              artist: artist,
              title: title,
              source: 'lrclib-search',
            );
            if (res != null && res.syncedLines != null && res.syncedLines!.isNotEmpty) {
              await LyricsCache.instance.put(cacheKey, res);
              return res;
            }
            bestPlain ??= res;
          }
        }
      } else {
        _lrclibBreaker.recordFailure();
      }
    }

    // 4. YouTube Music lyricsBrowseId (strong fallback for regional/indie tracks).
    final cleanVid = (youtubeVideoId ?? '').replaceFirst('yt-', '').trim();
    if (cleanVid.isNotEmpty && _bridge.isNativeAvailable && _ytmusicLyricsBreaker.isAllowing()) {
      try {
        final ytm = await _bridge.fetchYoutubeMusicLyrics(cleanVid);
        if (ytm != null) {
          _ytmusicLyricsBreaker.recordSuccess();
          final text = (ytm['lyrics']?.toString() ?? '').trim();
          final rawSynced = ytm['syncedLines'];
          List<LyricLine>? synced;
          if (rawSynced is List) {
            final parsed = rawSynced
                .whereType<Map>()
                .map((m) => LyricLine(
                      timeSec: (m['timeSec'] as num?)?.toDouble() ?? 0.0,
                      text: (m['text'] ?? '').toString().trim(),
                    ))
                .where((l) => l.text.isNotEmpty)
                .toList(growable: false);
            if (parsed.isNotEmpty) synced = parsed;
          }
          if (text.isNotEmpty) {
            final res = LyricsResult(
              artist: artist,
              title: title,
              lyrics: text,
              syncedLines: synced,
              source: 'ytmusic',
            );
            if (synced != null && synced.isNotEmpty) {
              await LyricsCache.instance.put(cacheKey, res);
              return res;
            }
            bestPlain ??= res;
          }
        }
      } catch (_) {
        _ytmusicLyricsBreaker.recordFailure();
      }
    }

    if (bestPlain != null) {
      await LyricsCache.instance.put(cacheKey, bestPlain);
      return bestPlain;
    }

    // 5. api.lyrics.ovh final fallback.
    if (_lyricsOvhBreaker.isAllowing()) {
      final ovhUrl =
          'https://api.lyrics.ovh/v1/${Uri.encodeComponent(artist)}/${Uri.encodeComponent(cleanTitle)}';
      final ovh = await _fetchJson(ovhUrl, timeout: const Duration(seconds: 6));
      if (ovh is Map<String, dynamic>) {
        _lyricsOvhBreaker.recordSuccess();
        final text = (ovh['lyrics']?.toString() ?? '').trim();
        if (text.isNotEmpty) {
          final res = LyricsResult(
            artist: artist,
            title: title,
            lyrics: text,
            source: 'lyricsovh',
          );
          await LyricsCache.instance.put(cacheKey, res);
          return res;
        }
      } else {
        _lyricsOvhBreaker.recordFailure();
      }
    }

    final unavailable = LyricsResult(
      artist: artist,
      title: title,
      lyrics: 'Lyrics are not available for this track right now.',
      source: 'unavailable',
    );
    await LyricsCache.instance.put(cacheKey, unavailable);
    return unavailable;
  }

  // CC0 photograph of Shiva Nataraja used for devotional category artwork.
  static const String _devotionalArtworkUrl =
      'https://thumb.wikimedia.org/wikipedia/commons/thumb/b/b0/Shiva_as_Lord_of_the_Dance_%28Nataraja%29.jpg/500px-Shiva_as_Lord_of_the_Dance_%28Nataraja%29.jpg';

  static bool _isDevotionalCategory(String title, String query) {
    final normalized = normalizeText('$title $query');
    return RegExp(r'\b(devotional|bhakti|bhajan|spiritual)\b').hasMatch(normalized);
  }

  static const List<ExploreCategory> defaultExploreCategories = [
    ExploreCategory(id: 'cat-hindi', title: 'Hindi', colorValue: 0xFFE91E63, query: 'Hindi Bollywood Hits'),
    ExploreCategory(id: 'cat-punjabi', title: 'Punjabi', colorValue: 0xFFFF5722, query: 'Punjabi Hits'),
    ExploreCategory(id: 'cat-indian-hiphop', title: 'Indian Hip-Hop', colorValue: 0xFFD97706, query: 'Indian Hip Hop Desi Rap'),
    ExploreCategory(id: 'cat-charts', title: 'Charts', colorValue: 0xFF2563EB, query: 'Top Trending Songs'),
    ExploreCategory(id: 'cat-chill', title: 'Chill', colorValue: 0xFF0891B2, query: 'Chill Indie Vibes'),
    ExploreCategory(id: 'cat-workout', title: 'Workout', colorValue: 0xFFDC2626, query: 'Workout Energy Hits'),
    ExploreCategory(id: 'cat-focus', title: 'Focus', colorValue: 0xFF7C3AED, query: 'Lo-Fi Study Focus'),
    ExploreCategory(id: 'cat-love', title: 'Romance', colorValue: 0xFFDB2777, query: 'Romantic Hindi Songs'),
    ExploreCategory(id: 'cat-sleep', title: 'Sleep', colorValue: 0xFF1E3A8A, query: 'Calm Ambient Sleep'),
    ExploreCategory(id: 'cat-party', title: 'Party', colorValue: 0xFF9333EA, query: 'Party Dance Anthems'),
    ExploreCategory(id: 'cat-90s', title: '90s Hits', colorValue: 0xFFB45309, query: '90s Bollywood Hits'),
    ExploreCategory(id: 'cat-lofi', title: 'Lo-Fi', colorValue: 0xFF475569, query: 'Lo-Fi Beats'),
    ExploreCategory(id: 'cat-rock', title: 'Rock', colorValue: 0xFF3F3F46, query: 'Classic Alternative Rock'),
    ExploreCategory(id: 'cat-indie', title: 'Indie', colorValue: 0xFF15803D, query: 'Indie Pop India'),
    ExploreCategory(id: 'cat-pop', title: 'Pop', colorValue: 0xFFBE185D, query: 'Modern Pop Hits'),
    ExploreCategory(id: 'cat-classical', title: 'Classical', colorValue: 0xFF1D4ED8, query: 'Classical Instrumental'),
    ExploreCategory(
      id: 'cat-devotional',
      title: 'Devotional',
      colorValue: 0xFFD97706,
      query: 'Hindu devotional bhajans Krishna Shiva Vishnu Ganesh',
      artworkUrl: _devotionalArtworkUrl,
    ),
  ];

  static String _pickArtworkForCategory(
    String title,
    String query,
    List<Track> catalog,
    int fallbackIndex,
  ) {
    if (_isDevotionalCategory(title, query)) return _devotionalArtworkUrl;
    final withArt = catalog.where((t) => t.artworkUrl.isNotEmpty).toList(growable: false);
    if (withArt.isEmpty) return '';
    final tokens = normalizeText('$title $query')
        .split(' ')
        .where((w) => w.length >= 3)
        .toSet();
    for (final t in withArt) {
      final hay = normalizeText('${t.title} ${t.artist} ${t.album} ${t.genres.join(' ')} ${t.moods.join(' ')}');
      if (tokens.any(hay.contains)) {
        return t.artworkUrl;
      }
    }
    return withArt[fallbackIndex % withArt.length].artworkUrl;
  }

  Future<List<ExploreCategory>> fetchExploreCategories({
    String? countryCode,
    List<Track> catalogFallback = const [],
  }) async {
    final nativeCats = await _bridge.fetchExploreCategories(countryCode: countryCode);
    final merged = <ExploreCategory>[];
    final seenTitles = <String>{};

    for (var i = 0; i < nativeCats.length; i++) {
      final cat = nativeCats[i];
      final key = cat.title.toLowerCase();
      if (!seenTitles.add(key)) continue;
      final defaultMatch = defaultExploreCategories
          .where((d) => d.title.toLowerCase() == key)
          .firstOrNull;
      final paletteColor = defaultMatch?.colorValue ??
          defaultExploreCategories[i % defaultExploreCategories.length].colorValue;
      final art = _isDevotionalCategory(cat.title, cat.query)
          ? _devotionalArtworkUrl
          : (cat.artworkUrl.isNotEmpty
                ? cat.artworkUrl
                : _pickArtworkForCategory(cat.title, cat.query, catalogFallback, i));
      merged.add(
        cat.copyWith(
          colorValue: cat.colorValue != 0xFF7C5CFF ? cat.colorValue : paletteColor,
          artworkUrl: art,
        ),
      );
    }

    for (var i = 0; i < defaultExploreCategories.length; i++) {
      final cat = defaultExploreCategories[i];
      if (!seenTitles.add(cat.title.toLowerCase())) continue;
      final art = _pickArtworkForCategory(cat.title, cat.query, catalogFallback, i);
      merged.add(cat.copyWith(artworkUrl: art));
    }

    final visible = merged.take(24).toList();
    final devotionalCategory = merged
        .skip(visible.length)
        .where((cat) => _isDevotionalCategory(cat.title, cat.query))
        .firstOrNull;
    if (devotionalCategory != null &&
        !visible.any((cat) => _isDevotionalCategory(cat.title, cat.query))) {
      visible[visible.length - 1] = devotionalCategory;
    }
    return visible;
  }

  Future<BrowseCategoryResult> fetchBrowseCategory(
    ExploreCategory category, {
    List<Track> catalogFallback = const [],
  }) async {
    final query = category.query.isNotEmpty ? category.query : category.title;
    final native = await _bridge.fetchBrowseCategory(
      browseId: category.browseId,
      params: category.params,
      fallbackQuery: query,
      limit: 24,
    );
    if (native.tracks.isNotEmpty || native.playlists.isNotEmpty) {
      return native;
    }

    final searched = await searchAllMusic(query);
    if (searched.isNotEmpty) {
      return BrowseCategoryResult(tracks: searched);
    }

    final needle = normalizeText(category.title);
    final matchedLocal = catalogFallback
        .where(
          (t) =>
              normalizeText('${t.title} ${t.artist} ${t.genres.join(' ')} ${t.moods.join(' ')}')
                  .contains(needle),
        )
        .toList(growable: false);
    return BrowseCategoryResult(
      tracks: matchedLocal.isNotEmpty
          ? matchedLocal
          : catalogFallback.take(12).toList(growable: false),
    );
  }

  Future<List<HomeShelf>> fetchHomeShelves({
    String? countryCode,
    TasteProfile? tasteProfile,
    List<Track> catalogFallback = const [],
  }) async {
    final nativeShelves = await _bridge.fetchHomeShelves(countryCode: countryCode);
    if (nativeShelves.isNotEmpty) {
      return nativeShelves;
    }
    return buildFallbackHomeShelves(
      tasteProfile: tasteProfile ?? const TasteProfile(),
      catalog: catalogFallback,
    );
  }

  static bool isPlaylistSummary(RemotePlaylistSummary item) {
    final bid = item.browseId.trim();
    final pid = item.playlistId.trim();
    final sub = item.subtitle.trim().toLowerCase();
    if (bid.startsWith('MPREb') ||
        bid.startsWith('OLAK') ||
        bid.startsWith('UC') ||
        pid.startsWith('OLAK') ||
        pid.startsWith('RDAMVM')) {
      return false;
    }
    if (sub.startsWith('single') ||
        sub.startsWith('album') ||
        sub == 'ep' ||
        sub.startsWith('ep ') ||
        sub.startsWith('song') ||
        sub.startsWith('video') ||
        sub.startsWith('podcast') ||
        sub.startsWith('artist') ||
        sub.contains('• single') ||
        sub.contains('· single') ||
        sub.contains('• album') ||
        sub.contains('· album')) {
      return false;
    }
    return true;
  }

  Future<List<RemotePlaylistSummary>> searchPlaylists(String query, {int limit = 14}) async {
    final clean = query.trim();
    if (clean.isEmpty) return const [];
    final hit = _summaryMetaCache[clean.toLowerCase()];
    if (hit != null && hit.expiresAt.isAfter(DateTime.now())) {
      final summaryPls = hit.summary.playlists.where(isPlaylistSummary).toList(growable: false);
      if (summaryPls.length >= math.min(4, limit)) {
        return summaryPls.take(limit).toList(growable: false);
      }
    }
    final raw = await _bridge.searchPlaylists(clean, limit: limit);
    return raw.where(isPlaylistSummary).toList(growable: false);
  }

  Future<RemotePlaylistDetail> fetchPlaylistTracks({
    required RemotePlaylistSummary summary,
    List<Track> catalogFallback = const [],
    int limit = 300,
  }) async {
    if (summary.browseId.isNotEmpty || summary.playlistId.isNotEmpty) {
      final native = await _bridge.fetchPlaylistTracks(
        playlistId: summary.playlistId,
        browseId: summary.browseId,
        limit: limit,
      );
      if (native.tracks.isNotEmpty) {
        return native;
      }
    }

    final fallback = await searchAllMusic(summary.title);
    final tracks = fallback.isNotEmpty
        ? fallback
        : catalogFallback.take(12).toList(growable: false);
    return RemotePlaylistDetail(
      title: summary.title,
      subtitle: summary.subtitle,
      artworkUrl: summary.artworkUrl,
      tracks: tracks,
    );
  }

  static List<HomeShelf> buildFallbackHomeShelves({
    required TasteProfile tasteProfile,
    required List<Track> catalog,
  }) {
    if (catalog.isEmpty) return const [];
    final shelves = <HomeShelf>[];

    RemotePlaylistSummary toCard(Track t) => RemotePlaylistSummary(
          id: t.id,
          title: t.title,
          subtitle: t.artist,
          artworkUrl: t.artworkUrl,
          youtubeVideoId: t.youtubeVideoId ?? '',
          itemType: (t.youtubeVideoId?.isNotEmpty ?? false) ? 'track' : 'playlist',
        );

    // 1. Similar to Top Listened Artists
    final artistCounts = <String, int>{};
    for (final t in catalog) {
      final count = tasteProfile.playCounts[t.id] ?? 0;
      if (count > 0) {
        for (final a in splitArtistNames(t.artist)) {
          artistCounts[a] = (artistCounts[a] ?? 0) + count;
        }
      }
    }
    if (artistCounts.isEmpty) {
      for (final t in catalog.take(6)) {
        final primary = splitArtistNames(t.artist).firstOrNull;
        if (primary != null && primary.isNotEmpty) {
          artistCounts[primary] = (artistCounts[primary] ?? 0) + 1;
        }
      }
    }
    final topArtists = artistCounts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    for (final entry in topArtists.take(2)) {
      final needle = normalizeText(entry.key);
      final artistMatches = catalog
          .where((t) => normalizeText(t.artist).contains(needle))
          .toList(growable: false);
      final related = artistMatches.isNotEmpty
          ? artistMatches
          : catalog.take(6).toList(growable: false);
      final headerArt = related.map((t) => t.artworkUrl).where((u) => u.isNotEmpty).firstOrNull ?? '';
      shelves.add(
        HomeShelf(
          id: 'similar-${needle.replaceAll(' ', '-')}',
          title: 'Similar to ${entry.key}',
          strapline: 'SIMILAR TO',
          kind: HomeShelfKind.similarToArtist,
          headerArtworkUrl: headerArt,
          items: related.take(8).map(toCard).toList(growable: false),
        ),
      );
    }

    // 2. Trending Community Playlists (2x2 collage cards)
    final withArt = catalog.where((t) => t.artworkUrl.isNotEmpty).toList(growable: false);
    List<String> collageAt(int offset) {
      if (withArt.isEmpty) return const [];
      return [
        for (var i = 0; i < 4; i++) withArt[(offset + i) % withArt.length].artworkUrl,
      ];
    }

    shelves.add(
      HomeShelf(
        id: 'community-playlists',
        title: 'Trending community playlists',
        kind: HomeShelfKind.communityPlaylists,
        items: [
          RemotePlaylistSummary(
            id: 'comm-chill',
            title: 'Late Night Essentials',
            subtitle: 'Curated Mix • ${catalog.length} tracks',
            artworkUrl: withArt.firstOrNull?.artworkUrl ?? '',
            collageArtworks: collageAt(0),
          ),
          RemotePlaylistSummary(
            id: 'comm-indie',
            title: 'Indie & Acoustic Gems',
            subtitle: 'Community Mix • Chill',
            artworkUrl: withArt.length > 1 ? withArt[1].artworkUrl : (withArt.firstOrNull?.artworkUrl ?? ''),
            collageArtworks: collageAt(2),
          ),
          RemotePlaylistSummary(
            id: 'comm-hype',
            title: 'Workout & Drive Mix',
            subtitle: 'Community Mix • Upbeat',
            artworkUrl: withArt.length > 2 ? withArt[2].artworkUrl : (withArt.firstOrNull?.artworkUrl ?? ''),
            collageArtworks: collageAt(4),
          ),
        ],
      ),
    );

    // 3. New Releases shelf
    shelves.add(
      HomeShelf(
        id: 'new-releases',
        title: 'New releases',
        strapline: 'FRESH IN YOUR MIX',
        kind: HomeShelfKind.newReleases,
        items: catalog.take(10).map(toCard).toList(growable: false),
      ),
    );

    return shelves;
  }
}

class _ProviderBreaker {
  _ProviderBreaker(this.name);

  final String name;
  static const int _failureThreshold = 3;
  static const Duration _cooldown = Duration(seconds: 45);

  int _failures = 0;
  DateTime? _openUntil;

  bool isAllowing() {
    final until = _openUntil;
    return until == null || !DateTime.now().isBefore(until);
  }

  void recordSuccess() {
    _failures = 0;
    _openUntil = null;
  }

  void recordFailure() {
    _failures++;
    if (_failures >= _failureThreshold) {
      _openUntil = DateTime.now().add(_cooldown);
      DiagLog.instance.warn(
        'lyrics',
        '$name circuit open for ${_cooldown.inSeconds}s after $_failures failures',
      );
    }
  }
}

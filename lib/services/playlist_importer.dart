import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:http/http.dart' as http;
import '../core/format_utils.dart';
import '../models/music_models.dart';
import 'music_apis.dart';

class ImportTrackSpec {
  const ImportTrackSpec({
    required this.title,
    this.artist = '',
    this.durationSec = 0,
    this.rawLine = '',
    this.allowSwappedOrientation = false,
  });

  final String title;
  final String artist;
  final int durationSec;
  final String rawLine;
  final bool allowSwappedOrientation;

  String get primaryQuery =>
      artist.isNotEmpty ? '${title.trim()} ${artist.trim()}' : title.trim();

  String get artistFirstQuery =>
      artist.isNotEmpty ? '${artist.trim()} - ${title.trim()}' : title.trim();
}

class ImportedPlaylistResult {
  const ImportedPlaylistResult({
    required this.suggestedTitle,
    required this.tracks,
    required this.unmatchedLines,
  });

  final String suggestedTitle;
  final List<Track> tracks;
  final List<String> unmatchedLines;
}

/// Imports playlists from a Spotify playlist URL, YouTube / YouTube Music
/// playlist URL (`list=...`), or plain-text `"Song - Artist"` lines (up to 250)
/// with strict artist, title, version, and duration matching.
class PlaylistImporter {
  const PlaylistImporter._();

  static final RegExp _listParamRe = RegExp(r'[?&]list=([A-Za-z0-9_-]{8,})');
  static final RegExp _rawPlaylistIdRe = RegExp(r'^(PL|OLAK5uy_|RD|UU|FL|VLPL)[A-Za-z0-9_-]{8,}$');
  static final RegExp _spotifyUrlRe = RegExp(
    r'(?:open\.spotify\.com/(?:intl-[a-z-]+/)?(?:embed/)?playlist/|spotify:playlist:)([A-Za-z0-9]{10,40})',
    caseSensitive: false,
  );
  static final RegExp _spotifyShortUrlRe = RegExp(
    r'https?://(?:spotify\.link|spotify\.app\.link)/[A-Za-z0-9_-]+',
    caseSensitive: false,
  );
  static final RegExp _nextDataRe = RegExp(
    r'<script[^>]*id="__NEXT_DATA__"[^>]*>(.*?)</script>',
    dotAll: true,
    caseSensitive: false,
  );
  static final RegExp _ogTitleRe = RegExp(
    r'<meta[^>]+property=["\x27]og:title["\x27][^>]+content=["\x27]([^"\x27]+)["\x27]',
    caseSensitive: false,
  );
  static final RegExp _leadingBulletRe = RegExp(r'^\s*(?:\d+[\.\)\-:]|[\*\-\u2022])\s+');
  static final RegExp _titleParensNoiseRe = RegExp(
    r'\s*[\(\[]\s*(?:feat\.?|ft\.?|with\s+[^\)\]]+|from\s+[^\)\]]+|official\s*\w*|lyric(?:al)?\s*\w*|audio|video|hd|4k|remaster(?:ed)?(?:\s+\d{4})?|bonus\s+track|explicit|clean)[^\)\]]*[\)\]]',
    caseSensitive: false,
  );
  static final RegExp _featuredSuffixRe = RegExp(
    r'\s+(?:feat\.?|ft\.?)\s+.*$',
    caseSensitive: false,
  );
  static final RegExp _derivativeVersionRe = RegExp(
    r'\b(slowed|reverb|nightcore|sped up|8d audio|8d|cover|karaoke|instrumental|unplugged|acoustic|remix|lofi|lo-fi|mashup|jukebox|ringtone|reaction|live at|live from)\b',
    caseSensitive: false,
  );

  /// Extracts a YouTube playlist ID when [rawInput] looks like a playlist URL or ID.
  static String? extractYouTubePlaylistId(String rawInput) {
    final trimmed = rawInput.trim();
    if (trimmed.isEmpty) return null;
    final paramMatch = _listParamRe.firstMatch(trimmed);
    if (paramMatch != null) return paramMatch.group(1);
    if (_rawPlaylistIdRe.hasMatch(trimmed)) return trimmed;
    return null;
  }

  /// Extracts a Spotify playlist ID when [rawInput] contains an open.spotify.com
  /// playlist URL or `spotify:playlist:` URI.
  static String? extractSpotifyPlaylistId(String rawInput) {
    final trimmed = rawInput.trim();
    if (trimmed.isEmpty) return null;
    final m = _spotifyUrlRe.firstMatch(trimmed);
    return m?.group(1);
  }

  /// Parses Spotify's public `/embed/playlist/<id>` HTML (`__NEXT_DATA__` or
  /// fallback metadata) into a playlist title and structured [ImportTrackSpec] items.
  static ({String title, List<ImportTrackSpec> specs}) parseSpotifyEmbedHtml(String html) {
    var title = 'Spotify Import';
    final specs = <ImportTrackSpec>[];
    final seen = <String>{};

    final nextMatch = _nextDataRe.firstMatch(html);
    if (nextMatch != null) {
      try {
        final root = jsonDecode(nextMatch.group(1)!) as Map<String, dynamic>;
        final props = root['props'] as Map<String, dynamic>?;
        final pageProps = props?['pageProps'] as Map<String, dynamic>?;
        final state = pageProps?['state'] as Map<String, dynamic>?;
        final data = state?['data'] as Map<String, dynamic>?;
        final entity = data?['entity'] as Map<String, dynamic>?;
        if (entity != null) {
          final rawName = (entity['name'] ?? entity['title'] ?? '').toString().trim();
          if (rawName.isNotEmpty) title = rawName;
          final rawTracks = entity['trackList'] as List<dynamic>? ?? const [];
          for (final item in rawTracks) {
            if (item is! Map<String, dynamic>) continue;
            final songTitle = (item['title'] ?? '').toString().replaceAll('\u00A0', ' ').trim();
            var artist = (item['subtitle'] ?? '').toString().replaceAll('\u00A0', ' ').trim();
            if (artist.isEmpty && item['artists'] is List) {
              artist = (item['artists'] as List<dynamic>)
                  .whereType<Map<dynamic, dynamic>>()
                  .map((a) => (a['name'] ?? '').toString().trim())
                  .where((n) => n.isNotEmpty)
                  .join(', ');
            }
            if (songTitle.isEmpty) continue;
            final durMs = (item['duration'] as num?) ?? (item['duration_ms'] as num?) ?? 0;
            final durationSec = durMs > 1000 ? (durMs / 1000).round() : durMs.round();
            final key = '${normalizeText(songTitle)}|${normalizeText(artist)}';
            if (seen.add(key)) {
              specs.add(
                ImportTrackSpec(
                  title: songTitle,
                  artist: artist,
                  durationSec: durationSec,
                  rawLine: artist.isNotEmpty ? '$songTitle - $artist' : songTitle,
                ),
              );
            }
          }
        }
      } catch (_) {}
    }

    if (title == 'Spotify Import') {
      final og = _ogTitleRe.firstMatch(html);
      final rawOg = og?.group(1)?.trim() ?? '';
      if (rawOg.isNotEmpty) title = rawOg;
    }

    return (title: title, specs: specs);
  }

  /// Parses multi-line plain-text song entries into normalized query strings,
  /// stripping numbering/bullets and capping at [maxLines] entries.
  static List<String> parseTracklistLines(String rawText, {int maxLines = 250}) {
    return parseStructuredTrackLines(rawText, maxLines: maxLines)
        .map((s) => s.artist.isNotEmpty ? '${s.title} ${s.artist}' : s.title)
        .toList(growable: false);
  }

  /// Parses multi-line plain-text entries (`"Title - Artist"`, `"Artist - Title"`,
  /// `"Title | Artist"`, or standalone titles) preserving structured title & artist.
  static List<ImportTrackSpec> parseStructuredTrackLines(String rawText, {int maxLines = 250}) {
    final seen = <String>{};
    final specs = <ImportTrackSpec>[];
    final sepRe = RegExp(r'\s+(?:[\u2014\u2013\|]|-)\s+');

    for (final rawLine in rawText.split(RegExp(r'\r?\n'))) {
      final withoutBullet = rawLine.replaceFirst(_leadingBulletRe, '').trim();
      if (withoutBullet.length < 2) continue;

      final match = sepRe.firstMatch(withoutBullet);
      late final ImportTrackSpec spec;
      if (match != null) {
        final left = withoutBullet.substring(0, match.start).replaceAll(RegExp(r'\s+'), ' ').trim();
        final right = withoutBullet.substring(match.end).replaceAll(RegExp(r'\s+'), ' ').trim();
        if (left.isEmpty || right.isEmpty) {
          final single = (left.isNotEmpty ? left : right).trim();
          spec = ImportTrackSpec(title: single, rawLine: withoutBullet);
        } else {
          spec = ImportTrackSpec(
            title: left,
            artist: right,
            rawLine: withoutBullet,
            allowSwappedOrientation: true,
          );
        }
      } else {
        final normalizedSpaces = withoutBullet.replaceAll(RegExp(r'\s+'), ' ').trim();
        spec = ImportTrackSpec(title: normalizedSpaces, rawLine: withoutBullet);
      }

      final key = '${spec.title.toLowerCase()}|${spec.artist.toLowerCase()}';
      if (seen.add(key)) {
        specs.add(spec);
        if (specs.length >= maxLines) break;
      }
    }
    return specs;
  }

  static String _cleanCoreTitle(String raw) {
    final noParens = raw.replaceAll(_titleParensNoiseRe, ' ');
    final noFeat = noParens.replaceAll(_featuredSuffixRe, ' ');
    return normalizeText(noFeat).replaceAll(RegExp(r'[^a-z0-9\s]+'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  static String _cleanCoreArtist(String raw) {
    return normalizeText(raw).replaceAll(RegExp(r'[^a-z0-9\s]+'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  static Set<String> _tokens(String clean) =>
      clean.split(' ').where((w) => w.length >= 2).toSet();

  static double _jaccard(Set<String> a, Set<String> b) {
    if (a.isEmpty || b.isEmpty) return 0.0;
    final overlap = a.intersection(b).length;
    final union = a.union(b).length;
    return union == 0 ? 0.0 : overlap / union;
  }

  static int _scoreSingleOrientation(Track candidate, ImportTrackSpec spec) {
    final candTitle = _cleanCoreTitle(candidate.title);
    final targetTitle = _cleanCoreTitle(spec.title);
    if (candTitle.isEmpty || targetTitle.isEmpty) return -300;

    final candTitleTokens = _tokens(candTitle);
    final targetTitleTokens = _tokens(targetTitle);
    final titleExact = candTitle == targetTitle;
    final titlePrefix = candTitle.startsWith('$targetTitle ') || targetTitle.startsWith('$candTitle ');
    final titleContains = candTitle.contains(targetTitle) || targetTitle.contains(candTitle);
    final titleSim = titleExact ? 1.0 : _jaccard(candTitleTokens, targetTitleTokens);

    var score = 0;
    if (titleExact) {
      score += 130;
    } else if (titlePrefix) {
      score += 90;
    } else if (titleContains && titleSim >= 0.45) {
      score += 70 + (titleSim * 25).round();
    } else if (titleSim >= 0.5) {
      score += 45 + (titleSim * 45).round();
    } else {
      score -= 130;
    }

    // Strict artist verification
    if (spec.artist.trim().isNotEmpty) {
      final targetArtists = splitArtistNames(spec.artist)
          .map(_cleanCoreArtist)
          .where((a) => a.isNotEmpty)
          .toList(growable: false);
      final candArtists = splitArtistNames(candidate.artist)
          .map(_cleanCoreArtist)
          .where((a) => a.isNotEmpty)
          .toList(growable: false);
      final candArtistFull = _cleanCoreArtist(candidate.artist);
      final candTitleRawNorm = _cleanCoreArtist(candidate.title);

      var matchedArtistCount = 0;
      var primaryMatched = false;
      var bestArtistSim = 0.0;

      for (var i = 0; i < targetArtists.length; i++) {
        final ta = targetArtists[i];
        final exactOrSub = candArtists.any((ca) => ca == ta || ca.contains(ta) || ta.contains(ca)) ||
            candArtistFull.contains(ta) ||
            candTitleRawNorm.contains(ta);
        if (exactOrSub) {
          matchedArtistCount++;
          if (i == 0) primaryMatched = true;
          bestArtistSim = 1.0;
        } else {
          final tTokens = _tokens(ta);
          for (final ca in candArtists) {
            final sim = _jaccard(tTokens, _tokens(ca));
            if (sim > bestArtistSim) bestArtistSim = sim;
          }
        }
      }

      if (matchedArtistCount == targetArtists.length && targetArtists.isNotEmpty) {
        score += 150;
      } else if (primaryMatched) {
        score += 125;
      } else if (matchedArtistCount > 0) {
        score += 100;
      } else if (bestArtistSim >= 0.5) {
        score += (65 * bestArtistSim).round();
      } else {
        // Different singer / cover artist -> strongly penalize
        score -= 165;
      }
    }

    // Penalize unwanted fan versions (Slowed/Reverb/Cover/Remix/Karaoke/8D) unless asked for
    final specDerivatives = _derivativeVersionRe
        .allMatches('${spec.title} ${spec.artist}')
        .map((m) => m.group(0)!.toLowerCase())
        .toSet();
    final candDerivatives = _derivativeVersionRe
        .allMatches('${candidate.title} ${candidate.artist}')
        .map((m) => m.group(0)!.toLowerCase())
        .toSet();
    final unwantedCount = candDerivatives.difference(specDerivatives).length;
    if (unwantedCount > 0) {
      score -= 115 * unwantedCount;
    }

    // Duration proximity check when reference duration is known (e.g. Spotify trackList)
    if (spec.durationSec > 0 && candidate.durationSec > 0) {
      final diff = (spec.durationSec - candidate.durationSec).abs();
      if (diff <= 5) {
        score += 40;
      } else if (diff <= 15) {
        score += 24;
      } else if (diff <= 30) {
        score += 8;
      } else if (diff > 60) {
        score -= math.min(90, 45 + (diff - 60) ~/ 2);
      }
    }

    // Prefer full playable streams (YouTube Music / Audius) over 30s previews when tie-breaking
    if (candidate.streamType == StreamType.youtube || candidate.streamType == StreamType.full) {
      score += 24;
    } else if (candidate.streamType == StreamType.preview) {
      score += 8;
    }

    return score;
  }

  /// Scores how accurately [candidate] matches [spec]'s title, artist, version, and duration.
  static int scoreCandidate(Track candidate, ImportTrackSpec spec) {
    final direct = _scoreSingleOrientation(candidate, spec);
    if (!spec.allowSwappedOrientation || spec.artist.trim().isEmpty) {
      return direct;
    }
    final swapped = _scoreSingleOrientation(
      candidate,
      ImportTrackSpec(
        title: spec.artist,
        artist: spec.title,
        durationSec: spec.durationSec,
        rawLine: spec.rawLine,
      ),
    );
    return math.max(direct, swapped);
  }

  /// Picks the highest-scoring candidate matching [spec], rejecting obvious false positives.
  static Track? selectBestCandidate(List<Track> candidates, ImportTrackSpec spec) {
    if (candidates.isEmpty) return null;
    Track? best;
    var bestScore = -1 << 30;
    for (final cand in candidates) {
      final s = scoreCandidate(cand, spec);
      if (s > bestScore) {
        bestScore = s;
        best = cand;
      }
    }
    // When an artist was explicitly requested, reject candidates whose score collapsed
    // due to wrong artist AND poor title alignment.
    if (best == null) return null;
    if (spec.artist.trim().isNotEmpty && bestScore < 0) return null;
    return best;
  }

  static Future<String> _resolvePotentialShortUrl(String rawInput, http.Client client) async {
    final shortMatch = _spotifyShortUrlRe.firstMatch(rawInput);
    if (shortMatch == null) return rawInput;
    try {
      final req = http.Request('GET', Uri.parse(shortMatch.group(0)!))
        ..followRedirects = true
        ..maxRedirects = 5
        ..headers['User-Agent'] = 'Mozilla/5.0';
      final streamed = await client.send(req).timeout(const Duration(seconds: 8));
      final finalUrl = streamed.request?.url.toString() ?? rawInput;
      await streamed.stream.drain<void>();
      return finalUrl;
    } catch (_) {
      return rawInput;
    }
  }

  static Future<({String title, List<ImportTrackSpec> specs})> _fetchSpotifyPlaylistSpecs(
    String spotifyId,
    http.Client client,
  ) async {
    final embedUri = Uri.parse('https://open.spotify.com/embed/playlist/$spotifyId');
    final res = await client
        .get(
          embedUri,
          headers: const {
            'User-Agent':
                'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36',
            'Accept': 'text/html,application/xhtml+xml',
          },
        )
        .timeout(const Duration(seconds: 12));
    if (res.statusCode >= 200 && res.statusCode < 300) {
      return parseSpotifyEmbedHtml(res.body);
    }
    return (title: 'Spotify Import', specs: const <ImportTrackSpec>[]);
  }

  static Future<Track?> _resolveSingleSpec(
    ImportTrackSpec spec,
    MusicApiService api,
  ) async {
    final firstPass = await api
        .searchAllMusic(spec.primaryQuery)
        .catchError((_) => const <Track>[]);
    var chosen = selectBestCandidate(firstPass, spec);
    if (chosen != null && scoreCandidate(chosen, spec) >= 165) {
      return chosen;
    }

    // Targeted second pass putting artist first (critical for YT Music artist accuracy)
    if (spec.artist.trim().isNotEmpty) {
      final secondPass = await api
          .searchAllMusic(spec.artistFirstQuery)
          .catchError((_) => const <Track>[]);
      final merged = <Track>[...firstPass, ...secondPass];
      final retried = selectBestCandidate(merged, spec);
      if (retried != null) return retried;
    }

    return chosen;
  }

  static Future<ImportedPlaylistResult> _resolveSpecs(
    List<ImportTrackSpec> specs, {
    required String suggestedTitle,
    required MusicApiService api,
  }) async {
    if (specs.isEmpty) {
      return ImportedPlaylistResult(
        suggestedTitle: suggestedTitle,
        tracks: const [],
        unmatchedLines: const [],
      );
    }

    final resolved = <Track>[];
    final seenTrackIds = <String>{};
    final unmatched = <String>[];

    // Match in bounded parallel batches of 6 so 100+ track playlists finish rapidly.
    for (var i = 0; i < specs.length; i += 6) {
      final batch = specs.sublist(i, (i + 6).clamp(0, specs.length));
      final matches = await Future.wait(
        batch.map((spec) => _resolveSingleSpec(spec, api)),
      );
      for (var j = 0; j < batch.length; j++) {
        final picked = matches[j];
        if (picked != null && seenTrackIds.add(picked.id)) {
          resolved.add(picked);
        } else if (picked == null) {
          unmatched.add(batch[j].rawLine.isNotEmpty ? batch[j].rawLine : batch[j].primaryQuery);
        }
      }
    }

    return ImportedPlaylistResult(
      suggestedTitle: suggestedTitle,
      tracks: resolved,
      unmatchedLines: unmatched,
    );
  }

  /// Resolves a Spotify playlist URL, YouTube playlist URL/ID, or batch text
  /// tracklist into playable RiVibe [Track] items.
  static Future<ImportedPlaylistResult> importFromInput(
    String rawInput, {
    String? customName,
    required MusicApiService api,
    http.Client? httpClient,
  }) async {
    final playlistId = extractYouTubePlaylistId(rawInput);
    if (playlistId != null) {
      final detail = await api.fetchPlaylistTracks(
        summary: RemotePlaylistSummary(
          id: playlistId,
          title: customName?.trim().isNotEmpty == true ? customName!.trim() : 'Imported Playlist',
          playlistId: playlistId,
        ),
        limit: 300,
      );
      final title = (customName?.trim().isNotEmpty == true)
          ? customName!.trim()
          : (detail.title.trim().isNotEmpty ? detail.title.trim() : 'Imported Playlist');
      return ImportedPlaylistResult(
        suggestedTitle: title,
        tracks: detail.tracks,
        unmatchedLines: const [],
      );
    }

    final ownsClient = httpClient == null;
    final client = httpClient ?? http.Client();
    try {
      final resolvedInput = await _resolvePotentialShortUrl(rawInput, client);
      final spotifyId = extractSpotifyPlaylistId(resolvedInput);
      if (spotifyId != null) {
        final parsed = await _fetchSpotifyPlaylistSpecs(spotifyId, client);
        final title = (customName?.trim().isNotEmpty == true) ? customName!.trim() : parsed.title;
        return await _resolveSpecs(
          parsed.specs.take(250).toList(growable: false),
          suggestedTitle: title,
          api: api,
        );
      }
    } finally {
      if (ownsClient) client.close();
    }

    final specs = parseStructuredTrackLines(rawInput);
    final title = customName?.trim().isNotEmpty == true ? customName!.trim() : 'Imported Mix';
    return _resolveSpecs(specs, suggestedTitle: title, api: api);
  }
}

import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import '../models/music_models.dart';
import 'music_apis.dart';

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
/// playlist URL (`list=...`), or plain-text `"Song - Artist"` lines (up to 250).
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
  /// fallback metadata) into a playlist title and `"Title Artist"` search queries.
  static ({String title, List<String> queries}) parseSpotifyEmbedHtml(String html) {
    var title = 'Spotify Import';
    final queries = <String>[];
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
            final artist = (item['subtitle'] ?? '').toString().replaceAll('\u00A0', ' ').trim();
            if (songTitle.isEmpty) continue;
            final combined = artist.isNotEmpty ? '$songTitle $artist' : songTitle;
            final key = combined.toLowerCase();
            if (seen.add(key)) {
              queries.add(combined);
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

    return (title: title, queries: queries);
  }

  /// Parses multi-line plain-text song entries, stripping numbering/bullets
  /// and capping at [maxLines] entries.
  static List<String> parseTracklistLines(String rawText, {int maxLines = 250}) {
    final seen = <String>{};
    final queries = <String>[];
    for (final rawLine in rawText.split(RegExp(r'\r?\n'))) {
      final cleaned = rawLine
          .replaceFirst(_leadingBulletRe, '')
          .replaceAll(RegExp(r'\s+[\u2014\u2013\|]\s+'), ' ')
          .replaceAll(RegExp(r'\s+-\s+'), ' ')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      if (cleaned.length < 2) continue;
      final key = cleaned.toLowerCase();
      if (seen.add(key)) {
        queries.add(cleaned);
        if (queries.length >= maxLines) break;
      }
    }
    return queries;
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

  static Future<({String title, List<String> queries})> _fetchSpotifyPlaylistQueries(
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
    return (title: 'Spotify Import', queries: const <String>[]);
  }

  static Future<ImportedPlaylistResult> _resolveQueryList(
    List<String> queries, {
    required String suggestedTitle,
    required MusicApiService api,
  }) async {
    if (queries.isEmpty) {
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
    for (var i = 0; i < queries.length; i += 6) {
      final batch = queries.sublist(i, (i + 6).clamp(0, queries.length));
      final results = await Future.wait(
        batch.map((q) => api.searchAllMusic(q).catchError((_) => const <Track>[])),
      );
      for (var j = 0; j < batch.length; j++) {
        final candidates = results[j];
        final top = candidates.firstOrNull;
        if (top != null && seenTrackIds.add(top.id)) {
          resolved.add(top);
        } else if (top == null) {
          unmatched.add(batch[j]);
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
        final parsed = await _fetchSpotifyPlaylistQueries(spotifyId, client);
        final title = (customName?.trim().isNotEmpty == true) ? customName!.trim() : parsed.title;
        return await _resolveQueryList(
          parsed.queries.take(250).toList(growable: false),
          suggestedTitle: title,
          api: api,
        );
      }
    } finally {
      if (ownsClient) client.close();
    }

    final queries = parseTracklistLines(rawInput);
    final title = customName?.trim().isNotEmpty == true ? customName!.trim() : 'Imported Mix';
    return _resolveQueryList(queries, suggestedTitle: title, api: api);
  }
}

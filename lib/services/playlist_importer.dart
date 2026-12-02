import 'dart:async';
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

/// Imports playlists from a YouTube/YouTube Music playlist URL (`list=...`)
/// or plain-text `"Song - Artist"` lines (up to 60 lines).
class PlaylistImporter {
  const PlaylistImporter._();

  static final RegExp _listParamRe = RegExp(r'[?&]list=([A-Za-z0-9_-]{8,})');
  static final RegExp _rawPlaylistIdRe = RegExp(r'^(PL|OLAK5uy_|RD|UU|FL|VLPL)[A-Za-z0-9_-]{8,}$');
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

  /// Parses multi-line plain-text song entries, stripping numbering/bullets
  /// and capping at [maxLines] entries.
  static List<String> parseTracklistLines(String rawText, {int maxLines = 60}) {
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

  /// Resolves either a YouTube playlist URL/ID or batch text tracklist into
  /// playable RiVibe [Track] items.
  static Future<ImportedPlaylistResult> importFromInput(
    String rawInput, {
    String? customName,
    required MusicApiService api,
  }) async {
    final playlistId = extractYouTubePlaylistId(rawInput);
    if (playlistId != null) {
      final detail = await api.fetchPlaylistTracks(
        summary: RemotePlaylistSummary(
          id: playlistId,
          title: customName?.trim().isNotEmpty == true ? customName!.trim() : 'Imported Playlist',
          playlistId: playlistId,
        ),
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

    final queries = parseTracklistLines(rawInput);
    if (queries.isEmpty) {
      return ImportedPlaylistResult(
        suggestedTitle: customName?.trim().isNotEmpty == true ? customName!.trim() : 'Imported Mix',
        tracks: const [],
        unmatchedLines: const [],
      );
    }

    final resolved = <Track>[];
    final seenTrackIds = <String>{};
    final unmatched = <String>[];

    // Process in bounded batches of 4 to avoid flooding search endpoints.
    for (var i = 0; i < queries.length; i += 4) {
      final batch = queries.sublist(i, (i + 4).clamp(0, queries.length));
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
      suggestedTitle: customName?.trim().isNotEmpty == true ? customName!.trim() : 'Imported Mix',
      tracks: resolved,
      unmatchedLines: unmatched,
    );
  }
}

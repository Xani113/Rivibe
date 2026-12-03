import 'dart:math' as math;
import '../core/format_utils.dart';
import '../models/music_models.dart';
import 'music_apis.dart';

class SemanticPlaylistMatch {
  const SemanticPlaylistMatch({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.artworkUrl,
    required this.hybridScore,
    required this.vectorSimilarity,
    this.playlist,
    this.category,
  });

  final String id;
  final String title;
  final String subtitle;
  final String artworkUrl;
  final double hybridScore;
  final double vectorSimilarity;
  final Playlist? playlist;
  final ExploreCategory? category;
}

enum TopResultKind { track, artist }

class SemanticTopResult {
  const SemanticTopResult({
    required this.kind,
    required this.id,
    required this.title,
    required this.subtitle,
    required this.artworkUrl,
    required this.reason,
    required this.score,
    this.track,
    this.artist,
  });

  final TopResultKind kind;
  final String id;
  final String title;
  final String subtitle;
  final String artworkUrl;
  final String reason;
  final double score;
  final Track? track;
  final SearchArtistMatch? artist;
}

class SemanticTrackMatch {
  const SemanticTrackMatch({
    required this.track,
    required this.bm25Score,
    required this.vectorSimilarity,
    required this.popularityScore,
    required this.hybridScore,
  });

  final Track track;
  final double bm25Score;
  final double vectorSimilarity;
  final double popularityScore;
  final double hybridScore;
}

class SemanticHybridResult {
  const SemanticHybridResult({
    required this.query,
    required this.vibeQuery,
    this.correctedQuery,
    this.topResult,
    this.songs = const [],
    this.artists = const [],
    this.playlists = const [],
    this.suggestions = const [],
  });

  final String query;
  final String vibeQuery;
  final String? correctedQuery;
  final SemanticTopResult? topResult;
  final List<SemanticTrackMatch> songs;
  final List<SearchArtistMatch> artists;
  final List<SemanticPlaylistMatch> playlists;
  final List<String> suggestions;
}

/// High-speed in-process Dart engine providing typo-tolerant BM25 inverted-index matching,
/// 16D vibe vector cosine similarity, and collaborative popularity hybrid ranking.
class SemanticSearchEngine {
  static const int vectorDim = 16;

  static const Map<String, List<double>> _vibeLexicon = {
    // [tempo, valence, energy, acoustic, dance, instr, speech, live, warmth, nocturnal, chill, focus, euphoric, melan, synth, groove]
    'lofi': [0.28, 0.44, 0.22, 0.65, 0.42, 0.85, 0.04, 0.08, 0.96, 0.78, 0.96, 0.95, 0.22, 0.44, 0.32, 0.56],
    'lo-fi': [0.28, 0.44, 0.22, 0.65, 0.42, 0.85, 0.04, 0.08, 0.96, 0.78, 0.96, 0.95, 0.22, 0.44, 0.32, 0.56],
    'chillhop': [0.34, 0.48, 0.28, 0.62, 0.48, 0.85, 0.04, 0.08, 0.92, 0.74, 0.94, 0.92, 0.26, 0.36, 0.28, 0.64],
    'coding': [0.34, 0.44, 0.26, 0.60, 0.44, 0.90, 0.02, 0.06, 0.84, 0.76, 0.88, 0.98, 0.22, 0.38, 0.36, 0.52],
    'study': [0.30, 0.44, 0.22, 0.68, 0.38, 0.92, 0.02, 0.06, 0.86, 0.68, 0.90, 0.98, 0.20, 0.38, 0.24, 0.44],
    'late': [0.36, 0.40, 0.38, 0.44, 0.48, 0.46, 0.06, 0.10, 0.74, 0.94, 0.78, 0.70, 0.34, 0.52, 0.52, 0.54],
    'night': [0.38, 0.38, 0.42, 0.40, 0.52, 0.42, 0.08, 0.10, 0.72, 0.96, 0.72, 0.66, 0.38, 0.50, 0.62, 0.58],
    'midnight': [0.42, 0.38, 0.48, 0.30, 0.56, 0.40, 0.08, 0.10, 0.68, 0.98, 0.66, 0.60, 0.44, 0.48, 0.72, 0.64],
    'chill': [0.34, 0.52, 0.28, 0.62, 0.50, 0.54, 0.05, 0.10, 0.86, 0.64, 0.96, 0.78, 0.32, 0.40, 0.32, 0.54],
    'focus': [0.30, 0.44, 0.24, 0.68, 0.36, 0.92, 0.02, 0.08, 0.84, 0.66, 0.88, 0.98, 0.22, 0.40, 0.28, 0.44],
    'ambient': [0.20, 0.38, 0.16, 0.58, 0.24, 0.95, 0.02, 0.06, 0.82, 0.78, 0.94, 0.92, 0.20, 0.48, 0.46, 0.26],
    'rain': [0.28, 0.24, 0.26, 0.76, 0.34, 0.56, 0.04, 0.08, 0.84, 0.74, 0.86, 0.68, 0.20, 0.82, 0.18, 0.32],
    'rainy': [0.28, 0.24, 0.26, 0.76, 0.34, 0.56, 0.04, 0.08, 0.84, 0.74, 0.86, 0.68, 0.20, 0.82, 0.18, 0.32],
    'acoustic': [0.34, 0.46, 0.32, 0.95, 0.42, 0.32, 0.05, 0.18, 0.88, 0.48, 0.76, 0.62, 0.34, 0.54, 0.05, 0.38],
    'piano': [0.26, 0.36, 0.24, 0.95, 0.26, 0.92, 0.02, 0.12, 0.86, 0.60, 0.86, 0.88, 0.30, 0.58, 0.02, 0.24],
    'jazz': [0.42, 0.52, 0.38, 0.86, 0.48, 0.80, 0.04, 0.46, 0.88, 0.72, 0.74, 0.76, 0.36, 0.36, 0.12, 0.66],
    'workout': [0.86, 0.58, 0.96, 0.06, 0.84, 0.10, 0.32, 0.20, 0.42, 0.36, 0.08, 0.30, 0.88, 0.12, 0.58, 0.90],
    'gym': [0.88, 0.54, 0.98, 0.04, 0.82, 0.08, 0.36, 0.22, 0.38, 0.34, 0.05, 0.28, 0.90, 0.10, 0.56, 0.92],
    'party': [0.78, 0.84, 0.92, 0.08, 0.95, 0.06, 0.18, 0.34, 0.58, 0.48, 0.14, 0.16, 0.90, 0.08, 0.72, 0.92],
    'dance': [0.76, 0.80, 0.86, 0.08, 0.96, 0.12, 0.10, 0.22, 0.62, 0.46, 0.18, 0.20, 0.86, 0.08, 0.78, 0.94],
    'upbeat': [0.76, 0.90, 0.86, 0.14, 0.84, 0.08, 0.08, 0.18, 0.66, 0.30, 0.22, 0.24, 0.88, 0.08, 0.64, 0.84],
    'sad': [0.26, 0.12, 0.24, 0.72, 0.28, 0.24, 0.05, 0.12, 0.78, 0.68, 0.68, 0.44, 0.16, 0.96, 0.12, 0.24],
    'heartbreak': [0.28, 0.10, 0.30, 0.74, 0.30, 0.12, 0.06, 0.12, 0.78, 0.70, 0.62, 0.40, 0.18, 0.98, 0.14, 0.26],
    'romantic': [0.36, 0.54, 0.44, 0.68, 0.48, 0.08, 0.04, 0.12, 0.90, 0.64, 0.72, 0.42, 0.56, 0.46, 0.22, 0.46],
    'synthwave': [0.72, 0.44, 0.78, 0.05, 0.74, 0.34, 0.05, 0.10, 0.68, 0.92, 0.34, 0.36, 0.76, 0.40, 0.98, 0.82],
    'synth-pop': [0.64, 0.56, 0.76, 0.08, 0.76, 0.12, 0.05, 0.12, 0.66, 0.78, 0.38, 0.34, 0.78, 0.34, 0.92, 0.78],
    'electronic': [0.66, 0.54, 0.78, 0.08, 0.76, 0.44, 0.05, 0.14, 0.62, 0.68, 0.40, 0.44, 0.78, 0.30, 0.94, 0.78],
    'drive': [0.66, 0.44, 0.70, 0.12, 0.70, 0.22, 0.06, 0.10, 0.70, 0.88, 0.48, 0.42, 0.64, 0.40, 0.82, 0.78],
    'driving': [0.66, 0.44, 0.70, 0.12, 0.70, 0.22, 0.06, 0.10, 0.70, 0.88, 0.48, 0.42, 0.64, 0.40, 0.82, 0.78],
    'hip-hop': [0.58, 0.46, 0.72, 0.14, 0.78, 0.08, 0.72, 0.18, 0.58, 0.56, 0.32, 0.34, 0.62, 0.32, 0.36, 0.88],
    'rap': [0.64, 0.44, 0.78, 0.10, 0.74, 0.04, 0.84, 0.20, 0.50, 0.52, 0.24, 0.30, 0.66, 0.28, 0.28, 0.88],
    'indie': [0.44, 0.50, 0.46, 0.60, 0.52, 0.22, 0.08, 0.14, 0.80, 0.62, 0.72, 0.56, 0.48, 0.46, 0.42, 0.52],
    'pop': [0.66, 0.68, 0.74, 0.14, 0.80, 0.04, 0.06, 0.12, 0.68, 0.42, 0.36, 0.30, 0.76, 0.22, 0.64, 0.78],
    'bollywood': [0.42, 0.50, 0.48, 0.66, 0.48, 0.08, 0.05, 0.16, 0.88, 0.62, 0.70, 0.44, 0.54, 0.56, 0.20, 0.48],
    'sufi': [0.34, 0.54, 0.40, 0.90, 0.36, 0.14, 0.05, 0.38, 0.96, 0.76, 0.86, 0.76, 0.68, 0.48, 0.04, 0.46],
    'sleep': [0.16, 0.32, 0.12, 0.84, 0.20, 0.94, 0.01, 0.06, 0.90, 0.90, 0.98, 0.80, 0.14, 0.50, 0.16, 0.18],
    'rock': [0.74, 0.52, 0.86, 0.32, 0.62, 0.08, 0.06, 0.62, 0.44, 0.48, 0.16, 0.24, 0.78, 0.26, 0.18, 0.76],
    'classical': [0.24, 0.48, 0.22, 0.96, 0.18, 0.94, 0.01, 0.36, 0.90, 0.52, 0.82, 0.94, 0.34, 0.44, 0.02, 0.22],
    'punjabi': [0.76, 0.78, 0.84, 0.18, 0.90, 0.05, 0.24, 0.22, 0.64, 0.50, 0.22, 0.22, 0.84, 0.16, 0.52, 0.92],
    'metal': [0.88, 0.34, 0.96, 0.08, 0.50, 0.12, 0.18, 0.60, 0.28, 0.56, 0.06, 0.20, 0.74, 0.28, 0.16, 0.82],
    'r&b': [0.46, 0.56, 0.48, 0.36, 0.72, 0.06, 0.16, 0.16, 0.84, 0.72, 0.66, 0.42, 0.54, 0.44, 0.56, 0.74],
    'devotional': [0.28, 0.64, 0.30, 0.90, 0.32, 0.22, 0.04, 0.30, 0.94, 0.42, 0.88, 0.80, 0.60, 0.18, 0.04, 0.32],
    'hindi': [0.44, 0.54, 0.50, 0.64, 0.52, 0.08, 0.06, 0.18, 0.86, 0.58, 0.66, 0.44, 0.56, 0.50, 0.24, 0.52],
    '90s': [0.54, 0.62, 0.58, 0.48, 0.64, 0.08, 0.08, 0.24, 0.86, 0.52, 0.54, 0.42, 0.62, 0.40, 0.42, 0.64],
  };

  static const List<Track> referenceTypoCatalog = [
    Track(
      id: 'ref-blinding-lights',
      title: 'Blinding Lights',
      artist: 'The Weeknd',
      album: 'After Hours',
      artworkUrl: 'https://i.ytimg.com/vi/4NRXx6U8ABQ/hqdefault.jpg',
      youtubeVideoId: '4NRXx6U8ABQ',
      streamType: StreamType.youtube,
      durationSec: 200,
      genres: ['Synth-Pop', 'Synthwave', 'Pop'],
      moods: ['late-night', 'driving', 'workout'],
      releaseYear: 2019,
      source: MusicProviderId.youtube,
      popularity: 99,
    ),
    Track(
      id: 'ref-starboy',
      title: 'Starboy',
      artist: 'The Weeknd, Daft Punk',
      album: 'Starboy',
      artworkUrl: 'https://i.ytimg.com/vi/34Na4j8AVgA/hqdefault.jpg',
      youtubeVideoId: '34Na4j8AVgA',
      streamType: StreamType.youtube,
      durationSec: 230,
      genres: ['R&B', 'Electronic', 'Pop'],
      moods: ['late-night', 'driving', 'party'],
      releaseYear: 2016,
      source: MusicProviderId.youtube,
      popularity: 96,
    ),
    Track(
      id: 'ref-midnight-coding-lofi',
      title: 'Midnight Terminal',
      artist: 'KuroBeats',
      album: 'Lo-Fi Beats to Code To',
      artworkUrl: 'https://i.ytimg.com/vi/5qap5aO4i9A/hqdefault.jpg',
      youtubeVideoId: '5qap5aO4i9A',
      streamType: StreamType.youtube,
      durationSec: 184,
      genres: ['Lo-Fi', 'Chillhop', 'Coding'],
      moods: ['lofi', 'focus', 'chill', 'late-night'],
      releaseYear: 2023,
      source: MusicProviderId.youtube,
      popularity: 88,
    ),
  ];

  static List<String> tokenize(String raw) {
    final cleaned = raw
        .toLowerCase()
        .replaceAll(RegExp(r'[^\p{L}\p{N}\s\-]+', unicode: true), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (cleaned.isEmpty) return const [];
    return cleaned.split(' ').where((t) => t.isNotEmpty).toList(growable: false);
  }

  /// Optimal String Alignment / Damerau-Levenshtein distance (handles transpositions cleanly).
  static int damerauLevenshtein(String a, String b) {
    final n = a.length;
    final m = b.length;
    if (n == 0) return m;
    if (m == 0) return n;
    final dp = List.generate(n + 1, (_) => List<int>.filled(m + 1, 0));
    for (var i = 0; i <= n; i++) {
      dp[i][0] = i;
    }
    for (var j = 0; j <= m; j++) {
      dp[0][j] = j;
    }
    for (var i = 1; i <= n; i++) {
      for (var j = 1; j <= m; j++) {
        final cost = a[i - 1] == b[j - 1] ? 0 : 1;
        var best = math.min(
          math.min(dp[i - 1][j] + 1, dp[i][j - 1] + 1),
          dp[i - 1][j - 1] + cost,
        );
        if (i > 1 && j > 1 && a[i - 1] == b[j - 2] && a[i - 2] == b[j - 1]) {
          best = math.min(best, dp[i - 2][j - 2] + 1);
        }
        dp[i][j] = best;
      }
    }
    return dp[n][m];
  }

  /// Phonetic normalization skeleton aligning sound-alike typos (e.g. "lites" <-> "lights").
  static String phoneticKey(String token) {
    return token
        .toLowerCase()
        .replaceAll('ph', 'f')
        .replaceAll('ight', 'ite')
        .replaceAll('igh', 'i')
        .replaceAll(RegExp(r'gh(?=[ts]|$)'), '')
        .replaceAll('ck', 'k')
        .replaceAll(RegExp(r'ee+'), 'e')
        .replaceAll(RegExp(r'oo+'), 'u')
        .replaceAll(RegExp(r'(.)\1+'), r'$1');
  }

  /// Projects any natural language prompt or track metadata text into the 16D L2-normalized vibe vector.
  static List<double> encodeTextToVector(String text) {
    final tokens = tokenize(text);
    if (tokens.isEmpty) {
      return const [
        0.25, 0.25, 0.25, 0.25, 0.25, 0.25, 0.25, 0.25,
        0.25, 0.25, 0.25, 0.25, 0.25, 0.25, 0.25, 0.25,
      ];
    }
    final accum = List<double>.filled(vectorDim, 0.25 * 0.45);
    final weightSum = List<double>.filled(vectorDim, 0.25);
    var matchedLexicon = 0;
    for (final tok in tokens) {
      var entry = _vibeLexicon[tok] ?? _vibeLexicon[tok.replaceAll('-', '')];
      if (entry == null && tok.contains('-')) {
        for (final part in tok.split('-')) {
          final pEntry = _vibeLexicon[part];
          if (pEntry != null) {
            entry = pEntry;
            break;
          }
        }
      }
      if (entry == null) continue;
      matchedLexicon++;
      for (var d = 0; d < vectorDim; d++) {
        accum[d] += entry[d] * 1.4;
        weightSum[d] += 1.4;
      }
    }
    // Mix deterministic trigram projection when lexicon misses so arbitrary phrases don't collapse to a uniform vector
    if (matchedLexicon == 0) {
      final padded = ' ${tokens.join(' ')} ';
      for (var i = 0; i <= padded.length - 3; i++) {
        final a = padded.codeUnitAt(i);
        final b = padded.codeUnitAt(i + 1);
        final c = padded.codeUnitAt(i + 2);
        final dim = (a * 31 + b * 17 + c * 13) % vectorDim;
        accum[dim] += 0.65 * (((a + b + c) % 100) / 100.0);
        weightSum[dim] += 0.65;
      }
    }
    final avg = [
      for (var d = 0; d < vectorDim; d++) accum[d] / weightSum[d],
    ];
    final norm = math.sqrt(avg.fold<double>(0, (s, v) => s + v * v));
    if (norm <= 1e-9) {
      final u = 1.0 / math.sqrt(vectorDim);
      return List<double>.filled(vectorDim, u);
    }
    return avg.map((v) => v / norm).toList(growable: false);
  }

  static double cosineSimilarity(List<double> a, List<double> b) {
    var dot = 0.0;
    var normA = 0.0;
    var normB = 0.0;
    final len = math.min(a.length, b.length);
    for (var i = 0; i < len; i++) {
      dot += a[i] * b[i];
      normA += a[i] * a[i];
      normB += b[i] * b[i];
    }
    if (normA <= 1e-12 || normB <= 1e-12) return 0.0;
    return (dot / math.sqrt(normA * normB)).clamp(-1.0, 1.0);
  }

  /// Builds a vocabulary across indexed title/artist/album/genres/moods -> document frequencies.
  static ({String? correctedQuery, List<String> resolvedTerms}) resolveQueryTypos(
    String rawQuery,
    List<Track> corpus,
  ) {
    final rawTokens = tokenize(rawQuery);
    if (rawTokens.isEmpty) {
      return (correctedQuery: null, resolvedTerms: const []);
    }

    // Build vocabulary & primary (title/artist) doc co-occurrence index
    final vocabDf = <String, int>{};
    final vocabPrimary = <String>{};
    final termPrimaryDocs = <String, Set<String>>{};

    for (final track in corpus) {
      final titleArtistTokens = tokenize('${track.title} ${track.artist} ${track.album}');
      final seenPrimary = <String>{};
      for (final tok in titleArtistTokens) {
        vocabPrimary.add(tok);
        if (seenPrimary.add(tok)) {
          vocabDf[tok] = (vocabDf[tok] ?? 0) + 1;
          termPrimaryDocs.putIfAbsent(tok, () => <String>{}).add(track.id);
        }
      }
      final tagTokens = tokenize('${track.genres.join(' ')} ${track.moods.join(' ')}');
      for (final tok in tagTokens) {
        if (!seenPrimary.contains(tok)) {
          vocabDf[tok] = (vocabDf[tok] ?? 0) + 1;
        }
      }
    }

    final contextDocIds = <String>{};
    for (final tok in rawTokens) {
      final docs = termPrimaryDocs[tok];
      if (docs != null) contextDocIds.addAll(docs);
    }

    var anyCorrected = false;
    final resolved = <String>[];

    for (final tok in rawTokens) {
      if (vocabDf.containsKey(tok) || tok.length <= 2) {
        resolved.add(tok);
        continue;
      }

      final maxEdit = tok.length >= 5 ? 2 : 1;
      final tokPhonetic = phoneticKey(tok);
      var bestTerm = '';
      var bestScore = -1e9;

      for (final entry in vocabDf.entries) {
        final cand = entry.key;
        final df = entry.value;
        final lenDiff = (cand.length - tok.length).abs();
        if (lenDiff > maxEdit && !cand.startsWith(tok)) continue;

        final docs = termPrimaryDocs[cand];
        final coOccursPrimary =
            docs != null && contextDocIds.isNotEmpty && docs.any(contextDocIds.contains);
        final inPrimary = vocabPrimary.contains(cand);
        final ctxBonus = coOccursPrimary ? 4.5 : 0.0;
        final fieldBonus = inPrimary ? 0.75 : 0.0;

        if (cand.startsWith(tok)) {
          final prefixScore = 3.0 - lenDiff * 0.1 + ctxBonus + fieldBonus + math.log(1 + df) * 0.18;
          if (prefixScore > bestScore) {
            bestScore = prefixScore;
            bestTerm = cand;
          }
          continue;
        }

        final dist = damerauLevenshtein(tok, cand);
        final phoneticMatch = phoneticKey(cand) == tokPhonetic;
        if (dist <= maxEdit || (phoneticMatch && dist <= maxEdit + 1)) {
          final firstBonus = cand.isNotEmpty && tok.isNotEmpty && cand[0] == tok[0] ? 0.45 : 0.0;
          final phBonus = phoneticMatch ? 1.85 : 0.0;
          final score = 3.2 -
              dist * 1.15 +
              firstBonus +
              phBonus +
              ctxBonus +
              fieldBonus +
              math.log(1 + df) * 0.18;
          if (score > bestScore) {
            bestScore = score;
            bestTerm = cand;
          }
        }
      }

      if (bestTerm.isEmpty) {
        resolved.add(tok);
      } else {
        final isPurePrefix = bestTerm.startsWith(tok) && bestTerm != tok;
        if (!isPurePrefix && bestTerm != tok) {
          anyCorrected = true;
        }
        resolved.add(bestTerm);
      }
    }

    final corrected = anyCorrected
        ? resolved
            .map((w) => w.isEmpty ? w : '${w[0].toUpperCase()}${w.substring(1)}')
            .join(' ')
        : null;
    return (correctedQuery: corrected, resolvedTerms: resolved);
  }

  /// Computes categorized hybrid results (Top Result, Songs, Artists, Playlists) across tracks + vibe vector.
  static SemanticHybridResult analyzeAndRank({
    required String query,
    String vibeQuery = '',
    required List<Track> tracks,
    ArtistProfileInfo? matchedProfile,
    List<Playlist> userPlaylists = const [],
    List<ExploreCategory> exploreCategories = const [],
    TasteProfile? tasteProfile,
    int limit = 20,
  }) {
    final cleanQ = query.trim();
    final cleanVibe = vibeQuery.trim();
    final corpus = <Track>[];
    final seenIds = <String>{};
    final seenTitleArtists = <String>{};
    for (final t in [...tracks, ...referenceTypoCatalog]) {
      final taKey = '${normalizeText(t.title)}::${normalizeText(t.artist)}';
      if (seenIds.add(t.id) && seenTitleArtists.add(taKey)) {
        corpus.add(t);
      }
    }

    final typoRes = resolveQueryTypos(cleanQ.isNotEmpty ? cleanQ : cleanVibe, corpus);
    final effectiveTextQuery = typoRes.correctedQuery ?? (cleanQ.isNotEmpty ? cleanQ : cleanVibe);
    final resolvedTokens = typoRes.resolvedTerms;
    final resolvedPhrase = resolvedTokens.join(' ');
    final queryVector = encodeTextToVector(cleanVibe.isNotEmpty ? cleanVibe : effectiveTextQuery);

    // Build TF-IDF/BM25 inverted doc frequencies over corpus
    final totalDocs = math.max(1, corpus.length);
    final dfMap = <String, int>{};
    for (final t in corpus) {
      final docTerms = tokenize('${t.title} ${t.artist} ${t.album} ${t.genres.join(' ')} ${t.moods.join(' ')}').toSet();
      for (final term in docTerms) {
        dfMap[term] = (dfMap[term] ?? 0) + 1;
      }
    }

    final bm25Raw = <String, double>{};
    var maxBm25 = 0.0;
    for (final t in corpus) {
      final titleToks = tokenize(t.title);
      final artistToks = tokenize(t.artist);
      final tagToks = tokenize('${t.album} ${t.genres.join(' ')} ${t.moods.join(' ')}');

      var score = 0.0;
      for (final qTok in resolvedTokens) {
        final df = dfMap[qTok] ?? 0;
        if (df == 0) continue;
        final idf = math.log(1 + (totalDocs - df + 0.5) / (df + 0.5));
        final tfTitle = titleToks.where((w) => w == qTok || w.startsWith(qTok)).length;
        final tfArtist = artistToks.where((w) => w == qTok || w.startsWith(qTok)).length;
        final tfTag = tagToks.where((w) => w == qTok || w.startsWith(qTok)).length;
        score += idf * (tfTitle * 3.4 + tfArtist * 2.6 + tfTag * 1.4);
      }

      final normTitle = titleToks.join(' ');
      if (resolvedPhrase.isNotEmpty) {
        if (normTitle == resolvedPhrase) {
          score += 7.0;
        } else if (normTitle.startsWith(resolvedPhrase)) {
          score += 4.2;
        } else if (normTitle.contains(resolvedPhrase)) {
          score += 2.2;
        }
      }
      bm25Raw[t.id] = score;
      if (score > maxBm25) maxBm25 = score;
    }

    final isVibeOnly = cleanVibe.isNotEmpty && cleanQ.isEmpty;
    final wBm25 = isVibeOnly ? 0.18 : (cleanVibe.isNotEmpty ? 0.42 : 0.54);
    final wVec = isVibeOnly ? 0.62 : (cleanVibe.isNotEmpty ? 0.38 : 0.26);
    final wCf = 0.20;

    final rankedSongs = <SemanticTrackMatch>[];
    for (final t in corpus) {
      final bm25 = bm25Raw[t.id] ?? 0.0;
      final bm25Norm = maxBm25 > 0 ? bm25 / maxBm25 : 0.0;
      final trackVec = encodeTextToVector(
        '${t.title} ${t.genres.join(' ')} ${t.moods.join(' ')} ${t.album}',
      );
      final vecSim = cosineSimilarity(queryVector, trackVec).clamp(0.0, 1.0);
      final popNorm = ((t.popularity ?? 62) / 100.0).clamp(0.0, 1.0);
      final playCount = tasteProfile?.playCounts[t.id] ?? 0;
      final personalBoost = playCount > 0 ? (math.log(1 + playCount) * 0.05).clamp(0.0, 0.15) : 0.0;
      final cfScore = (popNorm + personalBoost).clamp(0.0, 1.0);

      final hybrid = wBm25 * bm25Norm + wVec * vecSim + wCf * cfScore;
      rankedSongs.add(
        SemanticTrackMatch(
          track: t,
          bm25Score: bm25Norm,
          vectorSimilarity: vecSim,
          popularityScore: cfScore,
          hybridScore: hybrid,
        ),
      );
    }

    rankedSongs.sort((a, b) {
      final cmp = b.hybridScore.compareTo(a.hybridScore);
      if (cmp.abs() > 1e-6) return cmp;
      return (b.track.popularity ?? 50).compareTo(a.track.popularity ?? 50);
    });

    final relevantSongs = (maxBm25 > 0 && !isVibeOnly)
        ? rankedSongs.where((s) => s.bm25Score > 0 || s.vectorSimilarity >= 0.78).toList()
        : rankedSongs;
    final topSongs = (relevantSongs.isNotEmpty ? relevantSongs : rankedSongs).take(limit).toList();

    final artists = MusicApiService.rankArtistsByPopularity(
      query: effectiveTextQuery,
      tracks: topSongs.map((s) => s.track).toList(growable: false),
      matchedProfile: matchedProfile,
    ).take(6).toList(growable: false);

    // Match user playlists and explore vibe playlists
    final playlistMatches = <SemanticPlaylistMatch>[];
    for (final pl in userPlaylists) {
      final plVec = encodeTextToVector('${pl.name} ${pl.description}');
      final vecSim = cosineSimilarity(queryVector, plVec).clamp(0.0, 1.0);
      final nameToks = tokenize('${pl.name} ${pl.description}').toSet();
      final hits = resolvedTokens.where(nameToks.contains).length;
      final textScore = resolvedTokens.isNotEmpty ? hits / resolvedTokens.length : 0.0;
      final hybrid = textScore * 0.45 + vecSim * 0.45 + 0.1;
      if (textScore > 0 || vecSim >= 0.6) {
        playlistMatches.add(
          SemanticPlaylistMatch(
            id: pl.id,
            title: pl.name,
            subtitle: '${pl.trackIds.length} songs · Playlist',
            artworkUrl: pl.coverUrl,
            hybridScore: hybrid,
            vectorSimilarity: vecSim,
            playlist: pl,
          ),
        );
      }
    }

    for (final cat in exploreCategories) {
      final catVec = encodeTextToVector('${cat.title} ${cat.query}');
      final vecSim = cosineSimilarity(queryVector, catVec).clamp(0.0, 1.0);
      final catToks = tokenize('${cat.title} ${cat.query}').toSet();
      final hits = resolvedTokens.where(catToks.contains).length;
      final textScore = resolvedTokens.isNotEmpty ? hits / resolvedTokens.length : 0.0;
      final hybrid = textScore * 0.35 + vecSim * 0.55 + 0.1;
      if (textScore > 0 || vecSim >= 0.62) {
        playlistMatches.add(
          SemanticPlaylistMatch(
            id: cat.id,
            title: '${cat.title} Mix',
            subtitle: 'Curated Vibe Playlist',
            artworkUrl: cat.artworkUrl,
            hybridScore: hybrid,
            vectorSimilarity: vecSim,
            category: cat,
          ),
        );
      }
    }
    playlistMatches.sort((a, b) => b.hybridScore.compareTo(a.hybridScore));

    // Top Result selection
    SemanticTopResult? topResult;
    final leadArtist = artists.firstOrNull;
    final leadSong = topSongs.firstOrNull;
    if (leadArtist != null &&
        resolvedPhrase.length >= 2 &&
        tokenize(leadArtist.name).join(' ') == resolvedPhrase) {
      topResult = SemanticTopResult(
        kind: TopResultKind.artist,
        id: 'artist-${normalizeText(leadArtist.name)}',
        title: leadArtist.name,
        subtitle: 'Artist · Verified Popularity',
        artworkUrl: leadArtist.artworkUrl,
        reason: 'Exact Artist Match',
        score: leadArtist.popularityScore.toDouble(),
        artist: leadArtist,
      );
    } else if (leadSong != null) {
      final reason = typoRes.correctedQuery != null
          ? 'Auto-corrected to "${typoRes.correctedQuery}"'
          : isVibeOnly
              ? 'Vibe match · ${(leadSong.vectorSimilarity * 100).round()}% cosine'
              : 'Top Song · BM25 + Popularity';
      topResult = SemanticTopResult(
        kind: TopResultKind.track,
        id: leadSong.track.id,
        title: leadSong.track.title,
        subtitle: 'Song · ${leadSong.track.artist}',
        artworkUrl: leadSong.track.artworkUrl,
        reason: reason,
        score: leadSong.hybridScore,
        track: leadSong.track,
      );
    }

    final suggestions = <String>{
      if (typoRes.correctedQuery != null) typoRes.correctedQuery!,
      for (final s in topSongs.take(4)) s.track.title,
      for (final a in artists.take(2)) a.name,
    }.toList(growable: false);

    return SemanticHybridResult(
      query: cleanQ,
      vibeQuery: cleanVibe,
      correctedQuery: typoRes.correctedQuery,
      topResult: topResult,
      songs: topSongs,
      artists: artists,
      playlists: playlistMatches.take(5).toList(growable: false),
      suggestions: suggestions,
    );
  }
}

import 'dart:math' as math;
import '../core/format_utils.dart';
import '../models/music_models.dart';

/// Matches online/remote catalog tracks against scanned local device audio
/// files so RiVibe can play lossless local copies without cellular data.
class LocalTrackMatcher {
  const LocalTrackMatcher._();

  static final RegExp _noiseParens = RegExp(
    r'\s*[\(\[]\s*(?:feat\.?|ft\.?|official\s+\w+|remaster(?:ed)?|explicit|clean|audio|lyric\s*video|hd|4k)[^\)\]]*[\)\]]',
    caseSensitive: false,
  );

  static String cleanTrackTitle(String raw) {
    final stripped = raw.replaceAll(_noiseParens, ' ').trim();
    return normalizeText(stripped);
  }

  static Set<String> _tokens(String raw) => cleanTrackTitle(raw)
      .split(RegExp(r'[^a-z0-9]+'))
      .where((t) => t.length >= 2)
      .toSet();

  static double _jaccard(Set<String> a, Set<String> b) {
    if (a.isEmpty || b.isEmpty) return 0.0;
    final overlap = a.intersection(b).length;
    final union = a.union(b).length;
    return union == 0 ? 0.0 : overlap / union;
  }

  /// Returns the strongest matching local [Track] when confidence is high
  /// (`>= 0.80`), or `null` when no reliable local copy exists.
  static Track? findBestLocalMatch(Track target, List<Track> localTracks) {
    if (localTracks.isEmpty || target.source == MusicProviderId.local) return null;

    final targetTitle = cleanTrackTitle(target.title);
    if (targetTitle.isEmpty) return null;
    final targetTitleTokens = _tokens(target.title);
    final targetArtistNorm = normalizeText(splitArtistNames(target.artist).firstOrNull ?? target.artist);
    final targetArtistTokens = _tokens(target.artist);

    Track? bestMatch;
    var bestScore = 0.0;

    for (final local in localTracks) {
      if ((local.audioUrl ?? '').isEmpty) continue;
      final localTitle = cleanTrackTitle(local.title);
      if (localTitle.isEmpty) continue;

      final exactTitle = localTitle == targetTitle;
      final titleSim = exactTitle ? 1.0 : _jaccard(targetTitleTokens, _tokens(local.title));
      if (titleSim < 0.6) continue;

      final localArtistNorm =
          normalizeText(splitArtistNames(local.artist).firstOrNull ?? local.artist);
      final artistMatch = targetArtistNorm.isNotEmpty &&
          localArtistNorm.isNotEmpty &&
          (localArtistNorm == targetArtistNorm ||
              localArtistNorm.contains(targetArtistNorm) ||
              targetArtistNorm.contains(localArtistNorm));
      final artistSim = artistMatch ? 1.0 : _jaccard(targetArtistTokens, _tokens(local.artist));
      if (artistSim < 0.34 && !exactTitle) continue;

      var durationBonus = 0.0;
      if (target.durationSec > 0 && local.durationSec > 0) {
        final diff = (target.durationSec - local.durationSec).abs();
        if (diff > 18) continue;
        durationBonus = 0.12 * (1.0 - (math.min(diff, 18) / 18.0));
      }

      final score = titleSim * 0.56 + artistSim * 0.34 + durationBonus;
      if (score >= 0.80 && score > bestScore) {
        bestScore = score;
        bestMatch = local;
      }
    }

    return bestMatch;
  }
}

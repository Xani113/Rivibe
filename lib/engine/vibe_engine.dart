import 'dart:math' as math;
import '../core/format_utils.dart';
import '../models/music_models.dart';

enum TasteInteraction { like, unlike, skip, play, complete }

const Map<TasteInteraction, double> _weightDelta = {
  TasteInteraction.like: 1.6,
  TasteInteraction.unlike: -1.4,
  TasteInteraction.complete: 0.7,
  TasteInteraction.play: 0.35,
  TasteInteraction.skip: -1.1,
};

void _bumpWeight(Map<String, double> map, String key, double delta) {
  final k = normalizeText(key);
  if (k.isEmpty) return;
  final next = double.parse(((map[k] ?? 0.0) + delta).toStringAsFixed(3));
  map[k] = next.clamp(-5.0, 20.0);
}

TasteProfile applyInteractionToTaste(
  TasteProfile profile,
  Track track,
  TasteInteraction interaction,
) {
  final delta = _weightDelta[interaction] ?? 0.0;
  final genreWeights = Map<String, double>.from(profile.genreWeights);
  final artistWeights = Map<String, double>.from(profile.artistWeights);
  final moodWeights = Map<String, double>.from(profile.moodWeights);
  final playCounts = Map<String, int>.from(profile.playCounts);

  for (final genre in track.genres) {
    _bumpWeight(genreWeights, genre, delta);
  }
  _bumpWeight(artistWeights, track.artist, delta * 1.15);
  for (final mood in track.moods) {
    _bumpWeight(moodWeights, mood, delta * 0.85);
  }

  var likedTrackIds = List<String>.from(profile.likedTrackIds);
  var dislikedTrackIds = List<String>.from(profile.dislikedTrackIds);
  var recentTrackIds = List<String>.from(profile.recentTrackIds);
  var seedArtists = List<String>.from(profile.seedArtists);

  switch (interaction) {
    case TasteInteraction.like:
      if (!likedTrackIds.contains(track.id)) {
        likedTrackIds = [track.id, ...likedTrackIds].take(200).toList();
      }
      dislikedTrackIds = dislikedTrackIds.where((id) => id != track.id).toList();
      if (!seedArtists.any((a) => normalizeText(a) == normalizeText(track.artist))) {
        seedArtists = [track.artist, ...seedArtists].take(12).toList();
      }
    case TasteInteraction.unlike:
      likedTrackIds = likedTrackIds.where((id) => id != track.id).toList();
    case TasteInteraction.skip:
      if (!dislikedTrackIds.contains(track.id)) {
        dislikedTrackIds = [track.id, ...dislikedTrackIds].take(100).toList();
      }
    case TasteInteraction.play:
    case TasteInteraction.complete:
      playCounts[track.id] = (playCounts[track.id] ?? 0) + 1;
      recentTrackIds = [track.id, ...recentTrackIds.where((id) => id != track.id)].take(40).toList();
  }

  return profile.copyWith(
    genreWeights: genreWeights,
    artistWeights: artistWeights,
    moodWeights: moodWeights,
    likedTrackIds: likedTrackIds,
    dislikedTrackIds: dislikedTrackIds,
    playCounts: playCounts,
    recentTrackIds: recentTrackIds,
    seedArtists: seedArtists,
  );
}

final RegExp _nonStudioDerivativeRe = RegExp(
  r'\b(8d audio|8d|slowed|reverb|nightcore|sped up|karaoke|reaction|cover by|live from|live at)\b',
  caseSensitive: false,
);

/// Returns true if [track] was explicitly blocked by ID, artist name, or blocked keyword.
bool isTrackBlocked(Track track, TasteProfile profile) {
  if (profile.blockedTrackIds.contains(track.id)) return true;
  if (profile.blockedArtists.isNotEmpty) {
    final blockedArtistSet = profile.blockedArtists.map(normalizeText).toSet();
    final fullArtist = normalizeText(track.artist);
    if (blockedArtistSet.contains(fullArtist)) return true;
    for (final part in splitArtistNames(track.artist)) {
      if (blockedArtistSet.contains(normalizeText(part))) return true;
    }
  }
  if (profile.blockedKeywords.isNotEmpty) {
    final haystack = normalizeText('${track.title} ${track.artist} ${track.album}');
    for (final kw in profile.blockedKeywords) {
      final normKw = normalizeText(kw);
      if (normKw.isNotEmpty && haystack.contains(normKw)) return true;
    }
  }
  return false;
}

/// Returns true unless the track appears to be a non-studio cover, 8D edit, or slowed fan upload.
bool isStudioAudioTrack(Track track) {
  return !_nonStudioDerivativeRe.hasMatch('${track.title} ${track.album}');
}

/// Explains in human-readable bullets why a track appears in queue/discovery.
List<String> explainTrackMatch(
  Track track,
  TasteProfile profile, {
  Track? seedTrack,
  bool isAutoplay = false,
  double energyBias = 0.0,
}) {
  final reasons = <String>[];
  if (!isAutoplay && seedTrack != null && seedTrack.id == track.id) {
    reasons.add('Current session seed track');
  } else {
    reasons.add(isAutoplay ? 'Autoplay recommendation from active taste' : 'Explicitly queued track');
  }
  if (seedTrack != null && seedTrack.id != track.id) {
    final scored = scoreTrack(
      track,
      profile,
      profile.preferredMood,
      seedTrack: seedTrack,
      energyBias: energyBias,
    );
    reasons.addAll(scored.reasons);
    reasons.add('Hybrid affinity score ${scored.matchPercent}%');
  } else {
    final plays = profile.playCounts[track.id] ?? 0;
    if (plays > 0) reasons.add('Replayed $plays ${plays == 1 ? "time" : "times"}');
    if (track.genres.isNotEmpty) reasons.add('Genres: ${track.genres.take(2).join(', ')}');
  }
  return reasons.toSet().take(4).toList(growable: false);
}

ScoredTrack scoreTrack(
  Track track,
  TasteProfile profile,
  MoodId moodFilter, {
  Track? seedTrack,
  double energyBias = 0.0,
}) {
  if (isTrackBlocked(track, profile)) {
    return ScoredTrack(
      track: track,
      score: -100,
      matchPercent: 0,
      reasons: const ['Blocked by user rule'],
    );
  }
  if (profile.dislikedTrackIds.contains(track.id)) {
    return ScoredTrack(
      track: track,
      score: -10,
      matchPercent: 12,
      reasons: const ['Skipped recently'],
    );
  }

  var score = 1.0;
  final reasons = <String>[];

  for (final g in track.genres) {
    final w = profile.genreWeights[normalizeText(g)] ?? 0.0;
    score += w * 0.85;
    if (w >= 1.2 && reasons.isEmpty) {
      reasons.add('Matches your $g taste');
    }
  }

  final artistWeight = profile.artistWeights[normalizeText(track.artist)] ?? 0.0;
  score += artistWeight * 1.1;
  if (artistWeight >= 1.2) {
    reasons.add('From ${track.artist}');
  }

  if (moodFilter != MoodId.all && moodFilter != MoodId.forYou) {
    if (track.moods.any((m) => normalizeText(m) == moodFilter.id)) {
      score += 2.2;
      reasons.add('Fits ${moodFilter.id.replaceAll('-', ' ')} mood');
    }
  } else {
    for (final m in track.moods) {
      score += (profile.moodWeights[normalizeText(m)] ?? 0.0) * 0.45;
    }
  }

  if (seedTrack != null) {
    final seedGenres = seedTrack.genres.map(normalizeText).toSet();
    final sharedGenres = track.genres.where((g) => seedGenres.contains(normalizeText(g))).toList();
    if (sharedGenres.isNotEmpty) {
      score += sharedGenres.length * 1.8;
      reasons.insert(0, 'Similar to ${seedTrack.title}');
    }

    final seedMoods = seedTrack.moods.map(normalizeText).toSet();
    final sharedMoods = track.moods
        .where((m) => m != 'for-you' && seedMoods.contains(normalizeText(m)))
        .toList();
    if (sharedMoods.isNotEmpty) {
      score += math.min(2.2, sharedMoods.length * 1.1);
    }

    final seedArtists = splitArtistNames(seedTrack.artist).map(normalizeText).toSet();
    final trackArtists = splitArtistNames(track.artist).map(normalizeText).toList();
    final sharesArtist = trackArtists.any(seedArtists.contains);
    if (normalizeText(track.artist) == normalizeText(seedTrack.artist) || sharesArtist) {
      score += 2.6;
      if (!reasons.any((r) => r.contains(track.artist))) {
        reasons.insert(0, 'Same vibe as ${track.artist}');
      }
    }

    final seedHasMetadata = seedGenres.isNotEmpty || seedMoods.isNotEmpty;
    final candHasMetadata = track.genres.any((g) => !_genericSimilarityGenres.contains(normalizeText(g))) ||
        track.moods.any((m) => !_genericSimilarityMoods.contains(normalizeText(m)));
    if (seedHasMetadata && candHasMetadata && sharedGenres.isEmpty && sharedMoods.isEmpty && !sharesArtist) {
      score -= 1.2;
    }
  }

  if (track.streamType == StreamType.full || track.streamType == StreamType.youtube) {
    score += 1.4;
  } else if (track.streamType == StreamType.preview) {
    score += 0.9;
  }

  if (track.popularity != null) {
    score += math.min(1.2, track.popularity! / 100.0);
  }

  if ((profile.playCounts[track.id] ?? 0) == 0 && !profile.likedTrackIds.contains(track.id)) {
    score += 0.45;
  }

  if (energyBias.abs() > 0.05) {
    final tagText = normalizeText('${track.genres.join(' ')} ${track.moods.join(' ')}');
    final isHighEnergy = tagText.contains('workout') ||
        tagText.contains('edm') ||
        tagText.contains('dance') ||
        tagText.contains('party') ||
        tagText.contains('rock') ||
        tagText.contains('hip-hop');
    final isChill = tagText.contains('chill') ||
        tagText.contains('lofi') ||
        tagText.contains('sleep') ||
        tagText.contains('ambient') ||
        tagText.contains('acoustic') ||
        tagText.contains('focus');
    if (isHighEnergy) score += energyBias * 2.2;
    if (isChill) score -= energyBias * 2.2;
  }

  final normalizedPercent = (54 + score * 4.8).round().clamp(52, 99);

  return ScoredTrack(
    track: track,
    score: double.parse(score.toStringAsFixed(3)),
    matchPercent: normalizedPercent,
    reasons: reasons.take(2).toList(),
  );
}

const _genericSimilarityGenres = {'youtube music', 'music', 'single', 'audio', 'song'};
const _genericSimilarityMoods = {'for-you', 'all', 'discover'};

/// Returns true when [candidate] shares an artist, non-generic genre, or
/// non-generic mood with [seed], preventing unrelated catalog tracks from
/// leaking into track radio or endless Up Next queues.
bool isTrackSimilarToSeed(Track candidate, Track seed) {
  if (candidate.id == seed.id) return true;

  final seedArtistNorm = normalizeText(seed.artist);
  final candArtistNorm = normalizeText(candidate.artist);
  if (seedArtistNorm.isNotEmpty && candArtistNorm == seedArtistNorm) {
    return true;
  }

  final seedArtists = splitArtistNames(seed.artist)
      .map(normalizeText)
      .where((a) => a.isNotEmpty)
      .toSet();
  final candArtists = splitArtistNames(candidate.artist)
      .map(normalizeText)
      .where((a) => a.isNotEmpty);
  if (seedArtists.isNotEmpty && candArtists.any(seedArtists.contains)) {
    return true;
  }

  final seedGenres = seed.genres
      .map(normalizeText)
      .where((g) => g.isNotEmpty && !_genericSimilarityGenres.contains(g))
      .toSet();
  final candGenres = candidate.genres
      .map(normalizeText)
      .where((g) => g.isNotEmpty && !_genericSimilarityGenres.contains(g));
  if (seedGenres.isNotEmpty && candGenres.any(seedGenres.contains)) {
    return true;
  }

  final seedMoods = seed.moods
      .map(normalizeText)
      .where((m) => m.isNotEmpty && !_genericSimilarityMoods.contains(m))
      .toSet();
  final candMoods = candidate.moods
      .map(normalizeText)
      .where((m) => m.isNotEmpty && !_genericSimilarityMoods.contains(m));
  if (seedMoods.isNotEmpty && candMoods.any(seedMoods.contains)) {
    return true;
  }

  return false;
}

List<ScoredTrack> rankRecommendations(
  List<Track> candidates,
  TasteProfile profile, {
  int limit = 24,
  int maxPerArtist = 2,
  MoodId? moodFilter,
  Track? seedTrack,
  Set<String> excludeIds = const {},
  bool requireSeedSimilarity = false,
  bool studioAudioOnly = false,
  double energyBias = 0.0,
}) {
  final effectiveMood = moodFilter ?? profile.preferredMood;
  final deduped = <String, Track>{};

  for (final track in candidates) {
    if (excludeIds.contains(track.id)) continue;
    if (profile.dislikedTrackIds.contains(track.id)) continue;
    if (isTrackBlocked(track, profile)) continue;
    if (studioAudioOnly && !isStudioAudioTrack(track)) continue;
    if (requireSeedSimilarity &&
        seedTrack != null &&
        !isTrackSimilarToSeed(track, seedTrack)) {
      continue;
    }
    final key = '${normalizeText(track.title)}::${normalizeText(track.artist)}';
    final existing = deduped[key];
    if (existing == null ||
        ((existing.audioUrl == null || existing.audioUrl!.isEmpty) &&
            (track.audioUrl?.isNotEmpty ?? false))) {
      deduped[key] = track;
    }
  }

  final scored = deduped.values
      .map(
        (t) => scoreTrack(
          t,
          profile,
          effectiveMood,
          seedTrack: seedTrack,
          energyBias: energyBias,
        ),
      )
      .toList()
    ..sort((a, b) => b.score.compareTo(a.score));

  final artistCounts = <String, int>{};
  final diversified = <ScoredTrack>[];

  for (final item in scored) {
    final artistKey = normalizeText(item.track.artist);
    final count = artistCounts[artistKey] ?? 0;
    if (count >= maxPerArtist) continue;
    artistCounts[artistKey] = count + 1;
    diversified.add(item);
    if (diversified.length >= limit) break;
  }

  return diversified;
}

List<Track> buildTrackRadioQueue(
  Track seedTrack,
  List<Track> catalog,
  TasteProfile profile, {
  int limit = 42,
  bool requireSeedSimilarity = true,
  bool studioAudioOnly = false,
  double energyBias = 0.0,
}) {
  final ranked = rankRecommendations(
    catalog,
    profile,
    limit: math.max(1, limit - 1),
    maxPerArtist: 3,
    seedTrack: seedTrack,
    excludeIds: {seedTrack.id},
    requireSeedSimilarity: requireSeedSimilarity,
    studioAudioOnly: studioAudioOnly,
    energyBias: energyBias,
  );
  return [seedTrack, ...ranked.map((s) => s.track)];
}

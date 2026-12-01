import type { IndexedTrack } from '@/lib/search/schema';
import { cosineSimilarity } from '@/lib/search/vectorMath';
import type { SimilarTrackScore } from './schema';

const MAX_PLAY_LOG = Math.log1p(5_000_000_000);

function splitArtists(raw: string): string[] {
  return raw
    .split(/\s*,\s*|\s*&\s*|\s+(?:feat\.?|ft\.?|with)\s+/i)
    .map((s) => s.trim().toLowerCase())
    .filter(Boolean);
}

function jaccardSetSimilarity(a: string[], b: string[]): { score: number; overlap: string[] } {
  if (a.length === 0 || b.length === 0) return { score: 0, overlap: [] };
  const setA = new Set(a.map((x) => x.toLowerCase()));
  const setB = new Set(b.map((x) => x.toLowerCase()));
  const overlap: string[] = [];
  for (const item of setA) {
    if (setB.has(item)) overlap.push(item);
  }
  const unionSize = setA.size + setB.size - overlap.length;
  return {
    score: unionSize > 0 ? overlap.length / unionSize : 0,
    overlap,
  };
}

export interface GetSimilarOptions {
  limit?: number;
  excludeIds?: Set<string>;
  seedVectorOverride?: number[];
  subgenreWeights?: Record<string, number>;
  tempoBias?: number;
}

/**
 * Computes multi-attribute similarity between a seed track (or RL-shifted session vector)
 * and every eligible candidate in the workspace catalog.
 */
export function computeSimilarTracks(
  seedTrack: IndexedTrack,
  catalog: IndexedTrack[],
  playlistGroups: string[][] = [],
  options?: GetSimilarOptions,
): SimilarTrackScore[] {
  const limit = Math.max(1, Math.min(100, options?.limit ?? 30));
  const excludeIds = options?.excludeIds ?? new Set<string>([seedTrack.id]);
  const queryVector = options?.seedVectorOverride?.length === seedTrack.vector.length
    ? options.seedVectorOverride
    : seedTrack.vector;
  const subgenreWeights = options?.subgenreWeights ?? {};
  const tempoBias = options?.tempoBias ?? 0;

  const seedArtists = new Set(splitArtists(seedTrack.artist));

  // Build playlist co-occurrence count map relative to seedTrack.id
  const coOccurrenceCounts = new Map<string, number>();
  let playlistsContainingSeed = 0;
  for (const group of playlistGroups) {
    if (!group.includes(seedTrack.id)) continue;
    playlistsContainingSeed += 1;
    for (const tid of group) {
      if (tid === seedTrack.id) continue;
      coOccurrenceCounts.set(tid, (coOccurrenceCounts.get(tid) ?? 0) + 1);
    }
  }

  const scored: SimilarTrackScore[] = [];

  for (const candidate of catalog) {
    if (candidate.id === seedTrack.id || excludeIds.has(candidate.id)) continue;

    const reasons: string[] = [];
    const candArtists = splitArtists(candidate.artist);
    const sharedArtist = candArtists.find((a) => seedArtists.has(a));
    const artistOverlapScore = sharedArtist ? 1.0 : 0.0;
    if (sharedArtist) {
      reasons.push(`Shared artist (${candidate.artist.split(',')[0]?.trim()})`);
    }

    const genreMatch = jaccardSetSimilarity(seedTrack.genres, candidate.genres);
    if (genreMatch.overlap.length > 0) {
      reasons.push(`Shared genre (${genreMatch.overlap[0]})`);
    }

    const moodMatch = jaccardSetSimilarity(seedTrack.moods, candidate.moods);

    // Apply learned RL sub-genre weights from 30s skip / complete feedback
    let rlGenreDelta = 0;
    for (const g of candidate.genres) {
      const gKey = g.toLowerCase();
      const w = Object.hasOwn(subgenreWeights, gKey) ? subgenreWeights[gKey] : undefined;
      if (typeof w === 'number') {
        rlGenreDelta += Math.max(-0.5, Math.min(0.45, w * 0.14));
      }
    }
    for (const m of candidate.moods) {
      const mKey = m.toLowerCase();
      const w = Object.hasOwn(subgenreWeights, mKey) ? subgenreWeights[mKey] : undefined;
      if (typeof w === 'number') {
        rlGenreDelta += Math.max(-0.35, Math.min(0.3, w * 0.08));
      }
    }

    const coCount = coOccurrenceCounts.get(candidate.id) ?? 0;
    const playlistCoOccurrenceScore =
      playlistsContainingSeed > 0 ? Math.min(1, coCount / playlistsContainingSeed) : 0;
    if (playlistCoOccurrenceScore > 0) {
      reasons.push('Co-occurs in curated playlist');
    }

    const metadataScore = Math.max(
      0,
      Math.min(
        1,
        artistOverlapScore * 0.34 +
          genreMatch.score * 0.44 +
          moodMatch.score * 0.22 +
          rlGenreDelta,
      ),
    );

    // Audio vector cosine similarity across 16D BPM/tempo, energy, valence, acousticness & vibe
    const rawCosine = Math.max(0, cosineSimilarity(queryVector, candidate.vector));
    const bpmDiff = candidate.audioAttributes.tempo - seedTrack.audioAttributes.tempo;
    const tempoAlignment = 1 - Math.min(1, Math.abs(bpmDiff) * 1.4);
    const tempoDirectionAdjustment = tempoBias * bpmDiff * 0.25;
    const audioVectorScore = Math.max(
      0,
      Math.min(1, rawCosine * 0.85 + tempoAlignment * 0.15 + tempoDirectionAdjustment),
    );

    if (audioVectorScore >= 0.82 && reasons.length === 0) {
      reasons.push('Matches tempo, energy & acoustic profile');
    }

    const popNorm = Math.max(0, Math.min(1, candidate.popularity / 100));
    const playLog = Math.max(0, Math.min(1, Math.log1p(candidate.playCount) / MAX_PLAY_LOG));
    const popularityPrior = popNorm * 0.55 + playLog * 0.45;

    const similarityScore = Number(
      (
        metadataScore * 0.34 +
        audioVectorScore * 0.42 +
        playlistCoOccurrenceScore * 0.12 +
        popularityPrior * 0.12 +
        rlGenreDelta * 0.35
      ).toFixed(5),
    );

    scored.push({
      track: candidate,
      similarityScore,
      metadataScore: Number(metadataScore.toFixed(4)),
      audioVectorScore: Number(audioVectorScore.toFixed(4)),
      playlistCoOccurrenceScore: Number(playlistCoOccurrenceScore.toFixed(4)),
      popularityPrior: Number(popularityPrior.toFixed(4)),
      reasons: reasons.length > 0 ? reasons : ['Sonically compatible recommendation'],
    });
  }

  scored.sort((a, b) => {
    const cmp = b.similarityScore - a.similarityScore;
    if (Math.abs(cmp) > 1e-6) return cmp;
    return b.track.popularity - a.track.popularity;
  });

  return scored.slice(0, limit);
}

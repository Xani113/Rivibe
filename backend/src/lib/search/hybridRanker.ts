import type {
  ArtistSearchEntity,
  CategorizedSearchResults,
  IndexedPlaylist,
  IndexedTrack,
  RankedPlaylistResult,
  RankedTrackResult,
  TopResultEntity,
} from './schema';
import type { InvertedTextIndex } from './textIndex';
import { tokenizeText } from './textIndex';
import type { AnnoyVectorIndex } from './vectorIndex';
import { angularDistance, cosineSimilarity, encodeTextToVibeVector } from './vectorMath';

const MAX_PLAY_LOG = Math.log1p(5_000_000_000);

export interface HybridRankOptions {
  query: string;
  vibeQuery?: string;
  mode?: 'hybrid' | 'text' | 'vibe';
  limit?: number;
  tasteGenres?: Record<string, number>;
  tasteArtists?: Record<string, number>;
}

export interface HybridRankOutput {
  correctedQuery: string | null;
  categories: CategorizedSearchResults;
}

/** Compute normalized collaborative filtering + global trending score in [0, 1]. */
export function computeCollaborativePopularityPrior(
  track: IndexedTrack,
  tasteGenres?: Record<string, number>,
  tasteArtists?: Record<string, number>,
): { popularityScore: number; collaborativeScore: number } {
  const popularityScore = Math.max(0, Math.min(1, track.popularity / 100));
  const playLogScore = Math.max(0, Math.min(1, Math.log1p(track.playCount) / MAX_PLAY_LOG));

  let personalBoost = 0;
  if (tasteGenres) {
    for (const g of track.genres) {
      const w = tasteGenres[g.toLowerCase()];
      if (typeof w === 'number') personalBoost += Math.max(-0.15, Math.min(0.25, w * 0.04));
    }
  }
  if (tasteArtists) {
    for (const a of track.artist.split(/\s*,\s*/)) {
      const w = tasteArtists[a.trim().toLowerCase()];
      if (typeof w === 'number') personalBoost += Math.max(-0.15, Math.min(0.3, w * 0.05));
    }
  }

  const collaborativeScore = Math.max(
    0,
    Math.min(1, popularityScore * 0.55 + playLogScore * 0.45 + personalBoost),
  );
  return {
    popularityScore: Number(popularityScore.toFixed(4)),
    collaborativeScore: Number(collaborativeScore.toFixed(4)),
  };
}

/**
 * Hybrid Ranking Engine blending:
 *  - BM25 textual relevance + Damerau-Levenshtein typo auto-correction
 *  - Annoy multi-dimensional audio-vibe cosine similarity
 *  - Collaborative filtering weights (global popularity + play counts + optional user taste weights)
 */
export function rankHybridCatalog(
  tracks: IndexedTrack[],
  playlists: IndexedPlaylist[],
  textIndex: InvertedTextIndex,
  vectorIndex: AnnoyVectorIndex,
  options: HybridRankOptions,
): HybridRankOutput {
  const query = options.query.trim();
  const vibeQuery = (options.vibeQuery ?? '').trim();
  const mode = options.mode ?? 'hybrid';
  const limit = Math.max(1, Math.min(30, options.limit ?? 20));

  const effectiveTextQuery = query || vibeQuery;
  const effectiveVibePrompt = vibeQuery || query;

  const textOutput = effectiveTextQuery
    ? textIndex.search(effectiveTextQuery, Math.max(limit * 2, 30))
    : { correctedQuery: null, didYouMean: null, hits: [] };
  const textCorrectedQuery = query.length > 0 ? textOutput.correctedQuery : null;

  const queryVector = encodeTextToVibeVector(effectiveVibePrompt);
  const vectorMatches = effectiveVibePrompt
    ? vectorIndex.queryNearest(queryVector, {
        topK: tracks.length,
        searchK: Math.max(64, tracks.length),
        metric: 'cosine',
      })
    : [];

  const textHitById = new Map(textOutput.hits.map((h) => [h.docId, h]));
  const vectorById = new Map(vectorMatches.map((v) => [v.id, v]));

  // Dynamic blend weights based on whether text-only, vibe-only, or dual search is active
  let wBm25 = 0.52;
  let wVec = 0.28;
  let wCf = 0.20;
  if (mode === 'text') {
    wBm25 = 0.66;
    wVec = 0.12;
    wCf = 0.22;
  } else if (mode === 'vibe' || (vibeQuery.length > 0 && query.length === 0)) {
    wBm25 = 0.16;
    wVec = 0.64;
    wCf = 0.20;
  } else if (vibeQuery.length > 0 && query.length > 0) {
    // Dual search bar active: blend textual intent with explicit vibe prompt strongly
    wBm25 = 0.42;
    wVec = 0.40;
    wCf = 0.18;
  }

  const rankedTracks: RankedTrackResult[] = tracks.map((track) => {
    const tHit = textHitById.get(track.id);
    const vHit = vectorById.get(track.id);
    const bm25Score = tHit?.bm25Score ?? 0;
    const bm25Normalized = tHit?.bm25Normalized ?? 0;
    const vectorSimilarity = vHit ? Math.max(0, vHit.cosineSimilarity) : 0;
    const angularDist = vHit ? vHit.angularDistance : angularDistance(queryVector, track.vector);

    const { popularityScore, collaborativeScore } = computeCollaborativePopularityPrior(
      track,
      options.tasteGenres,
      options.tasteArtists,
    );

    const hybridScore =
      wBm25 * bm25Normalized + wVec * vectorSimilarity + wCf * collaborativeScore;

    return {
      track,
      scores: {
        bm25Score,
        bm25Normalized,
        vectorSimilarity: Number(vectorSimilarity.toFixed(4)),
        angularDistance: Number(angularDist.toFixed(4)),
        popularityScore,
        collaborativeScore,
        hybridScore: Number(hybridScore.toFixed(4)),
      },
      matchedTerms: tHit?.matchedTerms ?? [],
      typoCorrectedFrom: tHit?.typoCorrectedFrom,
    };
  });

  rankedTracks.sort((a, b) => {
    const cmp = b.scores.hybridScore - a.scores.hybridScore;
    if (Math.abs(cmp) > 1e-6) return cmp;
    return b.track.popularity - a.track.popularity;
  });

  // Only keep meaningful matches if pure text query produced text hits and we're not in pure vibe mode
  const filteredSongs =
    mode !== 'vibe' && vibeQuery.length === 0 && textOutput.hits.length > 0
      ? rankedTracks.filter((r) => r.scores.bm25Score > 0 || r.scores.vectorSimilarity >= 0.72)
      : rankedTracks;

  const songs = (filteredSongs.length > 0 ? filteredSongs : rankedTracks).slice(0, limit);

  // Aggregate Artist entities weighted by matching tracks + popularity + exact name match
  const resolvedArtistTokens = tokenizeText(
    textCorrectedQuery ?? effectiveTextQuery,
    false,
  );
  const resolvedPhrase = resolvedArtistTokens.join(' ');
  const artistBuckets = new Map<
    string,
    {
      name: string;
      genres: Set<string>;
      artworkUrl: string;
      popularity: number;
      totalPlayCount: number;
      matchedTrackIds: Set<string>;
      topTrackIds: string[];
      relevanceSum: number;
    }
  >();

  for (const item of rankedTracks) {
    const parts = item.track.artist
      .split(/\s*,\s*/)
      .map((p) => p.trim())
      .filter(Boolean);
    for (const part of parts) {
      const key = part.toLowerCase();
      const normPart = tokenizeText(part).join(' ');
      const exactArtistMatch =
        resolvedPhrase.length > 0 &&
        (normPart === resolvedPhrase ||
          normPart.startsWith(resolvedPhrase) ||
          resolvedArtistTokens.every((tok) => normPart.includes(tok)));

      if (!exactArtistMatch && item.scores.bm25Score <= 0 && mode !== 'vibe') {
        continue;
      }

      const boost = exactArtistMatch ? 0.65 : 0;
      const existing = artistBuckets.get(key);
      if (!existing) {
        artistBuckets.set(key, {
          name: part,
          genres: new Set(item.track.genres),
          artworkUrl: item.track.artworkUrl,
          popularity: item.track.popularity,
          totalPlayCount: item.track.playCount,
          matchedTrackIds: new Set([item.track.id]),
          topTrackIds: [item.track.id],
          relevanceSum: item.scores.hybridScore + boost,
        });
      } else {
        item.track.genres.forEach((g) => existing.genres.add(g));
        if (item.track.popularity > existing.popularity) {
          existing.popularity = item.track.popularity;
          if (item.track.artworkUrl) existing.artworkUrl = item.track.artworkUrl;
        }
        existing.totalPlayCount += item.track.playCount;
        existing.matchedTrackIds.add(item.track.id);
        if (!existing.topTrackIds.includes(item.track.id) && existing.topTrackIds.length < 5) {
          existing.topTrackIds.push(item.track.id);
        }
        existing.relevanceSum += item.scores.hybridScore * 0.4 + boost * 0.35;
      }
    }
  }

  const artists: ArtistSearchEntity[] = Array.from(artistBuckets.entries())
    .sort(([, a], [, b]) => b.relevanceSum - a.relevanceSum || b.popularity - a.popularity)
    .slice(0, 6)
    .map(([key, bucket]) => ({
      id: `artist-${key.replace(/[^a-z0-9]+/g, '-')}`,
      name: bucket.name,
      genres: Array.from(bucket.genres).slice(0, 4),
      artworkUrl: bucket.artworkUrl,
      popularity: bucket.popularity,
      totalPlayCount: bucket.totalPlayCount,
      trackCount: bucket.matchedTrackIds.size,
      topTrackIds: bucket.topTrackIds,
    }));

  // Rank playlists blending playlist BM25 + Annoy vector cosine + popularity
  const plTextHits = new Map(
    textIndex.searchPlaylists(effectiveTextQuery).map((p) => [p.playlist.id, p.bm25Score]),
  );
  let maxPlBm25 = 0;
  for (const score of plTextHits.values()) {
    if (score > maxPlBm25) maxPlBm25 = score;
  }

  const rankedPlaylists: RankedPlaylistResult[] = playlists
    .map((playlist) => {
      const bm25Score = plTextHits.get(playlist.id) ?? 0;
      const bm25Norm = maxPlBm25 > 0 ? bm25Score / maxPlBm25 : 0;
      const vectorSimilarity = Math.max(0, cosineSimilarity(queryVector, playlist.vector));
      const popNorm = playlist.popularity / 100;
      const hybridScore = Number(
        (0.35 * bm25Norm + 0.5 * vectorSimilarity + 0.15 * popNorm).toFixed(4),
      );
      return {
        playlist,
        hybridScore,
        bm25Score,
        vectorSimilarity: Number(vectorSimilarity.toFixed(4)),
      };
    })
    .sort((a, b) => b.hybridScore - a.hybridScore)
    .slice(0, 5);

  // Select Top Result: exact/near-exact artist query promotes artist; otherwise highest hybrid track
  let topResult: TopResultEntity | null = null;
  const topArtist = artists[0];
  const topSong = songs[0];

  if (
    topArtist &&
    resolvedPhrase.length >= 2 &&
    tokenizeText(topArtist.name).join(' ') === resolvedPhrase
  ) {
    topResult = {
      kind: 'artist',
      id: topArtist.id,
      title: topArtist.name,
      subtitle: `Artist · ${topArtist.genres.slice(0, 2).join(', ')}`,
      artworkUrl: topArtist.artworkUrl,
      hybridScore: Number((topSong?.scores.hybridScore ?? 0.95).toFixed(4)),
      matchedReason: 'Verified artist exact match',
      artist: topArtist,
    };
  } else if (topSong) {
    const reason = textCorrectedQuery
      ? `Auto-corrected "${query}" -> "${textCorrectedQuery}"`
      : vibeQuery
        ? `Vibe cosine match ${(topSong.scores.vectorSimilarity * 100).toFixed(0)}%`
        : `BM25 + Popularity match`;
    topResult = {
      kind: 'track',
      id: topSong.track.id,
      title: topSong.track.title,
      subtitle: `Song · ${topSong.track.artist}`,
      artworkUrl: topSong.track.artworkUrl,
      hybridScore: topSong.scores.hybridScore,
      matchedReason: reason,
      track: topSong.track,
    };
  }

  return {
    correctedQuery: textCorrectedQuery,
    categories: {
      topResult,
      songs,
      artists,
      playlists: rankedPlaylists,
    },
  };
}

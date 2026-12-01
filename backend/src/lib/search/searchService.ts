import { performance } from 'node:perf_hooks';
import type { DatabaseSync } from 'node:sqlite';
import {
  getAppDb,
  listIndexedTracks,
  listSearchPlaylists,
  loadInvertedTermsCount,
  saveInvertedTerms,
  upsertIndexedTracks,
  upsertSearchPlaylists,
} from '@/lib/db';
import { rankHybridCatalog } from './hybridRanker';
import type {
  HybridSearchResponse,
  IndexedPlaylist,
  IndexedTrack,
  InstantSearchResponse,
  SemanticSearchResponse,
} from './schema';
import { SEED_PLAYLISTS, SEED_TRACKS } from './seedCatalog';
import { InvertedTextIndex } from './textIndex';
import { AnnoyVectorIndex } from './vectorIndex';
import { attributesToVector, deriveAudioAttributes, encodeTextToVibeVector } from './vectorMath';

export class SearchEngineService {
  private readonly db: DatabaseSync;
  private readonly textIndex = new InvertedTextIndex();
  private readonly vectorIndex = new AnnoyVectorIndex({ nTrees: 12, maxLeafSize: 4 });
  private tracks: IndexedTrack[] = [];
  private playlists: IndexedPlaylist[] = [];
  private trackById = new Map<string, IndexedTrack>();
  private initialized = false;

  constructor(db?: DatabaseSync) {
    this.db = db ?? getAppDb();
    this.ensureInitialized();
  }

  ensureInitialized(): void {
    if (this.initialized) return;

    let dbTracks = listIndexedTracks(this.db);
    if (dbTracks.length === 0) {
      upsertIndexedTracks(this.db, SEED_TRACKS);
      dbTracks = SEED_TRACKS;
    }

    let dbPlaylists = listSearchPlaylists(this.db);
    if (dbPlaylists.length === 0) {
      upsertSearchPlaylists(this.db, SEED_PLAYLISTS);
      dbPlaylists = SEED_PLAYLISTS;
    }

    this.tracks = dbTracks;
    this.playlists = dbPlaylists;
    const shouldPersistTerms = loadInvertedTermsCount(this.db) === 0;
    this.rebuildIndexes(shouldPersistTerms);
    this.initialized = true;
  }

  private rebuildIndexes(persistTerms = true): void {
    this.trackById = new Map(this.tracks.map((t) => [t.id, t]));
    this.textIndex.rebuild(this.tracks, this.playlists);
    this.vectorIndex.buildIndex(
      this.tracks.map((t) => ({
        id: t.id,
        vector: t.vector,
      })),
    );
    if (persistTerms) {
      saveInvertedTerms(this.db, this.textIndex.exportInvertedEntries());
    }
  }

  /** Neural Instant Search: character prefix trie + fuzzy BM25 + categorized dropdown. */
  instantSearch(query: string, limit = 10): InstantSearchResponse {
    this.ensureInitialized();
    const t0 = performance.now();
    const clean = query.trim();
    if (!clean) {
      return {
        query,
        correctedQuery: null,
        didYouMean: null,
        timingMs: Number((performance.now() - t0).toFixed(2)),
        suggestions: [],
        categories: {
          topResult: null,
          songs: [],
          artists: [],
          playlists: [],
        },
      };
    }

    const suggestions = this.textIndex.suggestInstant(clean, 6);
    const ranked = rankHybridCatalog(
      this.tracks,
      this.playlists,
      this.textIndex,
      this.vectorIndex,
      { query: clean, mode: 'text', limit },
    );

    return {
      query,
      correctedQuery: ranked.correctedQuery,
      didYouMean: ranked.correctedQuery,
      timingMs: Number((performance.now() - t0).toFixed(2)),
      suggestions,
      categories: ranked.categories,
    };
  }

  /**
   * Semantic Vector Search via Spotify Annoy Random Projection Forest.
   * Encodes natural language prompt (e.g. "lofi music for late night coding")
   * and returns top K closest track IDs using cosine / angular distance.
   */
  semanticSearch(
    query: string,
    options?: { topK?: number; metric?: 'cosine' | 'angular'; blendPopularity?: boolean },
  ): SemanticSearchResponse {
    this.ensureInitialized();
    const t0 = performance.now();
    const topK = Math.max(1, Math.min(50, options?.topK ?? 20));
    const metric = options?.metric ?? 'cosine';
    const queryVector = encodeTextToVibeVector(query);

    const matches = this.vectorIndex.queryNearest(queryVector, {
      topK,
      searchK: Math.max(64, topK * 4),
      metric,
    });

    const results = matches
      .map((match, idx) => {
        const track = this.trackById.get(match.id);
        if (!track) return null;
        return {
          trackId: track.id,
          rank: idx + 1,
          cosineSimilarity: match.cosineSimilarity,
          angularDistance: match.angularDistance,
          popularity: track.popularity,
          playCount: track.playCount,
          track,
        };
      })
      .filter((entry): entry is NonNullable<typeof entry> => entry !== null);

    if (options?.blendPopularity) {
      results.sort((a, b) => {
        const scoreA = a.cosineSimilarity * 0.8 + (a.popularity / 100) * 0.2;
        const scoreB = b.cosineSimilarity * 0.8 + (b.popularity / 100) * 0.2;
        return scoreB - scoreA;
      });
      results.forEach((item, idx) => {
        item.rank = idx + 1;
      });
    }

    return {
      query,
      metric,
      topK,
      indexSize: this.vectorIndex.size,
      treesSearched: this.vectorIndex.treeCount,
      timingMs: Number((performance.now() - t0).toFixed(2)),
      queryVector,
      trackIds: results.map((r) => r.trackId),
      results,
    };
  }

  /** Full Hybrid Ranking combining BM25, Annoy cosine vector similarity, and CF popularity. */
  hybridSearch(input: {
    q?: string;
    vibe?: string;
    mode?: 'hybrid' | 'text' | 'vibe';
    limit?: number;
    tasteGenres?: Record<string, number>;
    tasteArtists?: Record<string, number>;
  }): HybridSearchResponse {
    this.ensureInitialized();
    const t0 = performance.now();
    const q = (input.q ?? '').trim();
    const vibe = (input.vibe ?? '').trim();
    const mode = input.mode ?? 'hybrid';
    const limit = Math.max(1, Math.min(30, input.limit ?? 20));

    const suggestions = q ? this.textIndex.suggestInstant(q, 6) : [];
    const ranked = rankHybridCatalog(
      this.tracks,
      this.playlists,
      this.textIndex,
      this.vectorIndex,
      {
        query: q,
        vibeQuery: vibe,
        mode,
        limit,
        tasteGenres: input.tasteGenres,
        tasteArtists: input.tasteArtists,
      },
    );

    return {
      query: q,
      vibeQuery: vibe,
      mode,
      correctedQuery: ranked.correctedQuery,
      timingMs: Number((performance.now() - t0).toFixed(2)),
      categories: ranked.categories,
      suggestions,
    };
  }

  /** Dynamically indexes a new or updated track into SQLite, inverted index, and Annoy vector forest. */
  indexTrack(input: {
    id: string;
    title: string;
    artist: string;
    album?: string;
    albumDescription?: string;
    lyrics?: string;
    artworkUrl?: string;
    youtubeVideoId?: string;
    streamType?: 'full' | 'preview' | 'youtube' | 'none';
    durationSec?: number;
    genres?: string[];
    moods?: string[];
    releaseYear?: number;
    popularity?: number;
    playCount?: number;
    audioAttributes?: Partial<IndexedTrack['audioAttributes']>;
  }): IndexedTrack {
    this.ensureInitialized();
    const meta = [
      input.title,
      input.artist,
      input.album ?? '',
      input.albumDescription ?? '',
      input.lyrics ?? '',
      ...(input.genres ?? []),
      ...(input.moods ?? []),
    ].join(' ');
    const audioAttributes = deriveAudioAttributes(meta, input.audioAttributes);
    const track: IndexedTrack = {
      id: input.id,
      title: input.title,
      artist: input.artist,
      album: input.album ?? 'Single',
      albumDescription: input.albumDescription ?? '',
      lyrics: input.lyrics ?? '',
      artworkUrl: input.artworkUrl ?? '',
      youtubeVideoId: input.youtubeVideoId,
      streamType: input.streamType ?? 'youtube',
      durationSec: input.durationSec ?? 200,
      genres: input.genres ?? [],
      moods: input.moods ?? [],
      releaseYear: input.releaseYear ?? 2024,
      popularity: input.popularity ?? 72,
      playCount: input.playCount ?? 10_000,
      audioAttributes,
      vector: attributesToVector(audioAttributes),
    };

    upsertIndexedTracks(this.db, [track]);
    this.tracks = [track, ...this.tracks.filter((t) => t.id !== track.id)];
    this.rebuildIndexes(true);
    return track;
  }
}

let globalSearchService: SearchEngineService | null = null;

export function getSearchService(): SearchEngineService {
  if (!globalSearchService) {
    globalSearchService = new SearchEngineService();
  }
  return globalSearchService;
}

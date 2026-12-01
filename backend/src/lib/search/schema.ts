import { z } from 'zod';

/**
 * 16-dimensional audio + perceptual vibe embedding dimensions.
 * Every dimension is normalized to [0, 1] before L2 vector normalization.
 */
export const AUDIO_VIBE_DIMENSIONS = [
  'tempo',
  'valence',
  'energy',
  'acousticness',
  'danceability',
  'instrumentalness',
  'speechiness',
  'liveness',
  'warmth',
  'nocturnal',
  'chill',
  'focus',
  'euphoric',
  'melancholy',
  'synthElectronic',
  'rhythmicGroove',
] as const;

export const VECTOR_DIM = AUDIO_VIBE_DIMENSIONS.length;

export interface AudioAttributes {
  /** Normalized tempo in [0, 1] (~60 BPM = 0.15, ~120 BPM = 0.5, ~175 BPM = 0.9) */
  tempo: number;
  /** Musical positiveness in [0, 1] */
  valence: number;
  /** Perceptual intensity and activity in [0, 1] */
  energy: number;
  /** Confidence that track is acoustic in [0, 1] */
  acousticness: number;
  /** Suitability for dancing in [0, 1] */
  danceability: number;
  /** Absence of vocals in [0, 1] */
  instrumentalness: number;
  /** Presence of spoken words in [0, 1] */
  speechiness: number;
  /** Audience/live energy in [0, 1] */
  liveness: number;
  /** Analog / lo-fi warmth in [0, 1] */
  warmth: number;
  /** Late-night / nocturnal atmosphere in [0, 1] */
  nocturnal: number;
  /** Calm / relaxed pacing in [0, 1] */
  chill: number;
  /** Study / coding background suitability in [0, 1] */
  focus: number;
  /** Uplifting anthem / festival peak in [0, 1] */
  euphoric: number;
  /** Sad / bittersweet emotion in [0, 1] */
  melancholy: number;
  /** Synth / electronic texture density in [0, 1] */
  synthElectronic: number;
  /** Bass & percussion pocket in [0, 1] */
  rhythmicGroove: number;
}

export interface IndexedTrack {
  id: string;
  title: string;
  artist: string;
  album: string;
  albumDescription: string;
  lyrics: string;
  artworkUrl: string;
  youtubeVideoId?: string;
  streamType: 'full' | 'preview' | 'youtube' | 'none';
  durationSec: number;
  genres: string[];
  moods: string[];
  releaseYear: number;
  /** Global 0-100 chart popularity */
  popularity: number;
  /** Global historical listening count for collaborative filtering prior */
  playCount: number;
  /** 16D unit-normalized embedding vector */
  vector: number[];
  audioAttributes: AudioAttributes;
}

export interface IndexedPlaylist {
  id: string;
  name: string;
  description: string;
  creator: string;
  coverUrl: string;
  trackIds: string[];
  vibeTags: string[];
  popularity: number;
  vector: number[];
}

export interface ArtistSearchEntity {
  id: string;
  name: string;
  genres: string[];
  artworkUrl: string;
  popularity: number;
  totalPlayCount: number;
  trackCount: number;
  topTrackIds: string[];
}

export type IndexedField = 'title' | 'artist' | 'album' | 'albumDescription' | 'lyrics' | 'tags';

export interface InvertedPosting {
  docId: string;
  field: IndexedField;
  tf: number;
}

export interface ScoreBreakdown {
  bm25Score: number;
  bm25Normalized: number;
  vectorSimilarity: number;
  angularDistance: number;
  popularityScore: number;
  collaborativeScore: number;
  hybridScore: number;
}

export interface RankedTrackResult {
  track: IndexedTrack;
  scores: ScoreBreakdown;
  matchedTerms: string[];
  typoCorrectedFrom?: string;
}

export interface RankedPlaylistResult {
  playlist: IndexedPlaylist;
  hybridScore: number;
  bm25Score: number;
  vectorSimilarity: number;
}

export interface TopResultEntity {
  kind: 'track' | 'artist' | 'playlist';
  id: string;
  title: string;
  subtitle: string;
  artworkUrl: string;
  hybridScore: number;
  matchedReason: string;
  track?: IndexedTrack;
  artist?: ArtistSearchEntity;
  playlist?: IndexedPlaylist;
}

export interface InstantSuggestionItem {
  text: string;
  kind: 'track' | 'artist' | 'playlist' | 'query';
  targetId?: string;
  subtitle?: string;
  typoCorrected: boolean;
}

export interface CategorizedSearchResults {
  topResult: TopResultEntity | null;
  songs: RankedTrackResult[];
  artists: ArtistSearchEntity[];
  playlists: RankedPlaylistResult[];
}

export interface InstantSearchResponse {
  query: string;
  correctedQuery: string | null;
  didYouMean: string | null;
  timingMs: number;
  suggestions: InstantSuggestionItem[];
  categories: CategorizedSearchResults;
}

export interface SemanticSearchResponse {
  query: string;
  metric: 'cosine' | 'angular';
  topK: number;
  indexSize: number;
  treesSearched: number;
  timingMs: number;
  queryVector: number[];
  trackIds: string[];
  results: Array<{
    trackId: string;
    rank: number;
    cosineSimilarity: number;
    angularDistance: number;
    popularity: number;
    playCount: number;
    track: IndexedTrack;
  }>;
}

export interface HybridSearchResponse {
  query: string;
  vibeQuery: string;
  mode: 'hybrid' | 'text' | 'vibe';
  correctedQuery: string | null;
  timingMs: number;
  categories: CategorizedSearchResults;
  suggestions: InstantSuggestionItem[];
}

export const InstantSearchQuerySchema = z.object({
  q: z.string().max(240).default(''),
  limit: z.coerce.number().int().min(1).max(30).default(10),
});

export const SemanticSearchRequestSchema = z.object({
  query: z.string().trim().min(1, 'Semantic query is required').max(400),
  topK: z.coerce.number().int().min(1).max(50).default(20),
  metric: z.enum(['cosine', 'angular']).default('cosine'),
  blendPopularity: z.boolean().default(false),
});

export const HybridSearchRequestSchema = z.object({
  q: z.string().max(240).default(''),
  vibe: z.string().max(400).default(''),
  mode: z.enum(['hybrid', 'text', 'vibe']).default('hybrid'),
  limit: z.coerce.number().int().min(1).max(30).default(20),
  tasteGenres: z.record(z.string(), z.number()).optional(),
  tasteArtists: z.record(z.string(), z.number()).optional(),
});

export const IndexTrackRequestSchema = z.object({
  id: z.string().trim().min(1).max(160),
  title: z.string().trim().min(1).max(240),
  artist: z.string().trim().min(1).max(200),
  album: z.string().trim().max(240).default('Single'),
  albumDescription: z.string().trim().max(1200).default(''),
  lyrics: z.string().trim().max(4000).default(''),
  artworkUrl: z.string().max(1000).default(''),
  youtubeVideoId: z.string().max(40).optional(),
  streamType: z.enum(['full', 'preview', 'youtube', 'none']).default('youtube'),
  durationSec: z.number().min(0).max(86400).default(200),
  genres: z.array(z.string().max(60)).max(12).default([]),
  moods: z.array(z.string().max(60)).max(12).default([]),
  releaseYear: z.number().int().min(1900).max(2100).default(2024),
  popularity: z.number().min(0).max(100).default(72),
  playCount: z.number().int().min(0).default(10000),
  audioAttributes: z
    .object({
      tempo: z.number().min(0).max(1).optional(),
      valence: z.number().min(0).max(1).optional(),
      energy: z.number().min(0).max(1).optional(),
      acousticness: z.number().min(0).max(1).optional(),
      danceability: z.number().min(0).max(1).optional(),
      instrumentalness: z.number().min(0).max(1).optional(),
      speechiness: z.number().min(0).max(1).optional(),
      liveness: z.number().min(0).max(1).optional(),
      warmth: z.number().min(0).max(1).optional(),
      nocturnal: z.number().min(0).max(1).optional(),
      chill: z.number().min(0).max(1).optional(),
      focus: z.number().min(0).max(1).optional(),
      euphoric: z.number().min(0).max(1).optional(),
      melancholy: z.number().min(0).max(1).optional(),
      synthElectronic: z.number().min(0).max(1).optional(),
      rhythmicGroove: z.number().min(0).max(1).optional(),
    })
    .optional(),
});

import { z } from 'zod';
import type { IndexedTrack } from '@/lib/search/schema';

export interface SimilarTrackScore {
  track: IndexedTrack;
  similarityScore: number;
  metadataScore: number;
  audioVectorScore: number;
  playlistCoOccurrenceScore: number;
  popularityPrior: number;
  reasons: string[];
}

export interface AutoplaySession {
  sessionId: string;
  seedTrackId: string;
  seedVector: number[];
  /** Genre/sub-genre weight adjustments learned via 30s skip/complete RL rewards */
  subgenreWeights: Record<string, number>;
  /** Signed tempo delta applied when skips diverge from seed track tempo */
  tempoBias: number;
  /** Track IDs already played in this session (excluded from duplicate suggestions) */
  historyIds: string[];
  /** Explicitly queued upcoming track IDs before dynamically generated autoplay items */
  explicitQueueIds: string[];
  /** Dynamically generated "Autoplay / Recommended Next" upcoming track IDs */
  recommendedIds: string[];
  updatedAt: number;
}

export interface RollingQueueWindowResponse {
  sessionId: string;
  seedTrackId: string;
  historyCount: number;
  explicitQueue: IndexedTrack[];
  autoplayQueue: IndexedTrack[];
  totalUpcoming: number;
  droppedCount: number;
  appendedCount: number;
  subgenreWeights: Record<string, number>;
}

export interface FeedbackLoopResponse extends RollingQueueWindowResponse {
  ruleApplied: 'skip_negative_lt30s' | 'complete_positive_gte30s' | 'neutral_partial';
  reward: number;
  pivotedAwayFrom: string[];
  recalculatedCount: number;
}

export const QueueSeedRequestSchema = z.object({
  sessionId: z.string().trim().min(1).max(120).optional(),
  seedTrackId: z.string().trim().min(1).max(200),
  explicitQueueIds: z.array(z.string().max(200)).max(200).default([]),
  windowSize: z.coerce.number().int().min(10).max(40).default(25),
});

export const QueueAdvanceRequestSchema = z.object({
  sessionId: z.string().trim().min(1).max(120),
  playedTrackId: z.string().trim().min(1).max(200).optional(),
  topUpMin: z.coerce.number().int().min(5).max(10).default(8),
  windowSize: z.coerce.number().int().min(10).max(40).default(25),
});

export const QueueFeedbackRequestSchema = z.object({
  sessionId: z.string().trim().min(1).max(120),
  trackId: z.string().trim().min(1).max(200),
  listenedSec: z.number().min(0).max(86400),
  completed: z.boolean().default(false),
  explicitlySkipped: z.boolean().default(false),
});

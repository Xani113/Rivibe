import { randomUUID } from 'node:crypto';
import {
  getAppDb,
  listAllPlaylistTrackGroups,
  listIndexedTracks,
  listSearchPlaylists,
  loadAutoplaySession,
  saveAutoplaySession,
  upsertIndexedTracks,
  upsertSearchPlaylists,
  type RiVibeDb,
} from '@/lib/db';
import type { IndexedTrack } from '@/lib/search/schema';
import { SEED_PLAYLISTS, SEED_TRACKS } from '@/lib/search/seedCatalog';
import { normalizeVector } from '@/lib/search/vectorMath';
import type {
  AutoplaySession,
  FeedbackLoopResponse,
  RollingQueueWindowResponse,
  SimilarTrackScore,
} from './schema';
import { computeSimilarTracks } from './similarityEngine';

const MAX_CACHE_SESSIONS = 250;
const MAX_HISTORY_IDS = 45;
const MIN_UNPLAYED_RECOMMENDATIONS = 10;

export class RollingQueueService {
  private db: RiVibeDb | null;
  /** Hot session cache mirroring Redis LRU semantics in memory alongside SQLite backup */
  private readonly sessionCache = new Map<string, AutoplaySession>();
  private catalog: IndexedTrack[] = [];
  private trackById = new Map<string, IndexedTrack>();
  private playlistGroups: string[][] = [];
  private initialized = false;
  private initPromise: Promise<void> | null = null;

  constructor(db?: RiVibeDb) {
    this.db = db ?? null;
  }

  private async resolveDb(): Promise<RiVibeDb> {
    if (!this.db) {
      this.db = await getAppDb();
    }
    return this.db;
  }

  private async ensureInitialized(): Promise<void> {
    if (this.initialized) return;
    if (!this.initPromise) {
      this.initPromise = (async () => {
        const db = await this.resolveDb();
        let [tracks, playlists] = await Promise.all([
          listIndexedTracks(db),
          listSearchPlaylists(db),
        ]);
        if (tracks.length === 0) {
          await upsertIndexedTracks(db, SEED_TRACKS);
          tracks = SEED_TRACKS;
        }
        if (playlists.length === 0) {
          await upsertSearchPlaylists(db, SEED_PLAYLISTS);
          playlists = SEED_PLAYLISTS;
        }

        this.catalog = tracks;
        this.trackById = new Map(tracks.map((t) => [t.id, t]));
        this.playlistGroups = await listAllPlaylistTrackGroups(db);
        this.initialized = true;
      })().catch((err) => {
        this.initPromise = null;
        throw err;
      });
    }
    await this.initPromise;
  }

  async refreshCatalog(): Promise<void> {
    const db = await this.resolveDb();
    const [tracks, playlistGroups] = await Promise.all([
      listIndexedTracks(db),
      listAllPlaylistTrackGroups(db),
    ]);
    this.catalog = tracks;
    this.trackById = new Map(this.catalog.map((t) => [t.id, t]));
    this.playlistGroups = playlistGroups;
  }

  private async getOrLoadSession(sessionId: string): Promise<AutoplaySession | null> {
    const cached = this.sessionCache.get(sessionId);
    if (cached) {
      // Touch LRU position
      this.sessionCache.delete(sessionId);
      this.sessionCache.set(sessionId, cached);
      return cached;
    }
    const db = await this.resolveDb();
    const loaded = await loadAutoplaySession(db, sessionId);
    if (loaded) {
      this.cacheSessionMemoryOnly(loaded);
    }
    return loaded;
  }

  private cacheSessionMemoryOnly(session: AutoplaySession): void {
    this.sessionCache.delete(session.sessionId);
    this.sessionCache.set(session.sessionId, session);
    while (this.sessionCache.size > MAX_CACHE_SESSIONS) {
      const oldestKey = this.sessionCache.keys().next().value;
      if (!oldestKey) break;
      this.sessionCache.delete(oldestKey);
    }
  }

  private async cacheSession(session: AutoplaySession): Promise<void> {
    this.cacheSessionMemoryOnly(session);
    const db = await this.resolveDb();
    await saveAutoplaySession(db, session);
  }

  /**
   * Required service method pulling up to `limit` tracks closely matched to `seedTrackId`
   * using hybrid metadata + playlist co-occurrence + 16D audio vector similarity.
   */
  async get_similar_tracks(
    seed_track_id: string,
    limit = 30,
    options?: {
      excludeIds?: Set<string>;
      seedVectorOverride?: number[];
      subgenreWeights?: Record<string, number>;
      tempoBias?: number;
    },
  ): Promise<SimilarTrackScore[]> {
    await this.ensureInitialized();
    if (!this.trackById.has(seed_track_id)) {
      await this.refreshCatalog();
    }
    const seed = this.trackById.get(seed_track_id) ?? this.catalog[0];
    if (!seed) return [];
    return computeSimilarTracks(seed, this.catalog, this.playlistGroups, {
      limit,
      excludeIds: options?.excludeIds,
      seedVectorOverride: options?.seedVectorOverride,
      subgenreWeights: options?.subgenreWeights,
      tempoBias: options?.tempoBias,
    });
  }

  async seedSession(input: {
    sessionId?: string;
    seedTrackId: string;
    explicitQueueIds?: string[];
    windowSize?: number;
  }): Promise<RollingQueueWindowResponse> {
    await this.ensureInitialized();
    if (!this.trackById.has(input.seedTrackId)) {
      await this.refreshCatalog();
    }
    const seed = this.trackById.get(input.seedTrackId) ?? this.catalog[0];
    const windowSize = Math.max(10, Math.min(40, input.windowSize ?? 25));
    const explicitSet = new Set<string>();
    const explicitIds: string[] = [];
    for (const id of input.explicitQueueIds ?? []) {
      if (id !== seed.id && this.trackById.has(id) && !explicitSet.has(id)) {
        explicitSet.add(id);
        explicitIds.push(id);
      }
    }
    const excludeIds = new Set<string>([seed.id, ...explicitIds]);

    const neededAutoplay = Math.max(10, windowSize - explicitIds.length);
    const recs = await this.get_similar_tracks(seed.id, neededAutoplay, { excludeIds });

    const session: AutoplaySession = {
      sessionId: input.sessionId?.trim() || `sess-${randomUUID()}`,
      seedTrackId: seed.id,
      seedVector: [...seed.vector],
      subgenreWeights: {},
      tempoBias: 0,
      historyIds: [seed.id],
      explicitQueueIds: explicitIds,
      recommendedIds: recs.map((r) => r.track.id),
      updatedAt: Date.now(),
    };
    await this.cacheSession(session);
    return this.formatWindowResponse(session, 0, session.recommendedIds.length);
  }

  async getSessionWindow(sessionId: string): Promise<RollingQueueWindowResponse | null> {
    await this.ensureInitialized();
    const session = await this.getOrLoadSession(sessionId);
    if (!session) return null;
    return this.formatWindowResponse(session, 0, 0);
  }

  /**
   * Rolling Window pattern: drops played items into bounded history and tops up
   * 5-10 fresh recommendations whenever upcoming autoplay buffer drops below threshold.
   */
  async advanceQueue(input: {
    sessionId: string;
    playedTrackId?: string;
    topUpMin?: number;
    windowSize?: number;
  }): Promise<RollingQueueWindowResponse | null> {
    await this.ensureInitialized();
    const session = await this.getOrLoadSession(input.sessionId);
    if (!session) return null;

    const topUpBatch = Math.max(5, Math.min(10, input.topUpMin ?? 8));
    const targetWindow = Math.max(12, Math.min(40, input.windowSize ?? 25));
    let droppedCount = 0;

    if (input.playedTrackId) {
      let recognizedPlay = this.trackById.has(input.playedTrackId);
      const idxExplicit = session.explicitQueueIds.indexOf(input.playedTrackId);
      if (idxExplicit >= 0) {
        session.explicitQueueIds.splice(0, idxExplicit + 1);
        droppedCount += idxExplicit + 1;
        recognizedPlay = true;
      } else {
        const idxRec = session.recommendedIds.indexOf(input.playedTrackId);
        if (idxRec >= 0) {
          // Everything before idxRec in explicit queue & up to idxRec in recommended was consumed
          droppedCount += session.explicitQueueIds.length + idxRec + 1;
          session.explicitQueueIds = [];
          session.recommendedIds.splice(0, idxRec + 1);
          recognizedPlay = true;
        }
      }
      if (recognizedPlay) {
        session.historyIds = [
          ...session.historyIds.filter((id) => id !== input.playedTrackId),
          input.playedTrackId,
        ].slice(-MAX_HISTORY_IDS);
      }
    } else if (session.explicitQueueIds.length > 0) {
      const next = session.explicitQueueIds.shift()!;
      droppedCount += 1;
      session.historyIds = [...session.historyIds.filter((id) => id !== next), next].slice(
        -MAX_HISTORY_IDS,
      );
    } else if (session.recommendedIds.length > 0) {
      const next = session.recommendedIds.shift()!;
      droppedCount += 1;
      session.historyIds = [...session.historyIds.filter((id) => id !== next), next].slice(
        -MAX_HISTORY_IDS,
      );
    }

    let appendedCount = 0;
    const totalUpcoming = session.explicitQueueIds.length + session.recommendedIds.length;
    if (session.recommendedIds.length < MIN_UNPLAYED_RECOMMENDATIONS || totalUpcoming < targetWindow) {
      const needCount = Math.max(topUpBatch, targetWindow - totalUpcoming);
      const excludeIds = new Set<string>([
        ...session.historyIds,
        ...session.explicitQueueIds,
        ...session.recommendedIds,
      ]);

      let fresh = await this.get_similar_tracks(session.seedTrackId, needCount, {
        excludeIds,
        seedVectorOverride: session.seedVector,
        subgenreWeights: session.subgenreWeights,
        tempoBias: session.tempoBias,
      });

      // Endless loop safety: if fewer than topUpBatch unseen tracks remain, recycle oldest history safely
      if (fresh.length < topUpBatch && session.historyIds.length > 3) {
        const nonRecentExcludes = new Set<string>([
          ...session.historyIds.slice(-3),
          ...session.explicitQueueIds,
          ...session.recommendedIds,
        ]);
        const recycled = await this.get_similar_tracks(session.seedTrackId, needCount, {
          excludeIds: nonRecentExcludes,
          seedVectorOverride: session.seedVector,
          subgenreWeights: session.subgenreWeights,
          tempoBias: session.tempoBias,
        });
        if (recycled.length > fresh.length) {
          fresh = recycled;
        }
      }

      const appendedIds = fresh.map((r) => r.track.id);
      session.recommendedIds.push(...appendedIds);
      appendedCount = appendedIds.length;
    }

    session.updatedAt = Date.now();
    await this.cacheSession(session);
    return this.formatWindowResponse(session, droppedCount, appendedCount);
  }

  /**
   * 30-Second Rule Reinforcement Learning Feedback Loop:
   * - Negative Reward (skip < 30s): lowers sub-genre/tempo affinities and immediately recalculates unplayed tail
   * - Positive Reward (>= 30s or completed): pulls active seed vector closer to played track's coordinates
   * - Neutral partial (< 30s without explicit skip): advances history without positive/negative RL drift
   */
  async applyPlaybackFeedback(input: {
    sessionId: string;
    trackId: string;
    listenedSec: number;
    completed: boolean;
    explicitlySkipped: boolean;
  }): Promise<FeedbackLoopResponse | null> {
    await this.ensureInitialized();
    const session = await this.getOrLoadSession(input.sessionId);
    if (!session) return null;

    if (!this.trackById.has(input.trackId)) {
      await this.refreshCatalog();
    }
    const feedbackTrack = this.trackById.get(input.trackId);
    if (!feedbackTrack) return null;

    const isNegativeSkip = input.explicitlySkipped && !input.completed && input.listenedSec < 30;
    const isPositivePlay = input.completed || input.listenedSec >= 30;

    let ruleApplied: FeedbackLoopResponse['ruleApplied'] = 'neutral_partial';
    let reward = 0;
    const pivotedAwayFrom: string[] = [];
    let recalculatedCount = 0;

    // Remove the track from upcoming queue and push into history so it does not repeat immediately
    const prevExplicitLen = session.explicitQueueIds.length;
    const prevRecLen = session.recommendedIds.length;
    session.explicitQueueIds = session.explicitQueueIds.filter((id) => id !== feedbackTrack.id);
    session.recommendedIds = session.recommendedIds.filter((id) => id !== feedbackTrack.id);
    const removedCount =
      (prevExplicitLen - session.explicitQueueIds.length) +
      (prevRecLen - session.recommendedIds.length);
    session.historyIds = [
      ...session.historyIds.filter((id) => id !== feedbackTrack.id),
      feedbackTrack.id,
    ].slice(-MAX_HISTORY_IDS);

    if (isNegativeSkip) {
      ruleApplied = 'skip_negative_lt30s';
      reward = -Number((1.0 - Math.min(29, input.listenedSec) / 45).toFixed(3));
      const learningRate = 0.42;

      // Penalize skipped sub-genres and moods immediately
      for (const genre of feedbackTrack.genres) {
        const key = genre.toLowerCase();
        pivotedAwayFrom.push(genre);
        const prev = Object.hasOwn(session.subgenreWeights, key) ? session.subgenreWeights[key] : 0;
        session.subgenreWeights[key] = Number(Math.max(-3.5, prev + reward * 1.4).toFixed(3));
      }
      for (const mood of feedbackTrack.moods) {
        const key = mood.toLowerCase();
        const prev = Object.hasOwn(session.subgenreWeights, key) ? session.subgenreWeights[key] : 0;
        session.subgenreWeights[key] = Number(Math.max(-2.5, prev + reward * 0.9).toFixed(3));
      }

      // Pivot seed vector away from skipped track's coordinates & adjust tempo bias away from its tempo
      const seedTrack = this.trackById.get(session.seedTrackId);
      const baseTempo = seedTrack?.audioAttributes.tempo ?? 0.5;
      const skippedTempoDiff = feedbackTrack.audioAttributes.tempo - baseTempo;
      if (Math.abs(skippedTempoDiff) > 0.05) {
        session.tempoBias = Number(
          Math.max(-1.5, Math.min(1.5, session.tempoBias - Math.sign(skippedTempoDiff) * 0.45)).toFixed(3),
        );
      }

      const shifted = session.seedVector.map((v, idx) => {
        const trackCoord = feedbackTrack.vector[idx] ?? 0;
        return Math.max(0.001, v - learningRate * trackCoord * 0.65);
      });
      session.seedVector = normalizeVector(shifted);

      // Recalculate the entire unplayed Autoplay queue window immediately
      const excludeIds = new Set<string>([
        ...session.historyIds,
        ...session.explicitQueueIds,
      ]);
      const targetLen = Math.max(15, session.recommendedIds.length);
      let recalculated = await this.get_similar_tracks(session.seedTrackId, targetLen, {
        excludeIds,
        seedVectorOverride: session.seedVector,
        subgenreWeights: session.subgenreWeights,
        tempoBias: session.tempoBias,
      });
      if (recalculated.length < Math.min(8, targetLen) && session.historyIds.length > 3) {
        const nonRecentExcludes = new Set<string>([
          ...session.historyIds.slice(-3),
          ...session.explicitQueueIds,
        ]);
        const recycled = await this.get_similar_tracks(session.seedTrackId, targetLen, {
          excludeIds: nonRecentExcludes,
          seedVectorOverride: session.seedVector,
          subgenreWeights: session.subgenreWeights,
          tempoBias: session.tempoBias,
        });
        if (recycled.length > recalculated.length) {
          recalculated = recycled;
        }
      }
      session.recommendedIds = recalculated.map((r) => r.track.id);
      recalculatedCount = session.recommendedIds.length;
    } else if (isPositivePlay) {
      ruleApplied = 'complete_positive_gte30s';
      reward = input.completed ? 1.0 : 0.75;
      const learningRate = 0.28 * reward;

      for (const genre of feedbackTrack.genres) {
        const key = genre.toLowerCase();
        const prev = Object.hasOwn(session.subgenreWeights, key) ? session.subgenreWeights[key] : 0;
        session.subgenreWeights[key] = Number(Math.min(3.5, prev + reward * 0.8).toFixed(3));
      }
      for (const mood of feedbackTrack.moods) {
        const key = mood.toLowerCase();
        const prev = Object.hasOwn(session.subgenreWeights, key) ? session.subgenreWeights[key] : 0;
        session.subgenreWeights[key] = Number(Math.min(2.5, prev + reward * 0.5).toFixed(3));
      }

      const shifted = session.seedVector.map((v, idx) => {
        const trackCoord = feedbackTrack.vector[idx] ?? 0;
        return v * (1 - learningRate) + trackCoord * learningRate;
      });
      session.seedVector = normalizeVector(shifted);
    }

    session.updatedAt = Date.now();
    await this.cacheSession(session);
    const window = this.formatWindowResponse(session, removedCount, recalculatedCount);
    return {
      ...window,
      ruleApplied,
      reward,
      pivotedAwayFrom,
      recalculatedCount,
    };
  }

  private formatWindowResponse(
    session: AutoplaySession,
    droppedCount: number,
    appendedCount: number,
  ): RollingQueueWindowResponse {
    const explicitQueue = session.explicitQueueIds
      .map((id) => this.trackById.get(id))
      .filter((t): t is IndexedTrack => t !== undefined);
    const autoplayQueue = session.recommendedIds
      .map((id) => this.trackById.get(id))
      .filter((t): t is IndexedTrack => t !== undefined);

    return {
      sessionId: session.sessionId,
      seedTrackId: session.seedTrackId,
      historyCount: session.historyIds.length,
      explicitQueue,
      autoplayQueue,
      totalUpcoming: explicitQueue.length + autoplayQueue.length,
      droppedCount,
      appendedCount,
      subgenreWeights: { ...session.subgenreWeights },
    };
  }
}

let globalQueueService: RollingQueueService | null = null;

export function getRollingQueueService(): RollingQueueService {
  if (!globalQueueService) {
    globalQueueService = new RollingQueueService();
  }
  return globalQueueService;
}

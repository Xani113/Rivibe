import { describe, it, expect, beforeEach, afterEach } from 'vitest';
import { NextRequest } from 'next/server';
import { createDb, createUser, createCloudPlaylist, type RiVibeDb } from '@/lib/db';
import { RollingQueueService } from './rollingQueueService';
import { SEED_TRACKS } from '@/lib/search/seedCatalog';
import { GET as queueSeedGet, POST as queueSeedPost } from '@/app/api/queue/seed/route';
import { POST as queueAdvancePost } from '@/app/api/queue/advance/route';
import { POST as queueFeedbackPost } from '@/app/api/queue/feedback/route';

describe('Autoplay Similarity & Endless Rolling Queue Engine', () => {
  let db: RiVibeDb;
  let service: RollingQueueService;

  beforeEach(async () => {
    db = await createDb(':memory:');
    service = new RollingQueueService(db);
  });

  afterEach(() => {
    db.close();
  });

  it('get_similar_tracks blends metadata, playlist co-occurrence, and audio vector coordinates', async () => {
    // Also create a user playlist containing Blinding Lights to verify user-playlist weighting
    const user = await createUser(db, {
      email: 'autoplay@rivibe.app',
      passwordHash: 'hash',
      displayName: 'AutoplayUser',
    });
    const blinding = SEED_TRACKS.find((t) => t.id === 'trk-blinding-lights')!;
    await createCloudPlaylist(db, user.id, {
      name: 'User Neon Mix',
      initialTrack: {
        ...blinding,
        audioUrl: null,
        source: 'youtube',
      },
    });
    await service.refreshCatalog();

    const similar = await service.get_similar_tracks('trk-blinding-lights', 30);
    expect(similar.length).toBeGreaterThanOrEqual(20);
    expect(similar[0]!.track.id).not.toBe('trk-blinding-lights');
    expect(similar[0]!.metadataScore).toBeGreaterThan(0);
    expect(similar[0]!.audioVectorScore).toBeGreaterThan(0.5);
    // Synthwave / Weeknd tracks must lead recommendations for Blinding Lights
    const topFiveIds = similar.slice(0, 5).map((s) => s.track.id);
    expect(topFiveIds.some((id) => ['trk-starboy', 'trk-save-your-tears', 'trk-nightcall'].includes(id))).toBe(true);
  });

  it('maintains an endless rolling window by dropping played tracks and appending 5-10 fresh items', async () => {
    const seeded = await service.seedSession({
      sessionId: 'sess-rolling-1',
      seedTrackId: 'trk-blinding-lights',
      explicitQueueIds: ['trk-starboy'],
      windowSize: 16,
    });
    expect(seeded.explicitQueue.map((t) => t.id)).toEqual(['trk-starboy']);
    expect(seeded.autoplayQueue.length).toBeGreaterThanOrEqual(14);

    // Simulate playing through the explicit queue and into the dynamic buffer until refill triggers
    let latest = seeded;
    for (let i = 0; i < 8; i++) {
      const nextTrack = latest.explicitQueue[0] ?? latest.autoplayQueue[0];
      expect(nextTrack).toBeDefined();
      const advanced = await service.advanceQueue({
        sessionId: 'sess-rolling-1',
        playedTrackId: nextTrack!.id,
        topUpMin: 8,
        windowSize: 20,
      });
      expect(advanced).not.toBeNull();
      latest = advanced!;
      expect(latest.droppedCount).toBeGreaterThanOrEqual(1);
    }

    // Queue remains deep and never empties
    expect(latest.totalUpcoming).toBeGreaterThanOrEqual(15);
    expect(latest.historyCount).toBeGreaterThanOrEqual(9);
  });

  it('30-Second Rule RL simulation: skipping at <30s alters upcoming queue items, >=30s anchors vector', async () => {
    const initial = await service.seedSession({
      sessionId: 'sess-rl-1',
      seedTrackId: 'trk-midnight-coding-lofi',
      windowSize: 15,
    });
    const beforeSkipIds = initial.autoplayQueue.map((t) => t.id);

    // Simulate skipping a high-energy rap workout track after 8 seconds (< 30s)
    const afterSkip = await service.applyPlaybackFeedback({
      sessionId: 'sess-rl-1',
      trackId: 'trk-lose-yourself',
      listenedSec: 8,
      completed: false,
      explicitlySkipped: true,
    });

    expect(afterSkip).not.toBeNull();
    expect(afterSkip!.ruleApplied).toBe('skip_negative_lt30s');
    expect(afterSkip!.reward).toBeLessThan(0);
    expect(afterSkip!.pivotedAwayFrom).toContain('Hip-Hop');
    expect(afterSkip!.subgenreWeights['hip-hop']).toBeLessThan(0);
    expect(afterSkip!.subgenreWeights['rap']).toBeLessThan(0);
    expect(afterSkip!.recalculatedCount).toBeGreaterThanOrEqual(14);
    // High-energy rap tracks must drop lower after early rap skip
    const rapIdx = afterSkip!.autoplayQueue.findIndex((t) => t.id === 'trk-till-i-collapse');
    expect(rapIdx === -1 || rapIdx > 8).toBe(true);

    // Positive 30s+ play feedback shifts seed vector toward lo-fi coding track
    const afterComplete = await service.applyPlaybackFeedback({
      sessionId: 'sess-rl-1',
      trackId: 'trk-warm-tape-study',
      listenedSec: 94,
      completed: true,
      explicitlySkipped: false,
    });
    expect(afterComplete!.ruleApplied).toBe('complete_positive_gte30s');
    expect(afterComplete!.reward).toBeGreaterThan(0);
    expect(afterComplete!.subgenreWeights['lo-fi']).toBeGreaterThan(0);
    expect(beforeSkipIds).not.toEqual(afterSkip!.autoplayQueue.map((t) => t.id));

    // Partial <30s transition without explicit skip stays neutral without positive reward drift
    const afterPartial = await service.applyPlaybackFeedback({
      sessionId: 'sess-rl-1',
      trackId: 'trk-starboy',
      listenedSec: 12,
      completed: false,
      explicitlySkipped: false,
    });
    expect(afterPartial!.ruleApplied).toBe('neutral_partial');
    expect(afterPartial!.reward).toBe(0);
  });

  it('handles /api/queue/seed, /api/queue/advance, and /api/queue/feedback HTTP routes end-to-end', async () => {
    const getSim = await queueSeedGet(
      new NextRequest('http://localhost:3001/api/queue/seed?seedTrackId=trk-blinding-lights&limit=20'),
    );
    expect(getSim.status).toBe(200);
    const simJson = (await getSim.json()) as { tracks: unknown[] };
    expect(simJson.tracks).toHaveLength(20);

    const postSeed = await queueSeedPost(
      new NextRequest('http://localhost:3001/api/queue/seed', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          sessionId: 'http-sess-1',
          seedTrackId: 'trk-blinding-lights',
          explicitQueueIds: ['trk-starboy'],
          windowSize: 20,
        }),
      }),
    );
    expect(postSeed.status).toBe(201);

    const postAdv = await queueAdvancePost(
      new NextRequest('http://localhost:3001/api/queue/advance', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ sessionId: 'http-sess-1', playedTrackId: 'trk-starboy' }),
      }),
    );
    expect(postAdv.status).toBe(200);

    const postFb = await queueFeedbackPost(
      new NextRequest('http://localhost:3001/api/queue/feedback', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          sessionId: 'http-sess-1',
          trackId: 'trk-get-lucky',
          listenedSec: 6,
          completed: false,
          explicitlySkipped: true,
        }),
      }),
    );
    expect(postFb.status).toBe(200);
    const fbJson = (await postFb.json()) as { ruleApplied: string; totalUpcoming: number };
    expect(fbJson.ruleApplied).toBe('skip_negative_lt30s');
    expect(fbJson.totalUpcoming).toBeGreaterThanOrEqual(15);
  });
});

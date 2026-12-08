import { describe, expect, it } from 'vitest';
import { createDb } from '../db';
import { JamService } from './jamService';
import type { CloudTrack } from '../types';

const SAMPLE_TRACK: CloudTrack = {
  id: 'yt-seed-1',
  title: 'Shaayar',
  artist: 'Seedhe Maut',
  album: 'Nayaab',
  artworkUrl: 'https://i.ytimg.com/vi/abc123/hqdefault.jpg',
  audioUrl: null,
  youtubeVideoId: 'abc123',
  streamType: 'youtube',
  durationSec: 215,
  genres: ['Hip-Hop'],
  moods: ['late-night'],
  source: 'youtube',
};

const GUEST_TRACK: CloudTrack = {
  id: 'yt-guest-99',
  title: 'Blinding Lights',
  artist: 'The Weeknd',
  album: 'After Hours',
  artworkUrl: 'https://i.ytimg.com/vi/xyz789/hqdefault.jpg',
  audioUrl: null,
  youtubeVideoId: 'xyz789',
  streamType: 'youtube',
  durationSec: 200,
  genres: ['Synthpop'],
  moods: ['workout'],
  source: 'youtube',
};

describe('JamService shared party queue', () => {
  it('creates a 6-char room code, accepts guest tracks, enforces host secret, and consumes contributions', async () => {
    const db = await createDb(':memory:');
    const jam = new JamService(() => db);

    const created = await jam.createSession({
      hostName: 'Manik',
      currentTrack: SAMPLE_TRACK,
      queue: [SAMPLE_TRACK],
    });
    expect(created.code).toMatch(/^[A-Z2-9]{6}$/);
    expect(created.hostSecret.length).toBeGreaterThanOrEqual(16);
    expect(created.session.currentTrack?.title).toBe('Shaayar');

    const added = await jam.contributeTrack(created.code, {
      guestName: 'Aarav',
      track: GUEST_TRACK,
    });
    expect(added).not.toBeNull();
    expect(added?.session.contributions).toHaveLength(1);
    expect(added?.contribution.guestName).toBe('Aarav');

    // Duplicate guest contribution is idempotent
    const dedup = await jam.contributeTrack(created.code, {
      guestName: 'Aarav',
      track: GUEST_TRACK,
    });
    expect(dedup?.session.contributions).toHaveLength(1);

    // Wrong host secret rejected cleanly
    const rejected = await jam.syncHostState(created.code, 'wrong-secret-0000', {
      currentTrack: SAMPLE_TRACK,
      queue: [SAMPLE_TRACK, GUEST_TRACK],
      consumedContributionIds: [added!.contribution.id],
    });
    expect(rejected.ok).toBe(false);
    if (!rejected.ok) expect(rejected.status).toBe(403);

    // Correct host secret consumes guest track into queue
    const synced = await jam.syncHostState(created.code, created.hostSecret, {
      currentTrack: SAMPLE_TRACK,
      queue: [SAMPLE_TRACK, GUEST_TRACK],
      consumedContributionIds: [added!.contribution.id],
    });
    expect(synced.ok).toBe(true);
    if (synced.ok) {
      expect(synced.session.contributions).toHaveLength(0);
      expect(synced.session.queue.map((t) => t.id)).toEqual(['yt-seed-1', 'yt-guest-99']);
    }

    const ended = await jam.endSession(created.code, created.hostSecret);
    expect(ended.ok).toBe(true);
    expect(await jam.getSession(created.code)).toBeNull();
    db.close();
  });
});

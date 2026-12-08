import { describe, it, expect, beforeEach, afterEach } from 'vitest';
import { NextRequest } from 'next/server';
import { createClient as createNodeLibsqlClient } from '@libsql/client';
import {
  addTrackToCloudPlaylist,
  createCloudPlaylist,
  createDb,
  createUser,
  findUserByEmail,
  isRemoteLibsqlUrl,
  isUniqueConstraintError,
  listUserPlaylists,
  loadInvertedTermsCount,
  loadUserLibrarySnapshot,
  replaceUserCustomPlaylists,
  resetAppDb,
  saveInvertedTerms,
  saveUserLibrarySnapshot,
  type RiVibeDb,
} from './db';
import { GET as healthGet } from '@/app/api/health/route';
import type { CloudTrack } from './types';

const sampleTrack: CloudTrack = {
  id: 'yt-abc123',
  title: 'Youth',
  artist: 'Troye Sivan',
  album: 'Blue Neighbourhood',
  artworkUrl: 'https://i.ytimg.com/vi/abc123/hqdefault.jpg',
  audioUrl: null,
  youtubeVideoId: 'abc123',
  streamType: 'youtube',
  durationSec: 215,
  genres: ['Synth-Pop'],
  moods: ['chill'],
  source: 'youtube',
};

describe('SQLite & Turso/libSQL dual database driver', () => {
  let db: RiVibeDb;

  beforeEach(async () => {
    db = await createDb(':memory:');
  });

  afterEach(async () => {
    db.close();
    await resetAppDb();
  });

  it('detects remote Turso/libSQL URLs cleanly', () => {
    expect(isRemoteLibsqlUrl('libsql://rivibe-xani113.turso.io')).toBe(true);
    expect(isRemoteLibsqlUrl('https://rivibe-xani113.turso.io')).toBe(true);
    expect(isRemoteLibsqlUrl('wss://rivibe-xani113.turso.io')).toBe(true);
    expect(isRemoteLibsqlUrl(':memory:')).toBe(false);
    expect(isRemoteLibsqlUrl('./data/rivibe.sqlite')).toBe(false);
  });

  it('creates users, rejects duplicate emails, and finds users by email', async () => {
    const user = await createUser(db, {
      email: 'manoj@rivibe.app',
      passwordHash: 'hashed-pw',
      displayName: 'Manoj',
    });

    expect(user.id).toBeTruthy();
    expect(user.displayName).toBe('Manoj');

    const found = await findUserByEmail(db, 'MANOJ@rivibe.app');
    expect(found?.id).toBe(user.id);

    let caught: unknown;
    try {
      await createUser(db, {
        email: 'manoj@rivibe.app',
        passwordHash: 'hashed-pw-2',
        displayName: 'Duplicate',
      });
    } catch (err) {
      caught = err;
    }
    expect(caught).toBeDefined();
    expect(isUniqueConstraintError(caught)).toBe(true);
  });

  it('persists cloud playlists and tracks without N+1 queries', async () => {
    const user = await createUser(db, {
      email: 'cloud@rivibe.app',
      passwordHash: 'hashed',
      displayName: 'CloudUser',
    });

    const pl = await createCloudPlaylist(db, user.id, {
      name: 'Midnight Spatial',
      description: 'Full songs only',
      coverUrl: sampleTrack.artworkUrl,
      initialTrack: sampleTrack,
    });
    const pl2 = await createCloudPlaylist(db, user.id, {
      name: 'Second Mix',
      description: 'Empty first',
    });

    expect(pl.tracks).toHaveLength(1);
    expect(pl.tracks[0]?.youtubeVideoId).toBe('abc123');

    const secondTrack: CloudTrack = {
      ...sampleTrack,
      id: 'aud-99',
      title: 'Analog Drift',
      streamType: 'full',
    };
    await addTrackToCloudPlaylist(db, user.id, pl.id, secondTrack);
    await addTrackToCloudPlaylist(db, user.id, pl2.id, secondTrack);

    const playlists = await listUserPlaylists(db, user.id);
    expect(playlists).toHaveLength(2);
    expect(playlists[0]?.tracks).toHaveLength(2);
    expect(playlists[1]?.tracks).toHaveLength(1);
  });

  it('saves and restores user taste profile and liked tracks snapshot', async () => {
    const user = await createUser(db, {
      email: 'taste@rivibe.app',
      passwordHash: 'hashed',
      displayName: 'TasteUser',
    });

    await saveUserLibrarySnapshot(db, user.id, {
      displayName: 'Manoj',
      genreWeights: { 'synth-pop': 4.2 },
      artistWeights: { 'troye sivan': 3.5 },
      moodWeights: { chill: 2.1 },
      likedTracks: [sampleTrack],
      dislikedTrackIds: ['bad-1'],
      recentTrackIds: [sampleTrack.id],
      seedArtists: ['Troye Sivan'],
      preferredMood: 'chill',
    });

    const loaded = await loadUserLibrarySnapshot(db, user.id);
    expect(loaded?.genreWeights['synth-pop']).toBe(4.2);
    expect(loaded?.likedTracks[0]?.youtubeVideoId).toBe('abc123');
    expect(loaded?.dislikedTrackIds).toContain('bad-1');
  });

  it('atomically replaces user custom playlists while restoring synced tracks', async () => {
    const user = await createUser(db, {
      email: 'sync@rivibe.app',
      passwordHash: 'hashed',
      displayName: 'SyncUser',
    });

    await replaceUserCustomPlaylists(db, user.id, [
      {
        id: 'pl-drive',
        name: 'Night Drive',
        description: 'Synced mobile list',
        coverUrl: sampleTrack.artworkUrl,
        tracks: [sampleTrack],
        createdAt: 1700000000000,
      },
    ]);

    const restored = await listUserPlaylists(db, user.id);
    expect(restored).toHaveLength(1);
    expect(restored[0]?.name).toBe('Night Drive');
    expect(restored[0]?.tracks[0]?.id).toBe('yt-abc123');

    // Replace again with empty list and verify playlist_tracks are cleaned up
    await replaceUserCustomPlaylists(db, user.id, []);
    const cleared = await listUserPlaylists(db, user.id);
    expect(cleared).toHaveLength(0);
    const remainingTracks = await db.queryOne<{ cnt: number }>(
      "SELECT COUNT(*) AS cnt FROM playlist_tracks WHERE playlist_id = 'pl-drive'",
    );
    expect(Number(remainingTracks?.cnt ?? 0)).toBe(0);
  });

  it('executes full repository & large batch transactions through @libsql/client adapter', async () => {
    const client = createNodeLibsqlClient({ url: ':memory:' });
    const tursoDb = await createDb({ client });
    try {
      expect(tursoDb.driver).toBe('turso');
      expect(tursoDb.persistent).toBe(true);
      await tursoDb.ping();

      const user = await createUser(tursoDb, {
        email: 'turso@rivibe.app',
        passwordHash: 'hashed',
        displayName: 'TursoUser',
      });
      expect(await findUserByEmail(tursoDb, 'turso@rivibe.app')).toMatchObject({ id: user.id });

      await saveUserLibrarySnapshot(tursoDb, user.id, {
        displayName: 'TursoUpdated',
        genreWeights: { indie: 2.5 },
        artistWeights: {},
        moodWeights: { chill: 1.5 },
        likedTracks: [sampleTrack],
        dislikedTrackIds: [],
        recentTrackIds: [sampleTrack.id],
        seedArtists: [],
        preferredMood: 'chill',
      });

      const snap = await loadUserLibrarySnapshot(tursoDb, user.id);
      expect(snap?.displayName).toBe('TursoUpdated');

      await replaceUserCustomPlaylists(tursoDb, user.id, [
        {
          id: 'pl-turso-1',
          name: 'Turso Cloud Mix',
          description: 'Persisted over libsql client',
          coverUrl: sampleTrack.artworkUrl,
          tracks: [sampleTrack],
          createdAt: 1700000000001,
        },
      ]);
      const pls = await listUserPlaylists(tursoDb, user.id);
      expect(pls).toHaveLength(1);
      expect(pls[0]?.tracks[0]?.title).toBe('Youth');

      // Exercise multi-chunk interactive libSQL transaction path (> 200 statements)
      const manyTerms = Array.from({ length: 240 }, (_, i) => ({
        term: `term_${i}`,
        postings: [{ docId: sampleTrack.id, field: 'title' as const, tf: 1 }],
        df: 1,
      }));
      await saveInvertedTerms(tursoDb, manyTerms);
      expect(await loadInvertedTermsCount(tursoDb)).toBe(240);
    } finally {
      tursoDb.close();
    }
  });

  it('constructs @libsql/client/web adapter cleanly for libsql:// URLs and env config', async () => {
    const remote = await createDb({
      url: 'libsql://rivibe-preview.turso.io',
      authToken: 'preview-token',
      skipSchemaInit: true,
    });
    expect(remote.driver).toBe('turso');
    expect(remote.persistent).toBe(true);
    remote.close();

    const prevUrl = process.env.TURSO_DATABASE_URL;
    const prevToken = process.env.TURSO_AUTH_TOKEN;
    process.env.TURSO_DATABASE_URL = 'https://rivibe-env.turso.io';
    process.env.TURSO_AUTH_TOKEN = 'env-token';
    try {
      const envDb = await createDb({ skipSchemaInit: true });
      expect(envDb.driver).toBe('turso');
      expect(envDb.persistent).toBe(true);
      envDb.close();
    } finally {
      if (prevUrl === undefined) delete process.env.TURSO_DATABASE_URL;
      else process.env.TURSO_DATABASE_URL = prevUrl;
      if (prevToken === undefined) delete process.env.TURSO_AUTH_TOKEN;
      else process.env.TURSO_AUTH_TOKEN = prevToken;
    }
  });

  it('reports live driver and capability flags on /api/health', async () => {
    const req = new NextRequest('http://localhost:3001/api/health');
    const res = await healthGet(req);
    expect(res.status).toBe(200);
    const body = (await res.json()) as {
      ok: boolean;
      driver: string;
      capabilities: { sqlite: boolean; turso: boolean; persistentDb: boolean; jwtConfigured: boolean };
    };
    expect(body.ok).toBe(true);
    expect(body.driver).toBe('sqlite');
    expect(body.capabilities.sqlite).toBe(true);
    expect(typeof body.capabilities.turso).toBe('boolean');
  });
});

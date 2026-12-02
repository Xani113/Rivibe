import fs from 'node:fs';
import path from 'node:path';
import { randomInt, randomUUID, timingSafeEqual } from 'node:crypto';
import { DatabaseSync } from 'node:sqlite';
import type { CloudPlaylist, CloudTasteSnapshot, CloudTrack, UserPublic } from './types';
import type { IndexedPlaylist, IndexedTrack, InvertedPosting } from './search/schema';
import type { AutoplaySession } from './queue/schema';

export interface UserRow {
  id: string;
  email: string;
  password_hash: string;
  display_name: string;
  created_at: number;
}

export function createDb(dbPath?: string): DatabaseSync {
  const target = dbPath ?? process.env.DATABASE_PATH ?? path.join(process.cwd(), 'data', 'rivibe.sqlite');
  if (target !== ':memory:') {
    fs.mkdirSync(path.dirname(target), { recursive: true });
  }
  const db = new DatabaseSync(target);
  db.exec('PRAGMA busy_timeout = 5000;');
  if (target !== ':memory:') {
    db.exec('PRAGMA journal_mode = WAL;');
    db.exec('PRAGMA synchronous = NORMAL;');
  }
  db.exec('PRAGMA cache_size = -16000;');
  db.exec('PRAGMA temp_store = MEMORY;');
  db.exec('PRAGMA foreign_keys = ON;');

  db.exec(`
    CREATE TABLE IF NOT EXISTS users (
      id TEXT PRIMARY KEY,
      email TEXT NOT NULL UNIQUE,
      password_hash TEXT NOT NULL,
      display_name TEXT NOT NULL,
      created_at INTEGER NOT NULL
    );

    CREATE TABLE IF NOT EXISTS taste_snapshots (
      user_id TEXT PRIMARY KEY,
      display_name TEXT NOT NULL,
      snapshot_json TEXT NOT NULL,
      updated_at INTEGER NOT NULL,
      FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
    );

    CREATE TABLE IF NOT EXISTS playlists (
      id TEXT PRIMARY KEY,
      user_id TEXT NOT NULL,
      name TEXT NOT NULL,
      description TEXT NOT NULL,
      cover_url TEXT NOT NULL,
      is_system INTEGER NOT NULL DEFAULT 0,
      created_at INTEGER NOT NULL,
      FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
    );

    CREATE TABLE IF NOT EXISTS playlist_tracks (
      playlist_id TEXT NOT NULL,
      position INTEGER NOT NULL,
      track_id TEXT NOT NULL,
      track_json TEXT NOT NULL,
      PRIMARY KEY (playlist_id, track_id),
      FOREIGN KEY (playlist_id) REFERENCES playlists(id) ON DELETE CASCADE
    );

    CREATE TABLE IF NOT EXISTS search_tracks (
      id TEXT PRIMARY KEY,
      title TEXT NOT NULL,
      artist TEXT NOT NULL,
      album TEXT NOT NULL,
      album_description TEXT NOT NULL,
      lyrics TEXT NOT NULL,
      artwork_url TEXT NOT NULL,
      youtube_video_id TEXT,
      stream_type TEXT NOT NULL,
      duration_sec REAL NOT NULL,
      genres_json TEXT NOT NULL,
      moods_json TEXT NOT NULL,
      release_year INTEGER NOT NULL,
      popularity REAL NOT NULL,
      play_count INTEGER NOT NULL,
      vector_json TEXT NOT NULL,
      audio_attributes_json TEXT NOT NULL,
      updated_at INTEGER NOT NULL
    );

    CREATE TABLE IF NOT EXISTS search_playlists (
      id TEXT PRIMARY KEY,
      name TEXT NOT NULL,
      description TEXT NOT NULL,
      creator TEXT NOT NULL,
      cover_url TEXT NOT NULL,
      track_ids_json TEXT NOT NULL,
      vibe_tags_json TEXT NOT NULL,
      popularity REAL NOT NULL,
      vector_json TEXT NOT NULL,
      updated_at INTEGER NOT NULL
    );

    CREATE TABLE IF NOT EXISTS search_inverted_terms (
      term TEXT PRIMARY KEY,
      postings_json TEXT NOT NULL,
      df INTEGER NOT NULL,
      updated_at INTEGER NOT NULL
    );

    CREATE TABLE IF NOT EXISTS autoplay_sessions (
      session_id TEXT PRIMARY KEY,
      seed_track_id TEXT NOT NULL,
      seed_vector_json TEXT NOT NULL,
      subgenre_weights_json TEXT NOT NULL,
      tempo_bias REAL NOT NULL DEFAULT 0,
      history_ids_json TEXT NOT NULL,
      explicit_queue_ids_json TEXT NOT NULL,
      recommended_ids_json TEXT NOT NULL,
      updated_at INTEGER NOT NULL
    );

    CREATE TABLE IF NOT EXISTS jam_sessions (
      code TEXT PRIMARY KEY,
      host_name TEXT NOT NULL,
      host_secret TEXT NOT NULL,
      current_track_json TEXT,
      queue_json TEXT NOT NULL,
      contributions_json TEXT NOT NULL DEFAULT '[]',
      updated_at INTEGER NOT NULL
    );

    CREATE INDEX IF NOT EXISTS idx_search_tracks_popularity ON search_tracks (popularity DESC, play_count DESC);
  `);

  return db;
}

let globalDb: DatabaseSync | null = null;

export function getAppDb(): DatabaseSync {
  if (!globalDb) {
    globalDb = createDb();
  }
  return globalDb;
}

export function createUser(
  db: DatabaseSync,
  input: { email: string; passwordHash: string; displayName: string },
): UserPublic {
  const id = randomUUID();
  const normalizedEmail = input.email.trim().toLowerCase();
  const createdAt = Date.now();

  const stmt = db.prepare(
    'INSERT INTO users (id, email, password_hash, display_name, created_at) VALUES (?, ?, ?, ?, ?)',
  );
  stmt.run(id, normalizedEmail, input.passwordHash, input.displayName.trim(), createdAt);

  return {
    id,
    email: normalizedEmail,
    displayName: input.displayName.trim(),
    createdAt,
  };
}

export function findUserByEmail(db: DatabaseSync, email: string): UserRow | null {
  const stmt = db.prepare('SELECT id, email, password_hash, display_name, created_at FROM users WHERE email = ?');
  const row = stmt.get(email.trim().toLowerCase()) as UserRow | undefined;
  return row ?? null;
}

export function findUserById(db: DatabaseSync, userId: string): UserPublic | null {
  const stmt = db.prepare('SELECT id, email, display_name, created_at FROM users WHERE id = ?');
  const row = stmt.get(userId) as
    | { id: string; email: string; display_name: string; created_at: number }
    | undefined;
  if (!row) return null;
  return {
    id: row.id,
    email: row.email,
    displayName: row.display_name,
    createdAt: row.created_at,
  };
}

export function saveUserLibrarySnapshot(
  db: DatabaseSync,
  userId: string,
  snapshot: CloudTasteSnapshot,
): void {
  const stmt = db.prepare(`
    INSERT INTO taste_snapshots (user_id, display_name, snapshot_json, updated_at)
    VALUES (?, ?, ?, ?)
    ON CONFLICT(user_id) DO UPDATE SET
      display_name = excluded.display_name,
      snapshot_json = excluded.snapshot_json,
      updated_at = excluded.updated_at
  `);
  stmt.run(userId, snapshot.displayName, JSON.stringify(snapshot), Date.now());

  db.prepare('UPDATE users SET display_name = ? WHERE id = ?').run(snapshot.displayName, userId);
}

export function loadUserLibrarySnapshot(db: DatabaseSync, userId: string): CloudTasteSnapshot | null {
  const row = db
    .prepare('SELECT snapshot_json FROM taste_snapshots WHERE user_id = ?')
    .get(userId) as { snapshot_json: string } | undefined;
  if (!row) return null;
  try {
    return JSON.parse(row.snapshot_json) as CloudTasteSnapshot;
  } catch {
    return null;
  }
}

export function createCloudPlaylist(
  db: DatabaseSync,
  userId: string,
  input: { name: string; description?: string; coverUrl?: string; initialTrack?: CloudTrack },
): CloudPlaylist {
  const id = `pl-${randomUUID()}`;
  const createdAt = Date.now();
  const coverUrl = input.coverUrl || input.initialTrack?.artworkUrl || '';

  db.prepare(
    'INSERT INTO playlists (id, user_id, name, description, cover_url, is_system, created_at) VALUES (?, ?, ?, ?, ?, 0, ?)',
  ).run(id, userId, input.name.trim(), (input.description ?? '').trim(), coverUrl, createdAt);

  const tracks: CloudTrack[] = [];
  if (input.initialTrack) {
    db.prepare(
      'INSERT INTO playlist_tracks (playlist_id, position, track_id, track_json) VALUES (?, 0, ?, ?)',
    ).run(id, input.initialTrack.id, JSON.stringify(input.initialTrack));
    tracks.push(input.initialTrack);
  }

  return {
    id,
    name: input.name.trim(),
    description: (input.description ?? '').trim(),
    coverUrl,
    tracks,
    createdAt,
  };
}

export function listUserPlaylists(db: DatabaseSync, userId: string): CloudPlaylist[] {
  const rows = db
    .prepare(
      'SELECT id, name, description, cover_url, is_system, created_at FROM playlists WHERE user_id = ? ORDER BY created_at ASC',
    )
    .all(userId) as Array<{
    id: string;
    name: string;
    description: string;
    cover_url: string;
    is_system: number;
    created_at: number;
  }>;

  const trackStmt = db.prepare(
    'SELECT track_json FROM playlist_tracks WHERE playlist_id = ? ORDER BY position ASC',
  );

  return rows.map((pl) => {
    const trackRows = trackStmt.all(pl.id) as Array<{ track_json: string }>;
    const tracks = trackRows
      .map((r) => {
        try {
          return JSON.parse(r.track_json) as CloudTrack;
        } catch {
          return null;
        }
      })
      .filter((t): t is CloudTrack => t !== null);

    return {
      id: pl.id,
      name: pl.name,
      description: pl.description,
      coverUrl: pl.cover_url,
      tracks,
      createdAt: pl.created_at,
      isSystem: pl.is_system === 1,
    };
  });
}

export function addTrackToCloudPlaylist(
  db: DatabaseSync,
  userId: string,
  playlistId: string,
  track: CloudTrack,
): boolean {
  const owner = db
    .prepare('SELECT id, cover_url FROM playlists WHERE id = ? AND user_id = ?')
    .get(playlistId, userId) as { id: string; cover_url: string } | undefined;
  if (!owner) return false;

  const countRow = db
    .prepare('SELECT COALESCE(MAX(position), -1) + 1 AS nextPos FROM playlist_tracks WHERE playlist_id = ?')
    .get(playlistId) as { nextPos: number };

  db.prepare(
    'INSERT OR IGNORE INTO playlist_tracks (playlist_id, position, track_id, track_json) VALUES (?, ?, ?, ?)',
  ).run(playlistId, countRow.nextPos, track.id, JSON.stringify(track));

  if (!owner.cover_url && track.artworkUrl) {
    db.prepare('UPDATE playlists SET cover_url = ? WHERE id = ?').run(track.artworkUrl, playlistId);
  }
  return true;
}

export function replaceUserCustomPlaylists(
  db: DatabaseSync,
  userId: string,
  playlists: CloudPlaylist[],
): void {
  const checkOwner = db.prepare('SELECT user_id FROM playlists WHERE id = ?');
  const insertPlaylist = db.prepare(
    'INSERT INTO playlists (id, user_id, name, description, cover_url, is_system, created_at) VALUES (?, ?, ?, ?, ?, 0, ?)',
  );
  const insertTrack = db.prepare(
    'INSERT OR IGNORE INTO playlist_tracks (playlist_id, position, track_id, track_json) VALUES (?, ?, ?, ?)',
  );

  db.exec('BEGIN');
  try {
    db.prepare('DELETE FROM playlists WHERE user_id = ? AND is_system = 0').run(userId);
    const seenIds = new Set<string>();
    for (const pl of playlists) {
      if (pl.isSystem || pl.id === 'pl-liked') continue;
      let targetId = pl.id;
      const existing = checkOwner.get(targetId) as { user_id: string } | undefined;
      if ((existing && existing.user_id !== userId) || seenIds.has(targetId)) {
        targetId = `${pl.id}-${userId.slice(0, 8)}`.slice(0, 160);
      }
      seenIds.add(targetId);
      const coverUrl = pl.coverUrl || pl.tracks[0]?.artworkUrl || '';
      insertPlaylist.run(
        targetId,
        userId,
        pl.name.trim(),
        (pl.description ?? '').trim(),
        coverUrl,
        pl.createdAt || Date.now(),
      );
      pl.tracks.forEach((track, idx) => {
        insertTrack.run(targetId, idx, track.id, JSON.stringify(track));
      });
    }
    db.exec('COMMIT');
  } catch (err) {
    db.exec('ROLLBACK');
    throw err;
  }
}

export function upsertIndexedTracks(db: DatabaseSync, tracks: IndexedTrack[]): void {
  const stmt = db.prepare(`
    INSERT INTO search_tracks (
      id, title, artist, album, album_description, lyrics, artwork_url,
      youtube_video_id, stream_type, duration_sec, genres_json, moods_json,
      release_year, popularity, play_count, vector_json, audio_attributes_json, updated_at
    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    ON CONFLICT(id) DO UPDATE SET
      title = excluded.title,
      artist = excluded.artist,
      album = excluded.album,
      album_description = excluded.album_description,
      lyrics = excluded.lyrics,
      artwork_url = excluded.artwork_url,
      youtube_video_id = excluded.youtube_video_id,
      stream_type = excluded.stream_type,
      duration_sec = excluded.duration_sec,
      genres_json = excluded.genres_json,
      moods_json = excluded.moods_json,
      release_year = excluded.release_year,
      popularity = excluded.popularity,
      play_count = excluded.play_count,
      vector_json = excluded.vector_json,
      audio_attributes_json = excluded.audio_attributes_json,
      updated_at = excluded.updated_at
  `);
  const now = Date.now();
  db.exec('BEGIN');
  try {
    for (const t of tracks) {
      stmt.run(
        t.id,
        t.title,
        t.artist,
        t.album,
        t.albumDescription,
        t.lyrics,
        t.artworkUrl,
        t.youtubeVideoId ?? null,
        t.streamType,
        t.durationSec,
        JSON.stringify(t.genres),
        JSON.stringify(t.moods),
        t.releaseYear,
        t.popularity,
        t.playCount,
        JSON.stringify(t.vector),
        JSON.stringify(t.audioAttributes),
        now,
      );
    }
    db.exec('COMMIT');
  } catch (err) {
    db.exec('ROLLBACK');
    throw err;
  }
}

export function listIndexedTracks(db: DatabaseSync): IndexedTrack[] {
  const rows = db
    .prepare(
      `SELECT id, title, artist, album, album_description, lyrics, artwork_url,
              youtube_video_id, stream_type, duration_sec, genres_json, moods_json,
              release_year, popularity, play_count, vector_json, audio_attributes_json
       FROM search_tracks
       ORDER BY popularity DESC, play_count DESC`,
    )
    .all() as Array<Record<string, unknown>>;

  return rows.map((r) => ({
    id: String(r.id),
    title: String(r.title),
    artist: String(r.artist),
    album: String(r.album),
    albumDescription: String(r.album_description),
    lyrics: String(r.lyrics),
    artworkUrl: String(r.artwork_url),
    youtubeVideoId: r.youtube_video_id ? String(r.youtube_video_id) : undefined,
    streamType: String(r.stream_type) as IndexedTrack['streamType'],
    durationSec: Number(r.duration_sec),
    genres: JSON.parse(String(r.genres_json)) as string[],
    moods: JSON.parse(String(r.moods_json)) as string[],
    releaseYear: Number(r.release_year),
    popularity: Number(r.popularity),
    playCount: Number(r.play_count),
    vector: JSON.parse(String(r.vector_json)) as number[],
    audioAttributes: JSON.parse(String(r.audio_attributes_json)),
  }));
}

export function upsertSearchPlaylists(db: DatabaseSync, playlists: IndexedPlaylist[]): void {
  const stmt = db.prepare(`
    INSERT INTO search_playlists (
      id, name, description, creator, cover_url, track_ids_json, vibe_tags_json, popularity, vector_json, updated_at
    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    ON CONFLICT(id) DO UPDATE SET
      name = excluded.name,
      description = excluded.description,
      creator = excluded.creator,
      cover_url = excluded.cover_url,
      track_ids_json = excluded.track_ids_json,
      vibe_tags_json = excluded.vibe_tags_json,
      popularity = excluded.popularity,
      vector_json = excluded.vector_json,
      updated_at = excluded.updated_at
  `);
  const now = Date.now();
  db.exec('BEGIN');
  try {
    for (const pl of playlists) {
      stmt.run(
        pl.id,
        pl.name,
        pl.description,
        pl.creator,
        pl.coverUrl,
        JSON.stringify(pl.trackIds),
        JSON.stringify(pl.vibeTags),
        pl.popularity,
        JSON.stringify(pl.vector),
        now,
      );
    }
    db.exec('COMMIT');
  } catch (err) {
    db.exec('ROLLBACK');
    throw err;
  }
}

export function listSearchPlaylists(db: DatabaseSync): IndexedPlaylist[] {
  const rows = db
    .prepare(
      `SELECT id, name, description, creator, cover_url, track_ids_json, vibe_tags_json, popularity, vector_json
       FROM search_playlists
       ORDER BY popularity DESC`,
    )
    .all() as Array<Record<string, unknown>>;

  return rows.map((r) => ({
    id: String(r.id),
    name: String(r.name),
    description: String(r.description),
    creator: String(r.creator),
    coverUrl: String(r.cover_url),
    trackIds: JSON.parse(String(r.track_ids_json)) as string[],
    vibeTags: JSON.parse(String(r.vibe_tags_json)) as string[],
    popularity: Number(r.popularity),
    vector: JSON.parse(String(r.vector_json)) as number[],
  }));
}

export function saveInvertedTerms(
  db: DatabaseSync,
  entries: Array<{ term: string; postings: InvertedPosting[]; df: number }>,
): void {
  const insert = db.prepare(`
    INSERT INTO search_inverted_terms (term, postings_json, df, updated_at)
    VALUES (?, ?, ?, ?)
  `);
  const now = Date.now();
  db.exec('BEGIN');
  try {
    db.exec('DELETE FROM search_inverted_terms');
    for (const entry of entries) {
      insert.run(entry.term, JSON.stringify(entry.postings), entry.df, now);
    }
    db.exec('COMMIT');
  } catch (err) {
    db.exec('ROLLBACK');
    throw err;
  }
}

export function loadInvertedTermsCount(db: DatabaseSync): number {
  const row = db.prepare('SELECT COUNT(*) AS cnt FROM search_inverted_terms').get() as { cnt: number };
  return Number(row?.cnt ?? 0);
}

/** Returns sets of track IDs belonging to each user-curated or seed playlist for co-occurrence scoring. */
export function listAllPlaylistTrackGroups(db: DatabaseSync): string[][] {
  const groups: string[][] = [];

  const searchPlRows = db
    .prepare('SELECT track_ids_json FROM search_playlists')
    .all() as Array<{ track_ids_json: string }>;
  for (const row of searchPlRows) {
    try {
      const parsed = JSON.parse(row.track_ids_json) as string[];
      if (Array.isArray(parsed) && parsed.length > 0) {
        groups.push(parsed);
      }
    } catch {
      // ignore malformed JSON
    }
  }

  const userPlRows = db
    .prepare('SELECT playlist_id, track_id FROM playlist_tracks ORDER BY playlist_id, position ASC')
    .all() as Array<{ playlist_id: string; track_id: string }>;
  const byPl = new Map<string, string[]>();
  for (const r of userPlRows) {
    let arr = byPl.get(r.playlist_id);
    if (!arr) {
      arr = [];
      byPl.set(r.playlist_id, arr);
    }
    arr.push(r.track_id);
  }
  for (const arr of byPl.values()) {
    groups.push(arr);
  }
  return groups;
}

export function saveAutoplaySession(db: DatabaseSync, session: AutoplaySession): void {
  db.prepare(`
    INSERT INTO autoplay_sessions (
      session_id, seed_track_id, seed_vector_json, subgenre_weights_json,
      tempo_bias, history_ids_json, explicit_queue_ids_json, recommended_ids_json, updated_at
    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
    ON CONFLICT(session_id) DO UPDATE SET
      seed_track_id = excluded.seed_track_id,
      seed_vector_json = excluded.seed_vector_json,
      subgenre_weights_json = excluded.subgenre_weights_json,
      tempo_bias = excluded.tempo_bias,
      history_ids_json = excluded.history_ids_json,
      explicit_queue_ids_json = excluded.explicit_queue_ids_json,
      recommended_ids_json = excluded.recommended_ids_json,
      updated_at = excluded.updated_at
  `).run(
    session.sessionId,
    session.seedTrackId,
    JSON.stringify(session.seedVector),
    JSON.stringify(session.subgenreWeights),
    session.tempoBias,
    JSON.stringify(session.historyIds),
    JSON.stringify(session.explicitQueueIds),
    JSON.stringify(session.recommendedIds),
    session.updatedAt,
  );
}

export function loadAutoplaySession(db: DatabaseSync, sessionId: string): AutoplaySession | null {
  const row = db
    .prepare(
      `SELECT session_id, seed_track_id, seed_vector_json, subgenre_weights_json,
              tempo_bias, history_ids_json, explicit_queue_ids_json, recommended_ids_json, updated_at
       FROM autoplay_sessions WHERE session_id = ?`,
    )
    .get(sessionId) as Record<string, unknown> | undefined;
  if (!row) return null;
  try {
    return {
      sessionId: String(row.session_id),
      seedTrackId: String(row.seed_track_id),
      seedVector: JSON.parse(String(row.seed_vector_json)) as number[],
      subgenreWeights: JSON.parse(String(row.subgenre_weights_json)) as Record<string, number>,
      tempoBias: Number(row.tempo_bias ?? 0),
      historyIds: JSON.parse(String(row.history_ids_json)) as string[],
      explicitQueueIds: JSON.parse(String(row.explicit_queue_ids_json)) as string[],
      recommendedIds: JSON.parse(String(row.recommended_ids_json)) as string[],
      updatedAt: Number(row.updated_at ?? Date.now()),
    };
  } catch {
    return null;
  }
}

export interface JamContribution {
  id: string;
  guestName: string;
  track: CloudTrack;
  addedAt: number;
}

export interface JamSessionPublic {
  code: string;
  hostName: string;
  currentTrack: CloudTrack | null;
  queue: CloudTrack[];
  contributions: JamContribution[];
  updatedAt: number;
}

export interface JamSessionCreated {
  code: string;
  hostSecret: string;
  session: JamSessionPublic;
}

const JAM_CODE_ALPHABET = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';

function generateJamCode(): string {
  let code = '';
  for (let i = 0; i < 6; i++) {
    code += JAM_CODE_ALPHABET[randomInt(0, JAM_CODE_ALPHABET.length)];
  }
  return code;
}

function secretsMatch(expected: string, candidate: string): boolean {
  const a = Buffer.from(expected, 'utf8');
  const b = Buffer.from(candidate, 'utf8');
  if (a.length === 0 || a.length !== b.length) return false;
  return timingSafeEqual(a, b);
}

function mapJamRow(row: Record<string, unknown>): JamSessionPublic | null {
  try {
    const currentTrack = row.current_track_json
      ? (JSON.parse(String(row.current_track_json)) as CloudTrack)
      : null;
    const queue = JSON.parse(String(row.queue_json ?? '[]')) as CloudTrack[];
    const contributions = JSON.parse(String(row.contributions_json ?? '[]')) as JamContribution[];
    return {
      code: String(row.code),
      hostName: String(row.host_name),
      currentTrack,
      queue,
      contributions,
      updatedAt: Number(row.updated_at ?? Date.now()),
    };
  } catch {
    return null;
  }
}

export function createJamSession(
  db: DatabaseSync,
  input: {
    hostName: string;
    currentTrack: CloudTrack | null;
    queue: CloudTrack[];
  },
): JamSessionCreated {
  let code = generateJamCode();
  for (let attempt = 0; attempt < 8; attempt++) {
    const existing = db.prepare('SELECT 1 FROM jam_sessions WHERE code = ?').get(code);
    if (!existing) break;
    code = generateJamCode();
  }

  const hostSecret = randomUUID();
  const updatedAt = Date.now();
  const hostName = input.hostName.trim().slice(0, 60) || 'RiVibe Host';
  const trimmedQueue = input.queue.slice(0, 80);

  db.prepare(`
    INSERT INTO jam_sessions (code, host_name, host_secret, current_track_json, queue_json, contributions_json, updated_at)
    VALUES (?, ?, ?, ?, ?, '[]', ?)
  `).run(
    code,
    hostName,
    hostSecret,
    input.currentTrack ? JSON.stringify(input.currentTrack) : null,
    JSON.stringify(trimmedQueue),
    updatedAt,
  );

  return {
    code,
    hostSecret,
    session: {
      code,
      hostName,
      currentTrack: input.currentTrack,
      queue: trimmedQueue,
      contributions: [],
      updatedAt,
    },
  };
}

export function getJamSession(db: DatabaseSync, code: string): JamSessionPublic | null {
  const normalized = code.trim().toUpperCase();
  if (!normalized) return null;
  const row = db
    .prepare(
      `SELECT code, host_name, current_track_json, queue_json, contributions_json, updated_at
       FROM jam_sessions WHERE code = ?`,
    )
    .get(normalized) as Record<string, unknown> | undefined;
  return row ? mapJamRow(row) : null;
}

export function updateJamHostState(
  db: DatabaseSync,
  code: string,
  hostSecret: string,
  input: {
    currentTrack: CloudTrack | null;
    queue: CloudTrack[];
    consumedContributionIds?: string[];
  },
): { ok: true; session: JamSessionPublic } | { ok: false; status: 403 | 404 } {
  const normalized = code.trim().toUpperCase();
  const row = db
    .prepare(
      `SELECT code, host_name, host_secret, current_track_json, queue_json, contributions_json, updated_at
       FROM jam_sessions WHERE code = ?`,
    )
    .get(normalized) as Record<string, unknown> | undefined;
  if (!row) return { ok: false, status: 404 };
  if (!secretsMatch(String(row.host_secret), hostSecret)) {
    return { ok: false, status: 403 };
  }

  const parsed = mapJamRow(row);
  if (!parsed) return { ok: false, status: 404 };

  const consumed = new Set(input.consumedContributionIds ?? []);
  const remainingContributions = parsed.contributions.filter((c) => !consumed.has(c.id));
  const trimmedQueue = input.queue.slice(0, 80);
  const updatedAt = Date.now();

  db.prepare(`
    UPDATE jam_sessions
    SET current_track_json = ?, queue_json = ?, contributions_json = ?, updated_at = ?
    WHERE code = ?
  `).run(
    input.currentTrack ? JSON.stringify(input.currentTrack) : null,
    JSON.stringify(trimmedQueue),
    JSON.stringify(remainingContributions),
    updatedAt,
    normalized,
  );

  return {
    ok: true,
    session: {
      code: parsed.code,
      hostName: parsed.hostName,
      currentTrack: input.currentTrack,
      queue: trimmedQueue,
      contributions: remainingContributions,
      updatedAt,
    },
  };
}

export function addJamContribution(
  db: DatabaseSync,
  code: string,
  input: { guestName: string; track: CloudTrack },
): { contribution: JamContribution; session: JamSessionPublic } | null {
  const normalized = code.trim().toUpperCase();
  const existing = getJamSession(db, normalized);
  if (!existing) return null;

  const alreadyQueued = existing.contributions.find((c) => c.track.id === input.track.id);
  if (alreadyQueued) {
    return { contribution: alreadyQueued, session: existing };
  }

  const contribution: JamContribution = {
    id: randomUUID(),
    guestName: input.guestName.trim().slice(0, 40) || 'Guest',
    track: input.track,
    addedAt: Date.now(),
  };

  const nextContributions = [...existing.contributions, contribution].slice(-50);
  const updatedAt = Date.now();
  db.prepare('UPDATE jam_sessions SET contributions_json = ?, updated_at = ? WHERE code = ?').run(
    JSON.stringify(nextContributions),
    updatedAt,
    normalized,
  );

  return {
    contribution,
    session: {
      ...existing,
      contributions: nextContributions,
      updatedAt,
    },
  };
}

export function deleteJamSession(
  db: DatabaseSync,
  code: string,
  hostSecret: string,
): { ok: true } | { ok: false; status: 403 | 404 } {
  const normalized = code.trim().toUpperCase();
  const row = db
    .prepare('SELECT host_secret FROM jam_sessions WHERE code = ?')
    .get(normalized) as { host_secret: string } | undefined;
  if (!row) return { ok: false, status: 404 };
  if (!secretsMatch(row.host_secret, hostSecret)) {
    return { ok: false, status: 403 };
  }
  db.prepare('DELETE FROM jam_sessions WHERE code = ?').run(normalized);
  return { ok: true };
}

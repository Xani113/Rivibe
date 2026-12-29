import fs from 'node:fs';
import path from 'node:path';
import { randomInt, randomUUID, timingSafeEqual } from 'node:crypto';
import type { DatabaseSync, SQLInputValue } from 'node:sqlite';
import { createClient, type Client, type InStatement, type Row } from '@libsql/client/web';
import type { CloudPlaylist, CloudTasteSnapshot, CloudTrack, UserPublic } from './types';
import type { IndexedPlaylist, IndexedTrack, InvertedPosting } from './search/schema';
import type { AutoplaySession } from './queue/schema';

export type DbDriverKind = 'turso' | 'sqlite';
export type SqlArg = null | string | number | bigint | Uint8Array;

export interface SqlStatement {
  sql: string;
  args?: SqlArg[];
}

export interface CreateDbOptions {
  url?: string;
  authToken?: string;
  path?: string;
  client?: Client;
  skipSchemaInit?: boolean;
}

/** Unified async database contract backed by Turso (`@libsql/client/web`) or local `node:sqlite`. */
export interface RiVibeDb {
  readonly driver: DbDriverKind;
  readonly persistent: boolean;
  queryAll<T = Record<string, unknown>>(sql: string, args?: SqlArg[]): Promise<T[]>;
  queryOne<T = Record<string, unknown>>(sql: string, args?: SqlArg[]): Promise<T | null>;
  execute(sql: string, args?: SqlArg[]): Promise<void>;
  batch(statements: SqlStatement[]): Promise<void>;
  ping(): Promise<void>;
  close(): void;
}

export interface UserRow {
  id: string;
  email: string;
  password_hash: string;
  display_name: string;
  created_at: number;
}

const REMOTE_LIBSQL_RE = /^(libsql|https?|wss?):\/\//i;
const MAX_LIBSQL_BATCH_SIZE = 200;

const SCHEMA_STATEMENTS: SqlStatement[] = [
  {
    sql: `CREATE TABLE IF NOT EXISTS users (
      id TEXT PRIMARY KEY,
      email TEXT NOT NULL UNIQUE,
      password_hash TEXT NOT NULL,
      display_name TEXT NOT NULL,
      created_at INTEGER NOT NULL
    )`,
  },
  {
    sql: `CREATE TABLE IF NOT EXISTS taste_snapshots (
      user_id TEXT PRIMARY KEY,
      display_name TEXT NOT NULL,
      snapshot_json TEXT NOT NULL,
      updated_at INTEGER NOT NULL,
      FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
    )`,
  },
  {
    sql: `CREATE TABLE IF NOT EXISTS playlists (
      id TEXT PRIMARY KEY,
      user_id TEXT NOT NULL,
      name TEXT NOT NULL,
      description TEXT NOT NULL,
      cover_url TEXT NOT NULL,
      is_system INTEGER NOT NULL DEFAULT 0,
      created_at INTEGER NOT NULL,
      FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
    )`,
  },
  {
    sql: `CREATE TABLE IF NOT EXISTS playlist_tracks (
      playlist_id TEXT NOT NULL,
      position INTEGER NOT NULL,
      track_id TEXT NOT NULL,
      track_json TEXT NOT NULL,
      PRIMARY KEY (playlist_id, track_id),
      FOREIGN KEY (playlist_id) REFERENCES playlists(id) ON DELETE CASCADE
    )`,
  },
  {
    sql: `CREATE TABLE IF NOT EXISTS search_tracks (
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
    )`,
  },
  {
    sql: `CREATE TABLE IF NOT EXISTS search_playlists (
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
    )`,
  },
  {
    sql: `CREATE TABLE IF NOT EXISTS search_inverted_terms (
      term TEXT PRIMARY KEY,
      postings_json TEXT NOT NULL,
      df INTEGER NOT NULL,
      updated_at INTEGER NOT NULL
    )`,
  },
  {
    sql: `CREATE TABLE IF NOT EXISTS autoplay_sessions (
      session_id TEXT PRIMARY KEY,
      seed_track_id TEXT NOT NULL,
      seed_vector_json TEXT NOT NULL,
      subgenre_weights_json TEXT NOT NULL,
      tempo_bias REAL NOT NULL DEFAULT 0,
      history_ids_json TEXT NOT NULL,
      explicit_queue_ids_json TEXT NOT NULL,
      recommended_ids_json TEXT NOT NULL,
      updated_at INTEGER NOT NULL
    )`,
  },
  {
    sql: `CREATE TABLE IF NOT EXISTS jam_sessions (
      code TEXT PRIMARY KEY,
      host_name TEXT NOT NULL,
      host_secret TEXT NOT NULL,
      current_track_json TEXT,
      queue_json TEXT NOT NULL,
      contributions_json TEXT NOT NULL DEFAULT '[]',
      updated_at INTEGER NOT NULL
    )`,
  },
  {
    sql: `CREATE INDEX IF NOT EXISTS idx_search_tracks_popularity ON search_tracks (popularity DESC, play_count DESC)`,
  },
];

export function isRemoteLibsqlUrl(value?: string | null): boolean {
  return Boolean(value && REMOTE_LIBSQL_RE.test(value.trim()));
}

export function isUniqueConstraintError(err: unknown): boolean {
  if (!err || typeof err !== 'object') return false;
  const record = err as { code?: unknown; extendedCode?: unknown; message?: unknown };
  const code = typeof record.code === 'string' ? record.code : '';
  const extCode = typeof record.extendedCode === 'string' ? record.extendedCode : '';
  const msg = typeof record.message === 'string' ? record.message : '';
  return (
    extCode === 'SQLITE_CONSTRAINT_UNIQUE' ||
    extCode === 'SQLITE_CONSTRAINT_PRIMARYKEY' ||
    code === 'SQLITE_CONSTRAINT_UNIQUE' ||
    msg.includes('UNIQUE constraint failed')
  );
}

function toSqliteArgs(args?: SqlArg[]): SQLInputValue[] {
  return (args ?? []) as SQLInputValue[];
}

function createSqliteAdapter(raw: DatabaseSync, persistent: boolean): RiVibeDb {
  return {
    driver: 'sqlite',
    persistent,
    async queryAll<T = Record<string, unknown>>(sql: string, args?: SqlArg[]): Promise<T[]> {
      return raw.prepare(sql).all(...toSqliteArgs(args)) as T[];
    },
    async queryOne<T = Record<string, unknown>>(sql: string, args?: SqlArg[]): Promise<T | null> {
      const row = raw.prepare(sql).get(...toSqliteArgs(args)) as T | undefined;
      return row ?? null;
    },
    async execute(sql: string, args?: SqlArg[]): Promise<void> {
      raw.prepare(sql).run(...toSqliteArgs(args));
    },
    async batch(statements: SqlStatement[]): Promise<void> {
      if (statements.length === 0) return;
      raw.exec('BEGIN');
      try {
        for (const s of statements) {
          raw.prepare(s.sql).run(...toSqliteArgs(s.args));
        }
        raw.exec('COMMIT');
      } catch (err) {
        try {
          raw.exec('ROLLBACK');
        } catch {
          // ignore rollback error when connection already aborted
        }
        throw err;
      }
    },
    async ping(): Promise<void> {
      raw.prepare('SELECT 1').get();
    },
    close(): void {
      raw.close();
    },
  };
}

function normalizeLibsqlRow<T>(columns: string[], row: Row): T {
  if (columns.length === 0) {
    return { ...row } as unknown as T;
  }
  const out: Record<string, unknown> = {};
  for (const col of columns) {
    out[col] = row[col];
  }
  return out as T;
}

/** Wraps an initialized `@libsql/client` instance behind the unified `RiVibeDb` interface. */
export function createLibsqlAdapter(
  client: Client,
  options?: { persistent?: boolean },
): RiVibeDb {
  const persistent = options?.persistent ?? true;
  return {
    driver: 'turso',
    persistent,
    async queryAll<T = Record<string, unknown>>(sql: string, args?: SqlArg[]): Promise<T[]> {
      const res = await client.execute({ sql, args: args ?? [] });
      return res.rows.map((row) => normalizeLibsqlRow<T>(res.columns, row));
    },
    async queryOne<T = Record<string, unknown>>(sql: string, args?: SqlArg[]): Promise<T | null> {
      const res = await client.execute({ sql, args: args ?? [] });
      const first = res.rows[0];
      return first ? normalizeLibsqlRow<T>(res.columns, first) : null;
    },
    async execute(sql: string, args?: SqlArg[]): Promise<void> {
      await client.execute({ sql, args: args ?? [] });
    },
    async batch(statements: SqlStatement[]): Promise<void> {
      if (statements.length === 0) return;
      const formatted: InStatement[] = statements.map((s) => ({
        sql: s.sql,
        args: s.args ?? [],
      }));
      if (formatted.length <= MAX_LIBSQL_BATCH_SIZE) {
        await client.batch(formatted, 'write');
        return;
      }
      const tx = await client.transaction('write');
      try {
        for (let i = 0; i < formatted.length; i += MAX_LIBSQL_BATCH_SIZE) {
          await tx.batch(formatted.slice(i, i + MAX_LIBSQL_BATCH_SIZE));
        }
        await tx.commit();
      } catch (err) {
        try {
          await tx.rollback();
        } catch {
          // ignore rollback error when already closed
        }
        throw err;
      } finally {
        tx.close();
      }
    },
    async ping(): Promise<void> {
      await client.execute('SELECT 1');
    },
    close(): void {
      client.close();
    },
  };
}

function stripEnvValue(value?: string | null): string {
  if (!value) return '';
  let trimmed = value.trim();
  if (
    trimmed.length >= 2 &&
    ((trimmed.startsWith('"') && trimmed.endsWith('"')) ||
      (trimmed.startsWith("'") && trimmed.endsWith("'")))
  ) {
    trimmed = trimmed.slice(1, -1).trim();
  }
  return trimmed;
}

function normalizeRemoteLibsqlUrl(value: string): string {
  return stripEnvValue(value).replace(/\/+$/, '');
}

function resolveDbConfig(targetOrOptions?: string | CreateDbOptions): {
  kind: DbDriverKind;
  remoteUrl?: string;
  authToken?: string;
  sqlitePath?: string;
  client?: Client;
  skipSchemaInit: boolean;
} {
  const options: CreateDbOptions =
    typeof targetOrOptions === 'string' ? { path: targetOrOptions } : (targetOrOptions ?? {});

  if (options.client) {
    return {
      kind: 'turso',
      client: options.client,
      skipSchemaInit: Boolean(options.skipSchemaInit),
    };
  }

  const explicitTarget = stripEnvValue(options.url) || stripEnvValue(options.path);
  const authToken =
    stripEnvValue(options.authToken) ||
    stripEnvValue(process.env.TURSO_AUTH_TOKEN ?? process.env.LIBSQL_AUTH_TOKEN) ||
    undefined;

  if (explicitTarget) {
    if (isRemoteLibsqlUrl(explicitTarget)) {
      return {
        kind: 'turso',
        remoteUrl: normalizeRemoteLibsqlUrl(explicitTarget),
        authToken,
        skipSchemaInit: Boolean(options.skipSchemaInit),
      };
    }
    return {
      kind: 'sqlite',
      sqlitePath: explicitTarget,
      skipSchemaInit: Boolean(options.skipSchemaInit),
    };
  }

  const envRemoteUrl =
    stripEnvValue(process.env.TURSO_DATABASE_URL ?? process.env.LIBSQL_DATABASE_URL) ||
    (isRemoteLibsqlUrl(stripEnvValue(process.env.DATABASE_URL))
      ? stripEnvValue(process.env.DATABASE_URL)
      : '');

  if (envRemoteUrl) {
    return {
      kind: 'turso',
      remoteUrl: normalizeRemoteLibsqlUrl(envRemoteUrl),
      authToken,
      skipSchemaInit: Boolean(options.skipSchemaInit),
    };
  }

  const isVercelRuntime = Boolean(process.env.VERCEL);
  const fallbackSqlitePath = isVercelRuntime
    ? path.join('/tmp', 'rivibe.sqlite')
    : path.join(process.cwd(), 'data', 'rivibe.sqlite');

  return {
    kind: 'sqlite',
    sqlitePath: process.env.DATABASE_PATH?.trim() || fallbackSqlitePath,
    skipSchemaInit: Boolean(options.skipSchemaInit),
  };
}

/**
 * Opens either a Turso remote database (when `TURSO_DATABASE_URL` or a remote URL is supplied)
 * or a local SQLite database via `node:sqlite`, ensuring schema tables exist.
 */
export async function createDb(targetOrOptions?: string | CreateDbOptions): Promise<RiVibeDb> {
  const resolved = resolveDbConfig(targetOrOptions);

  if (resolved.kind === 'turso') {
    const client =
      resolved.client ??
      createClient({
        url: resolved.remoteUrl!,
        authToken: resolved.authToken,
      });
    const adapter = createLibsqlAdapter(client, { persistent: true });
    if (!resolved.skipSchemaInit) {
      await adapter.batch(SCHEMA_STATEMENTS);
    }
    return adapter;
  }

  const target = resolved.sqlitePath ?? path.join(process.cwd(), 'data', 'rivibe.sqlite');
  if (target !== ':memory:') {
    fs.mkdirSync(path.dirname(target), { recursive: true });
  }
  const { DatabaseSync } = await import('node:sqlite');
  const raw = new DatabaseSync(target);
  raw.exec('PRAGMA busy_timeout = 5000;');
  if (target !== ':memory:') {
    raw.exec('PRAGMA journal_mode = WAL;');
    raw.exec('PRAGMA synchronous = NORMAL;');
  }
  raw.exec('PRAGMA cache_size = -16000;');
  raw.exec('PRAGMA temp_store = MEMORY;');
  raw.exec('PRAGMA foreign_keys = ON;');

  const persistent = target !== ':memory:' && !Boolean(process.env.VERCEL);
  const adapter = createSqliteAdapter(raw, persistent);
  if (!resolved.skipSchemaInit) {
    await adapter.batch(SCHEMA_STATEMENTS);
  }
  return adapter;
}

let globalDbPromise: Promise<RiVibeDb> | null = null;

export async function getAppDb(): Promise<RiVibeDb> {
  if (!globalDbPromise) {
    globalDbPromise = createDb().catch((err) => {
      globalDbPromise = null;
      throw err;
    });
  }
  return globalDbPromise;
}

export async function resetAppDb(): Promise<void> {
  const existing = globalDbPromise;
  globalDbPromise = null;
  if (existing) {
    try {
      const db = await existing;
      db.close();
    } catch {
      // ignore failed previous singleton
    }
  }
}

export async function createUser(
  db: RiVibeDb,
  input: { email: string; passwordHash: string; displayName: string },
): Promise<UserPublic> {
  const id = randomUUID();
  const normalizedEmail = input.email.trim().toLowerCase();
  const displayName = input.displayName.trim();
  const createdAt = Date.now();

  await db.execute(
    'INSERT INTO users (id, email, password_hash, display_name, created_at) VALUES (?, ?, ?, ?, ?)',
    [id, normalizedEmail, input.passwordHash, displayName, createdAt],
  );

  return {
    id,
    email: normalizedEmail,
    displayName,
    createdAt,
  };
}

export async function findUserByEmail(db: RiVibeDb, email: string): Promise<UserRow | null> {
  return db.queryOne<UserRow>(
    'SELECT id, email, password_hash, display_name, created_at FROM users WHERE email = ?',
    [email.trim().toLowerCase()],
  );
}

export async function findUserById(db: RiVibeDb, userId: string): Promise<UserPublic | null> {
  const row = await db.queryOne<{
    id: string;
    email: string;
    display_name: string;
    created_at: number;
  }>('SELECT id, email, display_name, created_at FROM users WHERE id = ?', [userId]);
  if (!row) return null;
  return {
    id: String(row.id),
    email: String(row.email),
    displayName: String(row.display_name),
    createdAt: Number(row.created_at),
  };
}

export async function saveUserLibrarySnapshot(
  db: RiVibeDb,
  userId: string,
  snapshot: CloudTasteSnapshot,
): Promise<void> {
  await db.batch([
    {
      sql: `
        INSERT INTO taste_snapshots (user_id, display_name, snapshot_json, updated_at)
        VALUES (?, ?, ?, ?)
        ON CONFLICT(user_id) DO UPDATE SET
          display_name = excluded.display_name,
          snapshot_json = excluded.snapshot_json,
          updated_at = excluded.updated_at
      `,
      args: [userId, snapshot.displayName, JSON.stringify(snapshot), Date.now()],
    },
    {
      sql: 'UPDATE users SET display_name = ? WHERE id = ?',
      args: [snapshot.displayName, userId],
    },
  ]);
}

export async function loadUserLibrarySnapshot(
  db: RiVibeDb,
  userId: string,
): Promise<CloudTasteSnapshot | null> {
  const row = await db.queryOne<{ snapshot_json: string }>(
    'SELECT snapshot_json FROM taste_snapshots WHERE user_id = ?',
    [userId],
  );
  if (!row) return null;
  try {
    return JSON.parse(String(row.snapshot_json)) as CloudTasteSnapshot;
  } catch {
    return null;
  }
}

export async function createCloudPlaylist(
  db: RiVibeDb,
  userId: string,
  input: { name: string; description?: string; coverUrl?: string; initialTrack?: CloudTrack },
): Promise<CloudPlaylist> {
  const id = `pl-${randomUUID()}`;
  const createdAt = Date.now();
  const coverUrl = input.coverUrl || input.initialTrack?.artworkUrl || '';
  const name = input.name.trim();
  const description = (input.description ?? '').trim();

  const statements: SqlStatement[] = [
    {
      sql: 'INSERT INTO playlists (id, user_id, name, description, cover_url, is_system, created_at) VALUES (?, ?, ?, ?, ?, 0, ?)',
      args: [id, userId, name, description, coverUrl, createdAt],
    },
  ];

  const tracks: CloudTrack[] = [];
  if (input.initialTrack) {
    statements.push({
      sql: 'INSERT INTO playlist_tracks (playlist_id, position, track_id, track_json) VALUES (?, 0, ?, ?)',
      args: [id, input.initialTrack.id, JSON.stringify(input.initialTrack)],
    });
    tracks.push(input.initialTrack);
  }

  await db.batch(statements);

  return {
    id,
    name,
    description,
    coverUrl,
    tracks,
    createdAt,
  };
}

export async function listUserPlaylists(db: RiVibeDb, userId: string): Promise<CloudPlaylist[]> {
  const rows = await db.queryAll<{
    id: string;
    name: string;
    description: string;
    cover_url: string;
    is_system: number;
    created_at: number;
  }>(
    'SELECT id, name, description, cover_url, is_system, created_at FROM playlists WHERE user_id = ? ORDER BY created_at ASC',
    [userId],
  );

  if (rows.length === 0) return [];

  const trackRows = await db.queryAll<{ playlist_id: string; track_json: string }>(
    `SELECT pt.playlist_id, pt.track_json
     FROM playlist_tracks pt
     INNER JOIN playlists p ON p.id = pt.playlist_id
     WHERE p.user_id = ?
     ORDER BY pt.playlist_id ASC, pt.position ASC`,
    [userId],
  );

  const tracksByPlaylist = new Map<string, CloudTrack[]>();
  for (const r of trackRows) {
    const pid = String(r.playlist_id);
    let list = tracksByPlaylist.get(pid);
    if (!list) {
      list = [];
      tracksByPlaylist.set(pid, list);
    }
    try {
      list.push(JSON.parse(String(r.track_json)) as CloudTrack);
    } catch {
      // skip malformed track JSON row
    }
  }

  return rows.map((pl) => ({
    id: String(pl.id),
    name: String(pl.name),
    description: String(pl.description),
    coverUrl: String(pl.cover_url),
    tracks: tracksByPlaylist.get(String(pl.id)) ?? [],
    createdAt: Number(pl.created_at),
    isSystem: Number(pl.is_system) === 1,
  }));
}

export async function addTrackToCloudPlaylist(
  db: RiVibeDb,
  userId: string,
  playlistId: string,
  track: CloudTrack,
): Promise<boolean> {
  const owner = await db.queryOne<{ id: string; cover_url: string }>(
    'SELECT id, cover_url FROM playlists WHERE id = ? AND user_id = ?',
    [playlistId, userId],
  );
  if (!owner) return false;

  const countRow = await db.queryOne<{ nextPos: number }>(
    'SELECT COALESCE(MAX(position), -1) + 1 AS nextPos FROM playlist_tracks WHERE playlist_id = ?',
    [playlistId],
  );

  const statements: SqlStatement[] = [
    {
      sql: 'INSERT OR IGNORE INTO playlist_tracks (playlist_id, position, track_id, track_json) VALUES (?, ?, ?, ?)',
      args: [playlistId, Number(countRow?.nextPos ?? 0), track.id, JSON.stringify(track)],
    },
  ];

  if (!owner.cover_url && track.artworkUrl) {
    statements.push({
      sql: 'UPDATE playlists SET cover_url = ? WHERE id = ?',
      args: [track.artworkUrl, playlistId],
    });
  }

  await db.batch(statements);
  return true;
}

export async function replaceUserCustomPlaylists(
  db: RiVibeDb,
  userId: string,
  playlists: CloudPlaylist[],
): Promise<void> {
  const customPlaylists = playlists.filter((pl) => !pl.isSystem && pl.id !== 'pl-liked');
  const candidateIds = [...new Set(customPlaylists.map((pl) => pl.id))];

  const existingOwnerById = new Map<string, string>();
  if (candidateIds.length > 0) {
    const placeholders = candidateIds.map(() => '?').join(', ');
    const ownerRows = await db.queryAll<{ id: string; user_id: string }>(
      `SELECT id, user_id FROM playlists WHERE id IN (${placeholders})`,
      candidateIds,
    );
    for (const row of ownerRows) {
      existingOwnerById.set(String(row.id), String(row.user_id));
    }
  }

  const statements: SqlStatement[] = [
    {
      sql: 'DELETE FROM playlist_tracks WHERE playlist_id IN (SELECT id FROM playlists WHERE user_id = ? AND is_system = 0)',
      args: [userId],
    },
    {
      sql: 'DELETE FROM playlists WHERE user_id = ? AND is_system = 0',
      args: [userId],
    },
  ];

  const seenIds = new Set<string>();
  for (const pl of customPlaylists) {
    let targetId = pl.id;
    const ownerId = existingOwnerById.get(targetId);
    if ((ownerId && ownerId !== userId) || seenIds.has(targetId)) {
      targetId = `${pl.id}-${userId.slice(0, 8)}`.slice(0, 160);
    }
    seenIds.add(targetId);

    const coverUrl = pl.coverUrl || pl.tracks[0]?.artworkUrl || '';
    statements.push({
      sql: 'INSERT INTO playlists (id, user_id, name, description, cover_url, is_system, created_at) VALUES (?, ?, ?, ?, ?, 0, ?)',
      args: [
        targetId,
        userId,
        pl.name.trim(),
        (pl.description ?? '').trim(),
        coverUrl,
        pl.createdAt || Date.now(),
      ],
    });
    pl.tracks.forEach((track, idx) => {
      statements.push({
        sql: 'INSERT OR IGNORE INTO playlist_tracks (playlist_id, position, track_id, track_json) VALUES (?, ?, ?, ?)',
        args: [targetId, idx, track.id, JSON.stringify(track)],
      });
    });
  }

  await db.batch(statements);
}

export async function upsertIndexedTracks(db: RiVibeDb, tracks: IndexedTrack[]): Promise<void> {
  if (tracks.length === 0) return;
  const now = Date.now();
  const sql = `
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
  `;

  await db.batch(
    tracks.map((t) => ({
      sql,
      args: [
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
      ],
    })),
  );
}

export async function listIndexedTracks(db: RiVibeDb): Promise<IndexedTrack[]> {
  const rows = await db.queryAll<Record<string, unknown>>(
    `SELECT id, title, artist, album, album_description, lyrics, artwork_url,
            youtube_video_id, stream_type, duration_sec, genres_json, moods_json,
            release_year, popularity, play_count, vector_json, audio_attributes_json
     FROM search_tracks
     ORDER BY popularity DESC, play_count DESC`,
  );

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

export async function upsertSearchPlaylists(
  db: RiVibeDb,
  playlists: IndexedPlaylist[],
): Promise<void> {
  if (playlists.length === 0) return;
  const now = Date.now();
  const sql = `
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
  `;

  await db.batch(
    playlists.map((pl) => ({
      sql,
      args: [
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
      ],
    })),
  );
}

export async function listSearchPlaylists(db: RiVibeDb): Promise<IndexedPlaylist[]> {
  const rows = await db.queryAll<Record<string, unknown>>(
    `SELECT id, name, description, creator, cover_url, track_ids_json, vibe_tags_json, popularity, vector_json
     FROM search_playlists
     ORDER BY popularity DESC`,
  );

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

export async function saveInvertedTerms(
  db: RiVibeDb,
  entries: Array<{ term: string; postings: InvertedPosting[]; df: number }>,
): Promise<void> {
  const now = Date.now();
  const statements: SqlStatement[] = [
    { sql: 'DELETE FROM search_inverted_terms' },
    ...entries.map((entry) => ({
      sql: `
        INSERT INTO search_inverted_terms (term, postings_json, df, updated_at)
        VALUES (?, ?, ?, ?)
      `,
      args: [entry.term, JSON.stringify(entry.postings), entry.df, now] as SqlArg[],
    })),
  ];
  await db.batch(statements);
}

export async function loadInvertedTermsCount(db: RiVibeDb): Promise<number> {
  const row = await db.queryOne<{ cnt: number }>(
    'SELECT COUNT(*) AS cnt FROM search_inverted_terms',
  );
  return Number(row?.cnt ?? 0);
}

/** Returns sets of track IDs belonging to each user-curated or seed playlist for co-occurrence scoring. */
export async function listAllPlaylistTrackGroups(db: RiVibeDb): Promise<string[][]> {
  const groups: string[][] = [];

  const [searchPlRows, userPlRows] = await Promise.all([
    db.queryAll<{ track_ids_json: string }>('SELECT track_ids_json FROM search_playlists'),
    db.queryAll<{ playlist_id: string; track_id: string }>(
      'SELECT playlist_id, track_id FROM playlist_tracks ORDER BY playlist_id, position ASC',
    ),
  ]);

  for (const row of searchPlRows) {
    try {
      const parsed = JSON.parse(String(row.track_ids_json)) as string[];
      if (Array.isArray(parsed) && parsed.length > 0) {
        groups.push(parsed);
      }
    } catch {
      // ignore malformed JSON
    }
  }

  const byPl = new Map<string, string[]>();
  for (const r of userPlRows) {
    const pid = String(r.playlist_id);
    let arr = byPl.get(pid);
    if (!arr) {
      arr = [];
      byPl.set(pid, arr);
    }
    arr.push(String(r.track_id));
  }
  for (const arr of byPl.values()) {
    groups.push(arr);
  }
  return groups;
}

export async function saveAutoplaySession(db: RiVibeDb, session: AutoplaySession): Promise<void> {
  await db.execute(
    `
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
    `,
    [
      session.sessionId,
      session.seedTrackId,
      JSON.stringify(session.seedVector),
      JSON.stringify(session.subgenreWeights),
      session.tempoBias,
      JSON.stringify(session.historyIds),
      JSON.stringify(session.explicitQueueIds),
      JSON.stringify(session.recommendedIds),
      session.updatedAt,
    ],
  );
}

export async function loadAutoplaySession(
  db: RiVibeDb,
  sessionId: string,
): Promise<AutoplaySession | null> {
  const row = await db.queryOne<Record<string, unknown>>(
    `SELECT session_id, seed_track_id, seed_vector_json, subgenre_weights_json,
            tempo_bias, history_ids_json, explicit_queue_ids_json, recommended_ids_json, updated_at
     FROM autoplay_sessions WHERE session_id = ?`,
    [sessionId],
  );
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

export async function createJamSession(
  db: RiVibeDb,
  input: {
    hostName: string;
    currentTrack: CloudTrack | null;
    queue: CloudTrack[];
  },
): Promise<JamSessionCreated> {
  let code = generateJamCode();
  for (let attempt = 0; attempt < 8; attempt++) {
    const existing = await db.queryOne('SELECT 1 AS present FROM jam_sessions WHERE code = ?', [
      code,
    ]);
    if (!existing) break;
    code = generateJamCode();
  }

  const hostSecret = randomUUID();
  const updatedAt = Date.now();
  const hostName = input.hostName.trim().slice(0, 60) || 'RiVibe Host';
  const trimmedQueue = input.queue.slice(0, 80);

  await db.execute(
    `
      INSERT INTO jam_sessions (code, host_name, host_secret, current_track_json, queue_json, contributions_json, updated_at)
      VALUES (?, ?, ?, ?, ?, '[]', ?)
    `,
    [
      code,
      hostName,
      hostSecret,
      input.currentTrack ? JSON.stringify(input.currentTrack) : null,
      JSON.stringify(trimmedQueue),
      updatedAt,
    ],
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

export async function getJamSession(db: RiVibeDb, code: string): Promise<JamSessionPublic | null> {
  const normalized = code.trim().toUpperCase();
  if (!normalized) return null;
  const row = await db.queryOne<Record<string, unknown>>(
    `SELECT code, host_name, current_track_json, queue_json, contributions_json, updated_at
     FROM jam_sessions WHERE code = ?`,
    [normalized],
  );
  return row ? mapJamRow(row) : null;
}

export async function updateJamHostState(
  db: RiVibeDb,
  code: string,
  hostSecret: string,
  input: {
    currentTrack: CloudTrack | null;
    queue: CloudTrack[];
    consumedContributionIds?: string[];
  },
): Promise<{ ok: true; session: JamSessionPublic } | { ok: false; status: 403 | 404 }> {
  const normalized = code.trim().toUpperCase();
  const row = await db.queryOne<Record<string, unknown>>(
    `SELECT code, host_name, host_secret, current_track_json, queue_json, contributions_json, updated_at
     FROM jam_sessions WHERE code = ?`,
    [normalized],
  );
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

  await db.execute(
    `
      UPDATE jam_sessions
      SET current_track_json = ?, queue_json = ?, contributions_json = ?, updated_at = ?
      WHERE code = ?
    `,
    [
      input.currentTrack ? JSON.stringify(input.currentTrack) : null,
      JSON.stringify(trimmedQueue),
      JSON.stringify(remainingContributions),
      updatedAt,
      normalized,
    ],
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

export async function addJamContribution(
  db: RiVibeDb,
  code: string,
  input: { guestName: string; track: CloudTrack },
): Promise<{ contribution: JamContribution; session: JamSessionPublic } | null> {
  const normalized = code.trim().toUpperCase();
  const existing = await getJamSession(db, normalized);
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
  await db.execute('UPDATE jam_sessions SET contributions_json = ?, updated_at = ? WHERE code = ?', [
    JSON.stringify(nextContributions),
    updatedAt,
    normalized,
  ]);

  return {
    contribution,
    session: {
      ...existing,
      contributions: nextContributions,
      updatedAt,
    },
  };
}

export async function deleteJamSession(
  db: RiVibeDb,
  code: string,
  hostSecret: string,
): Promise<{ ok: true } | { ok: false; status: 403 | 404 }> {
  const normalized = code.trim().toUpperCase();
  const row = await db.queryOne<{ host_secret: string }>(
    'SELECT host_secret FROM jam_sessions WHERE code = ?',
    [normalized],
  );
  if (!row) return { ok: false, status: 404 };
  if (!secretsMatch(String(row.host_secret), hostSecret)) {
    return { ok: false, status: 403 };
  }
  await db.execute('DELETE FROM jam_sessions WHERE code = ?', [normalized]);
  return { ok: true };
}

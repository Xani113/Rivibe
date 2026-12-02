import { z } from 'zod';

export const RegisterSchema = z.object({
  email: z.string().trim().email().max(180),
  password: z.string().min(8).max(128),
  displayName: z.string().trim().min(1).max(60),
});

export const LoginSchema = z.object({
  email: z.string().trim().email().max(180),
  password: z.string().min(1).max(128),
});

const isSafeHttpOrEmpty = (v: string) => {
  if (!v) return true;
  try {
    const parsed = new URL(v);
    return parsed.protocol === 'http:' || parsed.protocol === 'https:';
  } catch {
    return false;
  }
};

export const TrackSchema = z.object({
  id: z.string().min(1).max(200),
  title: z.string().min(1).max(240),
  artist: z.string().min(1).max(200),
  album: z.string().max(240).default('Single'),
  artworkUrl: z.string().max(1000).default(''),
  audioUrl: z.string().max(1000).nullable().default(null),
  youtubeVideoId: z.string().max(40).optional(),
  streamType: z.enum(['full', 'preview', 'youtube', 'none']),
  durationSec: z.number().min(0).max(86400).default(180),
  genres: z.array(z.string().max(60)).max(10).default([]),
  moods: z.array(z.string().max(60)).max(10).default([]),
  releaseYear: z.number().int().min(1900).max(2100).optional(),
  source: z.string().max(40).default('seed'),
  externalUrl: z.string().max(1000).optional(),
  popularity: z.number().min(0).max(100).optional(),
});

export const JamTrackSchema = TrackSchema.extend({
  artworkUrl: z
    .string()
    .max(1000)
    .refine(isSafeHttpOrEmpty, 'Invalid artwork URL scheme')
    .default(''),
  audioUrl: z
    .string()
    .max(1000)
    .refine(isSafeHttpOrEmpty, 'Invalid audio URL scheme')
    .nullable()
    .default(null),
  externalUrl: z
    .string()
    .max(1000)
    .refine(isSafeHttpOrEmpty, 'Invalid external URL scheme')
    .optional(),
});

export const CloudPlaylistSyncSchema = z.object({
  id: z.string().min(1).max(160),
  name: z.string().trim().min(1).max(120),
  description: z.string().trim().max(400).default(''),
  coverUrl: z.string().max(1000).default(''),
  tracks: z.array(TrackSchema).max(500).default([]),
  createdAt: z.number().int().optional(),
  isSystem: z.boolean().optional(),
});

export const SyncLibrarySchema = z.object({
  displayName: z.string().trim().min(1).max(60),
  genreWeights: z.record(z.string(), z.number()),
  artistWeights: z.record(z.string(), z.number()),
  moodWeights: z.record(z.string(), z.number()),
  likedTracks: z.array(TrackSchema).max(250),
  dislikedTrackIds: z.array(z.string().max(200)).max(200),
  recentTrackIds: z.array(z.string().max(200)).max(60),
  seedArtists: z.array(z.string().max(120)).max(30),
  preferredMood: z.string().max(40).default('all'),
  playlists: z.array(CloudPlaylistSyncSchema).max(100).optional(),
});

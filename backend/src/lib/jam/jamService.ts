import type { DatabaseSync } from 'node:sqlite';
import { z } from 'zod';
import {
  addJamContribution,
  createJamSession,
  deleteJamSession,
  getAppDb,
  getJamSession,
  updateJamHostState,
  type JamContribution,
  type JamSessionCreated,
  type JamSessionPublic,
} from '../db';
import { JamTrackSchema, TrackSchema } from '../validation';

export const CreateJamSchema = z.object({
  hostName: z.string().trim().min(1).max(60).default('RiVibe Host'),
  currentTrack: TrackSchema.nullable().default(null),
  queue: z.array(TrackSchema).max(80).default([]),
});

export const JamHostSyncSchema = z.object({
  hostSecret: z.string().min(8).max(120).optional(),
  currentTrack: TrackSchema.nullable().default(null),
  queue: z.array(TrackSchema).max(80).default([]),
  consumedContributionIds: z.array(z.string().max(120)).max(80).optional(),
});

export const JamContributeSchema = z.object({
  guestName: z.string().trim().min(1).max(40).default('Guest'),
  track: JamTrackSchema,
});

export class JamService {
  constructor(private readonly dbProvider: () => DatabaseSync = getAppDb) {}

  createSession(input: z.infer<typeof CreateJamSchema>): JamSessionCreated {
    return createJamSession(this.dbProvider(), {
      hostName: input.hostName,
      currentTrack: input.currentTrack,
      queue: input.queue,
    });
  }

  getSession(code: string): JamSessionPublic | null {
    return getJamSession(this.dbProvider(), code);
  }

  syncHostState(
    code: string,
    hostSecret: string,
    input: z.infer<typeof JamHostSyncSchema>,
  ): { ok: true; session: JamSessionPublic } | { ok: false; status: 403 | 404 } {
    return updateJamHostState(this.dbProvider(), code, hostSecret, {
      currentTrack: input.currentTrack,
      queue: input.queue,
      consumedContributionIds: input.consumedContributionIds,
    });
  }

  contributeTrack(
    code: string,
    input: z.infer<typeof JamContributeSchema>,
  ): { contribution: JamContribution; session: JamSessionPublic } | null {
    return addJamContribution(this.dbProvider(), code, {
      guestName: input.guestName,
      track: input.track,
    });
  }

  endSession(
    code: string,
    hostSecret: string,
  ): { ok: true } | { ok: false; status: 403 | 404 } {
    return deleteJamSession(this.dbProvider(), code, hostSecret);
  }
}

let defaultJamService: JamService | null = null;

export function getJamService(): JamService {
  if (!defaultJamService) {
    defaultJamService = new JamService(getAppDb);
  }
  return defaultJamService;
}

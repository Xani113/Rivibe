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
  type RiVibeDb,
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
  constructor(
    private readonly dbProvider: () => Promise<RiVibeDb> | RiVibeDb = getAppDb,
  ) {}

  async createSession(input: z.infer<typeof CreateJamSchema>): Promise<JamSessionCreated> {
    const db = await this.dbProvider();
    return createJamSession(db, {
      hostName: input.hostName,
      currentTrack: input.currentTrack,
      queue: input.queue,
    });
  }

  async getSession(code: string): Promise<JamSessionPublic | null> {
    const db = await this.dbProvider();
    return getJamSession(db, code);
  }

  async syncHostState(
    code: string,
    hostSecret: string,
    input: z.infer<typeof JamHostSyncSchema>,
  ): Promise<{ ok: true; session: JamSessionPublic } | { ok: false; status: 403 | 404 }> {
    const db = await this.dbProvider();
    return updateJamHostState(db, code, hostSecret, {
      currentTrack: input.currentTrack,
      queue: input.queue,
      consumedContributionIds: input.consumedContributionIds,
    });
  }

  async contributeTrack(
    code: string,
    input: z.infer<typeof JamContributeSchema>,
  ): Promise<{ contribution: JamContribution; session: JamSessionPublic } | null> {
    const db = await this.dbProvider();
    return addJamContribution(db, code, {
      guestName: input.guestName,
      track: input.track,
    });
  }

  async endSession(
    code: string,
    hostSecret: string,
  ): Promise<{ ok: true } | { ok: false; status: 403 | 404 }> {
    const db = await this.dbProvider();
    return deleteJamSession(db, code, hostSecret);
  }
}

let defaultJamService: JamService | null = null;

export function getJamService(): JamService {
  if (!defaultJamService) {
    defaultJamService = new JamService(getAppDb);
  }
  return defaultJamService;
}

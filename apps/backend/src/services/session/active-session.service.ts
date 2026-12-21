import crypto from 'crypto';
import { redis } from '../../config/redis';

const memorySessions = new Map<string, string>();
const KEY_PREFIX = 'auth:active-session:v1:';
const TTL_SECONDS = 30 * 24 * 60 * 60;

export function createSessionId(): string {
  return crypto.randomUUID();
}

export async function setActiveSession(userId: string, sid: string): Promise<void> {
  if (!userId || !sid) return;
  const key = `${KEY_PREFIX}${userId}`;
  memorySessions.set(userId, sid);
  if (redis && redis.status === 'ready') {
    try {
      await redis.set(key, sid, 'EX', TTL_SECONDS);
    } catch (err: any) {
      console.warn('[ActiveSession] Redis set warning:', err?.message);
    }
  }
}

export async function isSessionActive(userId: string, sid?: string): Promise<boolean> {
  if (!sid) return true;
  if (!userId) return false;
  let active: string | null = null;
  if (redis && redis.status === 'ready') {
    try {
      active = await redis.get(`${KEY_PREFIX}${userId}`);
    } catch {
      active = null;
    }
  }
  if (!active) {
    active = memorySessions.get(userId) ?? null;
  }
  if (!active) {
    // Re-hydrate after an ephemeral restart for a still-valid signed token.
    await setActiveSession(userId, sid);
    return true;
  }
  return active === sid;
}

export async function clearActiveSession(userId: string, sid?: string): Promise<void> {
  if (!userId) return;
  const cur = memorySessions.get(userId);
  if (!sid || cur === sid) memorySessions.delete(userId);
  if (redis && redis.status === 'ready') {
    try {
      if (!sid) {
        await redis.del(`${KEY_PREFIX}${userId}`);
      } else {
        const curRedis = await redis.get(`${KEY_PREFIX}${userId}`);
        if (curRedis === sid) await redis.del(`${KEY_PREFIX}${userId}`);
      }
    } catch (_) {}
  }
}

export function __clearActiveSessionsForTest(): void {
  memorySessions.clear();
}

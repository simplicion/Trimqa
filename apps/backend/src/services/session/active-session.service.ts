import crypto from 'crypto';
import { redis } from '../../config/redis';

const memorySessions = new Map<string, string[]>();
const revokedSessions = new Set<string>();
const revokedBeforeMap = new Map<string, number>();
const KEY_PREFIX = 'auth:active-sessions:v2:';
const LEGACY_KEY_PREFIX = 'auth:active-session:v1:';
const REVOKED_KEY_PREFIX = 'auth:revoked-sid:v1:';
const REVOKED_BEFORE_PREFIX = 'auth:revoked-before:v1:';
const TTL_SECONDS = 365 * 24 * 60 * 60;
const MAX_SESSIONS_PER_USER = 25;

export function createSessionId(): string {
  return crypto.randomUUID();
}

function normalizeSidList(list: string[], sidToAppend?: string): string[] {
  const deduped = list.filter((s) => s && s !== sidToAppend);
  if (sidToAppend) deduped.push(sidToAppend);
  if (deduped.length > MAX_SESSIONS_PER_USER) {
    return deduped.slice(deduped.length - MAX_SESSIONS_PER_USER);
  }
  return deduped;
}

async function readSessionList(userId: string): Promise<string[]> {
  let list: string[] | null = null;
  if (redis && redis.status === 'ready') {
    try {
      const raw = await redis.get(`${KEY_PREFIX}${userId}`);
      if (raw) {
        const parsed = JSON.parse(raw);
        if (Array.isArray(parsed)) {
          list = parsed.filter((x) => typeof x === 'string' && x.length > 0);
        }
      }
      if (!list) {
        const legacy = await redis.get(`${LEGACY_KEY_PREFIX}${userId}`);
        if (legacy) list = [legacy];
      }
    } catch {
      list = null;
    }
  }
  if (!list) {
    list = memorySessions.get(userId) ?? [];
  }
  return list;
}

async function writeSessionList(userId: string, list: string[]): Promise<void> {
  if (list.length === 0) {
    memorySessions.delete(userId);
    if (redis && redis.status === 'ready') {
      try {
        await redis.del(`${KEY_PREFIX}${userId}`, `${LEGACY_KEY_PREFIX}${userId}`);
      } catch (_) {}
    }
    return;
  }
  memorySessions.set(userId, list);
  if (redis && redis.status === 'ready') {
    try {
      await redis.set(`${KEY_PREFIX}${userId}`, JSON.stringify(list), 'EX', TTL_SECONDS);
    } catch (err: any) {
      console.warn('[ActiveSession] Redis set warning:', err?.message);
    }
  }
}

async function isSidRevoked(sid: string): Promise<boolean> {
  if (revokedSessions.has(sid)) return true;
  if (redis && redis.status === 'ready') {
    try {
      const val = await redis.get(`${REVOKED_KEY_PREFIX}${sid}`);
      if (val) return true;
    } catch (_) {}
  }
  return false;
}

async function markSidRevoked(sid: string): Promise<void> {
  revokedSessions.add(sid);
  if (revokedSessions.size > 10000) {
    const first = revokedSessions.values().next().value;
    if (first) revokedSessions.delete(first);
  }
  if (redis && redis.status === 'ready') {
    try {
      await redis.set(`${REVOKED_KEY_PREFIX}${sid}`, '1', 'EX', TTL_SECONDS);
    } catch (_) {}
  }
}

/**
 * Registers or refreshes an active session for a user without invalidating their other devices.
 */
export async function setActiveSession(userId: string, sid: string): Promise<void> {
  if (!userId || !sid) return;
  const current = await readSessionList(userId);
  const next = normalizeSidList(current, sid);
  await writeSessionList(userId, next);
}

async function readRevokedBeforeSec(userId: string): Promise<number> {
  const mem = revokedBeforeMap.get(userId) || 0;
  if (redis && redis.status === 'ready') {
    try {
      const raw = await redis.get(`${REVOKED_BEFORE_PREFIX}${userId}`);
      const num = raw ? Number(raw) : 0;
      if (Number.isFinite(num) && num > mem) {
        revokedBeforeMap.set(userId, num);
        return num;
      }
    } catch {}
  }
  return mem;
}

/**
 * Checks whether a session ID is active for the user.
 * Enforces explicit logout/password-reset revocation durably without re-hydrating unknown/revoked SIDs.
 */
export async function isSessionActive(userId: string, sid?: string, tokenIatSec?: number): Promise<boolean> {
  if (!sid) {
    if (userId && typeof tokenIatSec === 'number') {
      const cutoff = await readRevokedBeforeSec(userId);
      if (cutoff > 0 && tokenIatSec <= cutoff) return false;
    }
    return true;
  }
  if (!userId) return false;
  if (await isSidRevoked(sid)) return false;

  const cutoff = await readRevokedBeforeSec(userId);
  if (cutoff > 0 && (typeof tokenIatSec !== 'number' || tokenIatSec <= cutoff)) {
    return false;
  }

  const list = await readSessionList(userId);
  if (list.length > 0) {
    return list.includes(sid);
  }

  // When Redis has been restarted/evicted or memory store was empty, disallow unknown sids
  // unless no Redis session list exists AND this process isn't tracking any sessions for this user.
  // Rejecting unregistered sids when Redis is ready closes revoked-session rehydration attacks.
  if (redis && redis.status === 'ready') {
    return false;
  }
  return memorySessions.has(userId) ? false : cutoff === 0;
}

export async function clearActiveSession(userId: string, sid?: string): Promise<void> {
  if (!userId) return;
  if (!sid) {
    const nowSec = Math.floor(Date.now() / 1000);
    revokedBeforeMap.set(userId, nowSec);
    if (redis && redis.status === 'ready') {
      await redis.set(`${REVOKED_BEFORE_PREFIX}${userId}`, String(nowSec), 'EX', TTL_SECONDS).catch(() => {});
    }
    const existing = await readSessionList(userId);
    for (const s of existing) {
      await markSidRevoked(s);
    }
    await writeSessionList(userId, []);
    return;
  }
  await markSidRevoked(sid);
  const current = await readSessionList(userId);
  const next = current.filter((s) => s !== sid);
  await writeSessionList(userId, next);
}

export function __clearActiveSessionsForTest(): void {
  memorySessions.clear();
  revokedSessions.clear();
  revokedBeforeMap.clear();
}

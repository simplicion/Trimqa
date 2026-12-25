/**
 * Native & desktop device tokens: entitlement, limit and audit for user-owned devices.
 */

import crypto from 'crypto';
import jwt from 'jsonwebtoken';
import type { NextFunction, Request, Response } from 'express';
import { redis } from '../../../config/redis';

export const MAX_DEVICES_PER_USER = 20;

export const DEFAULT_EVICTION_MIN_IDLE_MINUTES = 30;
export function evictionMinIdleMs(): number {
  const raw = process.env.DESKTOP_DEVICE_EVICTION_MIN_IDLE_MINUTES;
  const n = raw == null || raw.trim() === '' ? DEFAULT_EVICTION_MIN_IDLE_MINUTES : Number(raw);
  return (Number.isFinite(n) && n >= 0 ? n : DEFAULT_EVICTION_MIN_IDLE_MINUTES) * 60_000;
}
const LAST_SEEN_WRITE_INTERVAL_MS = 5 * 60_000;
export const DEVICE_TOKEN_TTL_SECONDS = 30 * 24 * 60 * 60;
export const DEVICE_HEADER = 'x-desktop-device-token';
export const NATIVE_DEVICE_HEADER = 'x-device-token';

export type EnforcementMode = 'off' | 'report' | 'enforce';

export function enforcementMode(): EnforcementMode {
  const v = (process.env.DESKTOP_DEVICE_ENFORCEMENT || 'off').toLowerCase();
  return v === 'enforce' || v === 'report' ? v : 'off';
}

function secret(): string {
  const s = process.env.DESKTOP_DEVICE_JWT_SECRET;
  if (!s || s.length < 32) {
    throw new Error('DESKTOP_DEVICE_JWT_SECRET must be set and at least 32 characters');
  }
  return s;
}

export interface DeviceRecord {
  deviceId: string;
  label: string;
  createdAt: number;
  lastSeenAt: number;
  platform?: string;
  installKeyHash?: string;
  push?: { provider: PushProvider; token: string; updatedAt: number };
}

export type PushProvider = 'fcm' | 'apns';

export const DESKTOP_PLATFORMS = ['windows', 'macos', 'linux'] as const;
export const MOBILE_PLATFORMS = ['ios', 'android'] as const;

export function normalizePlatform(platform?: string): string | undefined {
  if (typeof platform !== 'string') return undefined;
  const p = platform.toLowerCase().trim().replace(/[^a-z0-9_-]/g, '').slice(0, 20);
  if (!p) return undefined;
  if (p === 'mac' || p === 'darwin' || p === 'osx') return 'macos';
  if (p === 'win' || p === 'win32') return 'windows';
  return p;
}

export const isMobilePlatform = (platform?: string) => (MOBILE_PLATFORMS as readonly string[]).includes(platform || '');

function defaultLabel(platform?: string) {
  if (platform === 'ios') return 'iOS app';
  if (platform === 'android') return 'Android app';
  return 'Desktop app';
}

const memory = new Map<string, Map<string, DeviceRecord>>();
const registryKey = (userId: string) => `desktop:devices:v2:${userId}`;

async function withRegistry<T>(redisOp: () => Promise<T>, memoryOp: () => T): Promise<T> {
  if (redis && redis.status === 'ready') {
    try {
      return await redisOp();
    } catch (err) {
      console.warn('[DesktopDevice] Redis operation failed, falling back to process memory registry:', (err as Error).message);
      return memoryOp();
    }
  }
  return memoryOp();
}

const memoryRows = (userId: string) => [...(memory.get(registryKey(userId))?.values() ?? [])];

export async function listDevices(userId: string): Promise<DeviceRecord[]> {
  const rows = await withRegistry(
    async () => Object.values(await redis!.hgetall(registryKey(userId))).map((s) => JSON.parse(s as string) as DeviceRecord),
    () => memoryRows(userId)
  );
  const byId = new Map(rows.map((d) => [d.deviceId, d]));
  for (const d of memoryRows(userId)) {
    const r = byId.get(d.deviceId);
    if (!r || (d.lastSeenAt || 0) > (r.lastSeenAt || 0)) byId.set(d.deviceId, d);
  }
  return [...byId.values()].sort((a, b) => b.createdAt - a.createdAt);
}

async function saveDevice(userId: string, d: DeviceRecord) {
  await withRegistry(
    async () => {
      await redis!.hset(registryKey(userId), d.deviceId, JSON.stringify(d));
      memory.get(registryKey(userId))?.delete(d.deviceId);
    },
    () => {
      const key = registryKey(userId);
      if (!memory.has(key)) memory.set(key, new Map());
      memory.get(key)!.set(d.deviceId, d);
    }
  );
}

export async function revokeDevice(userId: string, deviceId: string): Promise<boolean> {
  const current = await findDevice(userId, deviceId);
  if (!current) return false;

  const all = await listDevices(userId);
  const matchKey = current.installKeyHash
    ? (d: DeviceRecord) => d.installKeyHash === current.installKeyHash
    : (d: DeviceRecord) => d.platform === current.platform && d.label === current.label;

  const toRevoke = all.filter(matchKey);
  const targets = toRevoke.length > 0 ? toRevoke : [current];

  let anyRevoked = false;
  for (const d of targets) {
    if (d.push) await releasePushOwner(d.push.token, { userId, deviceId: d.deviceId });
    const inMemory = memory.get(registryKey(userId))?.delete(d.deviceId) ?? false;
    const ok = await withRegistry(
      async () => (await redis!.hdel(registryKey(userId), d.deviceId)) > 0,
      () => false
    );
    if (ok || inMemory) anyRevoked = true;
  }
  return anyRevoked;
}

async function findDevice(userId: string, deviceId: string): Promise<DeviceRecord | null> {
  return withRegistry(
    async () => {
      const raw = await redis!.hget(registryKey(userId), deviceId);
      return raw ? (JSON.parse(raw) as DeviceRecord) : (memory.get(registryKey(userId))?.get(deviceId) ?? null);
    },
    () => memory.get(registryKey(userId))?.get(deviceId) ?? null
  );
}

interface PushOwner { userId: string; deviceId: string }

const pushMemory = new Map<string, PushOwner>();
const pushOwnerKey = (token: string) => `desktop:push-owner:v1:${crypto.createHash('sha256').update(token).digest('hex')}`;
const sameOwner = (a: PushOwner, b: PushOwner) => a.userId === b.userId && a.deviceId === b.deviceId;

async function getPushOwner(token: string): Promise<PushOwner | null> {
  return withRegistry(
    async () => {
      const raw = await redis!.get(pushOwnerKey(token));
      return raw ? (JSON.parse(raw) as PushOwner) : null;
    },
    () => pushMemory.get(pushOwnerKey(token)) ?? null
  );
}

async function setPushOwner(token: string, owner: PushOwner) {
  await withRegistry(
    async () => {
      await redis!.set(pushOwnerKey(token), JSON.stringify(owner));
    },
    () => {
      pushMemory.set(pushOwnerKey(token), owner);
    }
  );
}

async function releasePushOwner(token: string, owner: PushOwner) {
  const current = await getPushOwner(token);
  if (!current || !sameOwner(current, owner)) return;
  await withRegistry(
    async () => {
      await redis!.del(pushOwnerKey(token));
    },
    () => {
      pushMemory.delete(pushOwnerKey(token));
    }
  );
}

export class DeviceLimitError extends Error {}

export function installKeyHashOf(userId: string, installKey?: string): string | undefined {
  if (typeof installKey !== 'string' || installKey.length < 8 || installKey.length > 200) return undefined;
  return crypto.createHash('sha256').update(`${userId}:${installKey}`).digest('hex');
}

export interface EvictedDevice {
  deviceId: string;
  label: string;
  platform: string | null;
  lastSeenAt: number;
}

export function pickEvictionCandidate(devices: DeviceRecord[], opts: { now: number; minIdleMs: number; protectDeviceIds: Array<string | undefined> }): DeviceRecord | null {
  const protectedIds = new Set(opts.protectDeviceIds.filter(Boolean) as string[]);
  const seen = (d: DeviceRecord) => d.lastSeenAt || d.createdAt || 0;
  const candidates = devices
    .filter((d) => !protectedIds.has(d.deviceId))
    .filter((d) => opts.now - seen(d) >= opts.minIdleMs)
    .sort((a, b) => seen(a) - seen(b));
  return candidates[0] ?? null;
}

function signToken(userId: string, deviceId: string, platform?: string) {
  const typ = isMobilePlatform(platform) ? 'native-device' : 'desktop-device';
  return jwt.sign({ typ, did: deviceId, platform }, secret(), {
    algorithm: 'HS256',
    subject: userId,
    expiresIn: DEVICE_TOKEN_TTL_SECONDS,
  });
}

export async function registerDevice(params: { userId: string; label?: string; platform?: string; deviceId?: string; currentDeviceId?: string; installKey?: string }) {
  const now = Date.now();
  const installKeyHash = installKeyHashOf(params.userId, params.installKey);
  if (params.deviceId || installKeyHash) {
    let current = params.deviceId ? await findDevice(params.userId, params.deviceId) : null;
    if (!current && installKeyHash) current = (await listDevices(params.userId)).find((d) => d.installKeyHash === installKeyHash) ?? null;
    if (current) {
      await saveDevice(params.userId, { ...current, lastSeenAt: now });
      return { deviceId: current.deviceId, token: signToken(params.userId, current.deviceId, current.platform), label: current.label, platform: current.platform ?? null, kind: isMobilePlatform(current.platform) ? 'native-device' : 'desktop-device', expiresAt: now + DEVICE_TOKEN_TTL_SECONDS * 1000, renewed: true, evicted: null as EvictedDevice | null };
    }
  }

  let evicted: EvictedDevice | null = null;
  let existing = await listDevices(params.userId);
  while (existing.length >= MAX_DEVICES_PER_USER) {
    const victim = pickEvictionCandidate(existing, { now, minIdleMs: evictionMinIdleMs(), protectDeviceIds: [params.currentDeviceId, params.deviceId] });
    if (!victim) {
      const minutes = Math.round(evictionMinIdleMs() / 60_000);
      throw new DeviceLimitError(
        `You already have ${existing.length} devices signed in and all of them were active in the last ${minutes} minutes. Remove one in Settings > Active devices, then try again.`
      );
    }
    await revokeDevice(params.userId, victim.deviceId);
    evicted = { deviceId: victim.deviceId, label: victim.label, platform: victim.platform ?? null, lastSeenAt: victim.lastSeenAt };
    console.warn(
      `[DesktopDevice] device limit reached for user=${params.userId}; evicted least-recently-seen device ${victim.deviceId} (${victim.label}, last seen ${new Date(victim.lastSeenAt).toISOString()})`
    );
    existing = existing.filter((d) => d.deviceId !== victim.deviceId);
  }
  const deviceId = crypto.randomUUID();
  const platform = normalizePlatform(params.platform);
  const fallbackLabel = defaultLabel(platform);
  const label = (params.label || fallbackLabel).replace(/[^\w .\-()]/g, '').slice(0, 60) || fallbackLabel;
  await saveDevice(params.userId, { deviceId, label, createdAt: now, lastSeenAt: now, platform, ...(installKeyHash ? { installKeyHash } : {}) });

  const token = signToken(params.userId, deviceId, platform);
  return { deviceId, token, label, platform: platform ?? null, kind: isMobilePlatform(platform) ? 'native-device' : 'desktop-device', expiresAt: now + DEVICE_TOKEN_TTL_SECONDS * 1000, renewed: false, evicted };
}

export async function setDevicePushToken(params: { userId: string; deviceId: string; provider?: PushProvider; token: string | null }): Promise<DeviceRecord | null> {
  const current = await findDevice(params.userId, params.deviceId);
  if (!current) return null;
  const self: PushOwner = { userId: params.userId, deviceId: params.deviceId };
  const next: DeviceRecord = { ...current, lastSeenAt: Date.now() };
  if (current.push && current.push.token !== params.token) await releasePushOwner(current.push.token, self);
  if (params.token && params.provider) {
    const previous = await getPushOwner(params.token);
    if (previous && !sameOwner(previous, self)) {
      const other = await findDevice(previous.userId, previous.deviceId);
      if (other?.push?.token === params.token) {
        const { push: _detached, ...rest } = other;
        await saveDevice(previous.userId, rest);
      }
    }
    await setPushOwner(params.token, self);
    next.push = { provider: params.provider, token: params.token, updatedAt: Date.now() };
  } else {
    delete next.push;
  }
  await saveDevice(params.userId, next);
  return next;
}

export async function clearDevicePushOnLogout(params: { userId: string; deviceId: string }): Promise<boolean> {
  const current = await findDevice(params.userId, params.deviceId);
  if (!current?.push) return false;
  await setDevicePushToken({ ...params, token: null });
  return true;
}

export interface DeviceClaims {
  userId: string;
  deviceId: string;
}

export function verifyDeviceToken(token: string): DeviceClaims {
  const payload = jwt.verify(token, secret(), { algorithms: ['HS256'] }) as jwt.JwtPayload;
  if ((payload.typ !== 'desktop-device' && payload.typ !== 'native-device') || !payload.sub || !payload.did) {
    throw new Error('not a native device token');
  }
  return { userId: String(payload.sub), deviceId: String(payload.did) };
}

export async function checkRequestDevice(req: Request): Promise<{ ok: true; deviceId: string } | { ok: false; reason: string }> {
  const raw = req.headers[NATIVE_DEVICE_HEADER] || req.headers[DEVICE_HEADER];
  const token = Array.isArray(raw) ? raw[0] : raw;
  if (!token) return { ok: false, reason: 'missing_token' };

  let claims: DeviceClaims;
  try {
    claims = verifyDeviceToken(token);
  } catch (err: any) {
    return { ok: false, reason: /DESKTOP_DEVICE_JWT_SECRET/.test(err?.message) ? 'server_misconfigured' : 'invalid_token' };
  }

  const user = (req as any).user;
  if (!user?.id || claims.userId !== user.id) return { ok: false, reason: 'wrong_user' };

  let device: DeviceRecord | null = null;
  try {
    device = await findDevice(claims.userId, claims.deviceId);
  } catch (err) {
    console.error('[DesktopDevice] registry unavailable, skipping revocation check:', (err as Error).message);
    return { ok: true, deviceId: claims.deviceId };
  }
  if (!device) return { ok: false, reason: 'revoked' };
  if (Date.now() - (device.lastSeenAt || 0) > LAST_SEEN_WRITE_INTERVAL_MS) {
    await saveDevice(claims.userId, { ...device, lastSeenAt: Date.now() }).catch(() => undefined);
  }
  return { ok: true, deviceId: claims.deviceId };
}

const MESSAGES: Record<string, string> = {
  missing_token: 'This feature is only available in the Trimqa desktop or mobile app. Install it, sign in, and try again.',
  invalid_token: 'This device\'s registration has expired or is invalid. Sign in again in the Trimqa app to re-register it.',
  wrong_user: 'This device is registered to a different user account. Sign in again in the Trimqa app.',
  revoked: 'This device was removed from your account. Sign in again in the Trimqa app to register it.',
};

export async function requireDesktopDevice(req: Request, res: Response, next: NextFunction) {
  const mode = enforcementMode();
  if (mode === 'off') return next();

  const result = await checkRequestDevice(req);
  if (result.ok) {
    (req as any).desktopDeviceId = result.deviceId;
    return next();
  }
  const { reason } = result as { ok: false; reason: string };

  if (mode === 'report') {
    console.warn(`[DesktopDevice] would reject ${req.method} ${req.originalUrl} (${reason}) user=${(req as any).user?.id}`);
    return next();
  }

  if (reason === 'server_misconfigured') {
    return res.status(503).json({ success: false, error: 'DESKTOP_DEVICE_UNAVAILABLE', message: 'Desktop device verification is not configured on the server.' });
  }
  return res.status(403).json({
    success: false,
    error: 'DESKTOP_APP_REQUIRED',
    reason,
    message: MESSAGES[reason] || MESSAGES.missing_token,
  });
}

export const requireNativeDevice = requireDesktopDevice;

export function requestDeviceId(req: Request): string | undefined {
  const raw = req.headers[NATIVE_DEVICE_HEADER] || req.headers[DEVICE_HEADER];
  const token = Array.isArray(raw) ? raw[0] : raw;
  if (!token) return undefined;
  try {
    const c = verifyDeviceToken(token);
    const user = (req as any).user;
    return user?.id && c.userId === String(user.id) ? c.deviceId : undefined;
  } catch {
    return undefined;
  }
}

export async function __setDeviceLastSeenForTest(userId: string, deviceId: string, lastSeenAt: number) {
  if (process.env.NODE_ENV === 'production') throw new Error('test hook is not available in production');
  const d = await findDevice(userId, deviceId);
  if (d) await saveDevice(userId, { ...d, lastSeenAt });
}

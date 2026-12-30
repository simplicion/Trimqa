/**
 * Unified Redis + Bounded L1 Single-Flight Cache Registry.
 * Registers Redis once at backend startup while working seamlessly across
 * backend routes, domain packages, and isolated unit tests.
 */
export interface SharedCacheAdapter {
  isReady: () => boolean;
  get: (key: string) => Promise<string | null>;
  setEx: (key: string, value: string, ttlSec: number) => Promise<void>;
  del: (...keys: string[]) => Promise<void>;
  incrEx: (key: string, ttlSec: number) => Promise<number>;
  setNxEx: (key: string, value: string, ttlSec: number) => Promise<boolean>;
  evalScript?: (script: string, numKeys: number, ...args: Array<string | number>) => Promise<any>;
}

const MAX_L1_ENTRIES = 10000;
const gCache = globalThis as unknown as {
  __trimqaSharedCacheState?: {
    l1Cache: Map<string, { json: string; expiresAt: number }>;
    inFlight: Map<string, Promise<any>>;
    redisAdapter: SharedCacheAdapter | null;
  };
};
if (!gCache.__trimqaSharedCacheState) {
  gCache.__trimqaSharedCacheState = {
    l1Cache: new Map(),
    inFlight: new Map(),
    redisAdapter: null,
  };
}
const l1Cache = gCache.__trimqaSharedCacheState.l1Cache;
const inFlight = gCache.__trimqaSharedCacheState.inFlight;

function isTestProcessWithoutCache(): boolean {
  if (process.env.ENABLE_TEST_CACHE === '1' || getSharedCacheAdapter()) return false;
  return (
    process.env.NODE_ENV === 'test' ||
    process.execArgv.includes('--test') ||
    process.argv.some((arg) => arg === '--test' || /\.test\.[cm]?[jt]s$/i.test(arg))
  );
}

export function registerSharedCacheAdapter(adapter: SharedCacheAdapter | null): void {
  gCache.__trimqaSharedCacheState!.redisAdapter = adapter;
}

export function getSharedCacheAdapter(): SharedCacheAdapter | null {
  const adapter = gCache.__trimqaSharedCacheState!.redisAdapter;
  return adapter && adapter.isReady() ? adapter : null;
}

function l1Get(key: string): string | null {
  const hit = l1Cache.get(key);
  if (!hit) return null;
  if (Date.now() > hit.expiresAt) {
    l1Cache.delete(key);
    return null;
  }
  return hit.json;
}

function l1Set(key: string, json: string, ttlSec: number): void {
  if (l1Cache.size >= MAX_L1_ENTRIES) {
    const oldest = l1Cache.keys().next().value;
    if (oldest) l1Cache.delete(oldest);
  }
  l1Cache.set(key, { json, expiresAt: Date.now() + Math.max(1, ttlSec) * 1000 });
}

export function clearL1CachePrefix(prefix?: string): void {
  if (!prefix) {
    l1Cache.clear();
    return;
  }
  for (const k of l1Cache.keys()) {
    if (k.startsWith(prefix)) l1Cache.delete(k);
  }
}

export async function cacheGetRaw(key: string, opts?: { l1First?: boolean }): Promise<string | null> {
  if (opts?.l1First) {
    const l1Hit = l1Get(key);
    if (l1Hit !== null) return l1Hit;
  }
  const adapter = getSharedCacheAdapter();
  if (adapter) {
    try {
      const val = await adapter.get(key);
      if (val !== null) {
        if (opts?.l1First) l1Set(key, val, 3);
        return val;
      }
    } catch {
      // Fallback safely to L1
    }
  }
  return l1Get(key);
}

export async function cacheSetRaw(key: string, value: string, ttlSec: number, l1CapSec = 5): Promise<void> {
  const baseTtl = Math.max(1, Math.floor(ttlSec));
  // Add up to +25% positive jitter on >=10s keys so concurrent user cohorts never expire in a synchronized herd
  const jitteredTtl = baseTtl >= 10 ? baseTtl + Math.floor(baseTtl * 0.25 * Math.random()) : baseTtl;
  const clampedL1 = Math.max(1, Math.min(jitteredTtl, l1CapSec));
  l1Set(key, value, clampedL1);
  const adapter = getSharedCacheAdapter();
  if (adapter) {
    try {
      await adapter.setEx(key, value, jitteredTtl);
    } catch {
      // Non-blocking
    }
  }
}

export async function cacheGetJson<T = any>(key: string, opts?: { l1First?: boolean }): Promise<T | null> {
  const raw = await cacheGetRaw(key, opts);
  if (!raw) return null;
  try {
    return JSON.parse(raw) as T;
  } catch {
    return null;
  }
}

export async function cacheSetJson(key: string, data: unknown, ttlSec: number, l1CapSec = 5): Promise<void> {
  try {
    const serialized = JSON.stringify(data, (_k, v) => (typeof v === 'bigint' ? Number(v) : v));
    await cacheSetRaw(key, serialized, ttlSec, l1CapSec);
  } catch {
    // Non-blocking serialization error
  }
}

export async function cacheDel(...keys: string[]): Promise<void> {
  for (const k of keys) l1Cache.delete(k);
  const adapter = getSharedCacheAdapter();
  if (adapter && keys.length > 0) {
    try {
      await adapter.del(...keys);
    } catch {}
  }
}

/**
 * O(1) namespace version counter used to invalidate entire per-user/per-project
 * cache groups atomically without expensive Redis SCAN/KEYS commands.
 */
export async function getNamespaceVersion(namespaceKey: string): Promise<string> {
  const fullKey = `nsver:${namespaceKey}`;
  const l1 = l1Get(fullKey);
  if (l1) return l1;
  const raw = await cacheGetRaw(fullKey);
  if (raw) {
    l1Set(fullKey, raw, 3);
    return raw;
  }
  await cacheSetRaw(fullKey, '1', 24 * 3600, 3);
  return '1';
}

export async function bumpNamespaceVersion(namespaceKey: string, ttlSec = 24 * 3600): Promise<string> {
  const fullKey = `nsver:${namespaceKey}`;
  const adapter = getSharedCacheAdapter();
  if (adapter) {
    try {
      const next = await adapter.incrEx(fullKey, ttlSec);
      const val = String(next);
      l1Set(fullKey, val, 2);
      return val;
    } catch {}
  }
  const cur = Number(l1Get(fullKey) || '1');
  const next = String((Number.isFinite(cur) ? cur : 1) + 1);
  l1Set(fullKey, next, ttlSec);
  return next;
}

/**
 * Single-flight coalesce + Redis L2 + micro L1 cache wrapper.
 * Prevents cache stampedes when hundreds of concurrent requests arrive simultaneously.
 */
export async function getOrSetCacheJson<T>(
  key: string,
  ttlSec: number,
  loader: () => Promise<T>,
  opts?: { l1CapSec?: number; skipCache?: boolean; shouldCache?: (val: T) => boolean },
): Promise<T> {
  const bypass = Boolean(opts?.skipCache) || isTestProcessWithoutCache();
  if (!bypass) {
    const cached = await cacheGetJson<T>(key, { l1First: !key.startsWith('sess:') && !key.startsWith('bill:settled:') });
    if (cached !== null && cached !== undefined) {
      return cached;
    }
  }

  const pending = inFlight.get(key);
  if (pending) {
    return pending as Promise<T>;
  }

  const run = (async () => {
    const result = await loader();
    const ok = opts?.shouldCache ? opts.shouldCache(result) : result !== undefined && result !== null;
    if (ok && !bypass) {
      await cacheSetJson(key, result, ttlSec, opts?.l1CapSec ?? Math.min(5, ttlSec));
    }
    return result;
  })();

  inFlight.set(key, run);
  try {
    return await run;
  } finally {
    if (inFlight.get(key) === run) {
      inFlight.delete(key);
    }
  }
}

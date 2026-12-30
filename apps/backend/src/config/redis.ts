import { Redis } from 'ioredis';
import { registerSharedCacheAdapter } from '@workspace/db';

const REDIS_URL = process.env.REDIS_URL;

let redisClient: Redis | null = null;

try {
  const isProd = process.env.NODE_ENV === 'production';
  redisClient = new Redis(REDIS_URL || 'redis://127.0.0.1:6379', {
    maxRetriesPerRequest: null,
    enableReadyCheck: false,
    enableOfflineQueue: false,
    commandTimeout: 5000,
    lazyConnect: true,
    retryStrategy: (times) => {
      if (!isProd && times > 3) return null;
      return Math.min(times * 250, 10_000);
    },
  });

  redisClient.on('connect', () => console.log('[Trimqa Redis] Connected'));
  redisClient.on('error', () => {
    // Non-blocking: callers fall back to memory when redis.status !== 'ready'.
  });

  registerSharedCacheAdapter({
    isReady: () => Boolean(redisClient && redisClient.status === 'ready'),
    get: async (key: string) => {
      if (!redisClient || redisClient.status !== 'ready') return null;
      return redisClient.get(key);
    },
    setEx: async (key: string, value: string, ttlSec: number) => {
      if (!redisClient || redisClient.status !== 'ready') return;
      await redisClient.set(key, value, 'EX', Math.max(1, Math.floor(ttlSec)));
    },
    del: async (...keys: string[]) => {
      if (!redisClient || redisClient.status !== 'ready' || keys.length === 0) return;
      await redisClient.del(...keys);
    },
    incrEx: async (key: string, ttlSec: number) => {
      if (!redisClient || redisClient.status !== 'ready') return 1;
      const n = await redisClient.incr(key);
      if (n === 1) {
        await redisClient.expire(key, Math.max(1, Math.floor(ttlSec)));
      }
      return n;
    },
    setNxEx: async (key: string, value: string, ttlSec: number) => {
      if (!redisClient || redisClient.status !== 'ready') return false;
      const res = await redisClient.set(key, value, 'EX', Math.max(1, Math.floor(ttlSec)), 'NX');
      return res === 'OK';
    },
    evalScript: async (script: string, numKeys: number, ...args: Array<string | number>) => {
      if (!redisClient || redisClient.status !== 'ready') return null;
      return redisClient.eval(script, numKeys, ...args);
    },
  });

  const isTestRun =
    process.env.NODE_ENV === 'test' ||
    process.execArgv.includes('--test') ||
    process.argv.some((arg) => arg === '--test' || /\.test\.[cm]?[jt]s$/i.test(arg));

  if (!isTestRun) {
    void redisClient.connect().catch(() => {
      // Non-blocking warm connect so status transitions to 'ready' immediately when Redis is up.
    });
  }
} catch {
  redisClient = null;
}

export const redis = redisClient;
export default redis;

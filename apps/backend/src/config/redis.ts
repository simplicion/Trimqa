import { Redis } from 'ioredis';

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
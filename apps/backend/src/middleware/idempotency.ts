import crypto from 'crypto';
import type { NextFunction, Request, Response } from 'express';
import { redis } from '../config/redis';

interface CachedResponseEntry {
    statusCode: number;
    body: unknown;
    bodyHash: string;
    expiresAt: number;
}

const DEFAULT_CACHE_TTL_MS = 5 * 60_000;
const LOCK_TTL_MS = 60_000;
const MAX_MEMORY_ENTRIES = 4000;

const memoryCache = new Map<string, CachedResponseEntry>();
const memoryLocks = new Map<string, { bodyHash: string; expiresAt: number }>();

const MUTATING_METHODS = new Set(['POST', 'PUT', 'PATCH', 'DELETE']);
const RETRY_BACKOFF_SKIP_PATHS = ['/webhook', '/health', '/auth/refresh'];

function hashValue(input: unknown): string {
    const raw = typeof input === 'string' ? input : JSON.stringify(input ?? {});
    return crypto.createHash('sha256').update(raw).digest('hex');
}

function pruneMemoryStores(now: number): void {
    for (const [k, v] of memoryLocks.entries()) {
        if (v.expiresAt <= now) memoryLocks.delete(k);
    }
    if (memoryCache.size <= MAX_MEMORY_ENTRIES) return;
    for (const [k, v] of memoryCache.entries()) {
        if (v.expiresAt <= now || memoryCache.size > MAX_MEMORY_ENTRIES) {
            memoryCache.delete(k);
        }
    }
}

export function clearIdempotencyStoreForTests(): void {
    memoryCache.clear();
    memoryLocks.clear();
}

export function createIdempotencyMiddleware(options: { useRedis?: boolean; ttlMs?: number } = {}) {
    const ttlMs = options.ttlMs ?? DEFAULT_CACHE_TTL_MS;
    const allowRedis = options.useRedis !== false;

    return async function idempotencyMiddleware(req: Request, res: Response, next: NextFunction) {
        if (!MUTATING_METHODS.has(req.method.toUpperCase())) {
            return next();
        }
        const pathLower = (req.originalUrl || req.path || '').toLowerCase();
        if (RETRY_BACKOFF_SKIP_PATHS.some((seg) => pathLower.includes(seg))) {
            return next();
        }
        if (req.is('multipart/form-data')) {
            return next();
        }

        const rawKey = req.get('idempotency-key') || req.get('Idempotency-Key');
        const idempotencyKey = String(rawKey || '').trim();
        if (!idempotencyKey) {
            return next();
        }
        if (idempotencyKey.length > 160) {
            return res.status(400).json({
                success: false,
                code: 'INVALID_IDEMPOTENCY_KEY',
                error: 'Idempotency-Key header is too long.',
            });
        }

        const now = Date.now();
        pruneMemoryStores(now);

        const authHdr = String(req.get('authorization') || '').trim();
        const userScope = (req as any).user?.id
            ? `u:${String((req as any).user.id)}`
            : authHdr
                ? `a:${hashValue(authHdr).slice(0, 16)}`
                : `ip:${hashValue(String(req.ip || req.socket?.remoteAddress || 'anon')).slice(0, 16)}`;
        const compositeKey = `${userScope}:${req.method.toUpperCase()}:${pathLower}:${hashValue(idempotencyKey).slice(0, 24)}`;
        const bodyHash = hashValue(req.body ?? {});

        const redisReady = allowRedis && Boolean(redis && redis.status === 'ready');
        const cacheRedisKey = `idem:resp:${compositeKey}`;
        const lockRedisKey = `idem:lock:${compositeKey}`;

        // 1. Check completed cache first (Redis -> in-memory fallback)
        try {
            let cached: CachedResponseEntry | undefined = memoryCache.get(compositeKey);
            if (cached && cached.expiresAt <= now) {
                memoryCache.delete(compositeKey);
                cached = undefined;
            }
            if (!cached && redisReady) {
                const raw = await redis!.get(cacheRedisKey).catch(() => null);
                if (raw) {
                    const parsed = JSON.parse(raw) as CachedResponseEntry;
                    if (parsed && typeof parsed.statusCode === 'number') {
                        cached = parsed;
                    }
                }
            }
            if (cached) {
                if (cached.bodyHash !== bodyHash) {
                    return res.status(422).json({
                        success: false,
                        code: 'IDEMPOTENCY_KEY_REUSED',
                        error: 'This Idempotency-Key was already used with a different request payload.',
                    });
                }
                res.setHeader('X-Idempotent-Replay', 'true');
                return res.status(cached.statusCode).json(cached.body);
            }
        } catch {
            // Fall through safely
        }

        // 2. Acquire single-flight lock (memory + optional Redis)
        const activeMemLock = memoryLocks.get(compositeKey);
        if (activeMemLock && activeMemLock.expiresAt > now) {
            return res.status(409).json({
                success: false,
                code: 'IDEMPOTENCY_IN_PROGRESS',
                error: 'Duplicate request is already in progress. Please wait a moment.',
            });
        }
        memoryLocks.set(compositeKey, { bodyHash, expiresAt: now + LOCK_TTL_MS });

        let acquiredRedisLock = false;
        if (redisReady) {
            try {
                const lockRes = await redis!.set(lockRedisKey, bodyHash, 'PX', LOCK_TTL_MS, 'NX');
                if (lockRes !== 'OK') {
                    memoryLocks.delete(compositeKey);
                    return res.status(409).json({
                        success: false,
                        code: 'IDEMPOTENCY_IN_PROGRESS',
                        error: 'Duplicate request is already in progress. Please wait a moment.',
                    });
                }
                acquiredRedisLock = true;
            } catch {
                // Keep memory lock when Redis transient error happens
            }
        }

        let capturedBody: unknown = undefined;
        let captured = false;
        const origJson = res.json.bind(res);
        res.json = ((payload: any) => {
            capturedBody = payload;
            captured = true;
            return origJson(payload);
        }) as typeof res.json;

        let released = false;
        const cleanup = () => {
            if (released) return;
            released = true;
            memoryLocks.delete(compositeKey);
            if (acquiredRedisLock && redisReady) {
                void redis!.del(lockRedisKey).catch(() => {});
            }

            const statusCode = res.statusCode || 200;
            // Cache deterministic outcomes (2xx & client rejections other than transient 401/429) so
            // double/triple taps replay cleanly, while 5xx errors stay retryable.
            const shouldCache =
                captured &&
                statusCode >= 200 &&
                statusCode < 500 &&
                statusCode !== 401 &&
                statusCode !== 429;
            if (shouldCache) {
                const entry: CachedResponseEntry = {
                    statusCode,
                    body: capturedBody,
                    bodyHash,
                    expiresAt: Date.now() + ttlMs,
                };
                memoryCache.set(compositeKey, entry);
                if (redisReady) {
                    void redis!
                        .set(cacheRedisKey, JSON.stringify(entry), 'PX', ttlMs)
                        .catch(() => {});
                }
            }
        };

        res.once('finish', cleanup);
        res.once('close', cleanup);
        return next();
    };
}

export const idempotencyMiddleware = createIdempotencyMiddleware();

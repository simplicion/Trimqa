/**
 * Isolated 2-Worker Cluster Stress & Chaos Test Harness for Grafana k6.
 *
 * Mounts real Trimqa middleware + routers (`protect`, `requireActiveSubscriptionOrPass`,
 * `requireActiveProjectBilling`, `auth`, `billing`, `projects`, `notifications`, `library`,
 * `engagement`, `ai`, `files`, `video-agent`) backed by:
 *   - Redis-compatible shared cache + Lua atomic budget evaluator
 *   - Instrumented Postgres connection-pool simulator (`MAX_DB_CONNS = 20`) matching RDS db.t4g.micro
 *
 * Usage:
 *   npx tsx scripts/k6/harness-server.ts
 */
import http from 'node:http';
import crypto from 'node:crypto';
import express from 'express';
import compression from 'compression';
import jwt from 'jsonwebtoken';
import { prisma, registerSharedCacheAdapter, clearL1CachePrefix } from '../../packages/db-social-studio/src';

// Ensure test JWT secret is deterministic across the harness
process.env.JWT_SECRET = process.env.JWT_SECRET || 'k6_harness_jwt_secret_trimqa_2026';
process.env.JWT_REFRESH_SECRET = process.env.JWT_REFRESH_SECRET || 'k6_harness_refresh_secret_trimqa_2026';
process.env.FILES_UPLOAD_SIGNING_SECRET = process.env.FILES_UPLOAD_SIGNING_SECRET || 'k6_harness_upload_secret_2026';
process.env.STRICT_BILLING_GUARD = 'true';
process.env.AI_TRIAL_CAP_USD = '0.15';
process.env.AI_USER_MONTHLY_CAP_USD = '2.0';
process.env.AI_RATE_LIMIT_PER_MIN = '100';

const PORT = Number(process.env.K6_HARNESS_PORT || 4099);
const DB_POOL_LIMIT = Math.max(5, Number(process.env.K6_DB_POOL_LIMIT || 20));
const SIM_DB_LATENCY_MS = Math.max(0, Number(process.env.K6_DB_LATENCY_MS || 2));

// ─── Instrumented Store + Redis Cache Simulator + DB Pool ───────────────────

const memRedis = new Map<string, { val: string; expAt: number | null }>();
const stats = {
    totalDbQueries: 0,
    activeDbConns: 0,
    peakDbConns: 0,
    totalDbWaitMs: 0,
    cacheHits: 0,
    cacheMisses: 0,
    llmCalls: 0,
    externalSocialCalls: 0,
    requestsTotal: 0,
};

let activeConns = 0;
const waitQueue: Array<() => void> = [];

async function withDbConn<T>(fn: () => Promise<T> | T): Promise<T> {
    const startWait = Date.now();
    if (activeConns >= DB_POOL_LIMIT) {
        await new Promise<void>((resolve) => waitQueue.push(resolve));
    }
    stats.totalDbWaitMs += Date.now() - startWait;
    activeConns += 1;
    stats.activeDbConns = activeConns;
    if (activeConns > stats.peakDbConns) stats.peakDbConns = activeConns;
    stats.totalDbQueries += 1;
    try {
        if (SIM_DB_LATENCY_MS > 0 && (process.platform !== 'win32' || SIM_DB_LATENCY_MS >= 16)) {
            await new Promise((r) => setTimeout(r, SIM_DB_LATENCY_MS));
        } else {
            // Yield event loop cleanly so concurrent races still interleave without Windows 15.6ms timer tick inflation
            await new Promise<void>((r) => setImmediate(r));
        }
        return await fn();
    } finally {
        activeConns -= 1;
        stats.activeDbConns = activeConns;
        const next = waitQueue.shift();
        if (next) next();
    }
}

function sweepExpiredKey(key: string) {
    const e = memRedis.get(key);
    if (e && e.expAt !== null && Date.now() > e.expAt) {
        memRedis.delete(key);
        return null;
    }
    return e || null;
}

const testRedisAdapter = {
    isReady: () => true,
    get: async (key: string) => {
        const e = sweepExpiredKey(key);
        if (e) {
            stats.cacheHits += 1;
            return e.val;
        }
        stats.cacheMisses += 1;
        return null;
    },
    setEx: async (key: string, value: string, ttlSec: number) => {
        memRedis.set(key, { val: value, expAt: Date.now() + Math.max(1, ttlSec) * 1000 });
    },
    del: async (...keys: string[]) => {
        for (const k of keys) memRedis.delete(k);
    },
    incrEx: async (key: string, ttlSec: number) => {
        const e = sweepExpiredKey(key);
        const cur = e ? Number(e.val) || 0 : 0;
        const next = cur + 1;
        memRedis.set(key, {
            val: String(next),
            expAt: e?.expAt ?? Date.now() + Math.max(1, ttlSec) * 1000,
        });
        return next;
    },
    setNxEx: async (key: string, value: string, ttlSec: number) => {
        const existing = sweepExpiredKey(key);
        if (existing) return false;
        memRedis.set(key, { val: value, expAt: Date.now() + Math.max(1, ttlSec) * 1000 });
        return true;
    },
    evalScript: async (script: string, _numKeys: number, ...args: Array<string | number>) => {
        const key = String(args[0] || '');
        if (script.includes('incrbyfloat')) {
            const resv = Number(args[1] || 0);
            const cap = Number(args[2] || 0);
            const ttl = Number(args[3] || 3600);
            const e = sweepExpiredKey(key);
            const cur = e ? Number(e.val) || 0 : 0;
            if (cur + resv > cap) return -1;
            const next = cur + resv;
            memRedis.set(key, { val: String(next), expAt: Date.now() + Math.max(1, ttl) * 1000 });
            return next;
        }
        const token = String(args[1] || '');
        const e = sweepExpiredKey(key);
        if (script.includes('del') && e && e.val === token) {
            memRedis.delete(key);
            return 1;
        }
        return 0;
    },
};
registerSharedCacheAdapter(testRedisAdapter);

// ─── Seeded Multi-Tenant State (1,050 Users + Projects + Queued Render Jobs) ─

interface StoreTables {
    users: Map<string, any>;
    projects: Map<string, any>;
    brandProfiles: Map<string, any>;
    socialAccounts: Map<string, any>;
    socialPosts: Map<string, any>;
    notifications: Map<string, any>;
    agentAccounts: Map<string, any>;
    renderJobs: Map<string, any>;
    settledSessions: Set<string>;
    engagementRules: Map<string, any>;
    otpCodes: Map<string, any>;
    mediaAssets: Map<string, any>;
}

const tables: StoreTables = {
    users: new Map(),
    projects: new Map(),
    brandProfiles: new Map(),
    socialAccounts: new Map(),
    socialPosts: new Map(),
    notifications: new Map(),
    agentAccounts: new Map(),
    renderJobs: new Map(),
    settledSessions: new Set(),
    engagementRules: new Map(),
    otpCodes: new Map(),
    mediaAssets: new Map(),
};

const tokensByIdx: string[] = [];

const delegateResetFns: Array<() => void> = [];

function seedTenantDataset(userCount = 1000) {
    tables.users.clear();
    tables.projects.clear();
    tables.brandProfiles.clear();
    tables.socialAccounts.clear();
    tables.socialPosts.clear();
    tables.notifications.clear();
    tables.agentAccounts.clear();
    tables.renderJobs.clear();
    tables.settledSessions.clear();
    tables.engagementRules.clear();
    tables.otpCodes.clear();
    tables.mediaAssets.clear();
    for (const fn of delegateResetFns) fn();
    tokensByIdx.length = 0;
    memRedis.clear();
    clearL1CachePrefix();

    const now = new Date();
    const futureExp = new Date(now.getTime() + 25 * 24 * 3600_000).toISOString();

    for (let i = 0; i < userCount; i++) {
        const userId = `vu_user_${i}`;
        const email = `creator${i}@trimqa.test`;
        const projId = `vu_proj_${i}`;
        const isTrialUser = i === 999; // reserve index 999 as active 3-day trial user
        tables.users.set(userId, {
            id: userId,
            ssoId: null,
            email,
            name: `Creator ${i}`,
            role: 'user',
            subscriptionStatus: isTrialUser ? 'trial' : 'active',
            trialEndDate: isTrialUser ? new Date(now.getTime() + 2 * 24 * 3600_000) : null,
            onboardingCompleted: true,
            billingMetadata: isTrialUser
                ? { trialGrantedOnce: true }
                : {
                      creatorPass: {
                          type: 'monthly',
                          days: 30,
                          startsAt: new Date(now.getTime() - 5 * 24 * 3600_000).toISOString(),
                          expiresAt: futureExp,
                          status: 'ACTIVE',
                          activatedSessionIds: [],
                      },
                  },
            createdAt: now,
            updatedAt: now,
            deletedAt: null,
        });

        tables.projects.set(projId, {
            id: projId,
            userId,
            name: `Brand Studio ${i}`,
            description: 'AI Social Growth Project',
            status: 'in_progress',
            priority: 'medium',
            projectType: 'social_media',
            socialServices: ['content_calendar', 'publishing', 'analytics'],
            socialSettings: { projectSetupCompleted: true, setupStep: 2 },
            extraAccessExpiresAt: null,
            billingSlotType: 'base',
            createdAt: now,
            updatedAt: now,
            deletedAt: null,
        });

        tables.brandProfiles.set(projId, {
            id: `bp_${i}`,
            userId,
            projectId: projId,
            tone: 'Punchy & educational',
            targetAudience: 'Founders & creators',
            sampleViralPosts: [],
            forbiddenWords: [],
            defaultHashtags: ['#ai'],
            standardCtas: ['Comment START'],
            metadata: { niche: 'SaaS', positioning: 'Creator automation' },
        });

        tables.agentAccounts.set(`agent_${i}`, {
            id: `agent_${i}`,
            userId,
            projectId: projId,
            provider: 'ANTIGRAVITY',
            status: 'CONNECTED',
            authMode: 'oauth',
            accountLabel: `agy-${i}@trimqa.test`,
            isDefault: true,
            credentialBundleEnc: 'enc_stub',
            quotaExhaustedAt: null,
            quotaResetAt: null,
            lastUsedAt: now,
            createdAt: now,
            updatedAt: now,
        });

        tables.notifications.set(`notif_${i}`, {
            id: `notif_${i}`,
            userId,
            projectId: projId,
            title: 'Video Render Ready',
            message: 'Your latest reel rendered in 48s.',
            type: 'video_ready',
            isRead: false,
            link: '/studio',
            createdAt: now,
            updatedAt: now,
        });

        tokensByIdx.push(
            jwt.sign(
                { id: userId, userId, email, role: 'user', name: `Creator ${i}`, purpose: 'access' },
                process.env.JWT_SECRET!,
                { expiresIn: '2h' },
            ),
        );
    }
}

// ─── Install Instrumented Prisma Stubs ───────────────────────────────────────

function matchWhere(row: any, where: any): boolean {
    if (!where) return true;
    for (const [k, cond] of Object.entries(where)) {
        if (k === 'OR' && Array.isArray(cond)) {
            if (!cond.some((sub) => matchWhere(row, sub))) return false;
            continue;
        }
        if (k === 'AND' && Array.isArray(cond)) {
            if (!cond.every((sub) => matchWhere(row, sub))) return false;
            continue;
        }
        if (k === 'NOT') {
            const nots = Array.isArray(cond) ? cond : [cond];
            if (nots.some((sub) => matchWhere(row, sub))) return false;
            continue;
        }
        const val = row?.[k];
        if (cond && typeof cond === 'object' && !(cond instanceof Date) && !Array.isArray(cond)) {
            const c = cond as any;
            if ('in' in c && (!Array.isArray(c.in) || !c.in.includes(val))) return false;
            if ('notIn' in c && Array.isArray(c.notIn) && c.notIn.includes(val)) return false;
            if ('not' in c) {
                if (c.not === null && val === null) return false;
                if (c.not !== null && val === c.not) return false;
            }
            if ('gte' in c && !(new Date(val).getTime() >= new Date(c.gte).getTime())) return false;
            if ('gt' in c && !(new Date(val).getTime() > new Date(c.gt).getTime())) return false;
            if ('lte' in c && !(new Date(val).getTime() <= new Date(c.lte).getTime())) return false;
            if ('lt' in c && !(new Date(val).getTime() < new Date(c.lt).getTime())) return false;
            if ('startsWith' in c && !String(val || '').startsWith(String(c.startsWith))) return false;
            if ('contains' in c && !String(val || '').toLowerCase().includes(String(c.contains).toLowerCase())) return false;
            continue;
        }
        if (val !== cond) return false;
    }
    return true;
}

function makeDelegate(map: Map<string, any>) {
    let userIndex: Map<string, Map<string, any>> | null = null;
    delegateResetFns.push(() => {
        userIndex = null;
    });

    function ensureUserIndex(): Map<string, Map<string, any>> {
        if (!userIndex) {
            userIndex = new Map();
            for (const row of map.values()) {
                const uid = row?.userId ? String(row.userId) : '';
                if (!uid) continue;
                let bucket = userIndex.get(uid);
                if (!bucket) {
                    bucket = new Map();
                    userIndex.set(uid, bucket);
                }
                bucket.set(String(row.id), row);
            }
        }
        return userIndex;
    }

    function rowsForWhere(where: any): Iterable<any> {
        if (where && typeof where.userId === 'string') {
            const idx = ensureUserIndex();
            return idx.get(where.userId)?.values() || [];
        }
        return map.values();
    }

    return {
        findUnique: async ({ where }: any) =>
            withDbConn(() => {
                if (where?.id) return map.get(String(where.id)) || null;
                for (const row of rowsForWhere(where)) {
                    if (matchWhere(row, where)) return row;
                }
                return null;
            }),
        findFirst: async ({ where }: any) =>
            withDbConn(() => {
                for (const row of rowsForWhere(where)) {
                    if (matchWhere(row, where)) return row;
                }
                return null;
            }),
        findMany: async ({ where, take, skip }: any = {}) =>
            withDbConn(() => {
                const list: any[] = [];
                for (const row of rowsForWhere(where)) {
                    if (matchWhere(row, where)) list.push(row);
                }
                const start = Math.max(0, Number(skip || 0));
                const end = typeof take === 'number' ? start + take : list.length;
                return list.slice(start, end);
            }),
        count: async ({ where }: any = {}) =>
            withDbConn(() => {
                let n = 0;
                for (const row of rowsForWhere(where)) {
                    if (matchWhere(row, where)) n++;
                }
                return n;
            }),
        aggregate: async ({ where }: any = {}) =>
            withDbConn(() => {
                let sum = 0;
                let count = 0;
                for (const row of rowsForWhere(where)) {
                    if (matchWhere(row, where)) {
                        count++;
                        sum += Number(row.fileSizeBytes || row.rawSizeBytes || 0);
                    }
                }
                return { _sum: { fileSizeBytes: BigInt(sum), rawSizeBytes: BigInt(sum) }, _count: { id: count } };
            }),
        groupBy: async ({ by, where }: any) =>
            withDbConn(() => {
                const buckets = new Map<string, any>();
                for (const row of rowsForWhere(where)) {
                    if (!matchWhere(row, where)) continue;
                    const key = (by as string[]).map((b) => String(row[b] ?? '')).join('|');
                    const cur = buckets.get(key) || { _count: { id: 0 } };
                    for (const b of by as string[]) cur[b] = row[b];
                    cur._count.id += 1;
                    buckets.set(key, cur);
                }
                return Array.from(buckets.values());
            }),
        create: async ({ data }: any) =>
            withDbConn(() => {
                const row = {
                    id: data.id || crypto.randomUUID(),
                    deletedAt: null,
                    createdAt: new Date(),
                    updatedAt: new Date(),
                    queuedAt: new Date(),
                    ...data,
                };
                map.set(String(row.id), row);
                if (userIndex && row.userId) {
                    const uid = String(row.userId);
                    let bucket = userIndex.get(uid);
                    if (!bucket) {
                        bucket = new Map();
                        userIndex.set(uid, bucket);
                    }
                    bucket.set(String(row.id), row);
                }
                return row;
            }),
        update: async ({ where, data }: any) =>
            withDbConn(() => {
                const row = where?.id ? map.get(String(where.id)) : Array.from(rowsForWhere(where)).find((r) => matchWhere(r, where));
                if (!row) throw new Error('P2025: Record not found');
                for (const [k, v] of Object.entries(data)) {
                    if (v && typeof v === 'object' && 'increment' in (v as any)) {
                        row[k] = Number(row[k] || 0) + Number((v as any).increment);
                    } else {
                        row[k] = v;
                    }
                }
                row.updatedAt = new Date();
                return row;
            }),
        updateMany: async ({ where, data }: any) =>
            withDbConn(() => {
                let count = 0;
                for (const row of rowsForWhere(where)) {
                    if (!matchWhere(row, where)) continue;
                    for (const [k, v] of Object.entries(data)) {
                        if (v && typeof v === 'object' && 'increment' in (v as any)) {
                            row[k] = Number(row[k] || 0) + Number((v as any).increment);
                        } else {
                            row[k] = v;
                        }
                    }
                    row.updatedAt = new Date();
                    count++;
                }
                return { count };
            }),
        deleteMany: async ({ where }: any) =>
            withDbConn(() => {
                let count = 0;
                for (const [id, row] of map.entries()) {
                    if (matchWhere(row, where)) {
                        map.delete(id);
                        if (userIndex && row.userId) {
                            userIndex.get(String(row.userId))?.delete(id);
                        }
                        count++;
                    }
                }
                return { count };
            }),
        upsert: async ({ where, create, update }: any) =>
            withDbConn(() => {
                const existing = Array.from(rowsForWhere(where)).find((r) => matchWhere(r, where));
                if (existing) {
                    Object.assign(existing, update, { updatedAt: new Date() });
                    return existing;
                }
                const row = { id: crypto.randomUUID(), createdAt: new Date(), updatedAt: new Date(), ...create };
                map.set(String(row.id), row);
                if (userIndex && row.userId) {
                    const uid = String(row.userId);
                    let bucket = userIndex.get(uid);
                    if (!bucket) {
                        bucket = new Map();
                        userIndex.set(uid, bucket);
                    }
                    bucket.set(String(row.id), row);
                }
                return row;
            }),
    };
}

const emptyListMap = new Map<string, any>();
const db = prisma as any;
db.user = makeDelegate(tables.users);
db.project = makeDelegate(tables.projects);
db.brandVoiceProfile = makeDelegate(tables.brandProfiles);
db.socialAccount = makeDelegate(tables.socialAccounts);
db.socialPost = makeDelegate(tables.socialPosts);
db.notification = makeDelegate(tables.notifications);
db.userVideoAgentAccount = makeDelegate(tables.agentAccounts);
db.videoRenderJob = makeDelegate(tables.renderJobs);
db.socialEngagementRule = makeDelegate(tables.engagementRules);
db.authOtpCode = makeDelegate(tables.otpCodes);
db.studioMediaAsset = makeDelegate(tables.mediaAssets);
db.billingSettledSession = {
    findUnique: async ({ where }: any) => (tables.settledSessions.has(String(where?.sessionId)) ? { id: where.sessionId } : null),
    create: async ({ data }: any) => {
        const sid = String(data?.sessionId || '');
        if (tables.settledSessions.has(sid)) {
            const err: any = new Error('Unique constraint');
            err.code = 'P2002';
            throw err;
        }
        tables.settledSessions.add(sid);
        return data;
    },
};
for (const m of [
    'contentCalendar',
    'calendarContentPiece',
    'videoCalendarAutomation',
    'lead',
    'socialConversation',
    'socialInteractionLog',
    'mediaIndexEntry',
    'agentMemory',
    'trendReport',
    'sharedContentItem',
    'sharedLink',
    'videoAgentStyle',
    'videoAgentSkill',
    'videoAgentCharacter',
    'carouselTemplate',
    'carouselRenderSession',
]) {
    db[m] = makeDelegate(emptyListMap);
}

// ─── Boot Real Express Routers After DB/Cache Stubbing ──────────────────────

async function startHarness() {
    seedTenantDataset(1000);

    // Import services/routes AFTER prisma & cache adapter are registered
    const { protect } = await import('../../apps/backend/src/middleware/auth');
    const { requireActiveSubscriptionOrPass } = await import('../../apps/backend/src/middleware/creator-access-guard');
    const { requireActiveProjectBilling } = await import('../../apps/backend/src/middleware/project-billing-guard');
    const authRoutes = (await import('../../apps/backend/src/routes/auth.routes')).default;
    const filesRoutes = (await import('../../apps/backend/src/routes/files.routes')).default;
    const socialBillingRoutes = (await import('../../apps/backend/src/api/v1/social-media/billing/social-billing.routes')).default;
    const socialProjectRoutes = (await import('../../apps/backend/src/api/v1/social-media/projects/social-project.routes')).default;
    const notificationsRoutes = (await import('../../apps/backend/src/api/v1/social-media/notifications/notifications.routes')).default;
    const engagementRoutes = (await import('../../apps/backend/src/api/v1/social-media/engagement/engagement.routes')).default;
    const videoAgentRoutes = (await import('../../apps/backend/src/api/v1/video-agent/video-agent.routes')).default;
    const { createCloudAiRouter } = await import('../../apps/backend/src/api/v1/social-media/ai/cloud-ai.routes');
    const { SocialBillingService } = await import('../../apps/backend/src/api/v1/social-media/billing/social-billing.service');
    const { PlatformVideosService } = await import('../../packages/domains/social-media/src/platform-team/platform-videos.service');
    const { LibraryUrlImportService } = await import('../../apps/backend/src/services/library/url-import.service');
    const { VideoStudioService } = await import('../../apps/backend/src/api/v1/workspace-tools/video-studio/video-studio.service');
    const { claimNextEligibleJob } = await import('../../services/render-worker/src/index');

    // Re-register AFTER apps/backend/src/config/redis.ts loads so its disconnected RedisClient does not override the harness Redis store
    registerSharedCacheAdapter(testRedisAdapter);

    // Simulate realistic external social Graph/YouTube latency in uncached fallback
    (PlatformVideosService as any).listPlatformVideos = async (platform: string, params: any) => {
        stats.externalSocialCalls += 1;
        await new Promise((r) => setTimeout(r, 80));
        return {
            platform,
            range: params.range || 'current_month',
            rangeStart: null,
            rangeEnd: new Date().toISOString(),
            connected: true,
            accounts: [],
            totalPosts: 3,
            publishedCount: 3,
            scheduledCount: 1,
            pendingTasksCount: 0,
            totalViews: 1200,
            totalLikes: 90,
            totalComments: 12,
            totalShares: 5,
            followersCount: 4500,
            engagementRate: 8.9,
            growthRatePct: 12.5,
            totalVideosUploaded: 3,
            latestVideo: null,
            items: [],
        };
    };

    const app = express();
    app.set('trust proxy', 1);
    app.use(compression());
    app.use(express.json({ limit: '5mb' }));
    app.use((_req, _res, next) => {
        stats.requestsTotal += 1;
        next();
    });

    // Harness-only control/observability routes + mock attacker redirector for SSRF test
    app.get('/__harness/stats', (_req, res) => {
        res.json({
            ...stats,
            renderJobsCount: tables.renderJobs.size,
            projectsCount: tables.projects.size,
            dbPoolLimit: DB_POOL_LIMIT,
        });
    });

    app.post('/__harness/reset', (req, res) => {
        const count = Number(req.body?.users || 1000);
        seedTenantDataset(count);
        Object.assign(stats, {
            totalDbQueries: 0,
            activeDbConns: 0,
            peakDbConns: 0,
            totalDbWaitMs: 0,
            cacheHits: 0,
            cacheMisses: 0,
            llmCalls: 0,
            externalSocialCalls: 0,
            requestsTotal: 0,
        });
        res.json({ ok: true, users: count });
    });

    app.get('/__harness/token/:idx', (req, res) => {
        const idx = Number(req.params.idx || 0);
        const token = tokensByIdx[idx];
        if (!token) return res.status(404).json({ error: 'No seeded user' });
        res.json({
            userId: `vu_user_${idx}`,
            projectId: `vu_proj_${idx}`,
            email: `creator${idx}@trimqa.test`,
            token,
        });
    });

    app.post('/__harness/billing-setup-extra-slot', (req, res) => {
        const userId = String(req.body?.userId || 'vu_user_0');
        const user = tables.users.get(userId);
        if (!user) return res.status(404).json({ error: 'User not found' });
        // Ensure 2 base projects exist first
        const now = new Date();
        tables.projects.set(`${userId}_base2`, {
            id: `${userId}_base2`,
            userId,
            name: 'Base Two',
            projectType: 'social_media',
            status: 'in_progress',
            createdAt: now,
            updatedAt: now,
            deletedAt: null,
        });
        const exp = new Date(now.getTime() + 30 * 24 * 3600_000).toISOString();
        user.billingMetadata = {
            ...(user.billingMetadata || {}),
            unclaimedExtraSlots: [{ id: 'slot_race_1', sessionId: 'cs_slot_race_1', expiresAt: exp, grantedAt: now.toISOString(), amountInr: 650 }],
        };
        memRedis.clear();
        clearL1CachePrefix();
        res.json({ ok: true });
    });

    app.post('/__harness/seed-otp', async (req, res) => {
        const email = String(req.body?.email || 'otpbreaker@trimqa.test').toLowerCase();
        const otp = '654321';
        const hash = crypto.createHash('sha256').update(`${email}:signup:${otp}:${process.env.JWT_SECRET}`).digest('hex');
        const id = crypto.randomUUID();
        tables.otpCodes.set(id, {
            id,
            email,
            purpose: 'signup',
            codeHash: hash,
            attempts: 0,
            consumedAt: null,
            expiresAt: new Date(Date.now() + 600_000),
            createdAt: new Date(),
        });
        res.json({ email, otpId: id });
    });

    app.post('/__harness/test-fair-claim', async (_req, res) => {
        // Seed 60 jobs from 2 heavy users (30 each) queued BEFORE 40 distinct users' jobs
        tables.renderJobs.clear();
        const baseTs = Date.now() - 100_000;
        for (let i = 0; i < 30; i++) {
            const idA = `heavy_a_${i}`;
            tables.renderJobs.set(idA, {
                id: idA,
                userId: 'vu_user_0',
                projectId: 'vu_proj_0',
                agentAccountId: 'agent_0',
                provider: 'ANTIGRAVITY',
                status: i === 0 ? 'RENDERING' : 'QUEUED', // proj 0 already has 1 active
                queuedAt: new Date(baseTs + i),
                instructions: {},
            });
            const idB = `heavy_b_${i}`;
            tables.renderJobs.set(idB, {
                id: idB,
                userId: 'vu_user_1',
                projectId: 'vu_proj_1',
                agentAccountId: 'agent_1',
                provider: 'ANTIGRAVITY',
                status: i === 0 ? 'RENDERING' : 'QUEUED', // proj 1 already has 1 active
                queuedAt: new Date(baseTs + 30 + i),
                instructions: {},
            });
        }
        // Job #61 belongs to vu_user_2 (distinct user, MUST NOT BE STARVED!)
        tables.renderJobs.set('victim_user_2_job', {
            id: 'victim_user_2_job',
            userId: 'vu_user_2',
            projectId: 'vu_proj_2',
            agentAccountId: 'agent_2',
            provider: 'ANTIGRAVITY',
            status: 'QUEUED',
            queuedAt: new Date(baseTs + 100),
            instructions: {},
        });
        const claimed = await claimNextEligibleJob(db, { maxActivePerUser: 2 });
        res.json({ claimedJobId: claimed?.id || null, claimedUserId: claimed?.userId || null });
    });

    // Harness-only mock endpoint testing VideoStudioService.saveProject ownership guard & LibraryUrlImportService SSRF redirect guard
    app.post('/__harness/video-studio/save', protect, async (req: any, res) => {
        try {
            const saved = await VideoStudioService.saveProject(req.user.id, {
                id: req.body?.id,
                name: req.body?.name || 'Project',
                editIR: {
                    version: '1.0',
                    meta: { targetAspect: '9:16', fps: 30, totalDuration: { num: 300, den: 30 } },
                    tracks: [],
                } as any,
            });
            res.json({ success: true, project: saved });
        } catch (err: any) {
            res.status(err?.status || err?.statusCode || 500).json({ success: false, error: err?.message });
        }
    });

    app.post('/__harness/url-import-test', protect, async (req: any, res) => {
        try {
            const job = await LibraryUrlImportService.startImport(
                { userId: req.user.id, url: String(req.body?.url || '') },
                { r2Configured: () => true },
            );
            res.status(202).json({ success: true, job });
        } catch (err: any) {
            res.status(err?.statusCode || 400).json({ success: false, code: err?.code, error: err?.message });
        }
    });

    app.post('/__harness/billing-replay-test', protect, async (req: any, res) => {
        try {
            const userId = req.user.id;
            const first = await SocialBillingService.activateExtraProjects(userId, {
                checkoutKind: 'new_extra_slot',
                slotCount: 1,
                sessionId: String(req.body?.sessionId || 'cs_replay_test'),
            });
            const second = await SocialBillingService.activateExtraProjects(userId, {
                checkoutKind: 'new_extra_slot',
                slotCount: 1,
                sessionId: String(req.body?.sessionId || 'cs_replay_test'),
            });
            res.json({ success: true, firstAlready: first.alreadyActivated, secondAlready: second.alreadyActivated });
        } catch (err: any) {
            res.status(500).json({ success: false, error: err?.message });
        }
    });

    // Mount real production routes
    app.use('/api/auth', authRoutes);
    app.use('/api/files', filesRoutes);
    app.use('/api/v1/social-media/billing', socialBillingRoutes);
    app.use('/api/v1/social-media/notifications', protect, notificationsRoutes);
    app.use('/api/v1/social-media/projects', protect, requireActiveSubscriptionOrPass, requireActiveProjectBilling, socialProjectRoutes);
    app.use('/api/v1/social-media/engagement', protect, requireActiveSubscriptionOrPass, requireActiveProjectBilling, engagementRoutes);
    app.use(
        '/api/v1/social-media/ai',
        protect,
        requireActiveSubscriptionOrPass,
        createCloudAiRouter({
            generate: async () => {
                stats.llmCalls += 1;
                await new Promise((r) => setTimeout(r, 80));
                return { text: '{"ok":true}', model: 'gpt-4o-mini', provider: 'openai', attempts: [{ provider: 'openai', ok: true }] } as any;
            },
        }),
    );
    app.use('/api/v1/video-agent', protect, requireActiveSubscriptionOrPass, requireActiveProjectBilling, videoAgentRoutes);

    const server = http.createServer(app);
    server.keepAliveTimeout = 65_000;
    server.headersTimeout = 66_000;
    server.listen(PORT, '127.0.0.1', 4096, () => {
        console.log(`[k6-harness] Listening on http://127.0.0.1:${PORT} (poolLimit=${DB_POOL_LIMIT}, dbLatency=${SIM_DB_LATENCY_MS}ms)`);
    });
}

startHarness().catch((err) => {
    console.error('[k6-harness] Fatal:', err);
    process.exit(1);
});

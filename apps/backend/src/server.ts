import path from 'path';
import dotenv from 'dotenv';

// Load environment variables from .env
// Load environment variables from .env
dotenv.config({ path: path.resolve(process.cwd(), '.env'), override: true });
dotenv.config({ path: path.resolve(__dirname, '../.env'), override: true });

import fs from 'fs';
import crypto from 'crypto';
import express, { Request, Response, NextFunction } from 'express';
import http from 'http';
import cors from 'cors';
import helmet from 'helmet';
import compression from 'compression';
import rateLimit from 'express-rate-limit';

import { protect, AuthenticatedRequest } from './middleware/auth';
import { requireActiveSubscriptionOrPass } from './middleware/creator-access-guard';
import authRoutes from './routes/auth.routes';
import { idempotencyMiddleware } from './middleware/idempotency';
import filesRoutes from './routes/files.routes';
import os from 'os';
import {
    copyObjectInR2,
    createR2PresignedGetUrl,
    deleteObjectFromR2,
    deletePrefixFromR2,
    extractR2KeyFromUrl,
    headR2Object,
    isR2Configured,
    materializeHlsToMp4,
    streamFileToR2,
    uploadBufferToR2,
} from './services/storage/r2-storage';
import {
    buildOfficialPreviewR2Keys,
    findOfficialTemplateBySlug,
} from './api/v1/video-agent/official-templates-catalog';
import {
    buildOfficialCarouselPreviewR2Keys,
    findFlagshipTemplate,
} from '@workspace/social-media';
import { prisma } from '@workspace/db';
import { redis } from './config/redis';

// Import existing social media & media editor routers from workspace
const socialMediaRoutes = require('./api/v1/social-media/index').default;
const mediaEditorRoutes = require('./api/v1/media-editor/media-editor.routes').default;
const { oauthCallbackRouter } = require('./api/v1/social-media/accounts/social-account.routes');
const { metaWebhookRouter } = require('./api/v1/social-media/webhooks/meta-webhook.routes');
const { socialBillingWebhookHandler } = require('./api/v1/social-media/billing/social-billing.routes');
const { SocialBillingService } = require('./api/v1/social-media/billing/social-billing.service');
const desktopRoutes = require('./api/v1/desktop/desktop.routes').default;
const videoAgentModule = require('./api/v1/video-agent/video-agent.routes');
const videoAgentRoutes = videoAgentModule.default;
const videoAgentInternalRouter = videoAgentModule.videoAgentInternalRouter;
const captionEditorRoutes = require('./api/v1/caption-editor/caption-editor.routes').default;
const { carouselInternalRouter } = require('./api/v1/social-media/creative/creative.routes');
const { VideoAgentCalendarScheduler } = require('./api/v1/video-agent/video-agent-calendar.service');
const { WorkerAutoscalerService } = require('./services/infra/worker-autoscaler.service');
const { publicShareRouter } = require('./api/v1/social-media/share/share.routes');

const app = express();
const server = http.createServer(app);

app.set('trust proxy', 1);

// Security & Performance
app.use(helmet({ crossOriginResourcePolicy: { policy: 'cross-origin' } }));
app.use(compression({ threshold: 2048 }));

// CORS configuration for mobile and web studios
const allowedOrigins = process.env.CLIENT_URL
    ? process.env.CLIENT_URL.split(',').map((u) => u.trim()).filter(Boolean)
    : ['http://localhost:3000', 'http://localhost:3002', 'http://10.0.2.2:4007'];

function isAllowedCorsOrigin(origin?: string): boolean {
    if (!origin) return true; // Native mobile / desktop / server-to-server clients
    if (allowedOrigins.includes(origin)) return true;
    try {
        const parsed = new URL(origin);
        const host = parsed.hostname.toLowerCase();
        if (host === 'localhost' || host === '127.0.0.1' || host === '10.0.2.2') {
            return true;
        }
        if (
            parsed.protocol === 'https:' &&
            (host === '180workspace.com' ||
                host.endsWith('.180workspace.com') ||
                host === '180core.cloud' ||
                host.endsWith('.180core.cloud') ||
                host === 'vaishora.com' ||
                host.endsWith('.vaishora.com'))
        ) {
            return true;
        }
    } catch {
        return false;
    }
    return false;
}

app.use(
    cors({
        origin: (origin, callback) => {
            if (isAllowedCorsOrigin(origin)) {
                return callback(null, true);
            }
            return callback(null, false);
        },
        credentials: true,
        allowedHeaders: [
            'Content-Type',
            'Authorization',
            'x-requested-with',
            'Accept',
            'Origin',
            'Range',
            'x-device-token',
            'idempotency-key',
            'Idempotency-Key',
            'x-client-platform',
            'x-app-version',
        ],
        exposedHeaders: ['Content-Range', 'X-Content-Range', 'Content-Disposition'],
    })
);

// Body Parsing (capped at 5mb globally to prevent multi-connection V8 heap DoS; binary uploads use multipart / R2 presign)
app.use(
    express.json({
        limit: '5mb',
        verify: (req: any, res, buf) => {
            req.rawBody = buf;
        },
    })
);
app.use(express.urlencoded({ extended: true, limit: '5mb' }));
app.use(idempotencyMiddleware);

// Static file serving for uploads (enforce nosniff + attachment for non-media files)
const SAFE_INLINE_UPLOAD_EXTS = new Set(['.mp4', '.mov', '.webm', '.m4v', '.mp3', '.wav', '.m4a', '.aac', '.ogg', '.png', '.jpg', '.jpeg', '.webp', '.gif', '.pdf']);
const uploadsDir = path.resolve(process.cwd(), 'uploads');
app.use('/uploads', express.static(uploadsDir, {
    setHeaders: (res, filePath) => {
        res.setHeader('X-Content-Type-Options', 'nosniff');
        const ext = path.extname(filePath).toLowerCase();
        if (!SAFE_INLINE_UPLOAD_EXTS.has(ext)) {
            res.setHeader('Content-Disposition', 'attachment');
        }
    },
}));

// Wire automatic JPEG + aspect-ratio normalization & automated carousel storage
// (uses R2 when configured; otherwise writes into local /uploads so every path works seamlessly).
try {
    const {
        setPublishMediaUploader,
        setPublishMediaReader,
        setPublishHlsVideoMaterializer,
        setAutomationAssetStore,
        setScheduledMediaStore,
    } = require('@workspace/social-media');
    const storeBytes = async (key: string, body: Buffer, contentType: string) => {
        if (isR2Configured()) {
            const out = await uploadBufferToR2(body, key, contentType);
            return out.url;
        }
        if (!fs.existsSync(uploadsDir)) fs.mkdirSync(uploadsDir, { recursive: true });
        const keyHash = crypto.createHash('sha1').update(String(key || '')).digest('hex').slice(0, 12);
        const safeBase = path.basename(key).replace(/[^a-zA-Z0-9._-]/g, '_');
        const safeName = `${keyHash}_${safeBase}`;
        await fs.promises.writeFile(path.join(uploadsDir, safeName), body);
        const resolvedPort = process.env.SOCIAL_STUDIO_PORT || process.env.PORT || 4007;
        const baseUrl = (process.env.SOCIAL_MEDIA_PUBLIC_BASE_URL || process.env.API_BASE_URL || `http://localhost:${resolvedPort}`).replace(/\/+$/, '');
        return `${baseUrl}/uploads/${safeName}`;
    };
    setPublishMediaUploader(storeBytes);
    setPublishHlsVideoMaterializer(async (hlsUrl: string, postId: string) => {
        if (!isR2Configured()) return null;
        const tmpDir = await fs.promises.mkdtemp(path.join(os.tmpdir(), 'trimqa-pub-hls-'));
        const outMp4 = path.join(tmpDir, `${postId}.mp4`);
        try {
            await materializeHlsToMp4(hlsUrl, outMp4, ['1080p', '360p']);
            const stat = await fs.promises.stat(outMp4);
            const tmpKey = `publish-tmp/${postId}/${Date.now()}.mp4`;
            const url = await streamFileToR2(outMp4, tmpKey, 'video/mp4');
            return { url, mimeType: 'video/mp4', sizeBytes: stat.size };
        } catch {
            return null;
        } finally {
            await fs.promises.rm(tmpDir, { recursive: true, force: true }).catch(() => {});
        }
    });
    setAutomationAssetStore({ put: storeBytes });
    if (isR2Configured()) {
        setScheduledMediaStore({
            extractKey: extractR2KeyFromUrl,
            copyToKey: copyObjectInR2,
            deleteKey: deleteObjectFromR2,
            deletePrefix: async (prefix: string) => {
                await deletePrefixFromR2(prefix);
            },
        });
    }
    setPublishMediaReader(async (url: string) => {
        const m = /\/uploads\/([^/?#]+)$/.exec(String(url || ''));
        if (!m) return null;
        const safeName = path.basename(decodeURIComponent(m[1]));
        const fullPath = path.join(uploadsDir, safeName);
        if (!fullPath.startsWith(uploadsDir + path.sep)) return null;
        try {
            const bytes = await fs.promises.readFile(fullPath);
            const lower = safeName.toLowerCase();
            const contentType = lower.endsWith('.png')
                ? 'image/png'
                : lower.endsWith('.webp')
                  ? 'image/webp'
                  : lower.endsWith('.gif')
                    ? 'image/gif'
                    : 'image/jpeg';
            return { bytes, contentType };
        } catch {
            return null;
        }
    });
} catch (err: any) {
    console.warn('[Trimqa] Could not register publish media normalizer:', err?.message || err);
}
app.use('/public', express.static(path.resolve(__dirname, '../public')));
app.use('/logo', express.static(path.resolve(__dirname, '../public/logo')));

// Rate Limiting (Redis-backed across PM2 cluster workers, with memory fallback in isolated tests)
function createRedisRateLimitStore() {
    return {
        async increment(key: string) {
            const fullKey = `rl:global:${key}`;
            const windowMs = 15 * 60 * 1000;
            if (redis && redis.status === 'ready') {
                try {
                    const count = await redis.incr(fullKey);
                    if (count === 1) await redis.pexpire(fullKey, windowMs);
                    const pttl = await redis.pttl(fullKey);
                    return {
                        totalHits: count,
                        resetTime: new Date(Date.now() + (pttl > 0 ? pttl : windowMs)),
                    };
                } catch {}
            }
            return { totalHits: 1, resetTime: new Date(Date.now() + windowMs) };
        },
        async decrement(key: string) {
            if (redis && redis.status === 'ready') {
                await redis.decr(`rl:global:${key}`).catch(() => {});
            }
        },
        async resetKey(key: string) {
            if (redis && redis.status === 'ready') {
                await redis.del(`rl:global:${key}`).catch(() => {});
            }
        },
    };
}

const useRedisRl = Boolean(redis && redis.status === 'ready') || process.env.NODE_ENV === 'production';
const globalLimiter = rateLimit({
    windowMs: 15 * 60 * 1000,
    max: Math.max(5000, Number(process.env.GLOBAL_RATE_LIMIT_MAX || 12000)),
    standardHeaders: true,
    legacyHeaders: false,
    validate: { trustProxy: false },
    ...(useRedisRl && redis ? { store: createRedisRateLimitStore() as any } : {}),
    skip: (req) => {
        const ip = req.ip || req.socket?.remoteAddress || '';
        return ip === '127.0.0.1' || ip === '::1' || ip === '::ffff:127.0.0.1';
    },
});
app.use(globalLimiter);

// ─── Health Checks ─────────────────────────────────────────────────────────────
app.get('/health', (req: Request, res: Response) => {
    let schedulerRunning = false;
    try {
        const { SocialPublishScheduler } = require('@workspace/social-media');
        schedulerRunning = Boolean(SocialPublishScheduler.isRunning?.());
    } catch {}
    res.json({
        status: 'healthy',
        service: 'trimqa-backend',
        timestamp: new Date().toISOString(),
        scheduler: {
            enabled: process.env.DISABLE_SCHEDULER !== 'true',
            running: schedulerRunning,
        },
        storage: {
            r2Configured: isR2Configured(),
        },
        ai: {
            geminiConfigured: Boolean(process.env.GEMINI_API_KEY?.trim()),
            openAiConfigured: Boolean(process.env.OPENAI_API_KEY?.trim()),
        },
        oauth: {
            googleConfigured: Boolean(
                (process.env.GOOGLE_CLIENT_ID || process.env.YOUTUBE_CLIENT_ID)?.trim() &&
                (process.env.GOOGLE_CLIENT_SECRET || process.env.YOUTUBE_CLIENT_SECRET)?.trim()
            ),
            metaConfigured: Boolean(process.env.META_APP_ID?.trim() && process.env.META_APP_SECRET?.trim()),
            linkedinConfigured: Boolean(process.env.LINKEDIN_CLIENT_ID?.trim() && process.env.LINKEDIN_CLIENT_SECRET?.trim()),
        },
    });
});

app.get('/', (req: Request, res: Response) => {
    res.json({
        service: 'Trimqa Dedicated API',
        status: 'online',
        version: '1.0.0',
        environment: process.env.NODE_ENV || 'development',
    });
});

// ─── Public OAuth, App Links, Smart Share & Webhook Handlers ─────────────────
app.use('/', publicShareRouter);
app.use('/v1/social-media/accounts/oauth', oauthCallbackRouter);
app.use('/api/v1/social-media/accounts/oauth', oauthCallbackRouter);

app.use('/v1/social-media/webhooks/meta', metaWebhookRouter);
app.use('/api/v1/social-media/webhooks/meta', metaWebhookRouter);

app.post('/v1/social-media/billing/webhook', socialBillingWebhookHandler);
app.post('/api/v1/social-media/billing/webhook', socialBillingWebhookHandler);

// ─── Creator Billing, Plans, Pay Modal & Checkout (Resilient so creators can view pricing & pay) ──
const socialBillingRoutes = require('./api/v1/social-media/billing/social-billing.routes').default;
app.use('/api/v1/social-media/billing', socialBillingRoutes);
app.use('/v1/social-media/billing', socialBillingRoutes);


// ─── Creator Authentication & Identity ─────────────────────────────────────────
app.use('/api/auth', authRoutes);
app.use('/auth', authRoutes);
app.use('/api/oauth', authRoutes);
app.use('/oauth', authRoutes);
app.use('/api/v1/identity/oauth', authRoutes);
app.use('/api/v1/auth', authRoutes);

// ─── Media Storage & File Uploads ─────────────────────────────────────────────
app.use('/api/files', filesRoutes);
app.use('/files', filesRoutes);

// ─── Social Media Domain Routes ───────────────────────────────────────────────
// Public official carousel preview PNG redirect before `protect` middleware
app.get(
    ['/api/v1/social-media/creative/official/:archetypeKey/slides/:file', '/v1/social-media/creative/official/:archetypeKey/slides/:file'],
    async (req: Request, res: Response) => {
        try {
            const key = String(req.params.archetypeKey || '').trim();
            const def = findFlagshipTemplate(key);
            if (!def) return res.status(404).json({ success: false, error: 'Official carousel template not found' });
            if (!isR2Configured()) return res.status(404).json({ success: false, error: 'Preview storage unavailable' });
            const fileRaw = String(req.params.file || '1.png');
            const idx = Math.max(1, Math.min(12, parseInt(fileRaw.replace(/\D+/g, ''), 10) || 1));
            const r2Key = buildOfficialCarouselPreviewR2Keys(def.archetypeKey, 12)[idx - 1];
            const head = await headR2Object(r2Key).catch(() => null);
            if (!head) return res.status(404).json({ success: false, error: 'Official carousel preview not uploaded yet' });
            res.setHeader('Cache-Control', 'public, max-age=300');
            return res.redirect(302, createR2PresignedGetUrl(r2Key, 3600));
        } catch (err: any) {
            return res.status(500).json({ success: false, error: err?.message || 'Carousel preview load failed' });
        }
    }
);

// Mount protected social media endpoints
app.use('/api/v1/social-media', protect, socialMediaRoutes);
app.use('/v1/social-media', protect, socialMediaRoutes);
app.use('/social-media', protect, socialMediaRoutes);

// ─── Media Editor & Studio Engine (Transcriptions, Captions, AI Director) ─────
app.use('/api/v1/media-editor', protect, requireActiveSubscriptionOrPass, mediaEditorRoutes);
app.use('/v1/media-editor', protect, requireActiveSubscriptionOrPass, mediaEditorRoutes);
app.use('/media-editor', protect, requireActiveSubscriptionOrPass, mediaEditorRoutes);

// ─── Shorts Caption & Template Sandbox Editor ─────────────────────────────────
app.use('/api/v1/caption-editor', protect, requireActiveSubscriptionOrPass, captionEditorRoutes);
app.use('/v1/caption-editor', protect, requireActiveSubscriptionOrPass, captionEditorRoutes);

// ─── Creator Feature Flags & Billing Compatibility ────────────────────────────
app.get('/api/feature-flags', (req: Request, res: Response) => {
    res.json({
        socialMedia: true,
        mediaStudio: true,
        aiDirector: true,
        unlimitedPublishing: true,
    });
});

app.get('/api/billing', protect, async (req: AuthenticatedRequest, res: Response) => {
    try {
        const userId = req.user?.id || 'creator_user';
        const status = await SocialBillingService.getBillingStatus(userId, req.user?.email);
        return res.json({
            status: status.canAccess ? 'active' : 'expired',
            plan: status.hasActiveSubscription ? 'pro_monthly' : status.hasActivePass ? 'daily_pass' : 'none',
            canAccess: status.canAccess,
            isPaidPlan: status.canAccess,
            isExpired: !status.canAccess,
            enabledApps: status.canAccess ? ['social-media', 'social_media'] : [],
        });
    } catch (err: any) {
        console.error('[Billing] check failed:', err?.message || err);
        return res.status(500).json({ success: false, error: 'BILLING_CHECK_FAILED', message: 'Could not verify subscription status.' });
    }
});

// Real Redis-backed Desktop/Mobile device registration, revocation, and push token routes
app.use('/api/desktop', protect, desktopRoutes);
app.use('/desktop', protect, desktopRoutes);

// ─── Isolated Video Agent & Public Official Template Preview Stream ───────────
app.get(
    ['/api/v1/video-agent/templates/official/:slug/media', '/v1/video-agent/templates/official/:slug/media'],
    async (req: Request, res: Response) => {
        try {
            const slug = String(req.params.slug || '').trim();
            const def = findOfficialTemplateBySlug(slug);
            if (!def) return res.status(404).json({ success: false, error: 'Official template not found' });
            if (!isR2Configured()) return res.status(404).json({ success: false, error: 'Preview storage unavailable' });
            const kind = String(req.query.kind || 'video').toLowerCase() === 'thumb' ? 'thumb' : 'video';
            const keys = buildOfficialPreviewR2Keys(def.slug);
            const r2Key = kind === 'thumb' ? keys.thumbKey : keys.videoKey;
            const head = await headR2Object(r2Key).catch(() => null);
            if (!head) return res.status(404).json({ success: false, error: 'Official preview not uploaded yet' });
            res.setHeader('Cache-Control', 'public, max-age=300');
            return res.redirect(302, createR2PresignedGetUrl(r2Key, 3600));
        } catch (err: any) {
            return res.status(500).json({ success: false, error: err?.message || 'Preview load failed' });
        }
    }
);
app.use('/api/v1/video-agent', protect, requireActiveSubscriptionOrPass, videoAgentRoutes);
app.use('/v1/video-agent', protect, requireActiveSubscriptionOrPass, videoAgentRoutes);
app.use('/internal/video-agent', videoAgentInternalRouter);
app.use('/internal/carousel', carouselInternalRouter);

// ─── Error Handling ───────────────────────────────────────────────────────────
app.use((err: any, req: Request, res: Response, next: NextFunction) => {
    console.error('[Trimqa Error]:', err);
    const status = Number(err?.status || err?.statusCode) || 500;
    const isServerErr = status >= 500;
    res.status(status).json({
        success: false,
        code: err.code || 'INTERNAL_ERROR',
        error: isServerErr
            ? 'An unexpected server error occurred'
            : (err.message || 'Request error'),
    });
});

app.use((req: Request, res: Response) => {
    res.status(404).json({
        success: false,
        error: `Route ${req.method} ${req.url} not found`,
    });
});

// ─── Start Server ─────────────────────────────────────────────────────────────
const PORT = process.env.SOCIAL_STUDIO_PORT || process.env.PORT || 4007;

// Tune Node HTTP keep-alive & header timeouts to stay safely above Nginx keepalive (60s)
server.keepAliveTimeout = 65_000;
server.headersTimeout = 66_000;
server.requestTimeout = 120_000;

server.listen(Number(PORT), '0.0.0.0', 4096, () => {
    console.log(`🚀 Trimqa Dedicated Backend running on port ${PORT}`);
    console.log(`📡 Base URL: http://localhost:${PORT}`);
    console.log(`🔗 Health Check: http://localhost:${PORT}/health`);
    const isPrimaryClusterWorker = !process.env.NODE_APP_INSTANCE || process.env.NODE_APP_INSTANCE === '0';
    if (process.env.DISABLE_SCHEDULER !== 'true' && isPrimaryClusterWorker) {
        try {
            const { SocialPublishScheduler } = require('@workspace/social-media');
            SocialPublishScheduler.start();
        } catch (err: any) {
            console.warn('[Trimqa] Could not start SocialPublishScheduler:', err?.message || err);
        }
        try {
            VideoAgentCalendarScheduler.start(30_000);
        } catch (err: any) {
            console.warn('[Trimqa] Could not start VideoAgentCalendarScheduler:', err?.message || err);
        }
        try {
            WorkerAutoscalerService.start();
        } catch (err: any) {
            console.warn('[Trimqa] Could not start WorkerAutoscalerService:', err?.message || err);
        }
    }
});

const shutdown = (signal: string) => {
    console.log(`[Trimqa] Received ${signal}; shutting down gracefully...`);
    try {
        const { SocialPublishScheduler } = require('@workspace/social-media');
        SocialPublishScheduler.stop?.();
        VideoAgentCalendarScheduler.stop?.();
        WorkerAutoscalerService.stop?.();
    } catch {}
    server.close(async () => {
        await Promise.allSettled([
            prisma?.$disconnect?.(),
            redis?.quit?.(),
        ]);
        process.exit(0);
    });
    setTimeout(() => process.exit(0), 10_000).unref();
};
process.on('SIGTERM', () => shutdown('SIGTERM'));
process.on('SIGINT', () => shutdown('SIGINT'));

export default app;

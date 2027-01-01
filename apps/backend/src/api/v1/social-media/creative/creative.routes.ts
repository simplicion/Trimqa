/**
 * Creative engine endpoints (WS3 + Carousel Engine v2).
 * Mounted at /api/v1/social-media/projects/:id/creative.
 *
 * Legacy WS3 routes:
 *   GET  /status
 *   POST /carousels
 *   POST /static-posts
 *   GET  /jobs/:jobId
 *   POST /jobs/:jobId/slides/:index/regenerate
 *   POST /thumbnails
 *   POST /thumbnails/render
 *
 * Carousel Engine v2 routes (strictly isolated per userId + projectId):
 *   GET    /templates                                 Flagship + project custom templates + favorites + learning scores
 *   POST   /templates/:templateId/favorite            Toggle favorite star per project
 *   POST   /templates/upload-reference                Presigned R2 URL (or local fallback) for custom template references
 *   POST   /templates/custom                          Enqueue build_template CLI session (1-4 refs + prompt -> 6 sample slides)
 *   DELETE /templates/:templateId                     Delete project-owned custom template
 *   GET    /stock                                     Project Library + Pexels + Pixabay + Openverse image search
 *   POST   /sessions                                  Enqueue render_carousel session for render-worker Playwright Chromium
 *   GET    /sessions                                  List project carousel render sessions
 *   GET    /sessions/:sessionId                       Poll session progress + PNG slides + PDF + QA report
 *   POST   /sessions/:sessionId/slides/:index/regenerate  Enqueue 1-slide CLI revision + re-render PDF
 *   POST   /performance                               Record carousel engagement metrics -> self-learning memory
 */
import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import { Router, Request, Response } from 'express';
import { prisma } from '@workspace/db';
import { WorkerAutoscalerService } from '../../../../services/infra/worker-autoscaler.service';
import {
    assertSafeMediaUrl,
    CarouselLearningService,
    findFlagshipTemplate,
    FLAGSHIP_CAROUSEL_TEMPLATES,
    searchCarouselStockImages,
    StudioLibraryService,
    type AssetStore,
    type CreativeService,
} from '@workspace/social-media';
import {
    createR2PresignedPutUrl,
    deleteObjectFromR2,
    isR2Configured,
    uploadBufferToR2,
} from '../../../../services/storage/r2-storage';
import { NotificationService } from '../../../../services/notifications/notification.service';
import { providerPriorityRank } from '../../video-agent/video-agent.service';
import { decrementCycleCounterOnFailure, getRequestEntitlements, incrementCycleCounter, serializePlanError } from '../../../../middleware/plan-feature-guard';

const creativeUploadsDir = path.resolve(process.cwd(), 'uploads');

export const r2AssetStore: AssetStore = {
    assertConfigured: () => {},
    put: async (key, body, contentType) => {
        if (isR2Configured()) {
            const out = await uploadBufferToR2(body, key, contentType);
            return out.url;
        }
        if (!fs.existsSync(creativeUploadsDir)) fs.mkdirSync(creativeUploadsDir, { recursive: true });
        const keyHash = crypto.createHash('sha1').update(String(key || '')).digest('hex').slice(0, 12);
        const safeBase = path.basename(key).replace(/[^a-zA-Z0-9._-]/g, '_');
        const safeName = `${keyHash}_${safeBase}`;
        await fs.promises.writeFile(path.join(creativeUploadsDir, safeName), body);
        const port = process.env.SOCIAL_STUDIO_PORT || process.env.PORT || 4007;
        const baseUrl = (process.env.SOCIAL_MEDIA_PUBLIC_BASE_URL || process.env.API_BASE_URL || `http://localhost:${port}`).replace(/\/+$/, '');
        return `${baseUrl}/uploads/${safeName}`;
    },
};

let singleton: CreativeService | null = null;
const defaultService = (): CreativeService => {
    if (!singleton) singleton = require('@workspace/social-media').createDefaultCreativeService({ store: r2AssetStore });
    return singleton!;
};

function sendError(res: Response, err: any) {
    if (err?.name === 'PlanFeatureLockedError' || String(err?.code || '').startsWith('PLAN_')) {
        return res.status(403).json(serializePlanError(err));
    }
    if (err?.name === 'CreativeError' && err.status) {
        return res.status(err.status).json({ success: false, code: err.code, error: err.message, ...(err.details ? { details: err.details } : {}) });
    }
    if (err?.status && err?.code && typeof err.status === 'number') {
        return res.status(err.status).json({ success: false, code: err.code, error: err.message });
    }
    console.error('[creative.routes] unexpected error', err);
    return res.status(500).json({ success: false, code: 'INTERNAL', error: 'Unexpected error' });
}

const ctxOf = (req: Request) => ({
    userId: String((req as any).user?.id || ''),
    projectId: String(req.params.id),
});

async function requireOwnedProject(db: any, userId: string, projectId: string) {
    const p = await db.project?.findFirst?.({
        where: { id: projectId, userId, projectType: 'social_media', deletedAt: null },
        select: { id: true, name: true },
    });
    if (!p) {
        const err: any = new Error('Project not found');
        err.status = 404;
        err.code = 'PROJECT_NOT_FOUND';
        throw err;
    }
    return p;
}

async function pickPreferredProjectCli(db: any, userId: string, projectId: string, requestedAccountId?: string, requestedProvider?: string) {
    const accounts: any[] =
        (await db.userVideoAgentAccount?.findMany?.({
            where: { userId, projectId, status: 'CONNECTED' },
        })) || [];
    if (accounts.length === 0) return null;
    if (requestedAccountId) {
        const match = accounts.find((a) => String(a.id) === String(requestedAccountId));
        if (match) return match;
    }
    if (requestedProvider) {
        const match = accounts.find((a) => String(a.provider) === String(requestedProvider));
        if (match) return match;
    }
    const nowMs = Date.now();
    const eligible = accounts.filter((a) => !a.quotaResetAt || new Date(a.quotaResetAt).getTime() <= nowMs);
    const pool = eligible.length > 0 ? eligible : accounts;
    pool.sort((a, b) => {
        if (Boolean(a.isDefault) !== Boolean(b.isDefault)) return a.isDefault ? -1 : 1;
        const ia = providerPriorityRank(String(a.provider));
        const ib = providerPriorityRank(String(b.provider));
        return ia - ib;
    });
    return pool[0] || null;
}

export function createCreativeRouter(getService: () => CreativeService = defaultService, customDb?: any) {
    const router = Router({ mergeParams: true });
    const dbOf = () => customDb || (prisma as any);

    const guard = (fn: (req: Request, res: Response, ctx: ReturnType<typeof ctxOf>) => Promise<any>) => async (req: Request, res: Response) => {
        try {
            const ctx = ctxOf(req);
            if (!ctx.userId) return res.status(401).json({ success: false, code: 'UNAUTHORIZED', error: 'Authentication required' });
            await fn(req, res, ctx);
        } catch (err) {
            sendError(res, err);
        }
    };

    // ─── Legacy WS3 synchronous/in-memory routes (kept 100% compatible) ───────────────────────────

    router.post('/thumbnails', guard(async (req, res, ctx) => {
        res.json({ success: true, ...(await getService().designThumbnails(ctx, req.body || {})) });
    }));

    router.post('/thumbnails/render', guard(async (req, res, ctx) => {
        res.json({ success: true, ...(await getService().renderThumbnailManual(ctx, req.body || {})) });
    }));

    router.get('/status', guard(async (_req, res, ctx) => {
        res.json({ success: true, ...(await getService().getStatus(ctx)) });
    }));

    router.post('/carousels', guard(async (req, res, ctx) => {
        const db = dbOf();
        const ent = await getRequestEntitlements(req, db);
        let incremented = false;
        if (ent && ent.maxCarouselsPerMonth != null) {
            await incrementCycleCounter(ctx.userId, ent.cycleKey, ent.planId, 'carouselsCount', ent.maxCarouselsPerMonth, db);
            incremented = true;
        }
        try {
            const job = await getService().startCarousel(ctx, req.body || {});
            res.status(202).json({ success: true, job });
        } catch (err) {
            if (incremented && ent) {
                await decrementCycleCounterOnFailure(ctx.userId, ent.cycleKey, 'carouselsCount', db);
            }
            throw err;
        }
    }));

    router.post('/static-posts', guard(async (req, res, ctx) => {
        const db = dbOf();
        const ent = await getRequestEntitlements(req, db);
        let incremented = false;
        if (ent && ent.maxTextPostsPerMonth != null) {
            await incrementCycleCounter(ctx.userId, ent.cycleKey, ent.planId, 'textPostsCount', ent.maxTextPostsPerMonth, db);
            incremented = true;
        }
        try {
            const job = await getService().startStaticPost(ctx, req.body || {});
            res.status(202).json({ success: true, job });
        } catch (err) {
            if (incremented && ent) {
                await decrementCycleCounterOnFailure(ctx.userId, ent.cycleKey, 'textPostsCount', db);
            }
            throw err;
        }
    }));

    router.get('/jobs/:jobId', guard(async (req, res, ctx) => {
        const job = await getService().getJob(ctx, String(req.params.jobId));
        res.json({ success: true, job });
    }));

    router.post('/jobs/:jobId/slides/:index/regenerate', guard(async (req, res, ctx) => {
        const index = Number(req.params.index);
        const job = await getService().regenerateSlide(ctx, String(req.params.jobId), index, req.body || {});
        res.status(202).json({ success: true, job });
    }));

    // ─── Carousel Engine v2 Template Gallery, Reference Upload & Custom Builder ──────────────────

    router.get('/templates', guard(async (req, res, ctx) => {
        const db = dbOf();
        await requireOwnedProject(db, ctx.userId, ctx.projectId);

        const category = typeof req.query.category === 'string' ? req.query.category.trim() : '';
        const q = typeof req.query.q === 'string' ? req.query.q.trim().toLowerCase() : '';
        const favOnly = req.query.favorite === 'true' || req.query.favorites === 'true';

        const [customRows, learning] = await Promise.all([
            db.carouselTemplate?.findMany?.({
                where: { userId: ctx.userId, projectId: ctx.projectId, isSystem: false },
                orderBy: [{ isFavorite: 'desc' }, { updatedAt: 'desc' }],
            }).catch(() => []) ?? [],
            CarouselLearningService.getProjectRecommendations(db, ctx.userId, ctx.projectId),
        ]);

        const recommendedKey = learning.bestPick?.archetypeKey || 'business_colorblock_cutout';

        const systemTemplates = FLAGSHIP_CAROUSEL_TEMPLATES.map((t) => {
            const perf = learning.scores.get(t.archetypeKey);
            const isFavorite = learning.favoriteSystemKeys.has(t.archetypeKey) || learning.favoriteSystemKeys.has(t.id);
            return {
                id: t.id,
                archetypeKey: t.archetypeKey,
                name: t.name,
                category: t.category,
                description: t.description,
                aspectRatio: t.aspectRatio,
                slideCountDefault: t.slideCountDefault,
                isSystem: true,
                isFavorite,
                isRecommended: t.archetypeKey === recommendedKey,
                avgPerformanceScore: perf?.decayedAvgScore ?? 0,
                sampleCount: perf?.sampleCount ?? 0,
                supportsCutouts: t.supportsCutouts,
                supportsPanoramic: t.supportsPanoramic,
                designTokens: t.designTokens,
                sampleSlides: t.sampleSlides,
                previewSlideUrls: [] as string[],
            };
        });

        const customTemplates = (customRows || []).map((r: any) => ({
            id: String(r.id),
            archetypeKey: String(r.archetypeKey || 'custom_html'),
            name: String(r.name || 'Custom Template'),
            category: String(r.category || 'Custom'),
            description: String(r.description || ''),
            aspectRatio: String(r.aspectRatio || '4:5'),
            slideCountDefault: Number(r.slideCountDefault || 6),
            isSystem: false,
            isFavorite: Boolean(r.isFavorite),
            isRecommended: false,
            avgPerformanceScore: Number(r.avgPerformanceScore || 0),
            useCount: Number(r.useCount || 0),
            supportsCutouts: true,
            supportsPanoramic: false,
            designTokens: r.designTokensJson || {},
            sampleSlides: Array.isArray(r.sampleSlidesJson) ? r.sampleSlidesJson : [],
            previewSlideUrls: Array.isArray(r.previewSlideUrlsJson) ? r.previewSlideUrlsJson : [],
            referenceImageUrls: Array.isArray(r.referenceImageUrlsJson) ? r.referenceImageUrlsJson : [],
            generatedByProvider: r.generatedByProvider || null,
            createdAt: r.createdAt,
        }));

        let all = [...customTemplates, ...systemTemplates];
        if (category && category.toLowerCase() !== 'all') {
            if (category.toLowerCase() === 'favorites') {
                all = all.filter((t) => t.isFavorite);
            } else if (category.toLowerCase() === 'custom' || category.toLowerCase() === 'my custom') {
                all = all.filter((t) => !t.isSystem || t.category.toLowerCase() === 'custom');
            } else {
                all = all.filter((t) => t.category.toLowerCase() === category.toLowerCase());
            }
        }
        if (favOnly) all = all.filter((t) => t.isFavorite);
        if (q) {
            all = all.filter(
                (t) =>
                    t.name.toLowerCase().includes(q) ||
                    t.category.toLowerCase().includes(q) ||
                    t.description.toLowerCase().includes(q)
            );
        }

        res.json({
            success: true,
            recommendedArchetypeKey: recommendedKey,
            templates: all,
        });
    }));

    router.post('/templates/:templateId/favorite', guard(async (req, res, ctx) => {
        const db = dbOf();
        await requireOwnedProject(db, ctx.userId, ctx.projectId);
        const templateId = String(req.params.templateId);
        const favorite = req.body?.favorite !== undefined ? Boolean(req.body.favorite) : true;

        const sys = findFlagshipTemplate(templateId);
        if (sys) {
            const memKey = `carousel:fav:${sys.archetypeKey}`;
            const existing = await db.agentMemory?.findFirst?.({
                where: { userId: ctx.userId, projectId: ctx.projectId, kind: 'preference', key: memKey },
            });
            if (existing) {
                await db.agentMemory.updateMany({
                    where: { id: existing.id, userId: ctx.userId, projectId: ctx.projectId },
                    data: { text: favorite ? `Favorited template ${sys.name}` : `Unfavorited template ${sys.name}`, payload: { favorite } },
                });
            } else {
                await db.agentMemory?.create?.({
                    data: {
                        userId: ctx.userId,
                        projectId: ctx.projectId,
                        kind: 'preference',
                        scope: 'creative',
                        key: memKey,
                        text: favorite ? `Favorited template ${sys.name}` : `Unfavorited template ${sys.name}`,
                        payload: { favorite },
                        weight: 1,
                    },
                });
            }
            return res.json({ success: true, templateId: sys.id, isFavorite: favorite });
        }

        const custom = await db.carouselTemplate?.findFirst?.({
            where: { id: templateId, userId: ctx.userId, projectId: ctx.projectId },
            select: { id: true },
        });
        if (!custom) return res.status(404).json({ success: false, code: 'NOT_FOUND', error: 'Template not found in this project.' });
        await db.carouselTemplate.updateMany({
            where: { id: custom.id, userId: ctx.userId, projectId: ctx.projectId },
            data: { isFavorite: favorite },
        });
        res.json({ success: true, templateId: custom.id, isFavorite: favorite });
    }));

    router.post('/templates/upload-reference', guard(async (req, res, ctx) => {
        const db = dbOf();
        await requireOwnedProject(db, ctx.userId, ctx.projectId);
        const filename = String(req.body?.filename || 'reference.png').replace(/[^a-zA-Z0-9._-]/g, '_');
        const ext = (path.extname(filename) || '.png').toLowerCase();
        const safeExt = ['.png', '.jpg', '.jpeg', '.webp'].includes(ext) ? ext : '.png';
        const contentType = String(req.body?.contentType || 'image/png');
        const key = `carousel-templates/${ctx.userId}/${ctx.projectId}/refs/${crypto.randomUUID()}${safeExt}`;

        if (typeof req.body?.dataBase64 === 'string' && req.body.dataBase64.length > 0) {
            const cleaned = req.body.dataBase64.replace(/^data:[^;]+;base64,/, '');
            const buf = Buffer.from(cleaned, 'base64');
            if (buf.length > 15 * 1024 * 1024) {
                return res.status(413).json({ success: false, code: 'FILE_TOO_LARGE', error: 'Reference image must be <= 15 MB.' });
            }
            const publicUrl = await r2AssetStore.put(key, buf, contentType);
            return res.status(201).json({ success: true, key, publicUrl, uploadUrl: null });
        }

        if (isR2Configured()) {
            const presigned = createR2PresignedPutUrl(key, 900);
            return res.json({ success: true, ...presigned });
        }

        return res.status(400).json({
            success: false,
            code: 'BASE64_OR_R2_REQUIRED',
            error: 'Provide base64 image payload or configure R2 storage.',
        });
    }));

    router.post('/templates/custom', guard(async (req, res, ctx) => {
        const db = dbOf();
        await requireOwnedProject(db, ctx.userId, ctx.projectId);

        const prompt = String(req.body?.prompt || '').trim();
        const name = String(req.body?.name || '').trim();
        const refUrls: string[] = Array.isArray(req.body?.referenceUrls)
            ? req.body.referenceUrls.map((u: any) => String(u || '').trim()).filter(Boolean).slice(0, 5)
            : [];
        const refAssetIds: string[] = Array.isArray(req.body?.referenceAssetIds)
            ? req.body.referenceAssetIds.map((id: any) => String(id || '').trim()).filter(Boolean).slice(0, 5)
            : [];
        for (const u of refUrls) {
            try {
                await assertSafeMediaUrl('carousel', u);
            } catch {
                return res.status(400).json({
                    success: false,
                    code: 'INVALID_REFERENCE_URL',
                    error: 'Reference URLs must be valid public HTTPS URLs.',
                });
            }
        }

        if (prompt.length < 3 && refUrls.length === 0) {
            return res.status(400).json({
                success: false,
                code: 'INVALID_INPUT',
                error: 'Provide a style prompt or attach 1-5 reference carousel screenshots.',
            });
        }

        // Link Library reference assets into protected Required Assets folder immediately
        const linkedAssetIds = await StudioLibraryService.linkAssetsToRequiredFolder(
            ctx.userId,
            ctx.projectId,
            [...refAssetIds, ...refUrls],
            db,
        ).catch(() => refAssetIds);

        const cli = await pickPreferredProjectCli(
            db,
            ctx.userId,
            ctx.projectId,
            req.body?.agentAccountId,
            req.body?.provider
        );

        const format = req.body?.aspectRatio === '1:1' || req.body?.format === 'square' ? 'square' : 'portrait';
        const combinedPrompt = [name ? `Template Name: ${name}` : '', prompt].filter(Boolean).join('\n');

        const session = await db.carouselRenderSession.create({
            data: {
                userId: ctx.userId,
                projectId: ctx.projectId,
                kind: 'build_template',
                mode: 'custom_template',
                status: 'queued',
                progressPercent: 0,
                progressMessage: 'Queued custom template builder...',
                provider: String(cli?.provider || 'ANTIGRAVITY'),
                agentAccountId: cli?.id || null,
                topicOrPrompt: combinedPrompt || 'Custom Carousel Style Template',
                format,
                slideCount: 6,
                useStockPhotos: req.body?.useStockPhotos !== false,
                useCutouts: req.body?.useCutouts !== false,
                usePanoramic: Boolean(req.body?.usePanoramic),
                referenceAssetUrlsJson: refUrls,
                libraryAssetIdsJson: linkedAssetIds,
                expiresAt: new Date(Date.now() + 24 * 3600 * 1000),
            },
        });

        void WorkerAutoscalerService.wakeForRenderDemand('carousel_build_template').catch(() => {});

        res.status(202).json({ success: true, session });
    }));

    router.patch('/templates/:templateId', guard(async (req, res, ctx) => {
        const db = dbOf();
        await requireOwnedProject(db, ctx.userId, ctx.projectId);
        const existing = await db.carouselTemplate?.findFirst?.({
            where: { id: String(req.params.templateId), userId: ctx.userId, projectId: ctx.projectId, isSystem: false },
            select: { id: true },
        });
        if (!existing) {
            return res.status(404).json({ success: false, code: 'NOT_FOUND', error: 'Custom template not found.' });
        }
        const patch: Record<string, any> = {};
        if (typeof req.body?.name === 'string' && req.body.name.trim().length >= 2) {
            patch.name = req.body.name.trim().slice(0, 80);
        }
        if (typeof req.body?.description === 'string') {
            patch.description = req.body.description.trim().slice(0, 400);
        }
        if (typeof req.body?.category === 'string' && req.body.category.trim().length > 0) {
            patch.category = req.body.category.trim().slice(0, 40);
        }
        if (req.body?.isFavorite !== undefined) {
            patch.isFavorite = Boolean(req.body.isFavorite);
        }
        await db.carouselTemplate.updateMany({
            where: { id: existing.id, userId: ctx.userId, projectId: ctx.projectId },
            data: patch,
        });
        res.json({ success: true, templateId: existing.id, updated: patch });
    }));

    router.delete('/templates/:templateId', guard(async (req, res, ctx) => {
        const db = dbOf();
        await requireOwnedProject(db, ctx.userId, ctx.projectId);
        const existing = await db.carouselTemplate?.findFirst?.({
            where: { id: String(req.params.templateId), userId: ctx.userId, projectId: ctx.projectId, isSystem: false },
            select: { id: true, referenceAssetIdsJson: true, referenceImageUrlsJson: true },
        });
        const del = await db.carouselTemplate?.deleteMany?.({
            where: { id: String(req.params.templateId), userId: ctx.userId, projectId: ctx.projectId, isSystem: false },
        });
        if (!del?.count) {
            return res.status(404).json({ success: false, code: 'NOT_FOUND', error: 'Custom template not found.' });
        }
        const orphanRefs = [
            ...(Array.isArray(existing?.referenceAssetIdsJson) ? existing.referenceAssetIdsJson : []),
            ...(Array.isArray(existing?.referenceImageUrlsJson) ? existing.referenceImageUrlsJson : []),
        ];
        if (orphanRefs.length > 0) {
            const cleanup = await StudioLibraryService.cleanupOrphanRequiredAssets(ctx.userId, ctx.projectId, orphanRefs, db).catch(() => ({ deletedIds: [], r2KeysToDelete: [] }));
            for (const key of cleanup.r2KeysToDelete) {
                await deleteObjectFromR2(key).catch(() => {});
            }
        }
        res.json({ success: true, deletedId: String(req.params.templateId) });
    }));

    // ─── Stock & Project Library Image Search ────────────────────────────────────────────────────

    router.get('/stock', guard(async (req, res, ctx) => {
        const db = dbOf();
        await requireOwnedProject(db, ctx.userId, ctx.projectId);
        const q = String(req.query.q || 'creator studio').trim();
        const orientation = req.query.orientation === 'square' ? 'square' : req.query.orientation === 'landscape' ? 'landscape' : 'portrait';
        const limit = Math.max(1, Math.min(24, Number(req.query.limit || 12)));

        const libraryRows: any[] =
            (await db.studioMediaAsset
                ?.findMany?.({
                    where: { userId: ctx.userId, projectId: ctx.projectId, deletedAt: null, type: 'image' },
                    orderBy: { createdAt: 'desc' },
                    take: 6,
                    select: { id: true, name: true, r2Url: true },
                })
                .catch(() => [])) || [];

        const libraryAssets = libraryRows
            .filter((r) => r.r2Url)
            .map((r) => ({
                sourceId: `library:${r.id}`,
                provider: 'library' as const,
                title: String(r.name || 'Project Library Image'),
                url: String(r.r2Url),
                previewUrl: String(r.r2Url),
                attribution: 'Project Library',
                license: 'Owned Asset',
                width: 1080,
                height: 1350,
            }));

        const { getOrSetCacheJson } = require('@workspace/db');
        const stock = await getOrSetCacheJson(
            `creative:stock:v1:${orientation}:${limit}:${q.toLowerCase()}`,
            900,
            () => searchCarouselStockImages({ query: q, limit, orientation }),
            { l1CapSec: 60 },
        );
        res.json({ success: true, assets: [...libraryAssets, ...stock].slice(0, limit) });
    }));

    // ─── Carousel Engine v2 Async Worker Sessions ────────────────────────────────────────────────

    router.post('/sessions', guard(async (req, res, ctx) => {
        const db = dbOf();
        await requireOwnedProject(db, ctx.userId, ctx.projectId);

        const topicOrPrompt = String(req.body?.topicOrPrompt || req.body?.brief || req.body?.headline || '').trim();
        if (topicOrPrompt.length < 2) {
            return res.status(400).json({ success: false, code: 'INVALID_INPUT', error: 'Provide a topic, script, or prompt.' });
        }

        const format = req.body?.format === 'square' ? 'square' : 'portrait';
        const slideCount = Math.max(2, Math.min(12, Number(req.body?.slideCount || 6)));
        const templateId = typeof req.body?.templateId === 'string' ? req.body.templateId.trim() : null;
        if (templateId && !findFlagshipTemplate(templateId)) {
            const ownedTpl = await db.carouselTemplate?.findFirst?.({
                where: { id: templateId, userId: ctx.userId, projectId: ctx.projectId },
                select: { id: true },
            });
            if (!ownedTpl) {
                return res.status(404).json({ success: false, code: 'TEMPLATE_NOT_FOUND', error: 'Template not found in this project.' });
            }
        }

        const cli = await pickPreferredProjectCli(
            db,
            ctx.userId,
            ctx.projectId,
            req.body?.agentAccountId,
            req.body?.provider
        );

        const refUrls: string[] = Array.isArray(req.body?.referenceUrls)
            ? req.body.referenceUrls.map((u: any) => String(u || '').trim()).filter(Boolean).slice(0, 6)
            : [];
        for (const u of refUrls) {
            try {
                await assertSafeMediaUrl('carousel', u);
            } catch {
                return res.status(400).json({
                    success: false,
                    code: 'INVALID_REFERENCE_URL',
                    error: 'Reference URLs must be valid public HTTPS URLs.',
                });
            }
        }

        const ent = await getRequestEntitlements(req, db);
        let incremented = false;
        if (ent && ent.maxCarouselsPerMonth != null) {
            await incrementCycleCounter(ctx.userId, ent.cycleKey, ent.planId, 'carouselsCount', ent.maxCarouselsPerMonth, db);
            incremented = true;
        }

        let session: any;
        try {
            session = await db.carouselRenderSession.create({
                data: {
                    userId: ctx.userId,
                    projectId: ctx.projectId,
                    pieceId: typeof req.body?.pieceId === 'string' ? req.body.pieceId : null,
                    postId: typeof req.body?.postId === 'string' ? req.body.postId : null,
                    templateId,
                    kind: 'render_carousel',
                    mode: String(req.body?.mode || 'topic'),
                    status: 'queued',
                    progressPercent: 0,
                    progressMessage: 'Queued for Carousel Swarm...',
                    provider: String(cli?.provider || 'ANTIGRAVITY'),
                    agentAccountId: cli?.id || null,
                    topicOrPrompt,
                    format,
                    slideCount,
                    useStockPhotos: req.body?.useStockPhotos !== false,
                    useCutouts: req.body?.useCutouts !== false,
                    usePanoramic: Boolean(req.body?.usePanoramic),
                    useBrandIdentity: req.body?.useBrandIdentity !== false,
                    referenceAssetUrlsJson: refUrls,
                    expiresAt: new Date(Date.now() + 24 * 3600 * 1000),
                },
            });
        } catch (err) {
            if (incremented && ent) {
                await decrementCycleCounterOnFailure(ctx.userId, ent.cycleKey, 'carouselsCount', db);
            }
            throw err;
        }

        void WorkerAutoscalerService.wakeForRenderDemand('carousel_render').catch(() => {});

        res.status(202).json({ success: true, session });
    }));

    router.get('/sessions', guard(async (_req, res, ctx) => {
        const db = dbOf();
        await requireOwnedProject(db, ctx.userId, ctx.projectId);
        const sessions = await db.carouselRenderSession?.findMany?.({
            where: { userId: ctx.userId, projectId: ctx.projectId },
            orderBy: { createdAt: 'desc' },
            take: 50,
        });
        res.json({ success: true, sessions: sessions || [] });
    }));

    router.get('/sessions/:sessionId', guard(async (req, res, ctx) => {
        const db = dbOf();
        await requireOwnedProject(db, ctx.userId, ctx.projectId);
        const session = await db.carouselRenderSession?.findFirst?.({
            where: { id: String(req.params.sessionId), userId: ctx.userId, projectId: ctx.projectId },
        });
        if (!session) return res.status(404).json({ success: false, code: 'NOT_FOUND', error: 'Carousel session not found.' });
        res.json({ success: true, session });
    }));

    router.post('/sessions/:sessionId/slides/:index/regenerate', guard(async (req, res, ctx) => {
        const db = dbOf();
        await requireOwnedProject(db, ctx.userId, ctx.projectId);
        const orig = await db.carouselRenderSession?.findFirst?.({
            where: { id: String(req.params.sessionId), userId: ctx.userId, projectId: ctx.projectId },
        });
        if (!orig) return res.status(404).json({ success: false, code: 'NOT_FOUND', error: 'Carousel session not found.' });
        const slideIdx = Math.max(0, Number(req.params.index || 0));
        const instruction = String(req.body?.instruction || '').trim();
        if (instruction.length < 2) {
            return res.status(400).json({ success: false, code: 'INVALID_INPUT', error: 'Provide a slide revision instruction.' });
        }

        const cli = await pickPreferredProjectCli(db, ctx.userId, ctx.projectId);
        const regenSession = await db.carouselRenderSession.create({
            data: {
                userId: ctx.userId,
                projectId: ctx.projectId,
                pieceId: orig.pieceId,
                postId: orig.postId,
                templateId: orig.templateId,
                kind: 'regenerate_slide',
                mode: orig.mode,
                status: 'queued',
                progressPercent: 0,
                progressMessage: `Queued edit for Slide ${slideIdx + 1}...`,
                provider: String(cli?.provider || orig.provider || 'ANTIGRAVITY'),
                agentAccountId: cli?.id || orig.agentAccountId || null,
                topicOrPrompt: `REGENERATE SLIDE INDEX ${slideIdx}: ${instruction}\n\nOriginal brief: ${orig.topicOrPrompt}`,
                format: orig.format,
                slideCount: orig.slideCount,
                useStockPhotos: orig.useStockPhotos,
                useCutouts: orig.useCutouts,
                usePanoramic: orig.usePanoramic,
                useBrandIdentity: orig.useBrandIdentity !== false,
                slidesSpecJson: orig.slidesSpecJson || [],
                expiresAt: new Date(Date.now() + 24 * 3600 * 1000),
            },
        });

        void WorkerAutoscalerService.wakeForRenderDemand('carousel_regenerate_slide').catch(() => {});

        res.status(202).json({ success: true, session: regenSession });
    }));

    router.post('/performance', guard(async (req, res, ctx) => {
        const db = dbOf();
        await requireOwnedProject(db, ctx.userId, ctx.projectId);
        const out = await CarouselLearningService.recordOutcome(db, {
            userId: ctx.userId,
            projectId: ctx.projectId,
            postId: req.body?.postId || null,
            templateId: req.body?.templateId || null,
            archetypeKey: req.body?.archetypeKey || null,
            hookArchetype: req.body?.hookArchetype || null,
            ctaType: req.body?.ctaType || null,
            slideCount: req.body?.slideCount,
            metrics: req.body?.metrics || req.body || {},
        });
        res.status(201).json({ success: true, ...out });
    }));

    router.post('/feedback', guard(async (req, res, ctx) => {
        const db = dbOf();
        await requireOwnedProject(db, ctx.userId, ctx.projectId);
        if (typeof req.body?.accepted !== 'boolean') {
            return res.status(400).json({ success: false, code: 'INVALID_INPUT', error: 'accepted boolean is required.' });
        }
        const out = await CarouselLearningService.recordEditorFeedback(db, {
            userId: ctx.userId,
            projectId: ctx.projectId,
            accepted: req.body.accepted,
            templateId: req.body?.templateId || null,
            archetypeKey: req.body?.archetypeKey || null,
            note: req.body?.note || null,
        });
        res.status(201).json({ success: true, ...out });
    }));

    return router;
}

export default createCreativeRouter();

function verifyCarouselWorkerSecret(provided: string | undefined): boolean {
    const expected = (process.env.RENDER_WORKER_SECRET || '').trim();
    if (!expected || !provided) return false;
    const a = Buffer.from(provided, 'utf8');
    const b = Buffer.from(expected, 'utf8');
    if (a.length !== b.length) return false;
    return crypto.timingSafeEqual(a, b);
}

export const carouselInternalRouter = Router();

carouselInternalRouter.post('/sessions/:sessionId/notify', async (req: Request, res: Response) => {
    try {
        const secret = String(req.headers['x-render-worker-secret'] || '');
        if (!verifyCarouselWorkerSecret(secret)) {
            return res.status(401).json({ success: false, error: 'Unauthorized carousel worker callback.' });
        }
        const db = prisma as any;
        const session = await db.carouselRenderSession?.findUnique?.({
            where: { id: String(req.params.sessionId) },
        });
        if (!session) {
            return res.status(404).json({ success: false, error: 'Carousel session not found.' });
        }

        const status = String(session.status || '').toLowerCase();
        const isTemplate = String(session.kind || '') === 'build_template';
        const projId = session.projectId ? String(session.projectId) : null;

        if (status === 'completed' || status === 'ready') {
            if (isTemplate) {
                await NotificationService.dispatch({
                    userId: String(session.userId),
                    projectId: projId,
                    type: 'carousel_template_ready',
                    title: 'Custom carousel template ready',
                    message: 'Your 6-slide generative template is ready in Carousel Templates.',
                    route: '/library',
                    link: '/library',
                    dedupeKey: `carousel_tpl_done:${session.id}`,
                    data: {
                        sessionId: String(session.id),
                        templateId: session.templateId ? String(session.templateId) : '',
                        projectId: projId || '',
                    },
                }).catch(() => {});
            } else {
                const slidesCount = Array.isArray(session.slideUrlsJson)
                    ? session.slideUrlsJson.length
                    : Number(session.slideCount || 0);
                await NotificationService.dispatch({
                    userId: String(session.userId),
                    projectId: projId,
                    type: 'carousel_ready',
                    title: 'Carousel deck ready',
                    message: slidesCount > 0
                        ? `${slidesCount} slides saved to your Library folder and ready to post.`
                        : 'Your generative carousel is saved in your Library.',
                    route: '/library',
                    link: '/library',
                    dedupeKey: `carousel_done:${session.id}`,
                    data: {
                        sessionId: String(session.id),
                        folderId: session.libraryFolderId ? String(session.libraryFolderId) : '',
                        projectId: projId || '',
                    },
                }).catch(() => {});
            }
        } else if (status === 'failed') {
            await NotificationService.dispatch({
                userId: String(session.userId),
                projectId: projId,
                type: 'carousel_failed',
                title: isTemplate ? 'Custom template build paused' : 'Carousel generation paused',
                message: String(session.errorMessage || 'Tap to check details and retry in Trimqa.'),
                route: '/library',
                link: '/library',
                dedupeKey: `carousel_fail:${session.id}`,
                data: {
                    sessionId: String(session.id),
                    errorCode: 'CAROUSEL_FAILED',
                    projectId: projId || '',
                },
            }).catch(() => {});
        }

        return res.json({ success: true });
    } catch (err) {
        return sendError(res, err);
    }
});

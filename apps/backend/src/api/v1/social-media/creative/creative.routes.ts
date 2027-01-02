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
import { redis } from '../../../../config/redis';
import { WorkerAutoscalerService } from '../../../../services/infra/worker-autoscaler.service';
import {
    assertSafeMediaUrl,
    buildOfficialCarouselPreviewUrls,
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

async function resolveDefaultCarouselTemplateId(db: any, userId: string, projectId: string): Promise<string | null> {
    const customDefault = await db.carouselTemplate
        ?.findFirst?.({
            where: { userId, projectId, isSystem: false, isDefault: true },
            select: { id: true },
        })
        .catch(() => null);
    if (customDefault?.id) return String(customDefault.id);

    const officialMem = await db.agentMemory
        ?.findFirst?.({
            where: { userId, projectId, kind: 'preference', key: 'carousel:default' },
        })
        .catch(() => null);
    const tplId = String(officialMem?.payload?.templateId || '').trim();
    return tplId || null;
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
        const tierFilter = typeof req.query.renderTier === 'string' ? req.query.renderTier.trim().toLowerCase() : '';
        const q = typeof req.query.q === 'string' ? req.query.q.trim().toLowerCase() : '';
        const favOnly = req.query.favorite === 'true' || req.query.favorites === 'true';

        const [customRows, learning, defaultTplId, capsuleRows] = await Promise.all([
            db.carouselTemplate?.findMany?.({
                where: { userId: ctx.userId, projectId: ctx.projectId, isSystem: false },
                orderBy: [{ isDefault: 'desc' }, { isFavorite: 'desc' }, { updatedAt: 'desc' }],
            }).catch(() => []) ?? [],
            CarouselLearningService.getProjectRecommendations(db, ctx.userId, ctx.projectId),
            resolveDefaultCarouselTemplateId(db, ctx.userId, ctx.projectId),
            db.carouselTemplateCapsule?.findMany?.({
                where: { userId: ctx.userId, projectId: ctx.projectId },
            }).catch(() => []) ?? [],
        ]);

        const capsuleMap = new Map<string, any>();
        for (const c of capsuleRows || []) {
            if (c?.templateId) capsuleMap.set(String(c.templateId), c);
        }

        const recommendedKey = learning.bestPick?.archetypeKey || 'business_colorblock_cutout';

        const systemTemplates = FLAGSHIP_CAROUSEL_TEMPLATES.map((t) => {
            const perf = learning.scores.get(t.archetypeKey);
            const isFavorite = learning.favoriteSystemKeys.has(t.archetypeKey) || learning.favoriteSystemKeys.has(t.id);
            const cap = capsuleMap.get(t.id) || capsuleMap.get(t.archetypeKey);
            return {
                id: t.id,
                archetypeKey: t.archetypeKey,
                name: t.name,
                category: t.category,
                renderTier: t.renderTier,
                description: t.description,
                colorGuidelines: '',
                aspectRatio: t.aspectRatio,
                slideCountDefault: t.slideCountDefault,
                isSystem: true,
                isFavorite,
                isDefault: defaultTplId === t.id || defaultTplId === t.archetypeKey,
                isRecommended: t.archetypeKey === recommendedKey,
                avgPerformanceScore: perf?.decayedAvgScore ?? 0,
                sampleCount: perf?.sampleCount ?? 0,
                useCount: 0,
                supportsCutouts: t.supportsCutouts,
                supportsPanoramic: t.supportsPanoramic,
                useStockPhotos: t.useStockPhotos,
                useCutouts: t.supportsCutouts,
                usePanoramic: t.supportsPanoramic,
                generatePdf: t.generatePdf,
                useBrandIdentity: true,
                defaultSkillIds: t.defaultSkillIds,
                linkedCharacterId: null as string | null,
                toolOverrides: {} as Record<string, any>,
                hasCapsule: Boolean(cap && Number(cap.renderCount || 0) > 0),
                capsuleRenderCount: Number(cap?.renderCount || 0),
                learnedSummaryMd: String(cap?.learnedSummaryMd || ''),
                designTokens: t.designTokens,
                sampleSlides: t.sampleSlides,
                previewSlideUrls: isR2Configured()
                    ? buildOfficialCarouselPreviewUrls(t.archetypeKey, t.slideCountDefault)
                    : ([] as string[]),
            };
        });

        const customTemplates = (customRows || []).map((r: any) => {
            const cap = capsuleMap.get(String(r.id));
            return {
                id: String(r.id),
                archetypeKey: String(r.archetypeKey || 'custom_html'),
                name: String(r.name || 'Custom Template'),
                category: String(r.category || 'Custom'),
                renderTier: String(r.renderTier || 'pro_visual'),
                description: String(r.description || ''),
                colorGuidelines: String(r.colorGuidelines || ''),
                aspectRatio: String(r.aspectRatio || '4:5'),
                slideCountDefault: Number(r.slideCountDefault || 6),
                isSystem: false,
                isFavorite: Boolean(r.isFavorite),
                isDefault: Boolean(r.isDefault) || defaultTplId === String(r.id),
                isRecommended: false,
                avgPerformanceScore: Number(r.avgPerformanceScore || 0),
                useCount: Number(r.useCount || 0),
                supportsCutouts: r.useCutouts !== undefined ? Boolean(r.useCutouts) : true,
                supportsPanoramic: Boolean(r.usePanoramic),
                useStockPhotos: r.useStockPhotos !== undefined ? Boolean(r.useStockPhotos) : true,
                useCutouts: r.useCutouts !== undefined ? Boolean(r.useCutouts) : true,
                usePanoramic: Boolean(r.usePanoramic),
                generatePdf: r.generatePdf !== undefined ? Boolean(r.generatePdf) : true,
                useBrandIdentity: r.useBrandIdentity !== undefined ? Boolean(r.useBrandIdentity) : true,
                defaultSkillIds: Array.isArray(r.defaultSkillIds) ? r.defaultSkillIds.map(String) : [],
                linkedCharacterId: r.linkedCharacterId ? String(r.linkedCharacterId) : null,
                toolOverrides: r.toolOverridesJson && typeof r.toolOverridesJson === 'object' ? r.toolOverridesJson : {},
                hasCapsule: Boolean(cap && Number(cap.renderCount || 0) > 0),
                capsuleRenderCount: Number(cap?.renderCount || 0),
                learnedSummaryMd: String(cap?.learnedSummaryMd || r.learnedNotesMd || ''),
                designTokens: r.designTokensJson || {},
                sampleSlides: Array.isArray(r.sampleSlidesJson) ? r.sampleSlidesJson : [],
                previewSlideUrls: Array.isArray(r.previewSlideUrlsJson) ? r.previewSlideUrlsJson : [],
                referenceImageUrls: Array.isArray(r.referenceImageUrlsJson) ? r.referenceImageUrlsJson : [],
                referenceAssetIds: Array.isArray(r.referenceAssetIdsJson) ? r.referenceAssetIdsJson : [],
                generatedByProvider: r.generatedByProvider || null,
                createdAt: r.createdAt,
            };
        });

        let all = [...customTemplates, ...systemTemplates];
        if (category && category.toLowerCase() !== 'all') {
            if (category.toLowerCase() === 'favorites') {
                all = all.filter((t) => t.isFavorite);
            } else if (category.toLowerCase() === 'custom' || category.toLowerCase() === 'my custom') {
                all = all.filter((t) => !t.isSystem);
            } else {
                all = all.filter((t) => t.category.toLowerCase() === category.toLowerCase());
            }
        }
        if (tierFilter && ['fast', 'pro_visual', 'brand_custom'].includes(tierFilter)) {
            all = all.filter((t) => String(t.renderTier).toLowerCase() === tierFilter);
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
            defaultTemplateId: defaultTplId,
            templates: all,
        });
    }));

    router.get('/templates/:templateId', guard(async (req, res, ctx) => {
        const db = dbOf();
        await requireOwnedProject(db, ctx.userId, ctx.projectId);
        const templateId = String(req.params.templateId);
        const sys = findFlagshipTemplate(templateId);
        const [defaultTplId, cap] = await Promise.all([
            resolveDefaultCarouselTemplateId(db, ctx.userId, ctx.projectId),
            db.carouselTemplateCapsule?.findFirst?.({
                where: { userId: ctx.userId, projectId: ctx.projectId, templateId: sys ? sys.id : templateId },
            }).catch(() => null),
        ]);
        if (sys) {
            const learning = await CarouselLearningService.getProjectRecommendations(db, ctx.userId, ctx.projectId);
            const isFavorite = learning.favoriteSystemKeys.has(sys.archetypeKey) || learning.favoriteSystemKeys.has(sys.id);
            return res.json({
                success: true,
                template: {
                    ...sys,
                    isFavorite,
                    isDefault: defaultTplId === sys.id || defaultTplId === sys.archetypeKey,
                    hasCapsule: Boolean(cap && Number(cap.renderCount || 0) > 0),
                    capsuleRenderCount: Number(cap?.renderCount || 0),
                    learnedSummaryMd: String(cap?.learnedSummaryMd || ''),
                    previewSlideUrls: isR2Configured() ? buildOfficialCarouselPreviewUrls(sys.archetypeKey, sys.slideCountDefault) : [],
                },
            });
        }
        const row = await db.carouselTemplate?.findFirst?.({
            where: { id: templateId, userId: ctx.userId, projectId: ctx.projectId },
        });
        if (!row) return res.status(404).json({ success: false, code: 'NOT_FOUND', error: 'Template not found in this project.' });
        return res.json({
            success: true,
            template: {
                ...row,
                isDefault: Boolean(row.isDefault) || defaultTplId === String(row.id),
                hasCapsule: Boolean(cap && Number(cap.renderCount || 0) > 0),
                capsuleRenderCount: Number(cap?.renderCount || 0),
                learnedSummaryMd: String(cap?.learnedSummaryMd || row.learnedNotesMd || ''),
            },
        });
    }));

    router.post('/templates/:templateId/set-default', guard(async (req, res, ctx) => {
        const db = dbOf();
        await requireOwnedProject(db, ctx.userId, ctx.projectId);
        const templateId = String(req.params.templateId);
        const sys = findFlagshipTemplate(templateId);

        await db.carouselTemplate?.updateMany?.({
            where: { userId: ctx.userId, projectId: ctx.projectId, isSystem: false },
            data: { isDefault: false },
        }).catch(() => {});

        if (sys) {
            const memKey = 'carousel:default';
            const existing = await db.agentMemory?.findFirst?.({
                where: { userId: ctx.userId, projectId: ctx.projectId, kind: 'preference', key: memKey },
            }).catch(() => null);
            if (existing) {
                await db.agentMemory.updateMany({
                    where: { id: existing.id, userId: ctx.userId, projectId: ctx.projectId },
                    data: { text: `Default carousel template ${sys.name}`, payload: { templateId: sys.id, archetypeKey: sys.archetypeKey } },
                });
            } else {
                await db.agentMemory?.create?.({
                    data: {
                        userId: ctx.userId,
                        projectId: ctx.projectId,
                        kind: 'preference',
                        scope: 'creative',
                        key: memKey,
                        text: `Default carousel template ${sys.name}`,
                        payload: { templateId: sys.id, archetypeKey: sys.archetypeKey },
                        weight: 2,
                    },
                });
            }
            return res.json({ success: true, defaultTemplateId: sys.id });
        }

        const custom = await db.carouselTemplate?.findFirst?.({
            where: { id: templateId, userId: ctx.userId, projectId: ctx.projectId },
            select: { id: true, name: true },
        });
        if (!custom) return res.status(404).json({ success: false, code: 'NOT_FOUND', error: 'Template not found in this project.' });

        await db.carouselTemplate.updateMany({
            where: { id: custom.id, userId: ctx.userId, projectId: ctx.projectId },
            data: { isDefault: true },
        });
        const existingMem = await db.agentMemory?.findFirst?.({
            where: { userId: ctx.userId, projectId: ctx.projectId, kind: 'preference', key: 'carousel:default' },
        }).catch(() => null);
        if (existingMem) {
            await db.agentMemory.updateMany({
                where: { id: existingMem.id, userId: ctx.userId, projectId: ctx.projectId },
                data: { text: `Default carousel template ${custom.name}`, payload: { templateId: custom.id } },
            });
        }
        res.json({ success: true, defaultTemplateId: custom.id });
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
        const contentType = String(req.body?.contentType || 'image/png').toLowerCase().split(';')[0].trim();
        const allowedMimes = new Set(['image/png', 'image/jpeg', 'image/jpg', 'image/webp']);
        if (!allowedMimes.has(contentType)) {
            return res.status(400).json({
                success: false,
                code: 'INVALID_IMAGE_TYPE',
                error: 'Only PNG, JPEG, and WebP images are allowed as carousel references.',
            });
        }
        const key = `carousel-templates/${ctx.userId}/${ctx.projectId}/refs/${crypto.randomUUID()}${safeExt}`;

        if (typeof req.body?.dataBase64 === 'string' && req.body.dataBase64.length > 0) {
            const cleaned = req.body.dataBase64.replace(/^data:[^;]+;base64,/, '');
            const buf = Buffer.from(cleaned, 'base64');
            if (buf.length < 32) {
                return res.status(400).json({ success: false, code: 'INVALID_IMAGE', error: 'Uploaded reference image is empty or invalid.' });
            }
            if (buf.length > 15 * 1024 * 1024) {
                return res.status(413).json({ success: false, code: 'FILE_TOO_LARGE', error: 'Reference image must be <= 15 MB.' });
            }
            const publicUrl = await r2AssetStore.put(key, buf, contentType === 'image/jpg' ? 'image/jpeg' : contentType);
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
        const aspectRatioStr = format === 'square' ? '1:1' : '4:5';
        const slideCountDefault = Math.max(3, Math.min(12, Number(req.body?.slideCountDefault || req.body?.slideCount || 6)));
        const renderTierRaw = String(req.body?.renderTier || '').trim().toLowerCase();
        const renderTier = ['fast', 'pro_visual', 'brand_custom'].includes(renderTierRaw)
            ? renderTierRaw
            : refUrls.length > 0
            ? 'brand_custom'
            : 'pro_visual';

        if (renderTier === 'brand_custom') {
            const ent = await getRequestEntitlements(req, db).catch(() => null);
            if (ent && !ent.allowedFeatures.includes('carousel_brand_custom')) {
                return res.status(403).json(
                    serializePlanError(
                        new (require('@workspace/social-media').PlanFeatureLockedError)({
                            feature: 'carousel_brand_custom',
                            currentPlanId: ent.planId,
                            requiredPlanId: 'creator_1000',
                            message: 'Cloning custom HTML/CSS carousel templates unlocks on Creator (₹999/mo) and Pro (₹1,499/mo).',
                        }),
                    ),
                );
            }
            if (req.body?.requireCli === true && !cli) {
                return res.status(400).json({
                    success: false,
                    code: 'CLI_REQUIRED',
                    error: 'Connect an AI Coding Agent in Settings to build a Brand Custom AI template.',
                });
            }
        }
        const preferredProvider = typeof req.body?.preferredProvider === 'string' && req.body.preferredProvider.trim()
            ? req.body.preferredProvider.trim()
            : typeof req.body?.provider === 'string' && req.body.provider.trim()
            ? req.body.provider.trim()
            : null;
        const rebuildTemplateId = typeof req.body?.rebuildTemplateId === 'string' && req.body.rebuildTemplateId.trim()
            ? req.body.rebuildTemplateId.trim()
            : null;
        if (rebuildTemplateId) {
            const ownedRebuild = await db.carouselTemplate?.findFirst?.({
                where: { id: rebuildTemplateId, userId: ctx.userId, projectId: ctx.projectId, isSystem: false },
                select: { id: true },
            });
            if (!ownedRebuild) {
                return res.status(404).json({
                    success: false,
                    code: 'NOT_FOUND',
                    error: 'Target custom template to rebuild was not found in this project.',
                });
            }
        }
        const colorGuidelines = typeof req.body?.colorGuidelines === 'string' ? req.body.colorGuidelines.trim().slice(0, 600) : '';
        const useBrandIdentity = req.body?.useBrandIdentity !== false;
        const defaultSkillIds: string[] = Array.isArray(req.body?.defaultSkillIds)
            ? req.body.defaultSkillIds.map((s: any) => String(s || '').trim()).filter(Boolean).slice(0, 20)
            : renderTier === 'fast'
            ? ['carousel-hook-psychology', 'carousel-cta-conversion']
            : ['carousel-hook-psychology', 'carousel-layout-grammar', 'carousel-stock-cutouts', 'carousel-cta-conversion'];
        const linkedCharacterId = typeof req.body?.linkedCharacterId === 'string' && req.body.linkedCharacterId.trim()
            ? req.body.linkedCharacterId.trim()
            : null;
        const useStockPhotos = req.body?.useStockPhotos !== undefined ? Boolean(req.body.useStockPhotos) : renderTier !== 'fast';
        const useCutouts = req.body?.useCutouts !== undefined ? Boolean(req.body.useCutouts) : renderTier === 'pro_visual';
        const usePanoramic = Boolean(req.body?.usePanoramic);
        const generatePdf = req.body?.generatePdf !== false;
        const toolOverridesJson = req.body?.toolOverrides && typeof req.body.toolOverrides === 'object' ? req.body.toolOverrides : {};
        const category = typeof req.body?.category === 'string' && req.body.category.trim() ? req.body.category.trim().slice(0, 40) : 'Custom';
        const wantsDefault = Boolean(req.body?.isDefault);
        const buildWithAi = req.body?.buildWithAi !== false;

        if (!buildWithAi) {
            if (wantsDefault) {
                await db.carouselTemplate?.updateMany?.({
                    where: { userId: ctx.userId, projectId: ctx.projectId, isSystem: false },
                    data: { isDefault: false },
                }).catch(() => {});
            }
            const created = await db.carouselTemplate.create({
                data: {
                    userId: ctx.userId,
                    projectId: ctx.projectId,
                    name: (name || 'Custom Carousel').slice(0, 80),
                    category,
                    archetypeKey: typeof req.body?.archetypeKey === 'string' && req.body.archetypeKey.trim()
                        ? req.body.archetypeKey.trim()
                        : 'custom_html',
                    renderTier,
                    description: prompt.slice(0, 600),
                    colorGuidelines,
                    aspectRatio: aspectRatioStr,
                    slideCountDefault,
                    isSystem: false,
                    isDefault: wantsDefault,
                    useBrandIdentity,
                    defaultSkillIds,
                    linkedCharacterId,
                    useStockPhotos,
                    useCutouts,
                    usePanoramic,
                    generatePdf,
                    toolOverridesJson,
                    referenceImageUrlsJson: refUrls,
                    referenceAssetIdsJson: linkedAssetIds,
                    preferredProvider,
                    designTokensJson: req.body?.designTokens && typeof req.body.designTokens === 'object' ? req.body.designTokens : {},
                },
            });
            return res.status(201).json({ success: true, template: created, session: null });
        }

        const combinedPrompt = [name ? `Template Name: ${name}` : '', prompt, colorGuidelines ? `Color Guidelines: ${colorGuidelines}` : '']
            .filter(Boolean)
            .join('\n');

        const session = await db.carouselRenderSession.create({
            data: {
                userId: ctx.userId,
                projectId: ctx.projectId,
                templateId: rebuildTemplateId,
                kind: 'build_template',
                mode: 'custom_template',
                renderTier,
                status: 'queued',
                progressPercent: 0,
                progressMessage: 'Queued custom template builder...',
                provider: String(cli?.provider || preferredProvider || 'ANTIGRAVITY'),
                agentAccountId: cli?.id || null,
                topicOrPrompt: combinedPrompt || 'Custom Carousel Style Template',
                format,
                slideCount: slideCountDefault,
                useStockPhotos,
                useCutouts,
                usePanoramic,
                useBrandIdentity,
                referenceAssetUrlsJson: refUrls,
                libraryAssetIdsJson: linkedAssetIds,
                slidesSpecJson: [{
                    _templateMeta: {
                        name: (name || 'Custom Carousel').slice(0, 80),
                        category,
                        renderTier,
                        colorGuidelines,
                        defaultSkillIds,
                        linkedCharacterId,
                        preferredProvider,
                        rebuildTemplateId,
                        generatePdf,
                        toolOverridesJson,
                        isDefault: wantsDefault,
                    },
                }],
                expiresAt: new Date(Date.now() + 24 * 3600 * 1000),
            },
        });

        void WorkerAutoscalerService.wakeForRenderDemand('carousel_build_template').catch(() => {});
        if (redis && redis.status === 'ready') {
            void redis.publish('carousel:job-queued', String(session.id)).catch(() => {});
        }

        res.status(202).json({ success: true, session });
    }));

    router.patch('/templates/:templateId', guard(async (req, res, ctx) => {
        const db = dbOf();
        await requireOwnedProject(db, ctx.userId, ctx.projectId);
        const existing = await db.carouselTemplate?.findFirst?.({
            where: { id: String(req.params.templateId), userId: ctx.userId, projectId: ctx.projectId, isSystem: false },
            select: { id: true, referenceAssetIdsJson: true, referenceImageUrlsJson: true },
        });
        if (!existing) {
            return res.status(404).json({ success: false, code: 'NOT_FOUND', error: 'Custom template not found.' });
        }
        const patch: Record<string, any> = {};
        if (typeof req.body?.name === 'string' && req.body.name.trim().length >= 2) {
            patch.name = req.body.name.trim().slice(0, 80);
        }
        if (typeof req.body?.description === 'string') {
            patch.description = req.body.description.trim().slice(0, 600);
        } else if (typeof req.body?.prompt === 'string') {
            patch.description = req.body.prompt.trim().slice(0, 600);
        }
        if (typeof req.body?.colorGuidelines === 'string') {
            patch.colorGuidelines = req.body.colorGuidelines.trim().slice(0, 600);
        }
        if (typeof req.body?.category === 'string' && req.body.category.trim().length > 0) {
            patch.category = req.body.category.trim().slice(0, 40);
        }
        if (typeof req.body?.renderTier === 'string' && ['fast', 'pro_visual', 'brand_custom'].includes(req.body.renderTier.toLowerCase())) {
            const requestedTier = req.body.renderTier.toLowerCase();
            if (requestedTier === 'brand_custom') {
                const ent = await getRequestEntitlements(req, db).catch(() => null);
                if (ent && !ent.allowedFeatures.includes('carousel_brand_custom')) {
                    return res.status(403).json(
                        serializePlanError(
                            new (require('@workspace/social-media').PlanFeatureLockedError)({
                                feature: 'carousel_brand_custom',
                                currentPlanId: ent.planId,
                                requiredPlanId: 'creator_1000',
                                message: 'Cloning custom HTML/CSS carousel templates unlocks on Creator (₹999/mo) and Pro (₹1,499/mo).',
                            }),
                        ),
                    );
                }
            }
            patch.renderTier = requestedTier;
        }
        if (typeof req.body?.aspectRatio === 'string' && ['4:5', '1:1'].includes(req.body.aspectRatio)) {
            patch.aspectRatio = req.body.aspectRatio;
        }
        if (req.body?.slideCountDefault !== undefined) {
            patch.slideCountDefault = Math.max(3, Math.min(12, Number(req.body.slideCountDefault || 6)));
        }
        if (req.body?.isFavorite !== undefined) patch.isFavorite = Boolean(req.body.isFavorite);
        if (req.body?.useBrandIdentity !== undefined) patch.useBrandIdentity = Boolean(req.body.useBrandIdentity);
        if (req.body?.useStockPhotos !== undefined) patch.useStockPhotos = Boolean(req.body.useStockPhotos);
        if (req.body?.useCutouts !== undefined) patch.useCutouts = Boolean(req.body.useCutouts);
        if (req.body?.usePanoramic !== undefined) patch.usePanoramic = Boolean(req.body.usePanoramic);
        if (req.body?.generatePdf !== undefined) patch.generatePdf = Boolean(req.body.generatePdf);
        if (req.body?.preferredProvider !== undefined) {
            patch.preferredProvider = req.body.preferredProvider ? String(req.body.preferredProvider).trim() : null;
        }
        if (Array.isArray(req.body?.defaultSkillIds)) {
            patch.defaultSkillIds = req.body.defaultSkillIds.map((s: any) => String(s || '').trim()).filter(Boolean).slice(0, 20);
        }
        if (req.body?.linkedCharacterId !== undefined) {
            patch.linkedCharacterId = req.body.linkedCharacterId ? String(req.body.linkedCharacterId).trim() : null;
        }
        if (req.body?.toolOverrides && typeof req.body.toolOverrides === 'object') {
            patch.toolOverridesJson = req.body.toolOverrides;
        }
        if (Array.isArray(req.body?.referenceUrls)) {
            const refUrls = req.body.referenceUrls.map((u: any) => String(u || '').trim()).filter(Boolean).slice(0, 5);
            for (const u of refUrls) {
                try {
                    await assertSafeMediaUrl('carousel', u);
                } catch {
                    return res.status(400).json({ success: false, code: 'INVALID_REFERENCE_URL', error: 'Invalid reference URL.' });
                }
            }
            patch.referenceImageUrlsJson = refUrls;
        }
        if (Array.isArray(req.body?.referenceAssetIds)) {
            const nextIds = req.body.referenceAssetIds.map((s: any) => String(s || '').trim()).filter(Boolean).slice(0, 5);
            const nextUrls = Array.isArray(patch.referenceImageUrlsJson) ? patch.referenceImageUrlsJson : [];
            const linkedIds = await StudioLibraryService.linkAssetsToRequiredFolder(
                ctx.userId,
                ctx.projectId,
                [...nextIds, ...nextUrls],
                db,
            ).catch(() => nextIds);
            patch.referenceAssetIdsJson = linkedIds;
            const prevIds: string[] = Array.isArray(existing.referenceAssetIdsJson) ? existing.referenceAssetIdsJson.map(String) : [];
            const removedIds = prevIds.filter((id) => !linkedIds.includes(id));
            if (removedIds.length > 0) {
                await StudioLibraryService.cleanupOrphanRequiredAssets?.(ctx.userId, ctx.projectId, removedIds, db).catch(() => {});
            }
        }
        if (req.body?.designTokens && typeof req.body.designTokens === 'object') {
            patch.designTokensJson = req.body.designTokens;
        }
        if (req.body?.isDefault === true) {
            await db.carouselTemplate.updateMany({
                where: { userId: ctx.userId, projectId: ctx.projectId, isSystem: false },
                data: { isDefault: false },
            }).catch(() => {});
            patch.isDefault = true;
            await db.agentMemory?.deleteMany?.({
                where: { userId: ctx.userId, projectId: ctx.projectId, kind: 'preference', key: 'carousel:default' },
            }).catch(() => {});
        } else if (req.body?.isDefault === false) {
            patch.isDefault = false;
            await db.agentMemory?.deleteMany?.({
                where: { userId: ctx.userId, projectId: ctx.projectId, kind: 'preference', key: 'carousel:default' },
            }).catch(() => {});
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
        // Cascade clean private CarouselTemplateCapsule rows & R2 tarballs
        if (typeof db.carouselTemplateCapsule?.findMany === 'function') {
            const staleCaps: any[] = await db.carouselTemplateCapsule
                .findMany({ where: { userId: ctx.userId, templateId: String(req.params.templateId) }, select: { id: true, capsuleR2Key: true } })
                .catch(() => []);
            for (const cap of staleCaps) {
                if (cap?.capsuleR2Key) await deleteObjectFromR2(String(cap.capsuleR2Key)).catch(() => {});
            }
            if (staleCaps.length > 0) {
                await db.carouselTemplateCapsule
                    .deleteMany({ where: { userId: ctx.userId, templateId: String(req.params.templateId) } })
                    .catch(() => {});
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

        let templateId = typeof req.body?.templateId === 'string' && req.body.templateId.trim()
            ? req.body.templateId.trim()
            : null;
        if (!templateId) {
            templateId = await resolveDefaultCarouselTemplateId(db, ctx.userId, ctx.projectId);
        }

        let resolvedCustomTpl: any = null;
        let resolvedSysTpl = templateId ? findFlagshipTemplate(templateId) : null;
        if (templateId && !resolvedSysTpl) {
            resolvedCustomTpl = await db.carouselTemplate?.findFirst?.({
                where: { id: templateId, userId: ctx.userId, projectId: ctx.projectId },
            });
            if (!resolvedCustomTpl) {
                return res.status(404).json({ success: false, code: 'TEMPLATE_NOT_FOUND', error: 'Template not found in this project.' });
            }
        }

        const effectiveFormat = req.body?.format === 'square' || req.body?.format === 'portrait'
            ? req.body.format
            : (resolvedCustomTpl?.aspectRatio || resolvedSysTpl?.aspectRatio) === '1:1'
            ? 'square'
            : 'portrait';
        const effectiveSlideCount = Math.max(
            2,
            Math.min(
                12,
                Number(req.body?.slideCount || resolvedCustomTpl?.slideCountDefault || resolvedSysTpl?.slideCountDefault || 6)
            )
        );
        const effectiveRenderTier = String(
            req.body?.renderTier || resolvedCustomTpl?.renderTier || resolvedSysTpl?.renderTier || 'pro_visual'
        ).toLowerCase();
        const effectiveUseStock = req.body?.useStockPhotos !== undefined
            ? Boolean(req.body.useStockPhotos)
            : resolvedCustomTpl
            ? Boolean(resolvedCustomTpl.useStockPhotos)
            : resolvedSysTpl
            ? Boolean(resolvedSysTpl.useStockPhotos)
            : true;
        const effectiveUseCutouts = req.body?.useCutouts !== undefined
            ? Boolean(req.body.useCutouts)
            : resolvedCustomTpl
            ? Boolean(resolvedCustomTpl.useCutouts)
            : resolvedSysTpl
            ? Boolean(resolvedSysTpl.supportsCutouts)
            : true;
        const effectiveUsePanoramic = req.body?.usePanoramic !== undefined
            ? Boolean(req.body.usePanoramic)
            : resolvedCustomTpl
            ? Boolean(resolvedCustomTpl.usePanoramic)
            : resolvedSysTpl
            ? Boolean(resolvedSysTpl.supportsPanoramic)
            : false;
        const effectiveUseBrand = req.body?.useBrandIdentity !== undefined
            ? Boolean(req.body.useBrandIdentity)
            : resolvedCustomTpl
            ? Boolean(resolvedCustomTpl.useBrandIdentity)
            : true;

        const cli = await pickPreferredProjectCli(
            db,
            ctx.userId,
            ctx.projectId,
            req.body?.agentAccountId,
            req.body?.provider
        );

        const refUrlsRaw: any[] = [
            ...(Array.isArray(req.body?.referenceUrls) ? req.body.referenceUrls : []),
            ...(Array.isArray(req.body?.attachedMediaUrls) ? req.body.attachedMediaUrls : []),
        ];
        const refUrls: string[] = refUrlsRaw.map((u: any) => String(u || '').trim()).filter(Boolean).slice(0, 6);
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
        const attachedAssetIds: string[] = Array.isArray(req.body?.attachedAssetIds)
            ? req.body.attachedAssetIds.map((id: any) => String(id || '').trim()).filter(Boolean).slice(0, 6)
            : [];

        const ent = await getRequestEntitlements(req, db);
        let incremented = false;
        if (ent && ent.maxCarouselsPerMonth != null) {
            await incrementCycleCounter(ctx.userId, ent.cycleKey, ent.planId, 'carouselsCount', ent.maxCarouselsPerMonth, db);
            incremented = true;
        }

        const capLookupId = resolvedSysTpl ? resolvedSysTpl.id : templateId;
        const capRow = capLookupId && typeof db.carouselTemplateCapsule?.findFirst === 'function'
            ? await db.carouselTemplateCapsule.findFirst({
                where: { userId: ctx.userId, projectId: ctx.projectId, templateId: capLookupId },
            }).catch(() => null)
            : null;

        let session: any;
        try {
            session = await db.carouselRenderSession.create({
                data: {
                    userId: ctx.userId,
                    projectId: ctx.projectId,
                    pieceId: typeof req.body?.pieceId === 'string' ? req.body.pieceId : null,
                    postId: typeof req.body?.postId === 'string' ? req.body.postId : null,
                    templateId: capLookupId,
                    renderTier: effectiveRenderTier,
                    kind: 'render_carousel',
                    mode: String(req.body?.mode || 'topic'),
                    status: 'queued',
                    progressPercent: 0,
                    progressMessage: 'Queued for Carousel Swarm...',
                    provider: String(cli?.provider || 'ANTIGRAVITY'),
                    agentAccountId: cli?.id || null,
                    topicOrPrompt,
                    format: effectiveFormat,
                    slideCount: effectiveSlideCount,
                    useStockPhotos: effectiveUseStock,
                    useCutouts: effectiveUseCutouts,
                    usePanoramic: effectiveUsePanoramic,
                    useBrandIdentity: effectiveUseBrand,
                    referenceAssetUrlsJson: refUrls,
                    libraryAssetIdsJson: attachedAssetIds,
                    qaReportJson: capRow ? { capsuleHint: { hasCapsule: true, renderCount: Number(capRow.renderCount || 0) } } : {},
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
        if (redis && redis.status === 'ready') {
            void redis.publish('carousel:job-queued', String(session.id)).catch(() => {});
        }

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
        if (orig.kind === 'build_template' || orig.status !== 'completed') {
            return res.status(400).json({
                success: false,
                code: 'INVALID_SESSION_STATE',
                error: orig.kind === 'build_template'
                    ? 'Cannot regenerate single slide of a template build session.'
                    : 'Wait until the carousel finishes rendering before editing a single slide.',
            });
        }
        const rawIdx = Number(req.params.index);
        const maxSlideIdx = Math.max(0, Number(orig.slideCount || 6) - 1);
        if (!Number.isInteger(rawIdx) || rawIdx < 0 || rawIdx > maxSlideIdx) {
            return res.status(400).json({
                success: false,
                code: 'INVALID_SLIDE_INDEX',
                error: `Slide index must be an integer between 0 and ${maxSlideIdx}.`,
            });
        }
        const slideIdx = rawIdx;
        const instruction = String(req.body?.instruction || '').trim();
        if (instruction.length < 2) {
            return res.status(400).json({ success: false, code: 'INVALID_INPUT', error: 'Provide a slide revision instruction.' });
        }

        const cli = await pickPreferredProjectCli(
            db,
            ctx.userId,
            ctx.projectId,
            req.body?.agentAccountId,
            req.body?.provider,
        );
        const regenSession = await db.carouselRenderSession.create({
            data: {
                userId: ctx.userId,
                projectId: ctx.projectId,
                pieceId: orig.pieceId,
                postId: orig.postId,
                templateId: orig.templateId,
                parentSessionId: orig.id,
                regenerateSlideIndex: slideIdx,
                renderTier: orig.renderTier || 'pro_visual',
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
                referenceAssetUrlsJson: Array.isArray(orig.referenceAssetUrlsJson) ? orig.referenceAssetUrlsJson : [],
                stockAssetsJson: Array.isArray(orig.stockAssetsJson) ? orig.stockAssetsJson : [],
                slideUrlsJson: Array.isArray(orig.slideUrlsJson) ? orig.slideUrlsJson : [],
                libraryFolderId: orig.libraryFolderId || null,
                libraryAssetIdsJson: Array.isArray(orig.libraryAssetIdsJson) ? orig.libraryAssetIdsJson : [],
                slidesSpecJson: orig.slidesSpecJson || [],
                expiresAt: new Date(Date.now() + 24 * 3600 * 1000),
            },
        });

        void WorkerAutoscalerService.wakeForRenderDemand('carousel_regenerate_slide').catch(() => {});
        if (redis && redis.status === 'ready') {
            void redis.publish('carousel:job-queued', String(regenSession.id)).catch(() => {});
        }

        res.status(202).json({ success: true, session: regenSession });
    }));

    router.get('/sessions/:sessionId/capsule', guard(async (req, res, ctx) => {
        const db = dbOf();
        await requireOwnedProject(db, ctx.userId, ctx.projectId);
        const session = await db.carouselRenderSession?.findFirst?.({
            where: { id: String(req.params.sessionId), userId: ctx.userId, projectId: ctx.projectId },
            select: { id: true, templateId: true },
        });
        if (!session) return res.status(404).json({ success: false, code: 'NOT_FOUND', error: 'Carousel session not found.' });
        if (!session.templateId) return res.json({ success: true, capsule: null });
        const capsule = await db.carouselTemplateCapsule?.findFirst?.({
            where: { userId: ctx.userId, projectId: ctx.projectId, templateId: String(session.templateId) },
            select: { id: true, templateId: true, renderCount: true, capsuleBytes: true, learnedSummaryMd: true, reusableFiles: true, lastUsedAt: true },
        }).catch(() => null);
        return res.json({ success: true, capsule });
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

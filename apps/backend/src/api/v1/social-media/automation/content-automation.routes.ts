/**
 * Automated Carousel & Text Post endpoints.
 * Mounted at /api/v1/social-media/projects/:id/automation
 *
 *   GET  /capabilities   Single-source-of-truth platform matrix + design presets + connected accounts
 *   GET  /settings       Current config + today's run count + next upcoming slot
 *   PUT  /settings       Validate against API capabilities & save to BrandVoiceProfile.metadata
 *   POST /run-now        Safe manual trigger (defaults to forceDraft=true)
 *   GET  /history        Recent automated carousel & text posts
 */
import { Router, Request, Response } from 'express';
import { ContentAutomationService } from '@workspace/social-media';

const runNowBuckets = new Map<string, number[]>();
const RUN_NOW_MAX_PER_MIN = 6;

function sendError(res: Response, err: any) {
    if (err?.name === 'ContentAutomationError' && err.status) {
        return res.status(err.status).json({ success: false, code: err.code, error: err.message });
    }
    console.error('[content-automation.routes] unexpected error', err);
    return res.status(500).json({ success: false, code: 'INTERNAL', error: 'Unexpected error' });
}

const ctxOf = (req: Request) => ({
    companyId: String((req as any).user?.companyId || (req as any).companyId || ''),
    projectId: String(req.params.id),
    userId: (req as any).user?.id || null,
});

export function createContentAutomationRouter(getService: () => ContentAutomationService = () => new ContentAutomationService()) {
    const router = Router({ mergeParams: true });

    const guard = (fn: (req: Request, res: Response, ctx: ReturnType<typeof ctxOf>) => Promise<any>) =>
        async (req: Request, res: Response) => {
            try {
                const ctx = ctxOf(req);
                if (!ctx.companyId) {
                    return res.status(401).json({ success: false, code: 'UNAUTHORIZED', error: 'Company context required.' });
                }
                await fn(req, res, ctx);
            } catch (err) {
                sendError(res, err);
            }
        };

    router.get('/capabilities', guard(async (_req, res, ctx) => {
        res.json({ success: true, ...(await getService().getCapabilities(ctx)) });
    }));

    router.get('/settings', guard(async (_req, res, ctx) => {
        res.json({ success: true, ...(await getService().getSettings(ctx)) });
    }));

    router.put('/settings', guard(async (req, res, ctx) => {
        res.json({ success: true, ...(await getService().saveSettings(ctx, req.body || {})) });
    }));

    router.post('/run-now', guard(async (req, res, ctx) => {
        const now = Date.now();
        const recent = (runNowBuckets.get(ctx.companyId) || []).filter((t) => now - t < 60_000);
        if (recent.length >= RUN_NOW_MAX_PER_MIN) {
            return res.status(429).json({
                success: false,
                code: 'RATE_LIMITED',
                error: 'Too many manual automation runs. Please wait a minute and try again.',
            });
        }
        recent.push(now);
        runNowBuckets.set(ctx.companyId, recent);
        const kind = req.body?.kind === 'text' ? 'text' : 'carousel';
        const forceDraft = req.body?.forceDraft !== false;
        const result = await getService().runNow(ctx, { kind, forceDraft });
        if (!result) {
            return res.status(422).json({
                success: false,
                code: 'NOTHING_TO_GENERATE',
                error: `No eligible ${kind} platform or content source found for this project.`,
            });
        }
        res.status(201).json({
            success: true,
            post: result.post,
            mediaUrls: result.mediaUrls,
            pieceId: result.pieceId,
        });
    }));

    router.get('/history', guard(async (req, res, ctx) => {
        const limit = Math.min(100, Math.max(1, Number(req.query.limit) || 30));
        res.json({ success: true, ...(await getService().getHistory(ctx, limit)) });
    }));

    return router;
}

export default createContentAutomationRouter();

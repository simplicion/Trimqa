import { Router, Request, Response } from 'express';
import rateLimit from 'express-rate-limit';
import {
    isPreviewCrawlerUserAgent,
    SHARE_TARGET_TYPES,
    ShareLinkError,
    ShareLinkService,
    type ShareTargetType,
} from '../../../../services/share/share-link.service';

function userOf(req: Request): string | null {
    const u = (req as any).user;
    return u?.id ? String(u.id) : null;
}

function handleShareError(res: Response, err: unknown) {
    if (err instanceof ShareLinkError) {
        return res.status(err.statusCode).json({ success: false, code: err.code, error: err.message });
    }
    const msg = err instanceof Error ? err.message : 'Unexpected share error';
    console.error('[share.routes] error:', msg);
    return res.status(500).json({ success: false, code: 'SHARE_ERROR', error: msg });
}

const publicShareLimiter = rateLimit({
    windowMs: 60 * 1000,
    max: 180,
    standardHeaders: true,
    legacyHeaders: false,
    validate: { trustProxy: false },
});

/** Public App Links, assetlinks.json, smart HTML fallback landing pages & unauthenticated payload endpoint. */
export const publicShareRouter: Router = Router();

publicShareRouter.get('/.well-known/assetlinks.json', (_req: Request, res: Response) => {
    res.setHeader('Content-Type', 'application/json; charset=utf-8');
    res.setHeader('Cache-Control', 'public, max-age=300');
    return res.json(ShareLinkService.buildAssetLinksJson());
});

publicShareRouter.get('/api/v1/share/:code', publicShareLimiter, async (req: Request, res: Response) => {
    try {
        const share = await ShareLinkService.getPublicSharePayload(String(req.params.code), { countView: true });
        return res.json({ success: true, share });
    } catch (err) {
        return handleShareError(res, err);
    }
});

publicShareRouter.get(['/s/:code/install', '/watch/:code/install'], publicShareLimiter, async (req: Request, res: Response) => {
    const storeUrl = await ShareLinkService.recordInstallClickAndBuildUrl(String(req.params.code));
    return res.redirect(302, storeUrl);
});

publicShareRouter.get(['/s/:code', '/watch/:code'], publicShareLimiter, async (req: Request, res: Response) => {
    const code = String(req.params.code || '').trim();
    if (!isPreviewCrawlerUserAgent(req.headers['user-agent'])) {
        // App not installed -> navigate directly to Google Play Store without any browser screen
        const storeUrl = await ShareLinkService.recordInstallClickAndBuildUrl(code);
        return res.redirect(302, storeUrl);
    }
    try {
        const payload = await ShareLinkService.getPublicSharePayload(code, { countView: false });
        res.setHeader('Content-Type', 'text/html; charset=utf-8');
        res.setHeader('Cache-Control', 'public, max-age=60');
        return res.status(200).send(ShareLinkService.renderSmartLandingHtml(payload));
    } catch (err: any) {
        const status = err instanceof ShareLinkError ? err.statusCode : 404;
        res.setHeader('Content-Type', 'text/html; charset=utf-8');
        return res.status(status).send(ShareLinkService.renderSmartLandingHtml(null, err?.message));
    }
});

/** Authenticated creator API to mint or revoke viral share links. */
export const protectedShareRouter: Router = Router();

protectedShareRouter.post('/', async (req: Request, res: Response) => {
    try {
        const userId = userOf(req);
        if (!userId) return res.status(401).json({ success: false, code: 'UNAUTHORIZED', error: 'Authentication required.' });
        const targetType = String(req.body?.targetType || '').trim() as ShareTargetType;
        if (!SHARE_TARGET_TYPES.includes(targetType)) {
            return res.status(400).json({ success: false, code: 'INVALID_TARGET_TYPE', error: 'Invalid share targetType.' });
        }
        const targetId = String(req.body?.targetId || (targetType === 'creator_invite' ? userId : '')).trim();
        const projectId = typeof req.body?.projectId === 'string' ? req.body.projectId.trim() : null;
        const result = await ShareLinkService.createOrGetShareLink({
            userId,
            targetType,
            targetId,
            projectId,
        });
        return res.json({ success: true, share: result });
    } catch (err) {
        return handleShareError(res, err);
    }
});

protectedShareRouter.delete('/:code', async (req: Request, res: Response) => {
    try {
        const userId = userOf(req);
        if (!userId) return res.status(401).json({ success: false, code: 'UNAUTHORIZED', error: 'Authentication required.' });
        const result = await ShareLinkService.revokeShareLink(userId, String(req.params.code));
        return res.json(result);
    } catch (err) {
        return handleShareError(res, err);
    }
});

export default protectedShareRouter;

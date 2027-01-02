/**
 * Trend Lab endpoints. Mounted at /api/v1/social-media/projects/:id/trend-lab.
 *
 *   GET  /lanes                         which research lanes are live (UI shows what is missing)
 *   POST /reports        {topic}        start research                         -> 202 {reportId, status}
 *   GET  /reports                       recent reports (20)                    -> 200 {reports}
 *   GET  /reports/:reportId             status, stage, report when done        -> 200 {...}
 *   POST /reports/:reportId/scripts     {clusterId, angleId, platforms, format, durationSec?, mood?, notes?}
 *                                                                              -> 202 {pieceId, calendarId, status}
 *   GET  /scripts/:pieceId              script job status + expanded piece     -> 200 {...}
 *
 * User = the authenticated user; every lookup is scoped to (userId, projectId).
 */
import { Router, Request, Response } from 'express';
import type { TrendLabService } from '@workspace/social-media';

const defaultService = (): TrendLabService => require('@workspace/social-media').getTrendLabService();

function sendError(res: Response, err: any) {
    if (err?.code && err?.statusCode) {
        return res.status(err.statusCode).json({ success: false, code: err.code, error: err.message });
    }
    console.error('[trend-lab.routes] unexpected error', err);
    return res.status(500).json({ success: false, code: 'INTERNAL', error: 'Unexpected error' });
}

const userOf = (req: Request) => String((req as any).user?.id || '');

function extractYoutubeVideoId(raw: unknown): string | null {
    const s = String(raw ?? '').trim();
    if (!s) return null;
    if (/^[A-Za-z0-9_-]{11}$/.test(s)) return s;
    try {
        const u = new URL(s);
        const host = u.hostname.toLowerCase();
        if (host === 'youtu.be' || host.endsWith('.youtu.be')) {
            const id = u.pathname.replace(/^\/+/, '').split('/')[0];
            return /^[A-Za-z0-9_-]{11}$/.test(id) ? id : null;
        }
        if (host === 'youtube.com' || host.endsWith('.youtube.com')) {
            const v = u.searchParams.get('v');
            if (v && /^[A-Za-z0-9_-]{11}$/.test(v)) return v;
            const segs = u.pathname.split('/').filter(Boolean);
            const marker = segs.findIndex((p) => p === 'shorts' || p === 'embed' || p === 'live');
            if (marker >= 0 && segs[marker + 1] && /^[A-Za-z0-9_-]{11}$/.test(segs[marker + 1])) return segs[marker + 1];
        }
    } catch {
        return null;
    }
    return null;
}

export function createTrendLabRouter(getService: () => TrendLabService = defaultService) {
    const router = Router({ mergeParams: true });
    const handle = (fn: (ctx: { svc: TrendLabService; userId: string; projectId: string; req: Request }) => Promise<any>, status = 200) =>
        async (req: Request, res: Response) => {
            try {
                const userId = userOf(req);
                if (!userId) return res.status(401).json({ success: false, code: 'UNAUTHORIZED', error: 'Authentication required' });
                const result = await fn({ svc: getService(), userId, projectId: String(req.params.id), req });
                res.status(status).json({ success: true, ...result });
            } catch (err) {
                sendError(res, err);
            }
        };

    router.get('/lanes', handle(async ({ svc, userId, projectId }) => svc.lanes({ userId, projectId })));
    router.post('/reports', handle(({ svc, userId, projectId, req }) => svc.start({ userId, projectId, body: req.body || {} }), 202));
    router.get('/reports', handle(({ svc, userId, projectId }) => svc.list({ userId, projectId })));
    router.get('/reports/:reportId', handle(({ svc, userId, projectId, req }) => svc.get({ userId, projectId, reportId: String(req.params.reportId) })));
    router.post('/reports/:reportId/scripts', handle(({ svc, userId, projectId, req }) =>
        svc.createScript({ userId, projectId, reportId: String(req.params.reportId), body: req.body || {} }), 202));
    router.get('/scripts/:pieceId', handle(({ svc, userId, projectId, req }) => svc.getScript({ userId, projectId, pieceId: String(req.params.pieceId) })));
    router.post('/youtube-transcript', async (req: Request, res: Response) => {
        try {
            const userId = userOf(req);
            if (!userId) return res.status(401).json({ success: false, code: 'UNAUTHORIZED', error: 'Authentication required' });
            const videoId = extractYoutubeVideoId(req.body?.videoId ?? req.body?.url);
            if (!videoId) return res.status(400).json({ success: false, code: 'INVALID_VIDEO_ID', error: 'Provide a valid YouTube videoId or URL.' });
            const workerUrl = (process.env.TREND_WORKER_URL || 'http://127.0.0.1:4010').replace(/\/+$/, '');
            const secret = process.env.TREND_WORKER_SECRET || '';
            const languages = Array.isArray(req.body?.languages) ? req.body.languages.filter((l: unknown) => typeof l === 'string').slice(0, 5) : undefined;
            const resp = await fetch(`${workerUrl}/youtube-transcript`, {
                method: 'POST',
                headers: { 'Content-Type': 'application/json', ...(secret ? { 'X-Worker-Secret': secret } : {}) },
                body: JSON.stringify({ videoIdOrUrl: videoId, ...(languages?.length ? { languages } : {}) }),
                signal: AbortSignal.timeout(20_000),
            });
            const data: any = await resp.json().catch(() => null);
            if (!resp.ok) {
                return res.status(200).json({ success: true, available: false, videoId, reason: data?.detail || data?.error || `worker_http_${resp.status}` });
            }
            const text = typeof data?.text === 'string' && data.text.trim()
                ? data.text.trim()
                : typeof data?.transcript === 'string'
                    ? data.transcript.trim()
                    : '';
            const available = data?.ok !== false && Boolean(text || data?.segments?.length);
            return res.json({
                success: true,
                available,
                videoId,
                ...(text ? { text, transcript: text } : {}),
                ...data,
            });
        } catch (err: any) {
            return res.status(200).json({ success: true, available: false, reason: 'worker_unavailable' });
        }
    });
    return router;
}

export default createTrendLabRouter();

/**
 * Platform Team endpoints. Mounted at /api/v1/social-media/platform-team/:platform
 * (platform = instagram | linkedin | youtube | facebook | tiktok).
 *
 *   GET  /spec              craft rules for the platform (fold, hashtag cap, playbook)
 *   GET  /overview?projectId=   monitoring: accounts, pipeline, queue craft scores, triaged inbox, live metrics
 *   POST /hooks/score       {hook | hooks[], spoken?}                 deterministic
 *   POST /beat-sheet        {script, targetSeconds?}                  deterministic
 *   POST /copy/lint         {caption, keywords?, title?}              deterministic
 *   POST /thread            {text}                                    deterministic (X thread split)
 *   POST /humanize          {text}                                    deterministic
 *   POST /profile/audit     {handle, displayName?, bio?, ...}         deterministic
 *   POST /outliers          {records[]}                               deterministic
 *   POST /comments/triage   {comments[], keywords?}                   deterministic
 *   POST /posts/audit       {views, medianViews?, reach?, ...}        deterministic
 *   GET  /posts/outliers?projectId=      own posts ranked by multiple of the account median (stored metrics)
 *   POST /posts/refresh-metrics {projectId, force?}   read fresh numbers from the platform, re-rank, update memory
 *   GET  /radar?projectId=  PUT /radar {projectId, handles[]}  POST /radar/scan {projectId}   competitor radar
 *   POST /replies/draft     {projectId, conversationId}               AI reply drafts for a triaged conversation
 *   POST /draft             {idea, format?, projectId?, ...}          AI (503 AI_NOT_CONFIGURED without a key)
 *   POST /repurpose         {text, projectId?}                        AI
 *
 * User = the authenticated user (req.user); it is never read from headers, body or query.
 */
import { Router, Request, Response } from 'express';
import type { PlatformTeamService } from '@workspace/social-media';
import { requirePlanFeature } from '../../../../middleware/plan-feature-guard';
import { extractUrlIdeaContext } from '../../../../services/shared-content/url-idea-extractor.service';

const defaultService = (): PlatformTeamService => {
    const sm = require('@workspace/social-media');
    if (typeof sm.setPlatformTeamUrlResolver === 'function') {
        sm.setPlatformTeamUrlResolver(extractUrlIdeaContext);
    }
    return sm.getPlatformTeamService();
};
const parsePlatform = (raw: unknown) => require('@workspace/social-media').parsePlatform(raw);

function sendError(res: Response, err: any) {
    // SocialDomainError / AutopilotError carry statusCode; PublishError (provider, token vault) carries httpStatus.
    const status = err?.statusCode ?? err?.httpStatus;
    if (err?.code && status) {
        return res.status(status).json({
            success: false,
            code: err.code,
            error: err.message,
            message: err.message,
            ...(err.feature ? { feature: err.feature } : {}),
            ...(err.currentPlanId ? { currentPlanId: err.currentPlanId } : {}),
            ...(err.requiredPlanId ? { requiredPlanId: err.requiredPlanId } : {}),
            ...(err.requiredPriceInr !== undefined ? { requiredPriceInr: err.requiredPriceInr } : {}),
            ...(String(err.code).startsWith('PLAN_') ? { upgradeRequired: true } : {}),
            ...(err.details ? { details: err.details } : {}),
        });
    }
    console.error('[platform-team.routes] unexpected error', err);
    return res.status(500).json({ success: false, code: 'INTERNAL', error: 'Unexpected error' });
}

const userOf = (req: Request) => String((req as any).user?.id || '');

export function createPlatformTeamRouter(getService: () => PlatformTeamService = defaultService) {
    const router = Router({ mergeParams: true });

    const handle = (fn: (ctx: { req: Request; platform: any; userId: string; svc: PlatformTeamService }) => unknown | Promise<unknown>) =>
        async (req: Request, res: Response) => {
            try {
                const userId = userOf(req);
                if (!userId) return res.status(401).json({ success: false, code: 'UNAUTHORIZED', error: 'Authentication required' });
                const data = await fn({ req, platform: parsePlatform(req.params.platform), userId, svc: getService() });
                res.json({ success: true, data });
            } catch (err) {
                sendError(res, err);
            }
        };

    router.get('/spec', handle(({ svc, platform }) => svc.spec(platform)));
    router.get('/overview', handle(({ svc, platform, userId, req }) => svc.overview(platform, { userId, projectId: String(req.query.projectId || '') })));

    router.post('/hooks/score', handle(({ svc, platform, req }) => svc.scoreHooks(platform, req.body)));
    router.post('/hooks/improve', handle(({ svc, platform, userId, req }) => svc.improveHook(platform, { userId, projectId: req.body?.projectId ? String(req.body.projectId) : undefined, body: req.body })));
    router.post('/beat-sheet', handle(({ svc, platform, req }) => svc.beatSheet(platform, req.body)));
    router.post('/beat-sheet/improve', handle(({ svc, platform, userId, req }) => svc.improveScript(platform, { userId, projectId: req.body?.projectId ? String(req.body.projectId) : undefined, body: req.body })));
    router.post('/copy/lint', handle(({ svc, platform, req }) => svc.lintCopy(platform, req.body)));
    router.post('/copy/improve', handle(({ svc, platform, userId, req }) => svc.improveCopy(platform, { userId, projectId: req.body?.projectId ? String(req.body.projectId) : undefined, body: req.body })));
    router.post('/thread', handle(({ svc, req }) => svc.thread(req.body)));
    router.post('/humanize', handle(({ svc, req }) => svc.humanize(req.body)));
    router.post('/humanize/rewrite', handle(({ svc, platform, userId, req }) => svc.rewriteHumanize(platform, { userId, projectId: req.body?.projectId ? String(req.body.projectId) : undefined, body: req.body })));
    router.post('/profile/audit', handle(({ svc, platform, req }) => svc.auditProfile(platform, req.body)));
    router.post('/profile/audit-connected', handle(({ svc, platform, userId, req }) => svc.auditConnected(platform, { userId, projectId: String(req.body?.projectId || '') })));
    router.post('/profile/improve', handle(({ svc, platform, userId, req }) => svc.improveProfile(platform, { userId, projectId: req.body?.projectId ? String(req.body.projectId) : undefined, body: req.body })));
    router.post('/check/reaction', handle(({ svc, platform, userId, req }) => svc.reaction(platform, { userId, projectId: req.body?.projectId ? String(req.body.projectId) : undefined, body: req.body })));
    router.post('/check/reaction/improve', handle(({ svc, platform, userId, req }) => svc.improveReaction(platform, { userId, projectId: req.body?.projectId ? String(req.body.projectId) : undefined, body: req.body })));
    router.post('/outliers', handle(({ svc, req }) => svc.outliers(req.body)));
    router.post('/comments/triage', handle(({ svc, req }) => svc.triage(req.body)));
    router.post('/posts/audit', handle(({ svc, platform, req }) => svc.auditPost(platform, req.body)));
    router.post('/posts/audit/next-moves', handle(({ svc, platform, userId, req }) => svc.postAuditNextMoves(platform, { userId, projectId: req.body?.projectId ? String(req.body.projectId) : undefined, body: req.body })));

    // Own post metrics: stored numbers from each platform's API, ranked against the account's own median.
    router.get('/posts/outliers', handle(({ svc, platform, userId, req }) => svc.ownOutliers(platform, { userId, projectId: String(req.query.projectId || '') })));
    router.post('/posts/refresh-metrics', handle(({ svc, platform, userId, req }) => svc.refreshMetrics(platform, { userId, projectId: String(req.body?.projectId || ''), force: req.body?.force === true })));

    // Competitor radar through official APIs (Instagram business discovery, YouTube Data API, X API).
    router.get('/radar', handle(({ svc, platform, userId, req }) => svc.radar(platform, { userId, projectId: String(req.query.projectId || '') })));
    router.put('/radar', handle(({ svc, platform, userId, req }) => svc.setRadar(platform, { userId, projectId: String(req.body?.projectId || ''), handles: req.body?.handles })));
    router.post('/radar/scan', handle(({ svc, platform, userId, req }) => svc.scanRadar(platform, { userId, projectId: String(req.body?.projectId || '') })));
    router.post('/radar/analyze-ideas', handle(({ svc, platform, userId, req }) => svc.analyzeRadarIdeas(platform, { userId, projectId: String(req.body?.projectId || '') })));

    // AI reply drafts for one triaged inbox conversation (drafts only; sending stays in the inbox).
    router.post('/replies/draft', handle(({ svc, platform, userId, req }) => svc.draftReplies(platform, { userId, projectId: String(req.body?.projectId || ''), conversationId: String(req.body?.conversationId || '') })));

    router.get('/videos', handle(({ platform, userId, req }) => {
        const { PlatformVideosService } = require('@workspace/social-media');
        return PlatformVideosService.listPlatformVideos(platform, {
            userId,
            projectId: String(req.query.projectId || ''),
            query: typeof req.query.q === 'string' ? req.query.q : undefined,
            range: typeof req.query.range === 'string' ? req.query.range : undefined,
        });
    }));

    router.get('/videos/:mediaId/comments', handle(({ platform, userId, req }) => {
        const { PlatformVideosService } = require('@workspace/social-media');
        return PlatformVideosService.getVideoComments(platform, String(req.params.mediaId), {
            userId,
            projectId: String(req.query.projectId || ''),
            socialAccountId: typeof req.query.socialAccountId === 'string' ? req.query.socialAccountId : undefined,
            postId: typeof req.query.postId === 'string' ? req.query.postId : undefined,
        });
    }));

    router.post('/comments/:commentId/like', handle(({ platform, userId, req }) => {
        const { PlatformVideosService } = require('@workspace/social-media');
        return PlatformVideosService.likeVideoComment(platform, String(req.params.commentId), {
            userId,
            projectId: String(req.body?.projectId || ''),
            socialAccountId: typeof req.body?.socialAccountId === 'string' ? req.body.socialAccountId : undefined,
        });
    }));

    router.post('/comments/:commentId/reply', handle(({ platform, userId, req }) => {
        const { PlatformVideosService } = require('@workspace/social-media');
        return PlatformVideosService.replyToVideoComment(platform, String(req.params.commentId), {
            userId,
            projectId: String(req.body?.projectId || ''),
            socialAccountId: typeof req.body?.socialAccountId === 'string' ? req.body.socialAccountId : undefined,
            text: String(req.body?.text || ''),
        });
    }));

    router.post('/draft', requirePlanFeature('trend_draft_from_idea'), handle(({ svc, platform, userId, req }) => svc.draft(platform, { userId, projectId: req.body?.projectId ? String(req.body.projectId) : undefined, body: req.body })));
    router.post('/repurpose', requirePlanFeature('trend_draft_from_idea'), handle(({ svc, platform, userId, req }) => svc.repurpose(platform, { userId, projectId: req.body?.projectId ? String(req.body.projectId) : undefined, body: req.body })));
    router.post('/discover-ideas', requirePlanFeature('trend_draft_from_idea'), handle(({ svc, platform, userId, req }) => svc.discoverIdeas(platform, { userId, projectId: req.body?.projectId ? String(req.body.projectId) : undefined, body: req.body })));

    return router;
}

export default createPlatformTeamRouter();

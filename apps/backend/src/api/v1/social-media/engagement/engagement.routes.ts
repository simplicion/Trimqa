import { Router, Request, Response } from 'express';
import { EngagementRuleService, EngagementMatcher, InboundEngagementEvent, MetaEngagementPoller, LinkedInCommentPoller, SocialInboxService, SocialDomainError } from '@workspace/social-media';
import { resolveHttpProjectScope, sendRouteError } from '../route-errors';
import { requestContext } from '@workspace/db';
import { assertRequestPlanFeature } from '../../../../middleware/plan-feature-guard';

const router = Router();

function getUserId(req: Request): string {
    const fromContext = requestContext.getStore()?.userId;
    if (fromContext) return String(fromContext);
    const fromUser = (req as any).user?.id;
    if (fromUser) return String(fromUser);
    throw new SocialDomainError('UNAUTHENTICATED', 401, 'Authentication required');
}

/**
 * GET /api/v1/social-media/engagement/rules
 * List engagement automation rules for the user
 */
router.get('/rules', async (req: Request, res: Response) => {
    try {
        const userId = getUserId(req);
        const { socialAccountId, status, postId } = req.query;
        const resolvedProjectId = await resolveHttpProjectScope(req, userId, {
            requiredIfUserHasProjects: true,
            allowMissing: Boolean(postId || socialAccountId),
        });
        const rules = await EngagementRuleService.listRules(userId, {
            projectId: resolvedProjectId ?? undefined,
            socialAccountId: socialAccountId as string,
            postId: typeof postId === 'string' ? postId : undefined,
            status: status as any,
        });
        res.json({ success: true, rules });
    } catch (error: any) {
        sendRouteError(res, error, 'engagement');
    }
});

/**
 * POST /api/v1/social-media/engagement/rules
 * Create a new engagement rule (e.g. comment-to-DM, auto-like, keyword trigger)
 */
router.post('/rules', async (req: Request, res: Response) => {
    try {
        const userId = getUserId(req);
        const body = req.body || {};
        if (body.postId || body.platformMediaId || body.mode === 'existing_post' || body.applyToExistingPosts === true) {
            await assertRequestPlanFeature(req, 'engagement_existing_post');
        } else {
            await assertRequestPlanFeature(req, 'engagement_comment_funnel');
        }
        const rule = await EngagementRuleService.createRule(userId, req.body);
        res.status(201).json({ success: true, rule });
    } catch (error: any) {
        sendRouteError(res, error, 'engagement');
    }
});

/**
 * GET /api/v1/social-media/engagement/rules/:id
 * Retrieve a specific engagement rule
 */
router.get('/rules/:id', async (req: Request, res: Response) => {
    try {
        const userId = getUserId(req);
        const rule = await EngagementRuleService.getRule(userId, String(req.params.id));
        if (!rule) {
            return res.status(404).json({ success: false, error: 'Rule not found' });
        }
        res.json({ success: true, rule });
    } catch (error: any) {
        sendRouteError(res, error, 'engagement');
    }
});

/**
 * PUT /api/v1/social-media/engagement/rules/:id
 * Update an existing engagement rule
 */
router.put('/rules/:id', async (req: Request, res: Response) => {
    try {
        const userId = getUserId(req);
        const body = req.body || {};
        if (body.postId || body.platformMediaId || body.mode === 'existing_post' || body.applyToExistingPosts === true) {
            await assertRequestPlanFeature(req, 'engagement_existing_post');
        }
        const rule = await EngagementRuleService.updateRule(userId, String(req.params.id), req.body);
        res.json({ success: true, rule });
    } catch (error: any) {
        sendRouteError(res, error, 'engagement');
    }
});

/**
 * DELETE /api/v1/social-media/engagement/rules/:id
 * Delete an engagement rule
 */
router.delete('/rules/:id', async (req: Request, res: Response) => {
    try {
        const userId = getUserId(req);
        const result = await EngagementRuleService.deleteRule(userId, String(req.params.id));
        res.json({ success: true, ...result });
    } catch (error: any) {
        sendRouteError(res, error, 'engagement');
    }
});

/**
 * PATCH /api/v1/social-media/engagement/rules/:id/toggle
 * Toggle rule status between active and paused
 */
router.patch('/rules/:id/toggle', async (req: Request, res: Response) => {
    try {
        const userId = getUserId(req);
        const rule = await EngagementRuleService.toggleRule(userId, String(req.params.id));
        res.json({ success: true, rule });
    } catch (error: any) {
        sendRouteError(res, error, 'engagement');
    }
});

/**
 * GET /api/v1/social-media/engagement/stats
 * Aggregate engagement telemetry: rules count, triggers, DMs sent, comments liked, leads
 */
router.get('/stats', async (req: Request, res: Response) => {
    try {
        const userId = getUserId(req);
        const projectId = await resolveHttpProjectScope(req, userId, { requiredIfUserHasProjects: true });
        const stats = await EngagementRuleService.getEngagementStats(
            userId,
            projectId ?? undefined
        );
        res.json({ success: true, stats });
    } catch (error: any) {
        sendRouteError(res, error, 'engagement');
    }
});

/**
 * GET /api/v1/social-media/engagement/leads
 * Captured leads with search, date range, platform, and reel/post filters
 */
router.get('/leads', async (req: Request, res: Response) => {
    try {
        const userId = getUserId(req);
        const projectId = await resolveHttpProjectScope(req, userId, {
            requiredIfUserHasProjects: true,
            allowMissing: Boolean(req.query.postId || req.query.platformMediaId),
        });
        const leads = await EngagementRuleService.getLeads(userId, {
            projectId: projectId ?? undefined,
            search: req.query.search as string | undefined,
            platform: req.query.platform as string | undefined,
            status: req.query.status as string | undefined,
            postId: req.query.postId as string | undefined,
            platformMediaId: req.query.platformMediaId as string | undefined,
            from: req.query.from as string | undefined,
            to: req.query.to as string | undefined,
        });
        res.json({ success: true, leads });
    } catch (error: any) {
        sendRouteError(res, error, 'engagement');
    }
});

/**
 * POST /api/v1/social-media/engagement/leads/scan
 * Scans DMs and recent post/video comments across IG, FB, YouTube, LinkedIn for leads.
 */
router.post('/leads/scan', async (req: Request, res: Response) => {
    try {
        const userId = getUserId(req);
        const { LeadScannerService } = require('@workspace/social-media');
        const result = await LeadScannerService.scanProjectLeads(userId, {
            projectId: typeof req.body?.projectId === 'string' ? req.body.projectId : undefined,
            platform: typeof req.body?.platform === 'string' ? req.body.platform : undefined,
        });
        res.json({ success: true, ...result });
    } catch (error: any) {
        sendRouteError(res, error, 'engagement');
    }
});

/**
 * POST /api/v1/social-media/engagement/leads/convert
 * Bulk marks leads as converted (or reopens them to leads).
 */
router.post('/leads/convert', async (req: Request, res: Response) => {
    try {
        const userId = getUserId(req);
        const ids = Array.isArray(req.body?.ids) ? req.body.ids : [];
        if (!ids.length) return res.status(400).json({ success: false, error: 'ids array is required' });
        const status = req.body?.status === 'new' ? 'new' : 'converted';
        const { LeadScannerService } = require('@workspace/social-media');
        const result = await LeadScannerService.setLeadsStatus(userId, ids, status);
        res.json({ success: true, status, ...result });
    } catch (error: any) {
        sendRouteError(res, error, 'engagement');
    }
});

/**
 * POST /api/v1/social-media/engagement/sync
 * Actively polls comments & DMs across connected IG, FB, YT, and LinkedIn accounts
 * and runs any matching engagement rules / Auto-DM immediately (triggered on pull-to-refresh).
 */
router.post('/sync', async (req: Request, res: Response) => {
    try {
        const userId = getUserId(req);
        const projectId = typeof req.body?.projectId === 'string' ? req.body.projectId : undefined;
        const [commentsResult, dmsResult, linkedInResult] = await Promise.all([
            MetaEngagementPoller.pollActiveComments({ userId, force: true }).catch((e: any) => ({ error: String(e?.message || e) })),
            SocialInboxService.syncConversations({ userId, projectId }).catch((e: any) => ({ error: String(e?.message || e) })),
            LinkedInCommentPoller.pollActivePosts({ userId, projectId }).catch((e: any) => ({ error: String(e?.message || e) })),
        ]);
        res.json({ success: true, comments: commentsResult, dms: dmsResult, linkedin: linkedInResult });
    } catch (error: any) {
        sendRouteError(res, error, 'engagement');
    }
});

/**
 * POST /api/v1/social-media/engagement/test-match
 * Simulation utility: test whether a sample comment or DM matches any configured rules
 */
router.post('/test-match', async (req: Request, res: Response) => {
    try {
        const userId = getUserId(req);
        const event: InboundEngagementEvent = {
            ...req.body,
            eventType: req.body?.eventType || 'comment',
            userId,
        };
        const matchingRule = await EngagementMatcher.findMatchingRule(event, {
            isSimulation: true,
            projectId: typeof req.body?.projectId === 'string' ? req.body.projectId : undefined,
        });
        res.json({
            success: true,
            matched: Boolean(matchingRule),
            rule: matchingRule,
        });
    } catch (error: any) {
        sendRouteError(res, error, 'engagement');
    }
});

export default router;

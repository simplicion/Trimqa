import { Router, Request, Response } from 'express';
import {
    ManagerOrchestratorService,
    CalendarSubagent,
    InboxSubagent,
    AnalyticsSubagent,
    DirectorSubagent,
    VideoIntelligenceService,
    MilestoneService,
    SocialDomainError,
} from '@workspace/social-media';
import { resolveHttpProjectScope, sendRouteError } from '../route-errors';
import { requestContext } from '@workspace/db';

const router = Router();

function getUserId(req: Request): string {
    const fromContext = requestContext.getStore()?.userId;
    if (fromContext) return String(fromContext);
    const fromUser = (req as any).user?.id;
    if (fromUser) return String(fromUser);
    throw new SocialDomainError('UNAUTHENTICATED', 401, 'Authentication required');
}

/**
 * POST /api/v1/social-media/manager/chat
 * Primary conversational endpoint for 180 Manager Agent.
 */
router.post('/chat', async (req: Request, res: Response) => {
    try {
        const userId = getUserId(req);
        const { message, projectId, conversationId, attachedAssetUrl } = req.body;
        if (!message || typeof message !== 'string') {
            return res.status(400).json({ success: false, error: 'message is required' });
        }
        const outcome = await ManagerOrchestratorService.handleUserChat(userId, {
            message,
            projectId,
            conversationId,
            attachedAssetUrl,
        });
        res.json({ success: true, ...outcome });
    } catch (error: any) {
        sendRouteError(res, error, 'manager');
    }
});

/**
 * GET /api/v1/social-media/manager/conversations?projectId=
 * The caller's 180 Manager conversations, newest first.
 */
router.get('/conversations', async (req: Request, res: Response) => {
    try {
        const userId = getUserId(req);
        const projectId = (await resolveHttpProjectScope(req, userId, { requiredIfUserHasProjects: true })) ?? undefined;
        res.json({ success: true, conversations: await ManagerOrchestratorService.listConversations(userId, projectId) });
    } catch (error: any) {
        sendRouteError(res, error, 'manager');
    }
});

/**
 * GET /api/v1/social-media/manager/conversations/:id/messages
 * Transcript of one conversation (404 for another workspace's conversation).
 */
router.get('/conversations/:id/messages', async (req: Request, res: Response) => {
    try {
        const userId = getUserId(req);
        const projectId = typeof req.query.projectId === 'string' && req.query.projectId.trim() ? req.query.projectId.trim() : undefined;
        res.json({ success: true, messages: await ManagerOrchestratorService.getMessages(userId, String(req.params.id), projectId) });
    } catch (error: any) {
        sendRouteError(res, error, 'manager');
    }
});

/**
 * PATCH /api/v1/social-media/manager/conversations/:id
 * Rename a conversation (user-scoped).
 */
router.patch('/conversations/:id', async (req: Request, res: Response) => {
    try {
        const userId = getUserId(req);
        const title = String(req.body?.title || '');
        const projectId = typeof req.body?.projectId === 'string' && req.body.projectId.trim()
            ? req.body.projectId.trim()
            : typeof req.query.projectId === 'string' && req.query.projectId.trim()
                ? req.query.projectId.trim()
                : undefined;
        const conversation = await ManagerOrchestratorService.renameConversation(userId, String(req.params.id), title, projectId);
        res.json({ success: true, conversation });
    } catch (error: any) {
        sendRouteError(res, error, 'manager');
    }
});

/**
 * DELETE /api/v1/social-media/manager/conversations/:id
 * Delete a conversation and its messages (user-scoped).
 */
router.delete('/conversations/:id', async (req: Request, res: Response) => {
    try {
        const userId = getUserId(req);
        const projectId = typeof req.query.projectId === 'string' && req.query.projectId.trim() ? req.query.projectId.trim() : undefined;
        const result = await ManagerOrchestratorService.deleteConversation(userId, String(req.params.id), projectId);
        res.json({ success: true, ...result });
    } catch (error: any) {
        sendRouteError(res, error, 'manager');
    }
});

/**
 * POST /api/v1/social-media/manager/actions/execute
 * Executes an actionable suggestion proposed by 180 Manager (e.g. calendar pivot, director rule).
 */
router.post('/actions/execute', async (req: Request, res: Response) => {
    try {
        const userId = getUserId(req);
        const { action, conversationId } = req.body;
        if (!action || !action.type) {
            return res.status(400).json({ success: false, error: 'Valid action payload required' });
        }
        const outcome = await ManagerOrchestratorService.executeAction(userId, action, {
            conversationId: typeof conversationId === 'string' ? conversationId : undefined,
        });
        res.json({ success: true, result: outcome });
    } catch (error: any) {
        sendRouteError(res, error, 'manager');
    }
});

/**
 * GET /api/v1/social-media/manager/calendar-status
 * Date-aware calendar status inspection (past vs upcoming days).
 */
router.get('/calendar-status', async (req: Request, res: Response) => {
    try {
        const userId = getUserId(req);
        const { projectId } = req.query;
        if (!projectId || typeof projectId !== 'string') {
            return res.status(400).json({ success: false, error: 'projectId is required' });
        }
        const status = await CalendarSubagent.getCalendarStatus(userId, projectId);
        res.json({ success: true, status });
    } catch (error: any) {
        sendRouteError(res, error, 'manager');
    }
});

/**
 * GET /api/v1/social-media/manager/inbox-opportunities
 * Discovers high-intent deals and leads across all connected social DMs.
 */
router.get('/inbox-opportunities', async (req: Request, res: Response) => {
    try {
        const userId = getUserId(req);
        const { projectId, platform, limit } = req.query;
        if (!projectId || typeof projectId !== 'string' || !projectId.trim()) {
            return res.status(400).json({ success: false, error: 'projectId is required' });
        }
        const opportunities = await InboxSubagent.findOpportunities(userId, {
            projectId: projectId.trim(),
            platform: platform as string,
            limit: limit ? Number(limit) : 10,
        });
        res.json({ success: true, opportunities });
    } catch (error: any) {
        sendRouteError(res, error, 'manager');
    }
});

/**
 * GET /api/v1/social-media/manager/analytics-summary
 * Aggregates cross-account performance and winning video formats for one project.
 */
router.get('/analytics-summary', async (req: Request, res: Response) => {
    try {
        const userId = getUserId(req);
        const { projectId } = req.query;
        if (!projectId || typeof projectId !== 'string' || !projectId.trim()) {
            return res.status(400).json({ success: false, error: 'projectId is required' });
        }
        const summary = await AnalyticsSubagent.getCrossAccountSummary(userId, projectId.trim());
        res.json({ success: true, summary });
    } catch (error: any) {
        sendRouteError(res, error, 'manager');
    }
});

/**
 * POST /api/v1/social-media/manager/video-intel
 * Evaluates video traits (hook score, visual hook, speech transcript, pacing) with multimodal AI.
 */
router.post('/video-intel', async (req: Request, res: Response) => {
    try {
        const userId = getUserId(req);
        const { projectId, postId, assetUrl, captionOrTitle, speechTranscript, durationSec, cutsPerMinute } = req.body;
        if (!projectId) {
            return res.status(400).json({ success: false, error: 'projectId is required' });
        }
        const traits = await VideoIntelligenceService.analyzeVideoTraits(userId, projectId, {
            postId,
            assetUrl,
            captionOrTitle,
            speechTranscript,
            durationSec,
            cutsPerMinute,
        });
        res.json({ success: true, traits });
    } catch (error: any) {
        sendRouteError(res, error, 'manager');
    }
});

router.get('/milestones', async (req: Request, res: Response) => {
    try {
        const userId = getUserId(req);
        const projectId = typeof req.query.projectId === 'string' ? req.query.projectId : '';
        if (!projectId) return res.status(400).json({ success: false, error: 'projectId is required' });
        const includeCompleted = req.query.includeCompleted === 'true';
        const milestones = await MilestoneService.listMilestones(userId, projectId, { includeCompleted });
        res.json({ success: true, milestones });
    } catch (error: any) {
        sendRouteError(res, error, 'manager.milestones');
    }
});

router.post('/milestones', async (req: Request, res: Response) => {
    try {
        const userId = getUserId(req);
        const { projectId, title, targetCount, currentCount, unit, cadence, dueDate } = req.body || {};
        if (!projectId) return res.status(400).json({ success: false, error: 'projectId is required' });
        const milestone = await MilestoneService.createMilestone(userId, String(projectId), {
            title,
            targetCount,
            currentCount,
            unit,
            cadence,
            dueDate,
        });
        res.status(201).json({ success: true, milestone });
    } catch (error: any) {
        sendRouteError(res, error, 'manager.milestones.create');
    }
});

router.patch('/milestones/:milestoneId', async (req: Request, res: Response) => {
    try {
        const userId = getUserId(req);
        const milestone = await MilestoneService.updateMilestone(userId, String(req.params.milestoneId), req.body || {});
        res.json({ success: true, milestone });
    } catch (error: any) {
        sendRouteError(res, error, 'manager.milestones.update');
    }
});

router.delete('/milestones/:milestoneId', async (req: Request, res: Response) => {
    try {
        const userId = getUserId(req);
        const result = await MilestoneService.deleteMilestone(userId, String(req.params.milestoneId));
        res.json({ success: true, ...result });
    } catch (error: any) {
        sendRouteError(res, error, 'manager.milestones.delete');
    }
});

export default router;

import { Router, Request, Response } from 'express';
import * as SocialMediaModule from '@workspace/social-media';
import { getProjectAnalytics, fetchLivePlatformMetrics, SocialInsightsError, MilestoneService, EngagementRuleService } from '@workspace/social-media';
import { brandLogoHandler, brandLogoMultipart, defaultBrandLogoDeps } from './brand-logo-upload';
import { sendRouteError } from '../route-errors';
import { prisma } from '@workspace/db';
import { verifyPassword } from '../../../../services/auth/password.service';
import { destroyProjectCompletely } from './project-destruction.service';

const router = Router();

/** Maps BrandConsciousnessError (validation 400, not found 404, ...) to a JSON error; anything else is a 500. */
function sendBrandError(res: Response, error: any, label: string) {
    if (error?.name === 'BrandConsciousnessError') {
        return res.status(error.status).json({ success: false, error: error.code, message: error.message, ...(error.details ? { details: error.details } : {}) });
    }
    console.error(`[SocialProjects] ${label} failed:`, error?.message);
    return res.status(500).json({ success: false, error: 'BRAND_CONSCIOUSNESS_FAILED', message: 'Could not process the brand profile.' });
}

const userOf = (req: Request): string | undefined => (req as any).user?.id;

function getService(): typeof SocialMediaModule.SocialProjectService {
    return SocialMediaModule.SocialProjectService || 
           (SocialMediaModule as any).default?.SocialProjectService || 
           require('@workspace/social-media').SocialProjectService;
}

// List social media projects
router.get('/', async (req: Request, res: Response) => {
    try {
        const { search, status, limit, offset } = req.query;
        const userId = userOf(req);
        const service = getService();
        const result = await service.listProjects({
            search: search as string,
            status: status as string,
            limit: limit ? parseInt(limit as string) : 50,
            offset: offset ? parseInt(offset as string) : 0,
            userId
        });
        res.json({ success: true, ...result });
    } catch (error: any) {
        res.status(400).json({ success: false, error: error.message });
    }
});

// Create social media project
router.post('/', async (req: Request, res: Response) => {
    try {
        const user = (req as any).user;
        const userId = user?.id;
        const service = getService();
        const project = await service.createProject(req.body, userId || 'system_user', userId);
        res.status(201).json({ success: true, project });
    } catch (error: any) {
        if (error?.name === 'BrandConsciousnessError') return sendBrandError(res, error, 'create project');
        if (error?.code === 'PLAN_FEATURE_LOCKED') {
            return res.status(403).json({
                success: false,
                code: error.code,
                feature: error.feature,
                currentPlanId: error.currentPlanId,
                requiredPlanId: error.requiredPlanId,
                requiredPriceInr: error.requiredPriceInr,
                upgradeRequired: true,
                error: error.message,
                message: error.message,
            });
        }
        if (error?.code === 'PROJECT_LIMIT_REACHED' || error?.status === 403) {
            return res.status(403).json({
                success: false,
                code: error.code || 'PROJECT_LIMIT_REACHED',
                error: error.message,
                maxProjects: error.baseIncludedProjects ?? 2,
                baseIncludedProjects: error.baseIncludedProjects ?? 2,
                extraProjectPriceInr: error.extraProjectPriceInr ?? 650,
                upgradeRequired: true,
            });
        }
        res.status(400).json({ success: false, error: error.message });
    }
});

// Get project details
router.get('/:id', async (req: Request, res: Response) => {
    try {
        const userId = userOf(req);
        const service = getService();
        const project = await service.getProjectById(String(req.params.id), userId);
        res.json({ success: true, project });
    } catch (error: any) {
        res.status(404).json({ success: false, error: error.message });
    }
});

// Update project settings & metadata
router.put('/:id', async (req: Request, res: Response) => {
    try {
        const userId = userOf(req);
        const service = getService();
        const project = await service.updateProjectSettings(String(req.params.id), req.body, userId);
        res.json({ success: true, project });
    } catch (error: any) {
        if (error?.code === 'PROJECT_PAUSED_BILLING') {
            return sendRouteError(res, error, 'projects.update');
        }
        res.status(400).json({ success: false, error: error.message });
    }
});

// Brand consciousness: the user's brand profile + completeness (no invented values). See docs/social-studio-mobile/BRAND_CONSCIOUSNESS_API.md
router.get('/:id/brand-consciousness', async (req: Request, res: Response) => {
    try {
        const userId = userOf(req);
        const brand = await SocialMediaModule.getProjectBrandConsciousness(String(req.params.id), userId as string);
        res.json({ success: true, brand });
    } catch (error: any) {
        sendBrandError(res, error, 'get brand consciousness');
    }
});

// Partial update (absent = unchanged, null/""/[] = clear). Zod-validated; unknown fields are rejected.
router.put('/:id/brand-consciousness', async (req: Request, res: Response) => {
    try {
        const userId = userOf(req);
        const brand = await SocialMediaModule.updateProjectBrandConsciousness(String(req.params.id), userId as string, req.body);
        res.json({ success: true, brand });
    } catch (error: any) {
        sendBrandError(res, error, 'update brand consciousness');
    }
});

// Logo upload (multipart field "logo": PNG/JPEG/WebP/SVG, max 2 MB). Returns { logoUrl, brand }.
router.post('/:id/brand-consciousness/logo', brandLogoMultipart, (req: Request, res: Response) => brandLogoHandler(defaultBrandLogoDeps())(req, res));

// Unified Master Project Calendar (aggregates primary calendar + Trend Lab batches with collision markers)
router.get('/:id/master-calendar', async (req: Request, res: Response) => {
    try {
        const userId = userOf(req);
        if (!userId) return res.status(401).json({ success: false, error: 'Authentication required' });
        const masterCalendar = await SocialMediaModule.ContentCalendarService.getMasterCalendar(String(req.params.id), userId);
        res.json({ success: true, ...masterCalendar });
    } catch (error: any) {
        sendRouteError(res, error, 'projects.master-calendar');
    }
});

// Get project dashboard metrics, timeframe-scoped Trimqa platform usage & attention items
router.get('/:id/dashboard', async (req: Request, res: Response) => {
    try {
        const userId = userOf(req);
        const service = getService();
        const range = typeof req.query.range === 'string' ? req.query.range : undefined;
        const dashboard = await service.getProjectDashboardMetrics(String(req.params.id), userId, range);
        res.json({ success: true, dashboard });
    } catch (error: any) {
        res.status(400).json({ success: false, error: error.message });
    }
});

// Get compact platform summaries for Home screen (views, followers, uploaded counts, latest video)
// Supports ?range=current_month|2m|3m|4m|all (defaults to current_month: 1st of month -> today).
router.get('/:id/platform-summaries', async (req: Request, res: Response) => {
    try {
        const userId = userOf(req);
        if (!userId) return res.status(401).json({ success: false, error: 'Unauthorized' });
        const { PlatformVideosService } = require('@workspace/social-media');
        const range = typeof req.query.range === 'string' ? req.query.range : undefined;
        const summaries = await PlatformVideosService.getHomePlatformSummaries({
            userId: String(userId),
            projectId: String(req.params.id),
            range,
        });
        res.json({ success: true, summaries });
    } catch (error: any) {
        res.status(400).json({ success: false, error: error.message });
    }
});

// Project analytics over a range (7d | 30d | 90d), computed from this workspace's own records only
router.get('/:id/analytics', async (req: Request, res: Response) => {
    try {
        const userId = userOf(req);
        const range = typeof req.query.range === 'string' ? req.query.range : undefined;
        const analytics = await getProjectAnalytics({ projectId: String(req.params.id), userId: userId || '', range });
        res.json({ success: true, analytics });
    } catch (error: any) {
        if (error instanceof SocialInsightsError) {
            return res.status(error.status).json({ success: false, error: error.code, message: error.message });
        }
        console.error('[SocialProjects] analytics failed:', error?.message);
        res.status(500).json({ success: false, error: 'ANALYTICS_FAILED', message: 'Could not compute analytics.' });
    }
});

// Account metrics per connected network: `source` live | stored | unavailable (never estimated)
router.get('/:id/platform-metrics', async (req: Request, res: Response) => {
    try {
        const userId = userOf(req);
        const metrics = await fetchLivePlatformMetrics({ projectId: String(req.params.id), userId: userId || '' });
        res.json({ success: true, metrics });
    } catch (error: any) {
        if (error instanceof SocialInsightsError) {
            return res.status(error.status).json({ success: false, error: error.code, message: error.message });
        }
        console.error('[SocialProjects] platform metrics failed:', error?.message);
        res.status(500).json({ success: false, error: 'METRICS_FAILED', message: 'Could not load platform metrics.' });
    }
});

// Get project chronological activity feed
router.get('/:id/activity', async (req: Request, res: Response) => {
    try {
        const limit = req.query.limit ? parseInt(req.query.limit as string) : 25;
        const userId = userOf(req);
        const service = getService();
        const activity = await service.getProjectActivityFeed(String(req.params.id), limit, userId);
        res.json({ success: true, activity });
    } catch (error: any) {
        res.status(400).json({ success: false, error: error.message });
    }
});

// Link social account to project
router.post('/:id/accounts', async (req: Request, res: Response) => {
    try {
        const { accountId } = req.body;
        if (!accountId) return res.status(400).json({ success: false, error: 'accountId is required' });
        const userId = userOf(req);
        const service = getService();
        const result = await service.linkSocialAccount(String(req.params.id), String(accountId), userId);
        res.json({ success: true, result });
    } catch (error: any) {
        sendRouteError(res, error, 'projects.link-account');
    }
});

// Unlink social account from project
router.delete('/:id/accounts/:accId', async (req: Request, res: Response) => {
    try {
        const userId = userOf(req);
        const service = getService();
        const result = await service.unlinkSocialAccount(String(req.params.id), String(req.params.accId), userId);
        res.json({ success: true, result });
    } catch (error: any) {
        sendRouteError(res, error, 'projects.unlink-account');
    }
});

// Discard an incomplete draft project (no password needed; preserves any unlocked 30-day paid slot)
router.post('/:id/discard', async (req: Request, res: Response) => {
    try {
        const userId = userOf(req);
        if (!userId) {
            return res.status(401).json({ success: false, error: 'Authentication required' });
        }
        const projectId = String(req.params.id);
        const service = getService();
        const discardRes = await service.discardIncompleteProject(projectId, userId);
        // Clean up any partial R2/brand artifacts asynchronously without failing slot preservation
        await destroyProjectCompletely({ projectId, userId }).catch(() => {});
        res.json({ success: true, ...discardRes });
    } catch (error: any) {
        sendRouteError(res, error, 'projects.discard');
    }
});

// Permanently destroy social media project (password-verified, wipes all DB data, R2 files, and social links)
router.delete('/:id', async (req: Request, res: Response) => {
    try {
        const userId = userOf(req);
        if (!userId) {
            return res.status(401).json({ success: false, error: 'Authentication required' });
        }

        const password = String(
            req.body?.password ?? req.headers['x-confirm-password'] ?? req.query?.password ?? '',
        );

        const user = await (prisma as any).user?.findUnique?.({
            where: { id: userId },
            select: { id: true, password: true },
        });
        if (!user) {
            return res.status(401).json({ success: false, error: 'Account not found' });
        }
        if (user.password) {
            if (!password || !verifyPassword(password, user.password)) {
                return res.status(403).json({
                    success: false,
                    code: 'INVALID_PASSWORD',
                    error: 'Incorrect password. Enter your account password to permanently delete this project.',
                });
            }
        } else if (req.body?.confirmText !== 'DELETE' && !password) {
            return res.status(403).json({
                success: false,
                code: 'PASSWORD_REQUIRED',
                error: 'Password confirmation is required to delete this project.',
            });
        }

        const result = await destroyProjectCompletely({
            projectId: String(req.params.id),
            userId,
        });
        res.json({ success: true, result });
    } catch (error: any) {
        const status = Number(error?.status) || 400;
        res.status(status).json({
            success: false,
            code: error?.code || 'PROJECT_DELETE_FAILED',
            error: error?.message || 'Could not delete project.',
        });
    }
});

// Project Milestones (AI-managed, max 3 active)
router.get('/:id/milestones', async (req: Request, res: Response) => {
    try {
        const userId = userOf(req);
        if (!userId) return res.status(401).json({ success: false, error: 'Authentication required' });
        const includeCompleted = req.query.includeCompleted === 'true';
        const milestones = await MilestoneService.listMilestones(userId, String(req.params.id), { includeCompleted });
        res.json({ success: true, milestones });
    } catch (error: any) {
        sendRouteError(res, error, 'projects.milestones');
    }
});

router.post('/:id/milestones', async (req: Request, res: Response) => {
    try {
        const userId = userOf(req);
        if (!userId) return res.status(401).json({ success: false, error: 'Authentication required' });
        const milestone = await MilestoneService.createMilestone(userId, String(req.params.id), req.body || {});
        res.status(201).json({ success: true, milestone });
    } catch (error: any) {
        sendRouteError(res, error, 'projects.milestones.create');
    }
});

router.patch('/:id/milestones/:milestoneId', async (req: Request, res: Response) => {
    try {
        const userId = userOf(req);
        if (!userId) return res.status(401).json({ success: false, error: 'Authentication required' });
        const milestone = await MilestoneService.updateMilestone(userId, String(req.params.milestoneId), req.body || {});
        res.json({ success: true, milestone });
    } catch (error: any) {
        sendRouteError(res, error, 'projects.milestones.update');
    }
});

router.delete('/:id/milestones/:milestoneId', async (req: Request, res: Response) => {
    try {
        const userId = userOf(req);
        if (!userId) return res.status(401).json({ success: false, error: 'Authentication required' });
        const result = await MilestoneService.deleteMilestone(userId, String(req.params.milestoneId));
        res.json({ success: true, ...result });
    } catch (error: any) {
        sendRouteError(res, error, 'projects.milestones.delete');
    }
});

// Project captured leads (search, date range, platform, post/reel filter)
router.get('/:id/leads', async (req: Request, res: Response) => {
    try {
        const userId = userOf(req);
        if (!userId) return res.status(401).json({ success: false, error: 'Authentication required' });
        const leads = await EngagementRuleService.getLeads(userId, {
            projectId: String(req.params.id),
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
        sendRouteError(res, error, 'projects.leads');
    }
});

export default router;


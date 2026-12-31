import { Router, Request, Response } from 'express';
import { SocialPostService, PublishDispatcher, getPublishProgress } from '@workspace/social-media';
import { resolveHttpProjectScope, sendRouteError, userOfRequest } from '../route-errors';
import { deliverableMultipart, attachFinalVideo } from './deliverable-upload';
import { requireNativeDevice } from '../../desktop/desktop-device';
import { assertRequestPlanFeature, getRequestEntitlements, incrementCycleCounter } from '../../../../middleware/plan-feature-guard';

const router = Router();

// List posts
router.get('/', async (req: Request, res: Response) => {
    try {
        const userId = userOfRequest(req);
        const { status, calendarId, isEvergreen, limit, offset } = req.query;
        const resolvedProjectId = userId
            ? await resolveHttpProjectScope(req, userId, {
                  requiredIfUserHasProjects: true,
                  allowMissing: Boolean(calendarId),
              })
            : (typeof req.query.projectId === 'string' ? req.query.projectId : undefined);
        const safeLimit = Math.min(Math.max(1, Number(limit) || 50), 100);
        const safeOffset = Math.max(0, Number(offset) || 0);
        const posts = await SocialPostService.listPosts({
            projectId: resolvedProjectId ?? undefined,
            status: status as string,
            calendarId: calendarId as string,
            isEvergreen: isEvergreen === 'true' ? true : isEvergreen === 'false' ? false : undefined,
            limit: safeLimit,
            offset: safeOffset
        });
        res.json({ success: true, posts });
    } catch (error: any) {
        sendRouteError(res, error, 'posts');
    }
});

// Get post by ID
router.get('/:id', async (req: Request, res: Response) => {
    try {
        const userId = userOfRequest(req);
        const requestedProjectId = userId ? await resolveHttpProjectScope(req, userId) : null;
        const post = await SocialPostService.getPost(String(req.params.id));
        if (requestedProjectId && post?.projectId && String(post.projectId) !== requestedProjectId) {
            return res.status(404).json({ success: false, code: 'NOT_FOUND', error: 'Post not found' });
        }
        res.json({ success: true, post });
    } catch (error: any) {
        sendRouteError(res, error, 'posts');
    }
});

// Create post
router.post('/', async (req: Request, res: Response) => {
    try {
        const user = (req as any).user;
        const body = req.body || {};
        if (body.status === 'scheduled' || Boolean(body.scheduledFor) || body.autoPublish === true) {
            await assertRequestPlanFeature(req, 'auto_post');
        }
        const ent = await getRequestEntitlements(req);
        if (ent && user?.id) {
            const mType = String(body.mediaType || (Array.isArray(body.mediaUrls) && body.mediaUrls.length > 1 ? 'carousel' : '')).toLowerCase();
            if (mType === 'carousel' && ent.maxCarouselsPerMonth != null) {
                await incrementCycleCounter(String(user.id), ent.cycleKey, ent.planId, 'carouselsCount', ent.maxCarouselsPerMonth);
            } else if ((mType === 'text' || mType === 'article' || (!mType && (!Array.isArray(body.mediaUrls) || body.mediaUrls.length === 0))) && ent.maxTextPostsPerMonth != null) {
                await incrementCycleCounter(String(user.id), ent.cycleKey, ent.planId, 'textPostsCount', ent.maxTextPostsPerMonth);
            }
        }
        const post = await SocialPostService.createPost(req.body, user?.id);
        res.status(201).json({ success: true, post });
    } catch (error: any) {
        sendRouteError(res, error, 'posts');
    }
});

// Update post
router.put('/:id', async (req: Request, res: Response) => {
    try {
        const user = (req as any).user;
        const body = req.body || {};
        if (body.status === 'scheduled' || Boolean(body.scheduledFor) || body.autoPublish === true) {
            await assertRequestPlanFeature(req, 'auto_post');
        }
        const ent = await getRequestEntitlements(req);
        if (ent && user?.id) {
            const mType = String(body.mediaType || (Array.isArray(body.mediaUrls) && body.mediaUrls.length > 1 ? 'carousel' : '')).toLowerCase();
            if (mType === 'carousel' && ent.maxCarouselsPerMonth != null) {
                await incrementCycleCounter(String(user.id), ent.cycleKey, ent.planId, 'carouselsCount', ent.maxCarouselsPerMonth);
            } else if ((mType === 'text' || mType === 'article' || (!mType && (!Array.isArray(body.mediaUrls) || body.mediaUrls.length === 0))) && ent.maxTextPostsPerMonth != null) {
                await incrementCycleCounter(String(user.id), ent.cycleKey, ent.planId, 'textPostsCount', ent.maxTextPostsPerMonth);
            }
        }
        const post = await SocialPostService.updatePost(String(req.params.id), req.body, user?.id);
        res.json({ success: true, post });
    } catch (error: any) {
        sendRouteError(res, error, 'posts');
    }
});

// Bulk delete posts (cancels scheduled posts and removes drafts/created posts cleanly)
router.post('/bulk-delete', async (req: Request, res: Response) => {
    try {
        const user = (req as any).user;
        const ids = Array.isArray(req.body?.ids) ? req.body.ids.map(String) : [];
        const result = await SocialPostService.deletePosts(ids, user?.id || userOfRequest(req));
        res.json({ success: true, ...result });
    } catch (error: any) {
        sendRouteError(res, error, 'posts');
    }
});

// Delete a single post (cancels scheduled publish if queued)
router.delete('/:id', async (req: Request, res: Response) => {
    try {
        const user = (req as any).user;
        const result = await SocialPostService.deletePost(String(req.params.id), user?.id || userOfRequest(req));
        res.json({ success: true, ...result });
    } catch (error: any) {
        sendRouteError(res, error, 'posts');
    }
});

// Submit source footage / external drive links
router.post('/:id/footage', async (req: Request, res: Response) => {
    try {
        const result = await SocialPostService.submitFootage(String(req.params.id), req.body);
        res.json(result);
    } catch (error: any) {
        sendRouteError(res, error, 'posts');
    }
});

// Attach rendered final video MP4 directly to a post (sets scheduled/draft, no review blocker)
router.post('/:id/final-video', requireNativeDevice, deliverableMultipart, attachFinalVideo);

// Get 180 Media Studio launch context
router.get('/:id/studio-launch-context', async (req: Request, res: Response) => {
    try {
        const context = await SocialPostService.buildMediaStudioLaunchContext(undefined, String(req.params.id));
        res.json({ success: true, context });
    } catch (error: any) {
        sendRouteError(res, error, 'posts');
    }
});

// Validate publishing readiness
router.get('/:id/validate-publish', async (req: Request, res: Response) => {
    try {
        const validation = await SocialPostService.validatePublishingReadiness(String(req.params.id));
        res.json({ success: true, ...validation });
    } catch (error: any) {
        sendRouteError(res, error, 'posts');
    }
});

// Assign a social account to a specific variant
router.patch('/:id/variants/:variantId/account', async (req: Request, res: Response) => {
    try {
        const user = (req as any).user;
        const { socialAccountId } = req.body || {};
        const variant = await SocialPostService.assignVariantAccount(
            String(req.params.id),
            String(req.params.variantId),
            socialAccountId ? String(socialAccountId) : null,
            user?.id
        );
        res.json({ success: true, variant });
    } catch (error: any) {
        sendRouteError(res, error, 'posts.variant.account');
    }
});

// Sync video rendered from 180 Media Studio (web or native desktop)
router.post('/sync-studio-render', async (req: Request, res: Response) => {
    try {
        // User = the caller's JWT user only: another user's piece id is a 404 and nothing is written.
        const userId = userOfRequest(req);
        if (!userId) return res.status(401).json({ success: false, error: 'Authentication required' });
        const { calendarPieceId, finalVideoUrl, thumbnailUrl } = req.body || {};
        if (!calendarPieceId || !finalVideoUrl) {
            return res.status(400).json({ success: false, error: 'calendarPieceId and finalVideoUrl are required' });
        }
        const result = await SocialPostService.syncVideoFromStudio(String(calendarPieceId), String(finalVideoUrl), thumbnailUrl ? String(thumbnailUrl) : undefined, userId);
        res.json(result);
    } catch (error: any) {
        sendRouteError(res, error, 'posts');
    }
});

/** Typed publishing errors keep their HTTP status and code (e.g. 503 PUBLISH_NOT_CONFIGURED, 409 APPROVAL_REQUIRED). */
const sendPublishError = (res: Response, error: any) => sendRouteError(res, error, 'posts.publish');

// Live publish progress (0..100%) for active foreground/background publish tracking
router.get('/:id/publish-progress', async (req: Request, res: Response) => {
    try {
        const userId = userOfRequest(req);
        if (!userId) return res.status(401).json({ success: false, error: 'Authentication required' });
        await SocialPostService.getPost(String(req.params.id));
        const progress = getPublishProgress(String(req.params.id), userId);
        res.json({ success: true, progress });
    } catch (error: any) {
        sendRouteError(res, error, 'posts.progress');
    }
});

// Publish now: every unpublished variant; per-platform status, honest partial failure, never re-posts a published variant.
router.post('/:id/publish', async (req: Request, res: Response) => {
    try {
        await assertRequestPlanFeature(req, 'auto_post');
        const user = (req as any).user;
        const modeRaw = req.body?.youtubeCarouselMode;
        const youtubeCarouselMode = modeRaw === 'short' ? 'short' : modeRaw === 'community' ? 'community' : undefined;
        const result = await PublishDispatcher.publishPost(String(req.params.id), {
            userId: user?.id,
            trigger: 'manual',
            youtubeCarouselMode,
        });
        res.json(result);
    } catch (error: any) {
        sendPublishError(res, error);
    }
});

// Retry single failed platform variant (idempotent: an already published variant is not re-sent)
router.post('/:id/retry-variant', async (req: Request, res: Response) => {
    try {
        await assertRequestPlanFeature(req, 'auto_post');
        const { platform } = req.body || {};
        if (!platform) return res.status(400).json({ success: false, error: 'platform is required' });
        const user = (req as any).user;
        const result = await PublishDispatcher.publishPost(String(req.params.id), { userId: user?.id, trigger: 'retry', platform: String(platform) });
        const v = result.variants.find((x) => x.platform === platform) || result.variants.find((x) => x.publishStatus === 'failed');
        const ok = Boolean(v && (v.publishStatus === 'published' || v.publishStatus === 'processing'));
        res.json({ ...result, success: ok, message: ok ? `Published to ${platform}.` : `Retry failed for ${platform}: ${v?.error || 'unknown error'}` });
    } catch (error: any) {
        sendPublishError(res, error);
    }
});

// Publish history: one row per platform attempt
router.get('/:id/publish-attempts', async (req: Request, res: Response) => {
    try {
        const attempts = await SocialPostService.listPublishAttempts(String(req.params.id), req.query.limit ? parseInt(req.query.limit as string) : 50);
        res.json({ success: true, attempts });
    } catch (error: any) {
        sendPublishError(res, error);
    }
});

// Repurpose post
router.post('/:id/repurpose', async (req: Request, res: Response) => {
    try {
        await assertRequestPlanFeature(req, 'trend_draft_from_idea');
        const result = await SocialPostService.repurposePost(String(req.params.id), req.body);
        res.status(201).json({ success: true, post: result });
    } catch (error: any) {
        sendRouteError(res, error, 'posts');
    }
});

// Update user-assisted publishing status for a platform variant (e.g. X or Reddit handoff/confirmation)
router.post('/:id/assisted-status', async (req: Request, res: Response) => {
    try {
        const user = (req as any).user;
        const userId = user?.id || userOfRequest(req);
        if (!userId) return res.status(401).json({ success: false, error: 'Authentication required' });
        const { platform, status, platformMeta, externalUrl } = req.body || {};
        if (!platform || !status) {
            return res.status(400).json({ success: false, error: 'platform and status are required' });
        }
        const result = await SocialPostService.updateAssistedPublishStatus(
            String(req.params.id),
            {
                platform: String(platform),
                status: String(status),
                platformMeta: platformMeta || {},
                externalUrl: externalUrl ? String(externalUrl) : undefined,
                userId: user?.id,
            },
            userId
        );
        res.json({ success: true, ...result });
    } catch (error: any) {
        sendRouteError(res, error, 'posts.assisted-status');
    }
});

export default router;

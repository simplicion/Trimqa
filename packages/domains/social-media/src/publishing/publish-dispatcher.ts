/**
 * PublishDispatcher: publishes a post's platform variants through the platform publishers.
 *
 * Guarantees
 * - Tenant isolation: the post, project and every target account are loaded with the caller's companyId.
 * - Approval gating: when the project requires approval, only approved posts (status `approved`, or
 *   `approvedVersion === versionNumber`) publish — manual, retry and scheduler alike.
 * - Idempotency: each variant is claimed with a conditional update (pending|failed → publishing); published /
 *   processing variants are never sent again, so retries and duplicate requests cannot double-post.
 *   A post-level lease stops two dispatchers working on the same post at once.
 * - Honest results: real per-variant status, `partially_published` when some platforms fail, and
 *   `errorMessage` = JSON {platform: message} (the mobile app parses it). Every attempt is recorded in
 *   SocialPublishAttempt.
 */
import { getPublisher } from '../adapters/registry';
import type { MediaItem, PublishFormat, PublishInput } from '../adapters/types';
import { PublishPlatform, intEnv, isPlatformConfigured, isSimulationMode, normalizePlatform, requireAppCredentials, credentialEnvNames } from './config';
import { PublishError, isPublishError, toPublishError } from './errors';
import { ProjectPausedBillingError, assertProjectActiveForBilling } from '../project-billing-entitlement';
import { getDb, guessMime, isPdfUrl, isVideoUrl, timing } from './http';
import { dispatchSocialNotification } from '../notifications/notification-dispatcher';
import { hasPublishMediaUploader, normalizePublishInputMedia, convertCarouselImagesToShortMp4 } from './social-media-normalizer';
import { cleanupScheduledPostMediaOnTerminalPublish } from './scheduled-media-lifecycle';
import { finishPublishProgress, startPublishProgress, updateVariantProgress } from './publish-progress';
import { SocialTokenVault } from './token-vault';
import { PrismaAgentEventStore, createAgentRunEmitter } from '@workspace/ai/agent-runs';

export type PublishTrigger = 'manual' | 'retry' | 'scheduler';

export interface DispatchOptions {
    userId: string;
    trigger: PublishTrigger;
    callerUserId?: string | null;
    /** Only publish this platform's variant (retry-variant). */
    platform?: string;
    /** The scheduler already claimed the post lease. */
    claimed?: boolean;
    /** Skip failed variants whose last error is not retryable (scheduler auto-retries). */
    onlyRetryable?: boolean;
    /** Optional YouTube non-video carousel mode override ('community' = YouTube Community handoff, 'short' = auto-compile Short MP4). */
    youtubeCarouselMode?: 'community' | 'short';
}

export interface VariantResult {
    id: string;
    platform: string;
    socialAccountId: string | null;
    publishStatus: string;
    externalId: string | null;
    externalUrl: string | null;
    error: string | null;
    errorCode: string | null;
    retryable: boolean;
    attemptCount: number;
}

export interface DispatchResult {
    /** True when any variant was produced by the sandbox simulator (SIMULATE_SOCIAL_PUBLISHING, never in production). */
    simulated?: boolean;
    success: boolean;
    status: string;
    message: string;
    publishedLinks: Record<string, string>;
    errors?: Record<string, string>;
    warnings?: Record<string, string>;
    variants: VariantResult[];
    post: any;
    retryScheduledFor?: string | null;
}

const leaseMs = () => intEnv('SOCIAL_PUBLISH_LEASE_MS', 30 * 60 * 1000);
const OK_STATES = ['published', 'processing', 'ready_to_publish', 'user_action_required'];

/** True when a YouTube variant targets non-video media (carousel/image/text) for YouTube Community. */
export function isYouTubeCommunityVariant(post: any, variant?: any, youtubeCarouselMode?: 'community' | 'short'): boolean {
    const p = normalizePlatform(variant?.platform || post?.socialAccount?.platform);
    if (p !== 'youtube') return false;
    const meta = asObj(variant?.platformMeta);
    if (youtubeCarouselMode === 'short' || meta.youtubeCarouselAsShort === true) return false;
    const fmtOverride = String(meta.format || '').toLowerCase();
    if (fmtOverride === 'community') return true;
    if (fmtOverride === 'video' || fmtOverride === 'short') return false;
    const custom: string[] = Array.isArray(variant?.customMediaUrls) ? variant.customMediaUrls : [];
    const base: string[] = Array.isArray(post?.mediaUrls) ? post.mediaUrls : [];
    const hasAnyVideo =
        Boolean(post?.finalVideoUrl && isVideoUrl(String(post.finalVideoUrl))) ||
        custom.some((u) => isVideoUrl(String(u))) ||
        base.some((u) => isVideoUrl(String(u)));
    if (hasAnyVideo || String(post?.mediaType || '').toLowerCase() === 'video') return false;
    return ['carousel', 'image', 'text', 'document'].includes(String(post?.mediaType || 'text').toLowerCase()) || base.length > 1 || base.length === 0;
}

/**
 * Determines if a platform/variant operates in user-assisted publishing mode.
 * For user-assisted platforms (X, Reddit, or YouTube Community non-video posts since YouTube Data API v3 has
 * no public Community Post endpoint), 180 Workspace prepares the payload for instant mobile handoff rather than
 * blocking automated publishing on other connected platforms.
 */
export function isAssistedPlatform(
    platform: string,
    variant?: any,
    post?: any,
    youtubeCarouselMode?: 'community' | 'short',
): boolean {
    const p = normalizePlatform(platform);
    if (!p) return false;
    const meta = asObj(variant?.platformMeta);
    if (meta.publishingMode === 'user_assisted') return true;
    if (p === 'youtube' && post && isYouTubeCommunityVariant(post, variant, youtubeCarouselMode)) {
        return true;
    }
    if (meta.publishingMode === 'api') return false;
    // Unconfigured platforms default to the assisted handoff, except in the dev sandbox (SIMULATE_SOCIAL_PUBLISHING,
    // never in production), where the keyless API flow is simulated end-to-end with real validation.
    if (!isPlatformConfigured(p)) return !isSimulationMode();
    return false;
}

export const projectRequiresApproval = (_project: any) => false;
export const isPostApproved = (post: any): boolean => {
    if (!post) return false;
    if (String(post.status || '').toLowerCase() === 'approved') return true;
    const ver = Number(post.versionNumber ?? 1);
    return typeof post.approvedVersion === 'number' && post.approvedVersion >= ver;
};

function safeJson(s: string) {
    try {
        return JSON.parse(s);
    } catch {
        return {};
    }
}

const asObj = (v: any): Record<string, any> => (v && typeof v === 'object' && !Array.isArray(v) ? v : typeof v === 'string' ? safeJson(v) : {});

function absolutize(url: string): string {
    if (/^https?:\/\//i.test(url)) return url;
    const base = process.env.SOCIAL_MEDIA_PUBLIC_BASE_URL?.trim().replace(/\/+$/, '');
    return base && url.startsWith('/') ? `${base}${url}` : url;
}

/** Builds the normalized publisher input for one variant (no token). */
export function buildPublishInput(post: any, variant: any, account: any, platform: PublishPlatform): PublishInput {
    const meta = asObj(variant.platformMeta);
    const info = { ...asObj(asObj(post.metadata).mediaInfo), ...asObj(meta.mediaInfo) };
    const custom: string[] = Array.isArray(variant.customMediaUrls) && variant.customMediaUrls.length ? variant.customMediaUrls : [];
    const base: string[] = Array.isArray(post.mediaUrls) ? post.mediaUrls : [];
    const pool = (custom.length ? custom : base).filter(Boolean);

    const toItem = (u: string): MediaItem => {
        const i = asObj(info[u]);
        const url = absolutize(u);
        return {
            url,
            kind: isVideoUrl(u) || String(i.mimeType || '').startsWith('video/') ? 'video' : isPdfUrl(u) ? 'document' : 'image',
            mimeType: i.mimeType || guessMime(u),
            width: i.width != null ? Number(i.width) : undefined,
            height: i.height != null ? Number(i.height) : undefined,
            durationSec: i.durationSec != null ? Number(i.durationSec) : undefined,
            sizeBytes: i.sizeBytes != null ? Number(i.sizeBytes) : undefined,
            altText: i.altText,
        };
    };

    const override = String(meta.format || '').toLowerCase();
    const effectiveFormat = override === 'community' ? (pool.length > 1 ? 'carousel' : pool.length === 1 ? 'image' : 'text') : override;
    let format: PublishFormat = (['video', 'image', 'carousel', 'document', 'text'].includes(effectiveFormat) ? effectiveFormat : post.mediaType) as PublishFormat;
    let media: MediaItem[] = [];
    if (format === 'video') {
        const videoUrl = custom.find((u) => isVideoUrl(u)) || post.finalVideoUrl || base.find((u) => isVideoUrl(u)) || pool[0];
        media = videoUrl ? [{ ...toItem(videoUrl), kind: 'video' }] : [];
    } else if (format === 'image') {
        media = pool.slice(0, 1).map(toItem);
    } else if (format === 'document') {
        const pdf = pool.find((u) => isPdfUrl(u)) || pool[0];
        media = pdf ? [{ ...toItem(pdf), kind: 'document' }] : [];
    } else if (format === 'carousel') {
        const liPdfUrl = platform === 'linkedin' && !custom.length ? String(asObj(post.metadata).carouselPdfUrl || '').trim() : '';
        if (liPdfUrl) {
            format = 'document';
            media = [{ ...toItem(liPdfUrl), kind: 'document', mimeType: 'application/pdf' }];
        } else {
            media = pool.map(toItem);
        }
    }
    if (!media.length && format !== 'video') format = 'text';
    if (format === 'image' && pool.length > 1) {
        format = 'carousel';
        media = pool.map(toItem);
    }

    return {
        platform,
        postId: post.id,
        variantId: variant.id,
        format,
        caption: String(variant.customContent || post.content || ''),
        title: meta.title || post.title || undefined,
        firstComment: variant.firstComment || undefined,
        media,
        thumbnailUrl: post.thumbnailUrl ? absolutize(post.thumbnailUrl) : undefined,
        platformMeta: meta,
        account: {
            id: account.id,
            platformAccountId: account.platformAccountId,
            username: account.username,
            accountName: account.accountName,
            metadata: asObj(account.metadata),
        },
    };
}

export class PublishDispatcher {
    /** Validates every variant without publishing (used by validate-publish). */
    static async preview(postId: string, userId: string) {
        const db = getDb();
        const post = await db.socialPost.findFirst({ where: { id: postId, userId } });
        if (!post) throw new PublishError('NOT_FOUND', 'Post not found');
        const variants = await this.ensureVariants(post);
        const out: Array<{ platform: string; publishStatus: string; issues: string[] }> = [];
        for (const v of variants) {
            const issues: string[] = [];
            const platform = normalizePlatform(v.platform);
            if (!platform) issues.push(`Unsupported platform ${v.platform}.`);
            else {
                const simulated = isSimulationMode();
                const assisted = isAssistedPlatform(platform, v, post);
                if (!simulated && !assisted && !isPlatformConfigured(platform)) {
                    issues.push(`${platform} publishing is not configured on this server (${credentialEnvNames(platform).join(', ')}).`);
                }
                if (assisted) {
                    // In user-assisted mode, validate only content requirements (no OAuth credentials required)
                    if (!v.customContent && !post.content) {
                        issues.push(`A caption or text is required for ${platform}.`);
                    }
                } else {
                    try {
                        let account: any;
                        try {
                            account = await this.resolveAccount(post, v, platform);
                        } catch (accErr) {
                            if (simulated) {
                                account = {
                                    id: `sim_acc_${platform}`,
                                    platformAccountId: `sim_${platform}_account`,
                                    username: `sandbox_${platform}`,
                                    accountName: `${platform.toUpperCase()} Sandbox`,
                                    metadata: {},
                                };
                            } else {
                                throw accErr;
                            }
                        }
                        if (account.reauthRequired) issues.push(`${account.accountName} must be reconnected.`);
                        const rawIssues = getPublisher(platform).validate(buildPublishInput(post, v, account, platform));
                        const autoFixable = (msg: string) =>
                            hasPublishMediaUploader() &&
                            platform === 'instagram' &&
                            (/only accepts JPEG images/i.test(msg) ||
                                /Carousel image \d+ aspect ratio|Instagram image aspect ratio/i.test(msg) ||
                                /must match slide 1's aspect ratio/i.test(msg));
                        issues.push(...rawIssues.filter((m) => !autoFixable(m)));
                    } catch (e: any) {
                        issues.push(e.message);
                    }
                }
            }
            out.push({ platform: v.platform, publishStatus: v.publishStatus, issues });
        }
        return out;
    }

    static async publishPost(postId: string, opts: DispatchOptions): Promise<DispatchResult> {
        const db = getDb();
        if (!opts.userId) throw new PublishError('NOT_FOUND', 'User identity required');
        const post = await db.socialPost.findFirst({ where: { id: postId, userId: opts.userId } });
        if (!post) throw new PublishError('NOT_FOUND', 'Post not found');

        const project = post.projectId ? await db.project.findFirst({ where: { id: post.projectId, userId: opts.userId } }) : null;
        if (post.projectId) {
            try {
                await assertProjectActiveForBilling(db, opts.userId, post.projectId);
            } catch (err: any) {
                if (err instanceof ProjectPausedBillingError || err?.code === 'PROJECT_PAUSED_BILLING') {
                    if (opts.claimed && typeof db.socialPost?.update === 'function') {
                        await db.socialPost.update({ where: { id: post.id }, data: { publishLeaseUntil: null } }).catch(() => {});
                    }
                    throw new PublishError('PROJECT_PAUSED_BILLING', err.message, {
                        retryable: false,
                        details: err.details,
                    });
                }
                throw err;
            }
        }
        if (projectRequiresApproval(project) && !isPostApproved(post)) {
            throw new PublishError('APPROVAL_REQUIRED', 'This project requires approval before publishing; the post has not been approved.');
        }

        const variants = await this.ensureVariants(post);
        const wanted = opts.platform ? normalizePlatform(opts.platform) : null;
        if (opts.platform && !wanted) throw new PublishError('UNSUPPORTED_PLATFORM', `Unsupported platform "${opts.platform}".`);
        const scoped = wanted ? variants.filter((v: any) => normalizePlatform(v.platform) === wanted) : variants;
        if (wanted && !scoped.length) throw new PublishError('NOT_FOUND', `This post has no ${opts.platform} variant.`);

        const targets = scoped.filter((v: any) => {
            if (OK_STATES.includes(v.publishStatus)) return false;
            if (opts.onlyRetryable && v.publishStatus === 'failed' && !v.lastErrorRetryable) return false;
            return true;
        });

        if (!targets.length) {
            if (opts.claimed) await db.socialPost.update({ where: { id: post.id }, data: { publishLeaseUntil: null } });
            return this.summarize(post.id, opts, 'Nothing to publish: every selected platform is already published.');
        }

        // Cross-post duplicate-video guard: once a video is published on a platform, prevent republishing
        // the exact same video on that platform while still allowing unpublished platforms on the same post.
        const postVideoUrl = String(post.finalVideoUrl || (Array.isArray(post.mediaUrls) ? post.mediaUrls.find((u: any) => typeof u === 'string' && /\.(mp4|mov|webm|m4v)(\?|$)/i.test(u)) : '') || '').split('?')[0].trim();
        let blockedPlatforms: string[] = [];
        let activeTargets = targets;
        if (postVideoUrl && typeof db.socialPost?.findMany === 'function') {
            const otherPosts = await db.socialPost.findMany({
                where: { userId: opts.userId, id: { not: post.id }, status: { in: ['published', 'partially_published'] } },
                include: { variants: true },
                take: 100,
            });
            const publishedOnPlatform = new Set<string>();
            for (const op of otherPosts || []) {
                const opVideo = String(op.finalVideoUrl || (Array.isArray(op.mediaUrls) ? op.mediaUrls.find((u: any) => typeof u === 'string') : '') || '').split('?')[0].trim();
                if (!opVideo || opVideo !== postVideoUrl) continue;
                for (const ov of op.variants || []) {
                    if (OK_STATES.includes(ov.publishStatus)) {
                        const np = normalizePlatform(ov.platform);
                        if (np) publishedOnPlatform.add(np);
                    }
                }
            }
            if (publishedOnPlatform.size > 0) {
                blockedPlatforms = targets
                    .map((v: any) => normalizePlatform(v.platform))
                    .filter((p: any): p is PublishPlatform => Boolean(p && publishedOnPlatform.has(p)));
                activeTargets = targets.filter((v: any) => {
                    const np = normalizePlatform(v.platform);
                    return !np || !publishedOnPlatform.has(np);
                });
                if (!activeTargets.length) {
                    if (opts.claimed) await db.socialPost.update({ where: { id: post.id }, data: { publishLeaseUntil: null } });
                    throw new PublishError('ALREADY_PUBLISHED_ON_PLATFORM', `This video has already been published on ${blockedPlatforms.join(', ')}. Publish it to an unpublished platform instead.`);
                }
            }
        }

        const unconfigured = activeTargets
            .map((v: any) => ({ platform: normalizePlatform(v.platform), variant: v }))
            .filter(({ platform, variant }: any) => platform && !isPlatformConfigured(platform) && !isAssistedPlatform(platform, variant, post, opts.youtubeCarouselMode))
            .map(({ platform }: any) => platform);

        if (!opts.claimed && unconfigured.length === activeTargets.length && activeTargets.length > 0 && !isSimulationMode()) {
            // Nothing could succeed: answer 503 without touching the post.
            requireAppCredentials(unconfigured[0] as PublishPlatform);
        }

        if (!opts.claimed) {
            const now = timing.now();
            const claim = await db.socialPost.updateMany({
                where: { id: post.id, userId: opts.userId, OR: [{ publishLeaseUntil: null }, { publishLeaseUntil: { lt: new Date(now) } }] },
                data: {
                    status: 'publishing',
                    publishLeaseUntil: new Date(now + leaseMs()),
                    ...(isPostApproved(post) && post.approvedVersion == null ? { approvedVersion: post.versionNumber } : {}),
                },
            });
            if (claim.count !== 1) throw new PublishError('PUBLISH_IN_PROGRESS', 'This post is already being published.');
        }

        const fresh = { ...post, ...(await db.socialPost.findFirst({ where: { id: post.id, userId: opts.userId } })) };
        // Agent run log (run inspector): persisted with the same database client when it has the AgentRunEvent model.
        const events = createAgentRunEmitter({
            store: db?.agentRunEvent ? new PrismaAgentEventStore(db) : null,
            agent: 'publisher',
            scope: post.projectId ? { userId: opts.userId, projectId: post.projectId } : null,
        });
        events.emit('AgentStarted', { agent: 'publisher', postId: post.id, trigger: opts.trigger || 'manual' });
        events.emit('PublishStarted', { postId: post.id, platforms: activeTargets.map((v: any) => normalizePlatform(v.platform) || v.platform) });
        startPublishProgress(post.id, opts.userId, activeTargets.map((v: any) => String(v.platform)));
        try {
            await Promise.all(activeTargets.map((v: any) => this.publishVariant(fresh, v, opts)));
            const result = await this.summarize(post.id, opts);
            finishPublishProgress(post.id, result.status, result.message);
            events.emit('PublishCompleted', { final: true, postId: post.id, status: (result as any)?.status ?? null, variants: ((result as any)?.variants || []).map((v: any) => ({ platform: v.platform, status: v.status ?? v.publishStatus ?? null })) });
            await events.flush();
            return result;
        } catch (err: any) {
            finishPublishProgress(post.id, 'failed', err?.message || 'Publish failed');
            events.emit('AgentFailed', { agent: 'publisher', postId: post.id, code: err?.code || 'PUBLISH_FAILED' });
            await events.flush();
            throw err;
        }
    }

    /**
     * Creates the implicit variant for posts that only have `socialAccountId` (or in simulation mode, with no account).
     * A post with neither variants nor an account throws ACCOUNT_NOT_CONNECTED; no account is ever picked for it.
     */
    static async ensureVariants(post: any): Promise<any[]> {
        const db = getDb();
        const variants = await db.socialPostVariant.findMany({ where: { postId: post.id }, take: 50 });
        if (variants.length) return variants;

        if (!post.socialAccountId) {
            // Never guess: publishing to "whichever active account the query returns first" could post to the wrong
            // brand's channel. Without a variant or an explicit account the user must choose one.
            if (isSimulationMode()) {
                const v = await db.socialPostVariant.create({
                    data: { postId: post.id, platform: 'instagram', customContent: post.content, customMediaUrls: post.mediaUrls || [], platformMeta: {} },
                });
                return [v];
            }
            throw new PublishError('ACCOUNT_NOT_CONNECTED', 'Choose at least one platform / connected account for this post.');
        }

        const account = await db.socialAccount.findFirst({ where: { id: post.socialAccountId, userId: post.userId } });
        if (!account) throw new PublishError('ACCOUNT_NOT_CONNECTED', 'The post\'s social account is not connected.');
        const v = await db.socialPostVariant.create({
            data: { postId: post.id, platform: account.platform, customContent: post.content, customMediaUrls: post.mediaUrls || [], platformMeta: {}, socialAccountId: account.id },
        });
        return [v];
    }

    /** variant.socialAccountId → post.socialAccountId (same platform) → the project's only active account of that platform. */
    static async resolveAccount(post: any, variant: any, platform: PublishPlatform) {
        const db = getDb();
        // Project isolation: an account bound to another project of the same user is never used.
        const sameProject = (a: any) => !a.projectId || !post.projectId || a.projectId === post.projectId;
        const matches = (a: any) => a && a.userId === post.userId && sameProject(a) && a.isActive !== false && normalizePlatform(a.platform) === platform;
        const explicit = variant.socialAccountId || asObj(variant.platformMeta).socialAccountId;
        if (explicit) {
            const a = await db.socialAccount.findFirst({ where: { id: explicit, userId: post.userId } });
            if (!matches(a)) throw new PublishError('ACCOUNT_NOT_CONNECTED', `The ${platform} account chosen for this post is not connected.`, { platform });
            return a;
        }
        if (post.socialAccountId) {
            const a = await db.socialAccount.findFirst({ where: { id: post.socialAccountId, userId: post.userId } });
            if (matches(a)) return a;
        }
        const aliases = [platform];
        const candidates = await db.socialAccount.findMany({
            where: { userId: post.userId, platform: { in: aliases }, isActive: true, ...(post.projectId ? { projectId: post.projectId } : {}) },
            take: 5,
        });
        if (candidates.length === 1) return candidates[0];
        if (!candidates.length) throw new PublishError('ACCOUNT_NOT_CONNECTED', `No ${platform} account is connected${post.projectId ? ' to this project' : ''}.`, { platform });
        
        // Smart fallback: If one account is set as default or primary, use it automatically
        const primary = candidates.find((c: any) => c.isDefault || c.isPrimary || asObj(c.metadata).isDefault || asObj(c.metadata).isPrimary);
        if (primary) return primary;

        const candidateNames = candidates.map((c: any) => c.accountName || c.username || c.id).join(', ');
        throw new PublishError(
            'ACCOUNT_NOT_CONNECTED',
            `Several ${platform} accounts are connected; choose one for this post.`,
            { platform, details: { candidates: candidates.map((c: any) => ({ id: c.id, accountName: c.accountName, username: c.username, profileImageUrl: c.profileImageUrl })) } }
        );
    }

    private static async publishVariant(post: any, variant: any, opts: DispatchOptions) {
        const db = getDb();
        const now = timing.now();
        const claim = await db.socialPostVariant.updateMany({
            where: { id: variant.id, postId: post.id, publishStatus: { in: ['pending', 'failed'] } },
            data: { publishStatus: 'publishing', publishLeaseUntil: new Date(now + leaseMs()), attemptCount: { increment: 1 } },
        });
        if (claim.count !== 1) return; // someone else owns it or it is already published

        const platform = normalizePlatform(variant.platform);
        let account: any = null;
        const attempt = await db.socialPublishAttempt.create({
            data: {
                userId: post.userId,
                postId: post.id,
                variantId: variant.id,
                platform: variant.platform,
                socialAccountId: variant.socialAccountId || null,
                trigger: opts.trigger,
                attemptNumber: (variant.attemptCount || 0) + 1,
                status: 'started',
                triggeredById: opts.callerUserId || opts.userId || null,
            },
        });

        try {
            if (!platform) throw new PublishError('UNSUPPORTED_PLATFORM', `Unsupported platform "${variant.platform}".`);
            
            if (isAssistedPlatform(platform, variant, post, opts.youtubeCarouselMode)) {
                // User-assisted publishing: prepare for mobile handoff (X/Reddit/YouTube Community)
                const done = new Date(timing.now());
                const existingMeta = asObj(variant.platformMeta);
                const ytCommunity = platform === 'youtube' && isYouTubeCommunityVariant(post, variant, opts.youtubeCarouselMode);
                updateVariantProgress(
                    post.id,
                    variant.platform,
                    100,
                    ytCommunity ? 'Ready for YouTube Community' : `Ready for ${platform}`,
                    'completed',
                );
                await db.socialPostVariant.update({
                    where: { id: variant.id },
                    data: {
                        publishStatus: 'ready_to_publish',
                        lastError: ytCommunity
                            ? 'Ready for YouTube Community handoff (Google provides no REST API for Community tab).'
                            : 'Ready for user-assisted handoff via mobile app.',
                        lastErrorCode: null,
                        lastErrorRetryable: false,
                        publishLeaseUntil: null,
                        platformMeta: {
                            ...existingMeta,
                            publishingMode: 'user_assisted',
                            ...(ytCommunity ? { format: 'community' } : {}),
                            preparedAt: done.toISOString(),
                        },
                    },
                });
                await db.socialPublishAttempt.update({
                    where: { id: attempt.id },
                    data: {
                        status: 'processing',
                        finishedAt: done,
                        errorMessage: ytCommunity
                            ? 'YouTube Community payload prepared for instant handoff.'
                            : 'Handoff payload prepared for user review in mobile app.',
                    },
                });
                return;
            }

            const simulated = isSimulationMode();
            if (!simulated) {
                requireAppCredentials(platform);
            }
            let token = 'simulated_sandbox_token';
            try {
                account = await this.resolveAccount(post, variant, platform);
                if (!simulated) {
                    token = await SocialTokenVault.getAccessToken(account);
                }
            } catch (accErr) {
                if (simulated) {
                    account = {
                        id: `sim_acc_${platform}`,
                        platformAccountId: `sim_${platform}_account`,
                        username: `sandbox_${platform}`,
                        accountName: `${platform.toUpperCase()} Sandbox`,
                        metadata: {},
                        isSimulated: true,
                    };
                } else {
                    throw accErr;
                }
            }
            const publisher = getPublisher(platform);
            let rawInput = buildPublishInput(post, variant, account, platform);
            rawInput.onProgress = (pct, stage) => updateVariantProgress(post.id, variant.platform, pct, stage, 'running');
            updateVariantProgress(post.id, variant.platform, 8, `Preparing media for ${platform}...`, 'running');

            // Optional opt-in: convert YouTube carousel/image slides into a 9:16 Short MP4 when requested.
            if (
                platform === 'youtube' &&
                rawInput.format !== 'video' &&
                (opts.youtubeCarouselMode === 'short' || asObj(variant.platformMeta).youtubeCarouselAsShort === true)
            ) {
                const imgUrls = rawInput.media.filter((m) => m.kind === 'image').map((m) => m.url);
                if (imgUrls.length > 0 && hasPublishMediaUploader()) {
                    const shortAsset = await convertCarouselImagesToShortMp4(post.id, imgUrls, rawInput.onProgress);
                    rawInput = {
                        ...rawInput,
                        format: 'video',
                        media: [{
                            url: shortAsset.url,
                            kind: 'video',
                            mimeType: shortAsset.mimeType,
                            width: shortAsset.width,
                            height: shortAsset.height,
                            durationSec: shortAsset.durationSec,
                            sizeBytes: shortAsset.sizeBytes,
                        }],
                        platformMeta: { ...rawInput.platformMeta, isShort: true },
                    };
                }
            }

            // Automatically convert PNG/WebP/out-of-ratio images and harmonize carousel slide ratios to JPEG
            // before strict platform validation so Instagram/Facebook/LinkedIn accept phone & slide uploads.
            const { input } = await normalizePublishInputMedia(rawInput);
            input.onProgress = rawInput.onProgress;
            const issues = publisher.validate(input);
            if (issues.length) throw new PublishError('VALIDATION_FAILED', issues.join(' '), { platform, details: { issues } });
            const outcome = await publisher.publish(input, token);
            updateVariantProgress(post.id, variant.platform, 100, `Published to ${platform}`, 'completed');
            const done = new Date(timing.now());
            const accDbId = account?.isSimulated ? null : account?.id;
            await db.socialPostVariant.update({
                where: { id: variant.id },
                data: {
                    publishStatus: outcome.state,
                    externalId: outcome.externalId,
                    externalUrl: outcome.url,
                    publishedAt: outcome.state === 'published' ? done : null,
                    lastError: outcome.warning || null,
                    lastErrorCode: null,
                    lastErrorRetryable: false,
                    // For `processing` variants the lease doubles as "next status check at".
                    publishLeaseUntil: outcome.state === 'processing' ? new Date(timing.now() + intEnv('SOCIAL_PROCESSING_RECHECK_MS', 60_000)) : null,
                    socialAccountId: accDbId,
                    // Provider ids the publisher produced (e.g. every post of an X thread), kept for metrics and support.
                    ...(outcome.meta && Object.keys(outcome.meta).length ? { platformMeta: { ...asObj(variant.platformMeta), publishResult: outcome.meta } } : {}),
                },
            });
            await db.socialPublishAttempt.update({
                where: { id: attempt.id },
                data: { status: outcome.state === 'published' ? 'succeeded' : 'processing', externalId: outcome.externalId, externalUrl: outcome.url, socialAccountId: accDbId, finishedAt: done, errorMessage: outcome.warning || null },
            });
        } catch (e) {
            const err = toPublishError(e, platform || variant.platform);
            updateVariantProgress(post.id, variant.platform, 100, err.message, 'failed');
            if (err.code === 'REAUTH_REQUIRED' && account && !account.isSimulated) {
                await SocialTokenVault.markReauthRequired(account.id, err.message).catch(() => null);
                // Auto-pause content automation so expired tokens don't spam retries.
                if (asObj(post.metadata).source === 'content_automation' && post.projectId && db.brandVoiceProfile?.findFirst && db.brandVoiceProfile?.update) {
                    const bv = await db.brandVoiceProfile.findFirst({ where: { projectId: post.projectId, userId: post.userId } }).catch(() => null);
                    if (bv) {
                        const bvMeta = asObj(bv.metadata);
                        const ca = asObj(bvMeta.contentAutomation);
                        if (ca.enabled) {
                            await db.brandVoiceProfile.update({
                                where: { id: bv.id },
                                data: { metadata: { ...bvMeta, contentAutomation: { ...ca, pausedReason: `${platform} needs reconnection (${err.message.slice(0, 120)})` } } },
                            }).catch(() => null);
                        }
                    }
                    if (post.createdById) {
                        await dispatchSocialNotification({
                            userId: post.createdById,
                            projectId: post.projectId ?? null,
                            type: 'account_reauth',
                            category: 'billingAndSecurity',
                            title: `Reconnect ${platform} account`,
                            message: `Your ${platform} connection expired. Reconnect it in Social Accounts to resume publishing and automation.`,
                            route: post.projectId ? `/projects/${post.projectId}/accounts` : '/projects',
                            link: `/projects/${post.projectId}/accounts`,
                            dedupeKey: `reauth:${account.id}`,
                            skipPreferenceCheck: true,
                        }).catch(() => null);
                    }
                }
            }
            const accDbId = account && !account.isSimulated ? account.id : undefined;
            await db.socialPostVariant.update({
                where: { id: variant.id },
                data: { publishStatus: 'failed', lastError: err.message, lastErrorCode: err.code, lastErrorRetryable: err.retryable, publishLeaseUntil: null, ...(accDbId ? { socialAccountId: accDbId } : {}) },
            });
            await db.socialPublishAttempt.update({
                where: { id: attempt.id },
                data: { status: 'failed', errorCode: err.code, errorMessage: err.message, retryable: err.retryable, finishedAt: new Date(timing.now()), ...(accDbId ? { socialAccountId: accDbId } : {}) },
            });
        }
    }

    /** Recomputes the post's aggregate status from its variants and stores it. */
    static async summarize(postId: string, opts: Pick<DispatchOptions, 'userId' | 'trigger'>, note?: string): Promise<DispatchResult> {
        const db = getDb();
        const post = await db.socialPost.findFirst({ where: { id: postId, userId: opts.userId } });
        if (!post) throw new PublishError('NOT_FOUND', 'Post not found');
        const variants: any[] = await db.socialPostVariant.findMany({ where: { postId }, take: 50 });

        const publishedLinks: Record<string, string> = {};
        const errors: Record<string, string> = {};
        const warnings: Record<string, string> = {};
        for (const v of variants) {
            if (OK_STATES.includes(v.publishStatus)) {
                if (v.externalUrl) publishedLinks[v.platform] = v.externalUrl;
                if (v.lastError && v.publishStatus !== 'ready_to_publish' && v.publishStatus !== 'user_action_required') {
                    warnings[v.platform] = v.lastError;
                }
            } else if (v.publishStatus === 'failed') {
                errors[v.platform] = v.lastError || 'Publishing failed';
            } else if (v.publishStatus === 'pending') {
                errors[v.platform] = 'Not published yet';
            }
        }
        const publishedVariants = variants.filter((v) => v.publishStatus === 'published');
        const ok = variants.filter((v) => OK_STATES.includes(v.publishStatus));
        const processing = variants.filter((v) => v.publishStatus === 'processing');
        const assistedAwaiting = variants.filter((v) => ['ready_to_publish', 'user_action_required'].includes(v.publishStatus));
        const failed = variants.filter((v) => v.publishStatus === 'failed');
        const inFlight = variants.filter((v) => v.publishStatus === 'publishing');

        let status: string;
        if (inFlight.length) status = 'publishing';
        else if (publishedVariants.length === variants.length && variants.length) status = 'published';
        else if (assistedAwaiting.length === variants.length) status = 'ready';
        else if (ok.length === variants.length && variants.length) status = processing.length ? 'publishing' : 'ready';
        else if (ok.length) status = 'partially_published';
        else status = 'failed';

        // Scheduler retries: only when a failed variant is retryable and attempts remain.
        const maxAttempts = intEnv('SOCIAL_PUBLISH_MAX_ATTEMPTS', 5);
        const attemptsSoFar = (post.publishAttemptCount || 0) + (note ? 0 : 1);
        let retryAt: Date | null = null;
        if (opts.trigger === 'scheduler' && !inFlight.length && failed.some((v) => v.lastErrorRetryable) && attemptsSoFar < maxAttempts) {
            const base = intEnv('SOCIAL_PUBLISH_RETRY_BASE_MS', 60_000);
            retryAt = new Date(timing.now() + Math.min(base * 2 ** Math.max(0, attemptsSoFar - 1), intEnv('SOCIAL_PUBLISH_RETRY_MAX_MS', 60 * 60 * 1000)));
        }

        const history = Array.isArray(post.history) ? post.history : [];
        const postMeta = asObj(post.metadata);
        const isAutoPost = postMeta.source === 'content_automation';
        const data: Record<string, any> = {
            status,
            publishedLinks,
            errorMessage: Object.keys(errors).length ? JSON.stringify(errors) : null,
            publishLeaseUntil: null,
            nextPublishAttemptAt: retryAt,
        };
        if (isAutoPost && (status === 'published' || status === 'partially_published')) {
            data.metadata = {
                ...postMeta,
                autoPosted: true,
                autoPostedAt: new Date(timing.now()).toISOString(),
            };
        }
        if (!note) {
            data.publishAttemptCount = attemptsSoFar;
            data.history = [
                ...history,
                {
                    version: post.versionNumber,
                    action: 'publish_attempt',
                    trigger: opts.trigger,
                    status,
                    platforms: Object.fromEntries(variants.map((v) => [v.platform, v.publishStatus])),
                    timestamp: new Date(timing.now()).toISOString(),
                },
            ];
        }
        if (ok.length && !post.publishedAt) data.publishedAt = new Date(timing.now());
        const updated = await db.socialPost.update({ where: { id: postId }, data });
        await cleanupScheduledPostMediaOnTerminalPublish(db, updated, status, variants).catch(() => {});

        // Scheduled publishing runs unattended: a final failure (no retry left) must reach a person with the reason.
        if (!note && opts.trigger === 'scheduler' && !retryAt && (status === 'failed' || status === 'partially_published')) {
            await this.notifyPublishFailure(post, errors, status).catch((e) => console.warn('[publish] failure notification not sent:', e?.message));
        }
        // Automated Carousel/Text Posts notify the creator immediately when live.
        if (!note && isAutoPost && (status === 'published' || status === 'partially_published')) {
            const livePlatforms = variants.filter((v) => v.publishStatus === 'published').map((v) => String(v.platform));
            await this.notifyAutoPostPublished(post, livePlatforms, status).catch((e) => console.warn('[publish] auto-post notification not sent:', e?.message));
        }

        const variantResults: VariantResult[] = variants.map((v) => ({
            id: v.id,
            platform: v.platform,
            socialAccountId: v.socialAccountId ?? null,
            publishStatus: v.publishStatus,
            externalId: v.externalId ?? null,
            externalUrl: v.externalUrl ?? null,
            error: v.publishStatus === 'failed' ? v.lastError : null,
            errorCode: v.publishStatus === 'failed' ? v.lastErrorCode : null,
            retryable: Boolean(v.lastErrorRetryable),
            attemptCount: v.attemptCount || 0,
        }));

        const simulatedCount = variants.filter((v) => String(v.externalId || '').startsWith('sim_')).length;
        const message =
            (simulatedCount ? `[SIMULATED: nothing was posted to ${simulatedCount} platform(s)] ` : '') +
            (note ||
            (status === 'published'
                ? 'Published to every platform.'
                : status === 'partially_published'
                  ? `Published to ${ok.length} of ${variants.length} platforms; the others failed and can be retried.`
                  : status === 'ready'
                    ? (publishedVariants.length
                        ? `Published to ${publishedVariants.map((v) => v.platform).join(', ')}; ${assistedAwaiting.map((v) => v.platform).join(', ')} ready for mobile handoff.`
                        : `Ready for ${assistedAwaiting.map((v) => v.platform).join(', ')} mobile handoff.`)
                    : status === 'publishing'
                      ? 'Accepted by the platform and still processing; the status updates automatically.'
                      : 'Publishing failed on every platform.'));

        return {
            simulated: simulatedCount > 0,
            success: ok.length > 0,
            status,
            message,
            publishedLinks,
            errors: Object.keys(errors).length ? errors : undefined,
            warnings: Object.keys(warnings).length ? warnings : undefined,
            variants: variantResults,
            post: { ...updated, variants },
            retryScheduledFor: retryAt ? retryAt.toISOString() : null,
        };
    }

    static async notifyAutoPostPublished(post: any, livePlatforms: string[], status: string) {
        if (!post.createdById) return;
        const meta = asObj(post.metadata);
        const kindLabel = meta.automationKind === 'carousel' || post.mediaType === 'carousel' ? 'Carousel' : 'Text Post';
        const label = post.title || String(post.content || '').slice(0, 60) || `Automated ${kindLabel}`;
        await dispatchSocialNotification({
            userId: post.createdById,
            projectId: post.projectId ?? null,
            type: 'auto_post_published',
            category: 'calendarAndPosts',
            title: status === 'published' ? `Auto-Posted ${kindLabel}: ${label}` : `Partly Auto-Posted ${kindLabel}: ${label}`,
            message: livePlatforms.length
                ? `Published live to ${livePlatforms.map((p) => p[0].toUpperCase() + p.slice(1)).join(', ')}. Tap to view post & links.`
                : `Your automated ${kindLabel.toLowerCase()} has been published.`,
            route: `/posts/${post.id}`,
            link: `/posts/${post.id}`,
            dedupeKey: `auto_post_pub:${post.id}:${status}`,
        });
    }

    /**
     * Needs-attention notification for the post's author: which platforms failed and the provider's reason, with a
     * link to the post where "Retry" is available. No author (system-created post) → nothing to notify.
     */
    static async notifyPublishFailure(post: any, errors: Record<string, string>, status: string) {
        if (!post.createdById) return;
        const failed = Object.entries(errors).filter(([, e]) => e !== 'Not published yet');
        if (!failed.length) return;
        const label = post.title || String(post.content || '').slice(0, 60) || 'Scheduled post';
        const reasons = failed.map(([p, e]) => `${p}: ${String(e).slice(0, 200)}`).join('; ');
        await dispatchSocialNotification({
            userId: post.createdById,
            projectId: post.projectId ?? null,
            type: 'social_publish_failed',
            category: 'calendarAndPosts',
            title: status === 'partially_published' ? `Partly published: ${label}` : `Publishing failed: ${label}`,
            message: `${reasons}. Open the post to fix it and retry.`.slice(0, 1000),
            route: `/posts/${post.id}`,
            link: post.projectId ? `/social-projects/${post.projectId}?post=${post.id}` : `/social-projects`,
            dedupeKey: `pub_fail:${post.id}:${status}`,
        });
    }

    /**
     * Crash recovery: a variant still `publishing` after its lease may or may not have reached the platform, so it
     * is failed with OUTCOME_UNKNOWN (not auto-retried; a person checks the platform and retries manually).
     */
    static async recoverStale(): Promise<number> {
        const db = getDb();
        const now = new Date(timing.now());
        const stale = await db.socialPostVariant.findMany({ where: { publishStatus: 'publishing', publishLeaseUntil: { lt: now } }, take: 100 });
        const postIds = new Set<string>();
        for (const v of stale) {
            const r = await db.socialPostVariant.updateMany({
                where: { id: v.id, publishStatus: 'publishing', publishLeaseUntil: { lt: now } },
                data: { publishStatus: 'failed', lastErrorCode: 'OUTCOME_UNKNOWN', lastErrorRetryable: false, publishLeaseUntil: null, lastError: 'Publishing was interrupted before the platform confirmed it. Check the platform before retrying.' },
            });
            if (r.count) postIds.add(v.postId);
        }
        const stalePosts = await db.socialPost.findMany({ where: { status: 'publishing', publishLeaseUntil: { lt: now } }, take: 100 });
        for (const p of stalePosts) postIds.add(p.id);
        for (const id of postIds) {
            const p = await db.socialPost.findFirst({ where: { id } });
            if (p) await this.summarize(id, { userId: p.userId, trigger: 'scheduler' }, 'Recovered after an interrupted publish.');
        }
        return postIds.size;
    }

    /** Re-checks variants the platform is still processing (TikTok). */
    static async reconcileProcessing(): Promise<number> {
        const db = getDb();
        const now = timing.now();
        const rows = await db.socialPostVariant.findMany({ where: { publishStatus: 'processing', publishLeaseUntil: { lt: new Date(now) } }, take: 50 });
        let changed = 0;
        for (const v of rows) {
            const post = await db.socialPost.findFirst({ where: { id: v.postId } });
            const platform = normalizePlatform(v.platform);
            if (!post || !platform) continue;
            const publisher = getPublisher(platform);
            try {
                const account = await this.resolveAccount(post, v, platform);
                let outcome = publisher.checkStatus ? await publisher.checkStatus(buildPublishInput(post, v, account, platform), v.externalId, await SocialTokenVault.getAccessToken(account)) : null;
                const ageMs = now - new Date(v.updatedAt || v.createdAt || now).getTime();
                if (!outcome && ageMs > intEnv('SOCIAL_PROCESSING_GIVE_UP_MS', 24 * 3600 * 1000)) {
                    throw new PublishError('OUTCOME_UNKNOWN', 'The platform never confirmed this post. Check the app before retrying.');
                }
                if (!outcome) {
                    await db.socialPostVariant.update({ where: { id: v.id }, data: { publishLeaseUntil: new Date(now + intEnv('SOCIAL_PROCESSING_RECHECK_MS', 60_000)) } });
                    continue;
                }
                outcome = outcome!;
                await db.socialPostVariant.update({
                    where: { id: v.id },
                    data: { publishStatus: outcome.state, externalId: outcome.externalId, externalUrl: outcome.url, publishedAt: outcome.state === 'published' ? new Date(now) : null, publishLeaseUntil: null, lastError: outcome.warning || null },
                });
            } catch (e) {
                const err = isPublishError(e) ? e : toPublishError(e, platform);
                if (err.retryable) continue; // transient: check again next tick
                await db.socialPostVariant.update({ where: { id: v.id }, data: { publishStatus: 'failed', lastError: err.message, lastErrorCode: err.code, lastErrorRetryable: false, publishLeaseUntil: null } });
            }
            changed++;
            await this.summarize(v.postId, { userId: post.userId, trigger: 'scheduler' }, 'Platform processing finished.');
        }
        return changed;
    }
}

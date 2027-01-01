import { prisma, requestContext } from '@workspace/db';
import { assertProjectActiveForBilling } from './project-billing-entitlement';
import { PublishDispatcher } from './publishing/publish-dispatcher';
import { getDb } from './publishing/http';
import { SAFE_ACCOUNT_SELECT, SocialDomainError, assertOwnedProjectId, assertSameProject, notFound, pieceScope, requireUserId } from './tenant-scope';
import { BrandSafetyAuditor, BrandSafetyAuditResult } from './brand-safety-auditor';
import { SmartTimezoneScheduler, ScheduleCollisionCheckResult } from './smart-timezone-scheduler';
import { PlatformMediaGuard, MediaValidationResult } from './media-platform-guard';
import { getProjectBrandConsciousness } from './brand-consciousness';
import { findDuplicateCaptions, hasSubstantiveChange, parseScheduledFor, sanitizePostUpdate } from './post-guards';
import { StudioLibraryService } from './studio-library.service';
import {
    cleanupScheduledPostMediaOnDelete,
    cleanupSupersededScheduledMedia,
    pinScheduledPostMedia,
} from './publishing/scheduled-media-lifecycle';

export interface PostVariantInput {
    platform: 'instagram' | 'facebook' | 'linkedin' | 'youtube' | string;
    customContent: string;
    customMediaUrls?: string[];
    firstComment?: string;
    platformMeta?: Record<string, any>;
    /** Connected account to publish this variant with (defaults to the post's / project's account of this platform). */
    socialAccountId?: string;
}

export interface CreateSocialPostDTO {
    title?: string;
    content: string;
    mediaUrls?: string[];
    rawMediaUrls?: string[];
    externalStorageLinks?: Array<{ url: string; provider: string; label?: string }>;
    finalVideoUrl?: string;
    thumbnailUrl?: string;
    mediaType?: 'video' | 'image' | 'carousel' | 'document';
    scheduledFor?: Date | string;
    projectId?: string;
    calendarId?: string;
    calendarPieceId?: string;
    socialAccountId?: string;
    variants?: PostVariantInput[];
    metadata?: Record<string, any>;
    isEvergreen?: boolean;
}

export class SocialPostService {
    static async createPost(data: CreateSocialPostDTO, callerUserId?: string) {
        const userId = callerUserId || (requestContext.getStore()?.userId as string);
        if (!userId) throw new SocialDomainError('UNAUTHENTICATED', 401, 'Authentication required');
        if (data.projectId) {
            await assertProjectActiveForBilling(prisma, userId, data.projectId);
        }
        const attachedRefs: Array<string | null | undefined> = [
            data.finalVideoUrl,
            ...(data.mediaUrls || []),
            ...(data.rawMediaUrls || []),
            ...((data.variants || []).flatMap((v) => v.customMediaUrls || [])),
        ];
        await StudioLibraryService.assertLibraryAssetsReady(userId, attachedRefs, data.projectId);
        const scheduledFor = parseScheduledFor(data.scheduledFor);

        const post = await (prisma as any).socialPost.create({
            data: {
                userId,
                projectId: data.projectId,
                calendarId: data.calendarId,
                calendarPieceId: data.calendarPieceId,
                socialAccountId: data.socialAccountId,
                createdById: userId,
                title: data.title,
                content: data.content,
                mediaUrls: data.mediaUrls || [],
                rawMediaUrls: data.rawMediaUrls || [],
                externalStorageLinks: data.externalStorageLinks || [],
                finalVideoUrl: data.finalVideoUrl,
                thumbnailUrl: data.thumbnailUrl,
                mediaType: data.mediaType || 'video',
                status: scheduledFor ? 'scheduled' : 'draft',
                scheduledFor: scheduledFor ?? null,
                isEvergreen: data.isEvergreen || false,
                versionNumber: 1,
                metadata: data.metadata || {},
                history: [
                    {
                        version: 1,
                        action: 'created',
                        userId,
                        timestamp: new Date().toISOString()
                    }
                ],
                variants: data.variants && data.variants.length > 0 ? {
                    create: data.variants.map(v => ({
                        platform: v.platform,
                        customContent: v.customContent || data.content,
                        customMediaUrls: v.customMediaUrls || data.mediaUrls || [],
                        firstComment: v.firstComment,
                        platformMeta: v.platformMeta || {},
                        socialAccountId: v.socialAccountId || undefined
                    }))
                } : undefined
            },
            include: {
                variants: true,
                project: { select: { id: true, name: true } },
                socialAccount: { select: { id: true, platform: true, accountName: true, username: true } }
            }
        });

        const pinnedPost = await pinScheduledPostMedia(prisma as any, post, post?.variants).catch(() => post);

        if (data.calendarPieceId) {
            await (prisma as any).calendarContentPiece.updateMany({
                where: pieceScope(data.calendarPieceId, userId),
                data: {
                    rawMediaUrls: data.rawMediaUrls || [],
                    finalVideoUrl: pinnedPost.finalVideoUrl,
                    thumbnailUrl: pinnedPost.thumbnailUrl,
                    status: pinnedPost.finalVideoUrl ? 'ready' : 'in_progress'
                }
            }).catch(() => null);
        }

        return pinnedPost;
    }

    static async getPost(id: string) {
        const userId = requestContext.getStore()?.userId as string;
        const post = await (prisma as any).socialPost.findUnique({
            where: { id },
            include: {
                variants: { include: { socialAccount: { select: SAFE_ACCOUNT_SELECT } } },
                project: true,
                socialAccount: { select: SAFE_ACCOUNT_SELECT },
                calendar: true,
                calendarPiece: true,
                repurposedFrom: { select: { id: true, title: true, versionNumber: true } },
                derivedPosts: { select: { id: true, title: true, status: true, scheduledFor: true } }
            }
        });

        if (!post || (userId && post.userId !== userId)) {
            throw notFound('Post');
        }

        return post;
    }

    static async listPosts(filters?: { projectId?: string; status?: string; calendarId?: string; isEvergreen?: boolean; limit?: number; offset?: number }) {
        const userId = requestContext.getStore()?.userId as string;
        if (!userId) throw new SocialDomainError('UNAUTHENTICATED', 401, 'Authentication required');

        const cleanProjectId = typeof filters?.projectId === 'string' && filters.projectId.trim() ? filters.projectId.trim() : undefined;
        if (cleanProjectId) {
            await assertOwnedProjectId(prisma, userId, cleanProjectId);
        }

        const whereClause: any = { userId };
        if (cleanProjectId) whereClause.projectId = cleanProjectId;
        if (filters?.status) {
            if (filters.status === 'in_editing') {
                whereClause.status = { in: ['in_editing', 'in_review', 'pending_review', 'publishing'] };
            } else if (filters.status === 'failed') {
                whereClause.status = { in: ['failed', 'partially_published'] };
            } else if (filters.status === 'draft') {
                whereClause.status = { in: ['draft', 'ready', 'approved'] };
            } else {
                whereClause.status = filters.status;
            }
        }
        if (filters?.calendarId) whereClause.calendarId = filters.calendarId;
        if (filters?.isEvergreen !== undefined) whereClause.isEvergreen = filters.isEvergreen;

        const orderBy = filters?.status === 'scheduled'
            ? [{ scheduledFor: 'asc' }, { updatedAt: 'desc' }]
            : [{ updatedAt: 'desc' }, { createdAt: 'desc' }];

        const posts = await (prisma as any).socialPost.findMany({
            where: whereClause,
            orderBy,
            take: filters?.limit || 50,
            skip: filters?.offset || 0,
            include: {
                variants: { include: { socialAccount: { select: SAFE_ACCOUNT_SELECT } } },
                project: { select: { id: true, name: true } },
                socialAccount: { select: { id: true, platform: true, accountName: true, username: true } },
            }
        });

        return posts;
    }

    static async updatePost(id: string, data: Partial<CreateSocialPostDTO> & { status?: string }, callerUserId?: string) {
        const userId = requireUserId(callerUserId || (requestContext.getStore()?.userId as string));
        const db = getDb();
        const existing = await db.socialPost.findFirst({ where: { id, userId } });
        if (!existing) throw notFound('Post');
        const targetProjectId = (data as any).projectId || existing.projectId;
        if (targetProjectId) {
            await assertProjectActiveForBilling(db, userId, targetProjectId);
        }
        if (['publishing', 'published'].includes(existing.status)) {
            throw new SocialDomainError('POST_ALREADY_PUBLISHED', 409, 'This post is published (or publishing) and can no longer be edited. Repurpose it to make a new version.');
        }

        const updatePayload: any = sanitizePostUpdate(data as any);
        if (data.scheduledFor !== undefined) {
            const unchanged = existing.scheduledFor && data.scheduledFor && new Date(data.scheduledFor as any).getTime() === new Date(existing.scheduledFor).getTime();
            updatePayload.scheduledFor = unchanged ? existing.scheduledFor : parseScheduledFor(data.scheduledFor);
        }
        if (updatePayload.socialAccountId) {
            const acc = await db.socialAccount.findFirst({ where: { id: updatePayload.socialAccountId, userId }, select: { id: true, projectId: true } });
            if (!acc) throw notFound('Social account');
            if (targetProjectId && acc.projectId) {
                assertSameProject('Social account', acc.projectId, targetProjectId);
            }
        }

        const existingVariants: any[] = await db.socialPostVariant.findMany({ where: { postId: id }, take: 50 });
        const incomingVariants = Array.isArray(data.variants) ? data.variants : undefined;
        await StudioLibraryService.assertLibraryAssetsReady(userId, [
            updatePayload.finalVideoUrl,
            ...((updatePayload.mediaUrls as string[] | undefined) || []),
            ...((updatePayload.rawMediaUrls as string[] | undefined) || []),
            ...((incomingVariants || []).flatMap((v) => v.customMediaUrls || [])),
        ], targetProjectId);

        let versionBumped = false;
        let newVersion = existing.versionNumber || 1;
        if (hasSubstantiveChange(existing, updatePayload, existingVariants, incomingVariants)) {
            newVersion += 1;
            updatePayload.versionNumber = newVersion;
            versionBumped = true;
            if (existing.status === 'approved' || existing.status === 'in_review') {
                updatePayload.status = (updatePayload.scheduledFor ?? existing.scheduledFor) ? 'scheduled' : 'draft';
            }
        }

        if (incomingVariants) await this.syncVariants(id, { ...existing, ...updatePayload }, existingVariants, incomingVariants, userId);

        const currentHistory = Array.isArray(existing.history) ? existing.history : [];
        const newHistoryEntry = {
            version: newVersion,
            action: versionBumped ? 'version_bumped' : 'updated',
            userId,
            status: updatePayload.status || existing.status,
            timestamp: new Date().toISOString()
        };
        updatePayload.history = [...currentHistory, newHistoryEntry];

        await db.socialPost.updateMany({ where: { id, userId }, data: updatePayload });
        let updated = await db.socialPost.findFirst({ where: { id, userId } });
        let variants = await db.socialPostVariant.findMany({ where: { postId: id }, take: 50 });
        if (updated) {
            updated = await pinScheduledPostMedia(db, updated, variants).catch(() => updated);
            variants = await db.socialPostVariant.findMany({ where: { postId: id }, take: 50 });
            await cleanupSupersededScheduledMedia(db, existing, existingVariants, updated, variants).catch(() => {});
        }
        return { ...updated, variants, reapprovalRequired: false };
    }

    static async deletePost(id: string, callerUserId?: string) {
        const userId = requireUserId(callerUserId || (requestContext.getStore()?.userId as string));
        const db = getDb();
        const existing = await db.socialPost.findFirst({ where: { id, userId } });
        if (!existing) throw notFound('Post');
        if (existing.projectId) {
            await assertProjectActiveForBilling(db, userId, existing.projectId);
        }
        if (existing.status === 'publishing') {
            throw new SocialDomainError('POST_PUBLISHING', 409, 'This post is currently publishing and cannot be deleted yet.');
        }

        // Unlink/disable any calendar automation currently pointing at this post so it won't republish silently.
        if (db.videoCalendarAutomation?.updateMany) {
            await db.videoCalendarAutomation
                .updateMany({
                    where: { userId, socialPostId: id },
                    data: {
                        socialPostId: null,
                        ...(existing.status !== 'published' ? { enabled: false, status: 'DISABLED' } : {}),
                    },
                })
                .catch(() => {});
        }

        await db.socialPost.deleteMany({ where: { id, userId } });
        await cleanupScheduledPostMediaOnDelete(db, [existing]).catch(() => {});
        return { id, deleted: true };
    }

    static async deletePosts(ids: string[], callerUserId?: string) {
        const userId = requireUserId(callerUserId || (requestContext.getStore()?.userId as string));
        const uniqueIds = Array.from(new Set((Array.isArray(ids) ? ids : []).map((x) => String(x || '').trim()).filter(Boolean))).slice(0, 100);
        if (uniqueIds.length === 0) {
            throw new SocialDomainError('INVALID_INPUT', 400, 'Provide at least one post id to delete.');
        }

        const db = getDb();
        const rows = await db.socialPost.findMany({
            where: { id: { in: uniqueIds }, userId },
            select: { id: true, userId: true, status: true, finalVideoUrl: true, thumbnailUrl: true, mediaUrls: true },
        });
        if (!rows.length) throw notFound('Posts');

        const publishingIds = new Set(rows.filter((r: any) => r.status === 'publishing').map((r: any) => r.id));
        const deletable = rows.filter((r: any) => !publishingIds.has(r.id));
        const deletableIds = deletable.map((r: any) => r.id);
        const unpostedIds = deletable.filter((r: any) => r.status !== 'published').map((r: any) => r.id);

        if (deletableIds.length > 0) {
            if (db.videoCalendarAutomation?.updateMany) {
                if (unpostedIds.length > 0) {
                    await db.videoCalendarAutomation
                        .updateMany({
                            where: { userId, socialPostId: { in: unpostedIds } },
                            data: { socialPostId: null, enabled: false, status: 'DISABLED' },
                        })
                        .catch(() => {});
                }
                const publishedIds = deletableIds.filter((x: string) => !unpostedIds.includes(x));
                if (publishedIds.length > 0) {
                    await db.videoCalendarAutomation
                        .updateMany({
                            where: { userId, socialPostId: { in: publishedIds } },
                            data: { socialPostId: null },
                        })
                        .catch(() => {});
                }
            }
            await db.socialPost.deleteMany({ where: { id: { in: deletableIds }, userId } });
            await cleanupScheduledPostMediaOnDelete(db, deletable).catch(() => {});
        }

        return {
            deletedIds: deletableIds,
            skippedPublishingIds: Array.from(publishingIds),
            count: deletableIds.length,
        };
    }

    private static async syncVariants(postId: string, post: any, existing: any[], incoming: PostVariantInput[], userId: string) {
        const db = getDb();
        const key = (p: string) => String(p).toLowerCase();
        const editable = (v: any) => ['pending', 'failed'].includes(v.publishStatus || 'pending');
        const byPlatform = new Map(existing.map((v) => [key(v.platform), v]));
        for (const v of incoming) {
            if (v.socialAccountId) {
                const acc = await db.socialAccount.findFirst({ where: { id: v.socialAccountId, userId } });
                if (!acc) throw notFound('Social account');
            }
            const data = {
                customContent: v.customContent || post.content,
                customMediaUrls: v.customMediaUrls || post.mediaUrls || [],
                firstComment: v.firstComment ?? null,
                platformMeta: v.platformMeta || {},
                socialAccountId: v.socialAccountId || null,
            };
            const old = byPlatform.get(key(v.platform));
            if (!old) await db.socialPostVariant.create({ data: { postId, platform: v.platform, ...data } });
            else if (editable(old)) await db.socialPostVariant.updateMany({ where: { id: old.id, postId }, data });
        }
        const keep = new Set(incoming.map((v) => key(v.platform)));
        const removable = existing.filter((v) => !keep.has(key(v.platform)) && editable(v)).map((v) => v.id);
        if (removable.length) await db.socialPostVariant.deleteMany({ where: { id: { in: removable }, postId } });
    }

    static async assignVariantAccount(postId: string, variantIdOrPlatform: string, socialAccountId: string | null, explicitUserId?: string) {
        const uId = requireUserId(explicitUserId || (requestContext.getStore()?.userId as string));
        const db = getDb();
        const post = await db.socialPost.findFirst({ where: { id: postId, userId: uId } });
        if (!post) throw notFound('Post');
        if (socialAccountId) {
            const acc = await db.socialAccount.findFirst({ where: { id: socialAccountId, userId: uId } });
            if (!acc) throw notFound('Social account');
        }
        const variant = await db.socialPostVariant.findFirst({
            where: {
                postId,
                OR: [
                    { id: variantIdOrPlatform },
                    { platform: variantIdOrPlatform.toLowerCase() },
                ],
            },
        });
        if (!variant) throw notFound('Variant');
        await db.socialPostVariant.update({
            where: { id: variant.id },
            data: { socialAccountId: socialAccountId || null },
        });
        return db.socialPostVariant.findUnique({
            where: { id: variant.id },
            include: { socialAccount: { select: SAFE_ACCOUNT_SELECT } },
        });
    }

    static async submitFootage(postId: string, footage: { rawMediaUrls?: string[]; externalStorageLinks?: Array<{ url: string; provider: string; label?: string }> }) {
        const userId = requestContext.getStore()?.userId as string;
        const existing = await (prisma as any).socialPost.findUnique({ where: { id: postId } });
        if (!existing || existing.userId !== userId) throw notFound('Post');

        const updated = await (prisma as any).socialPost.update({
            where: { id: postId },
            data: {
                rawMediaUrls: footage.rawMediaUrls || existing.rawMediaUrls,
                externalStorageLinks: footage.externalStorageLinks || existing.externalStorageLinks
            }
        });

        return { success: true, post: updated, message: 'Footage submitted successfully' };
    }

    static async validatePublishingReadiness(postId: string) {
        const userId = requireUserId(requestContext.getStore()?.userId as string);
        const post = await (prisma as any).socialPost.findFirst({
            where: { id: postId, userId },
            include: { variants: true, socialAccount: { select: SAFE_ACCOUNT_SELECT }, project: true }
        });

        if (!post) throw notFound('Post');
        const warnings: string[] = [];

        const issues: string[] = [];
        let platformChecks: Array<{ platform: string; publishStatus: string; issues: string[] }> = [];

        if (!post.content || post.content.trim() === '') {
            issues.push('Primary content / caption cannot be empty.');
        }

        if (post.mediaType === 'video' && !post.finalVideoUrl && (!post.mediaUrls || post.mediaUrls.length === 0)) {
            issues.push('Video posts require a rendered deliverable URL.');
        }

        try {
            await StudioLibraryService.assertLibraryAssetsReady(post.userId, [
                post.finalVideoUrl,
                ...(Array.isArray(post.mediaUrls) ? post.mediaUrls : []),
                ...((post.variants || []).flatMap((v: any) => (Array.isArray(v.customMediaUrls) ? v.customMediaUrls : []))),
            ], post.projectId);
        } catch (err: any) {
            issues.push(err?.message || 'Attached media is still processing in Library.');
        }

        if (!post.socialAccountId && (!post.variants || post.variants.length === 0)) {
            issues.push('No target social account or platform variant selected.');
        }

        if (post.socialAccount?.reauthRequired) {
            issues.push(`Social account "${post.socialAccount.accountName}" requires reauthorization.`);
        }

        if (post.socialAccountId || (post.variants && post.variants.length > 0)) {
            try {
                platformChecks = await PublishDispatcher.preview(postId, post.userId);
                for (const c of platformChecks) {
                    if (c.publishStatus === 'published' || c.publishStatus === 'processing') continue;
                    for (const i of c.issues) issues.push(`${c.platform}: ${i}`);
                }
            } catch (e: any) {
                issues.push(e.message);
            }
        }

        let brandSafetyResult: BrandSafetyAuditResult | undefined = undefined;
        if (post.projectId && post.content) {
            try {
                const brandProfile = await getProjectBrandConsciousness(post.projectId, post.userId);
                const rawMeta = (brandProfile as any)?.metadata?.brand || {};
                const brandConfig = {
                    forbiddenWords: brandProfile?.forbiddenWords || [],
                    competitors: rawMeta.competitors || [],
                    tone: brandProfile?.tone || undefined,
                    preferredVocabulary: rawMeta.preferredVocabulary || [],
                };
                brandSafetyResult = BrandSafetyAuditor.auditContent(post.content, brandConfig);
                for (const v of brandSafetyResult.violations) {
                    if (v.severity === 'high') {
                        issues.push(`Brand Safety: ${v.contextSnippet} (${v.suggestion || 'Resolve before scheduling'})`);
                    }
                }
            } catch {
                // If brand profile does not exist or fails, do not block readiness
            }
        }

        // 7. Production-Grade Business Planner Violations: Schedule Collisions
        let scheduleCollisionResult: ScheduleCollisionCheckResult | undefined = undefined;
        if (post.scheduledFor) {
            try {
                const db = getDb();
                const otherPosts = await db.socialPost.findMany({
                    where: {
                        userId: post.userId,
                        id: { not: post.id },
                        status: { in: ['scheduled', 'approved'] },
                        scheduledFor: { not: null },
                    },
                    select: { id: true, scheduledFor: true, socialAccountId: true },
                    take: 200,
                });
                scheduleCollisionResult = SmartTimezoneScheduler.checkScheduleCollision(
                    new Date(post.scheduledFor),
                    otherPosts,
                    post.socialAccountId || undefined,
                    15
                );
                if (scheduleCollisionResult.hasCollision && scheduleCollisionResult.warningMessage) {
                    warnings.push(`Schedule Collision: ${scheduleCollisionResult.warningMessage}`);
                }
            } catch {
                // Non-blocking fallback
            }
        }

        // 7b. Duplicate content: same caption to the same account/platform within 7 days (warning, not a blocker).
        if (post.content) {
            try {
                const when = new Date(post.scheduledFor || Date.now());
                const windowMs = 7 * 24 * 3600 * 1000;
                const range = { gte: new Date(when.getTime() - windowMs), lte: new Date(when.getTime() + windowMs) };
                const recent = await (prisma as any).socialPost.findMany({
                    where: {
                        userId: post.userId,
                        id: { not: post.id },
                        status: { in: ['scheduled', 'approved', 'publishing', 'published', 'partially_published'] },
                        OR: [{ scheduledFor: range }, { publishedAt: range }],
                    },
                    select: { id: true, content: true, scheduledFor: true, publishedAt: true, socialAccountId: true, variants: { select: { platform: true } } },
                    take: 300,
                });
                const dups = findDuplicateCaptions(
                    {
                        id: post.id,
                        content: post.content,
                        when,
                        socialAccountId: post.socialAccountId,
                        platforms: (post.variants || []).map((v: any) => v.platform).concat(post.socialAccount?.platform ? [post.socialAccount.platform] : []),
                    },
                    recent.map((r: any) => ({ ...r, platforms: (r.variants || []).map((v: any) => v.platform) })),
                );
                if (dups.length) {
                    warnings.push(`The same caption is already scheduled or published on this channel within 7 days (${dups.length} post${dups.length > 1 ? 's' : ''}). Platforms may limit reach of repeated posts.`);
                }
            } catch {
                // Advisory only: a failed lookup never blocks publishing.
            }
        }

        // 8. Production-Grade Business Planner Violations: Platform Media Guard
        const mediaGuardResults: MediaValidationResult[] = [];
        const targetPlatforms: string[] = [];
        if (post.variants && post.variants.length > 0) {
            for (const v of post.variants) {
                if (v.platform && !targetPlatforms.includes(v.platform)) targetPlatforms.push(v.platform);
            }
        } else if (post.socialAccount?.platform) {
            targetPlatforms.push(post.socialAccount.platform);
        }

        for (const p of targetPlatforms) {
            const guard = PlatformMediaGuard.validateForPlatform(p, {
                caption: post.content,
                title: post.title || undefined,
                mediaUrls: post.mediaUrls || undefined,
                aspectRatio: (post.metadata as any)?.aspectRatio,
                durationSeconds: (post.metadata as any)?.durationSeconds,
                fileSizeMB: (post.metadata as any)?.fileSizeMB,
            });
            mediaGuardResults.push(guard);
            if (!guard.valid) {
                for (const err of guard.errors) {
                    issues.push(`${p} Media Constraint: ${err}`);
                }
            }
        }

        for (const v of post.variants || []) {
            if (String(v?.platform || '').toLowerCase() === 'youtube' && String(post.mediaType || '').toLowerCase() !== 'video') {
                const hasVideoMedia = Boolean(post.finalVideoUrl) || (Array.isArray(post.mediaUrls) && post.mediaUrls.some((u: any) => /\.(mp4|mov|webm|m4v)(\?|$)/i.test(String(u))));
                if (!hasVideoMedia) {
                    warnings.push('YouTube Data API only auto-uploads Videos & Shorts — choose "YouTube Community (Open w/ Slides)" or "Auto-Post as Short (MP4)" when publishing.');
                    break;
                }
            }
        }

        return {
            isReady: issues.length === 0,
            /** Problems that make scheduling pointless (it would fail at publish time). */
            schedulingBlockers: issues.filter((i) => !i.startsWith('Schedule Collision:')),
            approvalPending: false,
            warnings,
            issues,
            violations: {
                brandSafety: brandSafetyResult,
                scheduleCollision: scheduleCollisionResult,
                mediaGuard: mediaGuardResults,
            },
            platformChecks,
            post
        };
    }

    /**
     * Syncs a rendered video from 180 Media Studio / ReelWorker back to the calendar piece and its linked post.
     * Tenant-scoped: the piece and post must belong to `companyId` (the caller's JWT company); otherwise 404 and
     * nothing is written. Prefer POST /calendar-pieces/:id/final-video for new clients.
     */
    static async syncVideoFromStudio(
        calendarPieceId: string,
        finalVideoUrl: string,
        thumbnailUrl?: string,
        userId: string | undefined = requestContext.getStore()?.userId as string | undefined,
    ) {
        const owner = requireUserId(userId);
        const db = getDb();

        const { count } = await db.calendarContentPiece.updateMany({
            where: pieceScope(calendarPieceId, owner),
            data: { finalVideoUrl, thumbnailUrl, status: 'ready' },
        });
        if (!count) throw notFound('Calendar piece');
        const piece = await db.calendarContentPiece.findFirst({ where: pieceScope(calendarPieceId, owner) });

        const linkedPost = await db.socialPost.findFirst({ where: { calendarPieceId, userId: owner } });
        if (linkedPost) {
            await db.socialPost.updateMany({
                where: { id: linkedPost.id, userId: owner },
                data: { finalVideoUrl, thumbnailUrl, status: 'ready' },
            });
        }

        return { success: true, piece, linkedPost };
    }

    static async publishPostNow(postId: string, callerUserId?: string) {
        const userId = callerUserId || (requestContext.getStore()?.userId as string);
        return PublishDispatcher.publishPost(postId, { userId, trigger: 'manual', callerUserId: userId });
    }

    static async retryFailedVariant(postId: string, platform: string, callerUserId?: string) {
        const userId = callerUserId || (requestContext.getStore()?.userId as string);
        const result = await PublishDispatcher.publishPost(postId, { userId, trigger: 'retry', platform, callerUserId: userId });
        const v = result.variants.find((x) => x.platform === platform) || result.variants.find((x) => x.publishStatus === 'failed');
        const ok = Boolean(v && (v.publishStatus === 'published' || v.publishStatus === 'processing'));
        return {
            ...result,
            success: ok,
            message: ok ? `Published to ${platform}.` : `Retry failed for ${platform}: ${v?.error || 'unknown error'}`
        };
    }

    static async listPublishAttempts(postId: string, limit = 50) {
        const userId = requestContext.getStore()?.userId as string;
        if (!userId) throw new SocialDomainError('UNAUTHENTICATED', 401, 'Authentication required');
        return (prisma as any).socialPublishAttempt.findMany({
            where: { postId, userId },
            orderBy: { startedAt: 'desc' },
            take: Math.min(Math.max(limit, 1), 200)
        });
    }

    static async repurposePost(postId: string, options?: { newScheduleDate?: Date | string; newProjectId?: string; newContent?: string }) {
        const userId = requestContext.getStore()?.userId as string;
        const original = await (prisma as any).socialPost.findUnique({ where: { id: postId }, include: { variants: true } });
        if (!original || original.userId !== userId) throw notFound('Original post');

        await (prisma as any).socialPost.update({
            where: { id: postId },
            data: {
                reuseCount: (original.reuseCount || 0) + 1,
                lastReusedAt: new Date()
            }
        });

        const derivative = await this.createPost({
            title: `Repurposed: ${original.title || 'Post'}`,
            content: options?.newContent || original.content,
            mediaUrls: original.mediaUrls,
            finalVideoUrl: original.finalVideoUrl,
            thumbnailUrl: original.thumbnailUrl,
            mediaType: original.mediaType,
            projectId: options?.newProjectId || original.projectId,
            scheduledFor: options?.newScheduleDate ? new Date(options.newScheduleDate) : undefined,
        });

        await (prisma as any).socialPost.update({
            where: { id: derivative.id },
            data: { repurposedFromId: original.id }
        });

        return derivative;
    }

    static async updateAssistedPublishStatus(
        postId: string,
        data: {
            platform: string;
            status: string;
            platformMeta?: Record<string, any>;
            externalUrl?: string;
            userId?: string;
        },
        userIdOverride?: string
    ) {
        const userId = userIdOverride || data.userId || (requestContext.getStore()?.userId as string);
        if (!userId) throw new SocialDomainError('UNAUTHENTICATED', 401, 'Authentication required');

        const post = await (prisma as any).socialPost.findFirst({
            where: { id: postId, userId },
            include: { variants: true }
        });
        if (!post) throw notFound('Post');

        const platform = data.platform.toLowerCase();
        let variant = post.variants?.find((v: any) => v.platform.toLowerCase() === platform);

        if (!variant) {
            variant = await (prisma as any).socialPostVariant.create({
                data: {
                    postId: post.id,
                    platform: data.platform,
                    customContent: post.content,
                    customMediaUrls: post.mediaUrls || [],
                    publishStatus: data.status === 'user_confirmed' ? 'published' : data.status,
                    publishedAt: data.status === 'user_confirmed' ? new Date() : null,
                    externalUrl: data.externalUrl || null,
                    platformMeta: {
                        publishingMode: 'user_assisted',
                        ...(data.platformMeta || {}),
                        lastAssistedStatus: data.status,
                        lastStatusChange: new Date().toISOString()
                    }
                }
            });
        } else {
            const existingMeta = typeof variant.platformMeta === 'object' && variant.platformMeta ? variant.platformMeta : {};
            variant = await (prisma as any).socialPostVariant.update({
                where: { id: variant.id },
                data: {
                    publishStatus: data.status === 'user_confirmed' ? 'published' : data.status,
                    publishedAt: data.status === 'user_confirmed' ? new Date() : variant.publishedAt,
                    externalUrl: data.externalUrl || variant.externalUrl,
                    platformMeta: {
                        ...existingMeta,
                        publishingMode: 'user_assisted',
                        ...(data.platformMeta || {}),
                        lastAssistedStatus: data.status,
                        lastStatusChange: new Date().toISOString()
                    }
                }
            });
        }

        // Record attempt entry
        await (prisma as any).socialPublishAttempt.create({
            data: {
                userId,
                postId: post.id,
                variantId: variant.id,
                platform: data.platform,
                trigger: 'manual',
                attemptNumber: (variant.attemptCount || 0) + 1,
                status: data.status === 'user_confirmed' ? 'succeeded' : data.status === 'user_cancelled' ? 'failed' : 'processing',
                externalUrl: data.externalUrl || null,
                triggeredById: data.userId || null,
                finishedAt: ['user_confirmed', 'user_cancelled'].includes(data.status) ? new Date() : null,
                errorMessage: data.status === 'user_cancelled' ? 'User cancelled in external app' : null
            }
        }).catch(() => null);

        // Synchronize parent post status
        const freshVariants = await (prisma as any).socialPostVariant.findMany({ where: { postId: post.id } });
        const allPublished = freshVariants.length > 0 && freshVariants.every((v: any) => v.publishStatus === 'published');
        const anyPublished = freshVariants.some((v: any) => v.publishStatus === 'published');

        if (allPublished) {
            await (prisma as any).socialPost.update({
                where: { id: post.id },
                data: { status: 'published' }
            });
        } else if (anyPublished && post.status !== 'publishing') {
            await (prisma as any).socialPost.update({
                where: { id: post.id },
                data: { status: 'partially_published' }
            });
        }

        return { success: true, variant };
    }

    /**
     * Prepares launch context payload for 180 Media Studio (Remotion + AI Director)
     */
    static async buildMediaStudioLaunchContext(contentPieceId?: string, postId?: string) {
        const userId = requestContext.getStore()?.userId as string;
        if (!userId) throw new SocialDomainError('UNAUTHENTICATED', 401, 'Authentication required');

        let title = 'New Project';
        let rawMediaUrls: string[] = [];
        let script = '';
        let targetRatio = '9:16';
        let projectId: string | null = null;

        if (postId) {
            const post = await (prisma as any).socialPost.findFirst({
                where: { id: postId, userId },
                include: { project: true }
            });
            if (!post) throw notFound('Post');
            title = post.title || 'Social Video';
            rawMediaUrls = post.rawMediaUrls || [];
            script = post.content || '';
            projectId = post.projectId;
        } else if (contentPieceId) {
            const piece = await (prisma as any).calendarContentPiece.findFirst({
                where: pieceScope(contentPieceId, userId),
                include: { calendar: true }
            });
            if (!piece) throw notFound('Calendar piece');
            title = piece.headline || 'Social Video';
            rawMediaUrls = piece.rawMediaUrls || [];
            script = piece.videoScriptOrHooks || piece.adCopyFull || '';
            projectId = piece.calendar?.projectId || null;
        }

        return {
            projectName: title,
            projectId,
            aspectRatio: targetRatio,
            sourceClips: rawMediaUrls.map((url, idx) => ({
                id: `clip-${idx + 1}`,
                name: `Source Clip ${idx + 1}`,
                url,
                type: 'video'
            })),
            aiDirectorContext: {
                scriptSummary: script,
                recommendedPacing: 'MRBEAST_FAST',
                suggestedCaptions: true
            }
        };
    }
}




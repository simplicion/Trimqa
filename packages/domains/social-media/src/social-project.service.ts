import {
    prisma,
    requestContext,
    bumpNamespaceVersion,
    getNamespaceVersion,
    getOrSetCacheJson,
    withAtomicUserTransaction,
    withDistributedUserLock,
} from '@workspace/db';
import { getDb } from './publishing/http';
import { PlatformVideosService } from './platform-team/platform-videos.service';
import { LIBRARY_QUOTA_BYTES, StudioLibraryService } from './studio-library.service';
import { SAFE_ACCOUNT_SELECT, SocialDomainError, notFound } from './tenant-scope';
import { SocialTokenVault } from './publishing/token-vault';
import {
    BASE_INCLUDED_PROJECTS,
    EXTRA_PROJECT_PRICE_INR,
    assertProjectActiveForBilling,
    getActiveUnclaimedExtraSlots,
    parseBillingMetadata,
    releaseProjectBillingSlotOnDelete,
    resolveBaseAccessWindow,
    resolveProjectEntitlements,
} from './project-billing-entitlement';
import { PlanFeatureLockedError } from './plan-entitlements';

import {
    brandPatchFromCreateBody,
    getProjectBrandConsciousness,
    mergeBrandPatch,
    updateProjectBrandConsciousness,
    type BrandConsciousnessWithPrompt,
} from './brand-consciousness';

/** @deprecated use `BrandConsciousness` from './brand-consciousness'. Kept so existing imports compile (legacy getters included). */
export type BrandConsciousnessProfile = BrandConsciousnessWithPrompt;

export interface CreateSocialProjectDTO {
    name: string;
    description?: string;
    ownerId?: string;
    managerId?: string;
    projectManagerId?: string;
    startDate?: Date | string;
    endDate?: Date | string;
    socialServices?: string[];
    /**
     * Brand consciousness fields may be sent top-level (canonical names such as `positioning`, `colors`, `logoUrl`,
     * or the older `brandPositioning`, `brandColors`, `brandLogo`, ...), inside `brandProfile`, or as
     * `brandConsciousness{...}`. They are validated by `brandPatchFromCreateBody` (brand-consciousness.ts).
     */
    [brandField: string]: any;
    brandProfile?: {
        tone?: string;
        targetAudience?: string;
        sampleViralPosts?: string[];
        forbiddenWords?: string[];
        defaultHashtags?: string[];
        standardCtas?: string[];
        metadata?: Record<string, any>;
    };
    brandVoice?: any;
    connectedAccountIds?: string[];
    teamMemberIds?: string[];
    settings?: {
        approvalRequired?: boolean;
        defaultTimezone?: string;
        storageRetentionDays?: number;
        defaultReviewerId?: string;
        projectSetupCompleted?: boolean;
        setupStep?: number;
    };
}

export const MAX_PROJECTS_PER_USER = BASE_INCLUDED_PROJECTS;

export class SocialProjectLimitError extends Error {
    status = 403;
    statusCode = 403;
    code = 'PROJECT_LIMIT_REACHED';
    upgradeRequired = true;
    extraProjectPriceInr = EXTRA_PROJECT_PRICE_INR;
    baseIncludedProjects = BASE_INCLUDED_PROJECTS;
    constructor(
        message = `Your plan includes ${BASE_INCLUDED_PROJECTS} active projects. Pay ₹${EXTRA_PROJECT_PRICE_INR}/month to unlock an additional project.`
    ) {
        super(message);
        this.name = 'SocialProjectLimitError';
    }
}

export async function withUserProjectLock<T>(userId: string, fn: () => Promise<T>): Promise<T> {
    return withDistributedUserLock(userId, fn);
}

export class SocialProjectService {
    /**
     * Lists all social media projects with eager loaded real-time metrics (cached + SQL grouped counts).
     */
    static async listProjects(filters?: { search?: string; status?: string; limit?: number; offset?: number; userId?: string }) {
        const userId = filters?.userId || (requestContext.getStore()?.userId as string);
        if (!userId) throw new Error('Authentication required');

        const limit = Math.min(Math.max(1, Number(filters?.limit) || 50), 100);
        const offset = Math.max(0, Number(filters?.offset) || 0);
        const hasSearch = Boolean(filters?.search && String(filters.search).trim().length > 0);
        const statusFilter = filters?.status && filters.status !== 'all' ? String(filters.status) : 'all';

        const loadUncached = async () => {
            const where: any = {
                userId,
                projectType: 'social_media',
                deletedAt: null,
            };
            if (statusFilter !== 'all') where.status = statusFilter;
            if (hasSearch) {
                where.OR = [
                    { name: { contains: filters!.search, mode: 'insensitive' } },
                    { description: { contains: filters!.search, mode: 'insensitive' } },
                ];
            }

            const projModel = (prisma as any).project;
            const postModel = (prisma as any).socialPost;
            const useGroupBy = typeof postModel?.groupBy === 'function';

            const [projects, total] = await Promise.all([
                projModel.findMany({
                    where,
                    take: limit,
                    skip: offset,
                    orderBy: { updatedAt: 'desc' },
                    include: {
                        socialAccounts: {
                            select: {
                                id: true,
                                platform: true,
                                accountName: true,
                                username: true,
                                profileImageUrl: true,
                                reauthRequired: true,
                                capabilities: true,
                            },
                        },
                        brandVoiceProfile: true,
                        ...(!useGroupBy
                            ? {
                                  socialPosts: {
                                      select: { id: true, status: true, scheduledFor: true, createdAt: true },
                                  },
                              }
                            : {}),
                    },
                }),
                projModel.count({ where }),
            ]);

            const now = new Date();
            const projIds = projects.map((p: any) => String(p.id));
            const countsByProj = new Map<string, { total: number; published: number; scheduled: number }>();

            if (useGroupBy && projIds.length > 0) {
                const [statusGroups, upcomingRows] = await Promise.all([
                    postModel
                        .groupBy({
                            by: ['projectId', 'status'],
                            where: { userId, projectId: { in: projIds } },
                            _count: { id: true },
                        })
                        .catch(() => []),
                    postModel
                        .groupBy({
                            by: ['projectId'],
                            where: {
                                userId,
                                projectId: { in: projIds },
                                status: { not: 'scheduled' },
                                scheduledFor: { gte: now },
                            },
                            _count: { id: true },
                        })
                        .catch(() => []),
                ]);
                for (const row of statusGroups || []) {
                    const pid = String(row.projectId || '');
                    const entry = countsByProj.get(pid) || { total: 0, published: 0, scheduled: 0 };
                    const c = Number(row._count?.id || 0);
                    entry.total += c;
                    if (row.status === 'published') entry.published += c;
                    if (row.status === 'scheduled') entry.scheduled += c;
                    countsByProj.set(pid, entry);
                }
                for (const row of upcomingRows || []) {
                    const pid = String(row.projectId || '');
                    const entry = countsByProj.get(pid) || { total: 0, published: 0, scheduled: 0 };
                    entry.scheduled += Number(row._count?.id || 0);
                    countsByProj.set(pid, entry);
                }
            }

            let entitlements: ReturnType<typeof resolveProjectEntitlements> | null = null;
            try {
                if (typeof (prisma as any).user?.findUnique === 'function' && typeof projModel?.findMany === 'function') {
                    const allUserProjects =
                        !hasSearch && statusFilter === 'all' && offset === 0 && projects.length < limit
                            ? projects
                            : await projModel.findMany({
                                  where: { userId, projectType: 'social_media', deletedAt: null },
                                  orderBy: [{ createdAt: 'asc' }, { id: 'asc' }],
                              });
                    const user = await (prisma as any).user.findUnique({ where: { id: userId } });
                    if (user) {
                        entitlements = resolveProjectEntitlements(user, allUserProjects, now.getTime());
                    }
                }
            } catch (_) {}

            const enriched = projects.map((p: any) => {
                let scheduledCount = 0;
                let publishedCount = 0;
                let totalPosts = 0;

                if (useGroupBy) {
                    const c = countsByProj.get(String(p.id));
                    if (c) {
                        scheduledCount = c.scheduled;
                        publishedCount = c.published;
                        totalPosts = c.total;
                    }
                } else {
                    const posts = p.socialPosts || [];
                    scheduledCount = posts.filter(
                        (post: any) => post.status === 'scheduled' || (post.scheduledFor && new Date(post.scheduledFor) >= now),
                    ).length;
                    publishedCount = posts.filter((post: any) => post.status === 'published').length;
                    totalPosts = posts.length;
                }

                const billingStatus = entitlements?.byProjectId.get(String(p.id)) || {
                    projectId: String(p.id),
                    name: p.name,
                    slotIndex: 0,
                    slotKind: 'base' as const,
                    status: 'active' as const,
                    isActive: true,
                    isPaused: false,
                    pauseReason: null,
                    extraAccessExpiresAt: p.extraAccessExpiresAt ? new Date(p.extraAccessExpiresAt).toISOString() : null,
                    monthlyPriceInr: 0,
                    canSelectForPayment: false,
                };

                return {
                    id: p.id,
                    name: p.name,
                    description: p.description,
                    status: p.status,
                    priority: p.priority,
                    startDate: p.startDate,
                    deadline: p.deadline,
                    ownerId: p.ownerId,
                    socialServices: p.socialServices || ['content_calendar', 'publishing', 'analytics'],
                    socialSettings: p.socialSettings || {},
                    setupCompleted: (p.socialSettings as any)?.projectSetupCompleted !== false,
                    setupStep: typeof (p.socialSettings as any)?.setupStep === 'number' ? (p.socialSettings as any).setupStep : 2,
                    socialAccounts: p.socialAccounts || [],
                    brandVoiceProfile: p.brandVoiceProfile,
                    billingStatus,
                    metrics: {
                        scheduledPosts: scheduledCount,
                        publishedPosts: publishedCount,
                        totalPosts,
                    },
                    createdAt: p.createdAt,
                    updatedAt: p.updatedAt,
                };
            });

            const billingSummary = entitlements
                ? {
                      baseIncludedProjects: entitlements.includedProjects,
                      extraProjectPriceInr: EXTRA_PROJECT_PRICE_INR,
                      unclaimedExtraSlotsCount: entitlements.unclaimedExtraSlotsCount,
                      pausedExtraProjectsCount: entitlements.pausedExtraProjectsCount,
                      activeExtraProjectsCount: entitlements.activeExtraProjectsCount,
                      totalReactivateAllInr: entitlements.totalReactivateAllInr,
                  }
                : {
                      baseIncludedProjects: BASE_INCLUDED_PROJECTS,
                      extraProjectPriceInr: EXTRA_PROJECT_PRICE_INR,
                      unclaimedExtraSlotsCount: 0,
                      pausedExtraProjectsCount: 0,
                      activeExtraProjectsCount: 0,
                      totalReactivateAllInr: 0,
                  };

            return { projects: enriched, total, billingSummary };
        };

        if (hasSearch || statusFilter !== 'all' || offset > 0) {
            return loadUncached();
        }
        const [projVer, billVer] = await Promise.all([
            getNamespaceVersion(`proj:${userId}`),
            getNamespaceVersion(`billing:${userId}`),
        ]);
        return getOrSetCacheJson(
            `proj:list:vp${projVer}:vb${billVer}:${userId}:${limit}`,
            20,
            loadUncached,
            { l1CapSec: 3 },
        );
    }

    static async getProjectById(projectId: string, explicitUserId?: string) {
        const userId = explicitUserId || (requestContext.getStore()?.userId as string);
        if (!userId) throw new Error('Authentication required');

        const project = await (prisma as any).project.findFirst({
            where: { id: projectId, userId },
            include: {
                socialAccounts: { select: SAFE_ACCOUNT_SELECT },
                brandVoiceProfile: true,
                contentCalendars: {
                    include: {
                        calendarContentPieces: {
                            take: 100,
                            orderBy: { dateScheduled: 'asc' }
                        }
                    }
                },
                socialPosts: {
                    take: 100,
                    orderBy: { scheduledFor: 'asc' },
                    include: {
                        variants: true
                    }
                },
                socialConversations: {
                    take: 50,
                    orderBy: { lastMessageAt: 'desc' }
                }
            }
        });

        if (!project || project.userId !== userId || project.projectType !== 'social_media') {
            throw new Error('Project not found');
        }

        let billingStatus: any = {
            projectId: String(project.id),
            name: project.name,
            slotIndex: 0,
            slotKind: 'base',
            status: 'active',
            isActive: true,
            isPaused: false,
            pauseReason: null,
            extraAccessExpiresAt: project.extraAccessExpiresAt ? new Date(project.extraAccessExpiresAt).toISOString() : null,
            monthlyPriceInr: 0,
            canSelectForPayment: false,
        };
        try {
            if (typeof (prisma as any).user?.findUnique === 'function' && typeof (prisma as any).project?.findMany === 'function') {
                const [user, allUserProjects] = await Promise.all([
                    (prisma as any).user.findUnique({ where: { id: userId } }),
                    (prisma as any).project.findMany({
                        where: { userId, projectType: 'social_media', deletedAt: null },
                        orderBy: [{ createdAt: 'asc' }, { id: 'asc' }],
                    }),
                ]);
                if (user) {
                    const resolved = resolveProjectEntitlements(user, allUserProjects);
                    billingStatus = resolved.byProjectId.get(String(project.id)) || billingStatus;
                }
            }
        } catch (_) {}

        return {
            ...project,
            setupCompleted: (project.socialSettings as any)?.projectSetupCompleted !== false,
            setupStep: typeof (project.socialSettings as any)?.setupStep === 'number' ? (project.socialSettings as any).setupStep : 2,
            billingStatus,
            contentCalendars_ProjectContentCalendars: project.contentCalendars || [],
        };
    }

    static async createProject(data: CreateSocialProjectDTO, callerUserId?: string, explicitUserId?: string) {
        const userId = explicitUserId || callerUserId || (requestContext.getStore()?.userId as string);
        if (!userId) throw new Error('Authentication required');

        if (!data?.name || typeof data.name !== 'string' || !data.name.trim()) throw new Error('Project name is required');
        const brand = brandPatchFromCreateBody(data);

        const project = await withAtomicUserTransaction(prisma, userId, async (txDb) => {
            const projModel = txDb.project || (prisma as any).project;
            const userModel = txDb.user || (prisma as any).user;
            let consumedSlot: ReturnType<typeof getActiveUnclaimedExtraSlots>[number] | null = null;
            let userRecord: any = null;

            if (typeof projModel?.count === 'function') {
                const existingCount = await projModel.count({
                    where: { userId, deletedAt: null },
                });
                if (typeof userModel?.findUnique === 'function') {
                    userRecord = await userModel.findUnique({ where: { id: userId } });
                }
                const baseAccess = resolveBaseAccessWindow(userRecord);
                const includedProjects = userRecord ? baseAccess.includedProjects : BASE_INCLUDED_PROJECTS;
                if (existingCount >= includedProjects) {
                    if (baseAccess.planId === 'starter_500' || baseAccess.planId === 'trial') {
                        throw new PlanFeatureLockedError({
                            code: 'PLAN_FEATURE_LOCKED',
                            feature: 'extra_projects',
                            currentPlanId: baseAccess.planId,
                            requiredPlanId: 'pro_1500',
                            message: 'Starter includes 1 active project. Upgrade to Pro (₹1,499/mo) for 2 projects + 80 AI videos/month.',
                        });
                    }
                    const activeSlots = userRecord
                        ? getActiveUnclaimedExtraSlots(userRecord)
                              .slice()
                              .sort((a, b) => new Date(a.expiresAt).getTime() - new Date(b.expiresAt).getTime())
                        : [];
                    if (activeSlots.length === 0) {
                        const err = new SocialProjectLimitError(
                            `Your plan includes ${includedProjects} active project${includedProjects === 1 ? '' : 's'}. Pay ₹${EXTRA_PROJECT_PRICE_INR}/month for an extra project (+35 AI videos/month).`,
                        );
                        err.baseIncludedProjects = includedProjects;
                        throw err;
                    }
                    consumedSlot = activeSlots[0];
                }
            }

            const createData: any = {
                userId,
                name: data.name,
                description: data.description || '',
                status: 'in_progress',
                priority: 'medium',
                projectType: 'social_media',
                startDate: data.startDate ? new Date(data.startDate) : new Date(),
                deadline: data.endDate ? new Date(data.endDate) : null,
                ownerId: userId || null,
                socialServices: ['content_calendar', 'short_form_video', 'publishing'],
                socialSettings: {
                    ...(data.settings || {}),
                    approvalRequired: false,
                },
            };

            if (consumedSlot) {
                createData.extraAccessExpiresAt = new Date(consumedSlot.expiresAt);
                createData.billingSlotType = 'extra';
                createData.lastPaidSessionId = consumedSlot.sessionId || null;
            }

            const created = await projModel.create({ data: createData });
            if (consumedSlot && userRecord && typeof userModel?.update === 'function') {
                const currentMeta = parseBillingMetadata(userRecord.billingMetadata);
                const rawSlots = Array.isArray(currentMeta.unclaimedExtraSlots)
                    ? currentMeta.unclaimedExtraSlots
                    : [];
                const remaining = rawSlots.filter((s: any) => s?.id !== consumedSlot?.id);
                await userModel.update({
                    where: { id: userRecord.id },
                    data: {
                        billingMetadata: {
                            ...currentMeta,
                            unclaimedExtraSlots: remaining,
                        },
                    },
                });
            }
            return created;
        });

        await Promise.all([
            bumpNamespaceVersion(`billing:${userId}`),
            bumpNamespaceVersion(`proj:${userId}`),
        ]);

        const { columns, metadata } = mergeBrandPatch(project, null, brand.patch, brand.extraMetadata);
        await (prisma as any).brandVoiceProfile.create({
            data: { userId, projectId: project.id, ...columns, metadata }
        });

        if (data.connectedAccountIds && data.connectedAccountIds.length > 0) {
            await (prisma as any).socialAccount.updateMany({
                where: {
                    id: { in: data.connectedAccountIds },
                    userId
                },
                data: {
                    projectId: project.id,
                }
            });
        }

        return this.getProjectById(project.id, userId);
    }

    static async getProjectDashboardMetrics(projectId: string, explicitUserId?: string, rawRange?: string) {
        const userId = explicitUserId || (requestContext.getStore()?.userId as string);
        if (!userId) throw new Error('Authentication required');

        const windowCheck = PlatformVideosService.resolveAnalyticsWindow(rawRange, new Date());
        const ver = await getNamespaceVersion(`dash:${userId}:${projectId}`);
        return getOrSetCacheJson(
            `dash:metrics:v${ver}:${userId}:${projectId}:${windowCheck.range}`,
            20,
            async () => {
        const db = getDb() || (prisma as any);
        const now = new Date();
        const window = PlatformVideosService.resolveAnalyticsWindow(rawRange, now);
        const rangeStart = window.start;
        const publishedWindowFilter = rangeStart ? { gte: rangeStart, lte: window.end } : undefined;
        const createdWindowFilter = rangeStart ? { gte: rangeStart, lte: window.end } : undefined;

        const startOfWeek = new Date(now);
        startOfWeek.setDate(now.getDate() - now.getDay());
        startOfWeek.setHours(0, 0, 0, 0);

        const endOfWeek = new Date(startOfWeek);
        endOfWeek.setDate(startOfWeek.getDate() + 7);
        endOfWeek.setHours(23, 59, 59, 999);

        const safeCount = async (fn: (() => Promise<number>) | undefined): Promise<number> => {
            if (!fn) return 0;
            try {
                const n = await fn();
                return Number.isFinite(Number(n)) ? Number(n) : 0;
            } catch {
                return 0;
            }
        };
        const safeFindMany = async <T = any>(fn: (() => Promise<T[]>) | undefined): Promise<T[]> => {
            if (!fn) return [];
            try {
                const rows = await fn();
                return Array.isArray(rows) ? rows : [];
            } catch {
                return [];
            }
        };

        const ACTIVE_RENDER_STATUSES = new Set(['QUEUED', 'PREPARING_SANDBOX', 'PLANNING', 'GENERATING_SCENES', 'RENDERING', 'UPLOADING']);

        const [
            project,
            nonPublishedPosts,
            publishedPostsInRange,
            unreadInboxCount,
            upcomingPosts,
            renderJobsRows,
            calendarPieces,
            autoPostRows,
            activeRulesRows,
            leadsInRange,
            projectAssets,
            storageUsage,
            indexedEntries,
            engineAccounts,
            brandRulesLearned,
            trendReportsCompleted,
            sharedLinksWaiting,
        ] = await Promise.all([
            db.project.findFirst({
                where: { id: projectId, userId },
                select: { id: true, name: true, status: true, projectType: true, socialSettings: true },
            }),
            safeFindMany(() =>
                db.socialPost.findMany({
                    where: {
                        userId,
                        projectId,
                        status: { in: ['draft', 'failed', 'scheduled', 'approved'] },
                    },
                    select: { status: true, scheduledFor: true },
                    take: 1000,
                }),
            ),
            safeFindMany(() =>
                db.socialPost.findMany({
                    where: {
                        userId,
                        projectId,
                        status: 'published',
                        ...(publishedWindowFilter ? { publishedAt: publishedWindowFilter } : {}),
                    },
                    select: { id: true, calendarPieceId: true, metadata: true },
                    take: 1000,
                }),
            ),
            safeCount(() =>
                db.socialConversation.count({
                    where: {
                        userId,
                        projectId,
                        isRead: false,
                        NOT: [
                            { platformThreadId: { startsWith: 'comment:' } },
                            { platformThreadId: { startsWith: 'tag:' } },
                        ],
                    },
                }),
            ),
            safeFindMany(() =>
                db.socialPost.findMany({
                    where: {
                        userId,
                        projectId,
                        scheduledFor: { gte: now },
                    },
                    orderBy: { scheduledFor: 'asc' },
                    take: 6,
                    include: {
                        variants: true,
                        socialAccount: { select: { platform: true, accountName: true } },
                    },
                }),
            ),
            safeFindMany(() =>
                db.videoRenderJob?.findMany?.({
                    where: { userId, projectId },
                    select: { status: true, completedAt: true, updatedAt: true },
                    take: 500,
                }),
            ),
            safeFindMany(() =>
                db.calendarContentPiece?.findMany?.({
                    where: {
                        userId,
                        calendar: { projectId, userId },
                    },
                    select: { status: true, contentType: true, dateScheduled: true },
                    take: 1000,
                }),
            ),
            safeFindMany(() =>
                db.videoCalendarAutomation?.findMany?.({
                    where: { userId, projectId },
                    select: { status: true, enabled: true },
                    take: 500,
                }),
            ),
            safeFindMany(() =>
                db.socialEngagementRule?.findMany?.({
                    where: { userId, projectId },
                    select: { id: true, status: true },
                    take: 200,
                }),
            ),
            safeFindMany(() =>
                db.lead?.findMany?.({
                    where: {
                        userId,
                        projectId,
                        deletedAt: null,
                        ...(createdWindowFilter ? { createdAt: createdWindowFilter } : {}),
                    },
                    select: { status: true },
                    take: 1000,
                }),
            ),
            safeFindMany(() =>
                db.studioMediaAsset?.findMany?.({
                    where: { userId, projectId, deletedAt: null },
                    select: { type: true, fileSizeBytes: true, rawSizeBytes: true, r2Key: true, rawR2Key: true },
                    take: 2000,
                }),
            ),
            StudioLibraryService.getStorageUsage(userId).catch(() => ({
                quotaBytes: LIBRARY_QUOTA_BYTES,
                usedBytes: 0,
                remainingBytes: LIBRARY_QUOTA_BYTES,
                assetCount: 0,
            })),
            safeCount(() =>
                db.mediaIndexEntry?.count?.({
                    where: { userId, projectId },
                }),
            ),
            safeFindMany(() =>
                db.userVideoAgentAccount?.findMany?.({
                    where: { userId, projectId: String(projectId) },
                    select: { status: true, quotaResetAt: true },
                }),
            ),
            safeCount(() =>
                db.agentMemory?.count?.({
                    where: { userId, projectId },
                }),
            ),
            safeCount(() =>
                db.trendReport?.count?.({
                    where: {
                        userId,
                        projectId,
                        status: 'completed',
                        ...(createdWindowFilter ? { createdAt: createdWindowFilter } : {}),
                    },
                }),
            ),
            safeCount(() =>
                db.sharedContentItem?.count?.({
                    where: {
                        userId,
                        projectId,
                        status: { in: ['queued', 'processing', 'ready'] },
                    },
                }),
            ),
        ]);

        if (!project || project.projectType !== 'social_media') throw new Error('Project not found');

        let postsScheduledThisWeek = 0;
        let postsScheduledThisMonth = 0;
        let postsDraftCount = 0;
        let publishingFailures = 0;
        for (const p of nonPublishedPosts) {
            const st = String(p.status || '');
            if (st === 'draft') postsDraftCount += 1;
            else if (st === 'failed') publishingFailures += 1;
            else if ((st === 'scheduled' || st === 'approved') && p.scheduledFor) {
                const ms = new Date(p.scheduledFor).getTime();
                if (ms >= startOfWeek.getTime() && ms <= endOfWeek.getTime()) postsScheduledThisWeek += 1;
                if (ms >= now.getTime()) postsScheduledThisMonth += 1;
            }
        }

        let videosRendered = 0;
        let activeRenders = 0;
        let failedRenders = 0;
        const winStartMs = createdWindowFilter ? createdWindowFilter.gte.getTime() : null;
        const winEndMs = createdWindowFilter ? createdWindowFilter.lte.getTime() : null;
        const inWin = (d: any) => {
            if (!winStartMs || !winEndMs) return true;
            if (!d) return false;
            const ms = new Date(d).getTime();
            return ms >= winStartMs && ms <= winEndMs;
        };
        for (const j of renderJobsRows) {
            const st = String(j.status || '');
            if (st === 'COMPLETED' && inWin(j.completedAt)) videosRendered += 1;
            else if (ACTIVE_RENDER_STATUSES.has(st)) activeRenders += 1;
            else if (st === 'FAILED' && inWin(j.updatedAt)) failedRenders += 1;
        }

        const postsPublishedThisMonth = publishedPostsInRange.length;
        const autoPostedCount = publishedPostsInRange.filter((p: any) => {
            const meta = p?.metadata && typeof p.metadata === 'object' ? p.metadata : {};
            return meta.source === 'content_automation' || meta.autoPosted === true || Boolean(p.calendarPieceId);
        }).length;
        const manualPostsCount = Math.max(0, postsPublishedThisMonth - autoPostedCount);

        // Engagement interaction logs across project rules inside the active window
        const ruleIds = activeRulesRows.map((r: any) => r.id).filter(Boolean);
        const activeRulesCount = activeRulesRows.filter((r: any) => String(r.status || '').toLowerCase() === 'active').length;
        const engagementLogs = ruleIds.length > 0
            ? await safeFindMany(() =>
                  db.socialInteractionLog?.findMany?.({
                      where: {
                          userId,
                          ruleId: { in: ruleIds },
                          ...(createdWindowFilter ? { createdAt: createdWindowFilter } : {}),
                      },
                      select: { status: true, dmSent: true, publicReplySent: true, commentLiked: true },
                  }),
              )
            : [];

        let dmsSent = 0;
        let publicRepliesSent = 0;
        let commentsLiked = 0;
        let failedOrSkipped = 0;
        for (const log of engagementLogs) {
            if (log.status === 'success') {
                if (log.dmSent && String(log.dmSent).trim().length > 0) dmsSent += 1;
                if (log.publicReplySent && String(log.publicReplySent).trim().length > 0) publicRepliesSent += 1;
                if (log.commentLiked) commentsLiked += 1;
            } else if (log.status === 'failed' || log.status === 'rate_limited') {
                failedOrSkipped += 1;
            }
        }

        // Calendar coverage & piece format mix
        let calendarReadyPieces = 0;
        let calendarReelsCount = 0;
        let calendarCarouselsCount = 0;
        let calendarTextCount = 0;
        let furthestScheduledMs = 0;
        for (const p of calendarPieces) {
            const st = String(p.status || 'ready').toLowerCase();
            if (['ready', 'rendered', 'scheduled', 'approved'].includes(st)) {
                calendarReadyPieces += 1;
            }
            const t = String(p.contentType || '').toLowerCase();
            if (['reel', 'video', 'tiktok', 'short'].some((k) => t.includes(k))) {
                calendarReelsCount += 1;
            } else if (t.includes('carousel') || t === 'slides') {
                calendarCarouselsCount += 1;
            } else {
                calendarTextCount += 1;
            }
            if (p.dateScheduled) {
                const ms = new Date(p.dateScheduled).getTime();
                if (Number.isFinite(ms) && ms >= now.getTime() && ms > furthestScheduledMs) {
                    furthestScheduledMs = ms;
                }
            }
        }

        // AI Auto Post job status breakdown
        let autoPostActiveCount = 0;
        let autoPostReadyCount = 0;
        let autoPostReviewCount = 0;
        let autoPostFailedCount = 0;
        for (const a of autoPostRows) {
            const st = String(a.status || '').toUpperCase();
            if (a.enabled !== false && ['SCHEDULED', 'QUEUED', 'GENERATING', 'RENDERING', 'READY_TO_POST'].includes(st)) {
                autoPostActiveCount += 1;
            }
            if (st === 'READY_TO_POST') autoPostReadyCount += 1;
            else if (st === 'WAITING_REVIEW') autoPostReviewCount += 1;
            else if (st === 'FAILED') autoPostFailedCount += 1;
        }

        // Leads qualification summary
        const leadsCaptured = leadsInRange.length;
        const leadsQualifiedOrConverted = leadsInRange.filter((l: any) =>
            ['qualified', 'converted'].includes(String(l.status || '').toLowerCase()),
        ).length;

        // Library asset breakdown + R2 cloud usage (account-level cap)
        let projectUsedBytes = 0;
        let projectVideos = 0;
        let projectImages = 0;
        let projectAudio = 0;
        let projectNotesScripts = 0;
        for (const asset of projectAssets) {
            const type = String(asset.type || '').toLowerCase();
            if (type === 'video') projectVideos += 1;
            else if (type === 'image') projectImages += 1;
            else if (type === 'audio') projectAudio += 1;
            else projectNotesScripts += 1;
            if (asset.r2Key || asset.rawR2Key) {
                const sz = Number(asset.fileSizeBytes || 0);
                const rawSz = Number(asset.rawSizeBytes || 0);
                projectUsedBytes += sz > 0 ? sz : rawSz;
            }
        }
        const accountUsedBytes = Number(storageUsage?.usedBytes || 0);

        // AI CLI Engines connected & cooldown state
        const connectedEngines = engineAccounts.filter((a: any) => String(a.status || '').toUpperCase() === 'CONNECTED');
        const cooldownEngines = connectedEngines.filter((a: any) => a.quotaResetAt && new Date(a.quotaResetAt).getTime() > now.getTime());

        const attentionItems: Array<{
            id: string;
            type: 'publishing_failed' | 'overdue_task' | 'unread_inbox' | 'reauth_needed';
            title: string;
            description: string;
            priority: 'high' | 'medium' | 'critical';
            actionLink: string;
        }> = [];

        if (publishingFailures > 0) {
            attentionItems.push({
                id: 'pub-fail',
                type: 'publishing_failed',
                title: `${publishingFailures} Publishing Failure${publishingFailures > 1 ? 's' : ''}`,
                description: 'One or more platform publications failed and require retry.',
                priority: 'critical',
                actionLink: `/social-projects/${projectId}?tab=publishing`,
            });
        }

        if (unreadInboxCount > 0) {
            attentionItems.push({
                id: 'unread-convs',
                type: 'unread_inbox',
                title: `${unreadInboxCount} Unread Inquiries`,
                description: '',
                priority: 'medium',
                actionLink: `/social-projects/${projectId}?tab=inbox`,
            });
        }

        return {
            projectId,
            range: window.range,
            metrics: {
                postsScheduledThisWeek,
                postsScheduledThisMonth,
                postsPublishedThisMonth,
                postsDraftCount,
                publishingFailures,
                unreadInboxCount,
                autoPostedCount,
                manualPostsCount,
            },
            platformUsage: {
                range: window.range,
                aiProduction: {
                    videosRendered,
                    activeRenders,
                    failedRenders,
                    calendarTotalPieces: calendarPieces.length,
                    calendarReadyPieces,
                    calendarReelsCount,
                    calendarCarouselsCount,
                    calendarTextCount,
                    calendarCoverageEndIso: furthestScheduledMs > 0 ? new Date(furthestScheduledMs).toISOString() : null,
                    autoPostActiveCount,
                    autoPostReadyCount,
                    autoPostReviewCount,
                    autoPostFailedCount,
                },
                engagement: {
                    activeRules: activeRulesCount,
                    dmsSent,
                    publicRepliesSent,
                    commentsLiked,
                    failedOrSkipped,
                },
                leadsAndInbox: {
                    leadsCaptured,
                    leadsQualifiedOrConverted,
                    unreadConversations: unreadInboxCount,
                },
                library: {
                    projectFiles: projectAssets.length,
                    projectUsedBytes,
                    projectVideos,
                    projectImages,
                    projectAudio,
                    projectNotesScripts,
                    indexedEntries,
                    accountUsedBytes,
                    accountQuotaBytes: LIBRARY_QUOTA_BYTES,
                },
                aiEngines: {
                    totalProviders: 9,
                    connectedCount: connectedEngines.length,
                    cooldownCount: cooldownEngines.length,
                },
                intelligence: {
                    brandRulesLearned,
                    trendReportsCompleted,
                    sharedLinksWaiting,
                },
            },
            attentionItems,
            upcomingContent: upcomingPosts,
        };
            },
            { l1CapSec: 3 },
        );
    }

    static async getProjectActivityFeed(projectId: string, limit: number = 25, explicitUserId?: string) {
        const safeLimit = Math.min(Math.max(1, Number(limit) || 25), 100);
        const userId = explicitUserId || (requestContext.getStore()?.userId as string);
        if (!userId) throw new Error('Authentication required');

        const project = await (prisma as any).project.findUnique({
            where: { id: projectId },
            select: { id: true, userId: true, projectType: true }
        });
        if (!project || project.userId !== userId || project.projectType !== 'social_media') {
            throw new Error('Project not found');
        }

        const posts = await (prisma as any).socialPost.findMany({
            where: { userId, projectId },
            take: safeLimit,
            orderBy: { updatedAt: 'desc' },
            select: { id: true, title: true, status: true, versionNumber: true, updatedAt: true, createdAt: true }
        });

        const events: any[] = [];

        posts.forEach((p: any) => {
            const rawStatus = String(p.status || 'draft');
            const cleanStatus = rawStatus.replace(/_/g, ' ');
            const label = cleanStatus.charAt(0).toUpperCase() + cleanStatus.slice(1);
            events.push({
                id: `post-${p.id}-${p.updatedAt.getTime()}`,
                type: 'post',
                targetId: p.id,
                status: rawStatus,
                route: `/posts/${p.id}`,
                title: p.title || 'Untitled Post',
                action: rawStatus === 'published'
                    ? 'published'
                    : rawStatus === 'scheduled'
                      ? 'scheduled'
                      : rawStatus === 'failed'
                        ? 'failed'
                        : 'updated',
                description: `${label} · v${p.versionNumber || 1}`,
                timestamp: p.updatedAt,
            });
        });

        // Include recent AI 2D renders, content calendars, and shared links when models are available
        try {
            if ((prisma as any).videoRenderJob?.findMany) {
                const jobs = await (prisma as any).videoRenderJob.findMany({
                    where: { userId, projectId },
                    take: Math.min(limit, 10),
                    orderBy: { updatedAt: 'desc' },
                    select: { id: true, prompt: true, status: true, provider: true, updatedAt: true },
                });
                for (const j of jobs || []) {
                    const st = String(j.status || '').toUpperCase();
                    events.push({
                        id: `video-${j.id}-${new Date(j.updatedAt).getTime()}`,
                        type: 'video',
                        targetId: j.id,
                        status: st.toLowerCase(),
                        route: '/studio',
                        title: String(j.prompt || 'AI 2D Video').slice(0, 60),
                        action: st === 'COMPLETED' ? 'published' : st === 'FAILED' ? 'failed' : 'updated',
                        description: st === 'COMPLETED' ? '2D video ready' : st === 'FAILED' ? 'Render paused' : 'Rendering in 2D Studio',
                        timestamp: j.updatedAt,
                    });
                }
            }
        } catch {
            // Mock DBs without videoRenderJob table skip safely
        }

        try {
            if ((prisma as any).contentCalendar?.findMany) {
                const cals = await (prisma as any).contentCalendar.findMany({
                    where: { userId, projectId },
                    take: Math.min(limit, 8),
                    orderBy: { updatedAt: 'desc' },
                    select: { id: true, name: true, status: true, updatedAt: true },
                });
                for (const c of cals || []) {
                    const st = String(c.status || 'active').toLowerCase();
                    events.push({
                        id: `cal-${c.id}-${new Date(c.updatedAt).getTime()}`,
                        type: 'calendar',
                        targetId: c.id,
                        status: st,
                        route: `/planner/${c.id}`,
                        title: c.name || 'Content Calendar',
                        action: 'updated',
                        description: `Calendar · ${st}`,
                        timestamp: c.updatedAt,
                    });
                }
            }
        } catch {
            // Mock DBs without contentCalendar table skip safely
        }

        try {
            if ((prisma as any).sharedContentItem?.findMany) {
                const shared = await (prisma as any).sharedContentItem.findMany({
                    where: { userId, projectId },
                    take: Math.min(limit, 8),
                    orderBy: { updatedAt: 'desc' },
                    select: { id: true, title: true, sourcePlatform: true, status: true, updatedAt: true },
                });
                for (const s of shared || []) {
                    const st = String(s.status || 'ready').toLowerCase();
                    events.push({
                        id: `shared-${s.id}-${new Date(s.updatedAt).getTime()}`,
                        type: 'shared',
                        targetId: s.id,
                        status: st,
                        route: `/projects/${projectId}/shared_content`,
                        title: s.title || 'Shared Content',
                        action: 'updated',
                        description: `Shared ${String(s.sourcePlatform || 'link')}`,
                        timestamp: s.updatedAt,
                    });
                }
            }
        } catch {
            // Mock DBs without sharedContentItem table skip safely
        }

        events.sort((a, b) => new Date(b.timestamp).getTime() - new Date(a.timestamp).getTime());
        return events.slice(0, limit);
    }

    static async updateProjectSettings(projectId: string, payload: any, explicitUserId?: string) {
        const userId = explicitUserId || (requestContext.getStore()?.userId as string);
        if (!userId) throw new Error('Authentication required');

        const existing = await (prisma as any).project.findUnique({ where: { id: projectId } });
        if (!existing || existing.userId !== userId || existing.projectType !== 'social_media') throw new Error('Project not found');
        await assertProjectActiveForBilling(prisma, userId, projectId);

        const nextName = typeof payload.name === 'string' && payload.name.trim() ? payload.name.trim() : existing.name;
        const incomingSettings =
            (payload.socialSettings && typeof payload.socialSettings === 'object' && !Array.isArray(payload.socialSettings)
                ? payload.socialSettings
                : payload.settings && typeof payload.settings === 'object' && !Array.isArray(payload.settings)
                ? payload.settings
                : null) as Record<string, any> | null;
        const oldSettings =
            existing.socialSettings && typeof existing.socialSettings === 'object' && !Array.isArray(existing.socialSettings)
                ? existing.socialSettings
                : {};
        const nextSocialSettings = incomingSettings
            ? {
                  ...oldSettings,
                  ...(typeof incomingSettings.projectSetupCompleted === 'boolean'
                      ? { projectSetupCompleted: incomingSettings.projectSetupCompleted }
                      : {}),
                  ...(typeof incomingSettings.setupStep === 'number'
                      ? { setupStep: incomingSettings.setupStep }
                      : {}),
                  ...(typeof incomingSettings.approvalRequired === 'boolean'
                      ? { approvalRequired: incomingSettings.approvalRequired }
                      : {}),
                  ...(typeof incomingSettings.defaultTimezone === 'string'
                      ? { defaultTimezone: incomingSettings.defaultTimezone }
                      : {}),
              }
            : undefined;
        const updated = await (prisma as any).project.update({
            where: { id: projectId },
            data: {
                name: nextName,
                ...(nextSocialSettings ? { socialSettings: nextSocialSettings } : {}),
            }
        });

        return updated;
    }

    static async linkSocialAccount(projectId: string, accountId: string, explicitUserId?: string) {
        const userId = explicitUserId || (requestContext.getStore()?.userId as string);
        if (!userId) throw new Error('Authentication required');

        await this.assertOwnedSocialProject(projectId, userId);
        await assertProjectActiveForBilling(prisma, userId, projectId);
        await this.assertOwnedAccount(accountId, userId);
        return (prisma as any).socialAccount.update({
            where: { id: accountId, userId },
            data: { projectId },
            select: SAFE_ACCOUNT_SELECT
        });
    }

    static async unlinkSocialAccount(projectId: string, accountId: string, explicitUserId?: string) {
        const userId = explicitUserId || (requestContext.getStore()?.userId as string);
        if (!userId) throw new Error('Authentication required');

        await this.assertOwnedSocialProject(projectId, userId);
        await this.assertOwnedAccount(accountId, userId);
        return (prisma as any).socialAccount.update({
            where: { id: accountId, userId },
            data: { projectId: null },
            select: SAFE_ACCOUNT_SELECT
        });
    }

    private static async assertOwnedSocialProject(projectId: string, userId: string) {
        const project = await (prisma as any).project.findFirst({ where: { id: projectId, userId, projectType: 'social_media', deletedAt: null }, select: { id: true } });
        if (!project) throw notFound('Project');
    }

    private static async assertOwnedAccount(accountId: string, userId: string) {
        const account = await (prisma as any).socialAccount.findFirst({ where: { id: accountId, userId }, select: { id: true } });
        if (!account) throw notFound('Social account');
    }

    static async deleteProject(projectId: string, explicitUserId?: string) {
        const userId = explicitUserId || (requestContext.getStore()?.userId as string);
        if (!userId) throw new Error('Authentication required');

        const res = await withAtomicUserTransaction(prisma, userId, async (txDb) => {
            const existing = await txDb.project.findUnique({ where: { id: projectId } });
            if (!existing || existing.userId !== userId || existing.projectType !== 'social_media') {
                throw new Error('Project not found');
            }

            const accounts = await txDb.socialAccount.findMany({
                where: { projectId, userId },
                select: { id: true }
            });

            for (const acc of accounts) {
                try {
                    await SocialTokenVault.revoke(acc.id);
                } catch (_) {}
            }

            if (!existing.deletedAt) {
                await releaseProjectBillingSlotOnDelete(txDb, userId, projectId);
            }
            if (accounts.length > 0 && typeof txDb.socialAccount?.deleteMany === 'function') {
                await txDb.socialAccount.deleteMany({
                    where: { projectId, userId }
                });
            }
            return txDb.project.update({
                where: { id: projectId },
                data: { deletedAt: new Date(), extraAccessExpiresAt: null, lastPaidSessionId: null }
            });
        });
        await Promise.all([
            bumpNamespaceVersion(`billing:${userId}`),
            bumpNamespaceVersion(`proj:${userId}`),
        ]);
        return res;
    }

    /**
     * Discards an incomplete draft project (`projectSetupCompleted == false`).
     * If deleting the draft frees a paid 30-day extra slot, restores that unused slot
     * back into `User.billingMetadata.unclaimedExtraSlots` (preserving original expiry).
     */
    static async discardIncompleteProject(projectId: string, explicitUserId?: string) {
        const userId = explicitUserId || (requestContext.getStore()?.userId as string);
        if (!userId) throw new SocialDomainError('UNAUTHENTICATED', 401, 'Authentication required');

        const out = await withAtomicUserTransaction(prisma, userId, async (txDb) => {
            const existing = await txDb.project.findFirst({
                where: { id: projectId, userId, projectType: 'social_media', deletedAt: null },
            });
            if (!existing) throw notFound('Project');

            const settings =
                existing.socialSettings && typeof existing.socialSettings === 'object'
                    ? (existing.socialSettings as Record<string, any>)
                    : {};
            if (settings.projectSetupCompleted === true) {
                throw new SocialDomainError(
                    'PROJECT_ALREADY_COMPLETED',
                    400,
                    'Completed projects cannot be discarded here. Delete the project from settings instead.',
                );
            }

            const now = new Date();
            const releaseResult = await releaseProjectBillingSlotOnDelete(txDb, userId, projectId, now.getTime());
            await txDb.project.update({
                where: { id: projectId },
                data: {
                    deletedAt: now,
                    extraAccessExpiresAt: null,
                    lastPaidSessionId: null,
                },
            });
            return {
                discarded: true,
                projectId,
                restoredExtraSlot: releaseResult.restoredExtraSlot,
                slotExpiresAt: releaseResult.slotExpiresAt,
            };
        });
        await Promise.all([
            bumpNamespaceVersion(`billing:${userId}`),
            bumpNamespaceVersion(`proj:${userId}`),
        ]);
        return out;
    }

    static async getProjectBrandConsciousness(projectId: string, explicitUserId?: string): Promise<BrandConsciousnessWithPrompt> {
        const userId = explicitUserId || (requestContext.getStore()?.userId as string);
        return getProjectBrandConsciousness(projectId, userId);
    }

    static async updateBrandConsciousness(projectId: string, payload: unknown, explicitUserId?: string): Promise<BrandConsciousnessWithPrompt> {
        const userId = explicitUserId || (requestContext.getStore()?.userId as string);
        return updateProjectBrandConsciousness(projectId, userId, payload);
    }
}

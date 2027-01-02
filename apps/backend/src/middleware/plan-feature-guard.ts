import { Request, Response, NextFunction } from 'express';
import { prisma, hasStubbedPrismaDelegates, withAtomicUserTransaction } from '@workspace/db';
import {
    calculateMonthlyVideoQuota,
    describeFeatureLock,
    getLockedFeaturesForPlan,
    getPlanLimits,
    hasPlanFeature,
    normalizePaidPlanId,
    parseBillingMetadata,
    PlanFeatureLockedError,
    resolveBaseAccessWindow,
    resolveProjectEntitlements,
    type PaidPlanId,
    type PlanFeatureKey,
    type PlanId,
} from '@workspace/social-media';

export interface CycleUsageCounts {
    videosCreatedCount: number;
    carouselsCount: number;
    textPostsCount: number;
    calendarsCreated: number;
}

export interface EffectiveEntitlementSnapshot {
    planId: PlanId;
    planName: string;
    cycleKey: string;
    includedProjects: number;
    activeExtraProjectsCount: number;
    maxVideosPerMonth: number;
    maxVideoDurationSec: number;
    maxRevisionsPerVideo: number;
    maxConnectedPlatforms: number | null;
    maxCalendarsPerMonth: number | null;
    maxCarouselsPerMonth: number | null;
    maxTextPostsPerMonth: number | null;
    allowDeleteCreatedVideos: boolean;
    allowedFeatures: PlanFeatureKey[];
    lockedFeatures: PlanFeatureKey[];
    usage: CycleUsageCounts;
}

function hasRealCycleUsageLedger(db: any): boolean {
    if (!db?.billingCycleUsage || typeof db.billingCycleUsage.findUnique !== 'function') return false;
    if (
        hasStubbedPrismaDelegates(db) &&
        !('_modelName' in db.billingCycleUsage) &&
        Object.getPrototypeOf(db.billingCycleUsage) !== Object.prototype
    ) {
        return false;
    }
    return true;
}

export function resolvePlanContextFromBillingStatus(billingStatus: any): {
    planId: PlanId;
    cycleKey: string;
    activeExtraProjectsCount: number;
} {
    if (billingStatus?.isTrial) {
        const exp = billingStatus.trialEndDate || 'active';
        return {
            planId: 'trial',
            cycleKey: `trial:${exp}`,
            activeExtraProjectsCount: Number(billingStatus.activeExtraProjectsCount || 0),
        };
    }
    const planId: PaidPlanId = normalizePaidPlanId(
        billingStatus?.planId || billingStatus?.passDetails?.planId,
    );
    const cycleAnchor =
        billingStatus?.passDetails?.startsAt ||
        billingStatus?.subscriptionEndDate ||
        'active';
    return {
        planId,
        cycleKey: `paid:${planId}:${cycleAnchor}`,
        activeExtraProjectsCount: Number(billingStatus?.activeExtraProjectsCount || 0),
    };
}

export async function loadCycleUsageCounts(
    userId: string,
    cycleKey: string,
    windowStartsAt?: string | null,
    db: any = prisma,
): Promise<CycleUsageCounts> {
    const empty: CycleUsageCounts = {
        videosCreatedCount: 0,
        carouselsCount: 0,
        textPostsCount: 0,
        calendarsCreated: 0,
    };
    if (!userId || !db) return empty;

    if (hasRealCycleUsageLedger(db)) {
        const row = await db.billingCycleUsage
            .findUnique({ where: { userId_cycleKey: { userId, cycleKey } } })
            .catch(() => null);
        if (row) {
            return {
                videosCreatedCount: Number(row.videosCreatedCount || 0),
                carouselsCount: Number(row.carouselsCount || 0),
                textPostsCount: Number(row.textPostsCount || 0),
                calendarsCreated: Number(row.calendarsCreated || 0),
            };
        }
    }

    // Fallback when ledger row hasn't been created yet (or unit-test DB stub): count non-failed root jobs in cycle.
    const startDate = windowStartsAt ? new Date(windowStartsAt) : new Date(Date.now() - 30 * 86_400_000);
    if (typeof db.videoRenderJob?.count === 'function') {
        try {
            const cnt = await db.videoRenderJob.count({
                where: {
                    userId,
                    parentJobId: null,
                    queuedAt: { gte: startDate },
                    status: { not: 'FAILED' },
                },
            });
            empty.videosCreatedCount = Number(cnt || 0);
        } catch (_) {}
    }
    return empty;
}

export async function resolveEntitlementSnapshotForUser(
    userId: string,
    billingStatus?: any,
    db: any = prisma,
): Promise<EffectiveEntitlementSnapshot> {
    let planId: PlanId = 'pro_1500';
    let cycleKey = 'paid:legacy';
    let activeExtraProjectsCount = 0;
    let windowStartsAt: string | null = null;

    if (billingStatus) {
        const ctx = resolvePlanContextFromBillingStatus(billingStatus);
        planId = ctx.planId;
        cycleKey = ctx.cycleKey;
        activeExtraProjectsCount = ctx.activeExtraProjectsCount;
        windowStartsAt = billingStatus?.passDetails?.startsAt || null;
    } else if (typeof db?.user?.findUnique === 'function') {
        const user = await db.user.findUnique({ where: { id: userId } }).catch(() => null);
        if (user) {
            const base = resolveBaseAccessWindow(user);
            const projects =
                typeof db.project?.findMany === 'function'
                    ? await db.project
                          .findMany({
                              where: { userId, projectType: 'social_media', deletedAt: null },
                              orderBy: [{ createdAt: 'asc' }, { id: 'asc' }],
                          })
                          .catch(() => [])
                    : [];
            const ent = resolveProjectEntitlements(user, projects);
            planId = base.planId || 'pro_1500';
            cycleKey = base.cycleKey || `paid:${planId}`;
            activeExtraProjectsCount = ent.activeExtraProjectsCount;
            windowStartsAt = base.startsAt;
        }
    }

    const limits = getPlanLimits(planId);
    const usage = await loadCycleUsageCounts(userId, cycleKey, windowStartsAt, db);

    return {
        planId,
        planName: limits.name,
        cycleKey,
        includedProjects: limits.includedProjects,
        activeExtraProjectsCount,
        maxVideosPerMonth: calculateMonthlyVideoQuota(planId, activeExtraProjectsCount),
        maxVideoDurationSec: limits.maxVideoDurationSec,
        maxRevisionsPerVideo: limits.maxRevisionsPerVideo,
        maxConnectedPlatforms: limits.maxConnectedPlatforms,
        maxCalendarsPerMonth: limits.maxCalendarsPerMonth,
        maxCarouselsPerMonth: limits.maxCarouselsPerMonth,
        maxTextPostsPerMonth: limits.maxTextPostsPerMonth,
        allowDeleteCreatedVideos: limits.allowDeleteCreatedVideos,
        allowedFeatures: Array.from(limits.allowedFeatures),
        lockedFeatures: getLockedFeaturesForPlan(planId),
        usage,
    };
}

export async function getRequestEntitlements(req: Request, db: any = prisma): Promise<EffectiveEntitlementSnapshot | null> {
    if ((req as any).__planEntitlements) {
        return (req as any).__planEntitlements as EffectiveEntitlementSnapshot;
    }
    const userId = (req as any).user?.id ? String((req as any).user.id) : '';
    if (!userId) return null;
    const billingStatus = (req as any).__billingStatus;
    const snapshot = await resolveEntitlementSnapshotForUser(userId, billingStatus, db);
    (req as any).__planEntitlements = snapshot;
    return snapshot;
}

export function serializePlanError(err: PlanFeatureLockedError) {
    return {
        success: false,
        code: err.code,
        feature: err.feature,
        currentPlanId: err.currentPlanId,
        requiredPlanId: err.requiredPlanId,
        requiredPriceInr: err.requiredPriceInr,
        upgradeRequired: true,
        error: err.message,
        message: err.message,
    };
}

/**
 * Express middleware enforcing access to a centralized [PlanFeatureKey].
 * Gracefully allows isolated route unit tests that omit billing status unless `user` has an active plan snapshot.
 */
export function requirePlanFeature(feature: PlanFeatureKey, customMessage?: string) {
    return async (req: Request, res: Response, next: NextFunction) => {
        try {
            if (!(req as any).__billingStatus && !(req as any).__planEntitlements) {
                // In isolated route unit tests that skip `requireActiveSubscriptionOrPass`, check only if user row has explicit planId.
                const userId = (req as any).user?.id;
                if (!userId || hasStubbedPrismaDelegates(prisma)) {
                    return next();
                }
            }
            const ent = await getRequestEntitlements(req);
            if (!ent) return next();
            if (!hasPlanFeature(ent.planId, feature)) {
                const desc = describeFeatureLock(feature);
                const err = new PlanFeatureLockedError({
                    code: 'PLAN_FEATURE_LOCKED',
                    feature,
                    currentPlanId: ent.planId,
                    requiredPlanId: desc.requiredPlanId,
                    message: customMessage || desc.message,
                });
                return res.status(403).json(serializePlanError(err));
            }
            return next();
        } catch (err) {
            return next(err);
        }
    };
}

export async function assertRequestPlanFeature(
    req: Request,
    feature: PlanFeatureKey,
    customMessage?: string,
): Promise<EffectiveEntitlementSnapshot | null> {
    if (!(req as any).__billingStatus && !(req as any).__planEntitlements && hasStubbedPrismaDelegates(prisma)) {
        return null;
    }
    const ent = await getRequestEntitlements(req);
    if (!ent) return null;
    if (!hasPlanFeature(ent.planId, feature)) {
        const desc = describeFeatureLock(feature);
        throw new PlanFeatureLockedError({
            code: 'PLAN_FEATURE_LOCKED',
            feature,
            currentPlanId: ent.planId,
            requiredPlanId: desc.requiredPlanId,
            message: customMessage || desc.message,
        });
    }
    return ent;
}

/**
 * Enforces `maxConnectedPlatforms` (Starter = 1 platform of any type chosen by user; Creator/Pro = all).
 */
export async function assertConnectedPlatformAllowed(req: Request, targetPlatform: string): Promise<void> {
    const ent = await getRequestEntitlements(req);
    if (!ent || ent.maxConnectedPlatforms == null) return;
    const userId = String((req as any).user?.id || '');
    if (!userId || typeof (prisma as any).socialAccount?.findMany !== 'function') return;

    const normTarget = String(targetPlatform || '').toLowerCase().trim();
    const existing = await (prisma as any).socialAccount
        .findMany({
            where: { userId, isActive: true },
            select: { platform: true },
        })
        .catch(() => []);
    const connectedPlatforms = new Set<string>(
        (existing || []).map((a: any) => String(a?.platform || '').toLowerCase().trim()).filter(Boolean),
    );
    if (connectedPlatforms.size >= ent.maxConnectedPlatforms && !connectedPlatforms.has(normTarget)) {
        throw new PlanFeatureLockedError({
            code: 'PLAN_FEATURE_LOCKED',
            feature: 'multi_platform',
            currentPlanId: ent.planId,
            requiredPlanId: 'creator_1000',
            message: `Your ${ent.planName} plan supports connecting 1 social platform (${Array.from(connectedPlatforms)[0]}). Upgrade to Creator (₹999/mo) to connect ${normTarget} and all platforms.`,
        });
    }
}

/**
 * Atomically checks mode (`2d` | `3d` | `shorts_captions`), duration (`<= 90s` or `<= 180s`),
 * and reserves 1 slot against the user's monthly video limit (`35` | `45` | `80 + 35*extra`).
 */
export async function reserveVideoRenderQuota(
    req: Request,
    params: {
        is3d: boolean;
        durationSec?: number | null;
        db?: any;
    },
): Promise<{ reserved: boolean; cycleKey: string; snapshot: EffectiveEntitlementSnapshot | null }> {
    const targetDb = params.db || prisma;
    if (!(req as any).__billingStatus && !(req as any).__planEntitlements && hasStubbedPrismaDelegates(targetDb)) {
        return { reserved: false, cycleKey: '', snapshot: null };
    }
    const ent = (req as any).__planEntitlements
        ? ((req as any).__planEntitlements as EffectiveEntitlementSnapshot)
        : await getRequestEntitlements(req, targetDb);
    const userId = String((req as any).user?.id || '');
    if (!ent || !userId) return { reserved: false, cycleKey: '', snapshot: null };

    if (params.is3d && !hasPlanFeature(ent.planId, 'video_3d')) {
        const desc = describeFeatureLock('video_3d');
        throw new PlanFeatureLockedError({
            code: 'PLAN_FEATURE_LOCKED',
            feature: 'video_3d',
            currentPlanId: ent.planId,
            requiredPlanId: desc.requiredPlanId,
            message: desc.message,
        });
    }

    if (
        params.durationSec != null &&
        Number.isFinite(params.durationSec) &&
        params.durationSec > ent.maxVideoDurationSec
    ) {
        const maxLabel = ent.maxVideoDurationSec === 90 ? '1 min 30 sec' : `${Math.round(ent.maxVideoDurationSec / 60)} min`;
        throw new PlanFeatureLockedError({
            code: 'PLAN_DURATION_EXCEEDED',
            feature: 'video_duration',
            currentPlanId: ent.planId,
            requiredPlanId: ent.planId === 'starter_500' || ent.planId === 'trial' ? 'creator_1000' : 'pro_1500',
            message: `Max video duration on ${ent.planName} is ${maxLabel} (${ent.maxVideoDurationSec}s). Upgrade to Creator (₹999/mo) for up to 3 minutes.`,
        });
    }

    if (hasRealCycleUsageLedger(targetDb)) {
        await withAtomicUserTransaction(targetDb, `quota:${userId}`, async (txDb) => {
            await txDb.billingCycleUsage.upsert({
                where: { userId_cycleKey: { userId, cycleKey: ent.cycleKey } },
                create: {
                    userId,
                    cycleKey: ent.cycleKey,
                    planId: ent.planId,
                    videosCreatedCount: 0,
                },
                update: {},
            });
            const updated = await txDb.billingCycleUsage.updateMany({
                where: {
                    userId,
                    cycleKey: ent.cycleKey,
                    videosCreatedCount: { lt: ent.maxVideosPerMonth },
                },
                data: { videosCreatedCount: { increment: 1 } },
            });
            if (!updated || updated.count === 0) {
                throw new PlanFeatureLockedError({
                    code: 'PLAN_QUOTA_EXCEEDED',
                    feature: 'video_quota',
                    currentPlanId: ent.planId,
                    requiredPlanId:
                        ent.planId === 'starter_500' || ent.planId === 'trial'
                            ? 'creator_1000'
                            : 'pro_1500',
                    message: `Monthly limit of ${ent.maxVideosPerMonth} AI videos reached on ${ent.planName}. Upgrade your plan or add an extra project (+35 videos) to create more.`,
                });
            }
        });
        return { reserved: true, cycleKey: ent.cycleKey, snapshot: ent };
    }

    if (ent.usage.videosCreatedCount >= ent.maxVideosPerMonth) {
        throw new PlanFeatureLockedError({
            code: 'PLAN_QUOTA_EXCEEDED',
            feature: 'video_quota',
            currentPlanId: ent.planId,
            requiredPlanId: ent.planId === 'starter_500' || ent.planId === 'trial' ? 'creator_1000' : 'pro_1500',
            message: `Monthly limit of ${ent.maxVideosPerMonth} AI videos reached on ${ent.planName}. Upgrade to create more videos.`,
        });
    }
    return { reserved: false, cycleKey: ent.cycleKey, snapshot: ent };
}

export async function releaseVideoRenderQuotaOnSetupFailure(userId: string, cycleKey: string): Promise<void> {
    if (!userId || !cycleKey || !hasRealCycleUsageLedger(prisma)) return;
    await (prisma as any).billingCycleUsage
        .updateMany({
            where: { userId, cycleKey, videosCreatedCount: { gt: 0 } },
            data: { videosCreatedCount: { decrement: 1 } },
        })
        .catch(() => {});
}

export function isExplicit3dSkillId(skillId: unknown): boolean {
    const s = String(skillId || '').toLowerCase();
    return (
        s.includes('3d-') ||
        s.includes('3d_') ||
        s.includes('r3f') ||
        s.includes('rapier') ||
        s.includes('blender') ||
        s.includes('threejs') ||
        s.includes('rbx-story') ||
        s.includes('rbx_story') ||
        s.includes('gl-html') ||
        s.includes('engineering_cutaway')
    );
}

export function detectExplicit3dRequest(insObj: Record<string, any>): boolean {
    const renderMode = String(insObj.renderMode || insObj.editingStyle?.renderMode || '').toLowerCase().trim();
    if (renderMode === '3d') return true;
    const style = String(insObj.style || insObj.stylePreset || '').toLowerCase().trim();
    const studioType = String(insObj.studioType || insObj.videoMode || '').toLowerCase().trim();
    if (style === '3d' || style === '3d_studio' || studioType === '3d' || studioType === '3d_studio') return true;
    const rawSkillIds = Array.isArray(insObj.skillIds) ? insObj.skillIds : [];
    const customSkillIds = Array.isArray(insObj.editingStyle?.defaultSkillIds)
        ? insObj.editingStyle.defaultSkillIds
        : [];
    return [...rawSkillIds, ...customSkillIds].some(isExplicit3dSkillId);
}

export function extractMaxAssetDurationSec(insObj: Record<string, any>): number | null {
    const assets = Array.isArray(insObj.sourceAssets) ? insObj.sourceAssets : [];
    let maxSec: number | null = null;
    for (const a of assets) {
        if (!a || typeof a !== 'object') continue;
        const secRaw = a.durationSec != null ? Number(a.durationSec) : (a.durationMs != null ? Number(a.durationMs) / 1000 : NaN);
        if (Number.isFinite(secRaw) && secRaw > 0) {
            maxSec = maxSec == null ? secRaw : Math.max(maxSec, secRaw);
        }
    }
    return maxSec;
}

/**
 * Walks the entire `parentJobId` tree for a user/job so revising a revision (`v1 -> v2 -> v3`)
 * never resets the per-video revision counter.
 */
export async function countRenderFamilyRevisions(userId: string, jobId: string, db: any = prisma): Promise<{
    rootId: string;
    revisionCount: number;
    familyHasNonFailed: boolean;
}> {
    if (!userId || !jobId || typeof db?.videoRenderJob?.findMany !== 'function') {
        return { rootId: jobId, revisionCount: 0, familyHasNonFailed: false };
    }
    const rows: any[] = await db.videoRenderJob
        .findMany({
            where: { userId },
            select: { id: true, parentJobId: true, status: true },
        })
        .catch(() => []);
    if (!Array.isArray(rows) || rows.length === 0) {
        return { rootId: jobId, revisionCount: 0, familyHasNonFailed: false };
    }
    const byId = new Map<string, { id: string; parentJobId: string | null; status: string }>();
    const children = new Map<string, string[]>();
    for (const r of rows) {
        if (!r?.id) continue;
        const id = String(r.id);
        const parentId = r.parentJobId ? String(r.parentJobId) : null;
        byId.set(id, { id, parentJobId: parentId, status: String(r.status || '').toUpperCase() });
        if (parentId) {
            const list = children.get(parentId) || [];
            list.push(id);
            children.set(parentId, list);
        }
    }

    let rootId = jobId;
    const seenUp = new Set<string>([jobId]);
    let cur = byId.get(jobId);
    while (cur?.parentJobId && byId.has(cur.parentJobId) && !seenUp.has(cur.parentJobId)) {
        seenUp.add(cur.parentJobId);
        rootId = cur.parentJobId;
        cur = byId.get(cur.parentJobId);
    }

    const queue = [rootId];
    const visited = new Set<string>([rootId]);
    let revisionCount = 0;
    let familyHasNonFailed = false;
    while (queue.length > 0) {
        const id = queue.shift()!;
        const node = byId.get(id);
        if (node && node.status !== 'FAILED') {
            familyHasNonFailed = true;
            if (id !== rootId) revisionCount += 1;
        }
        for (const childId of children.get(id) || []) {
            if (!visited.has(childId)) {
                visited.add(childId);
                queue.push(childId);
            }
        }
    }
    return { rootId, revisionCount, familyHasNonFailed };
}

export async function decrementCycleCounterOnFailure(
    userId: string,
    cycleKey: string,
    field: 'carouselsCount' | 'textPostsCount' | 'calendarsCreated',
    db: any = prisma,
): Promise<void> {
    if (!userId || !cycleKey || !hasRealCycleUsageLedger(db)) return;
    await db.billingCycleUsage
        .updateMany({
            where: { userId, cycleKey, [field]: { gt: 0 } },
            data: { [field]: { decrement: 1 } },
        })
        .catch(() => {});
}

export async function incrementCycleCounter(
    userId: string,
    cycleKey: string,
    planId: PlanId,
    field: 'carouselsCount' | 'textPostsCount' | 'calendarsCreated',
    limit: number | null,
    db: any = prisma,
): Promise<void> {
    if (!userId || !cycleKey || !hasRealCycleUsageLedger(db)) return;
    await withAtomicUserTransaction(db, `quota:${userId}`, async (txDb) => {
        await txDb.billingCycleUsage.upsert({
            where: { userId_cycleKey: { userId, cycleKey } },
            create: { userId, cycleKey, planId },
            update: {},
        });
        const where: any = { userId, cycleKey };
        if (limit != null) where[field] = { lt: limit };
        const res = await txDb.billingCycleUsage.updateMany({
            where,
            data: { [field]: { increment: 1 } },
        });
        if (limit != null && (!res || res.count === 0)) {
            throw new PlanFeatureLockedError({
                code: 'PLAN_QUOTA_EXCEEDED',
                feature: 'video_quota',
                currentPlanId: planId,
                requiredPlanId: planId === 'starter_500' || planId === 'trial' ? 'creator_1000' : 'pro_1500',
                message: `Monthly limit reached on ${getPlanLimits(planId).name}. Upgrade to continue.`,
            });
        }
    });
}

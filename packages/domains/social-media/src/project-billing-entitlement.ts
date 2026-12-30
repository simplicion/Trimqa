import { cacheSetJson, getNamespaceVersion, getOrSetCacheJson, getSharedCacheAdapter, prisma as defaultPrisma } from '@workspace/db';

export const MONTHLY_PRICE_INR = 1499;
export const DAILY_BASE_DAYS = 28;
export const DAILY_RATE_INR = Math.round(MONTHLY_PRICE_INR / DAILY_BASE_DAYS); // ₹54/day

export const BASE_INCLUDED_PROJECTS = 2;
export const EXTRA_PROJECT_PRICE_INR = 650;
export const EXTRA_PROJECT_DAYS = 30;

export function calculatePlanAmountInr(type: 'monthly' | 'recharge', days: number): number {
    if (type === 'monthly' || days >= DAILY_BASE_DAYS) return MONTHLY_PRICE_INR;
    return Math.max(DAILY_RATE_INR, Math.round((Math.max(1, days) * MONTHLY_PRICE_INR) / DAILY_BASE_DAYS));
}

export function calculateExtraProjectsAmountInr(count: number): number {
    const safeCount = Number.isFinite(count) ? Math.max(1, Math.floor(count)) : 1;
    return safeCount * EXTRA_PROJECT_PRICE_INR;
}

export function parseBillingMetadata(raw: any): Record<string, any> {
    let meta = raw || {};
    for (let i = 0; i < 2; i++) {
        if (typeof meta === 'string') {
            try {
                meta = JSON.parse(meta);
            } catch {
                return {};
            }
        }
    }
    return meta && typeof meta === 'object' ? meta : {};
}

export interface UnclaimedExtraSlot {
    id: string;
    sessionId: string;
    expiresAt: string;
    grantedAt: string;
    amountInr: number;
}

export type ProjectBillingPauseReason = 'BASE_PLAN_EXPIRED' | 'EXTRA_PROJECT_UNPAID' | null;

export interface ProjectBillingSummary {
    projectId: string;
    name: string;
    slotIndex: number;
    slotKind: 'base' | 'extra';
    status: 'active' | 'paused';
    isActive: boolean;
    isPaused: boolean;
    pauseReason: ProjectBillingPauseReason;
    extraAccessExpiresAt: string | null;
    monthlyPriceInr: number;
    canSelectForPayment: boolean;
}

export interface BaseAccessWindow {
    canAccess: boolean;
    isTrial: boolean;
    hasActivePlan: boolean;
    expiresAt: string | null;
}

export interface ResolvedProjectEntitlements {
    baseAccess: BaseAccessWindow;
    ordered: ProjectBillingSummary[];
    byProjectId: Map<string, ProjectBillingSummary>;
    unclaimedExtraSlots: UnclaimedExtraSlot[];
    unclaimedExtraSlotsCount: number;
    pausedExtraProjectsCount: number;
    activeExtraProjectsCount: number;
    totalReactivateAllInr: number;
}

export class ProjectPausedBillingError extends Error {
    status = 402;
    statusCode = 402;
    code = 'PROJECT_PAUSED_BILLING';
    details: {
        projectId: string;
        projectName: string;
        pauseReason: ProjectBillingPauseReason;
        reactivatePriceInr: number;
    };

    constructor(summary: Pick<ProjectBillingSummary, 'projectId' | 'name' | 'pauseReason'>) {
        const msg =
            summary.pauseReason === 'BASE_PLAN_EXPIRED'
                ? `Project "${summary.name}" is paused because your base plan has expired. Renew your base plan to resume.`
                : `Project "${summary.name}" is paused. Pay ₹${EXTRA_PROJECT_PRICE_INR}/month to reactivate this project.`;
        super(msg);
        this.name = 'ProjectPausedBillingError';
        this.details = {
            projectId: summary.projectId,
            projectName: summary.name,
            pauseReason: summary.pauseReason,
            reactivatePriceInr: EXTRA_PROJECT_PRICE_INR,
        };
    }
}

export function resolveBaseAccessWindow(user: any, nowMs: number = Date.now()): BaseAccessWindow {
    const metadata = parseBillingMetadata(user?.billingMetadata);
    const pass = metadata.creatorPass;

    if (pass?.expiresAt) {
        const expMs = new Date(pass.expiresAt).getTime();
        if (Number.isFinite(expMs) && expMs > nowMs) {
            return {
                canAccess: true,
                isTrial: false,
                hasActivePlan: true,
                expiresAt: new Date(expMs).toISOString(),
            };
        }
    }

    if (user?.trialEndDate) {
        const trialMs = new Date(user.trialEndDate).getTime();
        if (Number.isFinite(trialMs) && trialMs > nowMs) {
            return {
                canAccess: true,
                isTrial: true,
                hasActivePlan: false,
                expiresAt: new Date(trialMs).toISOString(),
            };
        }
    }

    return {
        canAccess: false,
        isTrial: false,
        hasActivePlan: false,
        expiresAt: null,
    };
}

export function getActiveUnclaimedExtraSlots(user: any, nowMs: number = Date.now()): UnclaimedExtraSlot[] {
    const metadata = parseBillingMetadata(user?.billingMetadata);
    const raw = Array.isArray(metadata.unclaimedExtraSlots) ? metadata.unclaimedExtraSlots : [];
    return raw.filter((slot: any) => {
        if (!slot || !slot.expiresAt) return false;
        const expMs = new Date(slot.expiresAt).getTime();
        return Number.isFinite(expMs) && expMs > nowMs;
    });
}

export function resolveProjectEntitlements(
    user: any,
    projects: Array<any>,
    nowMs: number = Date.now()
): ResolvedProjectEntitlements {
    const baseAccess = resolveBaseAccessWindow(user, nowMs);
    const unclaimedExtraSlots = getActiveUnclaimedExtraSlots(user, nowMs);

    const nonDeleted = (Array.isArray(projects) ? projects : [])
        .filter((p) => p && !p.deletedAt)
        .slice()
        .sort((a, b) => {
            const ta = a?.createdAt ? new Date(a.createdAt).getTime() : 0;
            const tb = b?.createdAt ? new Date(b.createdAt).getTime() : 0;
            if (ta !== tb) return ta - tb;
            return String(a?.id || '').localeCompare(String(b?.id || ''));
        });

    const ordered: ProjectBillingSummary[] = [];
    const byProjectId = new Map<string, ProjectBillingSummary>();
    let pausedExtraProjectsCount = 0;
    let activeExtraProjectsCount = 0;

    nonDeleted.forEach((project, idx) => {
        const slotKind: 'base' | 'extra' = idx < BASE_INCLUDED_PROJECTS ? 'base' : 'extra';
        const extraExpMs = project.extraAccessExpiresAt ? new Date(project.extraAccessExpiresAt).getTime() : 0;
        const hasValidExtraAccess = Number.isFinite(extraExpMs) && extraExpMs > nowMs;

        let isActive: boolean;
        let pauseReason: ProjectBillingPauseReason = null;

        if (slotKind === 'base') {
            isActive = baseAccess.canAccess;
            pauseReason = isActive ? null : 'BASE_PLAN_EXPIRED';
        } else {
            isActive = baseAccess.canAccess && hasValidExtraAccess;
            if (!isActive) {
                pauseReason = !baseAccess.canAccess ? 'BASE_PLAN_EXPIRED' : 'EXTRA_PROJECT_UNPAID';
            }
            if (isActive) activeExtraProjectsCount += 1;
            else pausedExtraProjectsCount += 1;
        }

        const summary: ProjectBillingSummary = {
            projectId: String(project.id),
            name: String(project.name || 'Untitled Project'),
            slotIndex: idx,
            slotKind,
            status: isActive ? 'active' : 'paused',
            isActive,
            isPaused: !isActive,
            pauseReason,
            extraAccessExpiresAt: hasValidExtraAccess ? new Date(extraExpMs).toISOString() : null,
            monthlyPriceInr: slotKind === 'base' ? 0 : EXTRA_PROJECT_PRICE_INR,
            canSelectForPayment: slotKind === 'extra' && !hasValidExtraAccess,
        };

        ordered.push(summary);
        byProjectId.set(summary.projectId, summary);
    });

    return {
        baseAccess,
        ordered,
        byProjectId,
        unclaimedExtraSlots,
        unclaimedExtraSlotsCount: unclaimedExtraSlots.length,
        pausedExtraProjectsCount,
        activeExtraProjectsCount,
        totalReactivateAllInr: pausedExtraProjectsCount * EXTRA_PROJECT_PRICE_INR,
    };
}

/**
 * Cached resolver for project billing entitlements using the `billing:<userId>` namespace
 * bumped automatically on every project/billing mutation.
 * Falls back cleanly to direct resolution when passed an isolated mock `db` or custom clock.
 */
export async function getCachedProjectEntitlements(
    db: any,
    userId: string | undefined | null,
    nowMs: number = Date.now()
): Promise<ResolvedProjectEntitlements | null> {
    if (!db || !userId) return null;
    if (typeof db.user?.findUnique !== 'function' || typeof db.project?.findMany !== 'function') {
        return null;
    }

    const loadDirect = async () => {
        const [user, projects] = await Promise.all([
            db.user.findUnique({ where: { id: String(userId) } }),
            db.project.findMany({
                where: { userId: String(userId), deletedAt: null },
                orderBy: [{ createdAt: 'asc' }, { id: 'asc' }],
            }),
        ]);
        if (!user) return null;
        return resolveProjectEntitlements(user, projects, nowMs);
    };

    const isDefaultDbAndClock = db === defaultPrisma && Math.abs(nowMs - Date.now()) < 5000;
    if (!isDefaultDbAndClock) {
        return loadDirect();
    }

    const ver = await getNamespaceVersion(`billing:${userId}`).catch(() => '1');
    const cached = await getOrSetCacheJson<{
        baseAccess: BaseAccessWindow;
        ordered: ProjectBillingSummary[];
        unclaimedExtraSlots: UnclaimedExtraSlot[];
        unclaimedExtraSlotsCount: number;
        pausedExtraProjectsCount: number;
        activeExtraProjectsCount: number;
        totalReactivateAllInr: number;
    } | null>(
        `billing:entitlements:v${ver}:${userId}`,
        20,
        async () => {
            const res = await loadDirect();
            if (!res) return null;
            return {
                baseAccess: res.baseAccess,
                ordered: res.ordered,
                unclaimedExtraSlots: res.unclaimedExtraSlots,
                unclaimedExtraSlotsCount: res.unclaimedExtraSlotsCount,
                pausedExtraProjectsCount: res.pausedExtraProjectsCount,
                activeExtraProjectsCount: res.activeExtraProjectsCount,
                totalReactivateAllInr: res.totalReactivateAllInr,
            };
        },
        { l1CapSec: 5 },
    );

    if (!cached) return null;
    const byProjectId = new Map<string, ProjectBillingSummary>();
    for (const s of cached.ordered) {
        byProjectId.set(s.projectId, s);
    }
    return {
        ...cached,
        byProjectId,
    };
}

/**
 * Populates the shared `billing:entitlements` cache directly from an already-computed
 * `ResolvedProjectEntitlements` result (eliminating duplicate user/project DB reads after `getBillingStatus`).
 */
export async function warmCachedProjectEntitlements(
    userId: string,
    resolved: ResolvedProjectEntitlements,
    ver?: string,
): Promise<void> {
    if (!userId || !resolved) return;
    const hasAdapter = Boolean(getSharedCacheAdapter());
    const inTestWithoutCache =
        !hasAdapter &&
        process.env.ENABLE_TEST_CACHE !== '1' &&
        (process.env.NODE_ENV === 'test' || process.execArgv.includes('--test'));
    if (inTestWithoutCache) return;

    const nsVer = ver || (await getNamespaceVersion(`billing:${userId}`).catch(() => '1'));
    await cacheSetJson(
        `billing:entitlements:v${nsVer}:${userId}`,
        {
            baseAccess: resolved.baseAccess,
            ordered: resolved.ordered,
            unclaimedExtraSlots: resolved.unclaimedExtraSlots,
            unclaimedExtraSlotsCount: resolved.unclaimedExtraSlotsCount,
            pausedExtraProjectsCount: resolved.pausedExtraProjectsCount,
            activeExtraProjectsCount: resolved.activeExtraProjectsCount,
            totalReactivateAllInr: resolved.totalReactivateAllInr,
        },
        20,
        5,
    ).catch(() => {});
}

/**
 * Verifies that `projectId` belongs to an active (non-paused) billing slot for `userId`.
 * Gracefully no-ops in stripped unit-test DB stubs that lack `user.findUnique` or `project.findMany`.
 */
export async function assertProjectActiveForBilling(
    db: any,
    userId: string | undefined | null,
    projectId: string | undefined | null,
    nowMs: number = Date.now()
): Promise<ProjectBillingSummary | null> {
    if (!db || !userId || !projectId) return null;
    const entitlements = await getCachedProjectEntitlements(db, userId, nowMs);
    if (!entitlements) return null;

    const summary = entitlements.byProjectId.get(String(projectId));
    if (!summary) return null;

    if (summary.isPaused) {
        throw new ProjectPausedBillingError(summary);
    }

    return summary;
}

export interface ReleaseSlotResult {
    restoredExtraSlot: boolean;
    slotExpiresAt: string | null;
    releasedFromProjectId: string | null;
}

/**
 * Releases any unexpired 30-day paid extra project slot freed by deleting `projectId`
 * back into `User.billingMetadata.unclaimedExtraSlots` without extending its original expiry:
 * 1) If `projectId` itself carried an active paid extra slot (`extraAccessExpiresAt > nowMs`),
 *    that slot is returned directly so the user can recreate another project on the same paid slot.
 * 2) If `projectId` occupied a Base slot (`slotIndex < BASE_INCLUDED_PROJECTS`), any remaining
 *    project promoted into the vacated Base slot (`newIdx < BASE_INCLUDED_PROJECTS`) that still
 *    holds an unexpired paid `extraAccessExpiresAt > nowMs` transfers its now-redundant paid slot
 *    back into `unclaimedExtraSlots` (and becomes `billingSlotType = 'base'`).
 */
export async function releaseProjectBillingSlotOnDelete(
    db: any,
    userId: string,
    projectId: string,
    nowMs: number = Date.now()
): Promise<ReleaseSlotResult> {
    if (!db || !userId || !projectId) {
        return { restoredExtraSlot: false, slotExpiresAt: null, releasedFromProjectId: null };
    }
    if (typeof db.project?.findMany !== 'function' || typeof db.user?.findUnique !== 'function' || typeof db.user?.update !== 'function') {
        return { restoredExtraSlot: false, slotExpiresAt: null, releasedFromProjectId: null };
    }

    const activeProjects: any[] = await db.project.findMany({
        where: { userId: String(userId), deletedAt: null },
        orderBy: [{ createdAt: 'asc' }, { id: 'asc' }],
    });

    const ordered = (Array.isArray(activeProjects) ? activeProjects : [])
        .filter((p) => p && !p.deletedAt)
        .slice()
        .sort((a, b) => {
            const ta = a?.createdAt ? new Date(a.createdAt).getTime() : 0;
            const tb = b?.createdAt ? new Date(b.createdAt).getTime() : 0;
            if (ta !== tb) return ta - tb;
            return String(a?.id || '').localeCompare(String(b?.id || ''));
        });

    const deletedIdx = ordered.findIndex((p) => String(p.id) === String(projectId));
    if (deletedIdx < 0) {
        return { restoredExtraSlot: false, slotExpiresAt: null, releasedFromProjectId: null };
    }

    const deletedProject = ordered[deletedIdx];
    const deletedExpMs = deletedProject.extraAccessExpiresAt
        ? new Date(deletedProject.extraAccessExpiresAt).getTime()
        : 0;

    let slotOwner: any = null;
    let slotExpMs = 0;

    if (Number.isFinite(deletedExpMs) && deletedExpMs > nowMs) {
        slotOwner = deletedProject;
        slotExpMs = deletedExpMs;
    } else if (deletedIdx < BASE_INCLUDED_PROJECTS) {
        const remaining = ordered.filter((p) => String(p.id) !== String(projectId));
        for (const candidate of remaining.slice(0, BASE_INCLUDED_PROJECTS)) {
            const candExpMs = candidate?.extraAccessExpiresAt
                ? new Date(candidate.extraAccessExpiresAt).getTime()
                : 0;
            if (Number.isFinite(candExpMs) && candExpMs > nowMs) {
                slotOwner = candidate;
                slotExpMs = candExpMs;
                break;
            }
        }
    }

    if (!slotOwner || !Number.isFinite(slotExpMs) || slotExpMs <= nowMs) {
        return { restoredExtraSlot: false, slotExpiresAt: null, releasedFromProjectId: null };
    }

    const userRow = await db.user.findUnique({
        where: { id: String(userId) },
        select: { id: true, billingMetadata: true },
    });
    if (!userRow) {
        return { restoredExtraSlot: false, slotExpiresAt: null, releasedFromProjectId: null };
    }

    const expiresAtIso = new Date(slotExpMs).toISOString();
    const grantedAtIso = slotOwner.createdAt
        ? new Date(slotOwner.createdAt).toISOString()
        : new Date(nowMs).toISOString();
    const sessionToken = String(slotOwner.lastPaidSessionId || `restored_${slotOwner.id}`);
    const restoredId = `restored_${projectId}_${slotOwner.id}`;

    const meta = parseBillingMetadata(userRow.billingMetadata);
    const activeExisting = getActiveUnclaimedExtraSlots({ billingMetadata: meta }, nowMs);
    const alreadyPresent = activeExisting.some(
        (s) => s.id === restoredId || (s.id === `restored_${slotOwner.id}` && s.expiresAt === expiresAtIso)
    );

    if (!alreadyPresent) {
        await db.user.update({
            where: { id: String(userId) },
            data: {
                billingMetadata: {
                    ...meta,
                    unclaimedExtraSlots: [
                        ...activeExisting,
                        {
                            id: restoredId,
                            sessionId: sessionToken,
                            expiresAt: expiresAtIso,
                            grantedAt: grantedAtIso,
                            amountInr: EXTRA_PROJECT_PRICE_INR,
                        },
                    ],
                },
            },
        });
    }

    // Clear the transferred/released slot off the source project so retries never double-release it.
    if (typeof db.project?.update === 'function') {
        const isPromotedRemaining = String(slotOwner.id) !== String(projectId);
        await db.project
            .update({
                where: { id: String(slotOwner.id) },
                data: {
                    extraAccessExpiresAt: null,
                    lastPaidSessionId: null,
                    ...(isPromotedRemaining ? { billingSlotType: 'base' } : {}),
                },
            })
            .catch(() => {});
    }

    return {
        restoredExtraSlot: true,
        slotExpiresAt: expiresAtIso,
        releasedFromProjectId: String(slotOwner.id),
    };
}

export class TrialChannelAlreadyUsedError extends Error {
    status = 403;
    statusCode = 403;
    code = 'TRIAL_CHANNEL_ALREADY_USED';
    platform: string;

    constructor(platform: string) {
        super(
            `This ${platform} channel has already been used for a free trial on another Trimqa account. Subscribe to connect it.`
        );
        this.name = 'TrialChannelAlreadyUsedError';
        this.platform = platform;
    }
}

/**
 * Prevents connecting a social channel that already consumed a 3-day free trial on a different Trimqa account.
 * Paid subscribers (non-trial) are never blocked. Gracefully no-ops in stripped unit-test DB stubs.
 */
export async function assertAndRecordTrialChannelClaim(
    db: any,
    userId: string,
    platform: string,
    platformAccountId: string,
    nowMs: number = Date.now()
): Promise<void> {
    if (!db || !userId || !platform || !platformAccountId) return;
    if (typeof db.user?.findUnique !== 'function' || typeof db.trialChannelClaim?.findUnique !== 'function') {
        return;
    }

    const user = await db.user.findUnique({ where: { id: String(userId) } });
    if (!user) return;

    const baseAccess = resolveBaseAccessWindow(user, nowMs);
    if (!baseAccess.isTrial || baseAccess.hasActivePlan) {
        return;
    }

    const normPlatform = String(platform).toLowerCase().trim();
    const normAccountId = String(platformAccountId).trim();
    const whereUnique = {
        platform_platformAccountId: { platform: normPlatform, platformAccountId: normAccountId },
    };

    const existing = await db.trialChannelClaim.findUnique({ where: whereUnique });
    if (existing && String(existing.firstUserId) !== String(userId)) {
        throw new TrialChannelAlreadyUsedError(normPlatform);
    }

    if (!existing && typeof db.trialChannelClaim.create === 'function') {
        try {
            await db.trialChannelClaim.create({
                data: {
                    platform: normPlatform,
                    platformAccountId: normAccountId,
                    firstUserId: String(userId),
                },
            });
        } catch {
            const raceWinner = await db.trialChannelClaim.findUnique({ where: whereUnique });
            if (raceWinner && String(raceWinner.firstUserId) !== String(userId)) {
                throw new TrialChannelAlreadyUsedError(normPlatform);
            }
        }
    }
}


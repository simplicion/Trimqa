import crypto from 'crypto';
import {
    prisma,
    bumpNamespaceVersion,
    cacheGetRaw,
    cacheSetRaw,
    getNamespaceVersion,
    getOrSetCacheJson,
    hasStubbedPrismaDelegates,
    withAtomicUserTransaction,
} from '@workspace/db';
import { invalidateCanonicalUserCache, resolveCanonicalUser } from '../../../../services/identity/canonical-user';
import { NotificationService } from '../../../../services/notifications/notification.service';
import {
    BASE_INCLUDED_PROJECTS,
    DAILY_BASE_DAYS,
    DAILY_RATE_INR,
    EXTRA_PROJECT_DAYS,
    EXTRA_PROJECT_PRICE_INR,
    MONTHLY_PRICE_INR,
    PlanFeatureLockedError,
    TRIMQA_PLAN_CATALOG,
    buildPlanEntitlementsSummary,
    calculateExtraProjectsAmountInr,
    calculatePlanAmountInr,
    getExternalPlanMeta,
    isValidPaidPlanId,
    normalizePaidPlanId,
    parseBillingMetadata,
    resolveProjectEntitlements,
    warmCachedProjectEntitlements,
    type PaidPlanId,
    type PlanEntitlementsSummary,
    type PlanId,
    type ProjectBillingSummary,
    type UnclaimedExtraSlot,
} from '@workspace/social-media';

export {
    BASE_INCLUDED_PROJECTS,
    DAILY_BASE_DAYS,
    DAILY_RATE_INR,
    EXTRA_PROJECT_DAYS,
    EXTRA_PROJECT_PRICE_INR,
    MONTHLY_PRICE_INR,
    calculateExtraProjectsAmountInr,
    calculatePlanAmountInr,
};

export type CheckoutKind = 'base' | 'extra_projects' | 'new_extra_slot' | 'base_and_extra';

export interface SocialBillingStatus {
    canAccess: boolean;
    isTrial: boolean;
    trialDaysRemaining: number;
    trialSecondsRemaining?: number;
    remainingLabel?: string;
    serverNow?: string;
    trialEndDate: string | null;
    hasActiveSubscription: boolean;
    hasActivePass: boolean;
    passDaysRemaining: number;
    hoursRemaining: number;
    subscriptionEndDate: string | null;
    planId: PlanId | null;
    planName: string | null;
    dailyRate: number;
    monthlyRate: number;
    entitlements?: PlanEntitlementsSummary;
    baseIncludedProjects: number;
    extraProjectPriceInr: number;
    unclaimedExtraSlotsCount: number;
    unclaimedExtraSlots: UnclaimedExtraSlot[];
    pausedExtraProjectsCount: number;
    activeExtraProjectsCount: number;
    totalReactivateAllInr: number;
    projectsBilling: ProjectBillingSummary[];
    welcomeTourSeen?: boolean;
    lockReason?: string;
    message?: string;
    cancelAtPeriodEnd?: boolean;
    cancelledAt?: string | null;
    refundPolicy?: 'no_refund';
    autoPayEnabled?: boolean;
    subscriptionStatus?: string | null;
    nextBillingDate?: string | null;
    nextBillingAmountInr?: number | null;
    remoteSubscriptionId?: string | null;
    razorpaySubscriptionId?: string | null;
    hasUsedTrial?: boolean;
    passDetails?: {
        type: 'monthly' | 'recharge';
        planId?: PaidPlanId;
        days: number;
        startsAt: string;
        expiresAt: string;
        hoursRemaining: number;
        cancelAtPeriodEnd?: boolean;
        cancelledAt?: string | null;
        isAutopayTrial?: boolean;
        autoPayEnabled?: boolean;
        recurringAmountInr?: number;
        nextBillingDate?: string | null;
    } | null;
}

function formatRemainingDuration(msRemaining: number): string {
    const safeMs = Math.max(0, msRemaining);
    const totalSeconds = Math.floor(safeMs / 1000);
    const days = Math.floor(totalSeconds / 86400);
    const hours = Math.floor((totalSeconds % 86400) / 3600);
    const minutes = Math.floor((totalSeconds % 3600) / 60);
    const seconds = totalSeconds % 60;
    if (days > 0) {
        return hours > 0 ? `${days}d ${hours}h left` : `${days}d left`;
    }
    if (hours > 0) {
        return minutes > 0 ? `${hours}h ${minutes}m left` : `${hours}h left`;
    }
    if (minutes > 0) {
        return `${minutes}m left`;
    }
    return `${Math.max(1, seconds)}s left`;
}

function hasRealSettledLedger(txDb: any): boolean {
    if (!txDb?.billingSettledSession || typeof txDb.billingSettledSession.create !== 'function') return false;
    // When unit tests stub prisma.user/project in-memory without stubbing billingSettledSession,
    // avoid hitting unreachable external RDS via the unstubbed delegate.
    if (hasStubbedPrismaDelegates(txDb) && !('_modelName' in txDb.billingSettledSession) && Object.getPrototypeOf(txDb.billingSettledSession) !== Object.prototype) {
        return false;
    }
    return true;
}

async function isSessionAlreadySettled(txDb: any, sessionId?: string, userId?: string): Promise<boolean> {
    if (!sessionId) return false;
    const scope = userId ? `${userId}:` : '';
    const redisHit = await cacheGetRaw(`bill:settled:v2:${scope}${sessionId}`);
    if (redisHit === '1') return true;
    if (hasRealSettledLedger(txDb)) {
        const existing = await txDb.billingSettledSession.findUnique({ where: { sessionId }, select: { id: true } }).catch(() => null);
        if (existing) {
            await cacheSetRaw(`bill:settled:v2:${scope}${sessionId}`, '1', 365 * 24 * 3600, 60);
            return true;
        }
    }
    return false;
}

async function recordSettledSession(
    txDb: any,
    params: { sessionId?: string; userId: string; checkoutKind: string; amountInr: number; metadata?: any },
): Promise<'recorded' | 'duplicate'> {
    if (!params.sessionId) return 'recorded';
    const cacheKey = `bill:settled:v2:${params.userId}:${params.sessionId}`;
    if (hasRealSettledLedger(txDb)) {
        try {
            await txDb.billingSettledSession.create({
                data: {
                    sessionId: params.sessionId,
                    userId: params.userId,
                    checkoutKind: params.checkoutKind,
                    amountInr: Math.max(0, Math.round(Number(params.amountInr || 0))),
                    metadata: params.metadata || {},
                },
            });
        } catch (err: any) {
            if (err?.code === 'P2002') {
                await cacheSetRaw(cacheKey, '1', 365 * 24 * 3600, 60);
                return 'duplicate';
            }
        }
    }
    await cacheSetRaw(cacheKey, '1', 365 * 24 * 3600, 60);
    return 'recorded';
}

export class SocialBillingService {
    private static async resolveUser(userId?: string, userEmail?: string, opts?: { fresh?: boolean }): Promise<any> {
        const db = prisma as any;
        try {
            const found = await resolveCanonicalUser({
                userId,
                email: userEmail,
                createIfMissing: Boolean(userId || userEmail),
                skipCache: opts?.fresh !== false,
            }, db);
            if (found) return found;
        } catch (_) {}

        const fallbackId = userId && userId !== 'undefined' && userId !== 'null' ? String(userId) : 'creator_user';
        return {
            id: fallbackId,
            email: userEmail || `${fallbackId}@180workspace.com`,
            role: 'user',
            billingMetadata: {},
        };
    }

    private static unwrapRemoteSessionPayload(raw: any): any {
        if (!raw || typeof raw !== 'object') return {};
        return raw.session && typeof raw.session === 'object'
            ? { ...raw, ...raw.session }
            : raw.data && typeof raw.data === 'object'
              ? { ...raw, ...raw.data }
              : raw;
    }

    private static isRemoteSessionPaid(data: any): boolean {
        if (!data || typeof data !== 'object') return false;
        const flat = this.unwrapRemoteSessionPayload(data);
        if (data.isPaid === true || flat.isPaid === true || flat.paid === true) return true;
        const state = String(
            flat.status ||
                flat.paymentStatus ||
                flat.payment_status ||
                flat.subscriptionStatus ||
                data.status ||
                data.paymentStatus ||
                data.subscriptionStatus ||
                ''
        ).toLowerCase();
        return ['paid', 'completed', 'succeeded', 'active', 'captured', 'settled', 'verified', 'trialing', 'authenticated'].includes(state);
    }

    private static get180PayCredentials() {
        return {
            identityServer: (process.env.IDENTITY_SERVER_URL || 'https://api.180core.cloud').replace(/\/+$/, ''),
            payPortalUrl: (process.env.ONE_EIGHTY_PAY_URL || 'https://pay.vaishora.com').replace(/\/+$/, ''),
            clientId: process.env['180_CLIENT_ID'] || process.env.ONE_EIGHTY_CLIENT_ID || '',
            clientSecret: process.env['180_CLIENT_SECRET'] || process.env.ONE_EIGHTY_CLIENT_SECRET || '',
        };
    }

    private static async cacheSubscriptionUserLink(
        userId: string,
        remoteSubscriptionId?: string | null,
        razorpaySubscriptionId?: string | null
    ) {
        if (!userId) return;
        const ops: Array<Promise<any>> = [];
        if (remoteSubscriptionId) {
            ops.push(cacheSetRaw(`sub:user:remote:${remoteSubscriptionId}`, String(userId), 400 * 86400, 3600));
        }
        if (razorpaySubscriptionId) {
            ops.push(cacheSetRaw(`sub:user:rzp:${razorpaySubscriptionId}`, String(userId), 400 * 86400, 3600));
        }
        if (ops.length > 0) await Promise.all(ops).catch(() => {});
    }

    private static async resolveUserForWebhook(
        targetUserId?: string,
        targetEmail?: string,
        remoteSubscriptionId?: string,
        razorpaySubscriptionId?: string
    ): Promise<any | null> {
        if (targetUserId || targetEmail) {
            return this.resolveUser(targetUserId || String(targetEmail), targetEmail);
        }
        let cachedUid: string | null = null;
        if (remoteSubscriptionId) {
            cachedUid = await cacheGetRaw(`sub:user:remote:${remoteSubscriptionId}`);
        }
        if (!cachedUid && razorpaySubscriptionId) {
            cachedUid = await cacheGetRaw(`sub:user:rzp:${razorpaySubscriptionId}`);
        }
        if (cachedUid) {
            return this.resolveUser(cachedUid);
        }
        // Fallback DB lookup in case Redis was flushed or in-memory test DB is used without cache warm
        const db = prisma as any;
        if (typeof db?.user?.findMany === 'function' && (remoteSubscriptionId || razorpaySubscriptionId)) {
            const candidates = await db.user.findMany({ take: 250 }).catch(() => []);
            for (const u of candidates || []) {
                const m = parseBillingMetadata(u?.billingMetadata);
                const cp = m?.creatorPass;
                if (!cp) continue;
                if (
                    (remoteSubscriptionId && (cp.remoteSubscriptionId === remoteSubscriptionId || cp.subscriptionId === remoteSubscriptionId)) ||
                    (razorpaySubscriptionId && cp.razorpaySubscriptionId === razorpaySubscriptionId)
                ) {
                    await this.cacheSubscriptionUserLink(String(u.id), cp.remoteSubscriptionId || cp.subscriptionId, cp.razorpaySubscriptionId);
                    return u;
                }
            }
        }
        return null;
    }

    private static async syncRemoteSubscriptionIfExpired(user: any, metadata: any, pass: any, now: number) {
        const remoteSubId = pass?.remoteSubscriptionId || pass?.subscriptionId;
        const expiresMs = pass?.expiresAt ? new Date(pass.expiresAt).getTime() : 0;
        if (!remoteSubId || !expiresMs || expiresMs > now || pass?.cancelAtPeriodEnd || pass?.status === 'CANCELLED' || pass?.status === 'PAUSED') {
            return { user, metadata, pass };
        }
        const { identityServer, clientId, clientSecret } = this.get180PayCredentials();
        if (!clientId || !clientSecret) {
            return { user, metadata, pass };
        }
        try {
            const url = `${identityServer}/api/v1/subscriptions/${encodeURIComponent(String(remoteSubId))}?clientId=${encodeURIComponent(clientId)}&clientSecret=${encodeURIComponent(clientSecret)}`;
            const res = await fetch(url, { method: 'GET', headers: { Accept: 'application/json' } });
            if (!res.ok) return { user, metadata, pass };
            const raw: any = await res.json();
            const sub: any = raw?.subscription || raw?.data || raw || {};
            const remoteStatus = String(sub.status || '').toUpperCase();
            const remotePeriodEnd = sub.currentPeriodEnd || sub.nextBillingDate || sub.expiresAt;
            const remotePeriodMs = remotePeriodEnd ? new Date(remotePeriodEnd).getTime() : 0;

            if (remoteStatus === 'ACTIVE' && (remotePeriodMs > expiresMs || pass.isAutopayTrial)) {
                const planId = normalizePaidPlanId(pass.planId || sub.planId);
                const nextPeriodIso = remotePeriodMs > now
                    ? new Date(remotePeriodMs).toISOString()
                    : new Date(now + 30 * 86_400_000).toISOString();
                await this.activatePass(user.id, {
                    type: 'monthly',
                    planId,
                    days: 30,
                    amount: TRIMQA_PLAN_CATALOG[planId].priceInr,
                    recurringAmountInr: TRIMQA_PLAN_CATALOG[planId].priceInr,
                    billingStatus: 'ACTIVE',
                    isAutopayTrial: false,
                    autoPayEnabled: true,
                    remoteSubscriptionId: String(remoteSubId),
                    razorpaySubscriptionId: sub.razorpaySubscriptionId || pass.razorpaySubscriptionId,
                    nextBillingDate: nextPeriodIso,
                    useRemotePeriodAsExpiry: remotePeriodMs > now,
                    sessionId: `sub_sync:${String(remoteSubId)}:${remotePeriodMs > now ? nextPeriodIso : Math.floor(expiresMs / 1000)}`,
                    userEmail: user.email,
                });
                const refreshed = await this.resolveUser(user.id, user.email);
                const refreshedMeta = parseBillingMetadata(refreshed?.billingMetadata);
                return { user: refreshed, metadata: refreshedMeta, pass: refreshedMeta.creatorPass };
            }

            if (['PAST_DUE', 'HALTED', 'PENDING', 'CANCELLED', 'CANCELED', 'PAUSED', 'EXPIRED'].includes(remoteStatus)) {
                const db = prisma as any;
                const mappedStatus = remoteStatus === 'CANCELED'
                    ? 'CANCELLED'
                    : (remoteStatus === 'HALTED' || remoteStatus === 'PENDING' ? 'PAST_DUE' : remoteStatus);
                if (pass.status !== mappedStatus) {
                    const nextPass = {
                        ...pass,
                        status: mappedStatus,
                        autoPayEnabled: false,
                        autoRenew: false,
                        ...(mappedStatus === 'CANCELLED' ? { cancelAtPeriodEnd: true } : {}),
                        ...(mappedStatus === 'PAST_DUE' ? { lastPaymentFailedAt: pass.lastPaymentFailedAt || new Date(now).toISOString() } : {}),
                    };
                    await db.user.update({
                        where: { id: user.id },
                        data: {
                            billingMetadata: { ...metadata, creatorPass: nextPass },
                            subscriptionStatus: mappedStatus.toLowerCase(),
                        },
                    }).catch(() => {});
                    return { user: { ...user, subscriptionStatus: mappedStatus.toLowerCase() }, metadata: { ...metadata, creatorPass: nextPass }, pass: nextPass };
                }
            }
        } catch (_) {}
        return { user, metadata, pass };
    }

    private static async loadUserProjects(userId: string): Promise<any[]> {
        try {
            const projModel = (prisma as any).project;
            if (typeof projModel?.findMany !== 'function') return [];
            return await projModel.findMany({
                where: { userId, projectType: 'social_media', deletedAt: null },
                orderBy: [{ createdAt: 'asc' }, { id: 'asc' }],
            });
        } catch {
            return [];
        }
    }

    private static async buildProjectBillingFields(user: any, projects: any[], nowMs: number) {
        const resolved = resolveProjectEntitlements(user, projects, nowMs);
        if (user?.id) {
            void warmCachedProjectEntitlements(String(user.id), resolved).catch(() => {});
        }
        // Best-effort sync of Project.billingSlotType and Project.billingPausedAt audit fields
        const projModel = (prisma as any).project;
        if (typeof projModel?.update === 'function') {
            const byId = new Map<string, any>(projects.map((p) => [String(p.id), p]));
            for (const summary of resolved.ordered) {
                const raw = byId.get(summary.projectId);
                if (!raw) continue;
                const desiredSlot = summary.slotKind;
                const shouldHavePausedAt = summary.isPaused && summary.pauseReason === 'EXTRA_PROJECT_UNPAID';
                const needsSlotSync = raw.billingSlotType && raw.billingSlotType !== desiredSlot;
                const needsPauseSync = shouldHavePausedAt ? !raw.billingPausedAt : Boolean(raw.billingPausedAt);
                if (needsSlotSync || needsPauseSync) {
                    await projModel
                        .update({
                            where: { id: summary.projectId },
                            data: {
                                billingSlotType: desiredSlot,
                                billingPausedAt: shouldHavePausedAt ? raw.billingPausedAt || new Date(nowMs) : null,
                            },
                        })
                        .catch(() => {});
                    if (shouldHavePausedAt && !raw.billingPausedAt && user?.id) {
                        void NotificationService.dispatch({
                            userId: String(user.id),
                            projectId: summary.projectId,
                            type: 'billing_paused',
                            title: 'Extra project paused — payment required',
                            message: `${summary.name || 'Your extra project'} is paused (${EXTRA_PROJECT_PRICE_INR} INR/mo). Tap to reactivate anytime.`,
                            route: '/billing',
                            link: '/billing',
                            skipPreferenceCheck: true,
                            dedupeKey: `paused:${summary.projectId}:${new Date(nowMs).toISOString().slice(0, 10)}`,
                        }).catch(() => {});
                    }
                }
            }
        }
        return {
            baseIncludedProjects: resolved.includedProjects,
            extraProjectPriceInr: EXTRA_PROJECT_PRICE_INR,
            unclaimedExtraSlotsCount: resolved.unclaimedExtraSlotsCount,
            unclaimedExtraSlots: resolved.unclaimedExtraSlots,
            pausedExtraProjectsCount: resolved.pausedExtraProjectsCount,
            activeExtraProjectsCount: resolved.activeExtraProjectsCount,
            totalReactivateAllInr: resolved.totalReactivateAllInr,
            projectsBilling: resolved.ordered,
        };
    }

    static async checkAccess(userId: string, userEmail?: string): Promise<SocialBillingStatus> {
        return this.getBillingStatus(userId, userEmail, { skipPendingVerify: true });
    }

    static async getBillingStatus(
        userId: string,
        userEmail?: string,
        opts?: { skipPendingVerify?: boolean },
    ): Promise<SocialBillingStatus> {
        const resolveKey = String(userId || userEmail || 'creator_user').trim();
        const ver = await getNamespaceVersion(`billing:${resolveKey}`);
        const skipPending = Boolean(opts?.skipPendingVerify);

        const refreshTiming = (status: SocialBillingStatus): SocialBillingStatus => {
            const now = Date.now();
            const targetIso = status.trialEndDate || status.subscriptionEndDate;
            if (!targetIso) return { ...status, serverNow: new Date(now).toISOString() };
            const endMs = new Date(targetIso).getTime();
            if (!Number.isFinite(endMs) || endMs <= now) {
                return status;
            }
            const msRemaining = endMs - now;
            const remainingLabel = formatRemainingDuration(msRemaining);
            const hoursRemaining = Math.max(0, Math.floor(msRemaining / (1000 * 60 * 60)));
            return {
                ...status,
                serverNow: new Date(now).toISOString(),
                remainingLabel,
                hoursRemaining,
                ...(status.isTrial
                    ? {
                          trialSecondsRemaining: Math.max(0, Math.floor(msRemaining / 1000)),
                          trialDaysRemaining: Math.max(1, Math.ceil(msRemaining / (1000 * 60 * 60 * 24))),
                      }
                    : {}),
            };
        };

        const cacheKey = `billing:status:v${ver}:${resolveKey}:${skipPending ? 'fast' : 'full'}`;
        const computed = await getOrSetCacheJson<SocialBillingStatus>(
            cacheKey,
            skipPending ? 30 : 15,
            async () => {
                let user = await this.resolveUser(userId, userEmail);
                let metadata = parseBillingMetadata(user?.billingMetadata);
                let pass = metadata.creatorPass;
                const now = Date.now();

                if (!skipPending && pass?.remoteSubscriptionId && pass?.expiresAt && new Date(pass.expiresAt).getTime() <= now) {
                    const synced = await this.syncRemoteSubscriptionIfExpired(user, metadata, pass, now);
                    user = synced.user;
                    metadata = synced.metadata;
                    pass = synced.pass;
                }

                const hasActiveStoredPass = Boolean(pass?.expiresAt && new Date(pass.expiresAt).getTime() > now);
                const activatedBaseIds = new Set<string>(
                    Array.isArray(pass?.activatedSessionIds) ? pass.activatedSessionIds : []
                );
                const activatedExtraIds = new Set<string>(
                    Array.isArray(metadata.activatedExtraSessionIds) ? metadata.activatedExtraSessionIds : []
                );
                const pendingSessions: Array<any> = !skipPending && Array.isArray(metadata.pendingCheckoutSessions)
                    ? metadata.pendingCheckoutSessions
                    : [];
                if (pendingSessions.length > 0) {
                    const cutoff = now - 24 * 60 * 60 * 1000;
                    const recentPending = pendingSessions
                        .filter((s) => {
                            if (!s?.sessionId) return false;
                            if (s.createdAt && new Date(s.createdAt).getTime() <= cutoff) return false;
                            const kind = s.checkoutKind || 'base';
                            if (kind === 'base' && (hasActiveStoredPass || activatedBaseIds.has(s.sessionId))) return false;
                            if (kind !== 'base' && activatedExtraIds.has(s.sessionId)) return false;
                            return true;
                        })
                        .slice(-5)
                        .reverse();
                    for (const pending of recentPending) {
                        try {
                            const verified = await this.verifyCheckoutSession(
                                pending.sessionId,
                                pending.userId || user.id,
                                userEmail || user.email
                            );
                            if (verified.settled) {
                                user = await this.resolveUser(user.id, userEmail || user.email);
                                metadata = parseBillingMetadata(user?.billingMetadata);
                                pass = metadata.creatorPass;
                            }
                        } catch (_) {}
                    }
                }

                return this.computeBillingStatusForUser(user, metadata, pass, now);
            },
            { l1CapSec: 5 },
        );

        return refreshTiming(computed);
    }

    private static async computeBillingStatusForUser(
        user: any,
        metadata: any,
        pass: any,
        now: number,
    ): Promise<SocialBillingStatus> {

        const userProjects = await this.loadUserProjects(user.id);
        const projectBillingFields = await this.buildProjectBillingFields(user, userProjects, now);

        const loadUsageForCycle = async (cycleKey: string | null, startsIso?: string | null) => {
            const db = prisma as any;
            if (
                cycleKey &&
                db?.billingCycleUsage &&
                typeof db.billingCycleUsage.findUnique === 'function' &&
                (!hasStubbedPrismaDelegates(db) || '_modelName' in db.billingCycleUsage || Object.getPrototypeOf(db.billingCycleUsage) === Object.prototype)
            ) {
                const row = await db.billingCycleUsage
                    .findUnique({ where: { userId_cycleKey: { userId: String(user.id), cycleKey } } })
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
            if (typeof db?.videoRenderJob?.count === 'function' && startsIso) {
                try {
                    const cnt = await db.videoRenderJob.count({
                        where: {
                            userId: String(user.id),
                            parentJobId: null,
                            queuedAt: { gte: new Date(startsIso) },
                            status: { not: 'FAILED' },
                        },
                    });
                    return { videosCreatedCount: Number(cnt || 0) };
                } catch (_) {}
            }
            return {};
        };

        const hasUsedTrial = Boolean(
            metadata.autopayTrialUsed || metadata.trialGrantedOnce || user?.trialEndDate || pass?.isAutopayTrial
        );

        if (pass && pass.expiresAt) {
            const expiresAtMs = new Date(pass.expiresAt).getTime();
            const isPastDueEarly =
                pass.status === 'PAST_DUE' ||
                pass.status === 'HALTED' ||
                user?.subscriptionStatus === 'past_due';

            if (!isPastDueEarly && expiresAtMs > now) {
                const msRemaining = expiresAtMs - now;
                const hoursRemaining = Math.max(0, Math.floor(msRemaining / (1000 * 60 * 60)));
                const passDaysRemaining = Math.max(1, Math.ceil(msRemaining / (1000 * 60 * 60 * 24)));
                const remainingLabel = formatRemainingDuration(msRemaining);
                const isMonthly = pass.type === 'monthly';
                const isCancelled = Boolean(pass.cancelAtPeriodEnd || pass.status === 'CANCELLED');
                const isPaused = pass.status === 'PAUSED';
                const isAutopayTrial = Boolean(pass.isAutopayTrial || pass.status === 'TRIALING');
                const activePlanId: PaidPlanId = normalizePaidPlanId(pass.planId);
                const planDef = TRIMQA_PLAN_CATALOG[activePlanId];
                const startsAtIso = pass.startsAt || new Date().toISOString();
                const cycleKey = `paid:${activePlanId}:${startsAtIso}`;
                const usage = await loadUsageForCycle(cycleKey, startsAtIso);
                const entitlements = buildPlanEntitlementsSummary({
                    planId: activePlanId,
                    cycleKey,
                    activeExtraProjectsCount: projectBillingFields.activeExtraProjectsCount,
                    usage,
                });
                const recurringAmountInr = Number(pass.recurringAmountInr || planDef.priceInr);
                const autoPayEnabled = Boolean(pass.autoPayEnabled && !isCancelled && !isPaused);
                const nextBillingDate = autoPayEnabled ? (pass.nextBillingDate || new Date(expiresAtMs).toISOString()) : null;
                const expiresIso = new Date(expiresAtMs).toISOString();

                return {
                    canAccess: true,
                    isTrial: isAutopayTrial,
                    trialDaysRemaining: isAutopayTrial ? passDaysRemaining : 0,
                    trialSecondsRemaining: isAutopayTrial ? Math.max(0, Math.floor(msRemaining / 1000)) : 0,
                    remainingLabel,
                    serverNow: new Date(now).toISOString(),
                    trialEndDate: isAutopayTrial ? expiresIso : null,
                    hasActiveSubscription: !isAutopayTrial && isMonthly,
                    hasActivePass: !isAutopayTrial && !isMonthly,
                    passDaysRemaining,
                    hoursRemaining,
                    subscriptionEndDate: expiresIso,
                    planId: activePlanId,
                    planName: `${planDef.name} Plan (₹${planDef.priceInr}/mo)`,
                    dailyRate: DAILY_RATE_INR,
                    monthlyRate: planDef.priceInr,
                    entitlements,
                    welcomeTourSeen: Boolean(metadata.welcomeTourSeenAt),
                    ...projectBillingFields,
                    cancelAtPeriodEnd: isCancelled,
                    cancelledAt: pass.cancelledAt || null,
                    refundPolicy: 'no_refund',
                    autoPayEnabled,
                    subscriptionStatus: isCancelled ? 'CANCELLED' : (pass.status || (isAutopayTrial ? 'TRIALING' : 'ACTIVE')),
                    nextBillingDate,
                    nextBillingAmountInr: autoPayEnabled ? recurringAmountInr : null,
                    remoteSubscriptionId: pass.remoteSubscriptionId || null,
                    razorpaySubscriptionId: pass.razorpaySubscriptionId || null,
                    hasUsedTrial: true,
                    message: isCancelled
                        ? `Plan cancelled (no refund). Access remains until ${expiresIso.slice(0, 10)}.`
                        : isAutopayTrial
                          ? `48-Hour Trial Active on ${planDef.name} (₹${recurringAmountInr}/mo). Next billing: ${expiresIso.slice(0, 10)}.`
                          : `Active ${planDef.name} Plan (₹${planDef.priceInr}/mo): ${hoursRemaining} hours remaining.`,
                    passDetails: {
                        type: pass.type,
                        planId: activePlanId,
                        days: pass.days || passDaysRemaining,
                        startsAt: startsAtIso,
                        expiresAt: expiresIso,
                        hoursRemaining,
                        cancelAtPeriodEnd: isCancelled,
                        cancelledAt: pass.cancelledAt || null,
                        isAutopayTrial,
                        autoPayEnabled,
                        recurringAmountInr,
                        nextBillingDate,
                    },
                };
            }

            // Persist expired/past_due status cleanly once when a previously active pass crosses its expiry boundary or fails renewal.
            const isPastDue = isPastDueEarly;
            const targetPassStatus = isPastDue ? 'PAST_DUE' : 'EXPIRED';
            const targetUserStatus = isPastDue ? 'past_due' : 'expired';
            const failureDetail = typeof pass.lastPaymentFailureReason === 'string' && pass.lastPaymentFailureReason.trim()
                ? pass.lastPaymentFailureReason.trim()
                : null;
            if (user?.id && (pass.status !== targetPassStatus || user?.subscriptionStatus !== targetUserStatus)) {
                const expiredPass = {
                    ...pass,
                    status: targetPassStatus,
                    autoPayEnabled: false,
                    expiredAt: pass.expiredAt || new Date(now).toISOString(),
                };
                try {
                    await (prisma as any).user.update({
                        where: { id: user.id },
                        data: {
                            billingMetadata: { ...metadata, creatorPass: expiredPass },
                            subscriptionStatus: targetUserStatus,
                        },
                    });
                    void NotificationService.dispatch({
                        userId: String(user.id),
                        type: isPastDue ? 'subscription_payment_failed' : 'subscription_expired',
                        title: isPastDue ? 'AutoPay renewal failed' : 'Plan expired — renew to resume automation',
                        message: isPastDue
                            ? (failureDetail || 'Insufficient balance or declined AutoPay mandate. Pay to unlock access.')
                            : 'Your Trimqa pass has ended. Renew anytime to reactivate scheduled posts and studio renders.',
                        route: '/billing',
                        link: '/billing',
                        skipPreferenceCheck: true,
                        dedupeKey: `sub_exp:${String(expiredPass.expiredAt).slice(0, 10)}`,
                    }).catch(() => {});
                } catch (_) {}
            }
            if (isPastDue) {
                return {
                    canAccess: false,
                    isTrial: false,
                    trialDaysRemaining: 0,
                    trialSecondsRemaining: 0,
                    remainingLabel: '0s left',
                    serverNow: new Date(now).toISOString(),
                    trialEndDate: null,
                    hasActiveSubscription: false,
                    hasActivePass: false,
                    passDaysRemaining: 0,
                    hoursRemaining: 0,
                    subscriptionEndDate: new Date(expiresAtMs).toISOString(),
                    planId: null,
                    planName: null,
                    dailyRate: DAILY_RATE_INR,
                    monthlyRate: TRIMQA_PLAN_CATALOG.starter_500.priceInr,
                    entitlements: {
                        ...buildPlanEntitlementsSummary({ planId: 'starter_500', cycleKey: null, activeExtraProjectsCount: 0 }),
                        videosRemaining: 0,
                    },
                    welcomeTourSeen: Boolean(metadata.welcomeTourSeenAt),
                    ...projectBillingFields,
                    hasUsedTrial: true,
                    autoPayEnabled: false,
                    subscriptionStatus: 'PAST_DUE',
                    nextBillingDate: null,
                    nextBillingAmountInr: null,
                    remoteSubscriptionId: pass?.remoteSubscriptionId || null,
                    razorpaySubscriptionId: pass?.razorpaySubscriptionId || null,
                    lockReason: 'paymentFailed',
                    message: failureDetail || 'AutoPay renewal failed (insufficient balance or declined payment). Choose a plan below to pay and restore access.',
                    passDetails: null,
                };
            }
        }

        const expiredDateStr = pass?.expiresAt ? new Date(pass.expiresAt).toISOString() : null;

        // 3-Day Free Trial (strictly server-enforced via User.trialEndDate granted ONLY on new account creation)
        if (user?.trialEndDate) {
            const trialEndMs = new Date(user.trialEndDate).getTime();
            if (Number.isFinite(trialEndMs) && trialEndMs > now) {
                const msRemaining = trialEndMs - now;
                const hoursRemaining = Math.max(0, Math.floor(msRemaining / (1000 * 60 * 60)));
                const trialSecondsRemaining = Math.max(0, Math.floor(msRemaining / 1000));
                const trialDaysRemaining = Math.max(1, Math.ceil(msRemaining / (1000 * 60 * 60 * 24)));
                const remainingLabel = formatRemainingDuration(msRemaining);
                if (user?.id && hoursRemaining <= 24) {
                    void NotificationService.dispatch({
                        userId: String(user.id),
                        type: 'trial_expiring',
                        title: `Trial ends in ${remainingLabel.replace(/ left$/, '')}`,
                        message: `Only ${remainingLabel} remaining in your trial. Starter (₹499), Creator (₹999), or Pro (₹1,499).`,
                        route: '/billing',
                        link: '/billing',
                        skipPreferenceCheck: true,
                        dedupeKey: `trial_24h:${new Date(now).toISOString().slice(0, 10)}`,
                    }).catch(() => {});
                }
                const trialExpiresIso = new Date(trialEndMs).toISOString();
                const trialCycleKey = `trial:${trialExpiresIso}`;
                const trialUsage = await loadUsageForCycle(trialCycleKey, user?.createdAt ? new Date(user.createdAt).toISOString() : null);
                const trialEntitlements = buildPlanEntitlementsSummary({
                    planId: 'trial',
                    cycleKey: trialCycleKey,
                    activeExtraProjectsCount: 0,
                    usage: trialUsage,
                });
                return {
                    canAccess: true,
                    isTrial: true,
                    trialDaysRemaining,
                    trialSecondsRemaining,
                    remainingLabel,
                    serverNow: new Date(now).toISOString(),
                    trialEndDate: trialExpiresIso,
                    hasActiveSubscription: false,
                    hasActivePass: false,
                    passDaysRemaining: 0,
                    hoursRemaining,
                    subscriptionEndDate: null,
                    planId: 'trial',
                    planName: '48-Hour Trial (Starter)',
                    dailyRate: DAILY_RATE_INR,
                    monthlyRate: TRIMQA_PLAN_CATALOG.starter_500.priceInr,
                    entitlements: trialEntitlements,
                    welcomeTourSeen: Boolean(metadata.welcomeTourSeenAt),
                    ...projectBillingFields,
                    hasUsedTrial: true,
                    autoPayEnabled: false,
                    subscriptionStatus: 'TRIALING',
                    nextBillingDate: trialExpiresIso,
                    nextBillingAmountInr: null,
                    message: `48-Hour Trial Active (${remainingLabel}).`,
                    passDetails: null,
                };
            }
            // Trial expired -> persist expired status once on server and lock until subscription/recharge
            if (user?.id && user?.subscriptionStatus !== 'expired') {
                try {
                    await (prisma as any).user.update({
                        where: { id: user.id },
                        data: { subscriptionStatus: 'expired' },
                    });
                    void NotificationService.dispatch({
                        userId: String(user.id),
                        type: 'trial_expired',
                        title: 'Your trial has ended',
                        message: 'Choose Starter (₹499), Creator (₹999), or Pro (₹1,499/mo). All projects remain safely saved.',
                        route: '/billing',
                        link: '/billing',
                        skipPreferenceCheck: true,
                        dedupeKey: `trial_exp:${new Date(trialEndMs).toISOString().slice(0, 10)}`,
                    }).catch(() => {});
                } catch (_) {}
            }
            return {
                canAccess: false,
                isTrial: false,
                trialDaysRemaining: 0,
                trialSecondsRemaining: 0,
                remainingLabel: '0s left',
                serverNow: new Date(now).toISOString(),
                trialEndDate: Number.isFinite(trialEndMs) ? new Date(trialEndMs).toISOString() : null,
                hasActiveSubscription: false,
                hasActivePass: false,
                passDaysRemaining: 0,
                hoursRemaining: 0,
                subscriptionEndDate: expiredDateStr,
                planId: null,
                planName: null,
                dailyRate: DAILY_RATE_INR,
                monthlyRate: TRIMQA_PLAN_CATALOG.starter_500.priceInr,
                entitlements: {
                    ...buildPlanEntitlementsSummary({ planId: 'starter_500', cycleKey: null, activeExtraProjectsCount: 0 }),
                    videosRemaining: 0,
                },
                welcomeTourSeen: Boolean(metadata.welcomeTourSeenAt),
                ...projectBillingFields,
                hasUsedTrial: true,
                autoPayEnabled: false,
                subscriptionStatus: 'EXPIRED',
                nextBillingDate: null,
                nextBillingAmountInr: null,
                remoteSubscriptionId: pass?.remoteSubscriptionId || null,
                razorpaySubscriptionId: pass?.razorpaySubscriptionId || null,
                lockReason: 'subscriptionExpired',
                message: 'Your trial has ended. Choose a plan to continue.',
                passDetails: null,
            };
        }

        const pendingPlanSelection = !hasUsedTrial && !pass && user?.subscriptionStatus === 'pending_plan';
        return {
            canAccess: false,
            isTrial: false,
            trialDaysRemaining: 0,
            trialSecondsRemaining: 0,
            remainingLabel: '0s left',
            serverNow: new Date(now).toISOString(),
            trialEndDate: null,
            hasActiveSubscription: false,
            hasActivePass: false,
            passDaysRemaining: 0,
            hoursRemaining: 0,
            subscriptionEndDate: expiredDateStr,
            planId: null,
            planName: null,
            dailyRate: DAILY_RATE_INR,
            monthlyRate: TRIMQA_PLAN_CATALOG.starter_500.priceInr,
            entitlements: buildPlanEntitlementsSummary({ planId: 'starter_500', cycleKey: null, activeExtraProjectsCount: 0 }),
            welcomeTourSeen: Boolean(metadata.welcomeTourSeenAt),
            ...projectBillingFields,
            hasUsedTrial,
            autoPayEnabled: false,
            subscriptionStatus: pass?.status || (pendingPlanSelection ? 'PENDING_PLAN' : 'EXPIRED'),
            nextBillingDate: null,
            nextBillingAmountInr: null,
            remoteSubscriptionId: pass?.remoteSubscriptionId || null,
            razorpaySubscriptionId: pass?.razorpaySubscriptionId || null,
            lockReason: pendingPlanSelection ? 'planSelectionRequired' : 'subscriptionExpired',
            message: pendingPlanSelection
                ? 'Choose Starter (₹499), Creator (₹999), or Pro (₹1,499) to start your 48-hour trial for ₹1.'
                : 'Choose Starter (₹499), Creator (₹999), or Pro (₹1,499) to continue.',
            passDetails: null,
        };
    }

    static async activatePass(
        userId: string,
        options: {
            type: 'monthly' | 'recharge';
            planId?: PaidPlanId | string;
            days?: number;
            amount?: number;
            sessionId?: string;
            transactionId?: string;
            userEmail?: string;
            billingStatus?: 'TRIALING' | 'ACTIVE';
            isAutopayTrial?: boolean;
            autoPayEnabled?: boolean;
            recurringAmountInr?: number;
            remoteSubscriptionId?: string;
            razorpaySubscriptionId?: string;
            nextBillingDate?: string;
            forceRenewCycle?: boolean;
            useRemotePeriodAsExpiry?: boolean;
        }
    ) {
        const initialUser = await this.resolveUser(userId, options.userEmail);
        const lockKey = String(initialUser?.id || userId || options.userEmail || 'creator_user').trim();
        const result = await withAtomicUserTransaction(prisma, lockKey, async (txDb) => {
            const user = typeof txDb?.user?.findUnique === 'function' && initialUser?.id
                ? (await txDb.user.findUnique({ where: { id: initialUser.id } })) || initialUser
                : await this.resolveUser(userId, options.userEmail);
            const now = Date.now();

            const currentMeta = parseBillingMetadata(user?.billingMetadata);
            const existingPass = currentMeta.creatorPass;
            const activatedSessionIds: string[] = Array.isArray(existingPass?.activatedSessionIds)
                ? existingPass.activatedSessionIds
                : [];

            if (options.sessionId && (activatedSessionIds.includes(options.sessionId) || await isSessionAlreadySettled(txDb, options.sessionId, String(user.id)))) {
                return existingPass || { status: 'ACTIVE', sessionId: options.sessionId };
            }

            const resolvedPlanId: PaidPlanId = isValidPaidPlanId(options.planId)
                ? options.planId
                : options.planId
                  ? normalizePaidPlanId(options.planId)
                  : (options.amount === 499 || options.amount === 500
                        ? 'starter_500'
                        : options.amount === 999 || options.amount === 1000
                          ? 'creator_1000'
                          : 'pro_1500');
            const planDef = TRIMQA_PLAN_CATALOG[resolvedPlanId];
            const isAutopayTrial = Boolean(options.isAutopayTrial || options.billingStatus === 'TRIALING');
            const requestedDays = Math.max(1, options.days || (isAutopayTrial ? 2 : planDef.billingDays));
            const isMonthly = options.type === 'monthly' || isAutopayTrial || requestedDays >= DAILY_BASE_DAYS;
            const type: 'monthly' | 'recharge' = isMonthly ? 'monthly' : 'recharge';
            const days = isAutopayTrial ? requestedDays : (isMonthly ? 30 : requestedDays);
            const durationMs = days * 24 * 60 * 60 * 1000;

            let startsAt = new Date(now);
            let expiresAt: Date;

            const existingPlanId = existingPass?.planId ? normalizePaidPlanId(existingPass.planId) : null;
            const transitioningFromTrial = Boolean(existingPass?.isAutopayTrial || existingPass?.status === 'TRIALING') && !isAutopayTrial;
            const isActiveSamePlan = Boolean(
                !transitioningFromTrial &&
                !isAutopayTrial &&
                existingPass?.expiresAt &&
                new Date(existingPass.expiresAt).getTime() > now &&
                (!existingPlanId || existingPlanId === resolvedPlanId)
            );
            if (
                options.nextBillingDate &&
                Number.isFinite(new Date(options.nextBillingDate).getTime()) &&
                new Date(options.nextBillingDate).getTime() > now &&
                (isAutopayTrial || options.useRemotePeriodAsExpiry)
            ) {
                expiresAt = new Date(options.nextBillingDate);
                startsAt = isAutopayTrial ? new Date(now) : new Date(existingPass?.startsAt || now);
            } else if (isActiveSamePlan || (options.forceRenewCycle && existingPass?.expiresAt && new Date(existingPass.expiresAt).getTime() > now && !transitioningFromTrial)) {
                const existingExpiryMs = new Date(existingPass.expiresAt).getTime();
                expiresAt = new Date(existingExpiryMs + durationMs);
                startsAt = new Date(existingPass.startsAt || now);
            } else {
                // New trial/subscription OR mid-cycle upgrade OR trial->active renewal starts a fresh cycle immediately
                expiresAt = new Date(now + durationMs);
                startsAt = new Date(now);
            }

            const recurringAmountInr = options.recurringAmountInr || planDef.priceInr;
            const calculatedAmount = isAutopayTrial
                ? Math.max(1, Number(options.amount || 1))
                : (options.planId || type === 'monthly'
                    ? planDef.priceInr
                    : calculatePlanAmountInr(type, days));

            const recStatus = await recordSettledSession(txDb, {
                sessionId: options.sessionId,
                userId: String(user.id),
                checkoutKind: type,
                amountInr: options.amount || calculatedAmount,
                metadata: { planId: resolvedPlanId, days, isAutopayTrial, transactionId: options.transactionId || null },
            });
            if (recStatus === 'duplicate') {
                return existingPass || { status: isAutopayTrial ? 'TRIALING' : 'ACTIVE', sessionId: options.sessionId };
            }

            const nextSessionIds = options.sessionId
                ? [...activatedSessionIds, options.sessionId].slice(-50)
                : activatedSessionIds;

            const autoPayEnabled = Boolean(
                options.autoPayEnabled ||
                    options.remoteSubscriptionId ||
                    options.razorpaySubscriptionId ||
                    isAutopayTrial ||
                    existingPass?.autoPayEnabled
            );
            const nextBillingIso =
                options.nextBillingDate && Number.isFinite(new Date(options.nextBillingDate).getTime())
                    ? new Date(options.nextBillingDate).toISOString()
                    : expiresAt.toISOString();

            const newPassData = {
                type,
                planId: resolvedPlanId,
                days,
                startsAt: startsAt.toISOString(),
                expiresAt: expiresAt.toISOString(),
                amount: options.amount || calculatedAmount,
                recurringAmountInr,
                currency: 'INR',
                status: isAutopayTrial ? 'TRIALING' : (options.billingStatus || 'ACTIVE'),
                isAutopayTrial,
                autoPayEnabled,
                autoRenew: autoPayEnabled,
                cancelAtPeriodEnd: false,
                cancelledAt: null,
                remoteSubscriptionId: options.remoteSubscriptionId || existingPass?.remoteSubscriptionId || null,
                razorpaySubscriptionId: options.razorpaySubscriptionId || existingPass?.razorpaySubscriptionId || null,
                nextBillingDate: autoPayEnabled ? nextBillingIso : null,
                activatedAt: new Date().toISOString(),
                activatedBy: user.id,
                transactionId: options.transactionId || existingPass?.transactionId || null,
                activatedSessionIds: nextSessionIds,
            };

            const remainingPending = Array.isArray(currentMeta.pendingCheckoutSessions)
                ? currentMeta.pendingCheckoutSessions.filter((s: any) => !options.sessionId || s?.sessionId !== options.sessionId)
                : [];

            const updatedMetadata = {
                ...currentMeta,
                creatorPass: newPassData,
                autopayTrialUsed: Boolean(currentMeta.autopayTrialUsed || isAutopayTrial),
                trialGrantedOnce: Boolean(currentMeta.trialGrantedOnce || isAutopayTrial),
                pendingCheckoutSessions: remainingPending,
                lastPayment: {
                    sessionId: options.sessionId || null,
                    transactionId: options.transactionId || null,
                    amount: newPassData.amount,
                    currency: 'INR',
                    status: 'CAPTURED',
                    capturedAt: newPassData.activatedAt,
                },
            };

            try {
                await txDb.user.update({
                    where: { id: user.id },
                    data: {
                        billingMetadata: updatedMetadata,
                        subscriptionStatus: isAutopayTrial ? 'trial' : 'active',
                    },
                });
                void NotificationService.dispatch({
                    userId: String(user.id),
                    type: isAutopayTrial ? 'trial_active' : 'billing_activated',
                    title: isAutopayTrial ? `48-Hour Trial Active (${planDef.name})` : `${planDef.name} Plan activated`,
                    message: isAutopayTrial
                        ? `Your 48-hour trial for ${planDef.name} (₹${recurringAmountInr}/mo) is active. Next billing: ${expiresAt.toISOString().slice(0, 10)}.`
                        : `Your Trimqa ${planDef.name} Plan (₹${planDef.priceInr}/mo · ${planDef.includedProjects} project${planDef.includedProjects === 1 ? '' : 's'} included) is now active.`,
                    route: '/billing',
                    link: '/billing',
                    skipPreferenceCheck: true,
                    dedupeKey: options.sessionId ? `bill:${options.sessionId}` : undefined,
                }).catch(() => {});
            } catch (dbErr) {
                console.error('[SocialBillingService] Failed to update user billingMetadata:', dbErr);
            }

            return { newPassData, user, supersededSubId: existingPass?.remoteSubscriptionId && options.remoteSubscriptionId && existingPass.remoteSubscriptionId !== options.remoteSubscriptionId && !existingPass.cancelAtPeriodEnd ? String(existingPass.remoteSubscriptionId) : null };
        });

        const activatedPass = (result as any)?.newPassData || result;
        const resolvedUser = (result as any)?.user;
        const supersededSubId = (result as any)?.supersededSubId;
        if (supersededSubId) {
            const { identityServer, clientId, clientSecret } = this.get180PayCredentials();
            if (clientId && clientSecret) {
                fetch(`${identityServer}/api/v1/subscriptions/${encodeURIComponent(supersededSubId)}/cancel`, {
                    method: 'POST',
                    headers: { 'Content-Type': 'application/json' },
                    body: JSON.stringify({
                        clientId,
                        clientSecret,
                        client_id: clientId,
                        client_secret: clientSecret,
                        cancelAtPeriodEnd: false,
                        reason: 'superseded_by_upgrade',
                    }),
                }).catch(() => {});
            }
        }
        await Promise.all([
            this.cacheSubscriptionUserLink(
                String(resolvedUser?.id || lockKey),
                activatedPass?.remoteSubscriptionId,
                activatedPass?.razorpaySubscriptionId
            ),
            bumpNamespaceVersion(`billing:${lockKey}`),
            bumpNamespaceVersion(`billing:${userId}`),
            bumpNamespaceVersion(`proj:${lockKey}`),
            invalidateCanonicalUserCache(lockKey, resolvedUser?.ssoId, resolvedUser?.email),
        ]);
        return activatedPass;
    }

    static async activateExtraProjects(
        userId: string,
        options: {
            checkoutKind: 'extra_projects' | 'new_extra_slot';
            projectIds?: string[];
            slotCount?: number;
            amount?: number;
            sessionId?: string;
            transactionId?: string;
            userEmail?: string;
        }
    ) {
        const initialUser = await this.resolveUser(userId, options.userEmail);
        const lockKey = String(initialUser?.id || userId || options.userEmail || 'creator_user').trim();
        const out = await withAtomicUserTransaction(prisma, lockKey, async (txDb) => {
            const user = typeof txDb?.user?.findUnique === 'function' && initialUser?.id
                ? (await txDb.user.findUnique({ where: { id: initialUser.id } })) || initialUser
                : await this.resolveUser(userId, options.userEmail);
            const now = Date.now();
            const currentMeta = parseBillingMetadata(user?.billingMetadata);
            const activatedExtraIds: string[] = Array.isArray(currentMeta.activatedExtraSessionIds)
                ? currentMeta.activatedExtraSessionIds
                : [];

            if (options.sessionId && (activatedExtraIds.includes(options.sessionId) || await isSessionAlreadySettled(txDb, options.sessionId))) {
                return {
                    alreadyActivated: true,
                    checkoutKind: options.checkoutKind,
                    activatedProjectIds: options.projectIds || [],
                    unclaimedExtraSlots: Array.isArray(currentMeta.unclaimedExtraSlots) ? currentMeta.unclaimedExtraSlots : [],
                    user,
                };
            }

            const paidCountPreview =
                options.checkoutKind === 'extra_projects'
                    ? Math.max(1, options.projectIds?.length || 1)
                    : Math.max(1, Math.min(50, Math.floor(Number(options.slotCount) || 1)));
            const recStatus = await recordSettledSession(txDb, {
                sessionId: options.sessionId,
                userId: String(user.id),
                checkoutKind: options.checkoutKind,
                amountInr: options.amount || calculateExtraProjectsAmountInr(paidCountPreview),
                metadata: { projectIds: options.projectIds || [], slotCount: options.slotCount || 0 },
            });
            if (recStatus === 'duplicate') {
                return {
                    alreadyActivated: true,
                    checkoutKind: options.checkoutKind,
                    activatedProjectIds: options.projectIds || [],
                    unclaimedExtraSlots: Array.isArray(currentMeta.unclaimedExtraSlots) ? currentMeta.unclaimedExtraSlots : [],
                    user,
                };
            }

            const durationMs = EXTRA_PROJECT_DAYS * 24 * 60 * 60 * 1000;
            const activatedProjectIds: string[] = [];
            const existingSlots: UnclaimedExtraSlot[] = Array.isArray(currentMeta.unclaimedExtraSlots)
                ? currentMeta.unclaimedExtraSlots
                : [];
            let nextUnclaimedSlots = [...existingSlots];

            if (options.checkoutKind === 'extra_projects') {
                const uniqueIds = Array.from(
                    new Set((options.projectIds || []).map((id) => String(id).trim()).filter(Boolean))
                );
                if (uniqueIds.length > 0 && typeof txDb.project?.findMany === 'function') {
                    const owned = await txDb.project.findMany({
                        where: { id: { in: uniqueIds }, userId: user.id, deletedAt: null },
                    });
                    for (const proj of owned || []) {
                        const existingExpMs = proj.extraAccessExpiresAt
                            ? new Date(proj.extraAccessExpiresAt).getTime()
                            : 0;
                        const baseMs = Number.isFinite(existingExpMs) && existingExpMs > now ? existingExpMs : now;
                        const nextExpiry = new Date(baseMs + durationMs);
                        if (typeof txDb.project?.update === 'function') {
                            await txDb.project.update({
                                where: { id: proj.id },
                                data: {
                                    extraAccessExpiresAt: nextExpiry,
                                    billingSlotType: 'extra',
                                    billingPausedAt: null,
                                    lastPaidSessionId: options.sessionId || null,
                                },
                            });
                        }
                        activatedProjectIds.push(String(proj.id));
                    }
                }
            } else if (options.checkoutKind === 'new_extra_slot') {
                const count = Math.max(1, Math.min(50, Math.floor(Number(options.slotCount) || 1)));
                const expiresAtIso = new Date(now + durationMs).toISOString();
                const grantedAtIso = new Date(now).toISOString();
                for (let i = 0; i < count; i++) {
                    nextUnclaimedSlots.push({
                        id: crypto.randomUUID(),
                        sessionId: options.sessionId || `slot_${now}_${i}`,
                        expiresAt: expiresAtIso,
                        grantedAt: grantedAtIso,
                        amountInr: EXTRA_PROJECT_PRICE_INR,
                    });
                }
            }

            const nextSessionIds = options.sessionId
                ? [...activatedExtraIds, options.sessionId].slice(-100)
                : activatedExtraIds;

            const remainingPending = Array.isArray(currentMeta.pendingCheckoutSessions)
                ? currentMeta.pendingCheckoutSessions.filter((s: any) => !options.sessionId || s?.sessionId !== options.sessionId)
                : [];

            const paidCount =
                options.checkoutKind === 'extra_projects'
                    ? Math.max(1, activatedProjectIds.length || (options.projectIds?.length || 1))
                    : Math.max(1, Math.floor(Number(options.slotCount) || 1));

            await txDb.user.update({
                where: { id: user.id },
                data: {
                    billingMetadata: {
                        ...currentMeta,
                        unclaimedExtraSlots: nextUnclaimedSlots,
                        activatedExtraSessionIds: nextSessionIds,
                        pendingCheckoutSessions: remainingPending,
                        lastExtraPayment: {
                            sessionId: options.sessionId || null,
                            transactionId: options.transactionId || null,
                            checkoutKind: options.checkoutKind,
                            projectIds: activatedProjectIds,
                            slotCount: options.checkoutKind === 'new_extra_slot' ? paidCount : 0,
                            amount: options.amount || calculateExtraProjectsAmountInr(paidCount),
                            currency: 'INR',
                            status: 'CAPTURED',
                            capturedAt: new Date(now).toISOString(),
                        },
                    },
                },
            });

            const slotDelta = Math.max(0, nextUnclaimedSlots.length - existingSlots.length);
            if (activatedProjectIds.length > 0 || (options.checkoutKind === 'new_extra_slot' && slotDelta > 0)) {
                const isSlot = options.checkoutKind === 'new_extra_slot';
                void NotificationService.dispatch({
                    userId: String(user.id),
                    projectId: activatedProjectIds.length === 1 ? activatedProjectIds[0] : null,
                    type: isSlot ? 'extra_project_activated' : 'billing_reactivated',
                    title: isSlot
                        ? 'New extra project slot ready'
                        : `${activatedProjectIds.length} paused project${activatedProjectIds.length === 1 ? '' : 's'} reactivated`,
                    message: isSlot
                        ? `Your paid extra project slot (${slotDelta}) is ready — create your new project anytime.`
                        : 'Selected project(s) unlocked for 30 days with scheduling, publishing, and AI Studio resumed.',
                    route: '/billing',
                    link: '/billing',
                    skipPreferenceCheck: true,
                    dedupeKey: options.sessionId ? `extra_bill:${options.sessionId}` : undefined,
                }).catch(() => {});
            }

            return {
                alreadyActivated: false,
                checkoutKind: options.checkoutKind,
                activatedProjectIds,
                unclaimedExtraSlots: nextUnclaimedSlots,
                user,
            };
        });
        await Promise.all([
            bumpNamespaceVersion(`billing:${lockKey}`),
            bumpNamespaceVersion(`billing:${userId}`),
            bumpNamespaceVersion(`proj:${lockKey}`),
            invalidateCanonicalUserCache(lockKey, (out as any)?.user?.ssoId, (out as any)?.user?.email),
        ]);
        const { user: _ignored, ...cleanOut } = out as any;
        return cleanOut;
    }

    static async createCheckout(
        userId: string,
        userEmail: string | undefined,
        options: {
            type?: 'monthly' | 'recharge';
            planId?: PaidPlanId | string;
            days?: number;
            returnUrl?: string;
            checkoutKind?: CheckoutKind;
            projectIds?: string[];
            slotCount?: number;
        }
    ) {
        const db = prisma as any;
        const user = await this.resolveUser(userId, userEmail);
        const canonicalUserId = user?.id || userId;

        const rawProjectIds = Array.isArray(options.projectIds)
            ? Array.from(new Set(options.projectIds.map((id) => String(id).trim()).filter(Boolean)))
            : [];
        const checkoutKind: CheckoutKind =
            options.checkoutKind === 'extra_projects' ||
            options.checkoutKind === 'new_extra_slot' ||
            options.checkoutKind === 'base_and_extra'
                ? options.checkoutKind
                : rawProjectIds.length > 0
                  ? 'extra_projects'
                  : options.slotCount && Number(options.slotCount) > 0
                    ? 'new_extra_slot'
                    : 'base';

        const selectedBasePlanId: PaidPlanId = isValidPaidPlanId(options.planId)
            ? options.planId
            : options.planId
              ? normalizePaidPlanId(options.planId)
              : 'pro_1500';
        const selectedPlanDef = TRIMQA_PLAN_CATALOG[selectedBasePlanId];
        const extMeta = getExternalPlanMeta(selectedBasePlanId);
        const currentMeta = parseBillingMetadata(user?.billingMetadata);
        const existingPass = currentMeta.creatorPass;
        const hasUsedTrial = Boolean(
            currentMeta.autopayTrialUsed ||
                currentMeta.trialGrantedOnce ||
                user?.trialEndDate ||
                existingPass?.isAutopayTrial ||
                (existingPass?.expiresAt && existingPass?.status !== 'TRIALING')
        );

        const rawDays = options.days ? Math.max(1, options.days) : selectedPlanDef.billingDays;
        const isMonthly = Boolean(options.planId) || (options.type || 'monthly') === 'monthly' || rawDays >= DAILY_BASE_DAYS;
        const type: 'monthly' | 'recharge' = isMonthly ? 'monthly' : 'recharge';
        const trialDays = checkoutKind === 'base' && isMonthly && !hasUsedTrial ? 2 : 0;
        const setupAmount = trialDays > 0 ? 1 : 0;
        const days = trialDays > 0 ? 2 : (isMonthly ? 30 : rawDays);

        let validProjectIds: string[] = [];
        let slotCount = 0;
        let recurringAmount = selectedPlanDef.priceInr;
        let amount = setupAmount > 0 ? setupAmount : recurringAmount;
        let title = extMeta.checkoutTitle;
        let mode: 'subscription' | 'payment' = isMonthly ? 'subscription' : 'payment';
        let planId: string = extMeta.externalPlanId;

        if (checkoutKind === 'extra_projects' || checkoutKind === 'new_extra_slot') {
            const baseStatus = await this.getBillingStatus(canonicalUserId, userEmail, { skipPendingVerify: true });
            if (!baseStatus.canAccess) {
                throw Object.assign(
                    new Error('Activate or renew your Base Plan first, or pay for Base Plan + Extra Projects together.'),
                    { statusCode: 400, code: 'BASE_PLAN_REQUIRED' },
                );
            }
            if (baseStatus.planId === 'starter_500' || baseStatus.planId === 'trial') {
                throw new PlanFeatureLockedError({
                    code: 'PLAN_FEATURE_LOCKED',
                    feature: 'extra_projects',
                    currentPlanId: baseStatus.planId,
                    requiredPlanId: 'pro_1500',
                    message: 'Extra project slots unlock on Creator (₹999/mo) and Pro (₹1,499/mo with 2 projects included).',
                });
            }
        }

        if (checkoutKind === 'extra_projects' || checkoutKind === 'base_and_extra') {
            if (rawProjectIds.length === 0) {
                throw Object.assign(new Error('Select at least one paused extra project to pay for.'), {
                    statusCode: 400,
                    code: 'INVALID_PROJECT_SELECTION',
                });
            }
            const userProjects = await this.loadUserProjects(canonicalUserId);
            const entitlements = resolveProjectEntitlements(user, userProjects);
            for (const pid of rawProjectIds) {
                const summary = entitlements.byProjectId.get(pid);
                if (!summary) {
                    throw Object.assign(new Error(`Project ${pid} not found for this account.`), {
                        statusCode: 404,
                        code: 'PROJECT_NOT_FOUND',
                    });
                }
                if (summary.slotKind === 'base') {
                    const includedCount = entitlements.includedProjects;
                    throw Object.assign(
                        new Error(`Project "${summary.name}" is already included in your ${includedCount}-project Base Plan.`),
                        { statusCode: 400, code: 'CANNOT_CHARGE_BASE_SLOT_PROJECT' }
                    );
                }
                validProjectIds.push(pid);
            }
            const extraAmount = calculateExtraProjectsAmountInr(validProjectIds.length);
            if (checkoutKind === 'extra_projects') {
                amount = extraAmount;
                title =
                    validProjectIds.length === 1
                        ? 'Trimqa Extra Project (1 Month)'
                        : `Trimqa ${validProjectIds.length} Extra Projects (1 Month)`;
                mode = 'payment';
                planId = 'extra_project_monthly';
            } else {
                amount = selectedPlanDef.priceInr + extraAmount;
                title = `Trimqa ${selectedPlanDef.name} + ${validProjectIds.length} Extra Project${validProjectIds.length > 1 ? 's' : ''}`;
                mode = 'payment';
                planId = 'base_and_extra_projects';
            }
        } else if (checkoutKind === 'new_extra_slot') {
            slotCount = Math.max(1, Math.min(50, Math.floor(Number(options.slotCount) || 1)));
            amount = calculateExtraProjectsAmountInr(slotCount);
            title =
                slotCount === 1
                    ? 'Trimqa +1 Extra Project Slot (₹650/mo)'
                    : `Trimqa +${slotCount} Extra Project Slots`;
            mode = 'payment';
            planId = 'new_extra_project_slot';
        }

        const { identityServer, payPortalUrl, clientId, clientSecret } = this.get180PayCredentials();
        const returnUrl = options.returnUrl || '180social://oauth-callback';
        const cancelUrl = returnUrl.includes('?') ? `${returnUrl}&status=cancelled` : `${returnUrl}?status=cancelled`;

        if (clientId && clientSecret) {
            try {
                const requestPayload: Record<string, any> = {
                    clientId,
                    clientSecret,
                    client_id: clientId,
                    client_secret: clientSecret,
                    mode,
                    planId,
                    billingInterval: mode === 'subscription' ? 'MONTHLY' : 'ONE_TIME',
                    ...(mode === 'subscription' && trialDays > 0
                        ? { trialDays, setupAmount, recurringAmount }
                        : mode === 'subscription'
                          ? { trialDays: 0, setupAmount: 0, recurringAmount }
                          : {}),
                    amount,
                    currency: 'INR',
                    title,
                    customerEmail: userEmail || user?.email,
                    returnUrl,
                    cancelUrl,
                    metadata: {
                        userId: canonicalUserId,
                        userEmail: userEmail || user?.email,
                        planId: selectedBasePlanId,
                        externalPlanId: extMeta.externalPlanId,
                        planTier: extMeta.planTier,
                        type,
                        days,
                        trialDays,
                        setupAmount,
                        recurringAmount,
                        checkoutKind,
                        projectIds: validProjectIds,
                        slotCount,
                        unitPriceInr: EXTRA_PROJECT_PRICE_INR,
                    },
                };
                const remoteRes = await fetch(`${identityServer}/api/v1/checkout/sessions`, {
                    method: 'POST',
                    headers: { 'Content-Type': 'application/json' },
                    body: JSON.stringify(requestPayload),
                });

                if (remoteRes.ok) {
                    const remoteData: any = await remoteRes.json();
                    const remoteSessionId =
                        remoteData.sessionId ||
                        remoteData.id ||
                        remoteData.session?.id ||
                        remoteData.data?.sessionId;
                    if (remoteSessionId) {
                        try {
                            const curMeta = parseBillingMetadata(user?.billingMetadata);
                            const pending = Array.isArray(curMeta.pendingCheckoutSessions)
                                ? curMeta.pendingCheckoutSessions
                                : [];
                            const nextPending = [
                                ...pending.filter((s: any) => s?.sessionId !== remoteSessionId),
                                {
                                    sessionId: remoteSessionId,
                                    userId: canonicalUserId,
                                    planId: selectedBasePlanId,
                                    externalPlanId: extMeta.externalPlanId,
                                    planTier: extMeta.planTier,
                                    type,
                                    days,
                                    trialDays,
                                    setupAmount,
                                    recurringAmount,
                                    checkoutKind,
                                    projectIds: validProjectIds,
                                    slotCount,
                                    amount,
                                    currency: 'INR',
                                    createdAt: new Date().toISOString(),
                                },
                            ].slice(-10);
                            if (user?.id) {
                                await db.user.update({
                                    where: { id: user.id },
                                    data: { billingMetadata: { ...curMeta, pendingCheckoutSessions: nextPending } },
                                });
                            }
                        } catch (_) {}

                        const remoteRawUrl =
                            remoteData.checkoutUrl ||
                            remoteData.url ||
                            remoteData.session?.checkoutUrl ||
                            remoteData.data?.checkoutUrl;
                        const canonicalBase = `${payPortalUrl}/checkout/${encodeURIComponent(remoteSessionId)}`;
                        let checkoutUrl = canonicalBase;
                        if (typeof remoteRawUrl === 'string' && remoteRawUrl.trim().length > 0) {
                            try {
                                const parsed = new URL(remoteRawUrl);
                                const targetPortal = new URL(payPortalUrl);
                                // api.180core.cloud may return profile.180core.cloud which uses legacy Razorpay order_id instead of subscription_id.
                                // Route directly to 180 Pay's canonical portal (pay.vaishora.com) without custom query overrides.
                                if (parsed.hostname === 'profile.180core.cloud' || parsed.hostname === '180core.cloud') {
                                    parsed.protocol = targetPortal.protocol;
                                    parsed.hostname = targetPortal.hostname;
                                    parsed.port = targetPortal.port;
                                }
                                checkoutUrl = parsed.toString();
                            } catch {
                                checkoutUrl = canonicalBase;
                            }
                        }

                        return {
                            checkoutUrl,
                            sessionId: remoteSessionId,
                            status: remoteData.status || 'pending',
                            provider: '180_pay',
                            amount,
                            recurringAmount,
                            trialDays,
                            setupAmount,
                            currency: 'INR',
                            planId: selectedBasePlanId,
                            externalPlanId: extMeta.externalPlanId,
                            planTier: extMeta.planTier,
                            type,
                            days,
                            checkoutKind,
                            projectIds: validProjectIds,
                            slotCount,
                        };
                    }
                } else {
                    const errBody = await remoteRes.text().catch(() => '');
                    console.warn(`[SocialBillingService] 180 Pay session creation returned ${remoteRes.status}: ${errBody}`);
                }
            } catch (err: any) {
                console.warn('[SocialBillingService] 180 Pay session creation failed:', err.message);
                if (process.env.NODE_ENV === 'production' || process.env.STRICT_BILLING_CHECKOUT === 'true') {
                    throw Object.assign(
                        new Error(`180 Pay checkout is temporarily unavailable: ${err.message || 'upstream error'}`),
                        { statusCode: 502, code: 'CHECKOUT_UNAVAILABLE' }
                    );
                }
            }
        }

        if (process.env.NODE_ENV === 'production' || process.env.STRICT_BILLING_CHECKOUT === 'true') {
            throw Object.assign(
                new Error('180 Pay checkout is not configured or unavailable on the server.'),
                { statusCode: 502, code: 'CHECKOUT_UNAVAILABLE' }
            );
        }

        const sessionId = `sub_${Date.now()}_${Math.random().toString(36).substring(2, 9)}`;
        let activatedPass: any = null;
        let extraActivation: any = null;

        if (checkoutKind === 'base' || checkoutKind === 'base_and_extra') {
            activatedPass = await this.activatePass(canonicalUserId, {
                type,
                planId: selectedBasePlanId,
                days,
                amount: checkoutKind === 'base' ? amount : selectedPlanDef.priceInr,
                recurringAmountInr: recurringAmount,
                billingStatus: trialDays > 0 ? 'TRIALING' : 'ACTIVE',
                isAutopayTrial: trialDays > 0,
                autoPayEnabled: mode === 'subscription',
                sessionId,
                userEmail: userEmail || user?.email,
            });
        }
        if (checkoutKind === 'extra_projects' || checkoutKind === 'new_extra_slot' || checkoutKind === 'base_and_extra') {
            extraActivation = await this.activateExtraProjects(canonicalUserId, {
                checkoutKind: checkoutKind === 'new_extra_slot' ? 'new_extra_slot' : 'extra_projects',
                projectIds: validProjectIds,
                slotCount,
                amount: checkoutKind === 'base_and_extra' ? calculateExtraProjectsAmountInr(validProjectIds.length) : amount,
                sessionId,
                userEmail: userEmail || user?.email,
            });
        }

        const baseUrl = process.env.API_BASE_URL || 'https://api.180workspace.com';
        const checkoutUrl = `${baseUrl}/api/v1/social-media/billing/pay-modal?session_id=${sessionId}&planId=${encodeURIComponent(selectedBasePlanId)}&type=${type}&days=${days}&amount=${amount}&recurringAmount=${recurringAmount}&trialDays=${trialDays}&checkoutKind=${encodeURIComponent(checkoutKind)}&returnUrl=${encodeURIComponent(returnUrl)}`;

        return {
            checkoutUrl,
            sessionId,
            status: 'completed',
            provider: 'local_fallback',
            amount,
            recurringAmount,
            trialDays,
            setupAmount,
            currency: 'INR',
            planId: selectedBasePlanId,
            externalPlanId: extMeta.externalPlanId,
            planTier: extMeta.planTier,
            type,
            days,
            checkoutKind,
            projectIds: validProjectIds,
            slotCount,
            pass: activatedPass,
            extraActivation,
        };
    }

    static async verifyCheckoutSession(sessionId: string, userId: string, userEmail?: string) {
        const identityServer = (process.env.IDENTITY_SERVER_URL || 'https://api.180core.cloud').replace(/\/+$/, '');
        const clientId = process.env['180_CLIENT_ID'] || process.env.ONE_EIGHTY_CLIENT_ID;
        const clientSecret = process.env['180_CLIENT_SECRET'] || process.env.ONE_EIGHTY_CLIENT_SECRET;
        const headers: Record<string, string> = { Accept: 'application/json' };
        if (clientId) headers['x-client-id'] = clientId;
        if (clientSecret) headers['x-client-secret'] = clientSecret;

        const statusRes = await fetch(`${identityServer}/api/v1/checkout/sessions/${encodeURIComponent(sessionId)}/status`, {
            method: 'GET',
            headers,
        });
        if (!statusRes.ok) {
            throw new Error(`180 Pay session status check failed (HTTP ${statusRes.status})`);
        }
        const rawData: any = await statusRes.json();
        const data: any = this.unwrapRemoteSessionPayload(rawData);
        const state = String(data.status || data.paymentStatus || data.payment_status || '').toLowerCase();
        const isSettled = this.isRemoteSessionPaid(rawData);
        const callerUser = await this.resolveUser(userId, userEmail);
        const callerMeta = parseBillingMetadata(callerUser?.billingMetadata);
        const meta = data.metadata || rawData.metadata || {};

        if (meta.userId && callerUser?.id) {
            const knownCallerIds = new Set(
                [callerUser.id, callerUser.ssoId, userId].filter(Boolean).map((v) => String(v).trim())
            );
            const targetMetaId = String(meta.userId).trim();
            const emailMatches = Boolean(
                meta.userEmail &&
                callerUser.email &&
                String(meta.userEmail).trim().toLowerCase() === String(callerUser.email).trim().toLowerCase()
            );
            if (!knownCallerIds.has(targetMetaId) && !emailMatches) {
                throw Object.assign(new Error('Checkout session belongs to a different account.'), {
                    statusCode: 403,
                    code: 'SESSION_OWNERSHIP_MISMATCH',
                });
            }
        }

        if (!isSettled && ['failed', 'expired', 'cancelled', 'canceled'].includes(state)) {
            if (callerUser?.id && Array.isArray(callerMeta.pendingCheckoutSessions)) {
                const pruned = callerMeta.pendingCheckoutSessions.filter((s: any) => s?.sessionId !== sessionId);
                if (pruned.length !== callerMeta.pendingCheckoutSessions.length) {
                    try {
                        await (prisma as any).user.update({
                            where: { id: callerUser.id },
                            data: { billingMetadata: { ...callerMeta, pendingCheckoutSessions: pruned } },
                        });
                    } catch (_) {}
                }
            }
        }

        let pass: any = null;
        let extraActivation: any = null;
        let outSubId: string | null = null;
        let outRzpSubId: string | null = null;
        let outSubStatus: string | null = null;
        if (isSettled) {
            const storedPending = Array.isArray(callerMeta.pendingCheckoutSessions)
                ? callerMeta.pendingCheckoutSessions.find((s: any) => s?.sessionId === sessionId)
                : null;

            const checkoutKind: CheckoutKind =
                meta.checkoutKind || storedPending?.checkoutKind || 'base';
            const resolvedPlanId = (meta.planId || storedPending?.planId) as PaidPlanId | undefined;
            const resolvedType = (meta.type || storedPending?.type) === 'recharge' ? 'recharge' : 'monthly';
            const resolvedDays = meta.days
                ? parseInt(String(meta.days), 10)
                : (storedPending?.days ? parseInt(String(storedPending.days), 10) : undefined);
            const resolvedProjectIds = Array.isArray(meta.projectIds)
                ? meta.projectIds
                : (Array.isArray(storedPending?.projectIds) ? storedPending.projectIds : []);
            const resolvedSlotCount = meta.slotCount
                ? parseInt(String(meta.slotCount), 10)
                : (storedPending?.slotCount ? parseInt(String(storedPending.slotCount), 10) : 1);
            const targetUser = meta.userId || storedPending?.userId || userId;
            const targetMail = meta.userEmail || userEmail;
            const txId = data.transactionId || data.paymentId || data.payment_id || rawData.transactionId;
            const paidAmount = data.amount !== undefined && data.amount !== null ? Number(data.amount) : storedPending?.amount;
            const remoteSubscriptionId =
                data.subscriptionId ||
                rawData.subscriptionId ||
                data.recurringSubscriptionId ||
                rawData.recurringSubscriptionId ||
                data.subscription?.id ||
                storedPending?.subscriptionId ||
                undefined;
            const razorpaySubscriptionId =
                data.razorpaySubscriptionId ||
                rawData.razorpaySubscriptionId ||
                data.razorpay_subscription_id ||
                data.subscription?.razorpaySubscriptionId ||
                undefined;
            const remoteSubStatus = String(
                data.subscriptionStatus || rawData.subscriptionStatus || data.subscription?.status || ''
            ).toUpperCase();
            outSubId = remoteSubscriptionId ? String(remoteSubscriptionId) : null;
            outRzpSubId = razorpaySubscriptionId ? String(razorpaySubscriptionId) : null;
            outSubStatus = remoteSubStatus || null;

            if (checkoutKind === 'base' || checkoutKind === 'base_and_extra') {
                const expectedBasePlanId: PaidPlanId = resolvedPlanId
                    ? (isValidPaidPlanId(resolvedPlanId) ? resolvedPlanId : normalizePaidPlanId(resolvedPlanId))
                    : 'pro_1500';
                const expectedBaseInr = TRIMQA_PLAN_CATALOG[expectedBasePlanId].priceInr;
                const isTrialMandate = Boolean(
                    checkoutKind === 'base' &&
                        (remoteSubStatus === 'TRIALING' ||
                            Number(storedPending?.trialDays) > 0 ||
                            (Number(meta.trialDays) > 0 && Number(meta.setupAmount) === 1 && (remoteSubscriptionId || razorpaySubscriptionId || state === 'trialing')))
                );
                const trialMandateDays = Math.max(
                    1,
                    Number(meta.trialDays || storedPending?.trialDays || 2) || 2
                );
                outSubStatus = outSubStatus || (isTrialMandate ? 'TRIALING' : 'ACTIVE');
                const requiredFloorInr = isTrialMandate
                    ? Math.max(1, Number(meta.setupAmount || storedPending?.setupAmount || 1))
                    : expectedBaseInr;
                if (typeof paidAmount === 'number' && Number.isFinite(paidAmount) && paidAmount < requiredFloorInr && (paidAmount > 0 || !isTrialMandate)) {
                    throw Object.assign(
                        new Error(`Paid amount ₹${paidAmount} is less than required ₹${requiredFloorInr} for ${expectedBasePlanId}.`),
                        { statusCode: 403, code: 'PAYMENT_AMOUNT_MISMATCH' },
                    );
                }
                pass = await this.activatePass(targetUser, {
                    type: resolvedType,
                    planId: expectedBasePlanId,
                    days: isTrialMandate ? trialMandateDays : resolvedDays,
                    amount: isTrialMandate ? (paidAmount || requiredFloorInr) : (checkoutKind === 'base' ? (paidAmount || expectedBaseInr) : expectedBaseInr),
                    recurringAmountInr: expectedBaseInr,
                    billingStatus: isTrialMandate ? 'TRIALING' : 'ACTIVE',
                    isAutopayTrial: isTrialMandate,
                    autoPayEnabled: Boolean(remoteSubscriptionId || razorpaySubscriptionId || isTrialMandate || Number(meta.trialDays) > 0),
                    remoteSubscriptionId: remoteSubscriptionId ? String(remoteSubscriptionId) : undefined,
                    razorpaySubscriptionId: razorpaySubscriptionId ? String(razorpaySubscriptionId) : undefined,
                    nextBillingDate: data.nextBillingDate || data.trialEndsAt || rawData.nextBillingDate,
                    sessionId,
                    transactionId: txId,
                    userEmail: targetMail,
                });
            }
            if (checkoutKind === 'extra_projects' || checkoutKind === 'new_extra_slot' || checkoutKind === 'base_and_extra') {
                const expectedExtraInr =
                    checkoutKind === 'new_extra_slot'
                        ? calculateExtraProjectsAmountInr(resolvedSlotCount)
                        : calculateExtraProjectsAmountInr(Math.max(1, resolvedProjectIds.length));
                if (
                    checkoutKind !== 'base_and_extra' &&
                    typeof paidAmount === 'number' &&
                    Number.isFinite(paidAmount) &&
                    paidAmount > 0 &&
                    paidAmount < expectedExtraInr
                ) {
                    throw Object.assign(
                        new Error(`Paid amount ₹${paidAmount} is less than required ₹${expectedExtraInr} for extra project slot(s).`),
                        { statusCode: 403, code: 'PAYMENT_AMOUNT_MISMATCH' },
                    );
                }
                extraActivation = await this.activateExtraProjects(targetUser, {
                    checkoutKind: checkoutKind === 'new_extra_slot' ? 'new_extra_slot' : 'extra_projects',
                    projectIds: resolvedProjectIds,
                    slotCount: resolvedSlotCount,
                    amount:
                        checkoutKind === 'base_and_extra'
                            ? calculateExtraProjectsAmountInr(resolvedProjectIds.length)
                            : (paidAmount || expectedExtraInr),
                    sessionId,
                    transactionId: txId,
                    userEmail: targetMail,
                });
            }
        }

        return {
            sessionId,
            status: state || 'pending',
            settled: isSettled,
            subscriptionId: outSubId,
            razorpaySubscriptionId: outRzpSubId,
            subscriptionStatus: outSubStatus,
            pass,
            extraActivation,
        };
    }

    private static verifyWebhookHmac(rawBuffer: Buffer, headers: Record<string, any>, secret: string): boolean {
        const signatureHeader = String(headers?.['x-180-signature'] || headers?.['X-180-Signature'] || '').trim();
        if (!signatureHeader) return false;

        let timestamp = String(headers?.['x-180-timestamp'] || headers?.['X-180-Timestamp'] || '').trim();
        let sigValue = signatureHeader.replace(/^sha256=/i, '');

        // Support Stripe/180-style header: "t=1735689600,v1=<hex>"
        if (signatureHeader.includes('v1=')) {
            const parts = Object.fromEntries(
                signatureHeader.split(',').map((part) => {
                    const eqIdx = part.indexOf('=');
                    return eqIdx > 0
                        ? [part.slice(0, eqIdx).trim(), part.slice(eqIdx + 1).trim()]
                        : [part.trim(), ''];
                })
            );
            if (parts.t) timestamp = parts.t;
            if (parts.v1) sigValue = parts.v1;
        }

        const candidateSecrets = Array.from(
            new Set(
                [
                    secret,
                    process.env['180_WEBHOOK_SECRET'],
                    process.env.ONE_EIGHTY_WEBHOOK_SECRET,
                    process.env['180_CLIENT_SECRET'],
                    process.env.ONE_EIGHTY_CLIENT_SECRET,
                ]
                    .map((s) => String(s || '').trim())
                    .filter(Boolean)
            )
        );

        const rawString = rawBuffer.toString('utf8');
        const sigBuf = Buffer.from(sigValue, 'utf8');

        for (const sec of candidateSecrets) {
            const payloadsToCheck = timestamp ? [`${timestamp}.${rawString}`, rawBuffer] : [rawBuffer];
            for (const candidatePayload of payloadsToCheck) {
                const digest = crypto.createHmac('sha256', sec).update(candidatePayload).digest('hex');
                const digBuf = Buffer.from(digest, 'utf8');
                if (sigBuf.length === digBuf.length && crypto.timingSafeEqual(sigBuf, digBuf)) {
                    return true;
                }
            }
        }
        return false;
    }

    static async handleWebhook(rawOrParsedBody: any, headers?: Record<string, any>): Promise<any> {
        const secret =
            process.env['180_WEBHOOK_SECRET'] ||
            process.env.ONE_EIGHTY_WEBHOOK_SECRET ||
            process.env['180_CLIENT_SECRET'] ||
            process.env.ONE_EIGHTY_CLIENT_SECRET;

        if (process.env.NODE_ENV === 'production' && !secret) {
            const err: any = new Error('Webhook signing secret is not configured in production.');
            err.statusCode = 401;
            throw err;
        }

        const signatureHeader =
            headers?.['x-180-signature'] || headers?.['X-180-Signature'];
        const rawBuffer = Buffer.isBuffer(rawOrParsedBody)
            ? rawOrParsedBody
            : Buffer.from(
                  typeof rawOrParsedBody === 'string'
                      ? rawOrParsedBody
                      : JSON.stringify(rawOrParsedBody || {})
              );

        if (secret && signatureHeader) {
            if (!this.verifyWebhookHmac(rawBuffer, headers || {}, secret)) {
                const err: any = new Error('Invalid X-180-Signature');
                err.statusCode = 401;
                throw err;
            }
        } else if (secret && !signatureHeader) {
            const err: any = new Error('Missing X-180-Signature header');
            err.statusCode = 401;
            throw err;
        }

        const payload = Buffer.isBuffer(rawOrParsedBody) || typeof rawOrParsedBody === 'string'
            ? JSON.parse(rawBuffer.toString('utf8'))
            : rawOrParsedBody;

        const eventType = String(payload?.type || payload?.event || '').toLowerCase();
        const obj = payload?.data?.object || payload?.data || payload;
        const meta = obj?.metadata || payload?.metadata || {};
        const targetUserId = meta.userId || obj?.userId || payload?.userId;
        const targetEmail = meta.userEmail || obj?.customerEmail || payload?.email;
        const remoteSubscriptionId =
            String(
                obj?.subscriptionId ||
                    obj?.subscription_id ||
                    obj?.subscription?.id ||
                    (String(obj?.id || '').startsWith('sub_') ? obj.id : '')
            ).trim() || undefined;
        const razorpaySubscriptionId =
            String(
                obj?.razorpaySubscriptionId ||
                    obj?.razorpay_subscription_id ||
                    obj?.subscription?.razorpaySubscriptionId ||
                    ''
            ).trim() || undefined;
        const nextBillingDate = obj?.nextBillingDate || obj?.next_billing_date || obj?.currentPeriodEnd || obj?.trialEndsAt;

        const bumpUserBillingCaches = async (u: any) => {
            if (!u?.id) return;
            await Promise.all([
                bumpNamespaceVersion(`billing:${u.id}`),
                targetUserId ? bumpNamespaceVersion(`billing:${targetUserId}`) : Promise.resolve(),
                bumpNamespaceVersion(`proj:${u.id}`),
                invalidateCanonicalUserCache(String(u.id), u.ssoId, u.email),
            ]).catch(() => {});
        };

        if (['subscription.cancelled', 'subscription.canceled', 'subscription.expired', 'charge.refunded'].includes(eventType)) {
            const user = await this.resolveUserForWebhook(targetUserId, targetEmail, remoteSubscriptionId, razorpaySubscriptionId);
            if (user?.id) {
                const curMeta = parseBillingMetadata(user?.billingMetadata);
                if (curMeta.creatorPass) {
                    const immediateExpire = eventType === 'subscription.expired' || eventType === 'charge.refunded';
                    await (prisma as any).user.update({
                        where: { id: user.id },
                        data: {
                            billingMetadata: {
                                ...curMeta,
                                creatorPass: {
                                    ...curMeta.creatorPass,
                                    status: immediateExpire ? 'EXPIRED' : 'CANCELLED',
                                    cancelAtPeriodEnd: true,
                                    autoRenew: false,
                                    autoPayEnabled: false,
                                    ...(immediateExpire ? { expiresAt: new Date().toISOString() } : {}),
                                },
                            },
                            subscriptionStatus: immediateExpire ? 'expired' : 'cancelled',
                        },
                    });
                    await bumpUserBillingCaches(user);
                }
            }
            return { received: true, status: 'processed', eventType };
        }

        if (eventType === 'subscription.paused' || eventType === 'subscription.resumed') {
            const user = await this.resolveUserForWebhook(targetUserId, targetEmail, remoteSubscriptionId, razorpaySubscriptionId);
            if (user?.id) {
                const curMeta = parseBillingMetadata(user?.billingMetadata);
                if (curMeta.creatorPass) {
                    const isPause = eventType === 'subscription.paused';
                    const isTrialPass = Boolean(curMeta.creatorPass.isAutopayTrial);
                    const nextStatus = isPause ? 'PAUSED' : (isTrialPass ? 'TRIALING' : 'ACTIVE');
                    await (prisma as any).user.update({
                        where: { id: user.id },
                        data: {
                            billingMetadata: {
                                ...curMeta,
                                creatorPass: {
                                    ...curMeta.creatorPass,
                                    status: nextStatus,
                                    autoPayEnabled: !isPause,
                                    autoRenew: !isPause,
                                    ...(nextBillingDate && !isPause ? { nextBillingDate: String(nextBillingDate) } : {}),
                                },
                            },
                            subscriptionStatus: isPause ? 'paused' : (isTrialPass ? 'trial' : 'active'),
                        },
                    });
                    await bumpUserBillingCaches(user);
                }
            }
            return { received: true, status: 'processed', eventType };
        }

        if (
            eventType === 'subscription.payment_failed' ||
            eventType === 'subscription.halted' ||
            eventType === 'subscription.pending' ||
            eventType === 'invoice.payment_failed' ||
            eventType === 'payment.failed'
        ) {
            const user = await this.resolveUserForWebhook(targetUserId, targetEmail, remoteSubscriptionId, razorpaySubscriptionId);
            if (user?.id) {
                const rawReason = String(
                    obj?.failureReason ||
                        obj?.error_reason ||
                        obj?.error_description ||
                        obj?.reason ||
                        payload?.reason ||
                        ''
                ).trim();
                const isInsufficient = /insufficient|low.?balance|balance/i.test(rawReason);
                const readableFailure = isInsufficient
                    ? 'Insufficient balance in your bank/UPI account. Add funds and pay to unlock Trimqa.'
                    : (rawReason || 'AutoPay renewal failed or mandate was declined. Choose a plan to update payment and unlock Trimqa.');
                const curMeta = parseBillingMetadata(user?.billingMetadata);
                if (curMeta.creatorPass) {
                    await (prisma as any).user.update({
                        where: { id: user.id },
                        data: {
                            billingMetadata: {
                                ...curMeta,
                                creatorPass: {
                                    ...curMeta.creatorPass,
                                    status: 'PAST_DUE',
                                    autoPayEnabled: false,
                                    autoRenew: false,
                                    lastPaymentFailedAt: new Date().toISOString(),
                                    lastPaymentFailureReason: readableFailure,
                                },
                            },
                            subscriptionStatus: 'past_due',
                        },
                    });
                    void NotificationService.dispatch({
                        userId: String(user.id),
                        type: 'subscription_payment_failed',
                        title: isInsufficient ? 'AutoPay failed — Insufficient balance' : 'AutoPay renewal failed',
                        message: readableFailure,
                        route: '/billing',
                        link: '/billing',
                        skipPreferenceCheck: true,
                    }).catch(() => {});
                    await bumpUserBillingCaches(user);
                }
            }
            return { received: true, status: 'processed', eventType };
        }

        if (eventType === 'subscription.trial_verified' || eventType === 'subscription.authenticated') {
            const user = await this.resolveUserForWebhook(targetUserId, targetEmail, remoteSubscriptionId, razorpaySubscriptionId);
            if (user?.id) {
                const curMeta = parseBillingMetadata(user?.billingMetadata);
                if (curMeta.creatorPass) {
                    await (prisma as any).user.update({
                        where: { id: user.id },
                        data: {
                            billingMetadata: {
                                ...curMeta,
                                autopayTrialUsed: true,
                                creatorPass: {
                                    ...curMeta.creatorPass,
                                    autoPayEnabled: true,
                                    autoRenew: true,
                                    ...(remoteSubscriptionId ? { remoteSubscriptionId } : {}),
                                    ...(razorpaySubscriptionId ? { razorpaySubscriptionId } : {}),
                                    mandateVerifiedAt: new Date().toISOString(),
                                },
                            },
                        },
                    });
                    await Promise.all([
                        this.cacheSubscriptionUserLink(
                            String(user.id),
                            remoteSubscriptionId || curMeta.creatorPass.remoteSubscriptionId,
                            razorpaySubscriptionId || curMeta.creatorPass.razorpaySubscriptionId
                        ),
                        bumpUserBillingCaches(user),
                    ]);
                } else {
                    const resolvedPlanId = (meta.planId || obj?.planId || payload?.planId) as PaidPlanId | undefined;
                    const webhookPlanId: PaidPlanId = resolvedPlanId
                        ? (isValidPaidPlanId(resolvedPlanId) ? resolvedPlanId : normalizePaidPlanId(resolvedPlanId))
                        : 'starter_500';
                    const trialLenDays = Math.max(1, Number(meta.trialDays || obj?.trialDays || 2) || 2);
                    await this.activatePass(user.id, {
                        type: 'monthly',
                        planId: webhookPlanId,
                        days: trialLenDays,
                        amount: obj?.amount ? Number(obj.amount) : 1,
                        recurringAmountInr: TRIMQA_PLAN_CATALOG[webhookPlanId].priceInr,
                        billingStatus: 'TRIALING',
                        isAutopayTrial: true,
                        autoPayEnabled: true,
                        remoteSubscriptionId,
                        razorpaySubscriptionId,
                        nextBillingDate: nextBillingDate ? String(nextBillingDate) : undefined,
                        sessionId: obj?.sessionId || payload?.sessionId || (remoteSubscriptionId ? `sub_trial_${remoteSubscriptionId}` : undefined),
                        transactionId: String(obj?.paymentId || obj?.razorpayPaymentId || ''),
                        userEmail: targetEmail || user.email,
                    });
                }
            }
            return { received: true, status: 'processed', eventType };
        }

        const isIgnorableEvent =
            eventType &&
            ![
                'payment.succeeded',
                'payment.captured',
                'payment.paid',
                'checkout.session.completed',
                'checkout.completed',
                'checkout_session.completed',
                'subscription.activated',
                'subscription.renewed',
                'subscription.charged',
                'invoice.paid',
                'order.paid',
                'monthly',
                'recharge',
            ].includes(eventType);

        if (isIgnorableEvent) {
            return { received: true, status: 'ignored', eventType };
        }

        const isRenewalEvent = eventType === 'subscription.renewed' || eventType === 'subscription.charged' || eventType === 'invoice.paid';
        const transactionId =
            String(obj?.transactionId || obj?.paymentId || obj?.payment_id || payload?.transactionId || '').trim() ||
            undefined;
        const idempotentSessionId = isRenewalEvent
            ? (String(payload?.id || obj?.invoiceId || transactionId || obj?.id || '').trim() || undefined)
            : (String(
                  obj?.sessionId ||
                  obj?.checkoutSessionId ||
                  obj?.checkout_session_id ||
                  obj?.id ||
                  payload?.sessionId ||
                  payload?.id ||
                  ''
              ).trim() || undefined);

        const resolvedWebhookUser = await this.resolveUserForWebhook(
            targetUserId,
            targetEmail,
            remoteSubscriptionId,
            razorpaySubscriptionId
        );
        const effectiveTargetUserId = targetUserId || resolvedWebhookUser?.id;
        const effectiveTargetEmail = targetEmail || resolvedWebhookUser?.email;

        if (effectiveTargetUserId || effectiveTargetEmail) {
            const existingPassPlan = parseBillingMetadata(resolvedWebhookUser?.billingMetadata)?.creatorPass?.planId;
            const checkoutKind: CheckoutKind = meta.checkoutKind || 'base';
            const resolvedPlanId = (meta.planId || obj?.planId || payload?.planId || (isRenewalEvent ? existingPassPlan : undefined)) as PaidPlanId | undefined;
            const resolvedType = (meta.type || payload?.type) === 'recharge' ? 'recharge' : 'monthly';
            const resolvedDays = meta.days || payload?.days ? parseInt(String(meta.days || payload?.days), 10) : undefined;
            const resolvedAmount = obj?.amount !== undefined && obj?.amount !== null
                ? Number(obj.amount)
                : (payload?.amount !== undefined && payload?.amount !== null ? Number(payload.amount) : undefined);
            const resolvedProjectIds = Array.isArray(meta.projectIds) ? meta.projectIds : [];
            const resolvedSlotCount = meta.slotCount ? parseInt(String(meta.slotCount), 10) : 1;

            if (checkoutKind === 'base' || checkoutKind === 'base_and_extra') {
                const webhookPlanId: PaidPlanId = resolvedPlanId
                    ? (isValidPaidPlanId(resolvedPlanId) ? resolvedPlanId : normalizePaidPlanId(resolvedPlanId))
                    : 'pro_1500';
                const expectedBaseInr = TRIMQA_PLAN_CATALOG[webhookPlanId].priceInr;
                const objStatusUpper = String(obj?.status || obj?.subscriptionStatus || '').toUpperCase();
                const metaTrialDays = Number(meta.trialDays || 0);
                const isTrialActivation =
                    eventType === 'subscription.activated' &&
                    !isRenewalEvent &&
                    (objStatusUpper === 'TRIALING' || metaTrialDays > 0 || Number(meta.setupAmount) === 1);
                const requiredFloorInr = isTrialActivation
                    ? Math.max(1, Number(meta.setupAmount || 1))
                    : expectedBaseInr;

                if (typeof resolvedAmount === 'number' && Number.isFinite(resolvedAmount) && resolvedAmount < requiredFloorInr && (resolvedAmount > 0 || !isTrialActivation)) {
                    const err: any = new Error(`Webhook amount mismatch: paid ₹${resolvedAmount} < ₹${requiredFloorInr}`);
                    err.statusCode = 403;
                    throw err;
                }
                await this.activatePass(effectiveTargetUserId || String(effectiveTargetEmail), {
                    type: resolvedType,
                    planId: webhookPlanId,
                    days: isTrialActivation ? (metaTrialDays > 0 ? metaTrialDays : 2) : resolvedDays,
                    amount: resolvedAmount || (isTrialActivation ? 1 : expectedBaseInr),
                    recurringAmountInr: expectedBaseInr,
                    billingStatus: isTrialActivation ? 'TRIALING' : 'ACTIVE',
                    isAutopayTrial: isTrialActivation,
                    autoPayEnabled: Boolean(
                        remoteSubscriptionId || razorpaySubscriptionId || isTrialActivation || eventType.startsWith('subscription.')
                    ),
                    remoteSubscriptionId,
                    razorpaySubscriptionId,
                    nextBillingDate: nextBillingDate ? String(nextBillingDate) : undefined,
                    forceRenewCycle: isRenewalEvent,
                    useRemotePeriodAsExpiry: isRenewalEvent,
                    sessionId: idempotentSessionId,
                    transactionId,
                    userEmail: effectiveTargetEmail,
                });
            }
            if (checkoutKind === 'extra_projects' || checkoutKind === 'new_extra_slot' || checkoutKind === 'base_and_extra') {
                const expectedExtraInr =
                    checkoutKind === 'new_extra_slot'
                        ? calculateExtraProjectsAmountInr(resolvedSlotCount)
                        : calculateExtraProjectsAmountInr(Math.max(1, resolvedProjectIds.length));
                if (
                    checkoutKind !== 'base_and_extra' &&
                    typeof resolvedAmount === 'number' &&
                    Number.isFinite(resolvedAmount) &&
                    resolvedAmount < expectedExtraInr
                ) {
                    const err: any = new Error(`Webhook amount mismatch: paid ₹${resolvedAmount} < ₹${expectedExtraInr}`);
                    err.statusCode = 403;
                    throw err;
                }
                await this.activateExtraProjects(effectiveTargetUserId || String(effectiveTargetEmail), {
                    checkoutKind: checkoutKind === 'new_extra_slot' ? 'new_extra_slot' : 'extra_projects',
                    projectIds: resolvedProjectIds,
                    slotCount: resolvedSlotCount,
                    amount: resolvedAmount,
                    sessionId: idempotentSessionId,
                    transactionId,
                    userEmail: effectiveTargetEmail,
                });
            }
        }

        return { received: true, status: 'processed', eventType: eventType || 'legacy' };
    }

    static async cancelSubscription(userId: string, userEmail?: string, reason?: string) {
        const db = prisma as any;
        const user = await this.resolveUser(userId, userEmail);
        const currentMeta = parseBillingMetadata(user?.billingMetadata);
        const existingPass = currentMeta.creatorPass;
        const now = Date.now();

        if (!existingPass?.expiresAt || new Date(existingPass.expiresAt).getTime() <= now) {
            throw Object.assign(
                new Error('No active subscription or pass found to cancel.'),
                { statusCode: 400, code: 'NO_ACTIVE_PLAN' }
            );
        }

        if (existingPass.cancelAtPeriodEnd || existingPass.status === 'CANCELLED') {
            return {
                cancelled: true,
                alreadyCancelled: true,
                refundIssued: false,
                refundPolicy: 'no_refund' as const,
                status: await this.getBillingStatus(user.id, userEmail),
            };
        }

        const cancelledAt = new Date(now).toISOString();
        const updatedPass = {
            ...existingPass,
            status: 'CANCELLED',
            autoRenew: false,
            autoPayEnabled: false,
            cancelAtPeriodEnd: true,
            cancelledAt,
            cancelledBy: user.id,
            cancelReason: typeof reason === 'string' && reason.trim() ? reason.trim().slice(0, 300) : null,
            refundIssued: false,
            refundPolicy: 'no_refund',
        };

        await db.user.update({
            where: { id: user.id },
            data: {
                billingMetadata: {
                    ...currentMeta,
                    creatorPass: updatedPass,
                },
                subscriptionStatus: 'cancelled',
            },
        });
        await Promise.all([
            bumpNamespaceVersion(`billing:${user.id}`),
            bumpNamespaceVersion(`proj:${user.id}`),
            invalidateCanonicalUserCache(String(user.id), user.ssoId, user.email),
        ]).catch(() => {});

        const remoteSubId = existingPass.remoteSubscriptionId || existingPass.subscriptionId;
        if (remoteSubId) {
            const { identityServer, clientId, clientSecret } = this.get180PayCredentials();
            fetch(`${identityServer}/api/v1/subscriptions/${encodeURIComponent(String(remoteSubId))}/cancel`, {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({
                    clientId,
                    clientSecret,
                    client_id: clientId,
                    client_secret: clientSecret,
                    cancelAtPeriodEnd: true,
                    refund: false,
                }),
            }).catch((err: any) => console.warn('[SocialBillingService] Remote cancel notify warning:', err?.message));
        }

        return {
            cancelled: true,
            alreadyCancelled: false,
            refundIssued: false,
            refundPolicy: 'no_refund' as const,
            message: 'Subscription cancelled. No refund will be issued; access remains until the end of your current period.',
            status: await this.getBillingStatus(user.id, userEmail),
        };
    }

    static async getRemoteSubscription(userId: string, userEmail?: string) {
        const user = await this.resolveUser(userId, userEmail);
        const currentMeta = parseBillingMetadata(user?.billingMetadata);
        const existingPass = currentMeta.creatorPass;
        const remoteSubId = existingPass?.remoteSubscriptionId || existingPass?.subscriptionId;
        let remote: any = null;

        if (remoteSubId) {
            const { identityServer, clientId, clientSecret } = this.get180PayCredentials();
            if (clientId && clientSecret) {
                try {
                    const url = `${identityServer}/api/v1/subscriptions/${encodeURIComponent(String(remoteSubId))}?clientId=${encodeURIComponent(clientId)}&clientSecret=${encodeURIComponent(clientSecret)}`;
                    const res = await fetch(url, { method: 'GET', headers: { Accept: 'application/json' } });
                    if (res.ok) remote = await res.json();
                } catch (_) {}
            }
        }
        return {
            subscriptionId: remoteSubId || null,
            razorpaySubscriptionId: existingPass?.razorpaySubscriptionId || null,
            localPass: existingPass || null,
            remote,
        };
    }

    static async pauseSubscription(userId: string, userEmail?: string) {
        const db = prisma as any;
        const user = await this.resolveUser(userId, userEmail);
        const currentMeta = parseBillingMetadata(user?.billingMetadata);
        const existingPass = currentMeta.creatorPass;
        const now = Date.now();
        if (!existingPass?.expiresAt || new Date(existingPass.expiresAt).getTime() <= now) {
            throw Object.assign(new Error('No active subscription found to pause.'), { statusCode: 400, code: 'NO_ACTIVE_PLAN' });
        }
        const remoteSubId = existingPass.remoteSubscriptionId || existingPass.subscriptionId;
        if (remoteSubId) {
            const { identityServer, clientId, clientSecret } = this.get180PayCredentials();
            if (clientId && clientSecret) {
                await fetch(`${identityServer}/api/v1/subscriptions/${encodeURIComponent(String(remoteSubId))}/pause`, {
                    method: 'POST',
                    headers: { 'Content-Type': 'application/json' },
                    body: JSON.stringify({ clientId, clientSecret }),
                }).catch(() => {});
            }
        }
        await db.user.update({
            where: { id: user.id },
            data: {
                billingMetadata: {
                    ...currentMeta,
                    creatorPass: { ...existingPass, status: 'PAUSED', autoPayEnabled: false, autoRenew: false },
                },
                subscriptionStatus: 'paused',
            },
        });
        await bumpNamespaceVersion(`billing:${user.id}`).catch(() => {});
        return { paused: true, status: await this.getBillingStatus(user.id, userEmail) };
    }

    static async resumeSubscription(userId: string, userEmail?: string) {
        const db = prisma as any;
        const user = await this.resolveUser(userId, userEmail);
        const currentMeta = parseBillingMetadata(user?.billingMetadata);
        const existingPass = currentMeta.creatorPass;
        if (!existingPass) {
            throw Object.assign(new Error('No subscription found to resume.'), { statusCode: 400, code: 'NO_ACTIVE_PLAN' });
        }
        const remoteSubId = existingPass.remoteSubscriptionId || existingPass.subscriptionId;
        if (remoteSubId) {
            const { identityServer, clientId, clientSecret } = this.get180PayCredentials();
            if (clientId && clientSecret) {
                await fetch(`${identityServer}/api/v1/subscriptions/${encodeURIComponent(String(remoteSubId))}/resume`, {
                    method: 'POST',
                    headers: { 'Content-Type': 'application/json' },
                    body: JSON.stringify({ clientId, clientSecret }),
                }).catch(() => {});
            }
        }
        const isTrialPass = Boolean(existingPass.isAutopayTrial);
        await db.user.update({
            where: { id: user.id },
            data: {
                billingMetadata: {
                    ...currentMeta,
                    creatorPass: {
                        ...existingPass,
                        status: isTrialPass ? 'TRIALING' : 'ACTIVE',
                        autoPayEnabled: true,
                        autoRenew: true,
                        cancelAtPeriodEnd: false,
                    },
                },
                subscriptionStatus: isTrialPass ? 'trial' : 'active',
            },
        });
        await bumpNamespaceVersion(`billing:${user.id}`).catch(() => {});
        return { resumed: true, status: await this.getBillingStatus(user.id, userEmail) };
    }

    static async getPlans() {
        return [
            {
                id: TRIMQA_PLAN_CATALOG.starter_500.id,
                externalPlanId: TRIMQA_PLAN_CATALOG.starter_500.externalPlanId,
                planTier: TRIMQA_PLAN_CATALOG.starter_500.planTier,
                name: 'Starter',
                badge: TRIMQA_PLAN_CATALOG.starter_500.badge,
                price: TRIMQA_PLAN_CATALOG.starter_500.priceInr,
                trialDays: 2,
                trialSetupAmountInr: 1,
                currency: 'INR',
                interval: 'monthly',
                billingDays: 30,
                baseIncludedProjects: TRIMQA_PLAN_CATALOG.starter_500.includedProjects,
                maxVideosPerMonth: TRIMQA_PLAN_CATALOG.starter_500.baseVideosPerMonth,
                maxVideoDurationSec: TRIMQA_PLAN_CATALOG.starter_500.maxVideoDurationSec,
                maxRevisionsPerVideo: TRIMQA_PLAN_CATALOG.starter_500.maxRevisionsPerVideo,
                maxConnectedPlatforms: TRIMQA_PLAN_CATALOG.starter_500.maxConnectedPlatforms,
                extraProjectPriceInr: EXTRA_PROJECT_PRICE_INR,
                description: TRIMQA_PLAN_CATALOG.starter_500.tagline,
                features: [...TRIMQA_PLAN_CATALOG.starter_500.highlights],
            },
            {
                id: TRIMQA_PLAN_CATALOG.creator_1000.id,
                externalPlanId: TRIMQA_PLAN_CATALOG.creator_1000.externalPlanId,
                planTier: TRIMQA_PLAN_CATALOG.creator_1000.planTier,
                name: 'Creator',
                badge: TRIMQA_PLAN_CATALOG.creator_1000.badge,
                price: TRIMQA_PLAN_CATALOG.creator_1000.priceInr,
                trialDays: 2,
                trialSetupAmountInr: 1,
                currency: 'INR',
                interval: 'monthly',
                billingDays: 30,
                baseIncludedProjects: TRIMQA_PLAN_CATALOG.creator_1000.includedProjects,
                maxVideosPerMonth: TRIMQA_PLAN_CATALOG.creator_1000.baseVideosPerMonth,
                videosPerExtraProject: TRIMQA_PLAN_CATALOG.creator_1000.videosPerExtraProject,
                maxVideoDurationSec: TRIMQA_PLAN_CATALOG.creator_1000.maxVideoDurationSec,
                maxRevisionsPerVideo: TRIMQA_PLAN_CATALOG.creator_1000.maxRevisionsPerVideo,
                maxConnectedPlatforms: TRIMQA_PLAN_CATALOG.creator_1000.maxConnectedPlatforms,
                extraProjectPriceInr: EXTRA_PROJECT_PRICE_INR,
                description: TRIMQA_PLAN_CATALOG.creator_1000.tagline,
                features: [...TRIMQA_PLAN_CATALOG.creator_1000.highlights],
            },
            {
                id: TRIMQA_PLAN_CATALOG.pro_1500.id,
                externalPlanId: TRIMQA_PLAN_CATALOG.pro_1500.externalPlanId,
                planTier: TRIMQA_PLAN_CATALOG.pro_1500.planTier,
                name: 'Pro',
                badge: TRIMQA_PLAN_CATALOG.pro_1500.badge,
                price: TRIMQA_PLAN_CATALOG.pro_1500.priceInr,
                trialDays: 2,
                trialSetupAmountInr: 1,
                currency: 'INR',
                interval: 'monthly',
                billingDays: 30,
                baseIncludedProjects: TRIMQA_PLAN_CATALOG.pro_1500.includedProjects,
                maxVideosPerMonth: TRIMQA_PLAN_CATALOG.pro_1500.baseVideosPerMonth,
                videosPerExtraProject: TRIMQA_PLAN_CATALOG.pro_1500.videosPerExtraProject,
                maxVideoDurationSec: TRIMQA_PLAN_CATALOG.pro_1500.maxVideoDurationSec,
                maxRevisionsPerVideo: TRIMQA_PLAN_CATALOG.pro_1500.maxRevisionsPerVideo,
                maxConnectedPlatforms: TRIMQA_PLAN_CATALOG.pro_1500.maxConnectedPlatforms,
                extraProjectPriceInr: EXTRA_PROJECT_PRICE_INR,
                description: TRIMQA_PLAN_CATALOG.pro_1500.tagline,
                features: [...TRIMQA_PLAN_CATALOG.pro_1500.highlights],
            },
            {
                id: 'extra_project_monthly',
                name: 'Extra Project Slot',
                price: EXTRA_PROJECT_PRICE_INR,
                currency: 'INR',
                interval: 'monthly',
                videosAdded: 35,
                description: 'Unlock 1 additional isolated project plus +35 AI videos/month (Creator & Pro).',
                features: [
                    '₹650/month per extra project',
                    'Adds +35 AI videos/month automatically across your account',
                    'Full brand isolation, OAuth vault, and AI failover',
                ],
            },
        ];
    }

    static async markWelcomeTourSeen(
        userId: string,
        action: 'claimed' | 'completed' | 'skipped' = 'completed',
        userEmail?: string
    ) {
        const initialUser = await this.resolveUser(userId, userEmail);
        const lockKey = String(initialUser?.id || userId || userEmail || 'creator_user').trim();
        const res = await withAtomicUserTransaction(prisma, lockKey, async (txDb) => {
            const user = typeof txDb?.user?.findUnique === 'function' && initialUser?.id
                ? (await txDb.user.findUnique({ where: { id: initialUser.id } })) || initialUser
                : await this.resolveUser(userId, userEmail);
            const currentMeta = parseBillingMetadata(user?.billingMetadata);
            const nowIso = new Date().toISOString();
            const claimedAt = currentMeta.welcomeTourClaimedAt || nowIso;
            const completedAt =
                action === 'completed' || action === 'skipped'
                    ? (currentMeta.welcomeTourSeenAt || nowIso)
                    : currentMeta.welcomeTourSeenAt;

            const updatedMeta = {
                ...currentMeta,
                welcomeTourClaimedAt: claimedAt,
                ...(completedAt ? { welcomeTourSeenAt: completedAt } : {}),
                welcomeTourLastAction: action,
            };

            if (user?.id && typeof txDb?.user?.update === 'function') {
                await txDb.user
                    .update({
                        where: { id: user.id },
                        data: { billingMetadata: updatedMeta },
                    })
                    .catch(() => {});
            }

            return {
                welcomeTourClaimedAt: claimedAt,
                welcomeTourSeenAt: completedAt || null,
                welcomeTourSeen: Boolean(completedAt),
            };
        });
        await bumpNamespaceVersion(`billing:${lockKey}`);
        await bumpNamespaceVersion(`billing:${userId}`);
        return res;
    }
}

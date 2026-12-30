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
    calculateExtraProjectsAmountInr,
    calculatePlanAmountInr,
    parseBillingMetadata,
    resolveProjectEntitlements,
    warmCachedProjectEntitlements,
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
    planName: string | null;
    dailyRate: number;
    monthlyRate: number;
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
    passDetails?: {
        type: 'monthly' | 'recharge';
        days: number;
        startsAt: string;
        expiresAt: string;
        hoursRemaining: number;
        cancelAtPeriodEnd?: boolean;
        cancelledAt?: string | null;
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

async function isSessionAlreadySettled(txDb: any, sessionId?: string): Promise<boolean> {
    if (!sessionId) return false;
    const redisHit = await cacheGetRaw(`bill:settled:v1:${sessionId}`);
    if (redisHit === '1') return true;
    if (hasRealSettledLedger(txDb)) {
        const existing = await txDb.billingSettledSession.findUnique({ where: { sessionId }, select: { id: true } }).catch(() => null);
        if (existing) {
            await cacheSetRaw(`bill:settled:v1:${sessionId}`, '1', 365 * 24 * 3600, 60);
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
                await cacheSetRaw(`bill:settled:v1:${params.sessionId}`, '1', 365 * 24 * 3600, 60);
                return 'duplicate';
            }
        }
    }
    await cacheSetRaw(`bill:settled:v1:${params.sessionId}`, '1', 365 * 24 * 3600, 60);
    return 'recorded';
}

export class SocialBillingService {
    private static async resolveUser(userId?: string, userEmail?: string): Promise<any> {
        const db = prisma as any;
        try {
            const found = await resolveCanonicalUser({
                userId,
                email: userEmail,
                createIfMissing: Boolean(userId || userEmail),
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
            flat.status || flat.paymentStatus || flat.payment_status || data.status || data.paymentStatus || ''
        ).toLowerCase();
        return ['paid', 'completed', 'succeeded', 'active', 'captured', 'settled', 'verified'].includes(state);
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
            baseIncludedProjects: BASE_INCLUDED_PROJECTS,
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

        if (pass && pass.expiresAt) {
            const expiresAtMs = new Date(pass.expiresAt).getTime();

            if (expiresAtMs > now) {
                const msRemaining = expiresAtMs - now;
                const hoursRemaining = Math.max(0, Math.floor(msRemaining / (1000 * 60 * 60)));
                const passDaysRemaining = Math.max(1, Math.ceil(msRemaining / (1000 * 60 * 60 * 24)));
                const remainingLabel = formatRemainingDuration(msRemaining);
                const isMonthly = pass.type === 'monthly';
                const isCancelled = Boolean(pass.cancelAtPeriodEnd || pass.status === 'CANCELLED');

                return {
                    canAccess: true,
                    isTrial: false,
                    trialDaysRemaining: 0,
                    trialSecondsRemaining: 0,
                    remainingLabel,
                    serverNow: new Date(now).toISOString(),
                    trialEndDate: null,
                    hasActiveSubscription: isMonthly,
                    hasActivePass: !isMonthly,
                    passDaysRemaining,
                    hoursRemaining,
                    subscriptionEndDate: new Date(expiresAtMs).toISOString(),
                    planName: isMonthly ? 'Monthly Creator Subscription (₹1,499/mo)' : `Recharge Pass (${passDaysRemaining}d remaining)`,
                    dailyRate: DAILY_RATE_INR,
                    monthlyRate: MONTHLY_PRICE_INR,
                    welcomeTourSeen: Boolean(metadata.welcomeTourSeenAt),
                    ...projectBillingFields,
                    cancelAtPeriodEnd: isCancelled,
                    cancelledAt: pass.cancelledAt || null,
                    refundPolicy: 'no_refund',
                    message: isCancelled
                        ? `Plan cancelled (no refund). Access remains until ${new Date(expiresAtMs).toISOString().slice(0, 10)}.`
                        : `Active ${isMonthly ? 'monthly subscription' : 'pass'}: ${hoursRemaining} hours remaining.`,
                    passDetails: {
                        type: pass.type,
                        days: pass.days || passDaysRemaining,
                        startsAt: pass.startsAt || new Date().toISOString(),
                        expiresAt: new Date(expiresAtMs).toISOString(),
                        hoursRemaining,
                        cancelAtPeriodEnd: isCancelled,
                        cancelledAt: pass.cancelledAt || null,
                    },
                };
            }

            // Persist expired status cleanly once when a previously active pass crosses its expiry boundary.
            if (user?.id && (pass.status !== 'EXPIRED' || user?.subscriptionStatus !== 'expired')) {
                const expiredPass = {
                    ...pass,
                    status: 'EXPIRED',
                    expiredAt: pass.expiredAt || new Date(now).toISOString(),
                };
                try {
                    await (prisma as any).user.update({
                        where: { id: user.id },
                        data: {
                            billingMetadata: { ...metadata, creatorPass: expiredPass },
                            subscriptionStatus: 'expired',
                        },
                    });
                    void NotificationService.dispatch({
                        userId: String(user.id),
                        type: 'subscription_expired',
                        title: 'Plan expired — renew to resume automation',
                        message: 'Your Trimqa pass has ended. Renew anytime to reactivate scheduled posts and studio renders.',
                        route: '/billing',
                        link: '/billing',
                        skipPreferenceCheck: true,
                        dedupeKey: `sub_exp:${String(expiredPass.expiredAt).slice(0, 10)}`,
                    }).catch(() => {});
                } catch (_) {}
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
                        title: `Free trial ends in ${remainingLabel.replace(/ left$/, '')}`,
                        message: `Only ${remainingLabel} on your 3-day free trial. Activate your Base Plan (₹1,499/mo or ₹54/day pass) so your autopilots keep running uninterrupted.`,
                        route: '/billing',
                        link: '/billing',
                        skipPreferenceCheck: true,
                        dedupeKey: `trial_24h:${new Date(now).toISOString().slice(0, 10)}`,
                    }).catch(() => {});
                }
                return {
                    canAccess: true,
                    isTrial: true,
                    trialDaysRemaining,
                    trialSecondsRemaining,
                    remainingLabel,
                    serverNow: new Date(now).toISOString(),
                    trialEndDate: new Date(trialEndMs).toISOString(),
                    hasActiveSubscription: false,
                    hasActivePass: false,
                    passDaysRemaining: 0,
                    hoursRemaining,
                    subscriptionEndDate: null,
                    planName: '3-Day Free Trial Plan (All Features)',
                    dailyRate: DAILY_RATE_INR,
                    monthlyRate: MONTHLY_PRICE_INR,
                    welcomeTourSeen: Boolean(metadata.welcomeTourSeenAt),
                    ...projectBillingFields,
                    message: `You are currently on the free trial plan with full access (${remainingLabel}).`,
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
                        title: 'Your 3-day free trial has ended',
                        message: 'Unlock full access with a monthly plan (₹1,499) or daily pass (₹54/day). All projects remain safely saved.',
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
                planName: null,
                dailyRate: DAILY_RATE_INR,
                monthlyRate: MONTHLY_PRICE_INR,
                welcomeTourSeen: Boolean(metadata.welcomeTourSeenAt),
                ...projectBillingFields,
                lockReason: 'subscriptionExpired',
                message: 'Your 3-day free trial has expired. Subscribe or recharge to unlock Trimqa.',
                passDetails: null,
            };
        }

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
            planName: null,
            dailyRate: DAILY_RATE_INR,
            monthlyRate: MONTHLY_PRICE_INR,
            welcomeTourSeen: Boolean(metadata.welcomeTourSeenAt),
            ...projectBillingFields,
            lockReason: 'subscriptionExpired',
            message: 'Your creator pass or subscription has ended. Slide to recharge or subscribe to unlock access.',
            passDetails: null,
        };
    }

    static async activatePass(
        userId: string,
        options: {
            type: 'monthly' | 'recharge';
            days?: number;
            amount?: number;
            sessionId?: string;
            transactionId?: string;
            userEmail?: string;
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

            if (options.sessionId && (activatedSessionIds.includes(options.sessionId) || await isSessionAlreadySettled(txDb, options.sessionId))) {
                return existingPass || { status: 'ACTIVE', sessionId: options.sessionId };
            }

            const requestedDays = Math.max(1, options.days || 1);
            const isMonthly = options.type === 'monthly' || requestedDays >= DAILY_BASE_DAYS;
            const type: 'monthly' | 'recharge' = isMonthly ? 'monthly' : 'recharge';
            const days = isMonthly ? 30 : requestedDays;
            const durationMs = days * 24 * 60 * 60 * 1000;

            let startsAt = new Date(now);
            let expiresAt: Date;

            if (existingPass?.expiresAt && new Date(existingPass.expiresAt).getTime() > now) {
                const existingExpiryMs = new Date(existingPass.expiresAt).getTime();
                expiresAt = new Date(existingExpiryMs + durationMs);
                startsAt = new Date(existingPass.startsAt || now);
            } else {
                expiresAt = new Date(now + durationMs);
            }

            const calculatedAmount = calculatePlanAmountInr(type, days);

            const recStatus = await recordSettledSession(txDb, {
                sessionId: options.sessionId,
                userId: String(user.id),
                checkoutKind: type,
                amountInr: options.amount || calculatedAmount,
                metadata: { days, transactionId: options.transactionId || null },
            });
            if (recStatus === 'duplicate') {
                return existingPass || { status: 'ACTIVE', sessionId: options.sessionId };
            }

            const nextSessionIds = options.sessionId
                ? [...activatedSessionIds, options.sessionId].slice(-50)
                : activatedSessionIds;

            const newPassData = {
                type,
                days,
                startsAt: startsAt.toISOString(),
                expiresAt: expiresAt.toISOString(),
                amount: options.amount || calculatedAmount,
                currency: 'INR',
                status: 'ACTIVE',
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
                        subscriptionStatus: 'active',
                    },
                });
                void NotificationService.dispatch({
                    userId: String(user.id),
                    type: 'billing_activated',
                    title: type === 'monthly' ? 'Base Plan activated' : `${days}-day Pass activated`,
                    message: `Your Trimqa ${type === 'monthly' ? 'Monthly Plan (2 projects included)' : `${days}-day Recharge Pass`} is now active.`,
                    route: '/billing',
                    link: '/billing',
                    skipPreferenceCheck: true,
                    dedupeKey: options.sessionId ? `bill:${options.sessionId}` : undefined,
                }).catch(() => {});
            } catch (dbErr) {
                console.error('[SocialBillingService] Failed to update user billingMetadata:', dbErr);
            }

            return { newPassData, user };
        });
        await Promise.all([
            bumpNamespaceVersion(`billing:${lockKey}`),
            bumpNamespaceVersion(`billing:${userId}`),
            bumpNamespaceVersion(`proj:${lockKey}`),
            invalidateCanonicalUserCache(lockKey, (result as any)?.user?.ssoId, (result as any)?.user?.email),
        ]);
        return (result as any)?.newPassData || result;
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

        const rawDays = options.days ? Math.max(1, options.days) : 30;
        const isMonthly = (options.type || 'monthly') === 'monthly' || rawDays >= DAILY_BASE_DAYS;
        const type: 'monthly' | 'recharge' = isMonthly ? 'monthly' : 'recharge';
        const days = isMonthly ? 30 : rawDays;

        let validProjectIds: string[] = [];
        let slotCount = 0;
        let amount = calculatePlanAmountInr(type, days);
        let title = isMonthly ? 'Trimqa Creator Monthly' : `Creator Custom Pass (${days} Days)`;
        let mode: 'subscription' | 'payment' = isMonthly ? 'subscription' : 'payment';
        let planId = isMonthly ? 'plan_pro_monthly' : 'daily_pass';

        if (checkoutKind === 'extra_projects' || checkoutKind === 'new_extra_slot') {
            const baseStatus = await this.getBillingStatus(canonicalUserId, userEmail, { skipPendingVerify: true });
            if (!baseStatus.canAccess) {
                throw Object.assign(
                    new Error('Activate or renew your Base Plan first, or pay for Base Plan + Extra Projects together.'),
                    { statusCode: 400, code: 'BASE_PLAN_REQUIRED' },
                );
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
                    throw Object.assign(
                        new Error(`Project "${summary.name}" is already included in your ${BASE_INCLUDED_PROJECTS}-project Base Plan.`),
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
                amount = calculatePlanAmountInr(type, days) + extraAmount;
                title = `Trimqa Base Plan + ${validProjectIds.length} Extra Project${validProjectIds.length > 1 ? 's' : ''}`;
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

        const identityServer = (process.env.IDENTITY_SERVER_URL || 'https://api.180core.cloud').replace(/\/+$/, '');
        const payPortalUrl = (process.env.ONE_EIGHTY_PAY_URL || 'https://pay.vaishora.com').replace(/\/+$/, '');
        const clientId = process.env['180_CLIENT_ID'] || process.env.ONE_EIGHTY_CLIENT_ID;
        const clientSecret = process.env['180_CLIENT_SECRET'] || process.env.ONE_EIGHTY_CLIENT_SECRET;
        const returnUrl = options.returnUrl || '180social://oauth-callback';

        if (clientId && clientSecret) {
            try {
                const remoteRes = await fetch(`${identityServer}/api/v1/checkout/sessions`, {
                    method: 'POST',
                    headers: { 'Content-Type': 'application/json' },
                    body: JSON.stringify({
                        client_id: clientId,
                        client_secret: clientSecret,
                        mode,
                        planId,
                        billingInterval: mode === 'subscription' ? 'MONTHLY' : 'ONE_TIME',
                        amount,
                        currency: 'INR',
                        title,
                        customerEmail: userEmail || user?.email,
                        returnUrl,
                        metadata: {
                            userId: canonicalUserId,
                            userEmail: userEmail || user?.email,
                            type,
                            days,
                            checkoutKind,
                            projectIds: validProjectIds,
                            slotCount,
                            unitPriceInr: EXTRA_PROJECT_PRICE_INR,
                        },
                    }),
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
                                    type,
                                    days,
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

                        const params = new URLSearchParams({
                            amount: String(amount),
                            currency: 'INR',
                            title,
                            client_id: clientId,
                            returnUrl,
                            ux_mode: 'bottom_sheet',
                            app: 'pay',
                        });
                        const checkoutUrl =
                            remoteData.checkoutUrl ||
                            remoteData.url ||
                            remoteData.session?.checkoutUrl ||
                            remoteData.data?.checkoutUrl ||
                            `${payPortalUrl}/checkout/${encodeURIComponent(remoteSessionId)}?${params.toString()}`;

                        return {
                            checkoutUrl,
                            sessionId: remoteSessionId,
                            status: remoteData.status || 'pending',
                            provider: '180_pay',
                            amount,
                            currency: 'INR',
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
                days,
                amount: checkoutKind === 'base' ? amount : calculatePlanAmountInr(type, days),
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
        const checkoutUrl = `${baseUrl}/api/v1/social-media/billing/pay-modal?session_id=${sessionId}&type=${type}&days=${days}&amount=${amount}&checkoutKind=${encodeURIComponent(checkoutKind)}&returnUrl=${encodeURIComponent(returnUrl)}`;

        return {
            checkoutUrl,
            sessionId,
            status: 'completed',
            provider: 'local_fallback',
            amount,
            currency: 'INR',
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
        if (isSettled) {
            const storedPending = Array.isArray(callerMeta.pendingCheckoutSessions)
                ? callerMeta.pendingCheckoutSessions.find((s: any) => s?.sessionId === sessionId)
                : null;

            const checkoutKind: CheckoutKind =
                meta.checkoutKind || storedPending?.checkoutKind || 'base';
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
            const paidAmount = data.amount ? Number(data.amount) : storedPending?.amount;

            if (checkoutKind === 'base' || checkoutKind === 'base_and_extra') {
                pass = await this.activatePass(targetUser, {
                    type: resolvedType,
                    days: resolvedDays,
                    amount: checkoutKind === 'base' ? paidAmount : calculatePlanAmountInr(resolvedType, resolvedDays || 30),
                    sessionId,
                    transactionId: txId,
                    userEmail: targetMail,
                });
            }
            if (checkoutKind === 'extra_projects' || checkoutKind === 'new_extra_slot' || checkoutKind === 'base_and_extra') {
                extraActivation = await this.activateExtraProjects(targetUser, {
                    checkoutKind: checkoutKind === 'new_extra_slot' ? 'new_extra_slot' : 'extra_projects',
                    projectIds: resolvedProjectIds,
                    slotCount: resolvedSlotCount,
                    amount:
                        checkoutKind === 'base_and_extra'
                            ? calculateExtraProjectsAmountInr(resolvedProjectIds.length)
                            : paidAmount,
                    sessionId,
                    transactionId: txId,
                    userEmail: targetMail,
                });
            }
        }

        return { sessionId, status: state || 'pending', settled: isSettled, pass, extraActivation };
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
            const sig = String(signatureHeader).trim().replace(/^sha256=/i, '');
            const digest = crypto.createHmac('sha256', secret).update(rawBuffer).digest('hex');
            const sigBuf = Buffer.from(sig, 'utf8');
            const digBuf = Buffer.from(digest, 'utf8');
            if (sigBuf.length !== digBuf.length || !crypto.timingSafeEqual(sigBuf, digBuf)) {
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

        if (['subscription.cancelled', 'subscription.canceled', 'subscription.expired', 'charge.refunded'].includes(eventType)) {
            if (targetUserId || targetEmail) {
                const user = await this.resolveUser(targetUserId, targetEmail);
                const curMeta = parseBillingMetadata(user?.billingMetadata);
                if (user?.id && curMeta.creatorPass) {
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
                                    ...(immediateExpire ? { expiresAt: new Date().toISOString() } : {}),
                                },
                            },
                            subscriptionStatus: immediateExpire ? 'expired' : 'cancelled',
                        },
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
                'subscription.charged',
                'invoice.paid',
                'order.paid',
                'monthly',
                'recharge',
            ].includes(eventType);

        if (isIgnorableEvent) {
            return { received: true, status: 'ignored', eventType };
        }

        const idempotentSessionId =
            String(
                obj?.sessionId ||
                obj?.checkoutSessionId ||
                obj?.checkout_session_id ||
                obj?.id ||
                payload?.sessionId ||
                payload?.id ||
                ''
            ).trim() ||
            undefined;
        const transactionId =
            String(obj?.transactionId || obj?.paymentId || obj?.payment_id || payload?.transactionId || '').trim() ||
            undefined;

        if (targetUserId || targetEmail) {
            const checkoutKind: CheckoutKind = meta.checkoutKind || 'base';
            const resolvedType = (meta.type || payload?.type) === 'recharge' ? 'recharge' : 'monthly';
            const resolvedDays = meta.days || payload?.days ? parseInt(String(meta.days || payload?.days), 10) : undefined;
            const resolvedAmount = obj?.amount || payload?.amount ? Number(obj?.amount || payload?.amount) : undefined;
            const resolvedProjectIds = Array.isArray(meta.projectIds) ? meta.projectIds : [];
            const resolvedSlotCount = meta.slotCount ? parseInt(String(meta.slotCount), 10) : 1;

            if (checkoutKind === 'base' || checkoutKind === 'base_and_extra') {
                await this.activatePass(targetUserId || String(targetEmail), {
                    type: resolvedType,
                    days: resolvedDays,
                    amount: resolvedAmount,
                    sessionId: idempotentSessionId,
                    transactionId,
                    userEmail: targetEmail,
                });
            }
            if (checkoutKind === 'extra_projects' || checkoutKind === 'new_extra_slot' || checkoutKind === 'base_and_extra') {
                await this.activateExtraProjects(targetUserId || String(targetEmail), {
                    checkoutKind: checkoutKind === 'new_extra_slot' ? 'new_extra_slot' : 'extra_projects',
                    projectIds: resolvedProjectIds,
                    slotCount: resolvedSlotCount,
                    amount: resolvedAmount,
                    sessionId: idempotentSessionId,
                    transactionId,
                    userEmail: targetEmail,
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

        const remoteSubId = existingPass.remoteSubscriptionId || existingPass.subscriptionId;
        if (remoteSubId) {
            const identityServer = (process.env.IDENTITY_SERVER_URL || 'https://api.180core.cloud').replace(/\/+$/, '');
            const clientId = process.env['180_CLIENT_ID'] || process.env.ONE_EIGHTY_CLIENT_ID;
            const clientSecret = process.env['180_CLIENT_SECRET'] || process.env.ONE_EIGHTY_CLIENT_SECRET;
            fetch(`${identityServer}/api/v1/subscriptions/${encodeURIComponent(String(remoteSubId))}/cancel`, {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({ client_id: clientId, client_secret: clientSecret, cancelAtPeriodEnd: true, refund: false }),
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

    static async getPlans() {
        return [
            {
                id: 'pro_monthly',
                name: 'Trimqa Creator Monthly',
                price: MONTHLY_PRICE_INR,
                currency: 'INR',
                interval: 'monthly',
                baseIncludedProjects: BASE_INCLUDED_PROJECTS,
                extraProjectPriceInr: EXTRA_PROJECT_PRICE_INR,
                description: 'Full unlimited access to AI Director, Studio Video Engine, Autopilot Swarm & Multi-Platform Publishing. Includes 2 active projects.',
                features: [
                    'Includes 2 Completely Isolated Projects (Personal + Brand/Startup)',
                    'Add Unlimited Extra Projects at ₹650/mo per project',
                    'AI Video Director & 52 Kinetic Auto-Captions',
                    'Autonomous Autopilot Calendar Generator & Direct Auto-Publishing',
                ],
            },
            {
                id: 'extra_project_monthly',
                name: 'Extra Project Slot',
                price: EXTRA_PROJECT_PRICE_INR,
                currency: 'INR',
                interval: 'monthly',
                description: 'Unlock 1 additional isolated project (YouTube, Instagram, Facebook, LinkedIn, AI CLI engines, and Master Calendar) beyond the 2 included projects.',
                features: [
                    '₹650/month per extra project',
                    'Selectively reactivate paused projects anytime without data loss',
                    'Full brand isolation, OAuth vault, and AI failover',
                ],
            },
            {
                id: 'daily_pass',
                name: 'Recharge & Use Pass',
                price: DAILY_RATE_INR,
                currency: 'INR',
                interval: 'daily',
                baseIncludedProjects: BASE_INCLUDED_PROJECTS,
                extraProjectPriceInr: EXTRA_PROJECT_PRICE_INR,
                description: 'Pay as you go per day based on ₹1,499 / 28 days. Exact 24-hour access per day purchased.',
                features: [
                    'Full Studio Creator Access for Exact 24 Hours per Day',
                    'Stackable: Additional days add 24 hours to existing remaining time',
                    'Zero long-term commitment',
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

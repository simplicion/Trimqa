import crypto from 'crypto';
import { prisma } from '@workspace/db';
import { resolveCanonicalUser } from '../../../../services/identity/canonical-user';

export interface SocialBillingStatus {
    canAccess: boolean;
    isTrial: boolean;
    trialDaysRemaining: number;
    trialEndDate: string | null;
    hasActiveSubscription: boolean;
    hasActivePass: boolean;
    passDaysRemaining: number;
    hoursRemaining: number;
    subscriptionEndDate: string | null;
    planName: string | null;
    dailyRate: number;
    monthlyRate: number;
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

function parseBillingMetadata(raw: any): Record<string, any> {
    let meta = raw || {};
    for (let i = 0; i < 2; i++) {
        if (typeof meta === 'string') {
            try { meta = JSON.parse(meta); } catch { return {}; }
        }
    }
    return meta && typeof meta === 'object' ? meta : {};
}

export const MONTHLY_PRICE_INR = 1499;
export const DAILY_BASE_DAYS = 28;
export const DAILY_RATE_INR = Math.round(MONTHLY_PRICE_INR / DAILY_BASE_DAYS); // ₹54/day

export function calculatePlanAmountInr(type: 'monthly' | 'recharge', days: number): number {
    if (type === 'monthly' || days >= DAILY_BASE_DAYS) return MONTHLY_PRICE_INR;
    return Math.max(DAILY_RATE_INR, Math.round((Math.max(1, days) * MONTHLY_PRICE_INR) / DAILY_BASE_DAYS));
}

const userBillingLocks = new Map<string, Promise<unknown>>();
async function withUserBillingLock<T>(key: string, fn: () => Promise<T>): Promise<T> {
    const prev = userBillingLocks.get(key) ?? Promise.resolve();
    const run = prev.catch(() => undefined).then(fn);
    const tracked = run.catch(() => undefined).finally(() => {
        if (userBillingLocks.get(key) === tracked) {
            userBillingLocks.delete(key);
        }
    });
    userBillingLocks.set(key, tracked);
    return run;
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

    static async checkAccess(userId: string, userEmail?: string): Promise<SocialBillingStatus> {
        return this.getBillingStatus(userId, userEmail);
    }

    static async getBillingStatus(userId: string, userEmail?: string): Promise<SocialBillingStatus> {
        let user = await this.resolveUser(userId, userEmail);
        let metadata = parseBillingMetadata(user?.billingMetadata);
        let pass = metadata.creatorPass;
        const now = Date.now();

        const hasActiveStoredPass = Boolean(pass?.expiresAt && new Date(pass.expiresAt).getTime() > now);
        const pendingSessions: Array<any> = Array.isArray(metadata.pendingCheckoutSessions)
            ? metadata.pendingCheckoutSessions
            : [];
        if (!hasActiveStoredPass && pendingSessions.length > 0) {
            const cutoff = now - 24 * 60 * 60 * 1000;
            const recentPending = pendingSessions
                .filter((s) => s?.sessionId && (!s.createdAt || new Date(s.createdAt).getTime() > cutoff))
                .slice(-3)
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
                        break;
                    }
                } catch (_) {}
            }
        }

        if (pass && pass.expiresAt) {
            const expiresAtMs = new Date(pass.expiresAt).getTime();

            if (expiresAtMs > now) {
                const msRemaining = expiresAtMs - now;
                const hoursRemaining = Math.max(0, Math.floor(msRemaining / (1000 * 60 * 60)));
                const passDaysRemaining = Math.max(1, Math.ceil(msRemaining / (1000 * 60 * 60 * 24)));
                const isMonthly = pass.type === 'monthly';
                const isCancelled = Boolean(pass.cancelAtPeriodEnd || pass.status === 'CANCELLED');

                return {
                    canAccess: true,
                    isTrial: false,
                    trialDaysRemaining: 0,
                    trialEndDate: null,
                    hasActiveSubscription: isMonthly,
                    hasActivePass: !isMonthly,
                    passDaysRemaining,
                    hoursRemaining,
                    subscriptionEndDate: new Date(expiresAtMs).toISOString(),
                    planName: isMonthly ? 'Monthly Creator Subscription (₹1,499/mo)' : `Recharge Pass (${passDaysRemaining}d remaining)`,
                    dailyRate: DAILY_RATE_INR,
                    monthlyRate: MONTHLY_PRICE_INR,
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
                const trialDaysRemaining = Math.max(1, Math.ceil(msRemaining / (1000 * 60 * 60 * 24)));
                return {
                    canAccess: true,
                    isTrial: true,
                    trialDaysRemaining,
                    trialEndDate: new Date(trialEndMs).toISOString(),
                    hasActiveSubscription: false,
                    hasActivePass: false,
                    passDaysRemaining: 0,
                    hoursRemaining,
                    subscriptionEndDate: null,
                    planName: '3-Day Free Trial Plan (All Features)',
                    dailyRate: DAILY_RATE_INR,
                    monthlyRate: MONTHLY_PRICE_INR,
                    message: `You are currently on the 3-day free trial plan with full access to all features (${trialDaysRemaining}d remaining).`,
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
                } catch (_) {}
            }
            return {
                canAccess: false,
                isTrial: false,
                trialDaysRemaining: 0,
                trialEndDate: Number.isFinite(trialEndMs) ? new Date(trialEndMs).toISOString() : null,
                hasActiveSubscription: false,
                hasActivePass: false,
                passDaysRemaining: 0,
                hoursRemaining: 0,
                subscriptionEndDate: expiredDateStr,
                planName: null,
                dailyRate: DAILY_RATE_INR,
                monthlyRate: MONTHLY_PRICE_INR,
                lockReason: 'subscriptionExpired',
                message: 'Your 3-day free trial has expired. Subscribe or recharge to unlock Trimqa.',
                passDetails: null,
            };
        }

        return {
            canAccess: false,
            isTrial: false,
            trialDaysRemaining: 0,
            trialEndDate: null,
            hasActiveSubscription: false,
            hasActivePass: false,
            passDaysRemaining: 0,
            hoursRemaining: 0,
            subscriptionEndDate: expiredDateStr,
            planName: null,
            dailyRate: DAILY_RATE_INR,
            monthlyRate: MONTHLY_PRICE_INR,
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
        const lockKey = String(userId || options.userEmail || 'creator_user').trim().toLowerCase();
        return withUserBillingLock(lockKey, async () => {
            const db = prisma as any;
            const user = await this.resolveUser(userId, options.userEmail);
            const now = Date.now();

            const currentMeta = parseBillingMetadata(user?.billingMetadata);
            const existingPass = currentMeta.creatorPass;
            const activatedSessionIds: string[] = Array.isArray(existingPass?.activatedSessionIds)
                ? existingPass.activatedSessionIds
                : [];

            if (options.sessionId && activatedSessionIds.includes(options.sessionId)) {
                return existingPass;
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
                await db.user.update({
                    where: { id: user.id },
                    data: {
                        billingMetadata: updatedMetadata,
                        subscriptionStatus: 'active',
                    },
                });
            } catch (dbErr) {
                console.error('[SocialBillingService] Failed to update user billingMetadata:', dbErr);
            }

            return newPassData;
        });
    }

    static async createCheckout(
        userId: string,
        userEmail: string | undefined,
        options: { type: 'monthly' | 'recharge'; days?: number; returnUrl?: string }
    ) {
        const db = prisma as any;
        const user = await this.resolveUser(userId, userEmail);
        const canonicalUserId = user?.id || userId;

        const rawDays = options.days ? Math.max(1, options.days) : 30;
        const isMonthly = options.type === 'monthly' || rawDays >= DAILY_BASE_DAYS;
        const type: 'monthly' | 'recharge' = isMonthly ? 'monthly' : 'recharge';
        const days = isMonthly ? 30 : rawDays;
        const amount = calculatePlanAmountInr(type, days);

        const identityServer = (process.env.IDENTITY_SERVER_URL || 'https://api.180core.cloud').replace(/\/+$/, '');
        const payPortalUrl = (process.env.ONE_EIGHTY_PAY_URL || 'https://pay.vaishora.com').replace(/\/+$/, '');
        const clientId = process.env['180_CLIENT_ID'] || process.env.ONE_EIGHTY_CLIENT_ID;
        const clientSecret = process.env['180_CLIENT_SECRET'] || process.env.ONE_EIGHTY_CLIENT_SECRET;
        const returnUrl = options.returnUrl || '180social://oauth-callback';
        const title = isMonthly ? 'Trimqa Creator Monthly' : `Creator Custom Pass (${days} Days)`;

        if (clientId && clientSecret) {
            try {
                const remoteRes = await fetch(`${identityServer}/api/v1/checkout/sessions`, {
                    method: 'POST',
                    headers: { 'Content-Type': 'application/json' },
                    body: JSON.stringify({
                        client_id: clientId,
                        client_secret: clientSecret,
                        mode: isMonthly ? 'subscription' : 'payment',
                        planId: isMonthly ? 'plan_pro_monthly' : 'daily_pass',
                        billingInterval: isMonthly ? 'MONTHLY' : 'ONE_TIME',
                        amount,
                        currency: 'INR',
                        title,
                        customerEmail: userEmail || user?.email,
                        returnUrl,
                        metadata: { userId: canonicalUserId, userEmail: userEmail || user?.email, type, days },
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
        const activatedPass = await this.activatePass(canonicalUserId, {
            type,
            days,
            amount,
            sessionId,
            userEmail: userEmail || user?.email,
        });

        const baseUrl = process.env.API_BASE_URL || 'https://api.180workspace.com';
        const checkoutUrl = `${baseUrl}/api/v1/social-media/billing/pay-modal?session_id=${sessionId}&type=${type}&days=${days}&amount=${amount}&returnUrl=${encodeURIComponent(returnUrl)}`;

        return {
            checkoutUrl,
            sessionId,
            status: 'completed',
            provider: 'local_fallback',
            amount,
            currency: 'INR',
            type,
            days,
            pass: activatedPass,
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
        if (isSettled) {
            const storedPending = Array.isArray(callerMeta.pendingCheckoutSessions)
                ? callerMeta.pendingCheckoutSessions.find((s: any) => s?.sessionId === sessionId)
                : null;

            const resolvedType = (meta.type || storedPending?.type) === 'recharge' ? 'recharge' : 'monthly';
            const resolvedDays = meta.days
                ? parseInt(String(meta.days), 10)
                : (storedPending?.days ? parseInt(String(storedPending.days), 10) : undefined);

            pass = await this.activatePass(
                meta.userId || storedPending?.userId || userId,
                {
                    type: resolvedType,
                    days: resolvedDays,
                    amount: data.amount ? Number(data.amount) : storedPending?.amount,
                    sessionId,
                    transactionId: data.transactionId || data.paymentId || data.payment_id || rawData.transactionId,
                    userEmail: meta.userEmail || userEmail,
                }
            );
        }

        return { sessionId, status: state || 'pending', settled: isSettled, pass };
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
            await this.activatePass(targetUserId || String(targetEmail), {
                type: (meta.type || payload?.type) === 'recharge' ? 'recharge' : 'monthly',
                days: meta.days || payload?.days ? parseInt(String(meta.days || payload?.days), 10) : undefined,
                amount: obj?.amount || payload?.amount ? Number(obj?.amount || payload?.amount) : undefined,
                sessionId: idempotentSessionId,
                transactionId,
                userEmail: targetEmail,
            });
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
                description: 'Full unlimited access to AI Director, Studio Video Engine, Autopilot Swarm & Multi-Platform Publishing.',
                features: [
                    'Unlimited Social Accounts (Instagram, YouTube, LinkedIn, Facebook)',
                    'AI Video Director & Kinetic Auto-Captions',
                    'Autonomous Autopilot Calendar Generator (7, 14, 30 days & Custom)',
                    'Direct Video & Reel Auto-Publishing',
                ],
            },
            {
                id: 'daily_pass',
                name: 'Recharge & Use Pass',
                price: DAILY_RATE_INR,
                currency: 'INR',
                interval: 'daily',
                description: 'Pay as you go per day based on ₹1,499 / 28 days. Exact 24-hour access per day purchased.',
                features: [
                    'Full Studio Creator Access for Exact 24 Hours per Day',
                    'Stackable: Additional days add 24 hours to existing remaining time',
                    'Zero long-term commitment',
                ],
            },
        ];
    }
}

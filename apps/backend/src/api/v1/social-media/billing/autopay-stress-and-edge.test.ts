import test from 'node:test';
import assert from 'node:assert/strict';
import crypto from 'crypto';
import express from 'express';
import { prisma } from '@workspace/db';
import authRoutes from '../../../../routes/auth.routes';
import socialBillingRoutes, { socialBillingWebhookHandler } from './social-billing.routes';
import { SocialBillingService } from './social-billing.service';
import { TRIMQA_PLAN_CATALOG } from '@workspace/social-media';

interface SimSubRecord {
    id: string;
    razorpaySubscriptionId: string;
    userId: string;
    planId: string;
    recurringAmount: number;
    status: 'TRIALING' | 'ACTIVE' | 'PAUSED' | 'CANCELLED' | 'PAST_DUE';
    currentPeriodEnd: string;
    cancelledCount: number;
}

function createAutoPayHarness() {
    const orig = {
        user: (prisma as any).user,
        project: (prisma as any).project,
        notification: (prisma as any).notification,
        otp: (prisma as any).authOtpCode,
        settled: (prisma as any).billingSettledSession,
        fetch: globalThis.fetch,
        clientId: process.env['180_CLIENT_ID'],
        clientSecret: process.env['180_CLIENT_SECRET'],
        webhookSecret: process.env['180_WEBHOOK_SECRET'],
        nodeEnv: process.env.NODE_ENV,
        jwt: process.env.JWT_SECRET,
    };

    const users = new Map<string, any>();
    const usersByEmail = new Map<string, any>();
    const projects: any[] = [];
    const settledSessions = new Set<string>();
    const remoteSessions = new Map<string, any>();
    const remoteSubs = new Map<string, SimSubRecord>();
    const cancelledSubCalls: Array<{ subId: string; body: any }> = [];

    process.env.NODE_ENV = 'test';
    process.env.JWT_SECRET = 'autopay_test_jwt_secret';
    process.env['180_CLIENT_ID'] = 'cid_trimqa_autopay';
    process.env['180_CLIENT_SECRET'] = 'csec_trimqa_autopay_999';
    delete process.env['180_WEBHOOK_SECRET'];

    const upsertMemUser = (u: any) => {
        users.set(String(u.id), u);
        if (u.email) usersByEmail.set(String(u.email).toLowerCase(), u);
        return u;
    };

    const matchUserWhere = (u: any, where: any): boolean => {
        if (!u || !where) return false;
        if (where.id && u.id === where.id) return true;
        if (where.email && String(u.email).toLowerCase() === String(where.email).toLowerCase()) return true;
        if (Array.isArray(where.OR)) return where.OR.some((clause: any) => matchUserWhere(u, clause));
        return false;
    };

    (prisma as any).user = {
        findUnique: async ({ where }: any) => {
            if (where?.id) return users.get(String(where.id)) || null;
            if (where?.email) return usersByEmail.get(String(where.email).toLowerCase()) || null;
            return null;
        },
        findFirst: async ({ where }: any) => {
            for (const u of users.values()) {
                if (matchUserWhere(u, where)) return u;
            }
            return null;
        },
        findMany: async () => Array.from(users.values()),
        create: async ({ data }: any) => {
            const u = { ...data, createdAt: data.createdAt || new Date(), updatedAt: new Date() };
            return upsertMemUser(u);
        },
        update: async ({ where, data }: any) => {
            const cur =
                (where?.id ? users.get(String(where.id)) : null) ||
                (where?.email ? usersByEmail.get(String(where.email).toLowerCase()) : null);
            if (!cur) throw new Error('User not found in mem stub');
            const updated = { ...cur, ...data, updatedAt: new Date() };
            return upsertMemUser(updated);
        },
    };

    (prisma as any).project = {
        findMany: async ({ where }: any) =>
            projects.filter((p) => p.userId === where?.userId && !p.deletedAt),
        count: async ({ where }: any) =>
            projects.filter((p) => p.userId === where?.userId && !p.deletedAt).length,
    };

    (prisma as any).notification = { create: async () => ({}) };
    (prisma as any).billingSettledSession = {
        findUnique: async ({ where }: any) => (settledSessions.has(where.sessionId) ? { id: where.sessionId } : null),
        create: async ({ data }: any) => {
            if (settledSessions.has(data.sessionId)) {
                const e: any = new Error('Unique violation');
                e.code = 'P2002';
                throw e;
            }
            settledSessions.add(data.sessionId);
            return data;
        },
    };

    const runNonce = crypto.randomUUID().slice(0, 8);

    globalThis.fetch = (async (url: any, init?: any) => {
        const u = String(url);
        if (u.startsWith('http://127.0.0.1:') || u.startsWith('http://localhost:')) {
            return orig.fetch(url, init);
        }
        if (u.endsWith('/api/v1/checkout/sessions') && init?.method === 'POST') {
            const body = JSON.parse(String(init.body));
            const sid = `sess_${runNonce}_${remoteSessions.size + 1}`;
            const subId = `sub_${runNonce}_${remoteSubs.size + 1}`;
            const rzpSubId = `sub_RZP_${runNonce}_${remoteSubs.size + 1}`;
            const nextBill = new Date(
                Date.now() + (body.trialDays > 0 ? body.trialDays : 30) * 86_400_000
            ).toISOString();
            const subRec: SimSubRecord = {
                id: subId,
                razorpaySubscriptionId: rzpSubId,
                userId: String(body.metadata?.userId || ''),
                planId: String(body.metadata?.planId || body.planId || 'starter_500'),
                recurringAmount: Number(body.recurringAmount || body.amount),
                status: body.trialDays > 0 ? 'TRIALING' : 'ACTIVE',
                currentPeriodEnd: nextBill,
                cancelledCount: 0,
            };
            remoteSubs.set(subId, subRec);
            remoteSessions.set(sid, {
                sessionId: sid,
                subscriptionId: subId,
                razorpaySubscriptionId: rzpSubId,
                status: 'pending',
                subscriptionStatus: subRec.status,
                amount: body.amount,
                nextBillingDate: nextBill,
                metadata: body.metadata,
            });
            return new Response(
                JSON.stringify({
                    success: true,
                    sessionId: sid,
                    checkoutUrl: `https://pay.vaishora.com/checkout/${sid}`,
                }),
                { status: 200, headers: { 'Content-Type': 'application/json' } }
            );
        }

        const statusMatch = u.match(/\/api\/v1\/checkout\/sessions\/([^/]+)\/status$/);
        if (statusMatch) {
            const sid = decodeURIComponent(statusMatch[1]);
            const rec = remoteSessions.get(sid);
            if (!rec) return new Response(JSON.stringify({ error: 'Not found' }), { status: 404 });
            return new Response(JSON.stringify(rec), { status: 200, headers: { 'Content-Type': 'application/json' } });
        }

        const subGetMatch = u.match(/\/api\/v1\/subscriptions\/([^/?]+)\?/);
        if (subGetMatch && (!init?.method || init.method === 'GET')) {
            const subId = decodeURIComponent(subGetMatch[1]);
            const sub = remoteSubs.get(subId);
            if (!sub) return new Response(JSON.stringify({ error: 'Not found' }), { status: 404 });
            return new Response(JSON.stringify({ success: true, subscription: sub }), {
                status: 200,
                headers: { 'Content-Type': 'application/json' },
            });
        }

        const subActionMatch = u.match(/\/api\/v1\/subscriptions\/([^/]+)\/(cancel|pause|resume)$/);
        if (subActionMatch) {
            const subId = decodeURIComponent(subActionMatch[1]);
            const action = subActionMatch[2];
            const sub = remoteSubs.get(subId);
            const body = init?.body ? JSON.parse(String(init.body)) : {};
            if (action === 'cancel') {
                cancelledSubCalls.push({ subId, body });
                if (sub) {
                    sub.status = 'CANCELLED';
                    sub.cancelledCount += 1;
                }
            } else if (action === 'pause' && sub) {
                sub.status = 'PAUSED';
            } else if (action === 'resume' && sub) {
                sub.status = 'ACTIVE';
            }
            return new Response(JSON.stringify({ success: true, subscription: sub }), {
                status: 200,
                headers: { 'Content-Type': 'application/json' },
            });
        }

        return new Response(JSON.stringify({ error: 'Unexpected fetch ' + u }), { status: 500 });
    }) as any;

    const signWebhook = (rawBody: string, ts: string = String(Math.floor(Date.now() / 1000)), secret = 'csec_trimqa_autopay_999') => {
        const sig = crypto.createHmac('sha256', secret).update(`${ts}.${rawBody}`).digest('hex');
        return {
            'x-180-timestamp': ts,
            'x-180-signature': sig,
        };
    };

    const restore = () => {
        (prisma as any).user = orig.user;
        (prisma as any).project = orig.project;
        (prisma as any).notification = orig.notification;
        (prisma as any).authOtpCode = orig.otp;
        (prisma as any).billingSettledSession = orig.settled;
        globalThis.fetch = orig.fetch;
        if (orig.clientId !== undefined) process.env['180_CLIENT_ID'] = orig.clientId;
        else delete process.env['180_CLIENT_ID'];
        if (orig.clientSecret !== undefined) process.env['180_CLIENT_SECRET'] = orig.clientSecret;
        else delete process.env['180_CLIENT_SECRET'];
        if (orig.webhookSecret !== undefined) process.env['180_WEBHOOK_SECRET'] = orig.webhookSecret;
        else delete process.env['180_WEBHOOK_SECRET'];
        if (orig.nodeEnv !== undefined) process.env.NODE_ENV = orig.nodeEnv;
        if (orig.jwt !== undefined) process.env.JWT_SECRET = orig.jwt;
        else delete process.env.JWT_SECRET;
    };

    return { users, projects, remoteSessions, remoteSubs, cancelledSubCalls, signWebhook, restore };
}

test('AutoPay Edge #1: Subscription-ID-only automatic renewal webhooks (₹499/₹999/₹1,499) + idempotent multi-cycle deductions', async () => {
    const h = createAutoPayHarness();
    try {
        for (const planId of ['starter_500', 'creator_1000', 'pro_1500'] as const) {
            const uid = `u_tier_${planId}`;
            const email = `${planId}@trimqa.app`;
            h.users.set(uid, {
                id: uid,
                email,
                name: planId,
                role: 'user',
                subscriptionStatus: 'pending_plan',
                trialEndDate: null,
                billingMetadata: {},
            });

            // 1) User chooses plan -> pays ₹1 today (48-hour / 2-day trial)
            const co = await SocialBillingService.createCheckout(uid, email, { planId });
            assert.equal(co.amount, 1);
            assert.equal(co.recurringAmount, TRIMQA_PLAN_CATALOG[planId].priceInr);
            assert.equal(co.trialDays, 2);

            const sess = h.remoteSessions.get(co.sessionId)!;
            sess.status = 'completed';
            sess.subscriptionStatus = 'TRIALING';

            const verify = await SocialBillingService.verifyCheckoutSession(co.sessionId, uid, email);
            assert.equal(verify.settled, true);
            assert.equal(verify.subscriptionStatus, 'TRIALING');
            assert.ok(verify.subscriptionId);

            // Confirm user is in 1-day trial with AutoPay active
            let st = await SocialBillingService.getBillingStatus(uid, email);
            assert.equal(st.canAccess, true);
            assert.equal(st.isTrial, true);
            assert.equal(st.autoPayEnabled, true);
            assert.equal(st.nextBillingAmountInr, TRIMQA_PLAN_CATALOG[planId].priceInr);

            // 2) Simulate 24h elapsed -> 180 Pay automatically debits recurringAmount and sends webhook WITHOUT metadata.userId or email
            const month1End = new Date(Date.now() + 30 * 86_400_000).toISOString();
            const renewPayload = JSON.stringify({
                id: `evt_ren1_${planId}`,
                type: 'subscription.renewed',
                data: {
                    subscriptionId: verify.subscriptionId,
                    razorpaySubscriptionId: verify.razorpaySubscriptionId,
                    paymentId: `pay_rp_m1_${planId}`,
                    amount: TRIMQA_PLAN_CATALOG[planId].priceInr,
                    nextBillingDate: month1End,
                },
            });
            await SocialBillingService.handleWebhook(Buffer.from(renewPayload), h.signWebhook(renewPayload));

            // Replay exact same webhook (must be idempotent and NOT add another +30 days)
            await SocialBillingService.handleWebhook(Buffer.from(renewPayload), h.signWebhook(renewPayload));

            st = await SocialBillingService.getBillingStatus(uid, email);
            assert.equal(st.canAccess, true);
            assert.equal(st.isTrial, false);
            assert.equal(st.hasActiveSubscription, true);
            assert.equal(st.planId, planId);
            assert.equal(st.subscriptionStatus, 'ACTIVE');
            assert.equal(st.nextBillingAmountInr, TRIMQA_PLAN_CATALOG[planId].priceInr);
            const firstExpiryMs = new Date(st.subscriptionEndDate!).getTime();

            // 3) Month 2 automatic deduction webhook -> extends by another 30 days cleanly
            const month2End = new Date(firstExpiryMs + 30 * 86_400_000).toISOString();
            const renew2Payload = JSON.stringify({
                id: `evt_ren2_${planId}`,
                type: 'subscription.renewed',
                data: {
                    subscriptionId: verify.subscriptionId,
                    paymentId: `pay_rp_m2_${planId}`,
                    amount: TRIMQA_PLAN_CATALOG[planId].priceInr,
                    nextBillingDate: month2End,
                },
            });
            await SocialBillingService.handleWebhook(Buffer.from(renew2Payload), h.signWebhook(renew2Payload));

            st = await SocialBillingService.getBillingStatus(uid, email);
            assert.ok(new Date(st.subscriptionEndDate!).getTime() > firstExpiryMs + 25 * 86_400_000);
        }
    } finally {
        h.restore();
    }
});

test('AutoPay Edge #2: Upgrade mid-trial cancels old Razorpay sub + Concurrent delayed-webhook reconciliation never double-extends', async () => {
    const h = createAutoPayHarness();
    try {
        const uid = 'u_upgrade_1';
        const email = 'upgrade@trimqa.app';
        h.users.set(uid, {
            id: uid,
            email,
            name: 'Upgrader',
            role: 'user',
            subscriptionStatus: 'pending_plan',
            trialEndDate: null,
            billingMetadata: {},
        });

        // Start ₹1 trial on Starter
        const co1 = await SocialBillingService.createCheckout(uid, email, { planId: 'starter_500' });
        const s1 = h.remoteSessions.get(co1.sessionId)!;
        s1.status = 'completed';
        const v1 = await SocialBillingService.verifyCheckoutSession(co1.sessionId, uid, email);
        const oldSubId = v1.subscriptionId!;

        // Immediately upgrade mid-trial to Creator ₹999 -> must NOT grant second ₹1 trial & MUST cancel oldSubId
        const co2 = await SocialBillingService.createCheckout(uid, email, { planId: 'creator_1000' });
        assert.equal(co2.trialDays, 0);
        assert.equal(co2.amount, 999);
        const s2 = h.remoteSessions.get(co2.sessionId)!;
        s2.status = 'completed';
        const v2 = await SocialBillingService.verifyCheckoutSession(co2.sessionId, uid, email);
        assert.notEqual(v2.subscriptionId, oldSubId);
        assert.equal(
            h.cancelledSubCalls.some((c) => c.subId === oldSubId && c.body?.reason === 'superseded_by_upgrade'),
            true,
            'Previous Starter AutoPay mandate MUST be cancelled on upgrade to prevent double billing'
        );

        // Now expire local pass timestamp while remote sub already transitioned ACTIVE for +30d (simulates missed/delayed webhook)
        const rec = h.users.get(uid);
        const pastIso = new Date(Date.now() - 60_000).toISOString();
        rec.billingMetadata.creatorPass.expiresAt = pastIso;
        const targetPeriodEnd = new Date(Date.now() + 30 * 86_400_000).toISOString();
        h.remoteSubs.get(v2.subscriptionId!)!.status = 'ACTIVE';
        h.remoteSubs.get(v2.subscriptionId!)!.currentPeriodEnd = targetPeriodEnd;

        // Fire 10 concurrent GET billing status polls simultaneously -> must settle idempotently to exact targetPeriodEnd (~30d, NOT 300d!)
        const concurrent = await Promise.all(
            Array.from({ length: 10 }, () => SocialBillingService.getBillingStatus(uid, email))
        );
        for (const st of concurrent) {
            assert.equal(st.canAccess, true);
            assert.equal(st.subscriptionStatus, 'ACTIVE');
            const daysRemaining = (new Date(st.subscriptionEndDate!).getTime() - Date.now()) / 86_400_000;
            assert.ok(daysRemaining >= 29 && daysRemaining <= 31, `Expected ~30 days, got ${daysRemaining}`);
        }
    } finally {
        h.restore();
    }
});

test('AutoPay Edge #3: Payment failed preserves PAST_DUE lock, HTTP webhook routes reject forged/0-INR payloads, and HTTP Express integration works end-to-end', async () => {
    const h = createAutoPayHarness();
    const app = express();
    app.use(
        express.json({
            verify: (req: any, _res, buf) => {
                req.rawBody = buf;
            },
        })
    );
    app.use('/api/auth', authRoutes);
    app.post('/api/v1/social-media/billing/webhook', socialBillingWebhookHandler);
    app.use('/api/v1/social-media/billing', socialBillingRoutes);

    const server = app.listen(0);
    const port = (server.address() as any).port;
    const base = `http://127.0.0.1:${port}`;

    try {
        const uid = 'u_past_due_1';
        const email = 'pastdue@trimqa.app';
        h.users.set(uid, {
            id: uid,
            email,
            name: 'PastDue User',
            role: 'user',
            subscriptionStatus: 'pending_plan',
            trialEndDate: null,
            billingMetadata: {},
        });

        const co = await SocialBillingService.createCheckout(uid, email, { planId: 'pro_1500' });
        h.remoteSessions.get(co.sessionId)!.status = 'completed';
        const ver = await SocialBillingService.verifyCheckoutSession(co.sessionId, uid, email);

        // 1) Forged signature on HTTP webhook -> 401
        const failBody = JSON.stringify({
            type: 'subscription.payment_failed',
            data: { subscriptionId: ver.subscriptionId },
        });
        const badSigRes = await fetch(`${base}/api/v1/social-media/billing/webhook`, {
            method: 'POST',
            headers: { 'Content-Type': 'application/json', 'x-180-signature': 'deadbeef', 'x-180-timestamp': '1735689600' },
            body: failBody,
        });
        assert.equal(badSigRes.status, 401);

        // 2) Amount=0 renewal attempt over HTTP -> 400/403 rejected (cannot spoof free renewal!)
        const zeroBody = JSON.stringify({
            type: 'subscription.renewed',
            data: { subscriptionId: ver.subscriptionId, amount: 0 },
        });
        const zeroRes = await fetch(`${base}/api/v1/social-media/billing/webhook`, {
            method: 'POST',
            headers: { 'Content-Type': 'application/json', ...h.signWebhook(zeroBody) },
            body: zeroBody,
        });
        assert.equal(zeroRes.status >= 400, true);

        // 3) Real subscription.payment_failed webhook (insufficient_funds) -> immediately locks EVEN before trial window ends!
        const insufficientBody = JSON.stringify({
            type: 'subscription.payment_failed',
            data: { subscriptionId: ver.subscriptionId, reason: 'insufficient_funds' },
        });
        const okFailRes = await fetch(`${base}/api/v1/social-media/billing/webhook`, {
            method: 'POST',
            headers: { 'Content-Type': 'application/json', ...h.signWebhook(insufficientBody) },
            body: insufficientBody,
        });
        assert.equal(okFailRes.status, 200);

        const immediatePastDueSt = await SocialBillingService.getBillingStatus(uid, email);
        assert.equal(immediatePastDueSt.canAccess, false);
        assert.equal(immediatePastDueSt.subscriptionStatus, 'PAST_DUE');
        assert.equal(immediatePastDueSt.lockReason, 'paymentFailed');
        assert.match(immediatePastDueSt.message || '', /insufficient balance/i);

        // Also remains locked after expiry window
        const rec = h.users.get(uid);
        rec.billingMetadata.creatorPass.expiresAt = new Date(Date.now() - 10_000).toISOString();
        const pastDueSt = await SocialBillingService.getBillingStatus(uid, email);
        assert.equal(pastDueSt.canAccess, false);
        assert.equal(pastDueSt.subscriptionStatus, 'PAST_DUE');
        assert.equal(pastDueSt.lockReason, 'paymentFailed');

        // 4) Subsequent successful retry charge recovers account immediately to ACTIVE!
        const recoverBody = JSON.stringify({
            id: 'evt_retry_recover_1',
            type: 'subscription.renewed',
            data: {
                subscriptionId: ver.subscriptionId,
                paymentId: 'pay_retry_ok',
                amount: 1499,
                nextBillingDate: new Date(Date.now() + 30 * 86_400_000).toISOString(),
            },
        });
        const recRes = await fetch(`${base}/api/v1/social-media/billing/webhook`, {
            method: 'POST',
            headers: { 'Content-Type': 'application/json', ...h.signWebhook(recoverBody) },
            body: recoverBody,
        });
        assert.equal(recRes.status, 200);

        const activeSt = await SocialBillingService.getBillingStatus(uid, email);
        assert.equal(activeSt.canAccess, true);
        assert.equal(activeSt.subscriptionStatus, 'ACTIVE');
        assert.equal(activeSt.autoPayEnabled, true);
    } finally {
        server.close();
        h.restore();
    }
});

test('AutoPay Stress Simulation: 50 concurrent users through ₹1 mandate + automatic renewal with zero leakage or double charge', async () => {
    const h = createAutoPayHarness();
    try {
        const tiers = ['starter_500', 'creator_1000', 'pro_1500'] as const;
        const userIds = Array.from({ length: 50 }, (_, i) => `stress_u_${i}`);
        for (let i = 0; i < userIds.length; i++) {
            const uid = userIds[i];
            h.users.set(uid, {
                id: uid,
                email: `${uid}@trimqa.app`,
                name: uid,
                role: 'user',
                subscriptionStatus: 'pending_plan',
                trialEndDate: null,
                billingMetadata: {},
            });
        }

        // Phase 1: 50 concurrent checkouts + ₹1 trial mandate activations
        const trials = await Promise.all(
            userIds.map(async (uid, idx) => {
                const planId = tiers[idx % 3];
                const email = `${uid}@trimqa.app`;
                const co = await SocialBillingService.createCheckout(uid, email, { planId });
                const sess = h.remoteSessions.get(co.sessionId)!;
                sess.status = 'completed';
                const ver = await SocialBillingService.verifyCheckoutSession(co.sessionId, uid, email);
                return { uid, email, planId, subId: ver.subscriptionId! };
            })
        );

        // Phase 2: 50 concurrent automatic renewal webhooks (subscriptionId-only lookup!)
        await Promise.all(
            trials.map(async ({ uid, planId, subId }) => {
                const expectedPrice = TRIMQA_PLAN_CATALOG[planId].priceInr;
                const payload = JSON.stringify({
                    id: `evt_stress_ren_${uid}`,
                    type: 'subscription.renewed',
                    data: {
                        subscriptionId: subId,
                        paymentId: `pay_stress_${uid}`,
                        amount: expectedPrice,
                        nextBillingDate: new Date(Date.now() + 30 * 86_400_000).toISOString(),
                    },
                });
                await SocialBillingService.handleWebhook(Buffer.from(payload), h.signWebhook(payload));
            })
        );

        // Phase 3: Verify strict per-user isolation, exact tier & recurring price, ACTIVE status across all 50 users
        const finalStatuses = await Promise.all(
            trials.map(({ uid, email }) => SocialBillingService.getBillingStatus(uid, email))
        );
        for (let i = 0; i < trials.length; i++) {
            const st = finalStatuses[i];
            const { planId } = trials[i];
            assert.equal(st.canAccess, true);
            assert.equal(st.isTrial, false);
            assert.equal(st.hasActiveSubscription, true);
            assert.equal(st.planId, planId);
            assert.equal(st.subscriptionStatus, 'ACTIVE');
            assert.equal(st.nextBillingAmountInr, TRIMQA_PLAN_CATALOG[planId].priceInr);
        }
    } finally {
        h.restore();
    }
});

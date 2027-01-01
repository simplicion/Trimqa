import test from 'node:test';
import assert from 'node:assert/strict';
import express from 'express';
import http from 'http';
import crypto from 'crypto';
import { prisma } from '@workspace/db';
import * as SocialMediaModule from '@workspace/social-media';
import authRoutes from './routes/auth.routes';
import billingRouter, { socialBillingWebhookHandler } from './api/v1/social-media/billing/social-billing.routes';
import socialProjectRoutes from './api/v1/social-media/projects/social-project.routes';
import videoAgentRouter from './api/v1/video-agent/video-agent.routes';
import { isRenderDirectiveText } from './api/v1/video-agent/video-agent.service';
import {
    calculatePlanAmountInr,
    MONTHLY_PRICE_INR,
    DAILY_RATE_INR,
    SocialBillingService,
} from './api/v1/social-media/billing/social-billing.service';
import { protect, clearAuthTokenCache } from './middleware/auth';
import { requireActiveSubscriptionOrPass } from './middleware/creator-access-guard';
import { setAuthEmailSender, AuthEmailMessage } from './services/auth/auth-email.service';
import { clearMemoryOtpStore } from './services/auth/otp.service';

async function withServer(app: express.Express, fn: (base: string) => Promise<void>) {
    const server = http.createServer(app);
    await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', resolve));
    const addr = server.address() as { port: number };
    try {
        await fn(`http://127.0.0.1:${addr.port}`);
    } finally {
        server.closeAllConnections?.();
        await new Promise<void>((resolve) => server.close(() => resolve()));
    }
}

function createInMemoryDbStub() {
    const users = new Map<string, any>();
    const notifications: any[] = [];
    const otps: any[] = [];
    const projects: any[] = [];

    const userDelegate = {
        findFirst: async ({ where }: any) => {
            if (!where) return null;
            for (const u of users.values()) {
                if (where.OR && Array.isArray(where.OR)) {
                    const hit = where.OR.some((c: any) => (c.id && u.id === c.id) || (c.ssoId && u.ssoId === c.ssoId));
                    if (hit) return u;
                }
                if (where.username && u.username === where.username) {
                    if (where.id?.not && u.id === where.id.not) continue;
                    return u;
                }
                if (where.email && u.email === String(where.email).toLowerCase()) return u;
                if (where.id && typeof where.id === 'string' && u.id === where.id) return u;
            }
            return null;
        },
        findUnique: async ({ where }: any) => {
            if (where?.id) return Array.from(users.values()).find((u) => u.id === where.id) || null;
            if (where?.email) return users.get(String(where.email).toLowerCase()) || null;
            return null;
        },
        create: async ({ data }: any) => {
            const row = {
                billingMetadata: {},
                onboardingCompleted: false,
                authProvider: 'email',
                ...data,
                email: String(data.email).toLowerCase(),
            };
            users.set(row.email, row);
            return row;
        },
        update: async ({ where, data }: any) => {
            let row = where?.id ? Array.from(users.values()).find((u) => u.id === where.id) : null;
            if (!row && where?.email) row = users.get(String(where.email).toLowerCase());
            if (!row) throw new Error('User not found');
            Object.assign(row, data);
            users.set(row.email, row);
            return row;
        },
    };

    const authOtpCodeDelegate = {
        findFirst: async ({ where }: any) => {
            const matches = otps
                .filter(
                    (o) =>
                        o.email === where.email &&
                        o.purpose === where.purpose &&
                        (where.consumedAt === undefined || o.consumedAt === where.consumedAt),
                )
                .sort((a, b) => b.createdAt.getTime() - a.createdAt.getTime());
            return matches[0] || null;
        },
        updateMany: async ({ where, data }: any) => {
            for (const o of otps) {
                if (
                    o.email === where.email &&
                    o.purpose === where.purpose &&
                    (where.consumedAt === undefined || o.consumedAt === where.consumedAt)
                ) {
                    Object.assign(o, data);
                }
            }
            return { count: 1 };
        },
        create: async ({ data }: any) => {
            const rec = { id: `otp_${otps.length + 1}`, createdAt: new Date(), consumedAt: null, ...data };
            otps.push(rec);
            return rec;
        },
        update: async ({ where, data }: any) => {
            const rec = otps.find((o) => o.id === where.id);
            if (rec) Object.assign(rec, data);
            return rec;
        },
    };

    const projectDelegate = {
        count: async ({ where }: any) =>
            projects.filter((p) => p.userId === where.userId && p.deletedAt == null).length,
        create: async ({ data }: any) => {
            const p = { id: `proj_${projects.length + 1}`, deletedAt: null, ...data };
            projects.push(p);
            return p;
        },
        findMany: async ({ where }: any) =>
            projects.filter((p) => p.userId === where?.userId && p.deletedAt == null),
        findUnique: async ({ where }: any) =>
            projects.find((p) => p.id === where?.id) || null,
    };

    const notificationDelegate = {
        create: async ({ data }: any) => {
            const n = { id: `notif_${notifications.length + 1}`, createdAt: new Date(), ...data };
            notifications.push(n);
            return n;
        },
        findMany: async ({ where }: any) =>
            notifications.filter((n) => n.userId === where?.userId),
    };

    return { users, otps, projects, notifications, userDelegate, authOtpCodeDelegate, projectDelegate, notificationDelegate };
}

test('INR 1,499 Pricing Table: exact amounts across 1..30 days and /plans response', async () => {
    assert.equal(MONTHLY_PRICE_INR, 1499);
    assert.equal(DAILY_RATE_INR, 54);
    assert.equal(calculatePlanAmountInr('recharge', 1), 54);
    assert.equal(calculatePlanAmountInr('recharge', 7), 375);
    assert.equal(calculatePlanAmountInr('recharge', 14), 750);
    assert.equal(calculatePlanAmountInr('recharge', 27), 1445);
    assert.equal(calculatePlanAmountInr('recharge', 28), 1499);
    assert.equal(calculatePlanAmountInr('recharge', 30), 1499);
    assert.equal(calculatePlanAmountInr('monthly', 30), 1499);

    const plans = await SocialBillingService.getPlans();
    assert.equal(plans.length, 4);
    assert.equal(plans[0].id, 'starter_500');
    assert.equal(plans[0].price, 499);
    assert.equal((plans[0] as any).currency, 'INR');
    assert.equal(plans[1].id, 'creator_1000');
    assert.equal(plans[1].price, 999);
    assert.equal(plans[2].id, 'pro_1500');
    assert.equal(plans[2].price, 1499);
    assert.equal((plans[2] as any).currency, 'INR');
    assert.equal(plans[3].id, 'extra_project_monthly');
    assert.equal(plans[3].price, 650);
    assert.equal((plans[3] as any).currency, 'INR');
});

test('E2E + Race Simulation: New User Onboarding -> Pre-Payment Gate -> 180 Pay ₹1,499 Checkout -> Concurrent Webhook & Polling Capture -> Unlocked', async () => {
    const orig = {
        $transaction: (prisma as any).$transaction,
        user: (prisma as any).user,
        authOtpCode: (prisma as any).authOtpCode,
        project: (prisma as any).project,
        fetch: globalThis.fetch,
        origClientId: process.env['180_CLIENT_ID'],
        origClientSecret: process.env['180_CLIENT_SECRET'],
        origWebhookSecret: process.env['180_WEBHOOK_SECRET'],
        origCreateProject: (SocialMediaModule as any).SocialProjectService?.createProject,
    };

    const fakeDb = createInMemoryDbStub();
    (prisma as any).user = fakeDb.userDelegate;
    (prisma as any).authOtpCode = fakeDb.authOtpCodeDelegate;
    (prisma as any).project = fakeDb.projectDelegate;
    (prisma as any).notification = fakeDb.notificationDelegate;
    process.env['180_CLIENT_ID'] = 'test_client_180';
    process.env['180_CLIENT_SECRET'] = 'test_secret_180';
    process.env['180_WEBHOOK_SECRET'] = 'test_webhook_secret_180';
    clearMemoryOtpStore();
    clearAuthTokenCache();

    const socialServiceObj =
        (SocialMediaModule as any).SocialProjectService ||
        (SocialMediaModule as any).default?.SocialProjectService;
    if (socialServiceObj) {
        socialServiceObj.createProject = async (body: any, _actorId: string, ownerId: string) => {
            const p = { id: `proj_${fakeDb.projects.length + 1}`, name: body.name || 'First Studio', userId: ownerId, deletedAt: null };
            fakeDb.projects.push(p);
            return p;
        };
    }

    const emails: AuthEmailMessage[] = [];
    setAuthEmailSender(async (m) => {
        emails.push(m);
    });

    const checkoutSessions = new Map<string, { settled: boolean; amount: number; metadata: any }>();
    const origFetch = orig.fetch;
    globalThis.fetch = (async (url: any, init?: any) => {
        const s = String(url);
        if (s === 'https://api.180core.cloud/api/v1/checkout/sessions') {
            const body = JSON.parse(init.body);
            const sid = `cs_live_1499_${checkoutSessions.size + 1}`;
            checkoutSessions.set(sid, { settled: false, amount: body.amount, metadata: body.metadata });
            return new Response(JSON.stringify({ sessionId: sid, status: 'pending' }), {
                status: 200,
                headers: { 'Content-Type': 'application/json' },
            });
        }
        const statusMatch = s.match(/\/api\/v1\/checkout\/sessions\/([^/]+)\/status$/);
        if (statusMatch) {
            const sid = decodeURIComponent(statusMatch[1]);
            const sess = checkoutSessions.get(sid);
            if (!sess) return new Response(JSON.stringify({ error: 'Not found' }), { status: 404 });
            return new Response(
                JSON.stringify({
                    success: true,
                    status: sess.settled ? 'CAPTURED' : 'PENDING',
                    isPaid: sess.settled,
                    transactionId: sess.settled ? `pay_${sid}` : undefined,
                    amount: sess.amount,
                    currency: 'INR',
                    metadata: sess.metadata,
                }),
                { status: 200, headers: { 'Content-Type': 'application/json' } },
            );
        }
        return origFetch(url, init);
    }) as any;

    const app = express();
    app.use(express.json({ verify: (req: any, _res, buf) => { req.rawBody = buf; } }));
    app.use('/api/auth', authRoutes);
    app.post('/api/v1/social-media/billing/webhook', socialBillingWebhookHandler);
    app.use('/api/v1/social-media/billing', billingRouter);
    app.get('/api/v1/social-media/projects', protect, requireActiveSubscriptionOrPass, (req: any, res) => {
        const list = fakeDb.projects.filter((p) => p.userId === req.user.id);
        res.json({ success: true, projects: list });
    });

    try {
        await withServer(app, async (base) => {
            // 1. Complete Email OTP Sign-Up
            const s1 = await origFetch(`${base}/api/auth/signup/send-otp`, {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({ email: 'founder@trimqa.app' }),
            });
            assert.equal(s1.status, 200);
            const v1: any = await (await origFetch(`${base}/api/auth/signup/verify-otp`, {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({ email: 'founder@trimqa.app', otp: emails[0].otp }),
            })).json();
            const c1: any = await (await origFetch(`${base}/api/auth/signup/complete`, {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({ signupToken: v1.signupToken, password: 'FounderPass2026', name: 'Aarav' }),
            })).json();
            assert.equal(c1.needsOnboarding, true);
            const token = c1.accessToken;

            // 2. Onboarding: Update profile + create FIRST project even before paying
            const prof = await origFetch(`${base}/api/auth/profile`, {
                method: 'PUT',
                headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${token}` },
                body: JSON.stringify({ name: 'Aarav Mehta', country: 'India', onboardingCompleted: false }),
            });
            assert.equal(prof.status, 200);

            const proj1 = await origFetch(`${base}/api/auth/onboarding/project`, {
                method: 'POST',
                headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${token}` },
                body: JSON.stringify({ name: 'Aarav Studio' }),
            });
            assert.equal(proj1.status, 201);

            // Second project via onboarding endpoint MUST be blocked (prevents free multi-project bypass)
            const proj2 = await origFetch(`${base}/api/auth/onboarding/project`, {
                method: 'POST',
                headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${token}` },
                body: JSON.stringify({ name: 'Bypass Studio' }),
            });
            assert.equal(proj2.status, 403);

            // 3. New account starts in pending_plan (no free trial without ₹1 AutoPay) & pays ₹1 after creating first project
            const createdUser = fakeDb.users.get('founder@trimqa.app');
            assert.equal(createdUser?.trialEndDate, null);
            assert.equal(createdUser?.subscriptionStatus, 'pending_plan');

            const pendingBilling: any = await (await origFetch(`${base}/api/v1/social-media/billing/status`, {
                headers: { Authorization: `Bearer ${token}` },
            })).json();
            assert.equal(pendingBilling.canAccess, false);
            assert.equal(pendingBilling.isTrial, false);
            assert.equal(pendingBilling.lockReason, 'planSelectionRequired');

            // Downstream routes stay locked until ₹1 AutoPay mandate is authorized
            const gatedBeforePay = await origFetch(`${base}/api/v1/social-media/projects`, {
                headers: { Authorization: `Bearer ${token}` },
            });
            assert.equal(gatedBeforePay.status, 403);

            // 4. Create ₹1 AutoPay 48-hour trial checkout session for Pro (₹1,499/mo recurring)
            const coRes = await origFetch(`${base}/api/v1/social-media/billing/checkout`, {
                method: 'POST',
                headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${token}` },
                body: JSON.stringify({ planId: 'pro_1500', returnUrl: 'workspace180://oauth/callback' }),
            });
            assert.equal(coRes.status, 200);
            const coJson: any = await coRes.json();
            assert.equal(coJson.amount, 1);
            assert.equal(coJson.recurringAmount, 1499);
            assert.equal(coJson.trialDays, 2);
            assert.equal(coJson.currency, 'INR');
            const sid = coJson.sessionId;
            assert.ok(sid);

            // Simulate ₹1 AutoPay trial verification + concurrent webhook/polling race
            checkoutSessions.get(sid)!.settled = true;
            const trialWhBody = JSON.stringify({
                type: 'subscription.activated',
                data: {
                    sessionId: sid,
                    transactionId: `pay_${sid}`,
                    subscriptionId: 'sub_e2e_1',
                    status: 'TRIALING',
                    amount: 1,
                    metadata: { userId: c1.user.id, userEmail: 'founder@trimqa.app', type: 'monthly', days: 2, trialDays: 2, setupAmount: 1, recurringAmount: 1499, planId: 'pro_1500' },
                },
            });
            const trialWhSig = crypto.createHmac('sha256', 'test_webhook_secret_180').update(trialWhBody).digest('hex');

            const burst = await Promise.all([
                origFetch(`${base}/api/v1/social-media/billing/webhook`, {
                    method: 'POST',
                    headers: { 'Content-Type': 'application/json', 'x-180-signature': trialWhSig },
                    body: trialWhBody,
                }),
                origFetch(`${base}/api/v1/social-media/billing/activate`, {
                    method: 'POST',
                    headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${token}` },
                    body: JSON.stringify({ sessionId: sid }),
                }),
                ...Array.from({ length: 10 }, () =>
                    origFetch(`${base}/api/v1/social-media/billing/sessions/${encodeURIComponent(sid)}/status`, {
                        headers: { Authorization: `Bearer ${token}` },
                    }),
                ),
            ]);
            for (const r of burst) assert.equal(r.status, 200);

            // Verify 1-day trial is active (next billing = ₹1,499) before renewal
            const trialStRes: any = await (await origFetch(`${base}/api/v1/social-media/billing/status`, {
                headers: { Authorization: `Bearer ${token}` },
            })).json();
            assert.equal(trialStRes.canAccess, true);
            assert.equal(trialStRes.isTrial, true);
            assert.equal(trialStRes.autoPayEnabled, true);
            assert.equal(trialStRes.nextBillingAmountInr, 1499);

            // Fire subscription.renewed webhook (₹1,499 recurring cycle)
            const renewBody = JSON.stringify({
                id: 'evt_e2e_renew_1',
                type: 'subscription.renewed',
                data: {
                    subscriptionId: 'sub_e2e_1',
                    paymentId: `pay_renew_${sid}`,
                    amount: 1499,
                    metadata: { userId: c1.user.id, userEmail: 'founder@trimqa.app', type: 'monthly', days: 30, planId: 'pro_1500' },
                },
            });
            const renewSig = crypto.createHmac('sha256', 'test_webhook_secret_180').update(renewBody).digest('hex');
            const renewRes = await origFetch(`${base}/api/v1/social-media/billing/webhook`, {
                method: 'POST',
                headers: { 'Content-Type': 'application/json', 'x-180-signature': renewSig },
                body: renewBody,
            });
            assert.equal(renewRes.status, 200);

            // Verify full monthly subscription unlocked after renewal
            const stRes: any = await (await origFetch(`${base}/api/v1/social-media/billing/status`, {
                headers: { Authorization: `Bearer ${token}` },
            })).json();
            assert.equal(stRes.canAccess, true);
            assert.equal(stRes.isTrial, false);
            assert.equal(stRes.hasActiveSubscription, true);
            assert.equal(stRes.monthlyRate, 1499);
            assert.equal(stRes.passDetails.days, 30);

            const unlockedProjects = await origFetch(`${base}/api/v1/social-media/projects`, {
                headers: { Authorization: `Bearer ${token}` },
            });
            assert.equal(unlockedProjects.status, 200);
            const projList: any = await unlockedProjects.json();
            assert.equal(projList.projects.length, 1);
            assert.equal(projList.projects[0].name, 'Aarav Studio');
        });
    } finally {
        setAuthEmailSender(null);
        globalThis.fetch = orig.fetch;
        (prisma as any).user = orig.user;
        (prisma as any).authOtpCode = orig.authOtpCode;
        (prisma as any).project = orig.project;
        if (socialServiceObj && orig.origCreateProject) socialServiceObj.createProject = orig.origCreateProject;
        if (orig.origClientId !== undefined) process.env['180_CLIENT_ID'] = orig.origClientId;
        else delete process.env['180_CLIENT_ID'];
        if (orig.origClientSecret !== undefined) process.env['180_CLIENT_SECRET'] = orig.origClientSecret;
        else delete process.env['180_CLIENT_SECRET'];
        if (orig.origWebhookSecret !== undefined) process.env['180_WEBHOOK_SECRET'] = orig.origWebhookSecret;
        else delete process.env['180_WEBHOOK_SECRET'];
    }
});

test('Stress Simulation: 25 concurrent user signups, Google OAuth code replay race & 100 concurrent authenticated reads', async () => {
    const orig = {
        $transaction: (prisma as any).$transaction,
        user: (prisma as any).user,
        authOtpCode: (prisma as any).authOtpCode,
        project: (prisma as any).project,
        fetch: globalThis.fetch,
        googleClientId: process.env.GOOGLE_CLIENT_ID,
        googleClientSecret: process.env.GOOGLE_CLIENT_SECRET,
    };
    const fakeDb = createInMemoryDbStub();
    (prisma as any).user = fakeDb.userDelegate;
    (prisma as any).authOtpCode = fakeDb.authOtpCodeDelegate;
    (prisma as any).project = fakeDb.projectDelegate;
    (prisma as any).notification = fakeDb.notificationDelegate;
    process.env.GOOGLE_CLIENT_ID = 'stress-google-id';
    process.env.GOOGLE_CLIENT_SECRET = 'stress-google-secret';
    clearMemoryOtpStore();
    clearAuthTokenCache();

    const otpsByEmail = new Map<string, string>();
    setAuthEmailSender(async (m) => {
        otpsByEmail.set(m.to, m.otp);
    });

    const origFetch = orig.fetch;
    globalThis.fetch = (async (url: any, init?: any) => {
        const s = String(url);
        if (s === 'https://oauth2.googleapis.com/token') {
            return new Response(JSON.stringify({ access_token: 'tok_g' }), { status: 200 });
        }
        if (s === 'https://www.googleapis.com/oauth2/v3/userinfo') {
            return new Response(
                JSON.stringify({
                    sub: 'stress_sub_1',
                    email: 'race.google@trimqa.app',
                    email_verified: true,
                    name: 'Race Tester',
                }),
                { status: 200 },
            );
        }
        return origFetch(url, init);
    }) as any;

    const app = express();
    app.use(express.json());
    app.use('/api/auth', authRoutes);

    try {
        await withServer(app, async (base) => {
            // A. 25 parallel email OTP signups & immediate login verification
            const userIndices = Array.from({ length: 25 }, (_, i) => i + 1);
            const accessTokens = await Promise.all(
                userIndices.map(async (i) => {
                    const email = `stress_user_${i}@trimqa.app`;
                    const s = await origFetch(`${base}/api/auth/signup/send-otp`, {
                        method: 'POST',
                        headers: { 'Content-Type': 'application/json' },
                        body: JSON.stringify({ email }),
                    });
                    assert.equal(s.status, 200);
                    const v = await origFetch(`${base}/api/auth/signup/verify-otp`, {
                        method: 'POST',
                        headers: { 'Content-Type': 'application/json' },
                        body: JSON.stringify({ email, otp: otpsByEmail.get(email) }),
                    });
                    assert.equal(v.status, 200);
                    const vj: any = await v.json();
                    const c = await origFetch(`${base}/api/auth/signup/complete`, {
                        method: 'POST',
                        headers: { 'Content-Type': 'application/json' },
                        body: JSON.stringify({ signupToken: vj.signupToken, password: `StressPass${i}`, name: `Creator ${i}` }),
                    });
                    assert.equal(c.status, 201);
                    const cj: any = await c.json();
                    return { email, token: cj.accessToken as string, userId: cj.user.id as string };
                }),
            );

            // B. One-time Google OAuth code race: 10 parallel /google/exchange calls -> EXACTLY 1 succeeds!
            const startRes = await origFetch(`${base}/api/auth/google/start`, { redirect: 'manual' });
            const state = new URL(startRes.headers.get('location')!).searchParams.get('state')!;
            const cbRes = await origFetch(`${base}/api/auth/google/callback?code=g_code&state=${encodeURIComponent(state)}`, { redirect: 'manual' });
            const gCode = new URL(cbRes.headers.get('location')!).searchParams.get('googleAuthCode')!;

            const exchangeBurst = await Promise.all(
                Array.from({ length: 10 }, () =>
                    origFetch(`${base}/api/auth/google/exchange`, {
                        method: 'POST',
                        headers: { 'Content-Type': 'application/json' },
                        body: JSON.stringify({ googleAuthCode: gCode }),
                    }),
                ),
            );
            const okCount = exchangeBurst.filter((r) => r.status === 200).length;
            const rejectedCount = exchangeBurst.filter((r) => r.status === 401).length;
            assert.equal(okCount, 1, 'One-time Google auth code must succeed strictly once under parallel race');
            assert.equal(rejectedCount, 9);

            // C. 100 parallel /api/auth/me reads across all 25 users validating zero cross-user bleed
            const started = Date.now();
            const reads = await Promise.all(
                Array.from({ length: 100 }, (_, idx) => {
                    const u = accessTokens[idx % accessTokens.length];
                    return origFetch(`${base}/api/auth/me`, {
                        headers: { Authorization: `Bearer ${u.token}` },
                    }).then(async (r) => ({ status: r.status, body: (await r.json()) as any, expected: u }));
                }),
            );
            const elapsed = Date.now() - started;
            assert.ok(elapsed < 5000, `100 concurrent /me reads should complete quickly (took ${elapsed}ms)`);
            for (const res of reads) {
                assert.equal(res.status, 200);
                assert.equal(res.body.user.email, res.expected.email);
                assert.equal(res.body.user.id, res.expected.userId);
            }
        });
    } finally {
        setAuthEmailSender(null);
        globalThis.fetch = orig.fetch;
        (prisma as any).user = orig.user;
        (prisma as any).authOtpCode = orig.authOtpCode;
        (prisma as any).project = orig.project;
        process.env.GOOGLE_CLIENT_ID = orig.googleClientId;
        process.env.GOOGLE_CLIENT_SECRET = orig.googleClientSecret;
    }
});

test('POST /api/v1/video-agent/jobs/:id/social-copy never leaks render prompts and writes Title & Caption from transcript/context', async () => {
    const orig = {
        $transaction: (prisma as any).$transaction,
        user: (prisma as any).user,
        job: (prisma as any).videoRenderJob,
        piece: (prisma as any).calendarContentPiece,
        project: (prisma as any).project,
        brandVoice: (prisma as any).brandVoiceProfile,
    };

    const renderPrompt =
        'Enhance my attached video clip with crisp 2D motion graphics, dynamic hook framing, animated visual callout cards, synchronized high-contrast captions, and subtle background pulse while keeping my spoken voice clear.';
    assert.equal(isRenderDirectiveText(renderPrompt), true);
    assert.equal(isRenderDirectiveText('Why viewers drop off in the first 3 seconds of your reel.'), false);

    const jobRow: any = {
        id: 'job_copy_1',
        userId: 'creator_copy_1',
        provider: 'ANTIGRAVITY',
        projectId: 'proj_copy_1',
        calendarPieceId: null,
        prompt: renderPrompt,
        instructions: {
            transcriptText: 'Most viewers swipe away in 3 seconds because your hook has no clear tension. Fix the opening frame and watch retention jump.',
            stabilizeVolume: true,
        },
        status: 'COMPLETED',
        progressPercent: 100,
        outputVideoUrl: 'https://cdn.example.com/final.mp4',
        queuedAt: new Date(),
    };

    (prisma as any).user = {
        findFirst: async () => ({ id: 'creator_copy_1', email: 'c@trimqa.app', role: 'user' }),
    };
    (prisma as any).project = {
        findUnique: async () => ({ id: 'proj_copy_1', name: 'Person Branding', description: 'Creator growth' }),
    };
    (prisma as any).brandVoiceProfile = {
        findFirst: async () => ({
            defaultHashtags: ['#creatorgrowth', '#videomarketing'],
            standardCtas: ['Follow for daily retention tips.'],
        }),
    };
    (prisma as any).videoRenderJob = {
        findFirst: async () => jobRow,
        update: async ({ data }: any) => {
            Object.assign(jobRow, data);
            return jobRow;
        },
    };

    const app = express();
    app.use(express.json());
    app.use(
        '/api/v1/video-agent',
        (req: any, _res, next) => {
            req.user = { id: 'creator_copy_1', email: 'c@trimqa.app', role: 'user' };
            next();
        },
        videoAgentRouter,
    );

    try {
        await withServer(app, async (base) => {
            const res = await fetch(`${base}/api/v1/video-agent/jobs/job_copy_1/social-copy`, {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({ projectId: 'proj_copy_1' }),
            });
            assert.equal(res.status, 200);
            const json: any = await res.json();
            assert.equal(json.success, true);
            assert.ok(json.title.length > 5);
            assert.ok(json.caption.includes('Most viewers swipe away in 3 seconds'));
            assert.equal(isRenderDirectiveText(json.caption), false);
            assert.equal(json.caption.includes('Enhance my attached video clip'), false);
            assert.ok(json.caption.includes('#creatorgrowth'));

            // Subsequent GET /jobs/:id returns cached socialTitle & socialCaption immediately
            const getRes: any = await (await fetch(`${base}/api/v1/video-agent/jobs/job_copy_1`)).json();
            assert.equal(getRes.job.socialTitle, json.title);
            assert.equal(getRes.job.socialCaption, json.caption);
        });
    } finally {
        (prisma as any).user = orig.user;
        (prisma as any).videoRenderJob = orig.job;
        (prisma as any).calendarContentPiece = orig.piece;
        (prisma as any).project = orig.project;
        (prisma as any).brandVoiceProfile = orig.brandVoice;
    }
});

test('E2E Simulation: Multipart chunk ownership guard + Voice-mode job creation without manual script prompt', async () => {
    process.env.R2_ENDPOINT = 'https://acct123.r2.cloudflarestorage.com';
    process.env.R2_ACCESS_KEY = 'test-access-key';
    process.env.R2_SECRET_KEY = 'test-secret-key';
    process.env.R2_BUCKET_NAME = 'trimqa-media';

    const orig = {
        $transaction: (prisma as any).$transaction,
        user: (prisma as any).user,
        project: (prisma as any).project,
        account: (prisma as any).userVideoAgentAccount,
        job: (prisma as any).videoRenderJob,
        skill: (prisma as any).videoAgentSkill,
        style: (prisma as any).videoAgentStyle,
        billingCycleUsage: (prisma as any).billingCycleUsage,
    };

    const createdJobs: any[] = [];
    (prisma as any).user = {
        findFirst: async () => ({ id: 'voice_u1', email: 'v@trimqa.app', role: 'user' }),
        findUnique: async () => ({
            id: 'voice_u1',
            email: 'v@trimqa.app',
            subscriptionStatus: 'active',
            billingMetadata: {
                creatorPass: {
                    planId: 'pro_1500',
                    status: 'ACTIVE',
                    expiresAt: new Date(Date.now() + 30 * 86400_000).toISOString(),
                },
            },
        }),
    };
    (prisma as any).project = {
        findFirst: async () => ({ id: 'proj_v1', userId: 'voice_u1', deletedAt: null }),
        findMany: async () => [{ id: 'proj_v1', userId: 'voice_u1', createdAt: new Date(0), deletedAt: null }],
    };
    (prisma as any).billingCycleUsage = {
        findUnique: async () => ({ videosCreatedCount: 0, calendarsCreated: 0, carouselsCount: 0, textPostsCount: 0 }),
        upsert: async () => ({ videosCreatedCount: 0 }),
        updateMany: async () => ({ count: 1 }),
    };
    (prisma as any).userVideoAgentAccount = {
        findFirst: async () => ({
            id: 'acc_voice_1',
            userId: 'voice_u1',
            provider: 'ANTIGRAVITY',
            status: 'CONNECTED',
            isDefault: true,
        }),
    };
    (prisma as any).videoAgentSkill = {
        findMany: async () => [],
    };
    (prisma as any).videoAgentStyle = {
        findFirst: async () => null,
    };
    (prisma as any).videoRenderJob = {
        count: async () => 0,
        create: async ({ data }: any) => {
            const row = {
                id: 'job_voice_1',
                ...data,
                status: 'QUEUED',
                queuedAt: new Date(),
                updatedAt: new Date(),
            };
            createdJobs.push(row);
            return row;
        },
    };

    const app = express();
    app.use(express.json());
    app.use(
        '/api/v1/video-agent',
        (req: any, _res, next) => {
            req.user = { id: 'voice_u1', email: 'v@trimqa.app', role: 'user' };
            req.__billingStatus = { canAccess: true, planId: 'pro_1500', activeExtraProjectsCount: 0 };
            next();
        },
        videoAgentRouter,
    );

    try {
        await withServer(app, async (base) => {
            // Cross-user multipart complete must be blocked with 403
            const crossRes = await fetch(`${base}/api/v1/video-agent/uploads/multipart/complete`, {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({
                    key: 'video-agent-uploads/other_user/up1/clip.mp4',
                    uploadId: 'up_123',
                    parts: [{ partNumber: 1, etag: '"etag1"' }],
                }),
            });
            assert.equal(crossRes.status, 403);

            // Empty prompt allowed in Voice mode when uploaded audio attachment is present
            const voiceJobRes = await fetch(`${base}/api/v1/video-agent/jobs`, {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({
                    prompt: '',
                    provider: 'antigravity',
                    projectId: 'proj_v1',
                    instructions: {
                        inputMode: 'voice',
                        voiceMode: 'custom_audio',
                        stabilizeVolume: true,
                    },
                    sourceAssets: [
                        {
                            key: 'video-agent-uploads/voice_u1/aud_1/voiceover.m4a',
                            url: 'https://cdn.trimqa.app/video-agent-uploads/voice_u1/aud_1/voiceover.m4a',
                            category: 'audio',
                            filename: 'voiceover.m4a',
                            mimeType: 'audio/mp4',
                            sizeBytes: 2_000_000,
                        },
                    ],
                }),
            });
            assert.equal(voiceJobRes.status, 201);
            const voiceJson: any = await voiceJobRes.json();
            assert.equal(voiceJson.success, true);
            assert.equal(voiceJson.job.instructions.inputMode, 'voice');
            assert.ok(voiceJson.job.prompt.length >= 20);
        });
    } finally {
        (prisma as any).user = orig.user;
        (prisma as any).project = orig.project;
        (prisma as any).userVideoAgentAccount = orig.account;
        (prisma as any).videoRenderJob = orig.job;
        (prisma as any).videoAgentSkill = orig.skill;
        (prisma as any).videoAgentStyle = orig.style;
        (prisma as any).billingCycleUsage = orig.billingCycleUsage;
    }
});

test('Strict Limits E2E: Max 2 Projects per user (including concurrent race) + No duplicate trial on soft-deleted re-signup', async () => {
    const orig = {
        $transaction: (prisma as any).$transaction,
        user: (prisma as any).user,
        authOtpCode: (prisma as any).authOtpCode,
        project: (prisma as any).project,
        brandVoiceProfile: (prisma as any).brandVoiceProfile,
        notification: (prisma as any).notification,
    };

    const fakeDb = createInMemoryDbStub();
    // Pre-seed a previously deleted user whose 3-day free trial already expired
    const expiredEmail = 'repeat.trial@trimqa.app';
    fakeDb.users.set(expiredEmail, {
        id: 'u_repeat_1',
        email: expiredEmail,
        name: 'Repeat User',
        password: null,
        deletedAt: new Date(Date.now() - 86_400_000),
        subscriptionStatus: 'expired',
        trialEndDate: new Date(Date.now() - 5 * 86_400_000),
        billingMetadata: { trialGrantedOnce: true },
    });

    (prisma as any).user = fakeDb.userDelegate;
    (prisma as any).authOtpCode = fakeDb.authOtpCodeDelegate;
    (prisma as any).notification = fakeDb.notificationDelegate;
    (prisma as any).brandVoiceProfile = {
        create: async ({ data }: any) => ({ id: `bv_${Date.now()}`, ...data }),
    };
    (prisma as any).project = {
        ...fakeDb.projectDelegate,
        findFirst: async ({ where }: any) => {
            const id = where?.id;
            const found = fakeDb.projects.find((p) => p.id === id);
            if (!found) return null;
            return {
                ...found,
                socialAccounts: [],
                brandVoiceProfile: null,
                contentCalendars: [],
                socialPosts: [],
                socialConversations: [],
            };
        },
    };

    const emails: AuthEmailMessage[] = [];
    setAuthEmailSender(async (m) => {
        emails.push(m);
    });
    clearMemoryOtpStore();

    const app = express();
    app.use(express.json());
    app.use('/api/auth', authRoutes);
    app.use(
        '/api/v1/social-media/projects',
        (req: any, _res, next) => {
            req.user = { id: 'u_limit_1', email: 'limit@trimqa.app', role: 'user' };
            next();
        },
        socialProjectRoutes,
    );

    const validBrandBody = (name: string) => ({
        name,
        niche: 'Creator Tools',
        tone: 'Direct & Crisp',
        targetAudience: 'Video Creators',
        positioning: 'Fast 2D Motion Studio',
        pillars: ['Tutorials', 'Case Studies'],
        colors: { primary: '#EA580C', secondary: '#FFFFFF' },
    });

    try {
        await withServer(app, async (base) => {
            // 1) Project 1 succeeds (201)
            const r1 = await fetch(`${base}/api/v1/social-media/projects`, {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify(validBrandBody('Brand Alpha')),
            });
            assert.equal(r1.status, 201);

            // 2) Concurrent attempt for Project 2 + Project 3: exactly ONE succeeds (201) and ONE is blocked (403 PROJECT_LIMIT_REACHED)
            const [r2, r3] = await Promise.all([
                fetch(`${base}/api/v1/social-media/projects`, {
                    method: 'POST',
                    headers: { 'Content-Type': 'application/json' },
                    body: JSON.stringify(validBrandBody('Brand Beta')),
                }),
                fetch(`${base}/api/v1/social-media/projects`, {
                    method: 'POST',
                    headers: { 'Content-Type': 'application/json' },
                    body: JSON.stringify(validBrandBody('Brand Gamma')),
                }),
            ]);
            const statuses = [r2.status, r3.status].sort();
            assert.deepEqual(statuses, [201, 403], `Expected [201, 403], got ${JSON.stringify(statuses)}`);
            const blockedJson: any = r2.status === 403 ? await r2.json() : await r3.json();
            assert.equal(blockedJson.code, 'PROJECT_LIMIT_REACHED');
            assert.equal(blockedJson.maxProjects, 2);

            // 3) Repeat signup with previously expired deleted email MUST NOT grant another 3-day free trial
            await fetch(`${base}/api/auth/signup/send-otp`, {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({ email: expiredEmail }),
            });
            const vRes: any = await (await fetch(`${base}/api/auth/signup/verify-otp`, {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({ email: expiredEmail, otp: emails[0].otp }),
            })).json();
            const cRes: any = await (await fetch(`${base}/api/auth/signup/complete`, {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({ signupToken: vRes.signupToken, password: 'RepeatUser2026!', name: 'Repeat' }),
            })).json();
            assert.ok(cRes.accessToken);

            const st = await SocialBillingService.getBillingStatus('u_repeat_1', expiredEmail);
            assert.equal(st.canAccess, false);
            assert.equal(st.isTrial, false);
            assert.equal(st.lockReason, 'subscriptionExpired');
        });
    } finally {
        setAuthEmailSender(null);
        (prisma as any).user = orig.user;
        (prisma as any).authOtpCode = orig.authOtpCode;
        (prisma as any).project = orig.project;
        (prisma as any).brandVoiceProfile = orig.brandVoiceProfile;
        (prisma as any).notification = orig.notification;
    }
});

test('POST /api/v1/video-agent/jobs/:id/social-copy strips "Create a 2D animated video for:" + Hook/Script boilerplate and refreshes stale directive cache', async () => {
    const orig = {
        $transaction: (prisma as any).$transaction,
        user: (prisma as any).user,
        job: (prisma as any).videoRenderJob,
        piece: (prisma as any).calendarContentPiece,
        project: (prisma as any).project,
        brandVoice: (prisma as any).brandVoiceProfile,
    };

    const rawScriptPrompt = [
        'Create a 2D animated video for: The Brutal Truth About Scaling Your Business',
        '',
        'Hook: Stop lying to yourself. You are paying with your time.',
        '',
        'Script:',
        'Stop lying to yourself. Every time you refuse to invest in systems or talent, you burn years of growth.',
    ].join('\n');

    assert.equal(isRenderDirectiveText(rawScriptPrompt), true);

    const jobRow: any = {
        id: 'job_copy_script_fix',
        userId: 'creator_copy_2',
        provider: 'ANTIGRAVITY',
        projectId: 'proj_copy_2',
        calendarPieceId: null,
        prompt: rawScriptPrompt,
        instructions: {
            // Simulate older buggy cache that stored raw prompt text
            generatedSocialCopy: {
                title: 'Create a 2D animated video for: The Brutal Truth About Scaling Your Business',
                caption: rawScriptPrompt,
            },
        },
        status: 'COMPLETED',
        progressPercent: 100,
        outputVideoUrl: 'https://cdn.example.com/scaling.mp4',
        queuedAt: new Date(),
    };

    (prisma as any).user = { findFirst: async () => ({ id: 'creator_copy_2', email: 'c2@trimqa.app', role: 'user' }) };
    (prisma as any).project = { findUnique: async () => ({ id: 'proj_copy_2', name: 'Person Branding', description: 'Founder systems' }) };
    (prisma as any).brandVoiceProfile = { findFirst: async () => ({ defaultHashtags: ['#scaling', '#founders'], standardCtas: [] }) };
    (prisma as any).videoRenderJob = {
        findFirst: async () => jobRow,
        update: async ({ data }: any) => {
            Object.assign(jobRow, data);
            return jobRow;
        },
    };

    const app = express();
    app.use(express.json());
    app.use(
        '/api/v1/video-agent',
        (req: any, _res, next) => {
            req.user = { id: 'creator_copy_2', email: 'c2@trimqa.app', role: 'user' };
            next();
        },
        videoAgentRouter,
    );

    try {
        await withServer(app, async (base) => {
            const getBefore: any = await (await fetch(`${base}/api/v1/video-agent/jobs/job_copy_script_fix`)).json();
            assert.equal(getBefore.job.socialTitle, null);
            assert.equal(getBefore.job.socialCaption, null);

            const copyRes: any = await (
                await fetch(`${base}/api/v1/video-agent/jobs/job_copy_script_fix/social-copy`, {
                    method: 'POST',
                    headers: { 'Content-Type': 'application/json' },
                    body: JSON.stringify({ projectId: 'proj_copy_2' }),
                })
            ).json();
            assert.equal(copyRes.success, true);
            assert.equal(copyRes.title.includes('Create a 2D'), false);
            assert.equal(copyRes.caption.includes('Create a 2D animated video'), false);
            assert.equal(copyRes.caption.includes('Script:'), false);
            assert.ok(copyRes.title.includes('Brutal Truth'));
            assert.ok(copyRes.caption.includes('#scaling'));
        });
    } finally {
        (prisma as any).user = orig.user;
        (prisma as any).videoRenderJob = orig.job;
        (prisma as any).calendarContentPiece = orig.piece;
        (prisma as any).project = orig.project;
        (prisma as any).brandVoiceProfile = orig.brandVoice;
    }
});

test('POST /api/v1/social-media/posts DELETE & bulk-delete remove drafts/scheduled posts, unlink automations, and block active publishing', async () => {
    const origPost = (prisma as any).socialPost;
    const origAuto = (prisma as any).videoCalendarAutomation;
    const deletedIds: string[] = [];
    const disabledAutomationsForPosts: string[] = [];

    const store: Record<string, any> = {
        p_sched: { id: 'p_sched', userId: 'u_del_1', status: 'scheduled' },
        p_draft: { id: 'p_draft', userId: 'u_del_1', status: 'draft' },
        p_pubing: { id: 'p_pubing', userId: 'u_del_1', status: 'publishing' },
    };

    (prisma as any).socialPost = {
        findFirst: async ({ where }: any) => (store[where.id]?.userId === where.userId ? store[where.id] : null),
        findMany: async ({ where }: any) =>
            (where.id?.in || []).map((id: string) => store[id]).filter((r: any) => r && r.userId === where.userId),
        deleteMany: async ({ where }: any) => {
            const ids = where.id?.in ? where.id.in : [where.id];
            for (const id of ids) {
                if (store[id]?.userId === where.userId) {
                    delete store[id];
                    deletedIds.push(id);
                }
            }
            return { count: ids.length };
        },
    };
    (prisma as any).videoCalendarAutomation = {
        updateMany: async ({ where }: any) => {
            const ids = where.socialPostId?.in ? where.socialPostId.in : [where.socialPostId];
            disabledAutomationsForPosts.push(...ids);
            return { count: ids.length };
        },
    };

    const postsRouter = (await import('./api/v1/social-media/posts/social-post.routes')).default;
    const app = express();
    app.use(express.json());
    app.use(
        '/api/v1/social-media/posts',
        (req: any, _res, next) => {
            req.user = { id: 'u_del_1', email: 'del@trimqa.app', role: 'user' };
            next();
        },
        postsRouter,
    );

    try {
        await withServer(app, async (base) => {
            // Active publishing is blocked
            const rPub = await fetch(`${base}/api/v1/social-media/posts/p_pubing`, { method: 'DELETE' });
            assert.equal(rPub.status, 409);

            // Scheduled single delete works
            const rOne = await fetch(`${base}/api/v1/social-media/posts/p_sched`, { method: 'DELETE' });
            assert.equal(rOne.status, 200);
            assert.equal(deletedIds.includes('p_sched'), true);
            assert.equal(disabledAutomationsForPosts.includes('p_sched'), true);

            // Bulk delete skips actively publishing and deletes draft
            const rBulk: any = await (
                await fetch(`${base}/api/v1/social-media/posts/bulk-delete`, {
                    method: 'POST',
                    headers: { 'Content-Type': 'application/json' },
                    body: JSON.stringify({ ids: ['p_draft', 'p_pubing'] }),
                })
            ).json();
            assert.equal(rBulk.success, true);
            assert.deepEqual(rBulk.deletedIds, ['p_draft']);
            assert.deepEqual(rBulk.skippedPublishingIds, ['p_pubing']);
        });
    } finally {
        (prisma as any).socialPost = origPost;
        (prisma as any).videoCalendarAutomation = origAuto;
    }
});

test('Password-verified Project Destruction wipes all DB records, revokes social links, and blocks wrong passwords', async () => {
    const { hashPassword } = await import('./services/auth/password.service');
    const projectsRouter = (await import('./api/v1/social-media/projects/social-project.routes')).default;
    const orig = {
        $transaction: (prisma as any).$transaction,
        user: (prisma as any).user,
        project: (prisma as any).project,
        socialAccount: (prisma as any).socialAccount,
        socialAccountCredential: (prisma as any).socialAccountCredential,
        videoRenderJob: (prisma as any).videoRenderJob,
        socialPost: (prisma as any).socialPost,
        contentCalendar: (prisma as any).contentCalendar,
        videoCalendarAutomation: (prisma as any).videoCalendarAutomation,
        videoAgentStyle: (prisma as any).videoAgentStyle,
        videoAgentSkill: (prisma as any).videoAgentSkill,
        userVideoAgentAccount: (prisma as any).userVideoAgentAccount,
        sharedContentItem: (prisma as any).sharedContentItem,
        trendReport: (prisma as any).trendReport,
        brandVoiceProfile: (prisma as any).brandVoiceProfile,
        videoAgentCharacter: (prisma as any).videoAgentCharacter,
        carouselTemplate: (prisma as any).carouselTemplate,
        carouselRenderSession: (prisma as any).carouselRenderSession,
        studioMediaAsset: (prisma as any).studioMediaAsset,
    };

    const wipedTables: string[] = [];
    const pwdHash = hashPassword('CorrectPass123!');
    (prisma as any).$transaction = async (fn: any) => fn(prisma);
    (prisma as any).user = {
        findUnique: async () => ({ id: 'u_destroy_1', password: pwdHash, billingMetadata: {} }),
        findFirst: async () => ({ id: 'u_destroy_1', password: pwdHash, billingMetadata: {} }),
        update: async () => ({ id: 'u_destroy_1' }),
    };
    (prisma as any).project = {
        findFirst: async ({ where }: any) => (where.id === 'proj_nuke' ? { id: 'proj_nuke', userId: 'u_destroy_1' } : null),
        findMany: async () => [{ id: 'proj_nuke', userId: 'u_destroy_1', projectType: 'social_media', deletedAt: null, createdAt: new Date() }],
        deleteMany: async () => {
            wipedTables.push('project');
            return { count: 1 };
        },
    };
    (prisma as any).socialAccount = {
        findMany: async () => [{ id: 'acc_ig_1', userId: 'u_destroy_1', platform: 'instagram' }],
        deleteMany: async () => {
            wipedTables.push('socialAccount');
            return { count: 1 };
        },
    };
    (prisma as any).socialAccountCredential = {
        findUnique: async () => null,
        deleteMany: async () => {
            wipedTables.push('socialAccountCredential');
            return { count: 1 };
        },
    };
    for (const table of [
        'videoRenderJob',
        'socialPost',
        'contentCalendar',
        'videoCalendarAutomation',
        'videoAgentStyle',
        'videoAgentSkill',
        'userVideoAgentAccount',
        'sharedContentItem',
        'trendReport',
        'brandVoiceProfile',
        'videoAgentCharacter',
        'carouselTemplate',
        'carouselRenderSession',
        'studioMediaAsset',
    ]) {
        (prisma as any)[table] = {
            findMany: async () => [],
            findFirst: async () => null,
            deleteMany: async () => {
                wipedTables.push(table);
                return { count: 1 };
            },
        };
    }

    const app = express();
    app.use(express.json());
    app.use(
        '/api/v1/social-media/projects',
        (req: any, _res, next) => {
            req.user = { id: 'u_destroy_1', email: 'd@trimqa.app', role: 'user' };
            next();
        },
        projectsRouter,
    );

    try {
        await withServer(app, async (base) => {
            // Wrong password rejected with 403 INVALID_PASSWORD
            const rBad = await fetch(`${base}/api/v1/social-media/projects/proj_nuke`, {
                method: 'DELETE',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({ password: 'WrongPassword!' }),
            });
            assert.equal(rBad.status, 403);
            const badJson: any = await rBad.json();
            assert.equal(badJson.code, 'INVALID_PASSWORD');

            // Valid password triggers full project destruction
            const rOk = await fetch(`${base}/api/v1/social-media/projects/proj_nuke`, {
                method: 'DELETE',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({ password: 'CorrectPass123!' }),
            });
            assert.equal(rOk.status, 200);
            const okJson: any = await rOk.json();
            assert.equal(okJson.success, true);
            assert.equal(okJson.result.revokedAccounts, 1);
            assert.ok(wipedTables.includes('socialAccountCredential'));
            assert.ok(wipedTables.includes('socialAccount'));
            assert.ok(wipedTables.includes('videoRenderJob'));
            assert.ok(wipedTables.includes('socialPost'));
            assert.ok(wipedTables.includes('contentCalendar'));
            assert.ok(wipedTables.includes('project'));
        });
    } finally {
        for (const [k, v] of Object.entries(orig)) {
            (prisma as any)[k] = v;
        }
    }
});

test('PlatformVideosService timeframe filter defaults to current_month and separates 2m/3m/4m/all totals cleanly', () => {
    const { PlatformVideosService } = require('@workspace/social-media');
    const now = new Date('2026-12-27T10:00:00.000Z');
    const cur = PlatformVideosService.resolveAnalyticsWindow(undefined, now);
    assert.equal(cur.range, 'current_month');
    assert.equal(cur.start?.toISOString(), '2026-12-01T00:00:00.000Z');

    const m2 = PlatformVideosService.resolveAnalyticsWindow('2m', now);
    assert.equal(m2.range, '2m');
    assert.equal(m2.start?.toISOString(), '2026-10-27T00:00:00.000Z');

    const m3 = PlatformVideosService.resolveAnalyticsWindow('3m', now);
    assert.equal(m3.range, '3m');
    assert.equal(m3.start?.toISOString(), '2026-09-27T00:00:00.000Z');

    const m4 = PlatformVideosService.resolveAnalyticsWindow('4m', now);
    assert.equal(m4.range, '4m');
    assert.equal(m4.start?.toISOString(), '2026-08-27T00:00:00.000Z');

    const all = PlatformVideosService.resolveAnalyticsWindow('all', now);
    assert.equal(all.range, 'all');
    assert.equal(all.start, null);
});

test('GET /api/v1/social-media/projects/:id/dashboard forwards range query and returns platformUsage payload', async () => {
    const { setPublishingDb } = await import('../../../packages/domains/social-media/src/publishing/http');

    const now = new Date();
    const oldDate = new Date('2025-05-01T10:00:00.000Z');
    const state: Record<string, any[]> = {
        project: [{ id: 'p_http_1', userId: 'u_http_1', name: 'HTTP Dash', status: 'in_progress', projectType: 'social_media', socialSettings: {} }],
        socialPost: [
            { id: 'sp_new', userId: 'u_http_1', projectId: 'p_http_1', status: 'published', publishedAt: now, calendarPieceId: 'cp_1', metadata: { source: 'content_automation', autoPosted: true } },
            { id: 'sp_old', userId: 'u_http_1', projectId: 'p_http_1', status: 'published', publishedAt: oldDate, calendarPieceId: null, metadata: {} },
        ],
        socialConversation: [],
        videoRenderJob: [
            { id: 'vr_1', userId: 'u_http_1', projectId: 'p_http_1', status: 'FAILED', updatedAt: now },
        ],
        calendarContentPiece: [],
        videoCalendarAutomation: [],
        socialEngagementRule: [],
        lead: [{ id: 'ld_http_1', userId: 'u_http_1', projectId: 'p_http_1', status: 'converted', deletedAt: null, createdAt: now }],
        studioMediaAsset: [],
        mediaIndexEntry: [],
        userVideoAgentAccount: [],
        agentMemory: [],
        trendReport: [],
        sharedContentItem: [],
    };
    const inWin = (val: any, w: any) => {
        if (!w) return true;
        const ms = val ? new Date(val).getTime() : 0;
        if (w.gte && ms < new Date(w.gte).getTime()) return false;
        if (w.lte && ms > new Date(w.lte).getTime()) return false;
        return true;
    };
    const filterRows = (rows: any[], where: any) => rows.filter((r) => {
        for (const [k, cond] of Object.entries(where || {})) {
            if (k === 'calendar' || k === 'NOT') continue;
            if (cond === null) { if (r[k] != null) return false; continue; }
            if (cond && typeof cond === 'object' && !Array.isArray(cond)) {
                if ('in' in (cond as any)) { if (!(cond as any).in.includes(r[k])) return false; continue; }
                if (!inWin(r[k], cond)) return false;
                continue;
            }
            if (r[k] !== cond) return false;
        }
        return true;
    });
    const fakeDb: any = Object.fromEntries(Object.entries(state).map(([k, rows]) => [k, {
        findFirst: async ({ where }: any) => filterRows(rows, where)[0] ?? null,
        findMany: async ({ where }: any) => filterRows(rows, where),
        count: async ({ where }: any) => filterRows(rows, where).length,
    }]));

    const app = express();
    app.use(express.json());
    app.use(
        '/api/v1/social-media/projects',
        (req: any, _res, next) => {
            req.user = { id: 'u_http_1', email: 'h@trimqa.app', role: 'user' };
            next();
        },
        socialProjectRoutes,
    );

    setPublishingDb(fakeDb);
    try {
        await withServer(app, async (base) => {
            const monthRes: any = await (await fetch(`${base}/api/v1/social-media/projects/p_http_1/dashboard?range=current_month`)).json();
            assert.equal(monthRes.success, true);
            assert.equal(monthRes.dashboard.range, 'current_month');
            assert.equal(monthRes.dashboard.metrics.postsPublishedThisMonth, 1);
            assert.equal(monthRes.dashboard.platformUsage.aiProduction.failedRenders, 1);
            assert.equal(monthRes.dashboard.platformUsage.leadsAndInbox.leadsCaptured, 1);

            const allRes: any = await (await fetch(`${base}/api/v1/social-media/projects/p_http_1/dashboard?range=all`)).json();
            assert.equal(allRes.success, true);
            assert.equal(allRes.dashboard.range, 'all');
            assert.equal(allRes.dashboard.metrics.postsPublishedThisMonth, 2);
            assert.equal(allRes.dashboard.metrics.autoPostedCount, 1);
            assert.equal(allRes.dashboard.metrics.manualPostsCount, 1);
        });
    } finally {
        setPublishingDb(null);
    }
});

test('POST /api/v1/social-media/shared-content/bulk-delete deletes only owned items cleanly', async () => {
    const sharedRouter = (await import('./api/v1/social-media/shared-content/shared-content.routes')).default;
    const origShared = (prisma as any).sharedContentItem;
    const deletedBatches: string[][] = [];
    const rows = [
        { id: 'sh_u1_a', userId: 'u_sh_1', projectId: 'p_sh_1', bridgeDir: null, intelligenceId: null },
        { id: 'sh_u1_b', userId: 'u_sh_1', projectId: 'p_sh_1', bridgeDir: null, intelligenceId: null },
        { id: 'sh_other', userId: 'u_sh_2', projectId: 'p_sh_2', bridgeDir: null, intelligenceId: null },
    ];
    (prisma as any).sharedContentItem = {
        findMany: async ({ where }: any) =>
            rows.filter((r) => where.id.in.includes(r.id) && r.userId === where.userId && (!where.projectId || r.projectId === where.projectId)),
        deleteMany: async ({ where }: any) => {
            deletedBatches.push(where.id.in);
            return { count: where.id.in.length };
        },
    };
    const app = express();
    app.use(express.json());
    app.use(
        '/api/v1/social-media/shared-content',
        (req: any, _res, next) => {
            req.user = { id: 'u_sh_1', email: 'sh@trimqa.app', role: 'user' };
            next();
        },
        sharedRouter,
    );
    try {
        await withServer(app, async (base) => {
            const res: any = await (
                await fetch(`${base}/api/v1/social-media/shared-content/bulk-delete`, {
                    method: 'POST',
                    headers: { 'Content-Type': 'application/json' },
                    body: JSON.stringify({ projectId: 'p_sh_1', ids: ['sh_u1_a', 'sh_u1_b', 'sh_other'] }),
                })
            ).json();
            assert.equal(res.success, true);
            assert.equal(res.deletedCount, 2);
            assert.deepEqual(res.deletedIds, ['sh_u1_a', 'sh_u1_b']);
            assert.deepEqual(deletedBatches, [['sh_u1_a', 'sh_u1_b']]);
        });
    } finally {
        (prisma as any).sharedContentItem = origShared;
    }
});

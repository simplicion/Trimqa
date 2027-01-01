import test from 'node:test';
import assert from 'node:assert/strict';
import crypto from 'crypto';
import { prisma } from '@workspace/db';
import { SocialBillingService } from './social-billing.service';

function stubUserDb() {
    const db = prisma as any;
    const saved = { ...db.user };

    const userRecord: any = {
        id: 'user_1',
        email: 'u@example.com',
        name: 'Test Creator Studio',
        subscriptionStatus: 'expired',
        billingMetadata: {},
    };

    db.user = {
        findUnique: async () => userRecord,
        findFirst: async () => userRecord,
        upsert: async ({ data, create }: any) => ({ ...userRecord, ...(data || create) }),
        create: async ({ data }: any) => ({ ...userRecord, ...data }),
        update: async ({ data }: any) => {
            if (data.billingMetadata !== undefined) userRecord.billingMetadata = data.billingMetadata;
            if (data.subscriptionStatus !== undefined) userRecord.subscriptionStatus = data.subscriptionStatus;
            if (data.trialEndDate !== undefined) userRecord.trialEndDate = data.trialEndDate;
            return userRecord;
        },
    };

    return {
        userRecord,
        restore: () => {
            db.user = saved;
        },
    };
}

test('createCheckout calls 180 Core /api/v1/checkout/sessions when credentials exist', async () => {
    const dbStub = stubUserDb();
    const origFetch = globalThis.fetch;
    const origId = process.env['180_CLIENT_ID'];
    const origSecret = process.env['180_CLIENT_SECRET'];

    process.env['180_CLIENT_ID'] = 'test_client_id';
    process.env['180_CLIENT_SECRET'] = 'test_client_secret';

    let capturedUrl = '';
    let capturedBody: any = null;
    globalThis.fetch = (async (url: any, init: any) => {
        capturedUrl = String(url);
        capturedBody = JSON.parse(init.body);
        return new Response(
            JSON.stringify({ sessionId: 'cs_live_12345', status: 'pending' }),
            { status: 200, headers: { 'Content-Type': 'application/json' } }
        );
    }) as any;

    try {
        const res = await SocialBillingService.createCheckout('user_1', 'u@example.com', {
            type: 'monthly',
            returnUrl: '180social://oauth-callback',
        });

        assert.equal(capturedUrl, 'https://api.180core.cloud/api/v1/checkout/sessions');
        assert.equal(capturedBody.client_id, 'test_client_id');
        assert.equal(capturedBody.client_secret, 'test_client_secret');
        assert.equal(capturedBody.mode, 'subscription');
        assert.equal(res.sessionId, 'cs_live_12345');
        assert.equal(res.provider, '180_pay');
        assert.equal(res.checkoutUrl, 'https://pay.vaishora.com/checkout/cs_live_12345');
    } finally {
        globalThis.fetch = origFetch;
        process.env['180_CLIENT_ID'] = origId;
        process.env['180_CLIENT_SECRET'] = origSecret;
        dbStub.restore();
    }
});

test('createCheckout upgrades stale profile.180core.cloud checkoutUrl directly to pay.vaishora.com without custom query params', async () => {
    const dbStub = stubUserDb();
    const origFetch = globalThis.fetch;
    const origId = process.env['180_CLIENT_ID'];
    const origSecret = process.env['180_CLIENT_SECRET'];

    process.env['180_CLIENT_ID'] = 'test_client_id';
    process.env['180_CLIENT_SECRET'] = 'test_client_secret';

    globalThis.fetch = (async () =>
        new Response(
            JSON.stringify({
                success: true,
                sessionId: 'sess_legacy_host_1',
                checkoutUrl: 'https://profile.180core.cloud/checkout/sess_legacy_host_1',
                status: 'pending',
            }),
            { status: 200, headers: { 'Content-Type': 'application/json' } }
        )) as any;

    try {
        const res = await SocialBillingService.createCheckout('user_1', 'u@example.com', {
            type: 'monthly',
            planId: 'starter_500',
            returnUrl: '180social://oauth-callback',
        });
        assert.equal(res.checkoutUrl, 'https://pay.vaishora.com/checkout/sess_legacy_host_1');
    } finally {
        globalThis.fetch = origFetch;
        process.env['180_CLIENT_ID'] = origId;
        process.env['180_CLIENT_SECRET'] = origSecret;
        dbStub.restore();
    }
});

test('handleWebhook verifies X-180-Signature HMAC SHA-256 and rejects invalid signatures', async () => {
    const dbStub = stubUserDb();
    const origWebhookSecret = process.env['180_WEBHOOK_SECRET'];
    const origClientSecret = process.env['180_CLIENT_SECRET'];
    process.env['180_WEBHOOK_SECRET'] = 'synthetic_webhook_signing_key';

    const payloadObj = {
        type: 'payment.succeeded',
        data: {
            amount: 1499,
            metadata: { userId: 'user_1', type: 'monthly' },
        },
    };
    const rawBuf = Buffer.from(JSON.stringify(payloadObj), 'utf8');
    const validSig = crypto
        .createHmac('sha256', 'synthetic_webhook_signing_key')
        .update(rawBuf)
        .digest('hex');

    try {
        await assert.rejects(
            () => SocialBillingService.handleWebhook(rawBuf, { 'x-180-signature': '0'.repeat(64) }),
            (err: any) => err?.statusCode === 401
        );

        const ok = await SocialBillingService.handleWebhook(rawBuf, { 'x-180-signature': validSig });
        assert.equal(ok.received, true);
        assert.equal(ok.status, 'processed');
        assert.equal(dbStub.userRecord.billingMetadata.creatorPass.type, 'monthly');
        assert.equal(dbStub.userRecord.billingMetadata.creatorPass.status, 'ACTIVE');
    } finally {
        process.env['180_WEBHOOK_SECRET'] = origWebhookSecret;
        process.env['180_CLIENT_SECRET'] = origClientSecret;
        dbStub.restore();
    }
});

test('verifyCheckoutSession polls 180 Core and activates pass once settled (including CAPTURED / isPaid)', async () => {
    const dbStub = stubUserDb();
    const origFetch = globalThis.fetch;

    globalThis.fetch = (async () =>
        new Response(
            JSON.stringify({
                success: true,
                status: 'CAPTURED',
                isPaid: true,
                transactionId: 'pay_180_test_1',
                returnUrl: 'workspace180://oauth/callback',
            }),
            { status: 200, headers: { 'Content-Type': 'application/json' } }
        )) as any;

    try {
        const res = await SocialBillingService.verifyCheckoutSession('cs_test_99', 'user_1');
        assert.equal(res.settled, true);
        assert.equal(res.pass.type, 'monthly');
        assert.equal(res.pass.days, 30);

        // Idempotent second call with same sessionId must NOT stack another 30 days
        const prevExpiry = res.pass.expiresAt;
        const res2 = await SocialBillingService.verifyCheckoutSession('cs_test_99', 'user_1');
        assert.equal(res2.settled, true);
        assert.equal(res2.pass.expiresAt, prevExpiry);
    } finally {
        globalThis.fetch = origFetch;
        dbStub.restore();
    }
});

test('getBillingStatus auto-reconciles pending 180 Pay sessions from server', async () => {
    const dbStub = stubUserDb();
    dbStub.userRecord.billingMetadata = {
        pendingCheckoutSessions: [
            {
                sessionId: 'cs_pending_abc',
                userId: 'user_1',
                type: 'monthly',
                days: 30,
                amount: 1499,
                createdAt: new Date().toISOString(),
            },
        ],
    };
    const origFetch = globalThis.fetch;
    globalThis.fetch = (async () =>
        new Response(
            JSON.stringify({ success: true, status: 'CAPTURED', isPaid: true }),
            { status: 200, headers: { 'Content-Type': 'application/json' } }
        )) as any;

    try {
        const st = await SocialBillingService.getBillingStatus('user_1');
        assert.equal(st.canAccess, true);
        assert.equal(st.hasActiveSubscription, true);
        assert.equal(dbStub.userRecord.billingMetadata.pendingCheckoutSessions.length, 0);
    } finally {
        globalThis.fetch = origFetch;
        dbStub.restore();
    }
});

test('createCheckout converts >= 28 days to ₹1,499 Pro monthly plan and creates ₹1 AutoPay 48-hour trial for eligible new users', async () => {
    const dbStub = stubUserDb();
    const origFetch = globalThis.fetch;
    const origNodeEnv = process.env.NODE_ENV;
    const origStrict = process.env.STRICT_BILLING_CHECKOUT;
    const origId = process.env['180_CLIENT_ID'];
    const origSecret = process.env['180_CLIENT_SECRET'];
    process.env.NODE_ENV = 'test';
    delete process.env.STRICT_BILLING_CHECKOUT;
    delete process.env['180_CLIENT_ID'];
    delete process.env['180_CLIENT_SECRET'];

    try {
        // Brand-new eligible user gets 48-hour (2-day) trial for ₹1 with AutoPay recurring amount set per tier
        const co = await SocialBillingService.createCheckout('user_1', 'u@example.com', {
            type: 'recharge',
            days: 30,
        });
        assert.equal(co.type, 'monthly');
        assert.equal(co.trialDays, 2);
        assert.equal(co.setupAmount, 1);
        assert.equal(co.amount, 1);
        assert.equal(co.recurringAmount, 1499);
        assert.equal(co.externalPlanId, 'trimqa_scale_monthly');
        assert.equal(co.planTier, 'SCALE');
        assert.equal(co.currency, 'INR');

        // Mark trial already used -> subsequent checkouts charge full ₹499 / ₹999 / ₹1,499 recurring rate directly
        dbStub.userRecord.billingMetadata = { autopayTrialUsed: true, creatorPass: { status: 'EXPIRED', expiresAt: new Date(Date.now() - 1000).toISOString() } };

        const coStarter = await SocialBillingService.createCheckout('user_1', 'u@example.com', {
            planId: 'starter_500',
        });
        assert.equal(coStarter.planId, 'starter_500');
        assert.equal(coStarter.externalPlanId, 'trimqa_starter_monthly');
        assert.equal(coStarter.planTier, 'STARTER');
        assert.equal(coStarter.amount, 499);

        const coCreator = await SocialBillingService.createCheckout('user_1', 'u@example.com', {
            planId: 'creator_1000',
        });
        assert.equal(coCreator.planId, 'creator_1000');
        assert.equal(coCreator.externalPlanId, 'trimqa_pro_monthly');
        assert.equal(coCreator.planTier, 'PRO');
        assert.equal(coCreator.amount, 999);

        const coPro = await SocialBillingService.createCheckout('user_1', 'u@example.com', {
            planId: 'pro_1500',
        });
        assert.equal(coPro.planId, 'pro_1500');
        assert.equal(coPro.externalPlanId, 'trimqa_scale_monthly');
        assert.equal(coPro.planTier, 'SCALE');
        assert.equal(coPro.amount, 1499);
    } finally {
        globalThis.fetch = origFetch;
        process.env.NODE_ENV = origNodeEnv;
        if (origStrict !== undefined) process.env.STRICT_BILLING_CHECKOUT = origStrict;
        if (origId !== undefined) process.env['180_CLIENT_ID'] = origId;
        if (origSecret !== undefined) process.env['180_CLIENT_SECRET'] = origSecret;
        dbStub.restore();
    }
});

test('getBillingStatus grants access during active 3-day trial and locks cleanly upon expiry', async () => {
    const dbStub = stubUserDb();
    dbStub.userRecord.subscriptionStatus = 'trial';
    dbStub.userRecord.trialEndDate = new Date(Date.now() + 3 * 24 * 60 * 60 * 1000);

    try {
        const active = await SocialBillingService.getBillingStatus('user_1');
        assert.equal(active.canAccess, true);
        assert.equal(active.isTrial, true);
        assert.equal(active.trialDaysRemaining, 3);

        // Once expired, server flips status to expired and blocks access
        dbStub.userRecord.trialEndDate = new Date(Date.now() - 10_000);
        const expired = await SocialBillingService.getBillingStatus('user_1');
        assert.equal(expired.canAccess, false);
        assert.equal(expired.isTrial, false);
        assert.equal(expired.trialDaysRemaining, 0);
        assert.equal(expired.lockReason, 'subscriptionExpired');
        assert.equal(dbStub.userRecord.subscriptionStatus, 'expired');
    } finally {
        dbStub.restore();
    }
});

test('getBillingStatus marks crossed expiry as EXPIRED in DB and locks access cleanly', async () => {
    const dbStub = stubUserDb();
    dbStub.userRecord.subscriptionStatus = 'active';
    dbStub.userRecord.billingMetadata = {
        creatorPass: {
            type: 'recharge',
            days: 3,
            status: 'ACTIVE',
            startsAt: new Date(Date.now() - 5 * 86_400_000).toISOString(),
            expiresAt: new Date(Date.now() - 60_000).toISOString(),
        },
    };

    try {
        const st = await SocialBillingService.getBillingStatus('user_1');
        assert.equal(st.canAccess, false);
        assert.equal(st.lockReason, 'subscriptionExpired');
        assert.equal(dbStub.userRecord.subscriptionStatus, 'expired');
        assert.equal(dbStub.userRecord.billingMetadata.creatorPass.status, 'EXPIRED');
    } finally {
        dbStub.restore();
    }
});

test('handleWebhook is idempotent by sessionId/eventId and enforces ownership in verifyCheckoutSession', async () => {
    const dbStub = stubUserDb();
    const origWebhookSecret = process.env['180_WEBHOOK_SECRET'];
    const origFetch = globalThis.fetch;
    process.env['180_WEBHOOK_SECRET'] = 'wh_idem_secret';

    const eventPayload = {
        type: 'payment.captured',
        data: {
            id: 'cs_wh_idem_1',
            transactionId: 'pay_txn_1499',
            amount: 1499,
            metadata: { userId: 'user_1', type: 'monthly' },
        },
    };
    const rawBuf = Buffer.from(JSON.stringify(eventPayload), 'utf8');
    const sig = crypto.createHmac('sha256', 'wh_idem_secret').update(rawBuf).digest('hex');

    try {
        await SocialBillingService.handleWebhook(rawBuf, { 'x-180-signature': sig });
        const firstExpiry = dbStub.userRecord.billingMetadata.creatorPass.expiresAt;

        // Re-delivering the exact same webhook must NOT double-credit days
        await SocialBillingService.handleWebhook(rawBuf, { 'x-180-signature': sig });
        assert.equal(dbStub.userRecord.billingMetadata.creatorPass.expiresAt, firstExpiry);

        // Cross-user checkout session ownership check rejects mismatched session metadata with 403
        globalThis.fetch = (async () =>
            new Response(
                JSON.stringify({
                    success: true,
                    status: 'CAPTURED',
                    isPaid: true,
                    metadata: { userId: 'different_user_2', userEmail: 'other@example.com', type: 'monthly' },
                }),
                { status: 200, headers: { 'Content-Type': 'application/json' } }
            )) as any;

        await assert.rejects(
            () => SocialBillingService.verifyCheckoutSession('cs_other_user', 'user_1', 'u@example.com'),
            (err: any) => err?.statusCode === 403 && err?.code === 'SESSION_OWNERSHIP_MISMATCH'
        );
    } finally {
        globalThis.fetch = origFetch;
        process.env['180_WEBHOOK_SECRET'] = origWebhookSecret;
        dbStub.restore();
    }
});

test('concurrent webhook + verifyCheckoutSession race never double-credits & order.paid + wrapped status capture cleanly', async () => {
    const dbStub = stubUserDb();
    const origWebhookSecret = process.env['180_WEBHOOK_SECRET'];
    const origFetch = globalThis.fetch;
    process.env['180_WEBHOOK_SECRET'] = 'wh_race_secret';

    const payload = {
        type: 'order.paid',
        data: {
            checkoutSessionId: 'cs_race_1499',
            paymentId: 'pay_race_99',
            amount: 1499,
            metadata: { userId: 'user_1', type: 'monthly', days: 30 },
        },
    };
    const rawBuf = Buffer.from(JSON.stringify(payload), 'utf8');
    const sig = crypto.createHmac('sha256', 'wh_race_secret').update(rawBuf).digest('hex');

    globalThis.fetch = (async () =>
        new Response(
            JSON.stringify({
                success: true,
                session: {
                    id: 'cs_race_1499',
                    payment_status: 'settled',
                    transactionId: 'pay_race_99',
                    amount: 1499,
                    metadata: { userId: 'user_1', type: 'monthly', days: 30 },
                },
            }),
            { status: 200, headers: { 'Content-Type': 'application/json' } }
        )) as any;

    try {
        const [whRes, pollRes] = await Promise.all([
            SocialBillingService.handleWebhook(rawBuf, { 'x-180-signature': sig }),
            SocialBillingService.verifyCheckoutSession('cs_race_1499', 'user_1', 'u@example.com'),
        ]);
        assert.equal(whRes.status, 'processed');
        assert.equal(pollRes.settled, true);

        const pass = dbStub.userRecord.billingMetadata.creatorPass;
        const diffDays = (new Date(pass.expiresAt).getTime() - new Date(pass.startsAt).getTime()) / 86_400_000;
        assert.ok(diffDays >= 29.9 && diffDays <= 30.1, `Expected ~30 days, got ${diffDays}`);
        assert.equal(pass.activatedSessionIds.filter((s: string) => s === 'cs_race_1499').length, 1);
        assert.equal(dbStub.userRecord.billingMetadata.lastPayment.currency, 'INR');
        assert.equal(dbStub.userRecord.billingMetadata.lastPayment.amount, 1499);
        assert.equal(dbStub.userRecord.billingMetadata.lastPayment.status, 'CAPTURED');
    } finally {
        globalThis.fetch = origFetch;
        process.env['180_WEBHOOK_SECRET'] = origWebhookSecret;
        dbStub.restore();
    }
});

function stubMultiProjectBillingEnv(initialProjects: any[] = []) {
    const db = prisma as any;
    const saved = {
        user: db.user,
        project: db.project,
        brandVoiceProfile: db.brandVoiceProfile,
        socialAccount: db.socialAccount,
        trialChannelClaim: db.trialChannelClaim,
        contentCalendar: db.contentCalendar,
        calendarContentPiece: db.calendarContentPiece,
        $transaction: db.$transaction,
    };

    const userRecord: any = {
        id: 'user_multi_1',
        email: 'multi@trimqa.app',
        name: 'Multi Brand Creator',
        subscriptionStatus: 'active',
        trialEndDate: null,
        billingMetadata: {
            creatorPass: {
                type: 'monthly',
                days: 30,
                startsAt: new Date(Date.now() - 86_400_000).toISOString(),
                expiresAt: new Date(Date.now() + 29 * 86_400_000).toISOString(),
                amount: 1499,
                currency: 'INR',
                status: 'ACTIVE',
                activatedSessionIds: ['cs_base_init'],
            },
        },
    };
    const otherTrialUser: any = {
        id: 'user_trial_2',
        email: 'trial2@trimqa.app',
        name: 'Second Trial User',
        subscriptionStatus: 'trial',
        trialEndDate: new Date(Date.now() + 2 * 86_400_000).toISOString(),
        billingMetadata: {},
    };
    const users = new Map<string, any>([
        [userRecord.id, userRecord],
        [otherTrialUser.id, otherTrialUser],
    ]);

    const projects: any[] = initialProjects.map((p, idx) => ({
        projectType: 'social_media',
        status: 'in_progress',
        priority: 'medium',
        deletedAt: null,
        extraAccessExpiresAt: null,
        billingSlotType: idx < 2 ? 'base' : 'extra',
        billingPausedAt: null,
        lastPaidSessionId: null,
        socialAccounts: [],
        socialPosts: [],
        brandVoiceProfile: null,
        contentCalendars: [],
        socialConversations: [],
        createdAt: new Date(1_700_000_000_000 + idx * 1000),
        updatedAt: new Date(1_700_000_000_000 + idx * 1000),
        ...p,
    }));

    const trialClaims: any[] = [];
    const calendars: any[] = [];
    const pieces: any[] = [];

    const matchesProjectWhere = (p: any, where: any = {}) => {
        if (where.id && typeof where.id === 'string' && p.id !== where.id) return false;
        if (where.id?.in && !where.id.in.includes(p.id)) return false;
        if (where.userId && p.userId !== where.userId) return false;
        if (where.projectType && p.projectType !== where.projectType) return false;
        if (where.deletedAt === null && p.deletedAt !== null) return false;
        return true;
    };

    const userDelegate = {
        findUnique: async ({ where }: any) => users.get(where?.id) || null,
        findFirst: async ({ where }: any) => {
            for (const u of users.values()) {
                if (where?.id && u.id === where.id) return u;
                if (where?.email && u.email === where.email) return u;
            }
            return null;
        },
        update: async ({ where, data }: any) => {
            const u = users.get(where?.id);
            if (!u) throw new Error('User not found');
            if (data.billingMetadata !== undefined) u.billingMetadata = data.billingMetadata;
            if (data.subscriptionStatus !== undefined) u.subscriptionStatus = data.subscriptionStatus;
            if (data.trialEndDate !== undefined) u.trialEndDate = data.trialEndDate;
            return u;
        },
    };

    const projectDelegate = {
        count: async ({ where }: any) => projects.filter((p) => matchesProjectWhere(p, where)).length,
        findMany: async ({ where, orderBy }: any = {}) => {
            const rows = projects.filter((p) => matchesProjectWhere(p, where));
            if (Array.isArray(orderBy)) {
                rows.sort((a, b) => new Date(a.createdAt).getTime() - new Date(b.createdAt).getTime());
            }
            return rows.map((p) => ({ ...p }));
        },
        findFirst: async ({ where }: any) => {
            const found = projects.find((p) => matchesProjectWhere(p, where));
            return found ? { ...found } : null;
        },
        findUnique: async ({ where }: any) => {
            const found = projects.find((p) => p.id === where?.id);
            return found ? { ...found } : null;
        },
        create: async ({ data }: any) => {
            const row = {
                id: data.id || `proj_${projects.length + 1}`,
                deletedAt: null,
                extraAccessExpiresAt: null,
                billingSlotType: 'base',
                billingPausedAt: null,
                lastPaidSessionId: null,
                socialAccounts: [],
                socialPosts: [],
                brandVoiceProfile: null,
                contentCalendars: [],
                socialConversations: [],
                createdAt: new Date(1_700_000_000_000 + projects.length * 1000),
                updatedAt: new Date(1_700_000_000_000 + projects.length * 1000),
                ...data,
            };
            projects.push(row);
            return { ...row };
        },
        update: async ({ where, data }: any) => {
            const idx = projects.findIndex((p) => p.id === where?.id);
            if (idx === -1) throw new Error('Project not found');
            projects[idx] = { ...projects[idx], ...data, updatedAt: new Date() };
            return { ...projects[idx] };
        },
        deleteMany: async ({ where }: any) => {
            const before = projects.length;
            const remaining = projects.filter((p) => !matchesProjectWhere(p, where));
            projects.length = 0;
            projects.push(...remaining);
            return { count: before - projects.length };
        },
    };

    const trialClaimDelegate = {
        findUnique: async ({ where }: any) => {
            const k = where?.platform_platformAccountId;
            return trialClaims.find((c) => c.platform === k?.platform && c.platformAccountId === k?.platformAccountId) || null;
        },
        create: async ({ data }: any) => {
            const dup = trialClaims.find(
                (c) => c.platform === data.platform && c.platformAccountId === data.platformAccountId
            );
            if (dup) throw new Error('Unique constraint failed');
            const row = { id: `tc_${trialClaims.length + 1}`, claimedAt: new Date(), ...data };
            trialClaims.push(row);
            return row;
        },
    };

    db.user = userDelegate;
    db.project = projectDelegate;
    db.brandVoiceProfile = {
        create: async ({ data }: any) => ({ id: `bv_${Date.now()}`, ...data }),
    };
    db.socialAccount = {
        findMany: async () => [],
        deleteMany: async () => ({ count: 0 }),
        updateMany: async () => ({ count: 0 }),
    };
    db.trialChannelClaim = trialClaimDelegate;
    db.contentCalendar = {
        findMany: async ({ where }: any) =>
            calendars.filter((c) => (!where?.userId || c.userId === where.userId) && (!where?.projectId || c.projectId === where.projectId)),
    };
    db.calendarContentPiece = {
        findMany: async ({ where }: any) =>
            pieces.filter((p) => (!where?.userId || p.userId === where.userId) && (!where?.calendarId?.in || where.calendarId.in.includes(p.calendarId))),
    };
    db.$transaction = async (fn: any) =>
        fn({
            user: userDelegate,
            project: projectDelegate,
            trialChannelClaim: trialClaimDelegate,
        });

    return {
        userRecord,
        otherTrialUser,
        users,
        projects,
        trialClaims,
        calendars,
        pieces,
        restore: () => {
            db.user = saved.user;
            db.project = saved.project;
            db.brandVoiceProfile = saved.brandVoiceProfile;
            db.socialAccount = saved.socialAccount;
            db.trialChannelClaim = saved.trialChannelClaim;
            db.contentCalendar = saved.contentCalendar;
            db.calendarContentPiece = saved.calendarContentPiece;
            db.$transaction = saved.$transaction;
        },
    };
}

test('5 projects with Base active only: 2 active + 3 paused, selective 1-of-3 pay (₹650), bulk pay (₹1,300), idempotency & Base slot promotion', async () => {
    const env = stubMultiProjectBillingEnv([
        { id: 'p1', userId: 'user_multi_1', name: 'Brand One' },
        { id: 'p2', userId: 'user_multi_1', name: 'Brand Two' },
        { id: 'p3', userId: 'user_multi_1', name: 'Brand Three' },
        { id: 'p4', userId: 'user_multi_1', name: 'Brand Four' },
        { id: 'p5', userId: 'user_multi_1', name: 'Brand Five' },
    ]);

    const origFetch = globalThis.fetch;
    const origId = process.env['180_CLIENT_ID'];
    const origSecret = process.env['180_CLIENT_SECRET'];
    process.env['180_CLIENT_ID'] = 'test_client_id';
    process.env['180_CLIENT_SECRET'] = 'test_client_secret';

    const checkoutSessions = new Map<string, any>();
    let seq = 0;

    globalThis.fetch = (async (url: any, init: any) => {
        const u = String(url);
        if (u.endsWith('/api/v1/checkout/sessions') && init?.method === 'POST') {
            const body = JSON.parse(init.body);
            seq += 1;
            const sid = `cs_extra_${seq}`;
            checkoutSessions.set(sid, {
                id: sid,
                amount: body.amount,
                status: 'pending',
                metadata: body.metadata,
            });
            return new Response(JSON.stringify({ sessionId: sid, status: 'pending' }), {
                status: 200,
                headers: { 'Content-Type': 'application/json' },
            });
        }
        const m = u.match(/\/api\/v1\/checkout\/sessions\/([^/]+)\/status$/);
        if (m) {
            const s = checkoutSessions.get(decodeURIComponent(m[1]));
            return new Response(JSON.stringify({ session: s }), {
                status: s ? 200 : 404,
                headers: { 'Content-Type': 'application/json' },
            });
        }
        throw new Error(`Unexpected fetch: ${u}`);
    }) as any;

    try {
        // 1) Initial state: first 2 Base projects active, projects 3..5 paused (3 * 650 = 1950)
        const st1 = await SocialBillingService.getBillingStatus('user_multi_1', 'multi@trimqa.app');
        assert.equal(st1.canAccess, true);
        assert.equal(st1.baseIncludedProjects, 2);
        assert.equal(st1.extraProjectPriceInr, 650);
        assert.equal(st1.pausedExtraProjectsCount, 3);
        assert.equal(st1.totalReactivateAllInr, 1950);
        assert.deepEqual(
            st1.projectsBilling.map((p) => [p.projectId, p.slotKind, p.status]),
            [
                ['p1', 'base', 'active'],
                ['p2', 'base', 'active'],
                ['p3', 'extra', 'paused'],
                ['p4', 'extra', 'paused'],
                ['p5', 'extra', 'paused'],
            ]
        );

        // 2) Cannot charge for a Base slot project
        await assert.rejects(
            () =>
                SocialBillingService.createCheckout('user_multi_1', 'multi@trimqa.app', {
                    checkoutKind: 'extra_projects',
                    projectIds: ['p1'],
                }),
            (err: any) => err?.code === 'CANNOT_CHARGE_BASE_SLOT_PROJECT' && err?.statusCode === 400
        );

        // 3) Selective payment for ONLY p4 -> ₹650, p3 and p5 remain paused
        const coSelect1 = await SocialBillingService.createCheckout('user_multi_1', 'multi@trimqa.app', {
            checkoutKind: 'extra_projects',
            projectIds: ['p4', 'p4'], // duplicates collapsed server-side
        });
        assert.equal(coSelect1.amount, 650);
        assert.deepEqual(coSelect1.projectIds, ['p4']);

        checkoutSessions.get(coSelect1.sessionId!).status = 'paid';
        checkoutSessions.get(coSelect1.sessionId!).transactionId = 'tx_p4_1';

        // Simultaneous verify + getBillingStatus auto-recovery idempotency check
        const [v1, stAfterP4] = await Promise.all([
            SocialBillingService.verifyCheckoutSession(coSelect1.sessionId!, 'user_multi_1', 'multi@trimqa.app'),
            SocialBillingService.getBillingStatus('user_multi_1', 'multi@trimqa.app'),
        ]);
        assert.equal(v1.settled, true);
        assert.equal(stAfterP4.activeExtraProjectsCount, 1);
        assert.equal(stAfterP4.pausedExtraProjectsCount, 2);
        assert.equal(stAfterP4.totalReactivateAllInr, 1300);
        assert.equal(stAfterP4.projectsBilling.find((p) => p.projectId === 'p4')?.isActive, true);
        assert.equal(stAfterP4.projectsBilling.find((p) => p.projectId === 'p3')?.isPaused, true);
        assert.equal(stAfterP4.projectsBilling.find((p) => p.projectId === 'p5')?.isPaused, true);

        // Ensure double-verify did NOT extend p4 beyond 30 days
        const p4Row = env.projects.find((p) => p.id === 'p4');
        const p4Days = (new Date(p4Row.extraAccessExpiresAt).getTime() - Date.now()) / 86_400_000;
        assert.ok(p4Days >= 29.5 && p4Days <= 30.2, `Expected ~30 days for p4, got ${p4Days}`);

        // 4) Paused project guard blocks mutations/publishing on p3 while allowing p4 and Delete on p3
        const { assertProjectActiveForBilling, ProjectPausedBillingError, SocialProjectService } = await import('@workspace/social-media');
        await assert.rejects(
            () => assertProjectActiveForBilling(prisma, 'user_multi_1', 'p3'),
            (err: any) => err instanceof ProjectPausedBillingError && err.code === 'PROJECT_PAUSED_BILLING' && err.statusCode === 402
        );
        await assertProjectActiveForBilling(prisma, 'user_multi_1', 'p4');

        // 5) Pay remaining 2 paused projects (p3 + p5 = ₹1,300)
        const coAll2 = await SocialBillingService.createCheckout('user_multi_1', 'multi@trimqa.app', {
            checkoutKind: 'extra_projects',
            projectIds: ['p3', 'p5'],
        });
        assert.equal(coAll2.amount, 1300);
        checkoutSessions.get(coAll2.sessionId!).status = 'paid';
        await SocialBillingService.verifyCheckoutSession(coAll2.sessionId!, 'user_multi_1', 'multi@trimqa.app');

        const stAllActive = await SocialBillingService.getBillingStatus('user_multi_1', 'multi@trimqa.app');
        assert.equal(stAllActive.pausedExtraProjectsCount, 0);
        assert.equal(stAllActive.activeExtraProjectsCount, 3);
        assert.equal(stAllActive.totalReactivateAllInr, 0);

        // 6) Pay-to-create (new_extra_slot) + crash-safe unclaimed slot consumption on concurrent createProject
        await assert.rejects(
            () => SocialProjectService.createProject({ name: 'Brand Six Blocked', niche: 'Tech', tone: 'Crisp', targetAudience: 'Devs', positioning: 'AI' }, 'user_multi_1'),
            (err: any) => err?.code === 'PROJECT_LIMIT_REACHED'
        );

        const coSlot = await SocialBillingService.createCheckout('user_multi_1', 'multi@trimqa.app', {
            checkoutKind: 'new_extra_slot',
            slotCount: 1,
        });
        assert.equal(coSlot.amount, 650);
        checkoutSessions.get(coSlot.sessionId!).status = 'paid';
        await SocialBillingService.verifyCheckoutSession(coSlot.sessionId!, 'user_multi_1', 'multi@trimqa.app');

        const stWithSlot = await SocialBillingService.getBillingStatus('user_multi_1', 'multi@trimqa.app');
        assert.equal(stWithSlot.unclaimedExtraSlotsCount, 1);

        // Concurrent create with 1 unclaimed slot -> exactly 1 succeeds and 1 fails with PROJECT_LIMIT_REACHED
        const results = await Promise.allSettled([
            SocialProjectService.createProject({ name: 'Brand Six A', niche: 'Tech', tone: 'Crisp', targetAudience: 'Devs', positioning: 'AI' }, 'user_multi_1'),
            SocialProjectService.createProject({ name: 'Brand Six B', niche: 'Tech', tone: 'Crisp', targetAudience: 'Devs', positioning: 'AI' }, 'user_multi_1'),
        ]);
        const fulfilled = results.filter((r) => r.status === 'fulfilled');
        const rejected = results.filter((r) => r.status === 'rejected') as PromiseRejectedResult[];
        assert.equal(fulfilled.length, 1);
        assert.equal(rejected.length, 1);
        assert.equal((rejected[0].reason as any)?.code, 'PROJECT_LIMIT_REACHED');

        const stSlotConsumed = await SocialBillingService.getBillingStatus('user_multi_1', 'multi@trimqa.app');
        assert.equal(stSlotConsumed.unclaimedExtraSlotsCount, 0);

        // 7) Deleting Base Project p1 automatically promotes p3 into Base slot #2
        await SocialProjectService.deleteProject('p1', 'user_multi_1');
        const stPromoted = await SocialBillingService.getBillingStatus('user_multi_1', 'multi@trimqa.app');
        assert.equal(stPromoted.projectsBilling[0].projectId, 'p2');
        assert.equal(stPromoted.projectsBilling[0].slotKind, 'base');
        assert.equal(stPromoted.projectsBilling[1].projectId, 'p3');
        assert.equal(stPromoted.projectsBilling[1].slotKind, 'base');
    } finally {
        globalThis.fetch = origFetch;
        process.env['180_CLIENT_ID'] = origId;
        process.env['180_CLIENT_SECRET'] = origSecret;
        env.restore();
    }
});

test('Integrity safeguards: Trial channel reuse blocked across accounts, paid accounts allowed, & Master Calendar aggregates collisions', async () => {
    const env = stubMultiProjectBillingEnv([
        { id: 'p_master', userId: 'user_multi_1', name: 'Master Brand' },
    ]);
    try {
        const {
            assertAndRecordTrialChannelClaim,
            TrialChannelAlreadyUsedError,
            ContentCalendarService,
        } = await import('@workspace/social-media');

        // Give user_multi_1 an active 3-day trial first to test trial claim, and keep user_trial_2 on trial
        env.userRecord.trialEndDate = new Date(Date.now() + 2 * 86_400_000).toISOString();
        const savedPass = env.userRecord.billingMetadata.creatorPass;
        env.userRecord.billingMetadata.creatorPass = null;

        // First trial user connects Instagram channel ig_999 -> allowed and recorded
        await assertAndRecordTrialChannelClaim(prisma, 'user_multi_1', 'instagram', 'ig_999');

        // Second free-trial user tries to connect same ig_999 -> BLOCKED
        await assert.rejects(
            () => assertAndRecordTrialChannelClaim(prisma, 'user_trial_2', 'instagram', 'ig_999'),
            (err: any) => err instanceof TrialChannelAlreadyUsedError && err.code === 'TRIAL_CHANNEL_ALREADY_USED'
        );

        // Once second user pays for Base Plan, connecting ig_999 is allowed
        env.otherTrialUser.billingMetadata = {
            creatorPass: {
                type: 'monthly',
                days: 30,
                startsAt: new Date().toISOString(),
                expiresAt: new Date(Date.now() + 30 * 86_400_000).toISOString(),
            },
        };
        await assertAndRecordTrialChannelClaim(prisma, 'user_trial_2', 'instagram', 'ig_999');
        env.userRecord.billingMetadata.creatorPass = savedPass;

        // Master Calendar aggregation + collision detection
        env.calendars.push(
            { id: 'cal_main', userId: 'user_multi_1', projectId: 'p_master', name: 'Q1 Growth', status: 'active', totalPieces: 1, metadata: {} },
            { id: 'cal_trend', userId: 'user_multi_1', projectId: 'p_master', name: 'Trend Lab', status: 'active', totalPieces: 1, metadata: { kind: 'trend_lab' } }
        );
        env.pieces.push(
            { id: 'pc1', calendarId: 'cal_main', userId: 'user_multi_1', dateScheduled: new Date('2026-12-30T10:00:00Z'), platform: 'instagram', contentType: 'Reel', headline: 'Main Reel' },
            { id: 'pc2', calendarId: 'cal_trend', userId: 'user_multi_1', dateScheduled: new Date('2026-12-30T14:00:00Z'), platform: 'instagram', contentType: 'Reel', headline: 'Trend Reel' }
        );
        const master = await ContentCalendarService.getMasterCalendar('p_master', 'user_multi_1');
        assert.equal(master.primaryCalendar.id, 'cal_main');
        assert.equal(master.campaigns.length, 2);
        assert.equal(master.pieces.length, 2);
        assert.equal(master.pieces[0].slotCollision, true);
        assert.equal(master.pieces[1].slotCollision, true);
    } finally {
        env.restore();
    }
});

test('Base expiry locks paid Extra Project; Base renewal resumes Extra Project without double charge + real guards & webhook replay', async () => {
    const futureExtraExp = new Date(Date.now() + 25 * 86_400_000);
    const env = stubMultiProjectBillingEnv([
        { id: 'p1', userId: 'user_multi_1', name: 'Base One' },
        { id: 'p2', userId: 'user_multi_1', name: 'Base Two' },
        { id: 'p3', userId: 'user_multi_1', name: 'Extra Paid', extraAccessExpiresAt: futureExtraExp },
        { id: 'p4', userId: 'user_multi_1', name: 'Extra Unpaid', extraAccessExpiresAt: null },
    ]);

    const origPost = (prisma as any).socialPost;
    const origVariant = (prisma as any).socialPostVariant;
    const origWebhookSecret = process.env['180_WEBHOOK_SECRET'];
    const origFetch = globalThis.fetch;
    const origClientId = process.env['180_CLIENT_ID'];
    const origClientSecret = process.env['180_CLIENT_SECRET'];
    process.env['180_WEBHOOK_SECRET'] = 'wh_extra_secret';
    process.env['180_CLIENT_ID'] = 'test_client_id';
    process.env['180_CLIENT_SECRET'] = 'test_client_secret';

    try {
        // 1) Expire Base Plan while p3 still has 25d remaining on extraAccessExpiresAt
        env.userRecord.billingMetadata.creatorPass = {
            type: 'monthly',
            days: 30,
            startsAt: new Date(Date.now() - 35 * 86_400_000).toISOString(),
            expiresAt: new Date(Date.now() - 5 * 86_400_000).toISOString(),
            status: 'ACTIVE',
            activatedSessionIds: [],
        };

        const stExpiredBase = await SocialBillingService.getBillingStatus('user_multi_1', 'multi@trimqa.app');
        assert.equal(stExpiredBase.canAccess, false);
        assert.equal(stExpiredBase.projectsBilling.every((p) => p.isPaused && p.pauseReason === 'BASE_PLAN_EXPIRED'), true);

        // 2) Renew Base Plan -> p1, p2 AND p3 immediately become active WITHOUT paying ₹650 again; p4 remains paused
        await SocialBillingService.activatePass('user_multi_1', {
            type: 'monthly',
            days: 30,
            sessionId: 'cs_base_renew_1',
            userEmail: 'multi@trimqa.app',
        });
        const stRenewed = await SocialBillingService.getBillingStatus('user_multi_1', 'multi@trimqa.app');
        assert.equal(stRenewed.canAccess, true);
        assert.equal(stRenewed.projectsBilling.find((p) => p.projectId === 'p3')?.isActive, true);
        assert.equal(stRenewed.projectsBilling.find((p) => p.projectId === 'p4')?.isPaused, true);
        assert.equal(stRenewed.projectsBilling.find((p) => p.projectId === 'p4')?.pauseReason, 'EXTRA_PROJECT_UNPAID');

        // 3) Real callers (PublishDispatcher, AutopilotCalendarService, EngagementDispatcher, SocialPostService, HTTP middleware) block p4
        const {
            PublishDispatcher,
            AutopilotCalendarService,
            EngagementDispatcher,
            SocialPostService,
        } = await import('@workspace/social-media');

        (prisma as any).socialPost = {
            findFirst: async ({ where }: any) =>
                where.id === 'post_p4'
                    ? { id: 'post_p4', userId: 'user_multi_1', projectId: 'p4', status: 'scheduled', content: 'hi', versionNumber: 1 }
                    : null,
            update: async () => ({}),
            updateMany: async () => ({ count: 1 }),
        };
        (prisma as any).socialPostVariant = { findMany: async () => [] };

        await assert.rejects(
            () => PublishDispatcher.publishPost('post_p4', { userId: 'user_multi_1', trigger: 'manual' }),
            (err: any) => err?.code === 'PROJECT_PAUSED_BILLING' && err?.httpStatus === 402
        );

        await assert.rejects(
            () => SocialPostService.createPost({ content: 'Blocked post', projectId: 'p4' }, 'user_multi_1'),
            (err: any) => err?.code === 'PROJECT_PAUSED_BILLING'
        );

        const autoSvc = new AutopilotCalendarService({
            db: prisma as any,
            createLLM: async () => ({} as any),
            loadBrand: async () => ({ profile: {} }),
            search: null,
            schedule: () => {},
            now: () => new Date(),
            log: () => {},
        });
        await assert.rejects(
            () => autoSvc.start({ userId: 'user_multi_1', projectId: 'p4', body: { days: 7 } }),
            (err: any) => err?.code === 'PROJECT_PAUSED_BILLING'
        );

        (prisma as any).socialAccount.findFirst = async () => ({
            id: 'acc_p4',
            userId: 'user_multi_1',
            projectId: 'p4',
            platform: 'instagram',
        });
        const engRes = await EngagementDispatcher.executeEngagement(
            { id: 'rule_1', name: 'DM', projectId: 'p4', userId: 'user_multi_1' },
            {
                userId: 'user_multi_1',
                socialAccountId: 'acc_p4',
                platform: 'instagram',
                senderId: 'sender_1',
                senderHandle: 'fan1',
                text: 'link',
                commentId: 'c1',
                timestamp: new Date(),
            } as any
        );
        assert.equal(engRes.skippedReason, 'project_paused_billing');

        // HTTP middleware test: POST /posts with projectId=p4 -> 402, while DELETE /projects/p4 passes guard
        const express = (await import('express')).default;
        const { requireActiveProjectBilling } = await import('../../../../middleware/project-billing-guard');
        const app = express();
        app.use(express.json());
        app.use((req: any, _res, next) => {
            req.user = { id: 'user_multi_1', email: 'multi@trimqa.app' };
            next();
        });
        app.post('/api/v1/social-media/posts', requireActiveProjectBilling, (_req, res) => res.json({ ok: true }));
        app.delete('/api/v1/social-media/projects/:id', requireActiveProjectBilling, (_req, res) => res.json({ ok: true }));

        const server = await new Promise<any>((resolve) => {
            const s = app.listen(0, () => resolve(s));
        });
        try {
            const addr = server.address();
            const base = `http://127.0.0.1:${addr.port}`;
            const rPaused = await fetch(`${base}/api/v1/social-media/posts`, {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({ projectId: 'p4', content: 'test' }),
            });
            assert.equal(rPaused.status, 402);
            const jPaused: any = await rPaused.json();
            assert.equal(jPaused.code, 'PROJECT_PAUSED_BILLING');

            const rDel = await fetch(`${base}/api/v1/social-media/projects/p4`, { method: 'DELETE' });
            assert.equal(rDel.status, 200);
        } finally {
            await new Promise<void>((resolve) => server.close(() => resolve()));
        }

        // 4) Price tampering ignored + signed webhook replay on extra_projects (p4)
        globalThis.fetch = (async (_u: any, init: any) => {
            const sent = JSON.parse(init.body);
            assert.equal(sent.amount, 650);
            return new Response(JSON.stringify({ sessionId: 'cs_wh_p4', status: 'pending' }), {
                status: 200,
                headers: { 'Content-Type': 'application/json' },
            });
        }) as any;

        const co = await SocialBillingService.createCheckout('user_multi_1', 'multi@trimqa.app', {
            checkoutKind: 'extra_projects',
            projectIds: ['p4'],
            amount: 1, // tampered field ignored
        } as any);
        assert.equal(co.amount, 650);

        const whBody = Buffer.from(
            JSON.stringify({
                type: 'payment.succeeded',
                data: {
                    sessionId: 'cs_wh_p4',
                    paymentId: 'pay_wh_p4',
                    amount: 650,
                    metadata: {
                        userId: 'user_multi_1',
                        userEmail: 'multi@trimqa.app',
                        checkoutKind: 'extra_projects',
                        projectIds: ['p4'],
                    },
                },
            }),
            'utf8'
        );
        const sig = crypto.createHmac('sha256', 'wh_extra_secret').update(whBody).digest('hex');

        // Replay twice -> activates p4 once without extending 60 days
        await SocialBillingService.handleWebhook(whBody, { 'x-180-signature': sig });
        await SocialBillingService.handleWebhook(whBody, { 'x-180-signature': sig });

        const p4Updated = env.projects.find((p) => p.id === 'p4');
        assert.ok(p4Updated.extraAccessExpiresAt);
        const daysGranted = (new Date(p4Updated.extraAccessExpiresAt).getTime() - Date.now()) / 86_400_000;
        assert.ok(daysGranted >= 29.5 && daysGranted <= 30.2, `Expected 30d after replay, got ${daysGranted}`);
        assert.equal(p4Updated.billingPausedAt, null);
    } finally {
        (prisma as any).socialPost = origPost;
        (prisma as any).socialPostVariant = origVariant;
        globalThis.fetch = origFetch;
        process.env['180_WEBHOOK_SECRET'] = origWebhookSecret;
        process.env['180_CLIENT_ID'] = origClientId;
        process.env['180_CLIENT_SECRET'] = origClientSecret;
        env.restore();
    }
});

test('markWelcomeTourSeen persists claim and completion once per user in getBillingStatus and HTTP /welcome-seen', async () => {
    const env = stubMultiProjectBillingEnv([{ id: 'p1', userId: 'user_trial_2', name: 'LaunchBrand' }]);

    try {
        const before = await SocialBillingService.getBillingStatus('user_trial_2', 'trial2@trimqa.app');
        assert.equal(before.isTrial, true);
        assert.equal(before.welcomeTourSeen, false);

        // Claiming records claimedAt without locking completion if app closes before tour ends
        const claimed = await SocialBillingService.markWelcomeTourSeen('user_trial_2', 'claimed', 'trial2@trimqa.app');
        assert.equal(claimed.welcomeTourSeen, false);
        assert.ok(claimed.welcomeTourClaimedAt);

        const afterClaim = await SocialBillingService.getBillingStatus('user_trial_2', 'trial2@trimqa.app');
        assert.equal(afterClaim.welcomeTourSeen, false);

        // HTTP route marks completed permanently
        const jwt = (await import('jsonwebtoken')).default;
        const devToken = jwt.sign(
            { id: 'user_trial_2', email: 'trial2@trimqa.app' },
            process.env.JWT_SECRET || '180_social_studio_jwt_secret_dev'
        );
        const express = (await import('express')).default;
        const billingRoutes = (await import('./social-billing.routes')).default;
        const app = express();
        app.use(express.json());
        app.use('/api/v1/social-media/billing', billingRoutes);

        const server = await new Promise<any>((resolve) => {
            const s = app.listen(0, () => resolve(s));
        });
        try {
            const port = server.address().port;
            const res = await fetch(`http://127.0.0.1:${port}/api/v1/social-media/billing/welcome-seen`, {
                method: 'POST',
                headers: {
                    'Content-Type': 'application/json',
                    Authorization: `Bearer ${devToken}`,
                },
                body: JSON.stringify({ action: 'completed' }),
            });
            assert.equal(res.status, 200);
            const json: any = await res.json();
            assert.equal(json.welcomeTourSeen, true);

            const afterDone = await SocialBillingService.getBillingStatus('user_trial_2', 'trial2@trimqa.app');
            assert.equal(afterDone.welcomeTourSeen, true);
        } finally {
            await new Promise<void>((resolve) => server.close(() => resolve()));
        }
    } finally {
        env.restore();
    }
});

test('Deleting paid 3rd project (or Base project while 3rd holds paid slot) preserves unexpired slot in unclaimedExtraSlots for free recreation', async () => {
    const fixedExpiry = new Date(Date.now() + 18 * 86_400_000);
    const env = stubMultiProjectBillingEnv([
        { id: 'p1', userId: 'user_multi_1', name: 'Base One' },
        { id: 'p2', userId: 'user_multi_1', name: 'Base Two' },
        {
            id: 'p3',
            userId: 'user_multi_1',
            name: 'Paid Third',
            billingSlotType: 'extra',
            extraAccessExpiresAt: fixedExpiry,
            lastPaidSessionId: 'sess_slot_3',
        },
    ]);

    try {
        const { SocialProjectService } = await import('@workspace/social-media');
        const { destroyProjectCompletely } = await import('../projects/project-destruction.service');

        // 1) Before deletion: 0 unclaimed slots; creating a 4th project is blocked.
        const stBefore = await SocialBillingService.getBillingStatus('user_multi_1', 'multi@trimqa.app');
        assert.equal(stBefore.unclaimedExtraSlotsCount, 0);
        await assert.rejects(
            () => SocialProjectService.createProject(
                { name: 'Fourth Blocked', niche: 'Tech', tone: 'Crisp', targetAudience: 'Devs', positioning: 'AI' },
                'user_multi_1',
            ),
            (err: any) => err?.code === 'PROJECT_LIMIT_REACHED',
        );

        // 2) Permanently delete Project #3 (what DELETE /projects/:id runs) -> restores paid slot with exact original expiry.
        const destroyed = await destroyProjectCompletely({ projectId: 'p3', userId: 'user_multi_1' });
        assert.equal(destroyed.deleted, true);
        assert.equal(destroyed.restoredExtraSlot, true);
        assert.equal(destroyed.restoredSlotExpiresAt, fixedExpiry.toISOString());

        const stAfterDelete = await SocialBillingService.getBillingStatus('user_multi_1', 'multi@trimqa.app');
        assert.equal(stAfterDelete.unclaimedExtraSlotsCount, 1);
        assert.equal(stAfterDelete.unclaimedExtraSlots[0].expiresAt, fixedExpiry.toISOString());

        // 3) Recreate Project #3 WITHOUT paying again -> succeeds and retains original expiry!
        const recreated = await SocialProjectService.createProject(
            { name: 'Third Recreated', niche: 'Tech', tone: 'Crisp', targetAudience: 'Devs', positioning: 'AI' },
            'user_multi_1',
        );
        assert.equal(recreated.name, 'Third Recreated');
        assert.equal(recreated.billingStatus.slotKind, 'extra');
        assert.equal(recreated.billingStatus.isActive, true);
        assert.equal(recreated.billingStatus.extraAccessExpiresAt, fixedExpiry.toISOString());

        const stAfterRecreate = await SocialBillingService.getBillingStatus('user_multi_1', 'multi@trimqa.app');
        assert.equal(stAfterRecreate.unclaimedExtraSlotsCount, 0);

        // 4) Deleting Base Project #1 promotes Third Recreated into Base slot #2 AND returns its unused paid slot to unclaimedExtraSlots!
        const deletedBase = await destroyProjectCompletely({ projectId: 'p1', userId: 'user_multi_1' });
        assert.equal(deletedBase.restoredExtraSlot, true);
        assert.equal(deletedBase.restoredSlotExpiresAt, fixedExpiry.toISOString());

        const stAfterBaseDelete = await SocialBillingService.getBillingStatus('user_multi_1', 'multi@trimqa.app');
        assert.equal(stAfterBaseDelete.unclaimedExtraSlotsCount, 1);
        assert.equal(stAfterBaseDelete.projectsBilling.length, 2);
        assert.equal(stAfterBaseDelete.projectsBilling[1].slotKind, 'base');

        // 5) Creating another 3rd project consumes that released slot without charging again!
        const rebuiltThird = await SocialProjectService.createProject(
            { name: 'New Third After Base Delete', niche: 'Tech', tone: 'Crisp', targetAudience: 'Devs', positioning: 'AI' },
            'user_multi_1',
        );
        assert.equal(rebuiltThird.billingStatus.slotKind, 'extra');
        assert.equal(rebuiltThird.billingStatus.isActive, true);
        assert.equal(rebuiltThird.billingStatus.extraAccessExpiresAt, fixedExpiry.toISOString());

        // 6) Expired or unpaid extra projects MUST NOT mint a free slot upon deletion
        const pastExpiry = new Date(Date.now() - 2 * 86_400_000);
        env.projects.push({
            id: 'p_expired_extra',
            userId: 'user_multi_1',
            projectType: 'social_media',
            name: 'Expired Extra',
            deletedAt: null,
            createdAt: new Date(),
            extraAccessExpiresAt: pastExpiry,
            billingSlotType: 'extra',
            lastPaidSessionId: 'sess_expired',
        });
        const deletedExpired = await destroyProjectCompletely({ projectId: 'p_expired_extra', userId: 'user_multi_1' });
        assert.equal(deletedExpired.deleted, true);
        assert.equal(deletedExpired.restoredExtraSlot, false);
        assert.equal(deletedExpired.restoredSlotExpiresAt, null);
        const stFinal = await SocialBillingService.getBillingStatus('user_multi_1', 'multi@trimqa.app');
        assert.equal(stFinal.unclaimedExtraSlotsCount, 0);
    } finally {
        env.restore();
    }
});

test('3-Day Trial returns exact remainingLabel, serverNow, trialSecondsRemaining and expires cleanly server-side', async () => {
    const env = stubMultiProjectBillingEnv([]);
    try {
        env.userRecord.billingMetadata = {};
        // 1) 18h 30m remaining -> exact remainingLabel matches notification (<24h)
        env.userRecord.trialEndDate = new Date(Date.now() + (18 * 60 + 30) * 60 * 1000).toISOString();
        const stShort = await SocialBillingService.getBillingStatus('user_multi_1', 'multi@trimqa.app');
        assert.equal(stShort.canAccess, true);
        assert.equal(stShort.isTrial, true);
        assert.ok(typeof stShort.serverNow === 'string' && stShort.serverNow.length > 0);
        assert.ok((stShort.trialSecondsRemaining ?? 0) > 18 * 3600);
        assert.ok(
            typeof stShort.remainingLabel === 'string' && stShort.remainingLabel.startsWith('18h '),
            `Expected exact hour/min remainingLabel, got: ${stShort.remainingLabel}`
        );

        // 2) Expired trial -> strictly locked with 0 seconds and subscriptionExpired
        env.userRecord.trialEndDate = new Date(Date.now() - 5000).toISOString();
        const stExpired = await SocialBillingService.getBillingStatus('user_multi_1', 'multi@trimqa.app');
        assert.equal(stExpired.canAccess, false);
        assert.equal(stExpired.isTrial, false);
        assert.equal(stExpired.trialDaysRemaining, 0);
        assert.equal(stExpired.trialSecondsRemaining, 0);
        assert.equal(stExpired.remainingLabel, '0s left');
        assert.equal(stExpired.lockReason, 'subscriptionExpired');
    } finally {
        env.restore();
    }
});

test('180 Pay AutoPay lifecycle: ₹1 trial session + timestamped X-180-Signature webhooks + pause/resume/renewal', async () => {
    const dbStub = stubUserDb();
    const origFetch = globalThis.fetch;
    const origClientId = process.env['180_CLIENT_ID'];
    const origClientSecret = process.env['180_CLIENT_SECRET'];
    const origWebhookSecret = process.env['180_WEBHOOK_SECRET'];
    process.env['180_CLIENT_ID'] = 'cid_autopay';
    process.env['180_CLIENT_SECRET'] = 'csec_autopay_secret';
    delete process.env['180_WEBHOOK_SECRET'];

    const capturedRequests: Array<{ url: string; body: any }> = [];
    globalThis.fetch = (async (url: any, init: any) => {
        const parsedBody = init?.body ? JSON.parse(String(init.body)) : null;
        capturedRequests.push({ url: String(url), body: parsedBody });
        if (String(url).endsWith('/api/v1/checkout/sessions')) {
            return {
                ok: true,
                status: 200,
                json: async () => ({ success: true, sessionId: 'sess_autopay_1', checkoutUrl: 'https://pay.vaishora.com/checkout/sess_autopay_1' }),
            } as any;
        }
        return { ok: true, status: 200, json: async () => ({ success: true }) } as any;
    }) as any;

    try {
        // 1) createCheckout sends exact 180 Pay AutoPay spec
        const co = await SocialBillingService.createCheckout('user_1', 'u@example.com', {
            planId: 'creator_1000',
            returnUrl: 'workspace180://oauth/callback',
        });
        assert.equal(co.amount, 1);
        assert.equal(co.recurringAmount, 999);
        assert.equal(co.trialDays, 2);
        assert.equal(co.setupAmount, 1);
        assert.equal(capturedRequests[0].body.mode, 'subscription');
        assert.equal(capturedRequests[0].body.planId, 'trimqa_pro_monthly');
        assert.equal(capturedRequests[0].body.billingInterval, 'MONTHLY');
        assert.equal(capturedRequests[0].body.trialDays, 2);
        assert.equal(capturedRequests[0].body.setupAmount, 1);
        assert.equal(capturedRequests[0].body.recurringAmount, 999);

        const signTimestamped = (bodyStr: string, ts: string) =>
            crypto.createHmac('sha256', 'csec_autopay_secret').update(`${ts}.${bodyStr}`).digest('hex');

        // 2) Webhook subscription.activated (TRIALING, ₹1) via timestamped X-180-Signature
        const nextBill = new Date(Date.now() + 48 * 60 * 60 * 1000).toISOString();
        const actBody = JSON.stringify({
            type: 'subscription.activated',
            data: {
                sessionId: 'sess_autopay_1',
                subscriptionId: 'sub_180_abc',
                razorpaySubscriptionId: 'sub_RP123456',
                status: 'TRIALING',
                amount: 1,
                nextBillingDate: nextBill,
                metadata: { userId: 'user_1', planId: 'creator_1000', trialDays: 2, setupAmount: 1, recurringAmount: 999 },
            },
        });
        await SocialBillingService.handleWebhook(Buffer.from(actBody), {
            'x-180-timestamp': '1735689600',
            'x-180-signature': signTimestamped(actBody, '1735689600'),
        });

        let st = await SocialBillingService.getBillingStatus('user_1', 'u@example.com');
        assert.equal(st.canAccess, true);
        assert.equal(st.isTrial, true);
        assert.equal(st.subscriptionStatus, 'TRIALING');
        assert.equal(st.autoPayEnabled, true);
        assert.equal(st.nextBillingAmountInr, 999);
        assert.equal(st.remoteSubscriptionId, 'sub_180_abc');
        assert.equal(st.razorpaySubscriptionId, 'sub_RP123456');

        // 3) Anti-tamper: ₹1 non-trial one-time spoof without TRIALING flag MUST still reject (403)
        const spoofBody = JSON.stringify({
            type: 'payment.captured',
            data: {
                sessionId: 'sess_spoof_1',
                amount: 1,
                metadata: { userId: 'user_1', planId: 'pro_1500' },
            },
        });
        await assert.rejects(
            () => SocialBillingService.handleWebhook(Buffer.from(spoofBody), {
                'x-180-signature': `t=1735689601,v1=${signTimestamped(spoofBody, '1735689601')}`,
            }),
            (err: any) => err?.statusCode === 403
        );

        // 4) Pause & Resume AutoPay
        await SocialBillingService.pauseSubscription('user_1', 'u@example.com');
        st = await SocialBillingService.getBillingStatus('user_1', 'u@example.com');
        assert.equal(st.subscriptionStatus, 'PAUSED');
        assert.equal(st.autoPayEnabled, false);

        await SocialBillingService.resumeSubscription('user_1', 'u@example.com');
        st = await SocialBillingService.getBillingStatus('user_1', 'u@example.com');
        assert.equal(st.subscriptionStatus, 'TRIALING');
        assert.equal(st.autoPayEnabled, true);

        // 5) Renewal webhook transitions TRIALING -> ACTIVE for 30 days
        const nextMonth = new Date(Date.now() + 30 * 86_400_000).toISOString();
        const renBody = JSON.stringify({
            id: 'evt_renew_1',
            type: 'subscription.renewed',
            data: {
                subscriptionId: 'sub_180_abc',
                paymentId: 'pay_rp_999',
                amount: 999,
                nextBillingDate: nextMonth,
                metadata: { userId: 'user_1', planId: 'creator_1000' },
            },
        });
        await SocialBillingService.handleWebhook(Buffer.from(renBody), {
            'x-180-signature': `t=1735689700,v1=${signTimestamped(renBody, '1735689700')}`,
        });

        st = await SocialBillingService.getBillingStatus('user_1', 'u@example.com');
        assert.equal(st.canAccess, true);
        assert.equal(st.isTrial, false);
        assert.equal(st.hasActiveSubscription, true);
        assert.equal(st.subscriptionStatus, 'ACTIVE');
        assert.equal(st.planId, 'creator_1000');
        assert.equal(st.nextBillingAmountInr, 999);
    } finally {
        globalThis.fetch = origFetch;
        if (origClientId !== undefined) process.env['180_CLIENT_ID'] = origClientId;
        else delete process.env['180_CLIENT_ID'];
        if (origClientSecret !== undefined) process.env['180_CLIENT_SECRET'] = origClientSecret;
        else delete process.env['180_CLIENT_SECRET'];
        if (origWebhookSecret !== undefined) process.env['180_WEBHOOK_SECRET'] = origWebhookSecret;
        dbStub.restore();
    }
});

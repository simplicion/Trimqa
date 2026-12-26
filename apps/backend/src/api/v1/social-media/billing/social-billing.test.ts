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
        assert.match(res.checkoutUrl, /^https:\/\/pay\.vaishora\.com\/checkout\/cs_live_12345\?/);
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

test('createCheckout converts >= 28 days automatically to ₹1,499 INR monthly plan', async () => {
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
        const co = await SocialBillingService.createCheckout('user_1', 'u@example.com', {
            type: 'recharge',
            days: 30,
        });
        assert.equal(co.type, 'monthly');
        assert.equal(co.days, 30);
        assert.equal(co.amount, 1499);
        assert.equal(co.currency, 'INR');

        const co7 = await SocialBillingService.createCheckout('user_1', 'u@example.com', {
            type: 'recharge',
            days: 7,
        });
        assert.equal(co7.type, 'recharge');
        assert.equal(co7.days, 7);
        assert.equal(co7.amount, 375);
        assert.equal(co7.currency, 'INR');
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

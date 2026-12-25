import assert from 'node:assert/strict';
import test from 'node:test';
import { normalizeAnalystOutput } from '../../../../../../../packages/domains/ai/src/research/agents/trend-analyst.agent';
import { AnalystOutputSchema } from '../../../../../../../packages/domains/ai/src/research/types';
import { planEngagementActions } from '../../../../../../../packages/domains/social-media/src/engagement/capabilities';
import { createCompanyAutopilotLLM } from '../../../../../../../packages/domains/ai/src/content/autopilot/llm';
import { AICompanyConfigService } from '../../../../../../../packages/domains/ai/src/kernel/ai-company-config.service';
import { sttProviderOrder, transcribeAudioBuffer } from '../../media-editor/media-transcription';
import { MetaWebhooksService } from '../../../../../../../packages/domains/social-media/src/publishing/webhooks.service';
import { SocialBillingService } from '../billing/social-billing.service';
import billingRouter from '../billing/social-billing.routes';
import crypto from 'node:crypto';
import express from 'express';
import http from 'node:http';

test('normalizeAnalystOutput handles wrapped JSON, bracketed IDs, overlong strings, missing arrays', () => {
    const items = [
        {
            id: 'social_pulse:1',
            agent: 'social_pulse' as const,
            source: 'reddit' as const,
            url: 'https://example.com/1',
            title: 'AI editing takes over',
            text: 'Creators are moving to automated editing workflows.',
            publishedAt: '2026-12-20T00:00:00Z',
            engagement: { primary: 500, views: null, upvotes: 500, likes: null, comments: 40 },
            comments: ['Huge time saver for reels'],
        },
    ];
    const messy = {
        result: {
            clusters: [
                {
                    id: 'cluster_with_a_very_long_identifier_12345',
                    title: 'A'.repeat(200),
                    summary: 'B'.repeat(700),
                    whyNow: 'C'.repeat(400),
                    itemIds: ['[social_pulse:1]'],
                    reactionQuotes: [{ itemId: '[social_pulse:1]', quote: 'Huge time saver for reels' }],
                    angles: [],
                    brandFit: 'STRONG',
                    brandFitReason: 'Great fit',
                },
            ],
            sentiment: [{ id: '[social_pulse:1#1]', label: 'POSITIVE' }],
        },
    };
    const norm = normalizeAnalystOutput(messy, items);
    const parsed = AnalystOutputSchema.safeParse(norm);
    assert.equal(parsed.success, true, JSON.stringify(parsed.success ? null : parsed.error.issues));
    if (parsed.success) {
        assert.equal(parsed.data.clusters[0].itemIds[0], 'social_pulse:1');
        assert.equal(parsed.data.clusters[0].brandFit, 'strong');
        assert.equal(parsed.data.clusters[0].angles.length, 1);
        assert.equal(parsed.data.sentiment[0].id, 'social_pulse:1#1');
        assert.equal(parsed.data.sentiment[0].label, 'positive');
    }
});

test('planEngagementActions runs DM when actionSendDm=true even with empty template (follow-gate/AI DM)', () => {
    const plan = planEngagementActions(
        'instagram',
        {
            actionAutoLike: true,
            actionPublicReplies: ['hlo ji'],
            actionSendDm: true,
            actionDmTemplate: '',
            requireFollow: true,
        },
        { eventType: 'comment', commentId: '18139095736739675' },
        { nowMs: Date.now(), commentAtMs: Date.now() - 60_000 },
    );
    const byAction = Object.fromEntries(plan.map((p) => [p.action, p]));
    assert.equal(byAction.like.run, true);
    assert.equal(byAction.reply.run, true);
    assert.equal(byAction.dm.run, true, `Expected DM to run, got ${JSON.stringify(byAction.dm)}`);
});

test('createCompanyAutopilotLLM never short-circuits to builtin when fallbackToBuiltin=true and real key exists', async () => {
    const origGet = AICompanyConfigService.getCompanyAISettings;
    AICompanyConfigService.getCompanyAISettings = (async () => ({
        settings: { aiProvider: 'gemini', geminiKey: 'test-key-present', openaiKey: '', claudeKey: '', groqKey: '', cartesiaKey: '', customAiKey: '', customAiUrl: '', customAiModel: '', models: {} },
        companyName: 'Test Co',
        metadata: {},
    })) as any;
    try {
        const llm = await createCompanyAutopilotLLM('co_test', {
            fallbackToBuiltin: true,
            env: { NODE_ENV: 'production' },
        });
        assert.equal(llm.provider, 'gemini');
    } finally {
        AICompanyConfigService.getCompanyAISettings = origGet;
    }
});

test('sttProviderOrder includes gemini and transcribeAudioBuffer falls back from OpenAI 401 to Gemini word timings', async () => {
    const order = sttProviderOrder({ openaiKey: 'expired', geminiKey: 'valid-gem' }, '');
    assert.deepEqual(order, ['openai', 'gemini']);

    let calls = 0;
    const fakeFetch = (async (url: string | URL) => {
        calls++;
        if (String(url).includes('api.openai.com')) {
            return new Response(JSON.stringify({ error: { message: 'Incorrect API key' } }), { status: 401 });
        }
        return new Response(
            JSON.stringify({
                candidates: [
                    {
                        content: {
                            parts: [
                                {
                                    text: JSON.stringify({
                                        language: 'en',
                                        durationMs: 1200,
                                        text: 'Hello world',
                                        words: [
                                            { text: 'Hello', startMs: 0, endMs: 500 },
                                            { text: 'world', startMs: 520, endMs: 1150 },
                                        ],
                                    }),
                                },
                            ],
                        },
                    },
                ],
            }),
            { status: 200, headers: { 'Content-Type': 'application/json' } },
        );
    }) as typeof fetch;

    const out = await transcribeAudioBuffer(
        Buffer.from('RIFFfake'),
        'clip.wav',
        'audio/wav',
        'auto',
        fakeFetch,
        { openaiKey: 'expired', geminiKey: 'valid-gem' },
    );
    assert.equal(calls, 2);
    assert.equal(out.provider, 'gemini');
    assert.equal(out.language, 'en');
    assert.equal(out.words.length, 2);
});

test('MetaWebhooksService.verifySignature validates HMAC SHA-256 and rejects tampered payloads', () => {
    const prev = process.env.META_APP_SECRET;
    process.env.META_APP_SECRET = 'test_meta_secret_xyz';
    try {
        const raw = Buffer.from('{"object":"instagram","entry":[]}');
        const sig = 'sha256=' + crypto.createHmac('sha256', 'test_meta_secret_xyz').update(raw).digest('hex');
        assert.equal(MetaWebhooksService.verifySignature(raw, sig), true);
        assert.equal(MetaWebhooksService.verifySignature(Buffer.from('{"tampered":true}'), sig), false);
        assert.equal(MetaWebhooksService.verifySignature(raw, 'sha256=deadbeef'), false);
    } finally {
        if (prev === undefined) delete process.env.META_APP_SECRET;
        else process.env.META_APP_SECRET = prev;
    }
});

test('POST /billing/cancel enforces auth (401) and confirmNoRefund=true (400) before cancelling (200)', async () => {
    const jwt = require('jsonwebtoken');
    const prevJwt = process.env.JWT_SECRET;
    process.env.JWT_SECRET = 'unit-test-secret-key-at-least-32-chars!!';
    const origCancel = SocialBillingService.cancelSubscription;
    SocialBillingService.cancelSubscription = (async () => ({
        cancelled: true,
        alreadyCancelled: false,
        refundIssued: false,
        refundPolicy: 'no_refund' as const,
        message: 'Cancelled',
        status: {} as any,
    })) as any;

    const app = express();
    app.use(express.json());
    app.use('/billing', billingRouter);
    const server = await new Promise<http.Server>((resolve) => {
        const s = app.listen(0, () => resolve(s));
    });
    const port = (server.address() as any).port;
    const token = jwt.sign({ id: 'u1', email: 'u1@example.com' }, process.env.JWT_SECRET);

    const { prisma } = await import('@workspace/db');
    const origUser = (prisma as any).user;
    (prisma as any).user = {
        findFirst: async () => ({ id: 'u1', email: 'u1@example.com', name: 'Test User', role: 'user' }),
    };

    try {
        const r401 = await fetch(`http://127.0.0.1:${port}/billing/cancel`, {
            method: 'POST',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({ confirmNoRefund: true }),
        });
        assert.equal(r401.status, 401);

        const r400 = await fetch(`http://127.0.0.1:${port}/billing/cancel`, {
            method: 'POST',
            headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${token}` },
            body: JSON.stringify({}),
        });
        assert.equal(r400.status, 400);
        const b400: any = await r400.json();
        assert.equal(b400.error, 'NO_REFUND_CONFIRMATION_REQUIRED');

        const r200 = await fetch(`http://127.0.0.1:${port}/billing/cancel`, {
            method: 'POST',
            headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${token}` },
            body: JSON.stringify({ confirmNoRefund: true }),
        });
        assert.equal(r200.status, 200);
        const b200: any = await r200.json();
        assert.equal(b200.cancelled, true);
        assert.equal(b200.refundIssued, false);
    } finally {
        (prisma as any).user = origUser;
        SocialBillingService.cancelSubscription = origCancel;
        server.closeAllConnections?.();
        server.close();
        if (prevJwt === undefined) delete process.env.JWT_SECRET;
        else process.env.JWT_SECRET = prevJwt;
    }
});

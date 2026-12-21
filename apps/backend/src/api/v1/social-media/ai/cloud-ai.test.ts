import test from 'node:test';
import assert from 'node:assert/strict';
import express from 'express';
import http from 'node:http';
import { AIProviderService, ProviderError } from '@workspace/ai';
import { createCloudAiRouter } from './cloud-ai.routes';

async function withServer(app: express.Express, fn: (baseUrl: string) => Promise<void>) {
    const server = http.createServer(app);
    await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', resolve));
    const addr = server.address() as any;
    try {
        await fn(`http://127.0.0.1:${addr.port}`);
    } finally {
        await new Promise<void>((resolve) => server.close(() => resolve()));
    }
}

test('POST /complete routes general tasks to OpenAI first, director2d to Gemini first, and caches ideas', async () => {
    const seenOrders: string[][] = [];
    const seenMax: number[] = [];
    const cache = new Map<string, string>();
    const spend = new Map<string, number>();

    const router = createCloudAiRouter({
        getSettings: async () => ({ aiProvider: 'openai', openaiKey: 'sk-test', geminiKey: 'AIza-test' }),
        checkBilling: async () => ({ canAccess: true, status: 'active', hasActiveSubscription: true } as any),
        cacheGet: async (k) => cache.get(k) ?? null,
        cacheSet: async (k, v) => { cache.set(k, v); },
        incrRate: async () => 1,
        getSpend: async (k) => spend.get(k) ?? 0,
        incrSpend: async (k, delta) => {
            const next = (spend.get(k) ?? 0) + delta;
            spend.set(k, next);
            return next;
        },
        generate: async (_s, _p, opts, extra) => {
            seenOrders.push(extra?.providerOrder ?? []);
            seenMax.push(opts.max_tokens ?? 0);
            const first = extra?.providerOrder?.[0] ?? 'openai';
            return {
                text: '{"ok":true}',
                provider: first,
                model: first === 'gemini' ? 'gemini-3.8-flash' : 'gpt-6-luna',
                attempts: [{ provider: first, model: first === 'gemini' ? 'gemini-3.8-flash' : 'gpt-6-luna' }],
            };
        },
    });

    const app = express();
    app.use(express.json());
    app.use((req, _res, next) => {
        (req as any).user = { id: 'u1', companyId: 'c1', email: 'creator@example.com' };
        next();
    });
    app.use('/ai', router);

    await withServer(app, async (base) => {
        const s1 = await fetch(`${base}/ai/status`).then((r) => r.json());
        assert.equal(s1.available, true);
        assert.equal(s1.mode, 'managed_cloud');
        assert.equal(s1.redundancyCount, 2);

        const r1 = await fetch(`${base}/ai/complete`, {
            method: 'POST',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({ task: 'reply', userPrompt: 'hi', maxOutputTokens: 99999 }),
        }).then((r) => r.json());
        assert.equal(r1.success, true);
        assert.equal(r1.provider, 'openai');
        assert.deepEqual(seenOrders[0].slice(0, 2), ['openai', 'gemini']);
        assert.equal(seenMax[0], 600, 'clamps maxOutputTokens to reply policy ceiling');

        const r2 = await fetch(`${base}/ai/complete`, {
            method: 'POST',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({ task: 'director2d', userPrompt: 'create 2d scene', expectJson: true }),
        }).then((r) => r.json());
        assert.equal(r2.provider, 'gemini');
        assert.deepEqual(seenOrders[1].slice(0, 2), ['gemini', 'openai']);

        const r3 = await fetch(`${base}/ai/complete`, {
            method: 'POST',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({ task: 'ideas', userPrompt: '3 reel ideas' }),
        }).then((r) => r.json());
        const r4 = await fetch(`${base}/ai/complete`, {
            method: 'POST',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({ task: 'ideas', userPrompt: '3 reel ideas' }),
        }).then((r) => r.json());
        assert.equal(r3.cached, false);
        assert.equal(r4.cached, true);
        assert.equal(seenOrders.length, 3, 'second identical ideas call served from cache');
    });
});

test('POST /complete enforces per-user monthly budget cap and trial cap', async () => {
    const router = createCloudAiRouter({
        getSettings: async () => ({ openaiKey: 'sk-test' }),
        checkBilling: async () => ({ canAccess: true, status: 'trial', hasActiveSubscription: false } as any),
        incrRate: async () => 1,
        getSpend: async () => 0.2,
        incrSpend: async () => 0.2,
        generate: async () => {
            throw new Error('should not call LLM when capped');
        },
    });
    const app = express();
    app.use(express.json());
    app.use((req, _res, next) => {
        (req as any).user = { id: 'trial1', companyId: 'c1' };
        next();
    });
    app.use('/ai', router);

    await withServer(app, async (base) => {
        const res = await fetch(`${base}/ai/complete`, {
            method: 'POST',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({ task: 'general', userPrompt: 'hello' }),
        });
        assert.equal(res.status, 429);
        const json = await res.json();
        assert.equal(json.code, 'BUDGET_EXCEEDED');
    });
});

test('AIProviderService.generateWithFailover cascades from OpenAI 401 to Gemini success', async () => {
    const svc = AIProviderService.getInstance() as any;
    const origInstantiate = svc.instantiateProvider.bind(svc);
    const called: string[] = [];
    svc.instantiateProvider = (prov: string) => ({
        provider: prov,
        model: prov === 'openai' ? 'gpt-6-luna' : 'gemini-3.8-flash',
        generate: async () => {
            called.push(prov);
            if (prov === 'openai') {
                throw new ProviderError({ provider: 'openai', model: 'gpt-6-luna', code: 'auth', status: 401, message: 'bad key' });
            }
            return 'gemini recovered';
        },
        generateStream: async () => '',
    });
    try {
        const out = await svc.generateWithFailover(
            { aiProvider: 'openai', openaiKey: 'bad', geminiKey: 'good' },
            'test prompt',
            {},
            { providerOrder: ['openai', 'gemini'] },
        );
        assert.deepEqual(called, ['openai', 'gemini']);
        assert.equal(out.provider, 'gemini');
        assert.equal(out.text, 'gemini recovered');
        assert.equal(out.attempts.length, 2);
    } finally {
        svc.instantiateProvider = origInstantiate;
    }
});

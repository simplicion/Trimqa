import test from 'node:test';
import assert from 'node:assert/strict';
import express from 'express';
import jwt from 'jsonwebtoken';
import { prisma } from '@workspace/db';
import authRoutes from '../../../routes/auth.routes';
import inboxRoutes from './inbox/social-inbox.routes';
import {
    AiReplyAllService,
    PlatformTeamService,
    StudioLibraryService,
    getLinkedInProviderMode,
    getYouTubeProviderMode,
} from '@workspace/social-media';

async function withServer(app: express.Express, fn: (baseUrl: string) => Promise<void>) {
    const server = await new Promise<any>((resolve) => {
        const s = app.listen(0, '127.0.0.1', () => resolve(s));
    });
    const addr = server.address();
    try {
        await fn(`http://127.0.0.1:${addr.port}`);
    } finally {
        await new Promise<void>((resolve) => server.close(() => resolve()));
    }
}

test('Phase 1: /sso-exchange mints durable Studio refreshToken & /refresh rotates it', async () => {
    const origFetch = globalThis.fetch;
    const origDb = { user: (prisma as any).user, company: (prisma as any).company };
    (prisma as any).company = {
        findUnique: async () => ({ id: 'co_sso_1', name: 'Test Studio', slug: 'test-studio' }),
        create: async (args: any) => args.data,
        update: async (args: any) => args.data,
    };
    (prisma as any).user = {
        findFirst: async () => ({ id: 'u_sso_1', email: 'sso@example.com', name: 'Alex', companyId: 'co_sso_1', role: 'creator' }),
        upsert: async () => ({}),
    };

    const app = express();
    app.use(express.json());
    app.use('/api/auth', authRoutes);

    try {
        await withServer(app, async (base) => {
            // 1. Transient 503 from 180 Core returns 503 (never false 401 logout)
            globalThis.fetch = (async (url: any, init?: any) => {
                if (!String(url).includes('180core.cloud')) return origFetch(url, init);
                return new Response('down', { status: 503 });
            }) as any;
            const res503 = await origFetch(`${base}/api/auth/sso-exchange`, {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({ token: 'sso_tok_1' }),
            });
            assert.equal(res503.status, 503);

            // 2. Valid SSO token yields both accessToken and refreshToken
            globalThis.fetch = (async (url: any, init?: any) => {
                if (!String(url).includes('180core.cloud')) return origFetch(url, init);
                return new Response(
                    JSON.stringify({ user: { id: 'u_sso_1', email: 'sso@example.com', name: 'Alex' } }),
                    { status: 200, headers: { 'Content-Type': 'application/json' } }
                );
            }) as any;

            const exRes = await origFetch(`${base}/api/auth/sso-exchange`, {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({ token: 'sso_tok_valid' }),
            });
            assert.equal(exRes.status, 200);
            const exJson: any = await exRes.json();
            assert.ok(exJson.accessToken);
            assert.ok(exJson.refreshToken);

            // 3. Sliding refresh with returned refreshToken succeeds
            const refRes = await origFetch(`${base}/api/auth/refresh`, {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({ refreshToken: exJson.refreshToken }),
            });
            assert.equal(refRes.status, 200);
            const refJson: any = await refRes.json();
            assert.ok(refJson.accessToken);
            assert.ok(refJson.refreshToken);

            // 4. Verify minted accessToken decodes with user/company claims
            const decoded: any = jwt.decode(refJson.accessToken);
            assert.equal(decoded.email, 'sso@example.com');
            assert.equal(decoded.companyId, 'co_sso_1');
        });
    } finally {
        globalThis.fetch = origFetch;
        (prisma as any).user = origDb.user;
        (prisma as any).company = origDb.company;
    }
});

test('Phase 3: AiReplyAllService scopes explicitly selected conversationIds', async () => {
    const origDb = {
        project: (prisma as any).project,
        socialConversation: (prisma as any).socialConversation,
        socialMessage: (prisma as any).socialMessage,
    };
    let capturedWhere: any = null;
    (prisma as any).socialConversation = {
        findMany: async (args: any) => {
            capturedWhere = args.where;
            return [];
        },
    };

    try {
        const res = await AiReplyAllService.generateBatchSuggestions('co_1', {
            conversationIds: ['c_1', 'c_2'],
        });
        assert.deepEqual(res, []);
        assert.deepEqual(capturedWhere.id, { in: ['c_1', 'c_2'] });
        assert.equal(capturedWhere.isRead, undefined);
    } finally {
        (prisma as any).project = origDb.project;
        (prisma as any).socialConversation = origDb.socialConversation;
        (prisma as any).socialMessage = origDb.socialMessage;
    }
});

test('Phase 4: StudioLibraryService clamps folder names to max 15 characters', async () => {
    const origDb = {
        studioMediaFolder: (prisma as any).studioMediaFolder,
        studioMediaAsset: (prisma as any).studioMediaAsset,
    };
    const created: any[] = [];
    (prisma as any).studioMediaFolder = {
        findMany: async () => [],
        findFirst: async () => null,
        create: async ({ data }: any) => {
            created.push(data);
            return data;
        },
        updateMany: async () => ({ count: 0 }),
    };
    (prisma as any).studioMediaAsset = {
        findMany: async () => [],
    };

    try {
        await StudioLibraryService.push('co_1', {
            folders: [{ id: 'f_1', name: 'VeryLongFolderNameExceeding15', colorValue: 0xFF18181B }],
        });
        assert.equal(created.length, 1);
        assert.equal(created[0].name.length, 15);
        assert.equal(created[0].name, 'VeryLongFolderN');
    } finally {
        (prisma as any).studioMediaFolder = origDb.studioMediaFolder;
        (prisma as any).studioMediaAsset = origDb.studioMediaAsset;
    }
});

test('Phase 5: Providers never silently default to mock mode & test-conversation blocked outside test env', async () => {
    const prevNodeEnv = process.env.NODE_ENV;
    const prevSim = process.env.SIMULATE_SOCIAL_PUBLISHING;
    const prevLi = process.env.LINKEDIN_PROVIDER_MODE;
    const prevYt = process.env.YOUTUBE_PROVIDER_MODE;

    process.env.NODE_ENV = 'development';
    delete process.env.SIMULATE_SOCIAL_PUBLISHING;
    delete process.env.LINKEDIN_PROVIDER_MODE;
    delete process.env.YOUTUBE_PROVIDER_MODE;

    try {
        assert.equal(getLinkedInProviderMode(), 'live');
        assert.equal(getYouTubeProviderMode(), 'live');

        const app = express();
        app.use(express.json());
        app.use((req: any, _res, next) => {
            req.user = { id: 'u1', companyId: 'co_1' };
            next();
        });
        app.use('/inbox', inboxRoutes);

        await withServer(app, async (base) => {
            const res = await fetch(`${base}/inbox/test-conversation`, {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({}),
            });
            assert.equal(res.status, 403);
        });
    } finally {
        process.env.NODE_ENV = prevNodeEnv;
        if (prevSim != null) process.env.SIMULATE_SOCIAL_PUBLISHING = prevSim;
        if (prevLi != null) process.env.LINKEDIN_PROVIDER_MODE = prevLi;
        if (prevYt != null) process.env.YOUTUBE_PROVIDER_MODE = prevYt;
    }
});

test('Phase 6: PlatformTeamService improveHook & discoverIdeas return real structured outputs', async () => {
    const svc = new PlatformTeamService({
        db: { project: { findFirst: async () => ({ id: 'p1', name: 'Studio', description: 'Creator brand' }) } },
        loadBrand: async () => ({ profile: { industry: 'Tech' }, promptContext: 'Direct tone' }),
        liveMetrics: async () => [],
        now: () => new Date(),
        createLLM: async () => ({
            complete: async (args: any) => {
                const promptText = `${args?.system || ''}\n${args?.user || ''}`;
                if (promptText.includes('rewrite opening hooks')) {
                    return {
                        text: JSON.stringify({
                            improvedHooks: [
                                '3 AI editing shortcuts saving creators 6 hours every week',
                                'Stop wasting 4 hours editing reels with this 1 workflow',
                            ],
                            whatChanged: ['Added concrete time saved and front-loaded payoff'],
                        }),
                        usage: { inputTokens: 10, outputTokens: 10 },
                    };
                }
                return {
                    text: JSON.stringify({
                        ideas: [
                            {
                                title: 'New AI launch breakdown',
                                angle: 'Why solo creators win with automated pacing',
                                hook: 'Most creators miss this 3-second retention trick',
                                summary: 'Walk through the launch benchmarks.',
                                recommendedFormats: ['short_video', 'carousel', 'text'],
                                sourceQuote: '',
                                sourceUrl: '',
                            },
                            {
                                title: 'Deep dive workflow',
                                angle: 'Full 5-minute tutorial',
                                hook: 'How I cut editing time by 70% in one afternoon',
                                summary: 'Step-by-step guide.',
                                recommendedFormats: ['long_video'],
                                sourceQuote: '',
                                sourceUrl: '',
                            },
                        ],
                    }),
                    usage: { inputTokens: 10, outputTokens: 10 },
                };
            },
        } as any),
    });

    const imp = await svc.improveHook('instagram', {
        companyId: 'co_1',
        projectId: 'p1',
        body: { hook: 'Here is a tip about video editing', spoken: true },
    });
    assert.ok(imp.before.hook.includes('Here is a tip'));
    assert.ok(imp.after.hook.length > 0);
    assert.ok(imp.alternatives.length >= 1);
    assert.equal(imp.whatChanged.length, 1);

    const disc = await svc.discoverIdeas('instagram', {
        companyId: 'co_1',
        projectId: 'p1',
        body: { input: 'New AI video editor release for creators wanting faster captions' },
    });
    assert.equal(disc.ideas.length, 2);
    assert.ok(disc.ideas[0].recommendedFormats.includes('short_video'));
});

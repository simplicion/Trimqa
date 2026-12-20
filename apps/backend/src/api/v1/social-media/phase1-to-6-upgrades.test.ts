import test from 'node:test';
import assert from 'node:assert/strict';
import express from 'express';
import jwt from 'jsonwebtoken';
import { prisma } from '@workspace/db';
import authRoutes from '../../../routes/auth.routes';
import inboxRoutes from './inbox/social-inbox.routes';
import {
    AiReplyAllService,
    EngagementRuleService,
    MilestoneService,
    PlatformTeamService,
    StudioLibraryService,
    getLinkedInProviderMode,
    getYouTubeProviderMode,
} from '@workspace/social-media';
import * as SocialMediaPkg from '@workspace/social-media';
import { compactConversationSummary, retrieveRelevantMemoryChunks, summarizeHistoricalPerformance } from '../../../../../../packages/domains/social-media/src/manager/manager-memory-chunker';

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

test('V2 Phase 1: ClientReviewService removed from @workspace/social-media exports', () => {
    assert.equal((SocialMediaPkg as any).ClientReviewService, undefined);
});

test('V2 Phase 3: MilestoneService enforces max 3 active milestones & auto-counts progress', async () => {
    const origDb = {
        project: (prisma as any).project,
        milestone: (prisma as any).milestone,
        socialPost: (prisma as any).socialPost,
    };
    const rows: any[] = [
        { id: 'm1', companyId: 'co_1', projectId: 'p1', title: 'M1', description: JSON.stringify({ targetCount: 10, currentCount: 0, unit: 'videos' }), completed: false, createdAt: new Date() },
        { id: 'm2', companyId: 'co_1', projectId: 'p1', title: 'M2', description: JSON.stringify({ targetCount: 10, currentCount: 0, unit: 'videos' }), completed: false, createdAt: new Date() },
        { id: 'm3', companyId: 'co_1', projectId: 'p1', title: 'M3', description: JSON.stringify({ targetCount: 10, currentCount: 0, unit: 'videos' }), completed: false, createdAt: new Date() },
    ];
    (prisma as any).project = {
        findFirst: async () => ({ id: 'p1', companyId: 'co_1' }),
    };
    (prisma as any).milestone = {
        findMany: async ({ where }: any) => rows.filter((r) => r.companyId === where.companyId && r.projectId === where.projectId && (where.completed === undefined || r.completed === where.completed)),
        count: async ({ where }: any) => rows.filter((r) => r.companyId === where.companyId && r.projectId === where.projectId && (where.completed === undefined || r.completed === where.completed)).length,
        create: async ({ data }: any) => {
            const item = { id: `m_${rows.length + 1}`, ...data, createdAt: new Date() };
            rows.push(item);
            return item;
        },
        findFirst: async ({ where }: any) => rows.find((r) => r.id === where.id && r.companyId === where.companyId) || null,
        delete: async ({ where }: any) => {
            const idx = rows.findIndex((r) => r.id === where.id);
            if (idx >= 0) rows.splice(idx, 1);
        },
    };
    (prisma as any).socialPost = {
        count: async () => 4,
    };

    try {
        // 4th active milestone rejected with MILESTONE_LIMIT_REACHED
        await assert.rejects(
            MilestoneService.createMilestone('co_1', 'p1', { title: '30 Videos in a Month', targetCount: 30, unit: 'videos' }),
            (e: any) => e?.code === 'MILESTONE_LIMIT_REACHED' && e?.statusCode === 409,
        );

        // Deleting one allows creating a new milestone
        await MilestoneService.deleteMilestone('co_1', 'm3');
        const created = await MilestoneService.createMilestone('co_1', 'p1', {
            title: '30 Videos in a Month',
            targetCount: 30,
            unit: 'videos',
            cadence: '1 video per day',
        });
        assert.equal(created.title, '30 Videos in a Month');
        assert.equal(created.targetCount, 30);

        const listed = await MilestoneService.listMilestones('co_1', 'p1');
        assert.equal(listed.length, 3);
        assert.equal(listed[0].currentCount, 4);
    } finally {
        (prisma as any).project = origDb.project;
        (prisma as any).milestone = origDb.milestone;
        (prisma as any).socialPost = origDb.socialPost;
    }
});

test('V2 Phase 3: Manager memory chunker retrieves 5-day-old topics & summarizes 90-day top videos', () => {
    const turns = [
        { senderType: 'user', content: 'Last month our retention hook video about AI captions performed well' },
        { senderType: 'ai_manager', content: 'Yes, AI Captions workflow hit 45000 views.' },
        ...Array.from({ length: 12 }, (_, i) => ({ senderType: 'user', content: `Unrelated daily check ${i}` })),
    ];
    const retrieved = retrieveRelevantMemoryChunks(turns, 'What did we discuss about AI captions video last month?', { recentCount: 4, maxChars: 1200 });
    assert.ok(retrieved.includes('AI captions'));

    const summary = compactConversationSummary(turns, 'Old summary note');
    assert.ok(summary.includes('USER:'));

    const top = summarizeHistoricalPerformance(
        [
            {
                id: 'v1',
                title: 'Low Post',
                publishedAt: new Date().toISOString(),
                variants: [{ platform: 'instagram', platformMeta: { metrics: { views: 200 } } }],
            },
            {
                id: 'v2',
                title: 'Top Video 90D',
                publishedAt: new Date().toISOString(),
                variants: [{ platform: 'youtube', platformMeta: { metrics: { views: 92000, likes: 4100 } } }],
            },
        ],
        5,
    );
    assert.equal(top[0].title, 'Top Video 90D');
    assert.equal(top[0].views, 92000);
});

test('V2 Phase 5: EngagementRuleService.getEngagementStats returns totalAutomations & getLeads supports search/platform/post filter', async () => {
    const origDb = {
        socialEngagementRule: (prisma as any).socialEngagementRule,
        socialConversation: (prisma as any).socialConversation,
        lead: (prisma as any).lead,
        socialInteractionLog: (prisma as any).socialInteractionLog,
    };

    (prisma as any).socialEngagementRule = {
        findMany: async () => [
            { id: 'r1', name: 'Reel Funnel', postId: 'post_1', platformMediaId: 'm_1', status: 'active', statsTriggeredCount: 12, statsDmsSentCount: 9, statsCommentsLiked: 11 },
            { id: 'r2', name: 'Paused Funnel', postId: 'post_2', platformMediaId: 'm_2', status: 'paused', statsTriggeredCount: 3, statsDmsSentCount: 1, statsCommentsLiked: 2 },
        ],
    };
    (prisma as any).socialConversation = {
        findMany: async () => [
            {
                id: 'conv_1',
                companyId: 'co_1',
                projectId: 'p1',
                platform: 'instagram',
                platformThreadId: 'ig_user_1',
                participantName: 'Rohan Sharma',
                participantHandle: 'rohan_creates',
                lastMessageSnippet: 'Here is my number 9876543210 for demo',
                lastMessageAt: new Date('2026-12-18T10:00:00Z'),
                convertedLeadId: 'lead_1',
                leadScore: 88,
                leadStage: 'qualified',
                leadQualification: { need: 'Video Editing', phone: '9876543210' },
                leadQualifiedAt: new Date('2026-12-18T10:00:00Z'),
            },
            {
                id: 'conv_2',
                companyId: 'co_1',
                projectId: 'p1',
                platform: 'linkedin',
                platformThreadId: 'li_user_2',
                participantName: 'Maya Nair',
                participantHandle: 'maya-nair',
                lastMessageSnippet: 'Interested in agency plan',
                lastMessageAt: new Date('2026-12-15T10:00:00Z'),
                convertedLeadId: null,
                leadScore: 60,
                leadStage: 'engaged',
                leadQualification: { need: 'Agency Growth', email: 'maya@agency.io' },
                leadQualifiedAt: new Date('2026-12-15T10:00:00Z'),
            },
        ],
    };
    (prisma as any).lead = {
        findMany: async () => [
            { id: 'lead_1', name: 'Rohan Sharma', email: 'rohan@studio.in', phone: '9876543210', notes: 'Asked for video package', leadScore: 88, status: 'new' },
        ],
    };
    (prisma as any).socialInteractionLog = {
        findMany: async () => [
            { ruleId: 'r1', recipientId: 'ig_user_1', platformMediaId: 'm_1' },
        ],
    };

    try {
        const stats = await EngagementRuleService.getEngagementStats('co_1', 'p1');
        assert.equal(stats.totalAutomations, 2);
        assert.equal(stats.totalDmsSent, 10);
        assert.equal(stats.totalLiked, 13);
        assert.equal(stats.totalLeadsGenerated, 2);

        const searched = await EngagementRuleService.getLeads('co_1', { projectId: 'p1', search: '9876543210' });
        assert.equal(searched.length, 1);
        assert.equal(searched[0].handle, 'rohan_creates');
        assert.equal(searched[0].profileUrl, 'https://instagram.com/rohan_creates');

        const byPost = await EngagementRuleService.getLeads('co_1', { projectId: 'p1', postId: 'post_1' });
        assert.equal(byPost.length, 1);
        assert.equal(byPost[0].name, 'Rohan Sharma');
    } finally {
        (prisma as any).socialEngagementRule = origDb.socialEngagementRule;
        (prisma as any).socialConversation = origDb.socialConversation;
        (prisma as any).lead = origDb.lead;
        (prisma as any).socialInteractionLog = origDb.socialInteractionLog;
    }
});

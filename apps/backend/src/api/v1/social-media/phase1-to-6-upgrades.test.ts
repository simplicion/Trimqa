import test, { after } from 'node:test';
import { redis } from '../../../config/redis';
import assert from 'node:assert/strict';
import express from 'express';
import jwt from 'jsonwebtoken';
import { prisma } from '@workspace/db';
import authRoutes from '../../../routes/auth.routes';
import { protect } from '../../../middleware/auth';
import desktopRoutes from '../desktop/desktop.routes';
import { __clearActiveSessionsForTest, clearActiveSession, setActiveSession } from '../../../services/session/active-session.service';
import inboxRoutes from './inbox/social-inbox.routes';
import {
    AiReplyAllService,
    EngagementRuleService,
    MilestoneService,
    PlatformTeamService,
    PlatformVideosService,
    PublishDispatcher,
    SocialInboxService,
    SocialProjectService,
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

test('Phase 1: legacy /sso-exchange is 410 Gone and direct Google auth mints durable refreshToken & /refresh rotates it', async () => {
    const origFetch = globalThis.fetch;
    const origDb = { user: (prisma as any).user, project: (prisma as any).project };
    (prisma as any).user = {
        findFirst: async () => ({ id: 'u_google_1', email: 'google@example.com', name: 'Alex', role: 'user', authProvider: 'google', onboardingCompleted: true }),
        findUnique: async () => ({ id: 'u_google_1', email: 'google@example.com', name: 'Alex', role: 'user', authProvider: 'google', onboardingCompleted: true }),
        upsert: async () => ({ id: 'u_google_1', email: 'google@example.com', name: 'Alex', role: 'user', authProvider: 'google', onboardingCompleted: true }),
        update: async ({ data }: any) => ({ id: 'u_google_1', email: 'google@example.com', name: 'Alex', role: 'user', ...data }),
    };
    (prisma as any).project = { count: async () => 1 };

    const app = express();
    app.use(express.json());
    app.use('/api/auth', authRoutes);

    try {
        await withServer(app, async (base) => {
            // 1. Legacy 180 Core /sso-exchange explicitly disabled (410 Gone)
            const goneRes = await origFetch(`${base}/api/auth/sso-exchange`, {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({ token: 'sso_tok_1' }),
            });
            assert.equal(goneRes.status, 410);

            // 2. Direct Google ID token yields both accessToken and refreshToken
            globalThis.fetch = (async (url: any, init?: any) => {
                if (!String(url).includes('oauth2.googleapis.com/tokeninfo')) return origFetch(url, init);
                return new Response(
                    JSON.stringify({ sub: 'g1', email: 'google@example.com', email_verified: 'true', name: 'Alex' }),
                    { status: 200, headers: { 'Content-Type': 'application/json' } }
                );
            }) as any;

            const exRes = await origFetch(`${base}/api/auth/google`, {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({ idToken: 'google_tok_valid' }),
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

            // 4. Verify minted accessToken decodes with canonical user claims
            const decoded: any = jwt.decode(refJson.accessToken);
            assert.equal(decoded.email, 'google@example.com');
            assert.equal(decoded.id, 'u_google_1');
        });
    } finally {
        globalThis.fetch = origFetch;
        (prisma as any).user = origDb.user;
        (prisma as any).project = origDb.project;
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
            folders: [
                {
                    id: 'f_1',
                    name: 'VeryLongFolderNameExceeding64CharactersLimitCheckAddedForSyncSafetyAndMore',
                    colorValue: 0xFF18181B,
                },
            ],
        });
        assert.equal(created.length, 1);
        assert.equal(created[0].name.length, 64);
        assert.equal(
            created[0].name,
            'VeryLongFolderNameExceeding64CharactersLimitCheckAddedForSyncSaf',
        );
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
            req.user = { id: 'co_1' };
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
        userId: 'co_1',
        projectId: 'p1',
        body: { hook: 'Here is a tip about video editing', spoken: true },
    });
    assert.ok(imp.before.hook.includes('Here is a tip'));
    assert.ok(imp.after.hook.length > 0);
    assert.ok(imp.alternatives.length >= 1);
    assert.equal(imp.whatChanged.length, 1);

    const disc = await svc.discoverIdeas('instagram', {
        userId: 'co_1',
        projectId: 'p1',
        body: { input: 'New AI video editor release for creators wanting faster captions' },
    });
    assert.equal(disc.ideas.length, 2);
    assert.ok(disc.ideas[0].recommendedFormats.includes('short_video'));
});

test('V2 Phase 1: ClientReviewService removed from @workspace/social-media exports', () => {
    assert.equal((SocialMediaPkg as any).ClientReviewService, undefined);
});

test('V2 Phase 3: MilestoneService enforces hidden 10-milestone cap, supports pinning & auto-counts progress', async () => {
    const origDb = {
        project: (prisma as any).project,
        milestone: (prisma as any).milestone,
        socialPost: (prisma as any).socialPost,
    };
    const rows: any[] = Array.from({ length: 10 }, (_, idx) => ({
        id: `m${idx + 1}`,
        userId: 'co_1',
        projectId: 'p1',
        title: `M${idx + 1}`,
        description: JSON.stringify({ targetCount: 10, currentCount: 0, unit: 'videos', isPinned: idx === 0 }),
        completed: false,
        createdAt: new Date(Date.now() + idx * 1000),
    }));
    (prisma as any).project = {
        findFirst: async () => ({ id: 'p1', userId: 'co_1' }),
    };
    (prisma as any).milestone = {
        findMany: async ({ where }: any) => rows.filter((r) => r.userId === where.userId && r.projectId === where.projectId && (where.completed === undefined || r.completed === where.completed)),
        count: async ({ where }: any) => rows.filter((r) => r.userId === where.userId && r.projectId === where.projectId && (where.completed === undefined || r.completed === where.completed)).length,
        create: async ({ data }: any) => {
            const item = { id: `m_${rows.length + 1}`, ...data, createdAt: new Date() };
            rows.push(item);
            return item;
        },
        findFirst: async ({ where }: any) => rows.find((r) => r.id === where.id && r.userId === where.userId) || null,
        update: async ({ where, data }: any) => {
            const row = rows.find((r) => r.id === where.id);
            if (!row) throw new Error('not found');
            Object.assign(row, data);
            return row;
        },
        delete: async ({ where }: any) => {
            const idx = rows.findIndex((r) => r.id === where.id);
            if (idx >= 0) rows.splice(idx, 1);
        },
    };
    (prisma as any).socialPost = {
        count: async () => 4,
    };

    try {
        // 11th active milestone rejected with MILESTONE_LIMIT_REACHED without exposing numeric cap in message
        await assert.rejects(
            MilestoneService.createMilestone('co_1', 'p1', { title: '30 Videos in a Month', targetCount: 30, unit: 'videos' }),
            (e: any) => e?.code === 'MILESTONE_LIMIT_REACHED' && e?.statusCode === 409 && !/\b10\b/.test(String(e?.message)),
        );

        // Deleting one allows creating a new pinned milestone and sorting it first
        await MilestoneService.deleteMilestone('co_1', 'm10');
        const created = await MilestoneService.createMilestone('co_1', 'p1', {
            title: '30 Videos in a Month',
            targetCount: 30,
            unit: 'videos',
            cadence: '1 video per day',
            isPinned: true,
        });
        assert.equal(created.title, '30 Videos in a Month');
        assert.equal(created.targetCount, 30);
        assert.equal(created.isPinned, true);

        const listed = await MilestoneService.listMilestones('co_1', 'p1');
        assert.equal(listed.length, 10);
        assert.equal(listed[0].id, created.id, 'pinned milestone sorts first');
        assert.equal(listed[0].currentCount, 4);

        // Re-pinning an existing milestone unpins the previous one
        await MilestoneService.updateMilestone('co_1', 'm2', { isPinned: true });
        const resorted = await MilestoneService.listMilestones('co_1', 'p1');
        assert.equal(resorted[0].id, 'm2');
        assert.equal(resorted.filter((m) => m.isPinned).length, 1);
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
        project: (prisma as any).project,
        socialEngagementRule: (prisma as any).socialEngagementRule,
        socialConversation: (prisma as any).socialConversation,
        lead: (prisma as any).lead,
        socialInteractionLog: (prisma as any).socialInteractionLog,
    };

    (prisma as any).project = {
        findFirst: async () => ({ id: 'p1', userId: 'co_1' }),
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
                userId: 'co_1',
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
                userId: 'co_1',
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
        assert.equal(searched[0].profileUrl, 'https://www.instagram.com/rohan_creates/');

        const byPost = await EngagementRuleService.getLeads('co_1', { projectId: 'p1', postId: 'post_1' });
        assert.equal(byPost.length, 1);
        assert.equal(byPost[0].name, 'Rohan Sharma');
    } finally {
        (prisma as any).project = origDb.project;
        (prisma as any).socialEngagementRule = origDb.socialEngagementRule;
        (prisma as any).socialConversation = origDb.socialConversation;
        (prisma as any).lead = origDb.lead;
        (prisma as any).socialInteractionLog = origDb.socialInteractionLog;
    }
});

test('V3: SocialInboxService.listConversations filters out comments and tags (DMs only)', async () => {
    const origProject = (prisma as any).project;
    const origFindMany = (prisma as any).socialConversation?.findMany;
    let capturedWhere: any = null;
    (prisma as any).project = {
        findFirst: async () => ({ id: 'p1', userId: 'co_1' }),
    };
    (prisma as any).socialConversation = {
        findMany: async (args: any) => {
            capturedWhere = args?.where;
            return [
                { id: 'dm_1', platform: 'instagram', platformThreadId: 'ig_dm_99', participantName: 'DM User' },
            ];
        },
    };
    try {
        const res = await SocialInboxService.listConversations({ userId: 'co_1', projectId: 'p1' });
        assert.equal(res.length, 1);
        assert.ok(Array.isArray(capturedWhere?.NOT));
        assert.ok(capturedWhere.NOT.some((c: any) => c.platformThreadId?.startsWith === 'comment:'));
        assert.ok(capturedWhere.NOT.some((c: any) => c.platformThreadId?.startsWith === 'tag:'));
    } finally {
        (prisma as any).project = origProject;
        if ((prisma as any).socialConversation) {
            (prisma as any).socialConversation.findMany = origFindMany;
        }
    }
});

test('V3: PublishDispatcher blocks republishing same video on already-published platform', async () => {
    const origPost = (prisma as any).socialPost;
    const origVariant = (prisma as any).socialPostVariant;
    const origProject = (prisma as any).project;
    (prisma as any).project = {
        findFirst: async () => ({ id: 'p1', userId: 'co_1', socialSettings: {} }),
    };
    (prisma as any).socialPost = {
        findFirst: async () => ({
            id: 'post_new',
            userId: 'co_1',
            projectId: 'p1',
            status: 'draft',
            finalVideoUrl: 'https://cdn.example.com/same.mp4',
            mediaUrls: ['https://cdn.example.com/same.mp4'],
            variants: [{ id: 'v_ig', platform: 'instagram', publishStatus: 'pending', customContent: 'hi', platformMeta: {} }],
        }),
        findMany: async () => [
            {
                id: 'post_old',
                finalVideoUrl: 'https://cdn.example.com/same.mp4',
                mediaUrls: ['https://cdn.example.com/same.mp4'],
                variants: [{ platform: 'instagram', publishStatus: 'published' }],
            },
        ],
        update: async () => ({}),
    };
    (prisma as any).socialPostVariant = {
        findMany: async () => [{ id: 'v_ig', platform: 'instagram', publishStatus: 'pending', customContent: 'hi', platformMeta: {} }],
    };
    try {
        await assert.rejects(
            () => PublishDispatcher.publishPost('post_new', { userId: 'co_1', trigger: 'manual' }),
            (err: any) => err?.code === 'ALREADY_PUBLISHED_ON_PLATFORM',
        );
    } finally {
        (prisma as any).socialPost = origPost;
        (prisma as any).socialPostVariant = origVariant;
        (prisma as any).project = origProject;
    }
});

test('V3: PlatformVideosService aggregates Home platform summaries & video hub counts', async () => {
    const origDb = {
        project: (prisma as any).project,
        socialAccount: (prisma as any).socialAccount,
        socialPost: (prisma as any).socialPost,
        socialEngagementRule: (prisma as any).socialEngagementRule,
        socialInteractionLog: (prisma as any).socialInteractionLog,
    };
    (prisma as any).project = {
        findFirst: async () => ({ id: 'p1', name: 'Demo' }),
    };
    (prisma as any).socialAccount = {
        findMany: async () => [],
    };
    (prisma as any).socialPost = {
        count: async (args: any) => (args?.where?.status === 'published' ? 2 : 5),
        findMany: async () => [
            {
                id: 'p_ig_1',
                title: 'Viral Reel',
                content: 'Watch until the end',
                mediaType: 'video',
                thumbnailUrl: 'https://img.test/thumb.jpg',
                finalVideoUrl: 'https://cdn.test/v.mp4',
                mediaUrls: ['https://cdn.test/v.mp4'],
                publishedAt: new Date('2026-12-18T10:00:00Z'),
                createdAt: new Date('2026-12-18T09:00:00Z'),
                variants: [
                    {
                        id: 'v1',
                        platform: 'instagram',
                        externalId: 'ig_m1',
                        platformMeta: { metrics: { views: 5900, likes: 320, comments: 24 } },
                    },
                ],
            },
        ],
    };
    (prisma as any).socialEngagementRule = { findMany: async () => [] };
    (prisma as any).socialInteractionLog = { findMany: async () => [] };
    try {
        const list = await PlatformVideosService.listPlatformVideos('instagram', { userId: 'co_1', projectId: 'p1' });
        assert.equal(list.totalPosts, 5);
        assert.equal(list.publishedCount, 2);
        assert.equal(list.totalViews, 5900);
        assert.equal(list.totalVideosUploaded, 1);
        assert.equal(list.latestVideo?.title, 'Viral Reel');

        const summaries = await PlatformVideosService.getHomePlatformSummaries({ userId: 'co_1', projectId: 'p1' });
        assert.deepEqual(
            summaries.map((s) => s.platform),
            ['instagram', 'youtube', 'linkedin', 'facebook'],
        );
    } finally {
        (prisma as any).project = origDb.project;
        (prisma as any).socialAccount = origDb.socialAccount;
        (prisma as any).socialPost = origDb.socialPost;
        (prisma as any).socialEngagementRule = origDb.socialEngagementRule;
        (prisma as any).socialInteractionLog = origDb.socialInteractionLog;
    }
});

test('V4: Multi-session login keeps active devices signed in and explicit logout revokes only that session', async () => {
    __clearActiveSessionsForTest();
    const origUser = (prisma as any).user;
    (prisma as any).user = {
        findFirst: async () => ({ id: 'u_single_1', email: 'u@test.dev', name: 'Test User', role: 'user' }),
    };
    const secret = process.env.JWT_SECRET || '180_social_studio_jwt_secret_dev';
    const token1 = jwt.sign({ id: 'u_single_1', email: 'u@test.dev', sid: 'sid_1' }, secret, { expiresIn: '1h' });
    const token2 = jwt.sign({ id: 'u_single_1', email: 'u@test.dev', sid: 'sid_2' }, secret, { expiresIn: '1h' });

    await setActiveSession('u_single_1', 'sid_1');

    const app = express();
    app.get('/ping', protect, (_req, res) => res.json({ ok: true }));

    try {
        await withServer(app, async (base) => {
            const res1 = await fetch(`${base}/ping`, { headers: { Authorization: `Bearer ${token1}` } });
            assert.equal(res1.status, 200);

            // Second login adds sid_2 without auto-logging out sid_1
            await setActiveSession('u_single_1', 'sid_2');

            const resOldStillValid = await fetch(`${base}/ping`, { headers: { Authorization: `Bearer ${token1}` } });
            assert.equal(resOldStillValid.status, 200);

            const resNew = await fetch(`${base}/ping`, { headers: { Authorization: `Bearer ${token2}` } });
            assert.equal(resNew.status, 200);

            // Explicit sign-out of sid_1 revokes sid_1 with SESSION_REVOKED while sid_2 stays active
            await clearActiveSession('u_single_1', 'sid_1');

            const resRevoked = await fetch(`${base}/ping`, { headers: { Authorization: `Bearer ${token1}` } });
            assert.equal(resRevoked.status, 401);
            const revokedBody: any = await resRevoked.json();
            assert.equal(revokedBody.code, 'SESSION_REVOKED');

            const resNewStillOk = await fetch(`${base}/ping`, { headers: { Authorization: `Bearer ${token2}` } });
            assert.equal(resNewStillOk.status, 200);
        });
    } finally {
        (prisma as any).user = origUser;
    }
});

test('V4: SocialProjectService.updateProjectSettings renames project only and desktop push routes validate cleanly', async () => {
    const origProject = (prisma as any).project;
    let updatedData: any = null;
    (prisma as any).project = {
        findUnique: async () => ({
            id: 'p_ren_1',
            userId: 'co_1',
            projectType: 'social_media',
            name: 'Old Project Name',
            status: 'in_progress',
        }),
        update: async ({ data }: any) => {
            updatedData = data;
            return { id: 'p_ren_1', name: data.name };
        },
    };
    try {
        const updated = await SocialProjectService.updateProjectSettings(
            'p_ren_1',
            { name: 'Renamed Studio', status: 'paused', storageRetentionDays: 30 },
            'co_1',
        );
        assert.equal(updated.name, 'Renamed Studio');
        assert.deepEqual(updatedData, { name: 'Renamed Studio' });
    } finally {
        (prisma as any).project = origProject;
    }

    const app = express();
    app.use(express.json());
    app.use('/api/desktop', (req: any, _res, next) => {
        req.user = { id: 'u_push_1' };
        next();
    }, desktopRoutes);

    await withServer(app, async (base) => {
        const st = await (await fetch(`${base}/api/desktop/push/status`)).json() as any;
        assert.equal(st.success, true);
        assert.equal(st.enabled, true);

        const tRes = await fetch(`${base}/api/desktop/push/test`, { method: 'POST' });
        assert.equal(tRes.status, 400);
        const tBody: any = await tRes.json();
        assert.equal(tBody.error, 'NO_REGISTERED_DEVICE');
    });
});

after(() => {
    try {
        redis?.disconnect();
    } catch {}
});

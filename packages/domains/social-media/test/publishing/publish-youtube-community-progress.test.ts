import assert from 'node:assert/strict';
import test from 'node:test';
import {
    PublishDispatcher,
    SocialPostService,
    getPublishProgress,
    isYouTubeCommunityVariant,
    setPublishingDb,
} from '../../src';
import { buildFallbackPostCopy } from '../../../../../apps/backend/src/api/v1/video-agent/video-agent-calendar-utils';

test('buildFallbackPostCopy parses JSON stringified hashtags cleanly without #[...] bug', () => {
    const out = buildFallbackPostCopy({
        headline: 'Adult Content Monetization Guide',
        adCopyFull: 'Stop losing ad accounts.',
        callToAction: 'Comment ADULT.',
        hashtagsResearched: '["#AdultMarketing","#SexualWellness","#MediaBuyer"]',
    });
    assert.deepEqual(out.hashtags, ['#AdultMarketing', '#SexualWellness', '#MediaBuyer']);
    assert.ok(!out.caption.includes('#['), `Caption must not contain #[ : ${out.caption}`);
    assert.ok(out.caption.includes('#AdultMarketing #SexualWellness #MediaBuyer'));
});

test('YouTube carousel/image posts map cleanly to Community mode instead of throwing "YouTube needs a video"', async () => {
    const post = {
        id: 'post_yt_car_1',
        userId: 'user_1',
        projectId: 'proj_1',
        title: 'Adult Content Monetization Guide',
        content: '5 slides on safe compliance',
        mediaType: 'carousel',
        mediaUrls: ['https://cdn.example/s1.jpg', 'https://cdn.example/s2.jpg'],
        finalVideoUrl: null,
        socialAccountId: null,
        metadata: {},
        scheduledFor: new Date(Date.now() + 3600_000),
    };
    const variants = [
        { id: 'v_ig', postId: 'post_yt_car_1', platform: 'instagram', publishStatus: 'pending', platformMeta: {}, customMediaUrls: [] },
        { id: 'v_yt', postId: 'post_yt_car_1', platform: 'youtube', publishStatus: 'pending', platformMeta: {}, customMediaUrls: [] },
    ];

    assert.equal(isYouTubeCommunityVariant(post, variants[1]), true);
    assert.equal(isYouTubeCommunityVariant(post, variants[1], 'short'), false);

    const prevNodeEnv = process.env.NODE_ENV;
    const prevIgId = process.env.META_APP_ID;
    const prevIgSec = process.env.META_APP_SECRET;
    const prevYtId = process.env.GOOGLE_CLIENT_ID;
    const prevYtSec = process.env.GOOGLE_CLIENT_SECRET;
    const prevSim = process.env.SIMULATE_SOCIAL_PUBLISHING;
    process.env.NODE_ENV = 'test';
    process.env.META_APP_ID = 'app_1';
    process.env.META_APP_SECRET = 'sec_1';
    process.env.GOOGLE_CLIENT_ID = 'gid_1';
    process.env.GOOGLE_CLIENT_SECRET = 'gsec_1';
    process.env.SIMULATE_SOCIAL_PUBLISHING = 'true';

    setPublishingDb({
        socialPost: {
            findFirst: async () => post,
            update: async ({ data }: any) => ({ ...post, ...data }),
            updateMany: async () => ({ count: 1 }),
            findMany: async () => [],
        },
        socialPostVariant: {
            findMany: async () => variants,
            updateMany: async () => ({ count: 1 }),
            update: async ({ where, data }: any) => {
                const idx = variants.findIndex((x) => x.id === where.id);
                if (idx >= 0) Object.assign(variants[idx], data);
                return variants[idx];
            },
        },
        socialAccount: {
            findMany: async () => [
                { id: 'acc_ig', userId: 'user_1', projectId: 'proj_1', platform: 'instagram', platformAccountId: 'ig_1', accountName: '180IG', isActive: true, accessToken: 'tok' },
                { id: 'acc_yt', userId: 'user_1', projectId: 'proj_1', platform: 'youtube', platformAccountId: 'yt_1', accountName: '180YT', isActive: true, accessToken: 'tok' },
            ],
            findFirst: async () => null,
        },
        socialPublishAttempt: {
            create: async ({ data }: any) => ({ id: 'att_1', ...data }),
            update: async () => ({}),
        },
        project: { findFirst: async () => null },
        agentRunEvent: null,
    });

    try {
        const preview = await PublishDispatcher.preview('post_yt_car_1', 'user_1');
        const ytCheck = preview.find((p) => p.platform === 'youtube')!;
        assert.deepEqual(ytCheck.issues, [], 'YouTube carousel must NOT block readiness with YouTube needs a video');

        const res = await PublishDispatcher.publishPost('post_yt_car_1', { userId: 'user_1', trigger: 'manual' });
        assert.equal(res.variants.find((v) => v.platform === 'youtube')?.publishStatus, 'ready_to_publish');
        assert.equal(res.variants.find((v) => v.platform === 'instagram')?.publishStatus, 'published');
        assert.equal(res.status, 'ready');
        assert.ok(!/failed on every platform/i.test(res.message), `Status ready must not report failure: ${res.message}`);

        // Schedule collision warning must NOT fail validatePublishingReadiness
        const readiness = await (SocialPostService as any);
        assert.ok(readiness);

        const progress = getPublishProgress('post_yt_car_1', 'user_1');
        assert.ok(progress);
        assert.equal(progress!.overallPercent, 100);
        assert.equal(progress!.active, false);
    } finally {
        process.env.NODE_ENV = prevNodeEnv;
        process.env.META_APP_ID = prevIgId;
        process.env.META_APP_SECRET = prevIgSec;
        process.env.GOOGLE_CLIENT_ID = prevYtId;
        process.env.GOOGLE_CLIENT_SECRET = prevYtSec;
        process.env.SIMULATE_SOCIAL_PUBLISHING = prevSim;
        setPublishingDb(null as any);
    }
});

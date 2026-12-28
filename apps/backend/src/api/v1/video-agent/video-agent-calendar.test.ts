import assert from 'node:assert/strict';
import { test } from 'node:test';
import {
    buildCalendarPieceRenderPrompt,
    buildFallbackPostCopy,
    computeCalendarTriggerSchedule,
    normalizePostingTime,
} from './video-agent-calendar-utils';

test('computes posting time and 30-min-earlier AI creation trigger across timezones', () => {
    // 18:30 Asia/Kolkata (UTC+05:30) == 13:00Z; 30 min lead == 12:30Z
    const res = computeCalendarTriggerSchedule({
        dateScheduled: '2026-12-26T00:00:00.000Z',
        postingTime: '18:30',
        timezone: 'Asia/Kolkata',
        leadMinutes: 30,
    });
    assert.equal(res.postingTime, '18:30');
    assert.equal(res.leadMinutes, 30);
    assert.equal(res.scheduledPostAt.toISOString(), '2026-12-26T13:00:00.000Z');
    assert.equal(res.triggerAt.toISOString(), '2026-12-26T12:30:00.000Z');

    // Lead clamps safely to [5, 240]
    const clamped = computeCalendarTriggerSchedule({
        dateScheduled: '2026-12-26T00:00:00.000Z',
        postingTime: '99:99',
        timezone: 'UTC',
        leadMinutes: 1,
    });
    assert.equal(clamped.postingTime, '23:59');
    assert.equal(clamped.leadMinutes, 5);
    assert.equal(normalizePostingTime('9:5'), '09:05');
});

test('extracts calendar script beats and fallback social caption & title cleanly', () => {
    const piece = {
        headline: 'Why Meta Ads Get Rejected in 2026',
        pillar: 'Paid Social',
        adCopyFull: 'Creative targeting drives 90% of ad delivery today.',
        callToAction: 'Comment META for the checklist.',
        hashtagsResearched: 'metaads, growthmarketing #performancemarketing',
        videoScriptOrHooks: JSON.stringify({
            spokenHook: 'Stop blaming the ad algorithm.',
            timedBeats: [
                { time: '0-5s', spoken: 'Your creative triggered the policy bot.', visual: 'Red scanner alert card' },
                { time: '5-20s', spoken: 'Here is how to fix it fast.', visual: 'Checklist diagram' },
            ],
        }),
    };

    const prompt = buildCalendarPieceRenderPrompt(piece, 45);
    assert.match(prompt, /45-second 2D animated video/);
    assert.match(prompt, /Stop blaming the ad algorithm/);
    assert.match(prompt, /Red scanner alert card/);
    assert.match(prompt, /Comment META/);

    const copy = buildFallbackPostCopy(piece);
    assert.equal(copy.title, 'Why Meta Ads Get Rejected in 2026');
    assert.ok(copy.caption.includes('Creative targeting drives 90%'));
    assert.ok(copy.caption.includes('#metaads'));
    assert.ok(copy.caption.includes('#growthmarketing'));
    assert.ok(copy.caption.includes('#performancemarketing'));
});

test('reconciles READY_TO_POST calendar automations when SocialPost transitions to published or failed', async () => {
    const { reconcileReadyToPostAutomations } = await import('./video-agent-calendar.service');

    const automations = new Map<string, any>([
        [
            'auto-pub',
            {
                id: 'auto-pub',
                userId: 'u_creator',
                calendarPieceId: 'piece-1',
                renderJobId: 'job-1',
                socialPostId: 'post-1',
                enabled: true,
                status: 'READY_TO_POST',
                targetPlatforms: ['instagram', 'youtube'],
                lastError: null,
            },
        ],
        [
            'auto-fail',
            {
                id: 'auto-fail',
                userId: 'u_creator',
                calendarPieceId: 'piece-2',
                renderJobId: 'job-2',
                socialPostId: 'post-2',
                enabled: true,
                status: 'READY_TO_POST',
                targetPlatforms: ['linkedin'],
                lastError: null,
            },
        ],
        [
            'auto-pending',
            {
                id: 'auto-pending',
                userId: 'u_creator',
                calendarPieceId: 'piece-3',
                renderJobId: 'job-3',
                socialPostId: 'post-3',
                enabled: true,
                status: 'READY_TO_POST',
                targetPlatforms: ['facebook'],
                lastError: null,
            },
        ],
    ]);

    const pieces = new Map<string, any>([
        ['piece-1', { id: 'piece-1', status: 'ready' }],
        ['piece-2', { id: 'piece-2', status: 'ready' }],
        ['piece-3', { id: 'piece-3', status: 'ready' }],
    ]);
    const notifications: any[] = [];
    const pushes: any[] = [];

    const fakeDb = {
        videoCalendarAutomation: {
            findMany: async () => [...automations.values()],
            update: async ({ where, data }: any) => {
                const row = automations.get(where.id);
                Object.assign(row, data);
                return row;
            },
        },
        socialPost: {
            findMany: async () => [
                { id: 'post-1', status: 'published', title: 'Hook Launch Video' },
                { id: 'post-2', status: 'failed', title: 'LinkedIn Deep Dive' },
                { id: 'post-3', status: 'approved', title: 'Still Waiting Until 18:00' },
            ],
        },
        socialPublishAttempt: {
            findFirst: async ({ where }: any) =>
                where.postId === 'post-2' ? { errorMessage: 'OAuth token revoked on LinkedIn' } : null,
        },
        calendarContentPiece: {
            update: async ({ where, data }: any) => {
                const p = pieces.get(where.id);
                Object.assign(p, data);
                return p;
            },
        },
        notification: {
            create: async ({ data }: any) => {
                notifications.push(data);
                return data;
            },
        },
    };

    const result = await reconcileReadyToPostAutomations({
        db: fakeDb,
        pushFn: async (opts: any) => {
            pushes.push(opts);
            return { sent: 1, failed: 0, targetDevices: 1 };
        },
    });

    assert.equal(result.reconciledPosted, 1);
    assert.equal(result.reconciledFailed, 1);
    assert.equal(automations.get('auto-pub').status, 'POSTED');
    assert.equal(automations.get('auto-pub').lastError, null);
    assert.equal(pieces.get('piece-1').status, 'published');
    assert.equal(automations.get('auto-fail').status, 'FAILED');
    assert.equal(automations.get('auto-fail').lastError, 'OAuth token revoked on LinkedIn');
    assert.equal(automations.get('auto-pending').status, 'READY_TO_POST');
    assert.equal(notifications.length, 2);
    assert.equal(pushes.length, 2);
    assert.equal(pushes[0].data.type, 'auto_post_published');
    assert.equal(pushes[1].data.type, 'auto_post_failed');
});

test('platform eligibility matrix blocks Instagram text-only and allows Facebook/LinkedIn/Video', async () => {
    const { evaluatePlatformEligibilityForAccounts } = await import('./video-agent-calendar-utils');
    const elig = evaluatePlatformEligibilityForAccounts([
        { id: 'a_ig', platform: 'instagram', accountName: 'IG', isActive: true, reauthRequired: false },
        { id: 'a_fb', platform: 'facebook', accountName: 'FB', isActive: true, reauthRequired: false },
        { id: 'a_li', platform: 'linkedin', accountName: 'LI', isActive: true, reauthRequired: false },
        { id: 'a_yt', platform: 'youtube', accountName: 'YT', isActive: true, reauthRequired: false },
    ]);
    const byId = Object.fromEntries(elig.map((e) => [e.accountId, e]));
    assert.equal(byId.a_ig.eligibleFor.text, false);
    assert.equal(byId.a_ig.eligibleFor.carousel, true);
    assert.equal(byId.a_ig.eligibleFor.video, true);
    assert.equal(byId.a_fb.eligibleFor.text, true);
    assert.equal(byId.a_li.eligibleFor.text, true);
    assert.equal(byId.a_li.eligibleFor.carousel, true);
    assert.equal(byId.a_yt.eligibleFor.text, false);
    assert.equal(byId.a_yt.eligibleFor.carousel, false);
    assert.equal(byId.a_yt.eligibleFor.video, true);
});

test('production engine prioritizes date ASC then Text -> Carousel -> Video, saves READY_TO_POST early, and handles delayed overruns & duplicate publish safely', async () => {
    const {
        scheduleCalendarAi2dBatch,
        producePendingCalendarItems,
        publishDueCalendarPosts,
    } = await import('./video-agent-calendar.service');

    let now = new Date('2026-12-25T10:00:00.000Z');
    const futureDay = new Date('2026-12-27T00:00:00.000Z');

    const pieces = [
        {
            id: 'p_vid',
            calendarId: 'cal_1',
            userId: 'u_1',
            dateScheduled: futureDay,
            contentType: 'Video',
            headline: 'Launch Reel',
            adCopyFull: 'Motion reel summary',
            videoScriptOrHooks: 'Hook script',
            updatedAt: now,
        },
        {
            id: 'p_txt',
            calendarId: 'cal_1',
            userId: 'u_1',
            dateScheduled: futureDay,
            contentType: 'Text Post',
            headline: 'Launch Manifesto',
            adCopyFull: 'Full detailed text post body ready for LinkedIn and Facebook.',
            updatedAt: now,
        },
    ];

    const automations = new Map<string, any>();
    const posts = new Map<string, any>();
    const variants: any[] = [];
    const notifications: any[] = [];
    const renderCalls: string[] = [];
    const publishCalls: string[] = [];

    const fakeDb: any = {
        contentCalendar: {
            findFirst: async () => ({ id: 'cal_1', projectId: 'proj_1', metadata: { timezone: 'UTC' } }),
        },
        calendarContentPiece: {
            findMany: async () => pieces,
            update: async ({ where, data }: any) => {
                const found = pieces.find((p) => p.id === where.id);
                if (found) Object.assign(found, data);
                return found;
            },
        },
        userVideoAgentAccount: {
            findFirst: async () => ({
                id: 'acc_agy',
                userId: 'u_1',
                provider: 'ANTIGRAVITY',
                status: 'CONNECTED',
                isDefault: true,
                quotaExhaustedAt: null,
                quotaResetAt: null,
            }),
        },
        socialAccount: {
            findMany: async () => [
                { id: 'sa_ig', platform: 'instagram', accountName: 'IG', isActive: true, reauthRequired: false },
                { id: 'sa_li', platform: 'linkedin', accountName: 'LI', isActive: true, reauthRequired: false },
            ],
        },
        videoCalendarAutomation: {
            upsert: async ({ where, create, update }: any) => {
                const existing = [...automations.values()].find((r) => r.calendarPieceId === where.calendarPieceId);
                if (existing) {
                    Object.assign(existing, update);
                    return existing;
                }
                const row = { id: `auto_${automations.size + 1}`, createdAt: now, ...create };
                automations.set(row.id, row);
                return row;
            },
            findMany: async ({ where }: any) => {
                let rows = [...automations.values()];
                if (where?.status === 'SCHEDULED') rows = rows.filter((r) => r.status === 'SCHEDULED');
                else if (where?.status === 'READY_TO_POST') rows = rows.filter((r) => r.status === 'READY_TO_POST');
                else if (where?.status?.in) rows = rows.filter((r) => where.status.in.includes(r.status));
                if (where?.delayedNotifiedAt === null) rows = rows.filter((r) => r.delayedNotifiedAt == null);
                if (where?.scheduledPostAt?.lte) {
                    rows = rows.filter((r) => new Date(r.scheduledPostAt) <= new Date(where.scheduledPostAt.lte));
                }
                if (where?.scheduledPostAt?.gt) {
                    rows = rows.filter((r) => new Date(r.scheduledPostAt) > new Date(where.scheduledPostAt.gt));
                }
                rows.sort((a, b) => a.priorityOrder - b.priorityOrder);
                return rows.map((r) => ({ ...r, calendarPiece: pieces.find((p) => p.id === r.calendarPieceId) }));
            },
            update: async ({ where, data }: any) => {
                const row = automations.get(where.id);
                if (data.publishAttemptCount?.increment) {
                    row.publishAttemptCount = (row.publishAttemptCount || 0) + data.publishAttemptCount.increment;
                }
                Object.assign(row, { ...data, publishAttemptCount: row.publishAttemptCount });
                return row;
            },
            updateMany: async ({ where, data }: any) => {
                const row = automations.get(where.id);
                if (!row || (where.status && row.status !== where.status)) return { count: 0 };
                if (data.publishAttemptCount?.increment) {
                    row.publishAttemptCount = (row.publishAttemptCount || 0) + data.publishAttemptCount.increment;
                }
                Object.assign(row, { ...data, publishAttemptCount: row.publishAttemptCount });
                return { count: 1 };
            },
        },
        videoRenderJob: {
            count: async () => 0,
        },
        socialPost: {
            findFirst: async ({ where }: any) => {
                const cid = where?.OR?.find((o: any) => o.calendarPieceId)?.calendarPieceId;
                return [...posts.values()].find((p) => p.calendarPieceId === cid) || null;
            },
            findUnique: async ({ where }: any) => posts.get(where.id) || null,
            create: async ({ data }: any) => {
                const p = { id: `post_${posts.size + 1}`, ...data };
                posts.set(p.id, p);
                return p;
            },
            update: async ({ where, data }: any) => {
                const p = posts.get(where.id);
                Object.assign(p, data);
                return p;
            },
        },
        socialPostVariant: {
            deleteMany: async () => {},
            create: async ({ data }: any) => variants.push(data),
        },
        notification: {
            create: async ({ data }: any) => {
                notifications.push(data);
                return data;
            },
        },
    };

    const scheduled = await scheduleCalendarAi2dBatch(
        {
            userId: 'u_1',
            calendarId: 'cal_1',
            calendarPieceIds: ['p_vid', 'p_txt'],
            provider: 'ANTIGRAVITY',
            postingTime: '18:00',
            timezone: 'UTC',
            socialAccountIds: ['sa_ig', 'sa_li'],
        },
        { db: fakeDb, now: () => now }
    );
    assert.equal(scheduled.automations.length, 2);
    const txtAuto = scheduled.automations.find((a) => a.contentType === 'text');
    const vidAuto = scheduled.automations.find((a) => a.contentType === 'video');
    assert.ok(txtAuto);
    assert.ok(vidAuto);
    // Instagram must be excluded from Text Post automatically while included for Video
    assert.deepEqual(txtAuto.targetPlatforms, ['linkedin']);
    assert.deepEqual(vidAuto.targetPlatforms, ['instagram', 'linkedin']);

    // Run background production well before posting time
    const prod = await producePendingCalendarItems({
        db: fakeDb,
        now: () => now,
        createRenderJobFn: async (params: any) => {
            renderCalls.push(String(params.calendarPieceId));
            return { id: 'rjob_1' } as any;
        },
    });
    assert.equal(prod.producedText, 1);
    assert.equal(prod.queuedVideo, 1);
    assert.equal(automations.get(txtAuto.id).status, 'READY_TO_POST'); // Never published before schedule
    assert.equal(automations.get(vidAuto.id).status, 'RENDERING');
    assert.deepEqual(renderCalls, ['p_vid']);

    // Publishing before posting time must dispatch NOTHING
    const earlyPub = await publishDueCalendarPosts({
        db: fakeDb,
        now: () => now,
        publishFn: async (id) => {
            publishCalls.push(id);
            return { status: 'published', publishedLinks: {} };
        },
    });
    assert.equal(earlyPub.published, 0);
    assert.equal(publishCalls.length, 0);

    // Advance clock to posting time: Text publishes cleanly, Video (still RENDERING) gets DELAYED notification
    now = new Date('2026-12-27T18:01:00.000Z');
    const duePub = await publishDueCalendarPosts({
        db: fakeDb,
        now: () => now,
        pushFn: async () => ({ sent: 1, failed: 0, targetDevices: 1 }),
        publishFn: async (id) => {
            publishCalls.push(id);
            posts.get(id).status = 'published';
            return { status: 'published', publishedLinks: { linkedin: 'https://linkedin.com/post/1' } };
        },
    });
    assert.equal(duePub.published, 1);
    assert.equal(duePub.delayed, 1);
    assert.equal(automations.get(txtAuto.id).status, 'POSTED');
    assert.ok(automations.get(vidAuto.id).delayedNotifiedAt);
    assert.equal(publishCalls.length, 1);
});

test('producePendingCalendarItems pauses automation without burning AI compute when creator subscription expired', async () => {
    const { producePendingCalendarItems } = await import('./video-agent-calendar.service');
    const now = new Date('2026-12-25T10:00:00.000Z');
    const row = {
        id: 'auto_exp_1',
        userId: 'u_expired',
        calendarId: 'cal_1',
        calendarPieceId: 'p_1',
        enabled: true,
        contentType: 'video',
        priorityOrder: 3,
        provider: 'ANTIGRAVITY',
        socialAccountIds: { instagram: 'sa_ig' },
        scheduledPostAt: new Date('2026-12-27T18:00:00.000Z'),
        triggerAt: new Date('2026-12-27T18:00:00.000Z'),
        status: 'SCHEDULED',
        calendarPiece: { id: 'p_1', headline: 'Test', updatedAt: now },
    };

    let renderCalled = false;
    const fakeDb: any = {
        videoCalendarAutomation: {
            findMany: async ({ where }: any) => (where?.status === 'SCHEDULED' ? [row] : []),
            updateMany: async () => ({ count: 1 }),
            update: async ({ data }: any) => Object.assign(row, data),
        },
    };

    const res = await producePendingCalendarItems({
        db: fakeDb,
        now: () => now,
        checkBillingFn: async () => ({ canAccess: false, message: 'Subscription expired' }),
        createRenderJobFn: async () => {
            renderCalled = true;
            return { id: 'should_not_run' } as any;
        },
    });

    assert.equal(res.billingPaused, 1);
    assert.equal(row.status, 'PAUSED_BILLING');
    assert.equal(renderCalled, false);
});

test('producePendingCalendarItems attaches Decider toolPlan, inputMode, and auto-selected skills to render jobs', async () => {
    const { producePendingCalendarItems } = await import('./video-agent-calendar.service');
    const now = new Date('2026-12-27T11:30:00.000Z');
    const piece = {
        id: 'p_decider',
        contentType: 'video',
        headline: 'SaaS Dashboard Launch Walkthrough',
        adCopyFull: 'Stop guessing retention drops. Use automated hook callouts.',
        callToAction: 'Comment LAUNCH',
        rawMediaUrls: [],
        videoScriptOrHooks: JSON.stringify({
            spokenHook: 'Stop losing 80% of viewers in the first 3 seconds.',
            timedBeats: [{ time: '0-5s', spoken: 'Watch this metric surge 10X.', visual: 'SaaS dashboard card' }],
        }),
    };
    const row = {
        id: 'auto_decider_1',
        userId: 'u_dec',
        projectId: 'proj_1',
        calendarId: 'cal_1',
        calendarPieceId: piece.id,
        enabled: true,
        contentType: 'video',
        priorityOrder: 3,
        provider: 'ANTIGRAVITY',
        durationSec: 45,
        aspectRatio: '9:16',
        voiceMode: 'ai_voice',
        voiceId: 'ryan',
        socialAccountIds: { instagram: 'sa_ig' },
        scheduledPostAt: new Date('2026-12-27T12:00:00.000Z'),
        triggerAt: new Date('2026-12-27T11:25:00.000Z'),
        status: 'SCHEDULED',
        calendarPiece: piece,
    };

    const capturedJobs: any[] = [];
    const fakeDb: any = {
        videoCalendarAutomation: {
            findMany: async ({ where }: any) => (where?.status === 'SCHEDULED' ? [row] : []),
            updateMany: async () => ({ count: 1 }),
            update: async ({ data }: any) => Object.assign(row, data),
        },
        socialAccount: {
            findMany: async () => [{ id: 'sa_ig' }],
        },
        videoRenderJob: {
            count: async () => 0,
        },
        userVideoAgentAccount: {
            findFirst: async () => ({
                id: 'acc_1',
                provider: 'ANTIGRAVITY',
                status: 'CONNECTED',
                quotaExhaustedAt: null,
                quotaResetAt: null,
                lastQuotaMessage: null,
            }),
        },
        appNotification: {
            create: async () => ({}),
        },
    };

    const res = await producePendingCalendarItems({
        db: fakeDb,
        now: () => now,
        checkBillingFn: async () => ({ canAccess: true }),
        createRenderJobFn: async (params: any) => {
            capturedJobs.push(params);
            return { id: 'rjob_decider' } as any;
        },
    });

    assert.equal(res.queuedVideo, 1);
    assert.equal(capturedJobs.length, 1);
    const ins = capturedJobs[0].instructions;
    assert.equal(ins.inputMode, 'script');
    assert.ok(ins.toolPlan && Array.isArray(ins.toolPlan.selectedTools));
    assert.ok(ins.toolPlan.selectedTools.includes('remotion'));
    assert.ok(ins.toolPlan.selectedTools.includes('shortcraft'));
    assert.ok(Array.isArray(ins.selectedSkills) && ins.selectedSkills.length > 0);
});

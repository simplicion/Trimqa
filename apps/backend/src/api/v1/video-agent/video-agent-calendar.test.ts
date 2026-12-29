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

test('completed calendar video syncs pieceUpdatedAt + sourceDigest so subsequent scheduler ticks NEVER rebuild 4-5 times', async () => {
    const {
        producePendingCalendarItems,
        handleCalendarVideoOutcome,
    } = await import('./video-agent-calendar.service');

    let now = new Date('2026-12-28T09:00:00.000Z');
    const futurePostAt = new Date('2026-12-30T18:00:00.000Z');
    const piece: any = {
        id: 'piece_no_loop',
        userId: 'u_loop',
        contentType: 'Video',
        headline: '180 Traffic Director Daily Automation',
        adCopyFull: 'Stop wasting time editing manually.',
        videoScriptOrHooks: JSON.stringify({ spokenHook: 'One video per piece only!' }),
        rawMediaUrls: [],
        finalVideoUrl: null,
        status: 'planned',
        updatedAt: new Date('2026-12-28T08:00:00.000Z'),
    };
    const row: any = {
        id: 'auto_no_loop',
        userId: 'u_loop',
        projectId: 'proj_traffic',
        calendarId: 'cal_traffic',
        calendarPieceId: piece.id,
        enabled: true,
        contentType: 'video',
        priorityOrder: 3,
        provider: 'ANTIGRAVITY',
        socialAccountIds: { instagram: 'sa_ig' },
        targetPlatforms: ['instagram'],
        scheduledPostAt: futurePostAt,
        triggerAt: new Date('2026-12-28T08:30:00.000Z'),
        status: 'SCHEDULED',
        delayedPolicy: 'notify_hold',
        pieceUpdatedAt: piece.updatedAt,
        assetsPayload: {},
        calendarPiece: piece,
    };

    const jobs: any[] = [];
    const fakeDb: any = {
        videoCalendarAutomation: {
            findMany: async ({ where }: any) => {
                if (where?.status === 'PAUSED_QUOTA') return row.status === 'PAUSED_QUOTA' ? [row] : [];
                if (where?.status?.in) return where.status.in.includes(row.status) ? [row] : [];
                if (where?.status === 'SCHEDULED') return row.status === 'SCHEDULED' ? [row] : [];
                return [];
            },
            findFirst: async ({ where }: any) => (where.calendarPieceId === piece.id ? row : null),
            updateMany: async ({ where, data }: any) => {
                if (where.id === row.id && row.status === where.status) {
                    Object.assign(row, data);
                    return { count: 1 };
                }
                return { count: 0 };
            },
            update: async ({ where, data }: any) => {
                if (where.id === row.id) Object.assign(row, data);
                return row;
            },
        },
        calendarContentPiece: {
            update: async ({ data }: any) => {
                Object.assign(piece, data, { updatedAt: new Date(now.getTime() + 5000) });
                return piece;
            },
        },
        socialPost: {
            findFirst: async () => null,
            create: async ({ data }: any) => ({ id: 'sp_no_loop', ...data }),
            update: async ({ where, data }: any) => ({ id: where.id, ...data }),
        },
        socialPostVariant: {
            deleteMany: async () => ({ count: 0 }),
            create: async ({ data }: any) => data,
        },
        socialAccount: {
            findMany: async () => [{ id: 'sa_ig', platform: 'instagram', isActive: true, reauthRequired: false }],
        },
        userVideoAgentAccount: {
            findFirst: async () => ({
                id: 'acc_agy',
                provider: 'ANTIGRAVITY',
                status: 'CONNECTED',
                quotaExhaustedAt: null,
                quotaResetAt: null,
            }),
        },
        videoRenderJob: {
            count: async () => jobs.filter((j) => j.status === 'QUEUED' || j.status === 'RENDERING').length,
            findFirst: async ({ where }: any) => {
                const match = jobs.find(
                    (j) =>
                        j.userId === where.userId &&
                        j.calendarPieceId === where.calendarPieceId &&
                        (!where.status?.in || where.status.in.includes(j.status))
                );
                return match || null;
            },
        },
        notification: { create: async () => ({}) },
    };

    const p1 = await producePendingCalendarItems({
        db: fakeDb,
        now: () => now,
        checkBillingFn: async () => ({ canAccess: true }),
        createRenderJobFn: async (params: any) => {
            const created = { id: `job_${jobs.length + 1}`, status: 'QUEUED', ...params };
            jobs.push(created);
            return created as any;
        },
    });
    assert.equal(p1.queuedVideo, 1);
    assert.equal(jobs.length, 1);

    // Worker completes the video and updates calendarPiece.finalVideoUrl (+ bumps updatedAt!)
    now = new Date('2026-12-28T09:05:00.000Z');
    jobs[0].status = 'COMPLETED';
    jobs[0].outputVideoUrl = 'https://cdn.trimqa.test/video1.mp4';
    await handleCalendarVideoOutcome(
        {
            id: jobs[0].id,
            userId: 'u_loop',
            projectId: 'proj_traffic',
            calendarPieceId: piece.id,
            status: 'COMPLETED',
            outputVideoUrl: jobs[0].outputVideoUrl,
        },
        { db: fakeDb, now: () => now, pushFn: async () => ({ sent: 1 } as any) }
    );
    assert.equal(row.status, 'READY_TO_POST');
    assert.equal(new Date(row.pieceUpdatedAt).getTime(), piece.updatedAt.getTime());

    // Simulate 5 subsequent 30-second scheduler ticks — MUST NOT reset or queue duplicate renders!
    for (let tick = 1; tick <= 5; tick++) {
        now = new Date(now.getTime() + 30_000);
        const res = await producePendingCalendarItems({
            db: fakeDb,
            now: () => now,
            checkBillingFn: async () => ({ canAccess: true }),
            createRenderJobFn: async (params: any) => {
                const created = { id: `job_${jobs.length + 1}`, status: 'QUEUED', ...params };
                jobs.push(created);
                return created as any;
            },
        });
        assert.equal(res.reconciledEdits, 0);
        assert.equal(res.queuedVideo, 0);
        assert.equal(jobs.length, 1, `tick ${tick} must never build a duplicate video`);
        assert.equal(row.status, 'READY_TO_POST');
    }
});

test('30-day automation retries failed Day 2 three times, skips cleanly without blocking Day 3, notifies user, and supports Retry', async () => {
    const {
        producePendingCalendarItems,
        handleCalendarVideoOutcome,
        retryCalendarAutomation,
    } = await import('./video-agent-calendar.service');

    let now = new Date('2026-12-28T10:00:00.000Z');
    const pieces = new Map<string, any>([
        ['piece_day2', { id: 'piece_day2', contentType: 'Video', headline: 'Day 2 Video', status: 'planned', updatedAt: now }],
        ['piece_day3', { id: 'piece_day3', contentType: 'Video', headline: 'Day 3 Video', status: 'planned', updatedAt: now }],
    ]);
    const automations = new Map<string, any>([
        [
            'auto_day2',
            {
                id: 'auto_day2',
                userId: 'u_30d',
                projectId: 'proj_1',
                calendarId: 'cal_30d',
                calendarPieceId: 'piece_day2',
                enabled: true,
                contentType: 'video',
                priorityOrder: 3,
                provider: 'ANTIGRAVITY',
                socialAccountIds: { instagram: 'sa_ig' },
                targetPlatforms: ['instagram'],
                scheduledPostAt: new Date('2026-12-29T18:00:00.000Z'),
                triggerAt: new Date('2026-12-28T10:00:00.000Z'),
                status: 'SCHEDULED',
                generationRetryCount: 0,
                calendarPiece: pieces.get('piece_day2'),
            },
        ],
        [
            'auto_day3',
            {
                id: 'auto_day3',
                userId: 'u_30d',
                projectId: 'proj_1',
                calendarId: 'cal_30d',
                calendarPieceId: 'piece_day3',
                enabled: true,
                contentType: 'video',
                priorityOrder: 3,
                provider: 'ANTIGRAVITY',
                socialAccountIds: { instagram: 'sa_ig' },
                targetPlatforms: ['instagram'],
                scheduledPostAt: new Date('2026-12-30T18:00:00.000Z'),
                triggerAt: new Date('2026-12-28T10:00:00.000Z'),
                status: 'SCHEDULED',
                generationRetryCount: 0,
                calendarPiece: pieces.get('piece_day3'),
            },
        ],
    ]);
    const notifications: any[] = [];
    const jobs: any[] = [];

    const fakeDb: any = {
        videoCalendarAutomation: {
            findMany: async ({ where }: any) => {
                if (where?.status === 'PAUSED_QUOTA') return [...automations.values()].filter((r) => r.status === 'PAUSED_QUOTA');
                if (where?.status === 'SCHEDULED') return [...automations.values()].filter((r) => r.status === 'SCHEDULED');
                return [];
            },
            findFirst: async ({ where }: any) => {
                if (where.id) return automations.get(where.id) || null;
                if (where.calendarPieceId) return [...automations.values()].find((r) => r.calendarPieceId === where.calendarPieceId) || null;
                return null;
            },
            updateMany: async ({ where, data }: any) => {
                const r = automations.get(where.id);
                if (r && r.status === where.status) {
                    Object.assign(r, data);
                    return { count: 1 };
                }
                return { count: 0 };
            },
            update: async ({ where, data }: any) => {
                const r = automations.get(where.id);
                if (r) Object.assign(r, data);
                return r;
            },
        },
        calendarContentPiece: {
            update: async ({ where, data }: any) => {
                const p = pieces.get(where.id);
                if (p) Object.assign(p, data);
                return p;
            },
        },
        socialPost: {
            findFirst: async () => null,
            create: async ({ data }: any) => ({ id: 'sp_day3', ...data }),
            update: async ({ where, data }: any) => ({ id: where.id, ...data }),
        },
        socialPostVariant: {
            deleteMany: async () => ({ count: 0 }),
            create: async ({ data }: any) => data,
        },
        socialAccount: {
            findMany: async () => [{ id: 'sa_ig', platform: 'instagram', isActive: true, reauthRequired: false }],
        },
        userVideoAgentAccount: {
            findFirst: async () => ({
                id: 'acc_agy',
                provider: 'ANTIGRAVITY',
                status: 'CONNECTED',
                quotaExhaustedAt: null,
                quotaResetAt: null,
            }),
        },
        videoRenderJob: {
            count: async () => 0,
            findFirst: async () => null,
        },
        notification: {
            create: async ({ data }: any) => {
                notifications.push(data);
                return data;
            },
        },
    };

    const createJob = async (params: any) => {
        const j = { id: `job_${params.calendarPieceId}_${jobs.length + 1}`, status: 'QUEUED', ...params };
        jobs.push(j);
        return j as any;
    };

    // Initial tick queues both Day 2 and Day 3
    const t1 = await producePendingCalendarItems({ db: fakeDb, now: () => now, checkBillingFn: async () => ({ canAccess: true }), createRenderJobFn: createJob, pushFn: async () => ({ sent: 1 } as any) });
    assert.equal(t1.queuedVideo, 2);
    assert.equal(automations.get('auto_day2').status, 'RENDERING');
    assert.equal(automations.get('auto_day3').status, 'RENDERING');

    // Day 3 succeeds! Day 2 fails attempt 1 -> schedules retry 1/3
    await handleCalendarVideoOutcome({ id: 'job_d3', userId: 'u_30d', calendarPieceId: 'piece_day3', status: 'COMPLETED', outputVideoUrl: 'https://cdn.trimqa.test/d3.mp4' }, { db: fakeDb, now: () => now, pushFn: async () => ({ sent: 1 } as any) });
    await handleCalendarVideoOutcome({ id: 'job_d2_1', userId: 'u_30d', calendarPieceId: 'piece_day2', status: 'FAILED', errorMessage: 'Transient network reset' }, { db: fakeDb, now: () => now, pushFn: async () => ({ sent: 1 } as any) });
    assert.equal(automations.get('auto_day3').status, 'READY_TO_POST');
    assert.equal(automations.get('auto_day2').status, 'SCHEDULED');
    assert.equal(automations.get('auto_day2').generationRetryCount, 1);

    // Fails attempt 2 (after 1m backoff) -> schedules retry 2/3
    now = new Date(now.getTime() + 2 * 60_000);
    await handleCalendarVideoOutcome({ id: 'job_d2_2', userId: 'u_30d', calendarPieceId: 'piece_day2', status: 'FAILED', errorMessage: 'Credit limit exceeded' }, { db: fakeDb, now: () => now, pushFn: async () => ({ sent: 1 } as any) });
    assert.equal(automations.get('auto_day2').status, 'SCHEDULED');
    assert.equal(automations.get('auto_day2').generationRetryCount, 2);

    // Fails attempt 3 -> SKIPPED, Day 2 marked failed, user notified with Retry link
    await handleCalendarVideoOutcome({ id: 'job_d2_3', userId: 'u_30d', calendarPieceId: 'piece_day2', status: 'FAILED', errorCode: 'AGENT_QUOTA_REACHED', errorMessage: 'Credit limit exceeded' }, { db: fakeDb, now: () => now, pushFn: async () => ({ sent: 1 } as any) });
    assert.equal(automations.get('auto_day2').status, 'SKIPPED');
    assert.equal(automations.get('auto_day2').generationRetryCount, 3);
    assert.equal(pieces.get('piece_day2').status, 'failed');
    const skipNotif = notifications.find((n) => n.type === 'automation_item_skipped');
    assert.ok(skipNotif, 'must emit notification with retry link when item skipped after 3 tries');
    assert.match(skipNotif.link, /retryAutomationId=auto_day2/);

    // Subsequent tick ignores SKIPPED row cleanly
    const tSkip = await producePendingCalendarItems({ db: fakeDb, now: () => now, checkBillingFn: async () => ({ canAccess: true }), createRenderJobFn: createJob, pushFn: async () => ({ sent: 1 } as any) });
    assert.equal(tSkip.queuedVideo, 0);

    // User clicks Retry -> resets generationRetryCount to 0 and restarts cleanly
    const retryOut = await retryCalendarAutomation({ userId: 'u_30d', automationId: 'auto_day2' }, { db: fakeDb, now: () => now, createRenderJobFn: createJob, pushFn: async () => ({ sent: 1 } as any) });
    assert.equal(retryOut.queued, true);
    assert.equal(automations.get('auto_day2').generationRetryCount, 0);
    assert.equal(automations.get('auto_day2').status, 'RENDERING');
});

test('createRenderJob enforces strict create-once validation (blocks duplicate active/completed, allows edit or delete->recreate)', async () => {
    const { prisma } = await import('@workspace/db');
    const origJob = (prisma as any).videoRenderJob;
    const origAcc = (prisma as any).userVideoAgentAccount;
    const origUser = (prisma as any).user;
    const origProj = (prisma as any).project;
    const origMedia = (prisma as any).studioMediaAsset;
    const origStyle = (prisma as any).videoAgentStyle;
    const origPiece = (prisma as any).calendarContentPiece;
    const origAuto = (prisma as any).videoCalendarAutomation;

    const storedJobs: any[] = [];
    (prisma as any).videoRenderJob = {
        count: async () => 0,
        findFirst: async ({ where }: any) => {
            return (
                storedJobs.find((j) => {
                    if (where.id && j.id !== where.id) return false;
                    if (where.userId && j.userId !== where.userId) return false;
                    if (where.calendarPieceId && j.calendarPieceId !== where.calendarPieceId) return false;
                    if (where.parentJobId !== undefined && j.parentJobId !== where.parentJobId) return false;
                    if (where.status?.in && !where.status.in.includes(j.status)) return false;
                    return true;
                }) || null
            );
        },
        findMany: async ({ where }: any) =>
            storedJobs.filter((j) => (!where.status?.in || where.status.in.includes(j.status)) && j.userId === where.userId),
        create: async ({ data }: any) => {
            const job = { id: `vrj_${storedJobs.length + 1}`, ...data, createdAt: new Date() };
            storedJobs.push(job);
            return job;
        },
        delete: async ({ where }: any) => {
            const idx = storedJobs.findIndex((j) => j.id === where.id);
            if (idx >= 0) storedJobs.splice(idx, 1);
            return {};
        },
    };
    (prisma as any).userVideoAgentAccount = {
        findMany: async () => [{ id: 'acc_1', provider: 'ANTIGRAVITY', status: 'CONNECTED', isDefault: true, priorityOrder: 1 }],
        findFirst: async () => ({ id: 'acc_1', provider: 'ANTIGRAVITY', status: 'CONNECTED', isDefault: true }),
    };
    (prisma as any).user = { findUnique: async () => null };
    (prisma as any).project = { findMany: async () => [] };
    (prisma as any).studioMediaAsset = { findMany: async () => [] };
    (prisma as any).videoAgentStyle = { findFirst: async () => null };
    (prisma as any).calendarContentPiece = { updateMany: async () => ({ count: 0 }) };
    (prisma as any).videoCalendarAutomation = { updateMany: async () => ({ count: 0 }) };

    try {
        const { createRenderJob, deleteUserRenderJob, VideoAgentError } = await import('./video-agent.service');
        // 1. First create succeeds
        const first = await createRenderJob({
            userId: 'u_once',
            provider: 'ANTIGRAVITY',
            prompt: 'Animate clean product launch showcase for mobile',
            calendarPieceId: 'cp_unique_1',
        });
        assert.equal(first.calendarPieceId, 'cp_unique_1');

        // 2. Duplicate create for same calendarPieceId is rejected with 409 VIDEO_ALREADY_EXISTS
        await assert.rejects(
            () =>
                createRenderJob({
                    userId: 'u_once',
                    provider: 'ANTIGRAVITY',
                    prompt: 'Animate clean product launch showcase for mobile',
                    calendarPieceId: 'cp_unique_1',
                }),
            (err: any) => err instanceof VideoAgentError && err.statusCode === 409 && err.code === 'VIDEO_ALREADY_EXISTS'
        );

        // 3. Duplicate manual prompt (without calendarPieceId) is also rejected
        await createRenderJob({
            userId: 'u_once',
            provider: 'ANTIGRAVITY',
            prompt: 'Create a 2D motion explainer for tax saving tips',
        });
        await assert.rejects(
            () =>
                createRenderJob({
                    userId: 'u_once',
                    provider: 'ANTIGRAVITY',
                    prompt: 'Create a 2D motion explainer for tax saving tips',
                }),
            (err: any) => err instanceof VideoAgentError && err.statusCode === 409 && err.code === 'VIDEO_ALREADY_EXISTS'
        );

        // 4. Editing via parentJobId is allowed even when COMPLETED
        storedJobs[0].status = 'COMPLETED';
        const rev = await createRenderJob({
            userId: 'u_once',
            provider: 'ANTIGRAVITY',
            prompt: 'Change hook text to gold and speed up intro captions',
            calendarPieceId: 'cp_unique_1',
            parentJobId: first.id,
        });
        assert.equal(rev.parentJobId, first.id);

        // 5. After deleting jobs for cp_unique_1, recreating same video succeeds cleanly
        const remainingManual = storedJobs.filter((j) => j.calendarPieceId !== 'cp_unique_1');
        storedJobs.splice(0, storedJobs.length, { ...storedJobs[0], id: first.id, userId: 'u_once', status: 'COMPLETED' }, ...remainingManual);
        await deleteUserRenderJob({ userId: 'u_once', jobId: first.id });
        const recreated = await createRenderJob({
            userId: 'u_once',
            provider: 'ANTIGRAVITY',
            prompt: 'Animate clean product launch showcase for mobile',
            calendarPieceId: 'cp_unique_1',
        });
        assert.equal(recreated.calendarPieceId, 'cp_unique_1');
    } finally {
        (prisma as any).videoRenderJob = origJob;
        (prisma as any).userVideoAgentAccount = origAcc;
        (prisma as any).user = origUser;
        (prisma as any).project = origProj;
        (prisma as any).studioMediaAsset = origMedia;
        (prisma as any).videoAgentStyle = origStyle;
        (prisma as any).calendarContentPiece = origPiece;
        (prisma as any).videoCalendarAutomation = origAuto;
    }
});

test('ContentAutomationRunner retries failing slot 3 times, then skips without blocking subsequent slots and notifies', async () => {
    const { ContentAutomationRunner } = await import('@workspace/social-media');
    let now = new Date('2026-12-28T09:00:00.000Z');
    const createdPosts: any[] = [];
    const notifications: any[] = [];
    const profile: any = {
        id: 'bv_1',
        userId: 'u_ca',
        projectId: 'proj_ca',
        project: { id: 'proj_ca', deletedAt: null, socialSettings: { defaultTimezone: 'UTC' }, createdById: 'u_ca' },
        metadata: {
            contentAutomation: {
                enabled: true,
                timezone: 'UTC',
                daysOfWeek: [1, 2, 3, 4, 5, 6, 0],
                maxAutoPostsPerDay: 5,
                sourceMode: 'calendar_or_generate',
                carousel: { enabled: false, times: [], platforms: [] },
                textPost: { enabled: true, times: ['09:00', '09:05'], platforms: ['linkedin'], accountIds: {} },
            },
        },
    };
    const fakeDb: any = {
        brandVoiceProfile: {
            findMany: async () => [profile],
            update: async ({ data }: any) => {
                profile.metadata = data.metadata;
                return profile;
            },
        },
        socialPost: {
            findMany: async () => createdPosts,
        },
        calendarContentPiece: {
            findMany: async () => [],
        },
        notification: {
            create: async ({ data }: any) => {
                notifications.push(data);
                return data;
            },
        },
    };

    const runner = new ContentAutomationRunner({ db: fakeDb, now: () => now });
    let execCallsFor0900 = 0;
    (runner as any).executeSlot = async (params: any) => {
        if (params.slotTime === '09:00') {
            execCallsFor0900++;
            throw new Error('Provider rate limit');
        }
        const post = { id: `sp_${params.slotTime}`, status: 'scheduled', metadata: { source: 'content_automation', automationSlotKey: params.slotKey }, createdAt: now };
        createdPosts.push(post);
        return { post, mediaUrls: [], pieceId: null };
    };

    // Attempt 1 (09:00 fails -> sets retry 1; 09:05 STILL runs cleanly!)
    const s1 = await runner.tick();
    assert.equal(execCallsFor0900, 1);
    assert.equal(s1.generated.length, 1);
    assert.equal(s1.generated[0].postId, 'sp_09:05');

    // Advance 2m -> Attempt 2 fails
    now = new Date(now.getTime() + 2 * 60_000);
    await runner.tick();
    assert.equal(execCallsFor0900, 2);

    // Advance 6m -> Attempt 3 fails -> marks skippedSlots + notifies
    now = new Date(now.getTime() + 6 * 60_000);
    await runner.tick();
    assert.equal(execCallsFor0900, 3);
    assert.ok(notifications.some((n) => String(n.title).includes('skipped after 3 retries')));

    // Future tick does not retry skipped slot
    now = new Date(now.getTime() + 10 * 60_000);
    await runner.tick();
    assert.equal(execCallsFor0900, 3);
});

test('buildCalendarPieceRenderPrompt preserves separate spoken voiceover vs on-screen captions language', () => {
    const prompt = buildCalendarPieceRenderPrompt(
        {
            headline: '3 Clinic Myths Busted',
            videoScriptOrHooks: 'Aaj hum 3 dental myths ke baare mein baat karenge.',
        },
        45,
        {
            spoken: 'Hinglish (Romanized Hindi + English)',
            text: 'English (Latin)',
        }
    );
    assert.match(prompt, /Spoken Voiceover Language: Hinglish/i);
    assert.match(prompt, /On-Screen Text & Captions Language: English/i);
});

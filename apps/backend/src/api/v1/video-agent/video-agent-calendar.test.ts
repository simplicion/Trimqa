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

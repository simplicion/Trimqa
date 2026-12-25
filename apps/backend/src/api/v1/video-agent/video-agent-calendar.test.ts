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

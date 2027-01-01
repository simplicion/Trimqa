import assert from 'node:assert/strict';
import test from 'node:test';
import {
    classifyRenderJobMode,
    formatQueueEtaLabel,
    simulateQueueEtas,
} from './video-agent-queue-eta';

test('simulateQueueEtas assigns "Next in line" to 9th job (0 ahead) and "1 ahead" to 10th without exposing active count 8', () => {
    const nowMs = Date.parse('2027-01-01T12:00:00Z');
    const runningJobs = Array.from({ length: 8 }, (_, i) => ({
        id: `run_${i + 1}`,
        progressPercent: i === 0 ? 75 : 20, // run_1 finishes in ~45s (180 * 0.25), others longer
        startedAt: new Date(nowMs - 60_000),
        instructions: { jobType: 'video_2d' },
        prompt: '2D explainer',
    }));
    const queuedJobs = [
        { id: 'q_9', queuedAt: new Date(nowMs - 5000), attemptCount: 0, instructions: { jobType: 'video_2d' }, prompt: '9th user' },
        { id: 'q_10', queuedAt: new Date(nowMs - 2000), attemptCount: 0, instructions: { jobType: 'video_2d' }, prompt: '10th user' },
    ];

    const map = simulateQueueEtas({
        nowMs,
        runningJobs,
        queuedJobs,
        baselines: { '2d': 180, '3d': 270, caption_editor: 60 },
        totalSlots: 8,
        wakeDelaySec: 0,
    });

    const j9 = map.get('q_9')!;
    const j10 = map.get('q_10')!;
    assert.equal(j9.aheadCount, 0);
    assert.equal(j9.queuePosition, 1);
    assert.match(j9.queueLabel, /^Next in line \(~/);
    assert.doesNotMatch(j9.queueLabel, /8/);

    assert.equal(j10.aheadCount, 1);
    assert.equal(j10.queuePosition, 2);
    assert.match(j10.queueLabel, /^1 ahead \(~/);
    assert.ok(j10.estimatedTotalSec >= j9.estimatedTotalSec);
});

test('simulateQueueEtas adds cold-wake buffer and prioritizes fast short caption jobs ahead of retries', () => {
    const nowMs = Date.parse('2027-01-01T12:00:00Z');
    const map = simulateQueueEtas({
        nowMs,
        runningJobs: [],
        queuedJobs: [
            { id: 'retry_heavy', queuedAt: new Date(nowMs - 10_000), attemptCount: 1, instructions: {}, prompt: '3D Blender turbine' },
            { id: 'fast_cap', queuedAt: new Date(nowMs - 1000), attemptCount: 0, instructions: { jobType: 'caption_editor', durationSec: 45 }, prompt: 'Captions' },
        ],
        baselines: { '2d': 180, '3d': 270, caption_editor: 60 },
        totalSlots: 1,
        wakeDelaySec: 35,
    });

    assert.equal(classifyRenderJobMode({ prompt: '3D Blender turbine' }), '3d');
    assert.equal(map.get('fast_cap')?.aheadCount, 0);
    assert.equal(map.get('fast_cap')?.estimatedStartSec, 35);
    assert.equal(map.get('retry_heavy')?.aheadCount, 1);
    assert.match(formatQueueEtaLabel(2, 420), /^2 ahead \(~7 min\)$/);
    assert.match(formatQueueEtaLabel(0, 3900), /^Next in line \(~1 hr 5 min\)$/);
});

test('simulateQueueEtas prioritizes Pro/Scale/Trial ahead of Starter and scopes wake delay to waking slots', () => {
    const nowMs = Date.parse('2027-01-01T12:00:00Z');
    const map = simulateQueueEtas({
        nowMs,
        runningJobs: [],
        queuedJobs: [
            {
                id: 'starter_oldest',
                queuedAt: new Date(nowMs - 20_000),
                attemptCount: 0,
                instructions: { billingSnapshot: { planId: 'starter_500', planTier: 'STARTER' } },
                prompt: 'Starter job',
            },
            {
                id: 'trial_newer',
                queuedAt: new Date(nowMs - 10_000),
                attemptCount: 0,
                instructions: { billingSnapshot: { planId: 'trial', planTier: 'TRIAL' } },
                prompt: 'Trial job',
            },
            {
                id: 'pro_newest',
                queuedAt: new Date(nowMs - 5_000),
                attemptCount: 0,
                instructions: { billingSnapshot: { planId: 'creator_1000', planTier: 'PRO' } },
                prompt: 'Pro job',
            },
        ],
        baselines: { '2d': 180, '3d': 270, caption_editor: 60 },
        totalSlots: 4,
        wakeDelaySec: 35,
        wakingSlotsCount: 2,
    });

    assert.equal(map.get('trial_newer')?.aheadCount, 0);
    assert.equal(map.get('trial_newer')?.estimatedStartSec, 0);
    assert.equal(map.get('pro_newest')?.aheadCount, 1);
    assert.equal(map.get('pro_newest')?.estimatedStartSec, 0);
    // 3rd job overflows 2 warm slots and lands on the waking node (+35s wake delay)
    assert.equal(map.get('starter_oldest')?.aheadCount, 2);
    assert.equal(map.get('starter_oldest')?.estimatedStartSec, 35);
});

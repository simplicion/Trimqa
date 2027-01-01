import test from 'node:test';
import assert from 'node:assert/strict';
import {
    WorkerAutoscalerConfig,
    WorkerScalingInput,
    evaluateWorkerScalingPlan,
    isWithinPeakWindow,
    WorkerAutoscalerService,
} from './worker-autoscaler.service';

const BASE_CONFIG: WorkerAutoscalerConfig = {
    enabled: true,
    region: 'us-east-1',
    anchorInstanceId: 'i-anchor-1',
    standbyInstanceId: 'i-standby-2',
    asgName: 'trimqa-render-workers-asg',
    peakHours: '18:00-23:30',
    timeZone: 'Asia/Kolkata',
    offPeakMinWorkers: 1,
    peakMinWorkers: 2,
    maxTotalWorkers: 18,
    targetJobsPerWorker: 2,
    idleCooldownMinutes: 15,
    scaleUpCooldownSeconds: 120,
    scaleDownCooldownSeconds: 300,
    tickIntervalMs: 60_000,
};

// IST = UTC+05:30 -> 14:30 UTC is 20:00 IST (Peak) ; 04:30 UTC is 10:00 IST (Off-peak)
const PEAK_NOW_MS = Date.parse('2026-12-30T14:30:00Z');
const OFFPEAK_NOW_MS = Date.parse('2026-12-30T04:30:00Z');

function baseInput(overrides: Partial<WorkerScalingInput> = {}): WorkerScalingInput {
    return {
        nowMs: OFFPEAK_NOW_MS,
        queuedRenders: 0,
        runningRenders: 0,
        queuedMedia: 0,
        queuedUrlImports: 0,
        standbyInstance: {
            instanceId: 'i-standby-2',
            hostname: 'ip-172-31-9-93',
            state: 'running',
            busy: false,
            busyReason: null,
            idleSinceMs: OFFPEAK_NOW_MS - 20 * 60_000,
        },
        asgState: {
            name: 'trimqa-render-workers-asg',
            minSize: 0,
            desiredCapacity: 0,
            maxSize: 16,
            instances: [],
        },
        lastScaleUpAtMs: 0,
        lastScaleDownAtMs: 0,
        quotaBackoffUntilMs: 0,
        pinnedMinWorkers: null,
        ...overrides,
    };
}

test('isWithinPeakWindow evaluates IST evening hours and overnight windows accurately', () => {
    // 20:00 IST inside 18:00-23:30 IST
    assert.equal(isWithinPeakWindow(new Date('2026-12-30T14:30:00Z'), '18:00-23:30', 'Asia/Kolkata'), true);
    // 17:59 IST outside 18:00-23:30 IST
    assert.equal(isWithinPeakWindow(new Date('2026-12-30T12:29:00Z'), '18:00-23:30', 'Asia/Kolkata'), false);
    // Midnight wrap-around: 23:00-02:00 IST tested at 01:15 IST (19:45 UTC previous day)
    assert.equal(isWithinPeakWindow(new Date('2026-12-30T19:45:00Z'), '23:00-02:00', 'Asia/Kolkata'), true);
    assert.equal(isWithinPeakWindow(new Date('2026-12-30T06:00:00Z'), '23:00-02:00', 'Asia/Kolkata'), false);
});

test('Off-peak idle stops standby Worker #2 cleanly after idleCooldownMinutes while keeping Anchor Worker #1', () => {
    const plan = evaluateWorkerScalingPlan(baseInput(), BASE_CONFIG);
    assert.equal(plan.peakActive, false);
    assert.equal(plan.desiredTotalWorkers, 1);
    assert.equal(plan.actions.stopStandby, true);
    assert.equal(plan.actions.drainStandbyHost, 'ip-172-31-9-93');
    assert.equal(plan.actions.startStandby, false);
});

test('Safety Gate: Off-peak NEVER stops standby Worker #2 when a render OR media HLS/URL job is active', () => {
    const busyRender = evaluateWorkerScalingPlan(
        baseInput({
            standbyInstance: {
                instanceId: 'i-standby-2',
                hostname: 'ip-172-31-9-93',
                state: 'running',
                busy: true,
                busyReason: 'active_render_or_container',
                idleSinceMs: null,
            },
        }),
        BASE_CONFIG,
    );
    assert.equal(busyRender.actions.stopStandby, false);
    assert.match(String(busyRender.deferredReason), /standby_busy:active_render_or_container/);

    const busyMedia = evaluateWorkerScalingPlan(
        baseInput({
            standbyInstance: {
                instanceId: 'i-standby-2',
                hostname: 'ip-172-31-9-93',
                state: 'running',
                busy: true,
                busyReason: 'active_media_job',
                idleSinceMs: null,
            },
        }),
        BASE_CONFIG,
    );
    assert.equal(busyMedia.actions.stopStandby, false);
    assert.match(String(busyMedia.deferredReason), /standby_busy:active_media_job/);
});

test('Safety Gate: Off-peak respects idleCooldownMinutes before stopping freshly idle standby Worker #2', () => {
    const plan = evaluateWorkerScalingPlan(
        baseInput({
            standbyInstance: {
                instanceId: 'i-standby-2',
                hostname: 'ip-172-31-9-93',
                state: 'running',
                busy: false,
                busyReason: null,
                idleSinceMs: OFFPEAK_NOW_MS - 5 * 60_000, // only idle 5m < 15m threshold
            },
        }),
        BASE_CONFIG,
    );
    assert.equal(plan.actions.stopStandby, false);
    assert.equal(plan.deferredReason, 'standby_idle_cooldown_pending');
});

test('Evening peak window automatically pre-warms stopped standby Worker #2 even at 0 queue', () => {
    const plan = evaluateWorkerScalingPlan(
        baseInput({
            nowMs: PEAK_NOW_MS,
            standbyInstance: {
                instanceId: 'i-standby-2',
                hostname: 'ip-172-31-9-93',
                state: 'stopped',
                busy: false,
                busyReason: null,
                idleSinceMs: null,
            },
        }),
        BASE_CONFIG,
    );
    assert.equal(plan.peakActive, true);
    assert.equal(plan.desiredTotalWorkers, 2);
    assert.equal(plan.actions.startStandby, true);
    assert.equal(plan.actions.stopStandby, false);
});

test('Evening render burst (20 queued renders) starts standby #2 AND scales ASG out for Worker #3+ up to maxTotalWorkers', () => {
    const plan = evaluateWorkerScalingPlan(
        baseInput({
            nowMs: PEAK_NOW_MS,
            queuedRenders: 20,
            runningRenders: 2,
            standbyInstance: {
                instanceId: 'i-standby-2',
                hostname: 'ip-172-31-9-93',
                state: 'stopped',
                busy: false,
                busyReason: null,
                idleSinceMs: null,
            },
        }),
        BASE_CONFIG,
    );
    // totalLoad = 20 + 2 = 22 -> ceil(22/2) = 11 total workers -> 2 base + 9 ASG
    assert.equal(plan.desiredTotalWorkers, 11);
    assert.equal(plan.actions.startStandby, true);
    assert.equal(plan.actions.setAsgDesiredCapacity, 9);
});

test('Heavy Library HLS / URL import spike scales ASG Worker #3+ even with zero 2D renders', () => {
    const plan = evaluateWorkerScalingPlan(
        baseInput({
            nowMs: OFFPEAK_NOW_MS,
            queuedRenders: 0,
            queuedMedia: 10,
            queuedUrlImports: 6, // combined 16 -> effectiveBacklog 8 -> ceil(8/2) = 4 workers -> +2 ASG
            standbyInstance: {
                instanceId: 'i-standby-2',
                hostname: 'ip-172-31-9-93',
                state: 'running',
                busy: true,
                busyReason: 'active_media_job',
                idleSinceMs: null,
            },
        }),
        BASE_CONFIG,
    );
    assert.equal(plan.effectiveBacklog, 8);
    assert.equal(plan.desiredTotalWorkers, 4);
    assert.equal(plan.actions.setAsgDesiredCapacity, 2);
});

test('Partial safe scale-in: scales down idle ASG nodes while leaving busy ASG Worker #3 running untouched', () => {
    const plan = evaluateWorkerScalingPlan(
        baseInput({
            nowMs: OFFPEAK_NOW_MS,
            asgState: {
                name: 'trimqa-render-workers-asg',
                minSize: 0,
                desiredCapacity: 3,
                maxSize: 16,
                instances: [
                    { instanceId: 'i-asg-busy', hostname: 'ip-asg-busy', lifecycleState: 'InService', busy: true, idleSinceMs: null },
                    { instanceId: 'i-asg-idle1', hostname: 'ip-asg-idle1', lifecycleState: 'InService', busy: false, idleSinceMs: OFFPEAK_NOW_MS - 25 * 60_000 },
                    { instanceId: 'i-asg-idle2', hostname: 'ip-asg-idle2', lifecycleState: 'InService', busy: false, idleSinceMs: OFFPEAK_NOW_MS - 25 * 60_000 },
                ],
            },
        }),
        BASE_CONFIG,
    );
    // Only 2 idle nodes may scale in cleanly (desiredCapacity 3 -> 1), preserving i-asg-busy!
    assert.equal(plan.actions.setAsgDesiredCapacity, 1);
    assert.deepEqual(
        plan.actions.drainAsgHosts.map((h) => h.instanceId),
        ['i-asg-idle1', 'i-asg-idle2'],
    );
    // Standby Worker #2 MUST wait until ASG desired is 0 before stopping
    assert.equal(plan.actions.stopStandby, false);
});

test('Freshly launched ASG node without presence yet is protected from premature scale-in inside startup grace window', () => {
    const plan = evaluateWorkerScalingPlan(
        baseInput({
            nowMs: OFFPEAK_NOW_MS,
            lastScaleUpAtMs: OFFPEAK_NOW_MS - 6 * 60_000, // scaled up 6m ago (past 5m hold, inside 15m idle cooldown)
            asgState: {
                name: 'trimqa-render-workers-asg',
                minSize: 0,
                desiredCapacity: 1,
                maxSize: 16,
                instances: [
                    { instanceId: 'i-asg-fresh', hostname: 'ip-asg-fresh', lifecycleState: 'InService', busy: false, idleSinceMs: null },
                ],
            },
        }),
        BASE_CONFIG,
    );
    assert.equal(plan.actions.setAsgDesiredCapacity, null);
    assert.equal(plan.deferredReason, 'asg_idle_cooldown_pending');
});

test('Anti-flapping hold & quota backoff prevent bounce and rapid AWS error retries', () => {
    const holdPlan = evaluateWorkerScalingPlan(
        baseInput({
            lastScaleUpAtMs: OFFPEAK_NOW_MS - 60_000, // scaled up 60s ago (<300s hold)
        }),
        BASE_CONFIG,
    );
    assert.equal(holdPlan.actions.stopStandby, false);
    assert.equal(holdPlan.deferredReason, 'scale_down_cooldown');

    const backedOff = evaluateWorkerScalingPlan(
        baseInput({
            nowMs: PEAK_NOW_MS,
            queuedRenders: 10,
            standbyInstance: {
                instanceId: 'i-standby-2',
                hostname: 'ip-172-31-9-93',
                state: 'stopped',
                busy: false,
                busyReason: null,
                idleSinceMs: null,
            },
            quotaBackoffUntilMs: PEAK_NOW_MS + 5 * 60_000,
        }),
        BASE_CONFIG,
    );
    assert.equal(backedOff.actions.startStandby, false);
    assert.equal(backedOff.actions.setAsgDesiredCapacity, null);
    assert.equal(backedOff.deferredReason, 'quota_backoff_active');
});

test('Manual pin override enforces minimum worker count even off-peak with zero queue', () => {
    const plan = evaluateWorkerScalingPlan(
        baseInput({
            pinnedMinWorkers: 4,
            standbyInstance: {
                instanceId: 'i-standby-2',
                hostname: 'ip-172-31-9-93',
                state: 'stopped',
                busy: false,
                busyReason: null,
                idleSinceMs: null,
            },
        }),
        BASE_CONFIG,
    );
    assert.equal(plan.desiredTotalWorkers, 4);
    assert.equal(plan.actions.startStandby, true);
    assert.equal(plan.actions.setAsgDesiredCapacity, 2);
});

function makeMockRedis(seed: Record<string, string> = {}, hashes: Record<string, Record<string, string>> = {}) {
    const kv = new Map<string, string>(Object.entries(seed));
    const lists = new Map<string, string[]>();
    return {
        status: 'ready',
        kv,
        lists,
        async get(k: string) {
            return kv.get(k) ?? null;
        },
        async set(k: string, v: string, _ex?: string, _ttl?: number, nx?: string) {
            if (nx === 'NX' && kv.has(k)) return null;
            kv.set(k, v);
            return 'OK';
        },
        async del(k: string) {
            return kv.delete(k) ? 1 : 0;
        },
        async llen(k: string) {
            return (lists.get(k) || []).length;
        },
        async keys(pattern: string) {
            const prefix = pattern.replace(/\*$/, '');
            return Array.from(kv.keys()).filter((k) => k.startsWith(prefix));
        },
        async mget(...keys: string[]) {
            return keys.map((k) => kv.get(k) ?? null);
        },
        async hgetall(k: string) {
            return hashes[k] || {};
        },
    };
}

function makeMockDb(counts: { queuedRenders?: number; runningJobs?: Array<{ id: string; workerId?: string }>; queuedMedia?: number } = {}) {
    return {
        videoRenderJob: {
            async count() {
                return counts.queuedRenders ?? 0;
            },
            async findMany() {
                return counts.runningJobs ?? [];
            },
        },
        studioMediaAsset: {
            async count() {
                return counts.queuedMedia ?? 0;
            },
        },
    };
}

test('WorkerAutoscalerService.runOnce handles AWS quota exception gracefully without crashing', async () => {
    WorkerAutoscalerService.resetMemoryStateForTests();
    const mockAdapters = {
        ec2: {
            async describeInstances() {
                return [{ instanceId: 'i-standby-2', state: 'stopped', privateDnsName: 'ip-172-31-9-93.ec2.internal' }];
            },
            async startInstances() {
                throw new Error('MaxSpotInstanceCountExceeded');
            },
            async stopInstances() {},
        },
        autoscaling: {
            async describeGroup() {
                return { name: 'trimqa-render-workers-asg', minSize: 0, desiredCapacity: 0, maxSize: 16, instances: [] };
            },
            async setDesiredCapacity() {},
        },
    };

    const decision = await WorkerAutoscalerService.runOnce({
        config: BASE_CONFIG,
        adapters: mockAdapters,
        nowMs: PEAK_NOW_MS,
        skipLock: true,
        db: makeMockDb(),
        redisClient: makeMockRedis(),
    });
    assert.ok(decision);
    assert.equal(decision?.actions.startStandby, true);
    const snap = WorkerAutoscalerService.getStateSnapshot();
    assert.match(String(snap.lastError), /MaxSpotInstanceCountExceeded/);
    assert.ok(snap.quotaBackoffUntilMs > PEAK_NOW_MS);
});

test('End-to-End runOnce orchestration: cluster lock, peak scale-out -> off-peak drain flag BEFORE StopInstances, media-busy veto', async () => {
    WorkerAutoscalerService.resetMemoryStateForTests();
    let standbyStateStr: 'stopped' | 'running' = 'stopped';
    let asgDesired = 0;
    const calls: string[] = [];

    const mockAdapters = {
        ec2: {
            async describeInstances() {
                return [{ instanceId: 'i-standby-2', state: standbyStateStr, privateDnsName: 'ip-172-31-9-93.ec2.internal' }];
            },
            async startInstances(ids: string[]) {
                calls.push(`start:${ids.join(',')}`);
                standbyStateStr = 'running';
            },
            async stopInstances(ids: string[]) {
                calls.push(`stop:${ids.join(',')}`);
                standbyStateStr = 'stopped';
            },
        },
        autoscaling: {
            async describeGroup() {
                return {
                    name: 'trimqa-render-workers-asg',
                    minSize: 0,
                    desiredCapacity: asgDesired,
                    maxSize: 16,
                    instances:
                        asgDesired > 0
                            ? [{ instanceId: 'i-asg-3', hostname: 'ip-172-31-20-3', lifecycleState: 'InService', busy: false, idleSinceMs: null }]
                            : [],
                };
            },
            async setDesiredCapacity(_name: string, next: number) {
                calls.push(`asg:${next}`);
                asgDesired = next;
            },
        },
    };

    // 1. Concurrent second leader lock holder is skipped cleanly
    const contendedRedis = makeMockRedis({ 'trimqa:autoscaler:lock': 'other-pid' });
    const skipped = await WorkerAutoscalerService.runOnce({
        config: BASE_CONFIG,
        adapters: mockAdapters,
        nowMs: PEAK_NOW_MS,
        db: makeMockDb({ queuedRenders: 8 }),
        redisClient: contendedRedis,
    });
    assert.equal(skipped, null);

    // 2. Evening peak burst (8 queued renders) -> starts standby #2 AND sets ASG DesiredCapacity = 2 (Workers #3 & #4)
    const liveRedis = makeMockRedis(
        {
            'trimqa:worker:draining:i-standby-2': '1',
            'trimqa:worker:draining:ip-172-31-9-93': '1',
        },
        {
            'trimqa:worker:nodes': {
                'i-standby-2': JSON.stringify({
                    workerId: 'ip-172-31-9-93-1',
                    hostname: 'ip-172-31-9-93',
                    instanceId: 'i-standby-2',
                    activeRenders: 0,
                    activeContainers: 0,
                    idleSinceMs: OFFPEAK_NOW_MS,
                    updatedAtMs: PEAK_NOW_MS,
                }),
            },
        },
    );
    const scaleUp = await WorkerAutoscalerService.runOnce({
        config: BASE_CONFIG,
        adapters: mockAdapters,
        nowMs: PEAK_NOW_MS,
        db: makeMockDb({ queuedRenders: 8 }),
        redisClient: liveRedis,
    });
    assert.equal(scaleUp?.actions.startStandby, true);
    assert.equal(scaleUp?.actions.setAsgDesiredCapacity, 2);
    // Starting standby clears stale draining keys immediately
    assert.equal(liveRedis.kv.has('trimqa:worker:draining:i-standby-2'), false);
    assert.equal(liveRedis.kv.has('trimqa:worker:draining:ip-172-31-9-93'), false);

    // 3. Off-peak midnight later, ASG Worker #3 idle > 20m, Standby idle -> scales ASG to 0 FIRST
    const offPeakLateMs = PEAK_NOW_MS + 6 * 60 * 60_000;
    liveRedis.kv.set(
        'trimqa:worker:media:ip-172-31-9-93',
        JSON.stringify({ hostname: 'ip-172-31-9-93', activeJobs: 1, idleSinceMs: null, updatedAtMs: offPeakLateMs }),
    );
    const scaleInAsgOnly = await WorkerAutoscalerService.runOnce({
        config: BASE_CONFIG,
        adapters: mockAdapters,
        nowMs: offPeakLateMs,
        db: makeMockDb({ queuedRenders: 0 }),
        redisClient: liveRedis,
    });
    assert.equal(scaleInAsgOnly?.actions.setAsgDesiredCapacity, 0);
    // Standby has active media job so it is NOT stopped!
    assert.equal(scaleInAsgOnly?.actions.stopStandby, false);
    assert.equal(standbyStateStr, 'running');
    assert.equal(liveRedis.kv.get('trimqa:worker:draining:i-asg-3'), '1');

    // 4. Media job finishes and 20 minutes pass idle -> NOW Standby is marked draining and stopped cleanly!
    const afterIdleMs = offPeakLateMs + 20 * 60_000;
    liveRedis.kv.set(
        'trimqa:worker:media:ip-172-31-9-93',
        JSON.stringify({ hostname: 'ip-172-31-9-93', activeJobs: 0, idleSinceMs: offPeakLateMs + 1000, updatedAtMs: afterIdleMs }),
    );
    const stopStandbyPlan = await WorkerAutoscalerService.runOnce({
        config: BASE_CONFIG,
        adapters: mockAdapters,
        nowMs: afterIdleMs,
        db: makeMockDb({ queuedRenders: 0 }),
        redisClient: liveRedis,
    });
    assert.equal(stopStandbyPlan?.actions.stopStandby, true);
    assert.equal(standbyStateStr, 'stopped');
    assert.equal(liveRedis.kv.get('trimqa:worker:draining:i-standby-2'), '1');
    assert.deepEqual(calls, ['start:i-standby-2', 'asg:2', 'asg:0', 'stop:i-standby-2']);
});

const SCALE_TO_ZERO_CONFIG: WorkerAutoscalerConfig = {
    enabled: true,
    region: 'us-east-1',
    anchorInstanceId: '',
    standbyInstanceId: 'i-render-only',
    asgName: '',
    peakHours: 'off',
    timeZone: 'Asia/Kolkata',
    offPeakMinWorkers: 0,
    peakMinWorkers: 0,
    maxTotalWorkers: 1,
    targetJobsPerWorker: 2,
    idleCooldownMinutes: 10,
    scaleUpCooldownSeconds: 15,
    scaleDownCooldownSeconds: 180,
    tickIntervalMs: 30_000,
};

test('Scale-to-Zero stops render server when idle even if Server #1 has queued media uploads', () => {
    const plan = evaluateWorkerScalingPlan(
        baseInput({
            nowMs: PEAK_NOW_MS,
            queuedRenders: 0,
            runningRenders: 0,
            queuedMedia: 12,
            queuedUrlImports: 4,
            standbyInstance: {
                instanceId: 'i-render-only',
                hostname: 'ip-172-31-14-155',
                state: 'running',
                busy: false,
                busyReason: null,
                idleSinceMs: PEAK_NOW_MS - 15 * 60_000,
            },
            asgState: null,
        }),
        SCALE_TO_ZERO_CONFIG,
    );
    assert.equal(plan.desiredTotalWorkers, 0);
    assert.equal(plan.actions.stopStandby, true);
    assert.equal(plan.reason, 'scale_to_zero_idle_auto_stop');
});

test('Scale-to-Zero protects active Carousel / Character / Auth sessions from shutdown and wakes on demand', () => {
    const activeCarousel = evaluateWorkerScalingPlan(
        baseInput({
            queuedRenders: 0,
            runningCarousels: 1,
            standbyInstance: {
                instanceId: 'i-render-only',
                hostname: 'ip-172-31-14-155',
                state: 'running',
                busy: false,
                busyReason: null,
                idleSinceMs: OFFPEAK_NOW_MS - 20 * 60_000,
            },
            asgState: null,
        }),
        SCALE_TO_ZERO_CONFIG,
    );
    assert.equal(activeCarousel.desiredTotalWorkers, 1);
    assert.equal(activeCarousel.actions.stopStandby, false);

    const wakeStopped = evaluateWorkerScalingPlan(
        baseInput({
            queuedCarousels: 1,
            standbyInstance: {
                instanceId: 'i-render-only',
                hostname: 'ip-172-31-14-155',
                state: 'stopped',
                busy: false,
                busyReason: null,
                idleSinceMs: null,
            },
            asgState: null,
        }),
        SCALE_TO_ZERO_CONFIG,
    );
    assert.equal(wakeStopped.desiredTotalWorkers, 1);
    assert.equal(wakeStopped.actions.startStandby, true);
});

test('WorkerAutoscalerService.wakeForRenderDemand wakes stopped worker instantly and clears drain keys', async () => {
    WorkerAutoscalerService.resetMemoryStateForTests();
    let currentState = 'stopped';
    const starts: string[] = [];
    const redis = makeMockRedis({
        'trimqa:worker:draining:i-render-only': '1',
        'trimqa:worker:draining:ip-172-31-14-155': '1',
    });
    const adapters = {
        ec2: {
            async describeInstances() {
                return [{ instanceId: 'i-render-only', state: currentState, privateDnsName: 'ip-172-31-14-155.ec2.internal' }];
            },
            async startInstances(ids: string[]) {
                starts.push(...ids);
                currentState = 'pending';
            },
            async stopInstances() {},
        },
        autoscaling: {
            async describeGroup() {
                return null;
            },
            async setDesiredCapacity() {},
        },
    };

    const res1 = await WorkerAutoscalerService.wakeForRenderDemand('video_render_enqueue', {
        config: SCALE_TO_ZERO_CONFIG,
        adapters,
        nowMs: PEAK_NOW_MS,
        redisClient: redis,
    });
    assert.equal(res1.woken, true);
    assert.equal(res1.state, 'pending');
    assert.deepEqual(starts, ['i-render-only']);
    assert.equal(redis.kv.has('trimqa:worker:draining:i-render-only'), false);
    assert.equal(redis.kv.has('trimqa:worker:draining:ip-172-31-14-155'), false);

    // Second call while pending does NOT send duplicate StartInstances
    const res2 = await WorkerAutoscalerService.wakeForRenderDemand('carousel_render', {
        config: SCALE_TO_ZERO_CONFIG,
        adapters,
        nowMs: PEAK_NOW_MS + 1000,
        redisClient: redis,
    });
    assert.equal(res2.woken, false);
    assert.equal(res2.state, 'pending');
    assert.deepEqual(starts, ['i-render-only']);

    // Stopping state is handled safely without throwing
    currentState = 'stopping';
    const res3 = await WorkerAutoscalerService.wakeForRenderDemand('auth_session', {
        config: SCALE_TO_ZERO_CONFIG,
        adapters,
        nowMs: PEAK_NOW_MS + 2000,
        redisClient: redis,
    });
    assert.equal(res3.woken, false);
    assert.equal(res3.state, 'stopping');

    // IncorrectSpotRequestState (marked-for-stop settling) returns spot_settling cleanly without throwing
    currentState = 'stopped';
    const settlingAdapters = {
        ...adapters,
        ec2: {
            ...adapters.ec2,
            async startInstances() {
                const e: any = new Error("You can't start the Spot Instance because it is marked-for-stop.");
                e.name = 'IncorrectSpotRequestState';
                throw e;
            },
        },
    };
    const res4 = await WorkerAutoscalerService.wakeForRenderDemand('video_render_enqueue', {
        config: SCALE_TO_ZERO_CONFIG,
        adapters: settlingAdapters,
        nowMs: PEAK_NOW_MS + 3000,
        redisClient: redis,
    });
    assert.equal(res4.woken, false);
    assert.equal(res4.state, 'spot_settling');
});

const TWO_RENDER_POOL_CONFIG: WorkerAutoscalerConfig = {
    enabled: true,
    region: 'us-east-1',
    anchorInstanceId: '',
    standbyInstanceId: 'i-r1',
    renderWorkerInstanceIds: ['i-r1', 'i-r2'],
    slotsPerWorker: 4,
    asgName: '',
    peakHours: 'off',
    timeZone: 'Asia/Kolkata',
    offPeakMinWorkers: 0,
    peakMinWorkers: 0,
    maxTotalWorkers: 2,
    targetJobsPerWorker: 4,
    idleCooldownMinutes: 10,
    scaleUpCooldownSeconds: 15,
    scaleDownCooldownSeconds: 180,
    tickIntervalMs: 30_000,
};

test('2-Worker Stop/Start pool: jobs 1-4 wake Render #1 only; 5th job wakes Render #2; drops <=4 stop Render #2 first', () => {
    const r1Stopped = { instanceId: 'i-r1', hostname: 'ip-r1', state: 'stopped' as const, busy: false, busyReason: null, idleSinceMs: null };
    const r2Stopped = { instanceId: 'i-r2', hostname: 'ip-r2', state: 'stopped' as const, busy: false, busyReason: null, idleSinceMs: null };
    const r1Running = { instanceId: 'i-r1', hostname: 'ip-r1', state: 'running' as const, busy: true, busyReason: 'active_render_or_container', idleSinceMs: null };
    const r2IdleRunning = { instanceId: 'i-r2', hostname: 'ip-r2', state: 'running' as const, busy: false, busyReason: null, idleSinceMs: PEAK_NOW_MS - 12 * 60_000 };

    // 4 active/queued jobs -> only Render #1 wakes
    const p4 = evaluateWorkerScalingPlan(
        baseInput({
            queuedRenders: 4,
            runningRenders: 0,
            standbyInstance: r1Stopped,
            renderWorkers: [r1Stopped, r2Stopped],
            asgState: null,
        }),
        TWO_RENDER_POOL_CONFIG,
    );
    assert.equal(p4.desiredTotalWorkers, 1);
    assert.deepEqual(p4.actions.startWorkerIds, ['i-r1']);

    // 5th arrival (4 running on Render #1 + 1 queued) -> wakes Render #2 immediately!
    const p5 = evaluateWorkerScalingPlan(
        baseInput({
            queuedRenders: 1,
            runningRenders: 4,
            standbyInstance: r1Running,
            renderWorkers: [r1Running, r2Stopped],
            asgState: null,
        }),
        TWO_RENDER_POOL_CONFIG,
    );
    assert.equal(p5.desiredTotalWorkers, 2);
    assert.deepEqual(p5.actions.startWorkerIds, ['i-r2']);

    // Load back down to 2 running on #1 + Render #2 idle 12m -> stops ONLY Render #2
    const pScaleIn = evaluateWorkerScalingPlan(
        baseInput({
            nowMs: PEAK_NOW_MS,
            queuedRenders: 0,
            runningRenders: 2,
            standbyInstance: r1Running,
            renderWorkers: [r1Running, r2IdleRunning],
            asgState: null,
        }),
        TWO_RENDER_POOL_CONFIG,
    );
    assert.equal(pScaleIn.desiredTotalWorkers, 1);
    assert.deepEqual(pScaleIn.actions.stopWorkerIds, ['i-r2']);
    assert.equal(pScaleIn.actions.stopStandby, true);
});

test('Scale-to-zero boot grace: freshly launched worker (launchTimeMs 20s ago) is NEVER auto-stopped before idleCooldownMinutes', () => {
    const r1JustBooted = {
        instanceId: 'i-r1',
        hostname: 'ip-r1',
        state: 'running' as const,
        busy: false,
        busyReason: null,
        idleSinceMs: PEAK_NOW_MS - 20 * 60_000, // even if an old idle timestamp leaked
        launchTimeMs: PEAK_NOW_MS - 20_000, // launched 20s ago
    };
    const plan = evaluateWorkerScalingPlan(
        baseInput({
            nowMs: PEAK_NOW_MS,
            queuedRenders: 0,
            runningRenders: 0,
            lastScaleUpAtMs: 0,
            lastScaleDownAtMs: 0,
            standbyInstance: r1JustBooted,
            renderWorkers: [r1JustBooted],
            asgState: null,
        }),
        { ...TWO_RENDER_POOL_CONFIG, renderWorkerInstanceIds: ['i-r1'], maxTotalWorkers: 1 },
    );
    assert.deepEqual(plan.actions.stopWorkerIds, []);
    assert.equal(plan.actions.stopStandby, false);
    assert.equal(plan.deferredReason, 'standby_idle_cooldown_pending');
});

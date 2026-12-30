import {
    AutoScalingClient,
    DescribeAutoScalingGroupsCommand,
    SetDesiredCapacityCommand,
} from '@aws-sdk/client-auto-scaling';
import {
    DescribeInstancesCommand,
    EC2Client,
    StartInstancesCommand,
    StopInstancesCommand,
} from '@aws-sdk/client-ec2';
import { prisma } from '@workspace/db';
import {
    LIBRARY_PROCESS_QUEUE_KEY,
    LIBRARY_URL_IMPORT_QUEUE_KEY,
} from '@workspace/social-media';
import { redis } from '../../config/redis';

export const AUTOSCALER_LOCK_KEY = 'trimqa:autoscaler:lock';
export const AUTOSCALER_STATE_KEY = 'trimqa:autoscaler:state:v1';
export const AUTOSCALER_PIN_KEY = 'trimqa:autoscaler:pin_min_workers';
export const WORKER_NODES_HASH_KEY = 'trimqa:worker:nodes';
export const WORKER_MEDIA_KEY_PREFIX = 'trimqa:worker:media:';
export const WORKER_DRAIN_KEY_PREFIX = 'trimqa:worker:draining:';

const RUNNING_STATUSES = [
    'PREPARING_SANDBOX',
    'PLANNING',
    'GENERATING_SCENES',
    'RENDERING',
    'UPLOADING',
];

export interface WorkerHostRuntimeSnapshot {
    workerId: string;
    hostname: string;
    instanceId: string | null;
    activeRenders: number;
    activeContainers: number;
    activeMediaJobs: number;
    draining: boolean;
    idleSinceMs: number | null;
    updatedAtMs: number;
}

export interface StandbyWorkerState {
    instanceId: string;
    hostname: string | null;
    state: 'running' | 'stopped' | 'pending' | 'stopping' | 'terminated' | 'unknown';
    busy: boolean;
    busyReason: string | null;
    idleSinceMs: number | null;
}

export interface AsgWorkerInstanceState {
    instanceId: string;
    hostname: string | null;
    lifecycleState: string;
    busy: boolean;
    idleSinceMs: number | null;
}

export interface AsgFleetState {
    name: string;
    minSize: number;
    desiredCapacity: number;
    maxSize: number;
    instances: AsgWorkerInstanceState[];
}

export interface WorkerScalingInput {
    nowMs: number;
    queuedRenders: number;
    runningRenders: number;
    queuedMedia: number;
    queuedUrlImports: number;
    standbyInstance: StandbyWorkerState | null;
    asgState: AsgFleetState | null;
    lastScaleUpAtMs: number;
    lastScaleDownAtMs: number;
    quotaBackoffUntilMs: number;
    pinnedMinWorkers?: number | null;
}

export interface WorkerAutoscalerConfig {
    enabled: boolean;
    region: string;
    anchorInstanceId: string;
    standbyInstanceId: string;
    asgName: string;
    peakHours: string; // e.g. "18:00-23:30"
    timeZone: string; // e.g. "Asia/Kolkata"
    offPeakMinWorkers: number; // default 1 (anchor only)
    peakMinWorkers: number; // default 2 (anchor + standby pre-warmed)
    maxTotalWorkers: number; // default 18 (anchor + standby + up to 16 ASG workers)
    targetJobsPerWorker: number; // default 2 (1 worker per 2 active/queued jobs)
    idleCooldownMinutes: number; // default 15
    scaleUpCooldownSeconds: number; // default 120
    scaleDownCooldownSeconds: number; // default 300
    tickIntervalMs: number; // default 60_000
}

export interface WorkerScalingDecision {
    peakActive: boolean;
    effectiveBacklog: number;
    floorTotalWorkers: number;
    desiredTotalWorkers: number;
    actions: {
        startStandby: boolean;
        stopStandby: boolean;
        drainStandbyHost: string | null;
        setAsgDesiredCapacity: number | null;
        drainAsgHosts: Array<{ instanceId: string; hostname: string }>;
    };
    reason: string;
    deferredReason: string | null;
}

export function loadAutoscalerConfig(): WorkerAutoscalerConfig {
    return {
        enabled: process.env.WORKER_AUTOSCALER_ENABLED === 'true',
        region: process.env.AWS_REGION || 'us-east-1',
        anchorInstanceId: (process.env.AUTOSCALER_ANCHOR_INSTANCE_ID || 'i-09ff750d6ebfbd694').trim(),
        standbyInstanceId: (process.env.AUTOSCALER_STANDBY_INSTANCE_ID || 'i-0b33b333af3ab923b').trim(),
        asgName: (process.env.AUTOSCALER_ASG_NAME || 'trimqa-render-workers-asg').trim(),
        peakHours: (process.env.AUTOSCALER_PEAK_HOURS || '18:00-23:30').trim(),
        timeZone: (process.env.AUTOSCALER_TIMEZONE || 'Asia/Kolkata').trim(),
        offPeakMinWorkers: Math.max(1, Number(process.env.AUTOSCALER_OFFPEAK_MIN_WORKERS || 1)),
        peakMinWorkers: Math.max(1, Number(process.env.AUTOSCALER_PEAK_MIN_WORKERS || 2)),
        maxTotalWorkers: Math.max(1, Number(process.env.AUTOSCALER_MAX_TOTAL_WORKERS || 18)),
        targetJobsPerWorker: Math.max(1, Number(process.env.AUTOSCALER_TARGET_JOBS_PER_WORKER || 2)),
        idleCooldownMinutes: Math.max(1, Number(process.env.AUTOSCALER_IDLE_COOLDOWN_MINUTES || 15)),
        scaleUpCooldownSeconds: Math.max(10, Number(process.env.AUTOSCALER_SCALE_UP_COOLDOWN_SEC || 120)),
        scaleDownCooldownSeconds: Math.max(30, Number(process.env.AUTOSCALER_SCALE_DOWN_COOLDOWN_SEC || 300)),
        tickIntervalMs: Math.max(15_000, Number(process.env.AUTOSCALER_TICK_MS || 60_000)),
    };
}

function parseMinutesOfDay(hhmm: string): number | null {
    const m = /^(\d{1,2}):(\d{2})$/.exec(hhmm.trim());
    if (!m) return null;
    const h = Number(m[1]);
    const min = Number(m[2]);
    if (h < 0 || h > 23 || min < 0 || min > 59) return null;
    return h * 60 + min;
}

/**
 * Checks if `now` falls inside `windowSpec` (e.g. "18:00-23:30" or overnight "22:00-02:00")
 * evaluated in `timeZone`. Supports comma-separated windows (e.g. "11:00-13:00,18:00-23:30").
 */
export function isWithinPeakWindow(now: Date, windowSpec: string, timeZone = 'Asia/Kolkata'): boolean {
    const spec = String(windowSpec || '').trim();
    if (!spec || spec.toLowerCase() === 'none' || spec.toLowerCase() === 'off') return false;

    let currentMin: number;
    try {
        const parts = new Intl.DateTimeFormat('en-GB', {
            timeZone,
            hour: '2-digit',
            minute: '2-digit',
            hour12: false,
        }).formatToParts(now);
        const h = Number(parts.find((p) => p.type === 'hour')?.value ?? '0') % 24;
        const m = Number(parts.find((p) => p.type === 'minute')?.value ?? '0');
        currentMin = h * 60 + m;
    } catch {
        currentMin = now.getUTCHours() * 60 + now.getUTCMinutes();
    }

    for (const seg of spec.split(',')) {
        const [startStr, endStr] = seg.trim().split('-');
        if (!startStr || !endStr) continue;
        const start = parseMinutesOfDay(startStr);
        const end = parseMinutesOfDay(endStr);
        if (start === null || end === null) continue;
        if (start === end) return true;
        if (start < end) {
            if (currentMin >= start && currentMin < end) return true;
        } else {
            // Midnight wrap-around window, e.g. 22:00-02:00
            if (currentMin >= start || currentMin < end) return true;
        }
    }
    return false;
}

/**
 * Pure deterministic scaling policy engine for Trimqa's 3-tier worker pool:
 *   Tier 1: Anchor Spot worker (always on, min 1)
 *   Tier 2: Standby warm EC2 worker (#2 — started for peak hours/backlog, stopped after idle cooldown)
 *   Tier 3: AWS Auto Scaling Group Spot Fleet (Worker #3..#N — scales out with backlog, terminates to 0 when idle)
 */
export function evaluateWorkerScalingPlan(
    input: WorkerScalingInput,
    config: WorkerAutoscalerConfig,
): WorkerScalingDecision {
    const peakActive = isWithinPeakWindow(new Date(input.nowMs), config.peakHours, config.timeZone);
    const queuedMediaTotal = Math.max(0, input.queuedMedia) + Math.max(0, input.queuedUrlImports);
    const effectiveBacklog = Math.max(0, input.queuedRenders) + Math.ceil(queuedMediaTotal / 2);
    const totalActiveLoad = effectiveBacklog + Math.max(0, input.runningRenders);

    const floorFromSchedule = peakActive ? config.peakMinWorkers : config.offPeakMinWorkers;
    const pinnedFloor =
        typeof input.pinnedMinWorkers === 'number' && Number.isFinite(input.pinnedMinWorkers) && input.pinnedMinWorkers >= 1
            ? Math.floor(input.pinnedMinWorkers)
            : 1;
    const floorTotalWorkers = Math.max(1, Math.min(config.maxTotalWorkers, Math.max(floorFromSchedule, pinnedFloor)));

    const neededForLoad =
        effectiveBacklog > 0
            ? Math.max(1, Math.ceil(totalActiveLoad / Math.max(1, config.targetJobsPerWorker)))
            : input.runningRenders > 0
                ? Math.max(1, Math.ceil(input.runningRenders / Math.max(1, config.targetJobsPerWorker)))
                : 1;

    const desiredTotalWorkers = Math.max(
        floorTotalWorkers,
        Math.min(config.maxTotalWorkers, neededForLoad),
    );

    const actions: WorkerScalingDecision['actions'] = {
        startStandby: false,
        stopStandby: false,
        drainStandbyHost: null,
        setAsgDesiredCapacity: null,
        drainAsgHosts: [],
    };
    let deferredReason: string | null = null;
    const reasons: string[] = [];

    const quotaBackedOff = input.quotaBackoffUntilMs > input.nowMs;
    const inScaleUpCooldown =
        input.lastScaleUpAtMs > 0 && input.nowMs - input.lastScaleUpAtMs < config.scaleUpCooldownSeconds * 1000;
    const inScaleDownCooldown =
        input.lastScaleDownAtMs > 0 && input.nowMs - input.lastScaleDownAtMs < config.scaleDownCooldownSeconds * 1000;
    const recentScaleUpHold =
        input.lastScaleUpAtMs > 0 && input.nowMs - input.lastScaleUpAtMs < config.scaleDownCooldownSeconds * 1000;

    // 1) Tier 2 Standby Worker (#2) Scale-Up / Pre-Warm
    const standby = input.standbyInstance;
    const needStandby = desiredTotalWorkers >= 2;
    if (standby && needStandby && standby.state === 'stopped') {
        if (quotaBackedOff) {
            deferredReason = 'quota_backoff_active';
        } else {
            actions.startStandby = true;
            reasons.push(peakActive ? 'peak_window_prewarm_standby' : 'backlog_wake_standby');
        }
    }

    // 2) Tier 3 AWS ASG (Worker #3+) Scale-Out / Scale-In
    const asg = input.asgState;
    const standbyCountedTowardCapacity =
        standby && (standby.state === 'running' || standby.state === 'pending' || actions.startStandby) ? 1 : 0;
    const baseCapacity = 1 + standbyCountedTowardCapacity; // Anchor (1) + Standby (0 or 1)
    const desiredAsg = asg
        ? Math.max(asg.minSize, Math.min(asg.maxSize, Math.max(0, desiredTotalWorkers - 2)))
        : 0;

    if (asg && desiredAsg > asg.desiredCapacity) {
        if (quotaBackedOff) {
            deferredReason = deferredReason || 'quota_backoff_active';
        } else if (inScaleUpCooldown && asg.desiredCapacity > 0 && effectiveBacklog < asg.desiredCapacity * 3) {
            deferredReason = 'scale_up_cooldown';
        } else {
            actions.setAsgDesiredCapacity = desiredAsg;
            reasons.push(`scale_out_asg_${asg.desiredCapacity}_to_${desiredAsg}`);
        }
    } else if (asg && desiredAsg < asg.desiredCapacity && effectiveBacklog === 0) {
        if (recentScaleUpHold || inScaleDownCooldown) {
            deferredReason = 'scale_down_cooldown';
        } else {
            const idleCutoffMs = input.nowMs - config.idleCooldownMinutes * 60_000;
            const pastStartupGrace =
                input.lastScaleUpAtMs === 0 || input.lastScaleUpAtMs <= idleCutoffMs;
            const excessCount = asg.desiredCapacity - desiredAsg;
            const eligibleIdle = asg.instances.filter(
                (inst) =>
                    !inst.busy &&
                    ((inst.idleSinceMs !== null && inst.idleSinceMs <= idleCutoffMs) ||
                        (inst.idleSinceMs === null && pastStartupGrace)),
            );
            if (asg.instances.some((inst) => inst.busy) && eligibleIdle.length < excessCount) {
                const safeReducible = Math.min(eligibleIdle.length, excessCount);
                if (safeReducible > 0) {
                    const nextCap = Math.max(asg.minSize, asg.desiredCapacity - safeReducible);
                    actions.setAsgDesiredCapacity = nextCap;
                    for (const e of eligibleIdle.slice(0, safeReducible)) {
                        if (e.hostname) actions.drainAsgHosts.push({ instanceId: e.instanceId, hostname: e.hostname });
                    }
                    reasons.push(`partial_scale_in_asg_idle_${asg.desiredCapacity}_to_${nextCap}`);
                } else {
                    deferredReason = 'asg_workers_busy';
                }
            } else if (eligibleIdle.length > 0 || asg.instances.length === 0) {
                actions.setAsgDesiredCapacity = desiredAsg;
                for (const e of eligibleIdle.slice(0, excessCount)) {
                    if (e.hostname) actions.drainAsgHosts.push({ instanceId: e.instanceId, hostname: e.hostname });
                }
                reasons.push(`scale_in_asg_idle_${asg.desiredCapacity}_to_${desiredAsg}`);
            } else {
                deferredReason = 'asg_idle_cooldown_pending';
            }
        }
    }

    // 3) Tier 2 Standby Worker (#2) Off-Peak Auto-Stop (only AFTER ASG has scaled down to 0)
    const effectiveAsgAfterAction =
        actions.setAsgDesiredCapacity !== null ? actions.setAsgDesiredCapacity : (asg?.desiredCapacity ?? 0);
    if (
        standby &&
        desiredTotalWorkers <= 1 &&
        !peakActive &&
        effectiveBacklog === 0 &&
        effectiveAsgAfterAction === 0 &&
        standby.state === 'running'
    ) {
        if (recentScaleUpHold || inScaleDownCooldown) {
            deferredReason = deferredReason || 'scale_down_cooldown';
        } else if (standby.busy) {
            deferredReason = deferredReason || `standby_busy:${standby.busyReason || 'active_job'}`;
        } else {
            const idleCutoffMs = input.nowMs - config.idleCooldownMinutes * 60_000;
            const standbyIdleEnough = standby.idleSinceMs !== null && standby.idleSinceMs <= idleCutoffMs;
            if (!standbyIdleEnough) {
                deferredReason = deferredReason || 'standby_idle_cooldown_pending';
            } else {
                actions.stopStandby = true;
                actions.drainStandbyHost = standby.hostname;
                reasons.push('offpeak_idle_auto_stop_standby');
            }
        }
    }

    if (reasons.length === 0) {
        if (peakActive) {
            reasons.push('peak_steady_state');
        } else if (effectiveBacklog === 0) {
            reasons.push(baseCapacity === 1 ? 'offpeak_anchor_only_steady' : 'offpeak_monitoring');
        } else {
            reasons.push('backlog_steady_state');
        }
    }

    return {
        peakActive,
        effectiveBacklog,
        floorTotalWorkers,
        desiredTotalWorkers,
        actions,
        reason: reasons.join('+'),
        deferredReason,
    };
}

export interface AutoscalerPersistedState {
    lastScaleUpAtMs: number;
    lastScaleDownAtMs: number;
    quotaBackoffUntilMs: number;
    lastError: string | null;
    lastTickAtMs: number;
    lastDecision: WorkerScalingDecision | null;
    standbyState: StandbyWorkerState | null;
    asgState: AsgFleetState | null;
}

export interface AutoscalerAwsAdapters {
    ec2: {
        describeInstances(instanceIds: string[]): Promise<Array<{ instanceId: string; state: string; privateDnsName?: string; privateIp?: string; tags?: Record<string, string> }>>;
        startInstances(instanceIds: string[]): Promise<void>;
        stopInstances(instanceIds: string[]): Promise<void>;
    };
    autoscaling: {
        describeGroup(asgName: string): Promise<AsgFleetState | null>;
        setDesiredCapacity(asgName: string, desiredCapacity: number): Promise<void>;
    };
}

function createRealAwsAdapters(region: string): AutoscalerAwsAdapters {
    const ec2 = new EC2Client({ region });
    const asg = new AutoScalingClient({ region });

    return {
        ec2: {
            async describeInstances(instanceIds) {
                const clean = instanceIds.filter(Boolean);
                if (clean.length === 0) return [];
                const res = await ec2.send(new DescribeInstancesCommand({ InstanceIds: clean }));
                const out: Array<{ instanceId: string; state: string; privateDnsName?: string; privateIp?: string; tags?: Record<string, string> }> = [];
                for (const r of res.Reservations || []) {
                    for (const inst of r.Instances || []) {
                        if (!inst.InstanceId) continue;
                        const tags: Record<string, string> = {};
                        for (const t of inst.Tags || []) {
                            if (t.Key && t.Value) tags[t.Key] = t.Value;
                        }
                        out.push({
                            instanceId: inst.InstanceId,
                            state: String(inst.State?.Name || 'unknown'),
                            privateDnsName: inst.PrivateDnsName,
                            privateIp: inst.PrivateIpAddress,
                            tags,
                        });
                    }
                }
                return out;
            },
            async startInstances(instanceIds) {
                if (instanceIds.length === 0) return;
                await ec2.send(new StartInstancesCommand({ InstanceIds: instanceIds }));
            },
            async stopInstances(instanceIds) {
                if (instanceIds.length === 0) return;
                await ec2.send(new StopInstancesCommand({ InstanceIds: instanceIds }));
            },
        },
        autoscaling: {
            async describeGroup(asgName) {
                if (!asgName) return null;
                const res = await asg.send(new DescribeAutoScalingGroupsCommand({ AutoScalingGroupNames: [asgName] }));
                const g = res.AutoScalingGroups?.[0];
                if (!g) return null;
                const instIds = (g.Instances || []).map((i) => i.InstanceId).filter(Boolean) as string[];
                const described: Array<{ instanceId: string; privateDnsName?: string }> =
                    instIds.length > 0 ? await this.describeInstancesHelper(instIds) : [];
                const byId = new Map<string, { instanceId: string; privateDnsName?: string }>(
                    described.map((d) => [d.instanceId, d]),
                );
                return {
                    name: g.AutoScalingGroupName || asgName,
                    minSize: Number(g.MinSize ?? 0),
                    desiredCapacity: Number(g.DesiredCapacity ?? 0),
                    maxSize: Number(g.MaxSize ?? 0),
                    instances: (g.Instances || [])
                        .filter((i) => Boolean(i.InstanceId))
                        .map((i) => {
                            const id = String(i.InstanceId);
                            const meta = byId.get(id);
                            return {
                                instanceId: id,
                                hostname: meta?.privateDnsName ? meta.privateDnsName.split('.')[0] : null,
                                lifecycleState: String(i.LifecycleState || 'InService'),
                                busy: false,
                                idleSinceMs: null,
                            };
                        }),
                };
            },
            async setDesiredCapacity(asgName, desiredCapacity) {
                await asg.send(
                    new SetDesiredCapacityCommand({
                        AutoScalingGroupName: asgName,
                        DesiredCapacity: desiredCapacity,
                        HonorCooldown: false,
                    }),
                );
            },
            describeInstancesHelper: async (instanceIds: string[]) => {
                const res = await ec2.send(new DescribeInstancesCommand({ InstanceIds: instanceIds }));
                const out: Array<{ instanceId: string; privateDnsName?: string }> = [];
                for (const r of res.Reservations || []) {
                    for (const inst of r.Instances || []) {
                        if (inst.InstanceId) {
                            out.push({ instanceId: inst.InstanceId, privateDnsName: inst.PrivateDnsName });
                        }
                    }
                }
                return out;
            },
        } as AutoscalerAwsAdapters['autoscaling'] & { describeInstancesHelper?: any },
    };
}

export class WorkerAutoscalerService {
    private static timer: NodeJS.Timeout | null = null;
    private static memoryState: AutoscalerPersistedState = {
        lastScaleUpAtMs: 0,
        lastScaleDownAtMs: 0,
        quotaBackoffUntilMs: 0,
        lastError: null,
        lastTickAtMs: 0,
        lastDecision: null,
        standbyState: null,
        asgState: null,
    };

    static getStateSnapshot(): AutoscalerPersistedState {
        return { ...this.memoryState };
    }

    static async getStateSnapshotAsync(): Promise<AutoscalerPersistedState> {
        if (redis && redis.status === 'ready') {
            try {
                const raw = await redis.get(AUTOSCALER_STATE_KEY);
                if (raw) return JSON.parse(raw) as AutoscalerPersistedState;
            } catch {}
        }
        return this.getStateSnapshot();
    }

    static async readRuntimePresenceMap(redisClient: any = redis): Promise<{
        renderByHost: Map<string, WorkerHostRuntimeSnapshot>;
        renderByInstanceId: Map<string, WorkerHostRuntimeSnapshot>;
        mediaByHost: Map<string, { hostname: string; activeJobs: number; idleSinceMs: number | null; updatedAtMs: number }>;
    }> {
        const renderByHost = new Map<string, WorkerHostRuntimeSnapshot>();
        const renderByInstanceId = new Map<string, WorkerHostRuntimeSnapshot>();
        const mediaByHost = new Map<string, { hostname: string; activeJobs: number; idleSinceMs: number | null; updatedAtMs: number }>();

        if (!redisClient || redisClient.status !== 'ready') {
            return { renderByHost, renderByInstanceId, mediaByHost };
        }

        try {
            const rawHash = await redisClient.hgetall(WORKER_NODES_HASH_KEY);
            for (const val of Object.values(rawHash || {})) {
                try {
                    const parsed = JSON.parse(String(val));
                    const snap: WorkerHostRuntimeSnapshot = {
                        workerId: String(parsed.workerId || ''),
                        hostname: String(parsed.hostname || ''),
                        instanceId: parsed.instanceId ? String(parsed.instanceId) : null,
                        activeRenders: Number(parsed.activeRenders || 0),
                        activeContainers: Number(parsed.activeContainers || 0),
                        activeMediaJobs: 0,
                        draining: Boolean(parsed.draining),
                        idleSinceMs: typeof parsed.idleSinceMs === 'number' ? parsed.idleSinceMs : null,
                        updatedAtMs: Number(parsed.updatedAtMs || 0),
                    };
                    if (snap.hostname) renderByHost.set(snap.hostname, snap);
                    if (snap.instanceId) renderByInstanceId.set(snap.instanceId, snap);
                } catch {}
            }

            const mediaKeys = await redisClient.keys(`${WORKER_MEDIA_KEY_PREFIX}*`).catch(() => [] as string[]);
            if (mediaKeys.length > 0) {
                const mediaVals = await redisClient.mget(...mediaKeys).catch(() => [] as (string | null)[]);
                for (let i = 0; i < mediaKeys.length; i++) {
                    const raw = mediaVals[i];
                    if (!raw) continue;
                    try {
                        const parsed = JSON.parse(raw);
                        const host = String(parsed.hostname || mediaKeys[i].slice(WORKER_MEDIA_KEY_PREFIX.length));
                        mediaByHost.set(host, {
                            hostname: host,
                            activeJobs: Number(parsed.activeJobs || 0),
                            idleSinceMs: typeof parsed.idleSinceMs === 'number' ? parsed.idleSinceMs : null,
                            updatedAtMs: Number(parsed.updatedAtMs || 0),
                        });
                    } catch {}
                }
            }
        } catch {}

        return { renderByHost, renderByInstanceId, mediaByHost };
    }

    static resetMemoryStateForTests(): void {
        this.memoryState = {
            lastScaleUpAtMs: 0,
            lastScaleDownAtMs: 0,
            quotaBackoffUntilMs: 0,
            lastError: null,
            lastTickAtMs: 0,
            lastDecision: null,
            standbyState: null,
            asgState: null,
        };
    }

    static async runOnce(deps?: {
        config?: WorkerAutoscalerConfig;
        adapters?: AutoscalerAwsAdapters;
        nowMs?: number;
        skipLock?: boolean;
        db?: any;
        redisClient?: any;
    }): Promise<WorkerScalingDecision | null> {
        const config = deps?.config || loadAutoscalerConfig();
        if (!config.enabled && !deps?.adapters) return null;

        const nowMs = deps?.nowMs ?? Date.now();
        const r = deps?.redisClient !== undefined ? deps.redisClient : redis;
        const rReady = Boolean(r && r.status === 'ready');
        let lockHeld = false;
        if (!deps?.skipLock && rReady) {
            const ok = await r.set(AUTOSCALER_LOCK_KEY, String(process.pid), 'EX', 55, 'NX').catch(() => null);
            if (ok !== 'OK') return null;
            lockHeld = true;
        }

        const adapters = deps?.adapters || createRealAwsAdapters(config.region);

        try {
            const db = deps?.db || (prisma as any);
            const [
                queuedRenders,
                runningJobs,
                queuedUrlImports,
                queuedMediaDb,
                presence,
                pinRaw,
                persistedRaw,
            ] = await Promise.all([
                db.videoRenderJob.count({ where: { status: 'QUEUED' } }).catch(() => 0),
                db.videoRenderJob
                    .findMany({
                        where: { status: { in: RUNNING_STATUSES } },
                        select: { id: true, workerId: true },
                    })
                    .catch(() => [] as any[]),
                rReady ? r.llen(LIBRARY_URL_IMPORT_QUEUE_KEY).catch(() => 0) : Promise.resolve(0),
                db.studioMediaAsset
                    ?.count({ where: { compressionStatus: { in: ['media_queued', 'queued', 'processing'] }, deletedAt: null } })
                    .catch(() => 0) ?? Promise.resolve(0),
                this.readRuntimePresenceMap(r),
                rReady ? r.get(AUTOSCALER_PIN_KEY).catch(() => null) : Promise.resolve(null),
                rReady ? r.get(AUTOSCALER_STATE_KEY).catch(() => null) : Promise.resolve(null),
            ]);

            if (persistedRaw) {
                try {
                    const prev = JSON.parse(persistedRaw);
                    this.memoryState.lastScaleUpAtMs = Number(prev.lastScaleUpAtMs || this.memoryState.lastScaleUpAtMs || 0);
                    this.memoryState.lastScaleDownAtMs = Number(prev.lastScaleDownAtMs || this.memoryState.lastScaleDownAtMs || 0);
                    this.memoryState.quotaBackoffUntilMs = Number(prev.quotaBackoffUntilMs || this.memoryState.quotaBackoffUntilMs || 0);
                } catch {}
            }

            const runningWorkerHosts = new Set<string>();
            for (const j of runningJobs as Array<{ workerId?: string | null }>) {
                const wid = String(j?.workerId || '');
                if (!wid) continue;
                const hostPart = wid.replace(/-\d+$/, '');
                if (hostPart) runningWorkerHosts.add(hostPart);
            }

            const resolveNodeBusy = (
                instanceId: string,
                fallbackHostname: string | null,
            ): { busy: boolean; reason: string | null; hostname: string | null; idleSinceMs: number | null } => {
                const byId = presence.renderByInstanceId.get(instanceId);
                const host = byId?.hostname || fallbackHostname || null;
                const renderSnap = byId || (host ? presence.renderByHost.get(host) : undefined);
                const mediaSnap = host ? presence.mediaByHost.get(host) : undefined;

                if (host && runningWorkerHosts.has(host)) {
                    return { busy: true, reason: 'db_running_render', hostname: host, idleSinceMs: null };
                }
                if (renderSnap && (renderSnap.activeRenders > 0 || renderSnap.activeContainers > 0)) {
                    return { busy: true, reason: 'active_render_or_container', hostname: host, idleSinceMs: null };
                }
                if (mediaSnap && mediaSnap.activeJobs > 0) {
                    return { busy: true, reason: 'active_media_job', hostname: host, idleSinceMs: null };
                }

                // Choose the most conservative (latest) idle start across render + media workers on this host
                const candidates: number[] = [];
                if (typeof renderSnap?.idleSinceMs === 'number') candidates.push(renderSnap.idleSinceMs);
                if (typeof mediaSnap?.idleSinceMs === 'number') candidates.push(mediaSnap.idleSinceMs);
                const idleSinceMs = candidates.length > 0 ? Math.max(...candidates) : null;
                return { busy: false, reason: null, hostname: host, idleSinceMs };
            };

            // Inspect Tier 2 Standby + Tier 3 ASG in parallel
            const [standbyDescribed, rawAsgState] = await Promise.all([
                config.standbyInstanceId
                    ? adapters.ec2.describeInstances([config.standbyInstanceId]).catch(() => [])
                    : Promise.resolve([]),
                config.asgName
                    ? adapters.autoscaling.describeGroup(config.asgName).catch(() => null)
                    : Promise.resolve(null),
            ]);

            let standbyState: StandbyWorkerState | null = null;
            if (config.standbyInstanceId && standbyDescribed[0]) {
                const s = standbyDescribed[0];
                const derivedHost = s.privateDnsName ? s.privateDnsName.split('.')[0] : null;
                const info = resolveNodeBusy(s.instanceId, derivedHost);
                standbyState = {
                    instanceId: s.instanceId,
                    hostname: info.hostname,
                    state: (['running', 'stopped', 'pending', 'stopping', 'terminated'].includes(s.state)
                        ? s.state
                        : 'unknown') as StandbyWorkerState['state'],
                    busy: info.busy,
                    busyReason: info.reason,
                    idleSinceMs: info.idleSinceMs,
                };
            }

            let enrichedAsgState: AsgFleetState | null = rawAsgState;
            if (rawAsgState) {
                enrichedAsgState = {
                    ...rawAsgState,
                    instances: rawAsgState.instances.map((inst) => {
                        const info = resolveNodeBusy(inst.instanceId, inst.hostname);
                        return {
                            ...inst,
                            hostname: info.hostname || inst.hostname,
                            busy: info.busy || !/InService/i.test(inst.lifecycleState),
                            idleSinceMs: info.idleSinceMs,
                        };
                    }),
                };
            }

            const decision = evaluateWorkerScalingPlan(
                {
                    nowMs,
                    queuedRenders: Number(queuedRenders || 0),
                    runningRenders: Array.isArray(runningJobs) ? runningJobs.length : 0,
                    queuedMedia: Number(queuedMediaDb || 0),
                    queuedUrlImports: Number(queuedUrlImports || 0),
                    standbyInstance: standbyState,
                    asgState: enrichedAsgState,
                    lastScaleUpAtMs: this.memoryState.lastScaleUpAtMs,
                    lastScaleDownAtMs: this.memoryState.lastScaleDownAtMs,
                    quotaBackoffUntilMs: this.memoryState.quotaBackoffUntilMs,
                    pinnedMinWorkers: pinRaw ? Number(pinRaw) : null,
                },
                config,
            );

            // Execute planned AWS mutations safely (drain flags BEFORE stopping/scaling-in!)
            try {
                if (decision.actions.startStandby && config.standbyInstanceId) {
                    if (rReady) {
                        await r.del(`${WORKER_DRAIN_KEY_PREFIX}${config.standbyInstanceId}`).catch(() => {});
                        if (standbyState?.hostname) {
                            await r.del(`${WORKER_DRAIN_KEY_PREFIX}${standbyState.hostname}`).catch(() => {});
                        }
                    }
                    await adapters.ec2.startInstances([config.standbyInstanceId]);
                    this.memoryState.lastScaleUpAtMs = nowMs;
                    this.memoryState.lastError = null;
                }

                if (decision.actions.setAsgDesiredCapacity !== null && config.asgName) {
                    const prevCap = enrichedAsgState?.desiredCapacity ?? 0;
                    const nextCap = decision.actions.setAsgDesiredCapacity;
                    if (nextCap < prevCap && rReady) {
                        for (const h of decision.actions.drainAsgHosts) {
                            await r.set(`${WORKER_DRAIN_KEY_PREFIX}${h.hostname}`, '1', 'EX', 300).catch(() => {});
                            await r.set(`${WORKER_DRAIN_KEY_PREFIX}${h.instanceId}`, '1', 'EX', 300).catch(() => {});
                        }
                    }
                    await adapters.autoscaling.setDesiredCapacity(config.asgName, nextCap);
                    if (nextCap > prevCap) {
                        this.memoryState.lastScaleUpAtMs = nowMs;
                    } else if (nextCap < prevCap) {
                        this.memoryState.lastScaleDownAtMs = nowMs;
                    }
                    this.memoryState.lastError = null;
                }

                if (decision.actions.stopStandby && config.standbyInstanceId) {
                    if (rReady) {
                        await r.set(`${WORKER_DRAIN_KEY_PREFIX}${config.standbyInstanceId}`, '1', 'EX', 300).catch(() => {});
                        if (decision.actions.drainStandbyHost) {
                            await r.set(`${WORKER_DRAIN_KEY_PREFIX}${decision.actions.drainStandbyHost}`, '1', 'EX', 300).catch(() => {});
                        }
                    }
                    await adapters.ec2.stopInstances([config.standbyInstanceId]);
                    this.memoryState.lastScaleDownAtMs = nowMs;
                    this.memoryState.lastError = null;
                }
            } catch (awsErr: any) {
                const msg = String(awsErr?.message || awsErr);
                this.memoryState.lastError = msg;
                if (/MaxSpotInstanceCountExceeded|VcpuLimitExceeded|InsufficientInstanceCapacity|Quota/i.test(msg)) {
                    this.memoryState.quotaBackoffUntilMs = nowMs + 10 * 60_000;
                }
                console.warn(`[worker-autoscaler] AWS action failed (${decision.reason}): ${msg}`);
            }

            this.memoryState.lastTickAtMs = nowMs;
            this.memoryState.lastDecision = decision;
            this.memoryState.standbyState = standbyState;
            this.memoryState.asgState = enrichedAsgState;

            if (rReady) {
                await r.set(AUTOSCALER_STATE_KEY, JSON.stringify(this.memoryState), 'EX', 3600).catch(() => {});
            }

            return decision;
        } finally {
            if (lockHeld && rReady) {
                await r.del(AUTOSCALER_LOCK_KEY).catch(() => {});
            }
        }
    }

    static start(): void {
        const config = loadAutoscalerConfig();
        if (!config.enabled) {
            console.log('[worker-autoscaler] Disabled (set WORKER_AUTOSCALER_ENABLED=true to enable).');
            return;
        }
        if (this.timer) return;
        console.log(
            `[worker-autoscaler] Started (peak=${config.peakHours} ${config.timeZone}, offPeakMin=${config.offPeakMinWorkers}, peakMin=${config.peakMinWorkers}, maxWorkers=${config.maxTotalWorkers}, asg=${config.asgName})`,
        );
        void this.runOnce({ config });
        this.timer = setInterval(() => {
            void this.runOnce({ config });
        }, config.tickIntervalMs);
        this.timer.unref?.();
    }

    static stop(): void {
        if (this.timer) {
            clearInterval(this.timer);
            this.timer = null;
        }
    }
}

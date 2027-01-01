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
    launchTimeMs?: number | null;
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
    queuedCarousels?: number;
    runningCarousels?: number;
    queuedChars?: number;
    runningChars?: number;
    queuedAuthSessions?: number;
    runningAuthSessions?: number;
    queuedMedia: number;
    queuedUrlImports: number;
    standbyInstance: StandbyWorkerState | null;
    renderWorkers?: StandbyWorkerState[];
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
    renderWorkerInstanceIds?: string[];
    slotsPerWorker?: number;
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
        startWorkerIds?: string[];
        stopWorkerIds?: string[];
        drainHosts?: Array<{ instanceId: string; hostname: string | null }>;
        setAsgDesiredCapacity: number | null;
        drainAsgHosts: Array<{ instanceId: string; hostname: string }>;
    };
    reason: string;
    deferredReason: string | null;
}

export function resolveConfiguredRenderWorkerIds(config: Pick<WorkerAutoscalerConfig, 'renderWorkerInstanceIds' | 'standbyInstanceId'>): string[] {
    if (Array.isArray(config.renderWorkerInstanceIds) && config.renderWorkerInstanceIds.length > 0) {
        return Array.from(new Set(config.renderWorkerInstanceIds.map((id) => String(id || '').trim()).filter(Boolean)));
    }
    const single = String(config.standbyInstanceId || '').trim();
    return single ? [single] : [];
}

export function loadAutoscalerConfig(): WorkerAutoscalerConfig {
    const offPeakRaw = process.env.AUTOSCALER_OFFPEAK_MIN_WORKERS;
    const peakRaw = process.env.AUTOSCALER_PEAK_MIN_WORKERS;
    const standbyId =
        process.env.AUTOSCALER_STANDBY_INSTANCE_ID !== undefined
            ? String(process.env.AUTOSCALER_STANDBY_INSTANCE_ID).trim()
            : 'i-0b33b333af3ab923b';
    const rawPoolIds = process.env.AUTOSCALER_RENDER_WORKER_IDS;
    const parsedPoolIds =
        rawPoolIds !== undefined
            ? rawPoolIds.split(',').map((s) => s.trim()).filter(Boolean)
            : standbyId
              ? [standbyId]
              : [];
    const anchorInstanceId =
        process.env.AUTOSCALER_ANCHOR_INSTANCE_ID !== undefined
            ? String(process.env.AUTOSCALER_ANCHOR_INSTANCE_ID).trim()
            : 'i-09ff750d6ebfbd694';
    const offPeakMinWorkers = offPeakRaw !== undefined && offPeakRaw !== '' ? Math.max(0, Number(offPeakRaw)) : 1;
    const defaultSlotsPerNode = !anchorInstanceId || offPeakMinWorkers === 0 ? 4 : 2;
    const slotsRaw = process.env.AUTOSCALER_SLOTS_PER_WORKER;
    const resolvedSlotsPerWorker =
        slotsRaw !== undefined && slotsRaw !== '' ? Math.max(1, Number(slotsRaw)) : defaultSlotsPerNode;
    return {
        enabled: process.env.WORKER_AUTOSCALER_ENABLED === 'true',
        region: process.env.AWS_REGION || 'us-east-1',
        anchorInstanceId,
        standbyInstanceId: standbyId || parsedPoolIds[0] || '',
        renderWorkerInstanceIds: parsedPoolIds,
        slotsPerWorker: resolvedSlotsPerWorker,
        asgName:
            process.env.AUTOSCALER_ASG_NAME !== undefined
                ? String(process.env.AUTOSCALER_ASG_NAME).trim()
                : 'trimqa-render-workers-asg',
        peakHours: (process.env.AUTOSCALER_PEAK_HOURS || '18:00-23:30').trim(),
        timeZone: (process.env.AUTOSCALER_TIMEZONE || 'Asia/Kolkata').trim(),
        offPeakMinWorkers,
        peakMinWorkers: peakRaw !== undefined && peakRaw !== '' ? Math.max(0, Number(peakRaw)) : 2,
        maxTotalWorkers: Math.max(1, Number(process.env.AUTOSCALER_MAX_TOTAL_WORKERS || 18)),
        targetJobsPerWorker: Math.max(
            1,
            Number(process.env.AUTOSCALER_TARGET_JOBS_PER_WORKER || resolvedSlotsPerWorker),
        ),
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
    const queuedRenderDemand =
        Math.max(0, input.queuedRenders) +
        Math.max(0, input.queuedCarousels || 0) +
        Math.max(0, input.queuedChars || 0) +
        Math.max(0, input.queuedAuthSessions || 0);
    const runningRenderDemand =
        Math.max(0, input.runningRenders) +
        Math.max(0, input.runningCarousels || 0) +
        Math.max(0, input.runningChars || 0) +
        Math.max(0, input.runningAuthSessions || 0);
    const queuedMediaTotal = Math.max(0, input.queuedMedia) + Math.max(0, input.queuedUrlImports);
    const hasAlwaysOnAnchor = Boolean(config.anchorInstanceId.trim()) && config.offPeakMinWorkers >= 1;

    // In scale-to-zero mode (media worker runs on Server #1), only render-worker demand wakes Server #2.
    const effectiveBacklog = hasAlwaysOnAnchor
        ? queuedRenderDemand + Math.ceil(queuedMediaTotal / 2)
        : queuedRenderDemand;
    const totalActiveLoad = effectiveBacklog + runningRenderDemand;

    const floorFromSchedule = peakActive ? config.peakMinWorkers : config.offPeakMinWorkers;
    const defaultMinFloor = hasAlwaysOnAnchor ? 1 : 0;
    const pinnedFloor =
        typeof input.pinnedMinWorkers === 'number' && Number.isFinite(input.pinnedMinWorkers) && input.pinnedMinWorkers >= 0
            ? Math.floor(input.pinnedMinWorkers)
            : defaultMinFloor;
    const floorTotalWorkers = Math.max(
        defaultMinFloor,
        Math.min(config.maxTotalWorkers, Math.max(floorFromSchedule, pinnedFloor)),
    );

    const jobsDivisor = hasAlwaysOnAnchor
        ? Math.max(1, config.targetJobsPerWorker)
        : Math.max(1, config.slotsPerWorker ?? config.targetJobsPerWorker);

    const neededForLoad =
        effectiveBacklog > 0
            ? Math.max(1, Math.ceil(totalActiveLoad / jobsDivisor))
            : runningRenderDemand > 0
                ? Math.max(1, Math.ceil(runningRenderDemand / jobsDivisor))
                : defaultMinFloor;

    const desiredTotalWorkers = Math.max(
        floorTotalWorkers,
        Math.min(config.maxTotalWorkers, neededForLoad),
    );

    const startWorkerIds: string[] = [];
    const stopWorkerIds: string[] = [];
    const drainHosts: Array<{ instanceId: string; hostname: string | null }> = [];
    const actions: WorkerScalingDecision['actions'] = {
        startStandby: false,
        stopStandby: false,
        drainStandbyHost: null,
        startWorkerIds,
        stopWorkerIds,
        drainHosts,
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

    // 1) Ordered On-Demand Render Workers Scale-Up / Wake (Render #1 -> Render #2 ...)
    const poolWorkers: StandbyWorkerState[] =
        Array.isArray(input.renderWorkers) && input.renderWorkers.length > 0
            ? input.renderWorkers
            : input.standbyInstance
              ? [input.standbyInstance]
              : [];
    const standby = poolWorkers[0] ?? input.standbyInstance;
    const desiredStopStartCount = hasAlwaysOnAnchor
        ? Math.min(poolWorkers.length, Math.max(0, desiredTotalWorkers - 1))
        : Math.min(poolWorkers.length, Math.max(0, desiredTotalWorkers));

    for (let i = 0; i < desiredStopStartCount; i++) {
        const w = poolWorkers[i];
        if (w && w.state === 'stopped') {
            if (quotaBackedOff) {
                deferredReason = deferredReason || 'quota_backoff_active';
            } else {
                startWorkerIds.push(w.instanceId);
                actions.startStandby = true;
                reasons.push(peakActive ? 'peak_window_prewarm_standby' : i === 0 ? 'backlog_wake_standby' : `overflow_wake_worker_${i + 1}`);
            }
        }
    }

    // 2) Tier 3 AWS ASG (overflow beyond Stop/Start pool) Scale-Out / Scale-In
    const asg = input.asgState;
    const activeStopStartCount = poolWorkers.filter(
        (w) => w.state === 'running' || w.state === 'pending' || startWorkerIds.includes(w.instanceId),
    ).length;
    const baseCapacity = (hasAlwaysOnAnchor ? 1 : 0) + activeStopStartCount;
    const baseSlotsIncluded = (hasAlwaysOnAnchor ? 1 : 0) + poolWorkers.length;
    const desiredAsg = asg
        ? Math.max(asg.minSize, Math.min(asg.maxSize, Math.max(0, desiredTotalWorkers - baseSlotsIncluded)))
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

    // 3) Ordered On-Demand Render Workers Idle Auto-Stop (stop excess overflow workers in reverse order, only AFTER ASG = 0)
    const effectiveAsgAfterAction =
        actions.setAsgDesiredCapacity !== null ? actions.setAsgDesiredCapacity : (asg?.desiredCapacity ?? 0);
    if (
        poolWorkers.length > 0 &&
        effectiveAsgAfterAction === 0 &&
        (!peakActive || !hasAlwaysOnAnchor)
    ) {
        const idleCutoffMs = input.nowMs - config.idleCooldownMinutes * 60_000;
        for (let i = poolWorkers.length - 1; i >= desiredStopStartCount; i--) {
            const w = poolWorkers[i];
            if (!w || w.state !== 'running') continue;
            // Never stop Render #1 if any jobs are queued/running; allow Render #2+ to scale down when load <= Render #1 slots.
            if (i === 0 && (effectiveBacklog > 0 || runningRenderDemand > 0)) continue;
            if (recentScaleUpHold || inScaleDownCooldown) {
                deferredReason = deferredReason || 'scale_down_cooldown';
                continue;
            }
            if (w.busy) {
                deferredReason = deferredReason || `standby_busy:${w.busyReason || 'active_job'}`;
                continue;
            }
            const recentlyBooted =
                typeof w.launchTimeMs === 'number' &&
                Number.isFinite(w.launchTimeMs) &&
                w.launchTimeMs > idleCutoffMs;
            const workerIdleEnough =
                !recentlyBooted &&
                ((w.idleSinceMs !== null && w.idleSinceMs <= idleCutoffMs) ||
                    (!hasAlwaysOnAnchor &&
                        w.idleSinceMs === null &&
                        input.lastScaleUpAtMs > 0 &&
                        input.lastScaleUpAtMs <= idleCutoffMs));
            if (!workerIdleEnough) {
                deferredReason = deferredReason || 'standby_idle_cooldown_pending';
                continue;
            }
            stopWorkerIds.push(w.instanceId);
            drainHosts.push({ instanceId: w.instanceId, hostname: w.hostname });
            actions.stopStandby = true;
            if (actions.drainStandbyHost === null && w.hostname) {
                actions.drainStandbyHost = w.hostname;
            }
            reasons.push(hasAlwaysOnAnchor ? 'offpeak_idle_auto_stop_standby' : i === 0 ? 'scale_to_zero_idle_auto_stop' : `scale_in_stop_worker_${i + 1}`);
        }
    }

    if (reasons.length === 0) {
        if (peakActive) {
            reasons.push('peak_steady_state');
        } else if (effectiveBacklog === 0 && runningRenderDemand === 0) {
            if (!hasAlwaysOnAnchor) {
                reasons.push(standby?.state === 'stopped' ? 'scale_to_zero_sleeping' : 'scale_to_zero_monitoring');
            } else {
                reasons.push(baseCapacity === 1 ? 'offpeak_anchor_only_steady' : 'offpeak_monitoring');
            }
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
    renderWorkers?: StandbyWorkerState[];
    asgState: AsgFleetState | null;
}

export interface AutoscalerAwsAdapters {
    ec2: {
        describeInstances(instanceIds: string[]): Promise<Array<{ instanceId: string; state: string; privateDnsName?: string; privateIp?: string; launchTimeMs?: number | null; tags?: Record<string, string> }>>;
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
                const out: Array<{ instanceId: string; state: string; privateDnsName?: string; privateIp?: string; launchTimeMs?: number | null; tags?: Record<string, string> }> = [];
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
                            launchTimeMs: inst.LaunchTime ? new Date(inst.LaunchTime).getTime() : null,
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
    private static wakeInFlight: Promise<{ woken: boolean; state: string; reason: string }> | null = null;
    private static lastWakeCheckAtMs = 0;
    private static lastWakeState: string = 'unknown';
    private static pendingWakeRetryTimer: NodeJS.Timeout | null = null;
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

    static isScaleToZeroEnabled(config: WorkerAutoscalerConfig = loadAutoscalerConfig()): boolean {
        return config.enabled && resolveConfiguredRenderWorkerIds(config).length > 0 && (!config.anchorInstanceId || config.offPeakMinWorkers === 0);
    }

    /**
     * Lightweight pool snapshot used internally by ETA calibration (never surfaced as cluster counts to users).
     */
    static async getRenderPoolLiveStatus(): Promise<{
        configuredWorkers: number;
        slotsPerWorker: number;
        totalCapacitySlots: number;
        wakingSlotsCount: number;
        anyActiveNodeWaking: boolean;
    }> {
        const cfg = loadAutoscalerConfig();
        const workerIds = resolveConfiguredRenderWorkerIds(cfg);
        const slotsPerWorker = Math.max(1, cfg.slotsPerWorker ?? 4);
        const configuredWorkers = Math.max(1, workerIds.length);
        const snap = await this.getStateSnapshotAsync().catch(() => this.getStateSnapshot());
        const states =
            Array.isArray(snap.renderWorkers) && snap.renderWorkers.length > 0
                ? snap.renderWorkers
                : snap.standbyState
                  ? [snap.standbyState]
                  : [];
        const wakingNodes = cfg.enabled
            ? states.length === 0
                ? configuredWorkers
                : states.filter((w) => w.state === 'stopped' || w.state === 'pending' || w.state === 'stopping').length
            : 0;
        const wakingSlotsCount = wakingNodes * slotsPerWorker;
        const anyActiveNodeWaking = wakingNodes > 0;
        return {
            configuredWorkers,
            slotsPerWorker,
            totalCapacitySlots: configuredWorkers * slotsPerWorker,
            wakingSlotsCount,
            anyActiveNodeWaking,
        };
    }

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
        if (this.pendingWakeRetryTimer) {
            clearTimeout(this.pendingWakeRetryTimer);
            this.pendingWakeRetryTimer = null;
        }
        this.wakeInFlight = null;
        this.lastWakeCheckAtMs = 0;
        this.lastWakeState = 'unknown';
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

    /**
     * Immediately wakes the stopped EC2 render worker whenever a render, carousel,
     * character-generation, or live-auth job is created, rather than waiting up to a minute
     * for the periodic poll loop. Debounced & single-flight so burst enqueues emit one AWS call.
     */
    static async wakeForRenderDemand(
        triggerSource: string,
        deps?: {
            config?: WorkerAutoscalerConfig;
            adapters?: AutoscalerAwsAdapters;
            nowMs?: number;
            redisClient?: any;
            db?: any;
        },
    ): Promise<{ woken: boolean; state: string; reason: string }> {
        const config = deps?.config || loadAutoscalerConfig();
        if (!config.enabled && !deps?.adapters) {
            return { woken: false, state: 'disabled', reason: 'autoscaler_disabled' };
        }
        const workerIds = resolveConfiguredRenderWorkerIds(config);
        if (workerIds.length === 0) {
            return { woken: false, state: 'unconfigured', reason: 'no_standby_instance' };
        }

        const nowMs = deps?.nowMs ?? Date.now();
        // Fast debounce only when 1-worker pool or single worker already up; multi-worker overflow checks every 5s when needed.
        if (
            !deps?.adapters &&
            workerIds.length === 1 &&
            nowMs - this.lastWakeCheckAtMs < 5_000 &&
            (this.lastWakeState === 'running' || this.lastWakeState === 'pending')
        ) {
            return { woken: false, state: this.lastWakeState, reason: 'debounced_already_up' };
        }

        if (this.wakeInFlight && !deps?.adapters) {
            return this.wakeInFlight;
        }

        const executeWake = async (): Promise<{ woken: boolean; state: string; reason: string }> => {
            const adapters = deps?.adapters || createRealAwsAdapters(config.region);
            const r = deps?.redisClient !== undefined ? deps.redisClient : redis;
            const rReady = Boolean(r && r.status === 'ready');
            const db = deps?.db || (prisma as any);

            try {
                // Determine how many Stop/Start render servers are needed right now (jobs 1..4 -> 1 server, 5..8 -> 2 servers)
                let neededWorkers = 1;
                if (workerIds.length > 1) {
                    const slotsPerWorker = Math.max(1, config.slotsPerWorker ?? 4);
                    const nowDate = new Date(nowMs);
                    const [qr, rr, qc, rc, qch, rch, qa, ra] = await Promise.all([
                        db?.videoRenderJob?.count?.({ where: { status: 'QUEUED' } }).catch(() => 0) ?? 0,
                        db?.videoRenderJob?.count?.({ where: { status: { in: RUNNING_STATUSES } } }).catch(() => 0) ?? 0,
                        db?.carouselRenderSession?.count?.({ where: { status: 'queued' } }).catch(() => 0) ?? 0,
                        db?.carouselRenderSession?.count?.({ where: { status: { in: ['researching', 'sourcing_assets', 'building', 'rendering_slides', 'qa_checking', 'uploading'] } } }).catch(() => 0) ?? 0,
                        db?.videoAgentCharacterSession?.count?.({ where: { status: 'queued', expiresAt: { gt: nowDate } } }).catch(() => 0) ?? 0,
                        db?.videoAgentCharacterSession?.count?.({ where: { status: 'running', expiresAt: { gt: nowDate } } }).catch(() => 0) ?? 0,
                        db?.userVideoAgentAuthSession?.count?.({ where: { status: 'pending', expiresAt: { gt: nowDate } } }).catch(() => 0) ?? 0,
                        db?.userVideoAgentAuthSession?.count?.({ where: { status: { in: ['starting', 'awaiting_code', 'submitting_code', 'exchanging_code'] }, expiresAt: { gt: nowDate } } }).catch(() => 0) ?? 0,
                    ]);
                    const totalDemand = Math.max(1, Number(qr) + Number(rr) + Number(qc) + Number(rc) + Number(qch) + Number(rch) + Number(qa) + Number(ra));
                    neededWorkers = Math.max(1, Math.min(workerIds.length, Math.ceil(totalDemand / slotsPerWorker)));
                }
                const targetIds = workerIds.slice(0, neededWorkers);

                if (rReady) {
                    for (const tid of targetIds) {
                        await r.del(`${WORKER_DRAIN_KEY_PREFIX}${tid}`).catch(() => {});
                    }
                    const cachedPool = this.memoryState.renderWorkers || (this.memoryState.standbyState ? [this.memoryState.standbyState] : []);
                    for (const cw of cachedPool) {
                        if (cw?.hostname && targetIds.includes(cw.instanceId)) {
                            await r.del(`${WORKER_DRAIN_KEY_PREFIX}${cw.hostname}`).catch(() => {});
                        }
                    }
                }

                const described = await adapters.ec2.describeInstances(targetIds);
                const byId = new Map(described.map((d) => [d.instanceId, d]));
                const toStart: string[] = [];
                let anyStopping = false;
                let anyPending = false;

                for (const tid of targetIds) {
                    const inst = byId.get(tid);
                    const derivedHost = inst?.privateDnsName ? inst.privateDnsName.split('.')[0] : null;
                    if (rReady && derivedHost) {
                        await r.del(`${WORKER_DRAIN_KEY_PREFIX}${derivedHost}`).catch(() => {});
                    }
                    const st = String(inst?.state || 'unknown');
                    if (st === 'stopped') toStart.push(tid);
                    else if (st === 'stopping') anyStopping = true;
                    else if (st === 'pending') anyPending = true;
                }

                this.lastWakeCheckAtMs = nowMs;

                if (toStart.length > 0) {
                    await adapters.ec2.startInstances(toStart);
                    this.lastWakeState = 'pending';
                    this.memoryState.lastScaleUpAtMs = nowMs;
                    this.memoryState.quotaBackoffUntilMs = 0;
                    this.memoryState.lastError = null;
                    if (this.memoryState.standbyState && toStart.includes(this.memoryState.standbyState.instanceId)) {
                        this.memoryState.standbyState = { ...this.memoryState.standbyState, state: 'pending', busy: true };
                    }
                    if (Array.isArray(this.memoryState.renderWorkers)) {
                        this.memoryState.renderWorkers = this.memoryState.renderWorkers.map((w) =>
                            toStart.includes(w.instanceId) ? { ...w, state: 'pending', busy: true } : w,
                        );
                    }
                    if (rReady) {
                        await r.set(AUTOSCALER_STATE_KEY, JSON.stringify(this.memoryState), 'EX', 3600).catch(() => {});
                    }
                    console.log(`[worker-autoscaler] Instant wake triggered StartInstances(${toStart.join(',')}) reason=${triggerSource}`);
                    return { woken: true, state: 'pending', reason: `started:${triggerSource}:${toStart.join(',')}` };
                }

                if (anyStopping) {
                    this.lastWakeState = 'stopping';
                    if (!this.pendingWakeRetryTimer && !deps?.adapters) {
                        this.pendingWakeRetryTimer = setTimeout(() => {
                            this.pendingWakeRetryTimer = null;
                            void this.wakeForRenderDemand(`${triggerSource}_retry`).catch(() => {});
                        }, 15_000);
                        this.pendingWakeRetryTimer.unref?.();
                    }
                    return { woken: false, state: 'stopping', reason: 'scheduled_retry_while_stopping' };
                }

                if (anyPending) {
                    this.lastWakeState = 'pending';
                    return { woken: false, state: 'pending', reason: 'already_pending' };
                }

                this.lastWakeState = 'running';
                return { woken: false, state: 'running', reason: 'already_running' };
            } catch (err: any) {
                const msg = String(err?.message || err);
                const code = String(err?.name || err?.Code || '');
                this.memoryState.lastError = msg;
                if (/IncorrectSpotRequestState|marked-for-stop/i.test(`${code} ${msg}`)) {
                    if (!this.pendingWakeRetryTimer && !deps?.adapters) {
                        this.pendingWakeRetryTimer = setTimeout(() => {
                            this.pendingWakeRetryTimer = null;
                            void this.wakeForRenderDemand(`${triggerSource}_spot_retry`).catch(() => {});
                        }, 15_000);
                        this.pendingWakeRetryTimer.unref?.();
                    }
                    console.warn(`[worker-autoscaler] Spot request still settling (${triggerSource}); scheduled 15s retry.`);
                    return { woken: false, state: 'spot_settling', reason: 'scheduled_retry_spot_marked_for_stop' };
                }
                console.warn(`[worker-autoscaler] Instant wake failed (${triggerSource}): ${msg}`);
                return { woken: false, state: 'error', reason: msg };
            }
        };

        const promise = executeWake().finally(() => {
            if (this.wakeInFlight === promise) {
                this.wakeInFlight = null;
            }
        });
        if (!deps?.adapters) {
            this.wakeInFlight = promise;
        }
        return promise;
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
            const nowDate = new Date(nowMs);
            const [
                queuedRenders,
                runningJobs,
                queuedCarousels,
                runningCarousels,
                queuedChars,
                runningChars,
                queuedAuthSessions,
                runningAuthSessions,
                queuedUrlImports,
                queuedMediaDb,
                presence,
                pinRaw,
                persistedRaw,
            ] = await Promise.all([
                db.videoRenderJob?.count?.({ where: { status: 'QUEUED' } }).catch(() => 0) ?? 0,
                db.videoRenderJob
                    ?.findMany?.({
                        where: { status: { in: RUNNING_STATUSES } },
                        select: { id: true, workerId: true },
                    })
                    .catch(() => [] as any[]) ?? [],
                db.carouselRenderSession?.count?.({ where: { status: 'queued' } }).catch(() => 0) ?? 0,
                db.carouselRenderSession
                    ?.count?.({
                        where: { status: { in: ['researching', 'sourcing_assets', 'building', 'rendering_slides', 'qa_checking', 'uploading'] } },
                    })
                    .catch(() => 0) ?? 0,
                db.videoAgentCharacterSession
                    ?.count?.({ where: { status: 'queued', expiresAt: { gt: nowDate } } })
                    .catch(() => 0) ?? 0,
                db.videoAgentCharacterSession
                    ?.count?.({ where: { status: 'running', expiresAt: { gt: nowDate } } })
                    .catch(() => 0) ?? 0,
                db.userVideoAgentAuthSession
                    ?.count?.({ where: { status: 'pending', expiresAt: { gt: nowDate } } })
                    .catch(() => 0) ?? 0,
                db.userVideoAgentAuthSession
                    ?.count?.({
                        where: { status: { in: ['starting', 'awaiting_code', 'submitting_code', 'exchanging_code'] }, expiresAt: { gt: nowDate } },
                    })
                    .catch(() => 0) ?? 0,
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
                launchTimeMs: number | null = null,
            ): { busy: boolean; reason: string | null; hostname: string | null; idleSinceMs: number | null } => {
                const byId = presence.renderByInstanceId.get(instanceId);
                const host = byId?.hostname || fallbackHostname || null;
                const rawRenderSnap = byId || (host ? presence.renderByHost.get(host) : undefined);
                const rawMediaSnap = host ? presence.mediaByHost.get(host) : undefined;
                const renderSnap =
                    rawRenderSnap &&
                    (launchTimeMs === null || !rawRenderSnap.updatedAtMs || rawRenderSnap.updatedAtMs >= launchTimeMs)
                        ? rawRenderSnap
                        : undefined;
                const mediaSnap =
                    rawMediaSnap &&
                    (launchTimeMs === null || !rawMediaSnap.updatedAtMs || rawMediaSnap.updatedAtMs >= launchTimeMs)
                        ? rawMediaSnap
                        : undefined;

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

            const workerPoolIds = resolveConfiguredRenderWorkerIds(config);

            // Inspect Stop/Start Render Worker Pool + ASG in parallel
            const [poolDescribed, rawAsgState] = await Promise.all([
                workerPoolIds.length > 0
                    ? adapters.ec2.describeInstances(workerPoolIds).catch(() => [])
                    : Promise.resolve([]),
                config.asgName
                    ? adapters.autoscaling.describeGroup(config.asgName).catch(() => null)
                    : Promise.resolve(null),
            ]);

            const describedById = new Map(poolDescribed.map((d) => [d.instanceId, d]));
            const secondaryDbActive =
                Number(queuedCarousels || 0) +
                Number(runningCarousels || 0) +
                Number(queuedChars || 0) +
                Number(runningChars || 0) +
                Number(queuedAuthSessions || 0) +
                Number(runningAuthSessions || 0);

            const renderWorkers: StandbyWorkerState[] = [];
            for (const wid of workerPoolIds) {
                const s = describedById.get(wid);
                if (!s) continue;
                const derivedHost = s.privateDnsName ? s.privateDnsName.split('.')[0] : null;
                const launchTimeMs = typeof s.launchTimeMs === 'number' ? s.launchTimeMs : null;
                const info = resolveNodeBusy(s.instanceId, derivedHost, launchTimeMs);
                const state = (['running', 'stopped', 'pending', 'stopping', 'terminated'].includes(s.state)
                    ? s.state
                    : 'unknown') as StandbyWorkerState['state'];
                renderWorkers.push({
                    instanceId: s.instanceId,
                    hostname: info.hostname,
                    state,
                    busy: info.busy,
                    busyReason: info.reason,
                    idleSinceMs: info.idleSinceMs,
                    launchTimeMs,
                });
            }
            // If secondary DB demand exists (carousel/character/auth) and Render #1 isn't yet marked busy in Redis, protect Render #1
            if (renderWorkers[0] && !renderWorkers[0].busy && secondaryDbActive > 0) {
                renderWorkers[0].busy = true;
                renderWorkers[0].busyReason = 'db_secondary_render_demand';
                renderWorkers[0].idleSinceMs = null;
            }
            const standbyState: StandbyWorkerState | null = renderWorkers[0] ?? null;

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
                    queuedCarousels: Number(queuedCarousels || 0),
                    runningCarousels: Number(runningCarousels || 0),
                    queuedChars: Number(queuedChars || 0),
                    runningChars: Number(runningChars || 0),
                    queuedAuthSessions: Number(queuedAuthSessions || 0),
                    runningAuthSessions: Number(runningAuthSessions || 0),
                    queuedMedia: Number(queuedMediaDb || 0),
                    queuedUrlImports: Number(queuedUrlImports || 0),
                    standbyInstance: standbyState,
                    renderWorkers,
                    asgState: enrichedAsgState,
                    lastScaleUpAtMs: this.memoryState.lastScaleUpAtMs,
                    lastScaleDownAtMs: this.memoryState.lastScaleDownAtMs,
                    quotaBackoffUntilMs: this.memoryState.quotaBackoffUntilMs,
                    pinnedMinWorkers: pinRaw ? Number(pinRaw) : null,
                },
                config,
            );

            // Execute planned AWS mutations safely (drain flags BEFORE stopping/scaling-in!)
            const startIds =
                decision.actions.startWorkerIds && decision.actions.startWorkerIds.length > 0
                    ? decision.actions.startWorkerIds
                    : decision.actions.startStandby && config.standbyInstanceId
                      ? [config.standbyInstanceId]
                      : [];
            const stopIds =
                decision.actions.stopWorkerIds && decision.actions.stopWorkerIds.length > 0
                    ? decision.actions.stopWorkerIds
                    : decision.actions.stopStandby && config.standbyInstanceId
                      ? [config.standbyInstanceId]
                      : [];
            const stopSet = new Set(stopIds);

            try {
                if (rReady) {
                    for (const w of renderWorkers) {
                        if (w.state === 'running' && !stopSet.has(w.instanceId)) {
                            await r.del(`${WORKER_DRAIN_KEY_PREFIX}${w.instanceId}`).catch(() => {});
                            if (w.hostname) await r.del(`${WORKER_DRAIN_KEY_PREFIX}${w.hostname}`).catch(() => {});
                        }
                    }
                }

                if (startIds.length > 0) {
                    if (rReady) {
                        for (const sid of startIds) {
                            await r.del(`${WORKER_DRAIN_KEY_PREFIX}${sid}`).catch(() => {});
                            const match = renderWorkers.find((w) => w.instanceId === sid);
                            if (match?.hostname) await r.del(`${WORKER_DRAIN_KEY_PREFIX}${match.hostname}`).catch(() => {});
                        }
                    }
                    await adapters.ec2.startInstances(startIds);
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

                if (stopIds.length > 0) {
                    if (rReady) {
                        const hostsToDrain =
                            decision.actions.drainHosts && decision.actions.drainHosts.length > 0
                                ? decision.actions.drainHosts
                                : stopIds.map((id) => ({
                                      instanceId: id,
                                      hostname: renderWorkers.find((w) => w.instanceId === id)?.hostname || decision.actions.drainStandbyHost || null,
                                  }));
                        for (const dh of hostsToDrain) {
                            await r.set(`${WORKER_DRAIN_KEY_PREFIX}${dh.instanceId}`, '1', 'EX', 300).catch(() => {});
                            if (dh.hostname) await r.set(`${WORKER_DRAIN_KEY_PREFIX}${dh.hostname}`, '1', 'EX', 300).catch(() => {});
                        }
                    }
                    await adapters.ec2.stopInstances(stopIds);
                    this.memoryState.lastScaleDownAtMs = nowMs;
                    this.memoryState.lastError = null;
                }
            } catch (awsErr: any) {
                const msg = String(awsErr?.message || awsErr);
                this.memoryState.lastError = msg;
                if (/MaxSpotInstanceCountExceeded|VcpuLimitExceeded|InsufficientInstanceCapacity/i.test(msg)) {
                    this.memoryState.quotaBackoffUntilMs = nowMs + 10 * 60_000;
                }
                console.warn(`[worker-autoscaler] AWS action failed (${decision.reason}): ${msg}`);
            }

            this.memoryState.lastTickAtMs = nowMs;
            this.memoryState.lastDecision = decision;
            this.memoryState.standbyState = standbyState;
            this.memoryState.renderWorkers = renderWorkers;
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

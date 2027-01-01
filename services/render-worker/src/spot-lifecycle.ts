import os from 'os';
import type Redis from 'ioredis';

export const WORKER_NODES_HASH_KEY = 'trimqa:worker:nodes';
export const WORKER_DRAIN_KEY_PREFIX = 'trimqa:worker:draining:';
export const WORKER_MEDIA_KEY_PREFIX = 'trimqa:worker:media:';

export function workerDrainingKey(hostOrId: string): string {
    return `${WORKER_DRAIN_KEY_PREFIX}${String(hostOrId || os.hostname()).trim()}`;
}

export interface SpotTerminationNotice {
    reason: 'spot-itn' | 'asg-terminating' | 'external-drain';
    action?: string;
    time?: string;
}

export interface Ec2MetadataClientOptions {
    baseUrl?: string;
    fetchImpl?: typeof fetch;
    timeoutMs?: number;
}

const DEFAULT_IMDS_URL = 'http://169.254.169.254';

/**
 * Fetches an AWS IMDSv2 session token (short TTL). Returns null off-EC2 or if IMDS is disabled.
 */
export async function fetchImdsToken(opts: Ec2MetadataClientOptions = {}): Promise<string | null> {
    if (process.env.DISABLE_EC2_METADATA === 'true') return null;
    const baseUrl = (opts.baseUrl || DEFAULT_IMDS_URL).replace(/\/+$/, '');
    const f = opts.fetchImpl || fetch;
    const ctrl = new AbortController();
    const t = setTimeout(() => ctrl.abort(), opts.timeoutMs ?? 800);
    try {
        const res = await f(`${baseUrl}/latest/api/token`, {
            method: 'PUT',
            headers: { 'X-aws-ec2-metadata-token-ttl-seconds': '60' },
            signal: ctrl.signal,
        });
        if (!res.ok) return null;
        const tok = (await res.text()).trim();
        return tok || null;
    } catch {
        return null;
    } finally {
        clearTimeout(t);
    }
}

/**
 * Reads an EC2 IMDSv2 metadata path. Returns null on 404 or off-EC2.
 */
export async function readImdsPath(
    metaPath: string,
    token: string,
    opts: Ec2MetadataClientOptions = {},
): Promise<string | null> {
    const baseUrl = (opts.baseUrl || DEFAULT_IMDS_URL).replace(/\/+$/, '');
    const f = opts.fetchImpl || fetch;
    const ctrl = new AbortController();
    const t = setTimeout(() => ctrl.abort(), opts.timeoutMs ?? 800);
    try {
        const normalized = metaPath.startsWith('/') ? metaPath : `/${metaPath}`;
        const res = await f(`${baseUrl}${normalized}`, {
            method: 'GET',
            headers: { 'X-aws-ec2-metadata-token': token },
            signal: ctrl.signal,
        });
        if (!res.ok) return null;
        return (await res.text()).trim();
    } catch {
        return null;
    } finally {
        clearTimeout(t);
    }
}

export async function resolveEc2InstanceId(opts: Ec2MetadataClientOptions = {}): Promise<string | null> {
    const fromEnv = (process.env.EC2_INSTANCE_ID || '').trim();
    if (fromEnv) return fromEnv;
    const token = await fetchImdsToken(opts);
    if (!token) return null;
    return readImdsPath('/latest/meta-data/instance-id', token, opts);
}

/**
 * Checks AWS IMDSv2 for either a 2-minute Spot Instance Termination Notice
 * or an Auto Scaling Group `Terminating:Wait` / `Terminated` target lifecycle state.
 */
export async function checkEc2InterruptionNotice(
    opts: Ec2MetadataClientOptions = {},
): Promise<SpotTerminationNotice | null> {
    const token = await fetchImdsToken(opts);
    if (!token) return null;

    const spotRaw = await readImdsPath('/latest/meta-data/spot/instance-action', token, opts);
    if (spotRaw) {
        try {
            const parsed = JSON.parse(spotRaw) as { action?: string; time?: string };
            return {
                reason: 'spot-itn',
                action: parsed?.action || 'terminate',
                time: parsed?.time,
            };
        } catch {
            return { reason: 'spot-itn', action: 'terminate' };
        }
    }

    const asgState = await readImdsPath('/latest/meta-data/autoscaling/target-lifecycle-state', token, opts);
    if (asgState && /terminat/i.test(asgState)) {
        return {
            reason: 'asg-terminating',
            action: asgState,
        };
    }

    return null;
}

export interface WorkerNodePresencePayload {
    workerId: string;
    hostname: string;
    instanceId: string | null;
    activeRenders: number;
    activeContainers: number;
    maxConcurrency: number;
    freeMemMb: number;
    draining: boolean;
    idleSinceMs: number | null;
    updatedAtMs: number;
}

/**
 * Publishes per-node load and idle-since metadata to VPC Redis so the Cluster Autoscaler
 * never stops or terminates a node with in-flight renders or active media jobs.
 */
export async function publishWorkerNodePresence(
    redis: Redis | null,
    payload: WorkerNodePresencePayload,
): Promise<void> {
    if (!redis || redis.status !== 'ready') return;
    const fieldKey = payload.instanceId || payload.hostname;
    await redis
        .hset(WORKER_NODES_HASH_KEY, fieldKey, JSON.stringify(payload))
        .catch(() => {});
}

export async function isHostMarkedDraining(
    redis: Redis | null,
    hostname: string = os.hostname(),
    instanceId: string | null = null,
): Promise<boolean> {
    if (!redis || redis.status !== 'ready') return false;
    const keys = [workerDrainingKey(hostname)];
    if (instanceId) keys.push(workerDrainingKey(instanceId));
    try {
        const vals = await redis.mget(...keys);
        return vals.some((v) => v === '1' || v === 'true');
    } catch {
        return false;
    }
}

export async function markHostDraining(
    redis: Redis | null,
    hostname: string = os.hostname(),
    instanceId: string | null = null,
    ttlSec = 300,
): Promise<void> {
    if (!redis || redis.status !== 'ready') return;
    await redis.set(workerDrainingKey(hostname), '1', 'EX', ttlSec).catch(() => {});
    if (instanceId) {
        await redis.set(workerDrainingKey(instanceId), '1', 'EX', ttlSec).catch(() => {});
    }
}

/**
 * Requeues active jobs owned by a dying/draining worker cleanly back to `QUEUED`
 * so surviving workers resume them immediately without marking them as FAILED.
 */
export async function requeueInterruptedJobsForDrain(params: {
    db: any;
    activeJobIds: Iterable<string>;
    runningStatuses: string[];
    redis?: Redis | null;
    queueKey?: string;
    reasonLabel?: string;
}): Promise<number> {
    const ids = Array.from(new Set(Array.from(params.activeJobIds).map(String).filter(Boolean)));
    if (ids.length === 0) return 0;

    let requeued = 0;
    const msg =
        params.reasonLabel ||
        'Worker draining for scale-in or Spot reclaim; resuming automatically on next available worker.';

    for (const id of ids) {
        try {
            let nextInstructions: Record<string, any> | undefined;
            if (typeof params.db.videoRenderJob.findUnique === 'function') {
                const existing = await params.db.videoRenderJob
                    .findUnique({
                        where: { id },
                        select: { sourceBundleKey: true, progressPercent: true, instructions: true },
                    })
                    .catch(() => null);
                if (existing && (existing.sourceBundleKey || Number(existing.progressPercent || 0) >= 48)) {
                    const prevIns =
                        existing.instructions && typeof existing.instructions === 'object'
                            ? (existing.instructions as Record<string, any>)
                            : {};
                    nextInstructions = { ...prevIns, resumeCheckpoint: true };
                }
            }
            const res = await params.db.videoRenderJob.updateMany({
                where: {
                    id,
                    status: { in: params.runningStatuses },
                },
                data: {
                    status: 'QUEUED',
                    workerId: null,
                    workerHeartbeatAt: null,
                    progressMessage: msg,
                    ...(nextInstructions ? { instructions: nextInstructions } : {}),
                },
            });
            if (Number(res?.count || 0) > 0) {
                requeued++;
                if (params.redis && params.redis.status === 'ready' && params.queueKey) {
                    await params.redis.rpush(params.queueKey, id).catch(() => {});
                }
            }
        } catch {
            // Non-fatal per-job requeue guard
        }
    }
    return requeued;
}

export interface SpotLifecycleWatcherOptions {
    pollIntervalMs?: number;
    hostname?: string;
    instanceId?: string | null;
    redis?: Redis | null;
    metadataOpts?: Ec2MetadataClientOptions;
    onDrainTriggered: (notice: SpotTerminationNotice) => Promise<void> | void;
}

/**
 * Polls EC2 IMDSv2 + Redis drain keys to give active render/media workers a clean,
 * race-free drain before AWS Spot interruption or Auto Scaling termination.
 */
export class SpotLifecycleWatcher {
    private timer: NodeJS.Timeout | null = null;
    private triggered = false;

    constructor(private readonly opts: SpotLifecycleWatcherOptions) {}

    isDraining(): boolean {
        return this.triggered;
    }

    async pollOnce(): Promise<SpotTerminationNotice | null> {
        if (this.triggered) return null;

        const host = this.opts.hostname || os.hostname();
        if (await isHostMarkedDraining(this.opts.redis ?? null, host, this.opts.instanceId ?? null)) {
            await this.trigger({ reason: 'external-drain', action: 'redis-drain-flag' });
            return { reason: 'external-drain', action: 'redis-drain-flag' };
        }

        const imdsNotice = await checkEc2InterruptionNotice(this.opts.metadataOpts);
        if (imdsNotice) {
            await this.trigger(imdsNotice);
            return imdsNotice;
        }
        return null;
    }

    private async trigger(notice: SpotTerminationNotice): Promise<void> {
        if (this.triggered) return;
        this.triggered = true;
        if (notice.reason === 'spot-itn' || notice.reason === 'asg-terminating') {
            const host = this.opts.hostname || os.hostname();
            await markHostDraining(this.opts.redis ?? null, host, this.opts.instanceId ?? null).catch(() => {});
        }
        await this.opts.onDrainTriggered(notice);
    }

    start(): void {
        if (this.timer) return;
        const everyMs = Math.max(1000, this.opts.pollIntervalMs ?? 5000);
        this.timer = setInterval(() => {
            void this.pollOnce();
        }, everyMs);
        this.timer.unref?.();
    }

    stop(): void {
        if (this.timer) {
            clearInterval(this.timer);
            this.timer = null;
        }
    }
}

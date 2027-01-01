import { redis } from '../../../config/redis';
import { WorkerAutoscalerService } from '../../../services/infra/worker-autoscaler.service';

export type RenderJobModeKey = '2d' | '3d' | 'caption_editor';

export interface LiveQueueEtaEntry {
    queuePosition: number;
    aheadCount: number;
    estimatedStartSec: number;
    estimatedTotalSec: number;
    queueLabel: string;
}

export interface ModeDurationBaselines {
    '2d': number;
    '3d': number;
    caption_editor: number;
}

const DEFAULT_BASELINES: ModeDurationBaselines = {
    '2d': 180,
    '3d': 270,
    caption_editor: 60,
};

const RUNNING_STATUSES = ['PREPARING_SANDBOX', 'PLANNING', 'GENERATING_SCENES', 'RENDERING', 'UPLOADING'];
const ETA_BASELINE_REDIS_KEY = 'trimqa:va:eta_baselines:v1';

let baselineCache: { values: ModeDurationBaselines; expiresAtMs: number } | null = null;

export function classifyRenderJobMode(job: { instructions?: unknown; prompt?: string | null }): RenderJobModeKey {
    const ins = job?.instructions && typeof job.instructions === 'object' ? (job.instructions as Record<string, any>) : {};
    if (String(ins.jobType || '') === 'caption_editor') return 'caption_editor';
    const rawText = `${String(job?.prompt || '')} ${String(ins.style || '')} ${String(ins.videoMode || '')}`;
    if (/\b(3d|blender|roblox|three\.?js|webgl|glb|gltf|cutaway)\b/i.test(rawText) || ins.prefer3D === true) {
        return '3d';
    }
    return '2d';
}

export function formatEtaDurationText(totalSec: number): string {
    const s = Math.max(30, Math.round(totalSec));
    if (s < 90) return '~1 min';
    const totalMin = Math.max(1, Math.round(s / 60));
    if (totalMin < 60) return `~${totalMin} min`;
    const hours = Math.floor(totalMin / 60);
    const remMin = totalMin % 60;
    return remMin > 0 ? `~${hours} hr ${remMin} min` : `~${hours} hr`;
}

export function formatQueueEtaLabel(aheadCount: number, estimatedTotalSec: number): string {
    const eta = formatEtaDurationText(estimatedTotalSec);
    if (aheadCount <= 0) {
        return `Next in line (${eta})`;
    }
    return `${aheadCount} ahead (${eta})`;
}

function median(nums: number[]): number | null {
    if (nums.length === 0) return null;
    const sorted = [...nums].sort((a, b) => a - b);
    const mid = Math.floor(sorted.length / 2);
    return sorted.length % 2 === 0 ? (sorted[mid - 1] + sorted[mid]) / 2 : sorted[mid];
}

export async function getHistoricalModeBaselines(
    db: any,
    nowMs: number = Date.now(),
): Promise<ModeDurationBaselines> {
    if (baselineCache && nowMs < baselineCache.expiresAtMs) {
        return baselineCache.values;
    }
    if (redis && redis.status === 'ready') {
        try {
            const raw = await redis.get(ETA_BASELINE_REDIS_KEY);
            if (raw) {
                const parsed = JSON.parse(raw) as ModeDurationBaselines;
                if (parsed && typeof parsed['2d'] === 'number') {
                    baselineCache = { values: parsed, expiresAtMs: nowMs + 60_000 };
                    return parsed;
                }
            }
        } catch {}
    }
    const samples: Record<RenderJobModeKey, number[]> = { '2d': [], '3d': [], caption_editor: [] };
    try {
        const recent: Array<{ startedAt?: Date | string | null; completedAt?: Date | string | null; instructions?: unknown; prompt?: string | null }> =
            (await db?.videoRenderJob?.findMany?.({
                where: { status: 'COMPLETED', startedAt: { not: null }, completedAt: { not: null } },
                select: { startedAt: true, completedAt: true, instructions: true, prompt: true },
                orderBy: { completedAt: 'desc' },
                take: 45,
            })) || [];
        for (const r of recent) {
            if (!r.startedAt || !r.completedAt) continue;
            const sec = Math.round((new Date(r.completedAt).getTime() - new Date(r.startedAt).getTime()) / 1000);
            if (!Number.isFinite(sec) || sec < 15 || sec > 1200) continue;
            samples[classifyRenderJobMode(r)].push(sec);
        }
    } catch {}

    const values: ModeDurationBaselines = {
        '2d': Math.min(300, Math.max(90, Math.round(median(samples['2d']) ?? DEFAULT_BASELINES['2d']))),
        '3d': Math.min(420, Math.max(150, Math.round(median(samples['3d']) ?? DEFAULT_BASELINES['3d']))),
        caption_editor: Math.min(180, Math.max(30, Math.round(median(samples.caption_editor) ?? DEFAULT_BASELINES.caption_editor))),
    };
    baselineCache = { values, expiresAtMs: nowMs + 60_000 };
    if (redis && redis.status === 'ready') {
        void redis.set(ETA_BASELINE_REDIS_KEY, JSON.stringify(values), 'EX', 60).catch(() => {});
    }
    return values;
}

/**
 * Simulates cluster worker slots with a min-heap across running jobs & queued jobs
 * so every QUEUED video receives an honest turn count (`Next in line` / `N ahead`)
 * and dynamically calibrated ETA without ever exposing internal server counts.
 */
export function simulateQueueEtas(params: {
    nowMs: number;
    runningJobs: Array<{ id: string; progressPercent?: number | null; startedAt?: Date | string | null; instructions?: unknown; prompt?: string | null }>;
    queuedJobs: Array<{ id: string; queuedAt?: Date | string | null; attemptCount?: number | null; instructions?: unknown; prompt?: string | null }>;
    baselines: ModeDurationBaselines;
    totalSlots: number;
    wakeDelaySec?: number;
    wakingSlotsCount?: number;
}): Map<string, LiveQueueEtaEntry> {
    const out = new Map<string, LiveQueueEtaEntry>();
    if (params.queuedJobs.length === 0) return out;

    const k = Math.max(1, Math.floor(params.totalSlots || 4));
    const wakeDelaySec = Math.max(0, Number(params.wakeDelaySec || 0));
    const wakingSlots =
        params.wakingSlotsCount != null
            ? Math.max(0, Math.min(k, Math.floor(params.wakingSlotsCount)))
            : wakeDelaySec > 0
              ? k
              : 0;
    const warmSlots = Math.max(0, k - wakingSlots);
    const slotFinishSec: number[] = Array.from({ length: k }, (_, idx) => (idx < warmSlots ? 0 : wakeDelaySec));

    // Seed earliest slots with currently RUNNING jobs' remaining time.
    for (let i = 0; i < Math.min(k, params.runningJobs.length); i++) {
        const rj = params.runningJobs[i];
        const mode = classifyRenderJobMode(rj);
        const base = params.baselines[mode];
        const pct = Math.max(0, Math.min(99, Number(rj.progressPercent || 0)));
        const remByPct = base * (1 - pct / 100);
        let rem = remByPct;
        if (rj.startedAt) {
            const elapsedSec = Math.max(0, (params.nowMs - new Date(rj.startedAt).getTime()) / 1000);
            const remByClock = Math.max(20, base - elapsedSec);
            rem = pct >= 15 ? (remByPct * 0.7 + remByClock * 0.3) : remByClock;
        }
        slotFinishSec[i] = Math.max(20, Math.round(rem));
    }

    // Order queued jobs matching render-worker priority & FIFO claim order.
    const priorityOf = (j: { attemptCount?: number | null; instructions?: unknown }): number => {
        const ins = j.instructions && typeof j.instructions === 'object' ? (j.instructions as Record<string, any>) : {};
        if (String(ins.jobType || '') === 'caption_editor' && Number(ins.durationSec || 60) <= 90) return 0;
        const attempts = Number(j.attemptCount || 0);
        const planId = String(ins?.billingSnapshot?.planId || '').toLowerCase();
        const planTier = String(ins?.billingSnapshot?.planTier || '').toUpperCase();
        if (
            attempts === 0 &&
            (['pro_1500', 'creator_1000', 'trial', 'pro', 'creator', 'scale'].includes(planId) ||
                ['PRO', 'SCALE', 'CREATOR', 'TRIAL'].includes(planTier))
        ) {
            return 1;
        }
        if (attempts === 0) return 2;
        return 3;
    };

    const orderedQueued = [...params.queuedJobs].sort((a, b) => {
        const pa = priorityOf(a);
        const pb = priorityOf(b);
        if (pa !== pb) return pa - pb;
        const ta = a.queuedAt ? new Date(a.queuedAt).getTime() : 0;
        const tb = b.queuedAt ? new Date(b.queuedAt).getTime() : 0;
        if (ta !== tb) return ta - tb;
        return String(a.id).localeCompare(String(b.id));
    });

    slotFinishSec.sort((a, b) => a - b);

    for (let idx = 0; idx < orderedQueued.length; idx++) {
        const q = orderedQueued[idx];
        const mode = classifyRenderJobMode(q);
        const ownBase = params.baselines[mode];
        const earliestStart = slotFinishSec[0];
        const aheadCount = idx;
        const estimatedStartSec = Math.max(0, Math.round(earliestStart));
        const estimatedTotalSec = Math.max(30, estimatedStartSec + ownBase);

        out.set(String(q.id), {
            queuePosition: aheadCount + 1,
            aheadCount,
            estimatedStartSec,
            estimatedTotalSec,
            queueLabel: formatQueueEtaLabel(aheadCount, estimatedTotalSec),
        });

        slotFinishSec[0] = earliestStart + ownBase;
        slotFinishSec.sort((a, b) => a - b);
    }

    return out;
}

export async function computeLiveQueueEtasForDb(
    db: any,
    nowMs: number = Date.now(),
): Promise<Map<string, LiveQueueEtaEntry>> {
    try {
        const [runningJobs, queuedJobs, baselines, poolStatus] = await Promise.all([
            db?.videoRenderJob
                ?.findMany?.({
                    where: { status: { in: RUNNING_STATUSES } },
                    select: { id: true, progressPercent: true, startedAt: true, instructions: true, prompt: true },
                    orderBy: { startedAt: 'asc' },
                    take: 64,
                })
                .catch(() => []) ?? [],
            db?.videoRenderJob
                ?.findMany?.({
                    where: { status: 'QUEUED' },
                    select: { id: true, queuedAt: true, attemptCount: true, instructions: true, prompt: true },
                    orderBy: [{ queuedAt: 'asc' }, { id: 'asc' }],
                    take: 1000,
                })
                .catch(() => []) ?? [],
            getHistoricalModeBaselines(db, nowMs),
            WorkerAutoscalerService.getRenderPoolLiveStatus().catch(() => ({
                configuredWorkers: 1,
                slotsPerWorker: 4,
                totalCapacitySlots: 4,
                wakingSlotsCount: 0,
                anyActiveNodeWaking: false,
            })),
        ]);

        return simulateQueueEtas({
            nowMs,
            runningJobs: Array.isArray(runningJobs) ? runningJobs : [],
            queuedJobs: Array.isArray(queuedJobs) ? queuedJobs : [],
            baselines,
            totalSlots: Math.max(1, poolStatus.totalCapacitySlots || 4),
            wakeDelaySec: poolStatus.anyActiveNodeWaking ? 35 : 0,
            wakingSlotsCount: (poolStatus as any).wakingSlotsCount,
        });
    } catch {
        return new Map();
    }
}

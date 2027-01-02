import { execFile } from 'child_process';
import fs from 'fs';
import os from 'os';
import path from 'path';
import Redis from 'ioredis';
import { Worker } from 'bullmq';
import { PrismaClient } from '../../../packages/db/generated/client';
import {
    SandboxRenderError,
    estimateJobContainerRequirement,
    flushActiveJobCheckpoints,
    runIsolatedRenderJob,
    setWorkerPrismaClient,
} from './sandbox-runner';
import {
    ContainerLane,
    HOST_MAX_CONTAINERS,
    computeAutoHostContainerLimit,
    getHostContainerStatus,
    hasHostContainerHeadroom,
} from './host-container-semaphore';
import {
    SpotLifecycleWatcher,
    isHostMarkedDraining,
    markHostDraining,
    publishWorkerNodePresence,
    requeueInterruptedJobsForDrain,
    resolveEc2InstanceId,
} from './spot-lifecycle';
import { checkWorkerResources, reportWorkerHeartbeat } from './health-check';
import { startAuthSessionWorker } from './auth-sessions';
import { startCharacterGenerationWorker } from './character-generator';
import {
    recoverOrphanedCarouselSessions,
    startCarouselWorker,
    triggerCarouselWorkerTick,
} from './carousel-worker';
import { parseWorkerQuotaError } from './quota-parser';
import { getProviderDisplayName, providerPriorityRank } from './adapters/types';

function boundedWorkerDbUrl(): string | undefined {
    const raw = process.env.DATABASE_URL?.trim();
    if (!raw) return undefined;
    try {
        const u = new URL(raw);
        if (!u.searchParams.has('connection_limit')) u.searchParams.set('connection_limit', '6');
        if (!u.searchParams.has('pool_timeout')) u.searchParams.set('pool_timeout', '15');
        return u.toString();
    } catch {
        return raw;
    }
}

const workerDbUrl = boundedWorkerDbUrl();
const prisma = new PrismaClient(workerDbUrl ? { datasources: { db: { url: workerDbUrl } } } : undefined) as any;
setWorkerPrismaClient(prisma);
const WORKER_ID = process.env.RENDER_WORKER_ID || `${os.hostname()}-${process.pid}`;
const RENDER_QUEUE_KEY = 'trimqa:video_agent:render_queue';
const RENDER_BULLMQ_NAME = 'trimqa-video-agent-render';
const DEFAULT_CONCURRENCY = computeAutoHostContainerLimit();
// Never claim more concurrent renders out of QUEUED than the host's Docker container ceiling.
const MAX_CONCURRENCY = Math.max(
    1,
    Math.min(HOST_MAX_CONTAINERS, Number(process.env.MAX_CONCURRENT_RENDERS || DEFAULT_CONCURRENCY)),
);
const MAX_ACTIVE_PER_USER = Math.max(1, Number(process.env.MAX_ACTIVE_RENDERS_PER_USER || 2));
const MAX_ACTIVE_PER_PROJECT = 1;
const POLL_INTERVAL_MS = Math.max(1000, Number(process.env.RENDER_POLL_INTERVAL_MS || 3000));
const ORPHAN_CHECK_INTERVAL_MS = 60_000;
const ORPHAN_ACTIVE_GRACE_MS = 90_000;
const WORKER_LEASE_STALE_MS = 180_000;
const RUNNING_STATUSES = ['PREPARING_SANDBOX', 'PLANNING', 'GENERATING_SCENES', 'RENDERING', 'UPLOADING'];

let activeJobs = 0;
const activeJobIds = new Set<string>();
let shuttingDown = false;
let idleSinceMs: number | null = Date.now();
let resolvedInstanceId: string | null = null;
let publishPresenceRef: (() => Promise<void>) | null = null;
let sandboxReadyCache: { ok: boolean; checkedAtMs: number } = { ok: false, checkedAtMs: 0 };
let lastSandboxNotReadyLogMs = 0;

async function isSandboxReadyForClaim(): Promise<boolean> {
    const now = Date.now();
    const ttlMs = sandboxReadyCache.ok ? 60_000 : 15_000;
    if (sandboxReadyCache.checkedAtMs > 0 && now - sandboxReadyCache.checkedAtMs < ttlMs) {
        return sandboxReadyCache.ok;
    }
    const imageName = process.env.RENDER_SANDBOX_IMAGE || 'trimqa/render-sandbox:latest';
    const ok = await new Promise<boolean>((resolve) => {
        execFile('docker', ['image', 'inspect', imageName, '--format', '{{.Id}}'], { timeout: 4000 }, (err) => {
            resolve(!err);
        });
    });
    sandboxReadyCache = { ok, checkedAtMs: now };
    return ok;
}

/** Safe update that silently returns { count: 0 } if the job/project was deleted mid-render (avoids P2025 crash). */
async function safeUpdateJob(jobId: string, data: Record<string, any>): Promise<boolean> {
    const res = await prisma.videoRenderJob.updateMany({ where: { id: jobId }, data });
    return Number(res?.count || 0) > 0;
}

export function isContainerRunningForJob(
    jobId: string,
    runningDescriptors: Set<string>,
    inFlightIds: Set<string> = new Set()
): boolean {
    if (inFlightIds.has(jobId)) return true;
    const prefix10 = `trimqa-render-${jobId.slice(0, 10)}-`;
    const exact12 = `trimqa-render-${jobId.slice(0, 12)}`;
    const exactLabel = `job:${jobId}`;
    if (runningDescriptors.has(exact12) || runningDescriptors.has(exactLabel)) {
        return true;
    }
    for (const desc of runningDescriptors) {
        if (desc.startsWith(prefix10)) return true;
    }
    return false;
}
let scheduleTickRef: (() => void) | null = null;
let redisPubClient: Redis | null = null;

function providerDisplayName(provider: string): string {
    return getProviderDisplayName(provider);
}

function projectScopeKey(userId: string, projectId?: string | null): string {
    return `${userId}:${String(projectId || '').trim()}`;
}

function isAccountQuotaActivelyExhausted(
    acc: { quotaExhaustedAt?: Date | string | null; quotaResetAt?: Date | string | null } | null | undefined,
    now: Date = new Date()
): boolean {
    if (!acc || !acc.quotaExhaustedAt) return false;
    if (!acc.quotaResetAt) return true;
    const resetMs = new Date(acc.quotaResetAt).getTime();
    return Number.isFinite(resetMs) && resetMs > now.getTime();
}

function pickBestConnectedFallback(
    accounts: any[],
    excludedIds: Set<string>,
    now: Date
): any | null {
    const eligible = accounts.filter(
        (a) =>
            a &&
            a.status === 'CONNECTED' &&
            !excludedIds.has(String(a.id)) &&
            !isAccountQuotaActivelyExhausted(a, now)
    );
    if (eligible.length === 0) return null;
    eligible.sort((a, b) => {
        const aNeverExhausted = !a.quotaExhaustedAt ? 0 : 1;
        const bNeverExhausted = !b.quotaExhaustedAt ? 0 : 1;
        if (aNeverExhausted !== bNeverExhausted) return aNeverExhausted - bNeverExhausted;
        if (Boolean(a.isDefault) !== Boolean(b.isDefault)) return a.isDefault ? -1 : 1;
        return providerPriorityRank(String(a.provider)) - providerPriorityRank(String(b.provider));
    });
    return eligible[0];
}

export async function pushRenderJobWakeup(jobId: string): Promise<void> {
    try {
        if (redisPubClient && redisPubClient.status === 'ready') {
            await redisPubClient.rpush(RENDER_QUEUE_KEY, jobId);
        }
    } catch {
        // DB polling tick handles wakeup cleanly as fallback
    }
}

export function extractHumanRenderFailureReason(rawMessage: string): string {
    const cleaned = String(rawMessage || '')
        .replace(/https?:\/\/[^\s]*keys\/[^\s]*/gi, '[redacted-key-url]')
        .replace(/sk-[A-Za-z0-9_-]{12,}/g, '[redacted-key]')
        .replace(/\r/g, '');
    const lower = cleaned.toLowerCase();

    if (lower.includes('cli-native') || lower.includes('failed to map segment from shared object')) {
        return 'CLI native addon could not load inside sandbox (/tmp noexec). Retry on updated worker or switch AI model.';
    }
    if (lower.includes('spawn ffmpeg enoent')) {
        return 'FFmpeg binary was unavailable on the worker while finalizing HLS/MP4 media.';
    }
    if (lower.includes('exit 124') || lower.includes('timed out')) {
        return 'Render timed out after reaching sandbox time limit. Tap Continue to resume from your saved checkpoint.';
    }

    const lines = cleaned
        .split('\n')
        .map((l) => l.trim())
        .filter((l) => l && !/^=+$/.test(l) && !/^>/.test(l) && !/^at\s+/.test(l));

    const priorityLine =
        lines.find((l) => /^(?:error|failed|fatal|exception|unprocess|remotion|ffmpeg)/i.test(l)) ||
        lines[lines.length - 1] ||
        lines[0];

    const summary = (priorityLine || 'Could not finish creating your video. Tap Continue to resume.')
        .replace(/^Sandbox render failed\s*\([^)]*\)\s*:\s*/i, '')
        .replace(/^Error:\s*/i, '')
        .trim();

    return summary ? summary.slice(0, 420) : 'Could not finish creating your video. Tap Continue to resume.';
}

async function notifyBackend(jobId: string): Promise<void> {
    const baseUrl = (process.env.BACKEND_INTERNAL_URL || '').trim().replace(/\/+$/, '');
    const secret = (process.env.RENDER_WORKER_SECRET || '').trim();
    if (!baseUrl || !secret) return;
    try {
        await fetch(`${baseUrl}/internal/video-agent/jobs/${encodeURIComponent(jobId)}/notify`, {
            method: 'POST',
            headers: { 'x-render-worker-secret': secret },
        });
    } catch (err: any) {
        console.warn(`[render-worker] Notify failed for job ${jobId}:`, err?.message || err);
    }
}

export async function tryFailoverProjectJobOnQuota(
    db: any,
    job: any,
    opts: {
        resetAt?: Date | null;
        exhaustedMessage: string;
        partialBundleKey?: string | null;
        logsSnippet?: string | null;
        now?: Date;
    }
): Promise<{ switched: boolean; nextProvider?: string; nextAccountId?: string }> {
    const now = opts.now ?? new Date();
    const scopedProjectId = String(job.projectId || '').trim();

    if (job.agentAccountId) {
        await db.userVideoAgentAccount
            .update({
                where: { id: job.agentAccountId },
                data: {
                    quotaExhaustedAt: now,
                    quotaResetAt: opts.resetAt ?? null,
                    lastQuotaMessage: opts.exhaustedMessage,
                    lastError: opts.exhaustedMessage,
                },
            })
            .catch(() => {});
    }

    const inst =
        job.instructions && typeof job.instructions === 'object'
            ? { ...(job.instructions as Record<string, any>) }
            : {};
    const prevTried: string[] = Array.isArray(inst.triedAccountIds)
        ? inst.triedAccountIds.map((x: unknown) => String(x)).filter(Boolean)
        : [];
    const triedSet = new Set<string>([...prevTried, ...(job.agentAccountId ? [String(job.agentAccountId)] : [])]);

    const projectAccounts: any[] =
        (await db.userVideoAgentAccount
            .findMany({
                where: {
                    userId: job.userId,
                    projectId: scopedProjectId,
                    status: 'CONNECTED',
                },
            })
            .catch(() => [])) || [];

    const fallback = pickBestConnectedFallback(projectAccounts, triedSet, now);
    if (!fallback) {
        return { switched: false };
    }

    const prevHistory = Array.isArray(inst.failoverHistory) ? inst.failoverHistory : [];
    const nextBundleKey = opts.partialBundleKey || job.sourceBundleKey || null;
    const prevProvider = job.provider;
    const fromLabel = providerDisplayName(prevProvider);
    const toLabel = providerDisplayName(fallback.provider);
    const switchMessage = `Switched to ${toLabel} (${fromLabel} credits exhausted) — resuming automatically...`;

    await db.videoRenderJob.update({
        where: { id: job.id },
        data: {
            status: 'QUEUED',
            agentAccountId: fallback.id,
            provider: fallback.provider,
            errorCode: null,
            errorMessage: null,
            completedAt: null,
            ...(nextBundleKey ? { sourceBundleKey: nextBundleKey } : {}),
            ...(opts.logsSnippet ? { logsSnippet: opts.logsSnippet } : {}),
            progressPercent: Math.max(8, Number(job.progressPercent || 0)),
            progressMessage: switchMessage,
            instructions: {
                ...inst,
                resumeCheckpoint: Boolean(nextBundleKey),
                failoverFromAccountId: job.agentAccountId || null,
                triedAccountIds: Array.from(triedSet),
                failoverHistory: [
                    ...prevHistory,
                    {
                        fromProvider: prevProvider,
                        fromAccountId: job.agentAccountId || null,
                        toProvider: fallback.provider,
                        toAccountId: fallback.id,
                        reason: 'AGENT_QUOTA_REACHED',
                        at: now.toISOString(),
                    },
                ],
            },
        },
    });

    await pushRenderJobWakeup(job.id);
    console.log(`[render-worker] Auto-failover for job ${job.id} (${scopedProjectId || 'default'}): ${prevProvider} -> ${fallback.provider}`);
    return { switched: true, nextProvider: String(fallback.provider), nextAccountId: String(fallback.id) };
}

export async function claimNextEligibleJob(
    db: any,
    opts: {
        maxActivePerUser?: number;
        now?: Date;
        workerId?: string;
        allowHeavy?: boolean;
        hasSlotForJob?: (lane: ContainerLane, memoryMb: number) => boolean;
    } = {}
): Promise<any | null> {
    const now = opts.now ?? new Date();
    const maxPerUser = opts.maxActivePerUser ?? MAX_ACTIVE_PER_USER;
    const workerId = opts.workerId || WORKER_ID;
    const allowHeavy = opts.allowHeavy !== false;

    // Count actively rendering jobs strictly per project (max 1 active build per project)
    // AND per user so multiple projects can progress while a single project stays strictly FIFO.
    const activeRows: Array<{ userId: string; projectId?: string | null }> = await db.videoRenderJob.findMany({
        where: { status: { in: RUNNING_STATUSES } },
        select: { userId: true, projectId: true },
    });
    const activeByUser = new Map<string, number>();
    const activeByProject = new Map<string, number>();
    for (const r of activeRows) {
        activeByUser.set(r.userId, (activeByUser.get(r.userId) || 0) + 1);
        const pKey = projectScopeKey(r.userId, r.projectId);
        activeByProject.set(pKey, (activeByProject.get(pKey) || 0) + 1);
    }

    // Fair round-robin selection across ALL 1,000+ queued jobs in Postgres (eliminates take: 50 starvation)
    let candidates: any[] = [];
    if (typeof db.$queryRawUnsafe === 'function') {
        try {
            candidates = await db.$queryRawUnsafe(
                `
                WITH ranked AS (
                    SELECT j.*,
                           ROW_NUMBER() OVER (
                               PARTITION BY j."userId", COALESCE(j."projectId", '')
                               ORDER BY j."queuedAt" ASC, j.id ASC
                           ) AS project_rank,
                           CASE
                               WHEN COALESCE(j.instructions->>'jobType','') = 'caption_editor'
                                    AND (
                                        CASE WHEN COALESCE(j.instructions->>'durationSec', '') ~ '^[0-9]+(\.[0-9]+)?$'
                                             THEN (j.instructions->>'durationSec')::numeric
                                             ELSE 60
                                        END
                                    ) <= 90 THEN 0
                               WHEN j."attemptCount" = 0
                                    AND LOWER(COALESCE(j.instructions->'billingSnapshot'->>'planId', '')) IN ('pro_1500', 'creator_1000', 'trial', 'pro', 'creator', 'scale') THEN 1
                               WHEN j."attemptCount" = 0 THEN 2
                               ELSE 3
                           END AS priority_tier
                    FROM "video_render_jobs" j
                    WHERE j.status = 'QUEUED'
                )
                SELECT *
                FROM ranked
                WHERE project_rank = 1
                ORDER BY priority_tier ASC, "queuedAt" ASC, id ASC
                LIMIT 100
                `
            );
        } catch {
            candidates = [];
        }
    }

    if (!candidates || candidates.length === 0) {
        candidates = await db.videoRenderJob.findMany({
            where: { status: 'QUEUED' },
            orderBy: [{ queuedAt: 'asc' }, { id: 'asc' }],
            take: 500,
        });
    }
    if (!candidates || candidates.length === 0) return null;

    for (const candidate of candidates) {
        const pKey = projectScopeKey(candidate.userId, candidate.projectId);
        if ((activeByProject.get(pKey) || 0) >= MAX_ACTIVE_PER_PROJECT) {
            continue;
        }
        if ((activeByUser.get(candidate.userId) || 0) >= maxPerUser) {
            continue;
        }

        const insObj = candidate?.instructions && typeof candidate.instructions === 'object'
            ? (candidate.instructions as Record<string, unknown>)
            : null;
        const isDeterministicCaptionJob = Boolean(insObj && insObj.jobType === 'caption_editor');
        const capDur = Number(insObj?.durationSec || 60);
        const isFastLaneJob = (isDeterministicCaptionJob && capDur <= 90) || insObj?.lane === 'fast';
        if (!allowHeavy && !isFastLaneJob) {
            continue;
        }
        const req = estimateJobContainerRequirement({
            prompt: candidate.prompt,
            instructions: insObj,
        });
        const slotCheck = opts.hasSlotForJob ?? ((l: ContainerLane, memMb: number) => hasHostContainerHeadroom(l, memMb));
        if (!slotCheck(req.lane, req.memoryMb)) {
            continue;
        }
        // Before spinning up Docker, check if target account is connected and non-exhausted;
        // if exhausted, auto-switch inside the SAME project before starting.
        // Deterministic caption_editor jobs do not depend on external CLI OAuth/quota.
        if (!isDeterministicCaptionJob) {
            const currentAcc = candidate.agentAccountId
                ? await db.userVideoAgentAccount.findUnique({ where: { id: candidate.agentAccountId } }).catch(() => null)
                : null;
            if (!currentAcc || currentAcc.status !== 'CONNECTED' || isAccountQuotaActivelyExhausted(currentAcc, now)) {
                const switched = await tryFailoverProjectJobOnQuota(db, candidate, {
                    resetAt: currentAcc?.quotaResetAt ? new Date(currentAcc.quotaResetAt) : null,
                    exhaustedMessage:
                        currentAcc?.lastQuotaMessage ||
                        `${providerDisplayName(candidate.provider)} credits exhausted.`,
                    now,
                });
                if (!switched.switched) {
                    await db.videoRenderJob.updateMany({
                        where: { id: candidate.id, status: 'QUEUED' },
                        data: {
                            status: 'FAILED',
                            errorCode: !currentAcc || currentAcc.status !== 'CONNECTED' ? 'AGENT_NOT_CONNECTED' : 'AGENT_QUOTA_REACHED',
                            errorMessage: !currentAcc || currentAcc.status !== 'CONNECTED'
                                ? 'Linked AI engine was disconnected. Reconnect to continue.'
                                : 'All connected AI engines in this project have exhausted credits.',
                            progressMessage: 'Credits exhausted across project engines.',
                            completedAt: now,
                        },
                    });
                    continue;
                }
                const updatedCandidate = await db.videoRenderJob.findUnique({ where: { id: candidate.id } }).catch(() => null);
                if (!updatedCandidate || updatedCandidate.status !== 'QUEUED') continue;
                Object.assign(candidate, updatedCandidate);
            }
        }

        // Atomic claim with worker lease identity so multi-worker nodes never double-claim or overwrite each other
        const claimed = await db.videoRenderJob.updateMany({
            where: { id: candidate.id, status: 'QUEUED' },
            data: {
                status: 'PREPARING_SANDBOX',
                workerId,
                workerHeartbeatAt: now,
                startedAt: now,
                attemptCount: { increment: 1 },
                progressPercent: Math.max(5, Number(candidate.progressPercent || 0)),
                progressMessage: isDeterministicCaptionJob
                    ? 'Preparing Shorts Caption & Media Sandbox...'
                    : `Building with ${providerDisplayName(candidate.provider)}...`,
            },
        });
        if (claimed.count === 0) continue;

        return db.videoRenderJob.findUnique({ where: { id: candidate.id } });
    }

    return null;
}

async function claimNextJob(): Promise<any | null> {
    if (!(await isSandboxReadyForClaim())) {
        const now = Date.now();
        if (now - lastSandboxNotReadyLogMs > 60_000) {
            lastSandboxNotReadyLogMs = now;
            console.warn('[render-worker] Deferring queue claim: sandbox image is not built/ready yet.');
        }
        return null;
    }
    return claimNextEligibleJob(prisma, {
        allowHeavy: hasHostContainerHeadroom('heavy'),
        hasSlotForJob: (lane, memMb) => hasHostContainerHeadroom(lane, memMb),
    });
}

async function processJob(job: any): Promise<void> {
    activeJobs++;
    idleSinceMs = null;
    activeJobIds.add(String(job.id));
    void publishPresenceRef?.();
    const jobStartMs = Date.now();
    const leaseTimer = setInterval(() => {
        void safeUpdateJob(job.id, { workerId: WORKER_ID, workerHeartbeatAt: new Date() }).catch(() => {});
    }, 30_000);
    try {
        const isDeterministicCaptionJob = Boolean(
            job?.instructions &&
            typeof job.instructions === 'object' &&
            (job.instructions as Record<string, unknown>).jobType === 'caption_editor',
        );
        const account = job.agentAccountId
            ? await prisma.userVideoAgentAccount.findUnique({ where: { id: job.agentAccountId } }).catch(() => null)
            : null;
        if (!isDeterministicCaptionJob && (!account || account.status !== 'CONNECTED')) {
            throw new Error('AGENT_NOT_CONNECTED: Linked agent account is disconnected or expired.');
        }

        let parentSourceBundleKey: string | null = null;
        if (job.parentJobId) {
            const parent = await prisma.videoRenderJob.findFirst({
                where: { id: job.parentJobId, userId: job.userId },
                select: { sourceBundleKey: true },
            });
            parentSourceBundleKey = parent?.sourceBundleKey || null;
        }

        const out = await runIsolatedRenderJob({
            job,
            account: isDeterministicCaptionJob ? null : account,
            parentSourceBundleKey,
            isCancelled: async () => {
                const latest = await prisma.videoRenderJob.findUnique({
                    where: { id: job.id },
                    select: { status: true },
                });
                // Abort sandbox cleanly if job was cancelled OR deleted (e.g. project deleted mid-render)
                return !latest || latest.status === 'CANCELLED';
            },
            onProgress: async (status, progressPercent, progressMessage) => {
                await safeUpdateJob(job.id, { status, progressPercent, progressMessage });
            },
            onCheckpoint: async (sourceBundleKey) => {
                await safeUpdateJob(job.id, { sourceBundleKey });
            },
            onUpdatedCredentialBundle: async (encrypted, keyId) => {
                if (!isDeterministicCaptionJob && account?.id) {
                    await prisma.userVideoAgentAccount.update({
                        where: { id: account.id },
                        data: { credentialBundleEnc: encrypted, credentialKeyId: keyId, lastUsedAt: new Date() },
                    });
                }
            },
        });

        const instBeforeUpdate =
            job.instructions && typeof job.instructions === 'object'
                ? { ...(job.instructions as Record<string, unknown>) }
                : {};
        if (out.transcriptText) {
            instBeforeUpdate.transcriptText = out.transcriptText;
        }
        if (out.captionEditorOutputs) {
            instBeforeUpdate.captionEditorOutputs = out.captionEditorOutputs;
        }

        const updated = await safeUpdateJob(job.id, {
            status: 'COMPLETED',
            progressPercent: 100,
            progressMessage: isDeterministicCaptionJob ? 'Your captioned short is ready!' : 'Your AI video is ready!',
            errorCode: null,
            errorMessage: null,
            instructions: instBeforeUpdate,
            outputVideoKey: out.outputVideoKey,
            outputVideoUrl: out.outputVideoUrl,
            outputThumbnailKey: out.outputThumbnailKey,
            outputThumbnailUrl: out.outputThumbnailUrl,
            sourceBundleKey: out.sourceBundleKey,
            durationMs: out.durationMs,
            computeDurationMs: Date.now() - jobStartMs,
            fileSizeBytes: out.fileSizeBytes,
            logsSnippet: out.logsSnippet,
            completedAt: new Date(),
        });
        if (!updated) {
            console.warn(`[render-worker] Job ${job.id} no longer exists in DB (skipped completion update).`);
            return;
        }
        if (!isDeterministicCaptionJob && account?.id) {
            await prisma.userVideoAgentAccount.update({
                where: { id: account.id },
                data: {
                    lastUsedAt: new Date(),
                    lastError: null,
                    quotaExhaustedAt: null,
                    quotaResetAt: null,
                    lastQuotaMessage: null,
                },
            });
        }
        const inst =
            job.instructions && typeof job.instructions === 'object'
                ? (job.instructions as Record<string, unknown>)
                : {};
        if (out.capsuleResult) {
            const cap = out.capsuleResult;
            const scopedProjectId = String(job.projectId || '').trim();
            await (prisma as any).videoAgentTemplateCapsule
                ?.upsert?.({
                    where: {
                        userId_projectId_templateId: {
                            userId: job.userId,
                            projectId: scopedProjectId,
                            templateId: cap.templateId,
                        },
                    },
                    create: {
                        userId: job.userId,
                        projectId: scopedProjectId,
                        templateId: cap.templateId,
                        capsuleR2Key: cap.capsuleR2Key,
                        capsuleSha256: cap.capsuleSha256,
                        capsuleBytes: cap.capsuleBytes,
                        renderCount: 1,
                        learnedSummaryMd: cap.learnedSummaryMd,
                        reusableFiles: cap.reusableFiles,
                        lastUsedAt: new Date(),
                    },
                    update: {
                        capsuleR2Key: cap.capsuleR2Key,
                        capsuleSha256: cap.capsuleSha256,
                        capsuleBytes: cap.capsuleBytes,
                        renderCount: { increment: 1 },
                        ...(cap.learnedSummaryMd ? { learnedSummaryMd: cap.learnedSummaryMd } : {}),
                        reusableFiles: cap.reusableFiles,
                        lastUsedAt: new Date(),
                    },
                })
                .catch(() => {});
        }
        if (job.styleId && !String(job.styleId).startsWith('official_')) {
            await prisma.videoAgentStyle
                .updateMany({
                    where: { id: job.styleId, userId: job.userId },
                    data: {
                        usageCount: { increment: 1 },
                        lastUsedAt: new Date(),
                        ...(out.learnedStyleNotes ? { learnedNotesMd: out.learnedStyleNotes } : {}),
                    },
                })
                .catch(() => {});
        } else if (out.learnedStyleNotes) {
            // Auto-evolve this project's persistent personal memory style (isolated per project)
            try {
                const scopedProjectId = String(job.projectId || '').trim();
                const autoName = 'My Personal Style (Auto)';
                const existingAuto = await prisma.videoAgentStyle.findFirst({
                    where: { userId: job.userId, projectId: scopedProjectId, name: autoName },
                });
                if (existingAuto) {
                    await prisma.videoAgentStyle.update({
                        where: { id: existingAuto.id },
                        data: {
                            usageCount: { increment: 1 },
                            lastUsedAt: new Date(),
                            learnedNotesMd: out.learnedStyleNotes,
                            ...(typeof inst.aspectRatio === 'string' ? { preferredAspectRatio: inst.aspectRatio } : {}),
                            ...(typeof inst.voiceMode === 'string' ? { preferredVoiceMode: inst.voiceMode } : {}),
                            ...(typeof inst.voiceId === 'string' ? { preferredVoiceId: inst.voiceId } : {}),
                        },
                    });
                } else {
                    const existingCount = await prisma.videoAgentStyle.count({
                        where: { userId: job.userId, projectId: scopedProjectId },
                    });
                    await prisma.videoAgentStyle.create({
                        data: {
                            userId: job.userId,
                            projectId: scopedProjectId,
                            name: autoName,
                            description: 'Automatically learned from your past 2D renders and preferences.',
                            guidelinesPrompt: 'Maintain consistency with my past successful 2D motion renders and caption/audio pacing.',
                            learnedNotesMd: out.learnedStyleNotes,
                            usageCount: 1,
                            isDefault: existingCount === 0,
                            lastUsedAt: new Date(),
                            preferredAspectRatio: typeof inst.aspectRatio === 'string' ? inst.aspectRatio : '9:16',
                            preferredVoiceMode: typeof inst.voiceMode === 'string' ? inst.voiceMode : 'ai_voice',
                            preferredVoiceId: typeof inst.voiceId === 'string' ? inst.voiceId : 'auto',
                        },
                    });
                }
            } catch {
                // Non-fatal
            }
        }
        await notifyBackend(job.id);
        console.log(`[render-worker] Completed job ${job.id}`);
    } catch (err: any) {
        const message = String(err?.message || 'Render job failed.');
        if (message.startsWith('JOB_CANCELLED:')) {
            console.log(`[render-worker] Job ${job.id} cancelled cleanly.`);
            return;
        }
        const computeDurationMs = Date.now() - jobStartMs;
        const partialBundleKey = err instanceof SandboxRenderError ? err.sourceBundleKey : null;
        const logsSnippet = err instanceof SandboxRenderError && err.logsSnippet ? err.logsSnippet : message.slice(0, 2000);
        const lower = message.toLowerCase();
        const quotaInfo = parseWorkerQuotaError(message);

        let errorCode = message.split(':')[0] || 'RENDER_FAILED';
        const exactReason = extractHumanRenderFailureReason(message);
        let progressMessage = 'Failed — tap card to inspect details or switch model.';
        let userErrorMessage = exactReason;

        const isDockerInfraErr =
            lower.includes('unable to find image') ||
            lower.includes('pull access denied') ||
            lower.includes('cannot connect to the docker daemon') ||
            lower.includes('is the docker daemon running');

        if (isDockerInfraErr) {
            errorCode = 'SANDBOX_IMAGE_MISSING';
            progressMessage = 'Render worker environment is updating. Tap Continue in a couple of minutes.';
            userErrorMessage = progressMessage;
        } else if (quotaInfo.isQuotaError) {
            errorCode = 'AGENT_QUOTA_REACHED';
            const waitLabel = quotaInfo.humanWaitLabel ? ` Resets in ${quotaInfo.humanWaitLabel}.` : '';
            progressMessage = `AI credits exhausted.${waitLabel} Connect another account to continue from saved progress.`;
            userErrorMessage = progressMessage;

            const failover = await tryFailoverProjectJobOnQuota(prisma, job, {
                resetAt: quotaInfo.resetAt,
                exhaustedMessage: progressMessage,
                partialBundleKey,
                logsSnippet,
            }).catch(() => ({ switched: false }));
            if (failover.switched) {
                return;
            }
        } else if (lower.includes('unauthorized') || lower.includes('login') || lower.includes('authentication')) {
            errorCode = 'AGENT_AUTH_EXPIRED';
            progressMessage = 'Your linked AI account session expired. Please reconnect in AI Studio.';
            userErrorMessage = progressMessage;
            await prisma.userVideoAgentAccount
                .update({
                    where: { id: job.agentAccountId },
                    data: { lastError: progressMessage },
                })
                .catch(() => {});
        }
        console.error(`[render-worker] Job ${job.id} failed (${errorCode}):`, message);
        const markedFailed = await safeUpdateJob(job.id, {
            status: 'FAILED',
            errorCode,
            errorMessage: userErrorMessage.slice(0, 1000),
            progressMessage,
            computeDurationMs,
            logsSnippet,
            ...(partialBundleKey ? { sourceBundleKey: partialBundleKey } : {}),
            completedAt: new Date(),
        });
        if (markedFailed) {
            await notifyBackend(job.id);
        }
    } finally {
        clearInterval(leaseTimer);
        activeJobIds.delete(String(job.id));
        activeJobs--;
        if (activeJobs <= 0 && getHostContainerStatus().active <= 0) {
            idleSinceMs = Date.now();
        }
        void publishPresenceRef?.();
        scheduleTickRef?.();
    }
}

export async function recoverOrphanedJobsWithDeps(
    db: any,
    listRunningContainers: () => Promise<Set<string>>,
    options: {
        graceMs?: number;
        now?: Date;
        inFlightIds?: Set<string>;
        workerId?: string;
        leaseStaleMs?: number;
        onRecovered?: () => void;
    } = {}
): Promise<number> {
    const now = options.now ?? new Date();
    const graceMs = options.graceMs ?? 0;
    const inFlightIds = options.inFlightIds ?? new Set<string>();
    const currentWorkerId = options.workerId || WORKER_ID;
    const leaseStaleMs = options.leaseStaleMs ?? WORKER_LEASE_STALE_MS;
    const runningDescriptors = await listRunningContainers();

    const stuck = await db.videoRenderJob.findMany({
        where: {
            status: { in: RUNNING_STATUSES },
        },
        select: { id: true, status: true, startedAt: true, workerId: true, workerHeartbeatAt: true },
    });
    let recovered = 0;
    for (const j of stuck) {
        if (isContainerRunningForJob(String(j.id), runningDescriptors, inFlightIds)) continue;
        // Multi-worker safety: never kill another live worker's active render while its lease heartbeat is fresh
        const jobOwner = j.workerId ? String(j.workerId) : null;
        if (jobOwner && jobOwner !== currentWorkerId) {
            const hbMs = j.workerHeartbeatAt ? new Date(j.workerHeartbeatAt).getTime() : 0;
            if (hbMs > 0 && now.getTime() - hbMs < leaseStaleMs) {
                continue;
            }
        }
        if (graceMs > 0 && j.startedAt && now.getTime() - new Date(j.startedAt).getTime() < graceMs) {
            continue;
        }
        await db.videoRenderJob.updateMany({
            where: { id: j.id, status: { in: RUNNING_STATUSES } },
            data: {
                status: 'FAILED',
                errorCode: 'WORKER_INTERRUPTED',
                errorMessage: 'Video creation was interrupted. Tap Continue to pick up where it left off.',
                progressMessage: 'Interrupted. Tap Continue to resume.',
                completedAt: now,
            },
        });
        recovered++;
        console.warn(`[render-worker] Recovered orphaned active job ${j.id} (${j.status})`);
        if (options.onRecovered) {
            void notifyBackend(String(j.id)).catch(() => {});
        }
    }
    if (recovered > 0) {
        options.onRecovered?.();
    }
    return recovered;
}

async function listDockerContainerNames(): Promise<Set<string>> {
    return new Promise<Set<string>>((resolve) => {
        execFile(
            'docker',
            ['ps', '--format', '{{.Names}}\t{{.Label "trimqa.jobId"}}'],
            { timeout: 5000 },
            (err, stdout) => {
                if (err) {
                    resolve(new Set());
                    return;
                }
                const descriptors = new Set<string>();
                for (const rawLine of String(stdout || '').split(/\r?\n/)) {
                    const line = rawLine.trim();
                    if (!line) continue;
                    const [name, labelJobId] = line.split('\t');
                    if (name && name.trim()) descriptors.add(name.trim());
                    if (labelJobId && labelJobId.trim()) descriptors.add(`job:${labelJobId.trim()}`);
                }
                resolve(descriptors);
            }
        );
    });
}

async function recoverOrphanedJobs(graceMs = 0): Promise<void> {
    try {
        await recoverOrphanedJobsWithDeps(prisma, listDockerContainerNames, {
            graceMs,
            inFlightIds: graceMs > 0 ? activeJobIds : new Set<string>(),
            onRecovered: () => scheduleTickRef?.(),
        });
    } catch (err: any) {
        console.warn('[render-worker] Orphan recovery check skipped:', err?.message || err);
    }
}

const MIN_FREE_MB_FOR_EXTRA_SLOT = Math.max(600, Number(process.env.RENDER_MIN_FREE_MB_FOR_EXTRA_SLOT || 1200));

function hasMemoryHeadroomForSlot(currentActiveJobs: number): boolean {
    if (currentActiveJobs <= 0) return true;
    const freeMb = os.freemem() / (1024 * 1024);
    if (freeMb < MIN_FREE_MB_FOR_EXTRA_SLOT) {
        return false;
    }
    return true;
}

async function sweepStaleRenderTempDirs(maxAgeMs = 3 * 60 * 60 * 1000): Promise<void> {
    try {
        const tmpRoot = os.tmpdir();
        const entries = await fs.promises.readdir(tmpRoot).catch(() => []);
        const cutoff = Date.now() - maxAgeMs;
        for (const name of entries) {
            if (!name.startsWith('trimqa-job-') && !name.startsWith('trimqa-render-')) continue;
            const fullPath = path.join(tmpRoot, name);
            try {
                const st = await fs.promises.stat(fullPath);
                if (st.mtimeMs < cutoff) {
                    await fs.promises.rm(fullPath, { recursive: true, force: true }).catch(() => {});
                }
            } catch {}
        }
    } catch {}
}

async function main() {
    resolvedInstanceId = await resolveEc2InstanceId().catch(() => null);
    console.log(
        `[render-worker:${WORKER_ID}] Starting (maxConcurrency=${MAX_CONCURRENCY}, maxActivePerProject=${MAX_ACTIVE_PER_PROJECT}, ec2Instance=${resolvedInstanceId || 'non-ec2'})...`,
    );
    await recoverOrphanedJobs(0);
    await recoverOrphanedCarouselSessions(prisma);
    const redisUrl = process.env.REDIS_URL?.trim();
    let redisSub: Redis | null = null;
    let bullWorker: Worker | null = null;
    if (redisUrl) {
        try {
            redisSub = new Redis(redisUrl, {
                maxRetriesPerRequest: null,
                lazyConnect: true,
                retryStrategy: (times) => (times > 3 ? 5000 : 1000),
            });
            redisSub.on('error', () => {});
            await redisSub.connect();
            redisPubClient = redisSub.duplicate({ lazyConnect: true, retryStrategy: (t) => (t > 3 ? 5000 : 1000) });
            redisPubClient.on('error', () => {});
            await redisPubClient.connect().catch(() => {});

            bullWorker = new Worker(
                RENDER_BULLMQ_NAME,
                async () => {
                    scheduleTickRef?.();
                },
                {
                    connection: redisSub.duplicate({ maxRetriesPerRequest: null, enableReadyCheck: false }),
                    concurrency: MAX_CONCURRENCY,
                },
            );
            bullWorker.on('error', () => {});
            const carouselSub = redisSub.duplicate({ maxRetriesPerRequest: null, enableReadyCheck: false });
            carouselSub.on('error', () => {});
            await carouselSub.subscribe('carousel:job-queued').catch(() => {});
            carouselSub.on('message', (channel: string) => {
                if (channel === 'carousel:job-queued') {
                    triggerCarouselWorkerTick();
                }
            });
            console.log('[render-worker] Connected to Redis + BullMQ queue.');
        } catch {
            redisSub?.disconnect();
            redisSub = null;
            console.warn('[render-worker] Redis unavailable; falling back to Postgres polling.');
        }
    } else {
        console.log('[render-worker] Using Postgres polling queue.');
    }

    const publishPresence = async () => {
        const containerStatus = getHostContainerStatus();
        const isBusy = activeJobs > 0 || containerStatus.active > 0;
        if (isBusy) {
            idleSinceMs = null;
        } else if (idleSinceMs === null) {
            idleSinceMs = Date.now();
        }
        await publishWorkerNodePresence(redisPubClient, {
            workerId: WORKER_ID,
            hostname: os.hostname(),
            instanceId: resolvedInstanceId,
            activeRenders: activeJobs,
            activeContainers: containerStatus.active,
            maxConcurrency: MAX_CONCURRENCY,
            freeMemMb: containerStatus.freeMemMb,
            draining: shuttingDown,
            idleSinceMs,
            updatedAtMs: Date.now(),
        });
    };
    publishPresenceRef = publishPresence;

    let tickScheduled = false;
    const tick = async () => {
        if (shuttingDown) return;
        if (await isHostMarkedDraining(redisPubClient, os.hostname(), resolvedInstanceId)) {
            void shutdown('external-drain');
            return;
        }
        while (activeJobs < MAX_CONCURRENCY && !shuttingDown) {
            if (!hasMemoryHeadroomForSlot(activeJobs) || !hasHostContainerHeadroom('fast', 1500)) {
                console.warn(
                    `[render-worker] Deferring extra concurrent slot (activeJobs=${activeJobs}, freeMem=${Math.round(os.freemem() / (1024 * 1024))}MB < ${MIN_FREE_MB_FOR_EXTRA_SLOT}MB)`
                );
                break;
            }
            const job = await claimNextJob().catch((err) => {
                console.error('[render-worker] claimNextJob error:', err?.message || err);
                return null;
            });
            if (!job) break;
            void processJob(job);
        }
    };
    scheduleTickRef = () => {
        if (tickScheduled || shuttingDown) return;
        tickScheduled = true;
        setImmediate(() => {
            tickScheduled = false;
            void tick();
        });
    };

    await sweepStaleRenderTempDirs();
    const effectivePollMs = redisSub ? Math.max(POLL_INTERVAL_MS, 6000) : POLL_INTERVAL_MS;
    const interval = setInterval(() => void tick(), effectivePollMs);
    const orphanInterval = setInterval(() => {
        void recoverOrphanedJobs(ORPHAN_ACTIVE_GRACE_MS);
        void sweepStaleRenderTempDirs();
    }, ORPHAN_CHECK_INTERVAL_MS);
    void tick();
    const authInterval = startAuthSessionWorker(prisma);
    const characterGenInterval = startCharacterGenerationWorker(prisma);
    const carouselInterval = startCarouselWorker(prisma);

    const runHealthCheck = async () => {
        const snap = await checkWorkerResources(activeJobs, MAX_CONCURRENCY).catch(() => null);
        if (snap) {
            if (snap.issues.length > 0) {
                console.warn(`[render-worker] Health ${snap.status}: ${snap.issues.join('; ')}`);
            } else {
                console.log(`[render-worker] Health ready (cpus=${snap.resources.cpuCount}, freeMem=${snap.resources.freeMemoryMb}MB)`);
            }
            await reportWorkerHeartbeat(snap);
        }
    };
    void runHealthCheck();
    void publishPresence();
    const healthInterval = setInterval(() => void runHealthCheck(), 60_000);
    const presenceInterval = setInterval(() => void publishPresence(), 15_000);

    const shutdown = async (reason = 'signal') => {
        if (shuttingDown) return;
        shuttingDown = true;
        console.log(`[render-worker:${WORKER_ID}] Graceful drain started (${reason}, activeJobs=${activeJobs})...`);
        const isInterruption = reason === 'spot-itn' || reason === 'asg-terminating';
        // Only AWS interruption signals mean the EC2 node itself is terminating; never mark host
        // draining on PM2 reloads (SIGTERM/SIGINT) or external-drain, or restarts loop forever.
        if (isInterruption) {
            await markHostDraining(redisPubClient, os.hostname(), resolvedInstanceId).catch(() => {});
        }
        await publishPresence().catch(() => {});
        spotWatcher.stop();
        clearInterval(interval);
        clearInterval(orphanInterval);
        clearInterval(authInterval);
        clearInterval(characterGenInterval);
        clearInterval(carouselInterval);
        clearInterval(healthInterval);
        clearInterval(presenceInterval);

        const drainMaxMs = Math.max(
            5000,
            Number(process.env.RENDER_SHUTDOWN_DRAIN_MS || (isInterruption ? 75_000 : 45_000)),
        );
        const deadline = Date.now() + drainMaxMs;
        while (activeJobs > 0 && Date.now() < deadline) {
            await new Promise((r) => setTimeout(r, 500));
        }

        if (activeJobIds.size > 0) {
            // Stop active containers cleanly before snapshotting /workspace/project to prevent tar file-changed corruption.
            for (const jid of activeJobIds) {
                const prefix = `trimqa-render-${jid.slice(0, 10)}-`;
                await new Promise<void>((resolve) => {
                    execFile('docker', ['ps', '-q', '--filter', `name=${prefix}`], { timeout: 3000 }, (err, out) => {
                        const cids = !err ? String(out || '').split(/\s+/).filter(Boolean) : [];
                        if (cids.length === 0) return resolve();
                        execFile('docker', ['kill', ...cids], { timeout: 5000 }, () => resolve());
                    });
                });
            }
            const flushedCheckpoints = await flushActiveJobCheckpoints(activeJobIds).catch(() => ({} as Record<string, string>));
            for (const [jid, bundleKey] of Object.entries(flushedCheckpoints)) {
                await safeUpdateJob(jid, { sourceBundleKey: bundleKey }).catch(() => {});
            }
            const requeued = await requeueInterruptedJobsForDrain({
                db: prisma,
                activeJobIds,
                runningStatuses: RUNNING_STATUSES,
                redis: redisPubClient,
                queueKey: RENDER_QUEUE_KEY,
            });
            if (requeued > 0) {
                console.warn(`[render-worker:${WORKER_ID}] Requeued ${requeued} interrupted job(s) with preserved checkpoints back to QUEUED before exit.`);
            }
        }

        if (bullWorker) {
            await bullWorker.close().catch(() => {});
        }
        if (redisPubClient) {
            await redisPubClient.quit().catch(() => {});
        }
        if (redisSub) {
            await redisSub.quit().catch(() => {});
        }
        await prisma.$disconnect().catch(() => {});
        process.exit(0);
    };

    const spotWatcher = new SpotLifecycleWatcher({
        hostname: os.hostname(),
        instanceId: resolvedInstanceId,
        redis: redisPubClient,
        onDrainTriggered: async (notice) => {
            console.warn(`[render-worker:${WORKER_ID}] Interruption/drain signal received (${notice.reason}: ${notice.action || 'n/a'}).`);
            await shutdown(notice.reason);
        },
    });
    spotWatcher.start();

    process.on('SIGTERM', () => void shutdown('SIGTERM'));
    process.on('SIGINT', () => void shutdown('SIGINT'));

    // Optional Redis wakeup loop for lower latency than polling (only pops when worker has spare capacity)
    if (redisSub) {
        while (!shuttingDown) {
            try {
                if (activeJobs >= MAX_CONCURRENCY) {
                    await new Promise((r) => setTimeout(r, 500));
                    continue;
                }
                await redisSub.blpop(RENDER_QUEUE_KEY, 5);
                void tick();
            } catch {
                await new Promise((r) => setTimeout(r, 2000));
            }
        }
    }
}

if (typeof require !== 'undefined' && require.main === module) {
    void main();
}

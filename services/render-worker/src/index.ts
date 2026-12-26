import { execFile } from 'child_process';
import Redis from 'ioredis';
import { PrismaClient } from '../../../packages/db-social-studio/generated/client';
import { SandboxRenderError, runIsolatedRenderJob } from './sandbox-runner';
import { checkWorkerResources, reportWorkerHeartbeat } from './health-check';
import { startAuthSessionWorker } from './auth-sessions';
import { parseWorkerQuotaError } from './quota-parser';

const prisma = new PrismaClient() as any;
const RENDER_QUEUE_KEY = 'trimqa:video_agent:render_queue';
const MAX_CONCURRENCY = Math.max(1, Number(process.env.MAX_CONCURRENT_RENDERS || 1));
const MAX_ACTIVE_PER_USER = Math.max(1, Number(process.env.MAX_ACTIVE_RENDERS_PER_USER || 2));
const POLL_INTERVAL_MS = Math.max(1000, Number(process.env.RENDER_POLL_INTERVAL_MS || 3000));
const RUNNING_STATUSES = ['PREPARING_SANDBOX', 'PLANNING', 'GENERATING_SCENES', 'RENDERING', 'UPLOADING'];

let activeJobs = 0;
let shuttingDown = false;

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

async function claimNextJob(): Promise<any | null> {
    const candidates: any[] = await prisma.videoRenderJob.findMany({
        where: { status: 'QUEUED' },
        orderBy: { queuedAt: 'asc' },
        take: 25,
    });
    if (!candidates || candidates.length === 0) return null;

    // Count actively rendering jobs per user so each user runs at most MAX_ACTIVE_PER_USER (2)
    // concurrently, while additional jobs stay cleanly Pending (`QUEUED`) until a slot opens.
    const activeRows: Array<{ userId: string }> = await prisma.videoRenderJob.findMany({
        where: { status: { in: RUNNING_STATUSES } },
        select: { userId: true },
    });
    const activeByUser = new Map<string, number>();
    for (const r of activeRows) {
        activeByUser.set(r.userId, (activeByUser.get(r.userId) || 0) + 1);
    }

    const eligible = candidates.find((c) => (activeByUser.get(c.userId) || 0) < MAX_ACTIVE_PER_USER);
    if (!eligible) return null;

    // Atomic claim so multiple workers never run the same job twice
    const claimed = await prisma.videoRenderJob.updateMany({
        where: { id: eligible.id, status: 'QUEUED' },
        data: {
            status: 'PREPARING_SANDBOX',
            startedAt: new Date(),
            attemptCount: { increment: 1 },
            progressPercent: 5,
            progressMessage: 'Starting your video...',
        },
    });
    if (claimed.count === 0) return null;

    return prisma.videoRenderJob.findUnique({ where: { id: eligible.id } });
}

async function processJob(job: any): Promise<void> {
    activeJobs++;
    const jobStartMs = Date.now();
    try {
        const account = await prisma.userVideoAgentAccount.findUnique({ where: { id: job.agentAccountId } });
        if (!account || account.status !== 'CONNECTED') {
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
            account,
            parentSourceBundleKey,
            isCancelled: async () => {
                const latest = await prisma.videoRenderJob.findUnique({
                    where: { id: job.id },
                    select: { status: true },
                });
                return latest?.status === 'CANCELLED';
            },
            onProgress: async (status, progressPercent, progressMessage) => {
                await prisma.videoRenderJob.update({
                    where: { id: job.id },
                    data: { status, progressPercent, progressMessage },
                });
            },
            onUpdatedCredentialBundle: async (encrypted, keyId) => {
                await prisma.userVideoAgentAccount.update({
                    where: { id: account.id },
                    data: { credentialBundleEnc: encrypted, credentialKeyId: keyId, lastUsedAt: new Date() },
                });
            },
        });

        const instBeforeUpdate =
            job.instructions && typeof job.instructions === 'object'
                ? { ...(job.instructions as Record<string, unknown>) }
                : {};
        if (out.transcriptText) {
            instBeforeUpdate.transcriptText = out.transcriptText;
        }

        await prisma.videoRenderJob.update({
            where: { id: job.id },
            data: {
                status: 'COMPLETED',
                progressPercent: 100,
                progressMessage: 'Your 2D video is ready!',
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
            },
        });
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
        const inst =
            job.instructions && typeof job.instructions === 'object'
                ? (job.instructions as Record<string, unknown>)
                : {};
        if (job.styleId) {
            await prisma.videoAgentStyle
                .updateMany({
                    where: { id: job.styleId, userId: job.userId },
                    data: {
                        usageCount: { increment: 1 },
                        lastUsedAt: new Date(),
                        ...(out.learnedStyleNotes ? { learnedNotesMd: out.learnedStyleNotes } : {}),
                        ...(typeof inst.aspectRatio === 'string' ? { preferredAspectRatio: inst.aspectRatio } : {}),
                        ...(typeof inst.voiceMode === 'string' ? { preferredVoiceMode: inst.voiceMode } : {}),
                        ...(typeof inst.voiceId === 'string' ? { preferredVoiceId: inst.voiceId } : {}),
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
                            preferredVoiceId: typeof inst.voiceId === 'string' ? inst.voiceId : 'ryan',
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
        let progressMessage = 'Paused. Tap Continue to resume.';
        let userErrorMessage = 'Could not finish creating your video. Tap Continue to resume.';

        if (quotaInfo.isQuotaError) {
            errorCode = 'AGENT_QUOTA_REACHED';
            const waitLabel = quotaInfo.humanWaitLabel ? ` Resets in ${quotaInfo.humanWaitLabel}.` : '';
            progressMessage = `AI credits exhausted.${waitLabel} Connect another account to continue from saved progress.`;
            userErrorMessage = progressMessage;
            await prisma.userVideoAgentAccount
                .update({
                    where: { id: job.agentAccountId },
                    data: {
                        quotaExhaustedAt: new Date(),
                        quotaResetAt: quotaInfo.resetAt,
                        lastQuotaMessage: progressMessage,
                        lastError: progressMessage,
                    },
                })
                .catch(() => {});
        } else if (lower.includes('unauthorized') || lower.includes('login') || lower.includes('authentication')) {
            errorCode = 'AGENT_AUTH_EXPIRED';
            progressMessage = 'Your linked AI account session expired. Please reconnect in AI 2D Studio.';
            userErrorMessage = progressMessage;
            await prisma.userVideoAgentAccount
                .update({
                    where: { id: job.agentAccountId },
                    data: { lastError: progressMessage },
                })
                .catch(() => {});
        }
        console.error(`[render-worker] Job ${job.id} failed (${errorCode}):`, message);
        await prisma.videoRenderJob.update({
            where: { id: job.id },
            data: {
                status: 'FAILED',
                errorCode,
                errorMessage: userErrorMessage.slice(0, 1000),
                progressMessage,
                computeDurationMs,
                logsSnippet,
                ...(partialBundleKey ? { sourceBundleKey: partialBundleKey } : {}),
                completedAt: new Date(),
            },
        });
        await notifyBackend(job.id);
    } finally {
        activeJobs--;
    }
}

async function recoverOrphanedJobs(): Promise<void> {
    try {
        const runningNames = await new Promise<Set<string>>((resolve) => {
            execFile('docker', ['ps', '--format', '{{.Names}}'], { timeout: 5000 }, (err, stdout) => {
                if (err) {
                    resolve(new Set());
                    return;
                }
                const set = new Set(
                    String(stdout || '')
                        .split(/\r?\n/)
                        .map((s) => s.trim())
                        .filter(Boolean)
                );
                resolve(set);
            });
        });

        const stuck = await prisma.videoRenderJob.findMany({
            where: {
                status: { in: ['PREPARING_SANDBOX', 'PLANNING', 'GENERATING_SCENES', 'RENDERING', 'UPLOADING'] },
            },
            select: { id: true, status: true, startedAt: true },
        });
        for (const j of stuck) {
            const cname = `trimqa-render-${String(j.id).slice(0, 12)}`;
            if (runningNames.has(cname)) continue;
            await prisma.videoRenderJob.update({
                where: { id: j.id },
                data: {
                    status: 'FAILED',
                    errorCode: 'WORKER_INTERRUPTED',
                    errorMessage: 'Video creation was interrupted. Tap Continue to pick up where it left off.',
                    progressMessage: 'Interrupted. Tap Continue to resume.',
                    completedAt: new Date(),
                },
            });
            console.warn(`[render-worker] Recovered orphaned active job ${j.id} (${j.status})`);
        }
    } catch (err: any) {
        console.warn('[render-worker] Orphan recovery check skipped:', err?.message || err);
    }
}

async function main() {
    console.log(`[render-worker] Starting (maxConcurrency=${MAX_CONCURRENCY})...`);
    await recoverOrphanedJobs();
    const redisUrl = process.env.REDIS_URL;
    let redisSub: Redis | null = null;
    if (redisUrl && !redisUrl.includes('127.0.0.1') && !redisUrl.includes('localhost')) {
        try {
            redisSub = new Redis(redisUrl, {
                maxRetriesPerRequest: null,
                lazyConnect: true,
                retryStrategy: (times) => (times > 2 ? null : 1000),
            });
            redisSub.on('error', () => {});
            await redisSub.connect();
            console.log('[render-worker] Connected to Redis queue.');
        } catch {
            redisSub?.disconnect();
            redisSub = null;
            console.warn('[render-worker] Redis unavailable; falling back to Postgres polling.');
        }
    } else {
        console.log('[render-worker] Using Postgres polling queue.');
    }

    const tick = async () => {
        if (shuttingDown) return;
        while (activeJobs < MAX_CONCURRENCY && !shuttingDown) {
            const job = await claimNextJob().catch(() => null);
            if (!job) break;
            void processJob(job);
        }
    };

    const interval = setInterval(() => void tick(), POLL_INTERVAL_MS);
    void tick();
    const authInterval = startAuthSessionWorker(prisma);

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
    const healthInterval = setInterval(() => void runHealthCheck(), 60_000);

    const shutdown = async () => {
        shuttingDown = true;
        clearInterval(interval);
        clearInterval(authInterval);
        clearInterval(healthInterval);
        if (redisSub) {
            await redisSub.quit().catch(() => {});
        }
        await prisma.$disconnect().catch(() => {});
        process.exit(0);
    };

    process.on('SIGTERM', () => void shutdown());
    process.on('SIGINT', () => void shutdown());

    // Optional Redis wakeup loop for lower latency than polling
    if (redisSub) {
        while (!shuttingDown) {
            try {
                await redisSub.blpop(RENDER_QUEUE_KEY, 5);
                void tick();
            } catch {
                await new Promise((r) => setTimeout(r, 2000));
            }
        }
    }
}

void main();

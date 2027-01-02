import { spawn } from 'child_process';
import crypto from 'crypto';
import fs from 'fs';
import http from 'http';
import os from 'os';
import path from 'path';
import { AgentProviderAdapter, AgentProviderId } from './adapters/types';
import { claudeCodeAdapter } from './adapters/claude-code';
import { antigravityAdapter } from './adapters/antigravity';
import { devinAdapter } from './adapters/devin';
import {
    codexCliAdapter,
    kiroCliAdapter,
    clineCliAdapter,
    gooseCliAdapter,
    kiloCodeAdapter,
    githubCopilotAdapter,
    geminiCliAdapter,
    opencodeAdapter,
    qwenCodeAdapter,
    aiderCliAdapter,
    mistralVibeAdapter,
    rovoDevAdapter,
} from './adapters/extra-cli-adapters';
import { downloadArtifactFromR2, materializeHlsToMp4, uploadArtifactToR2 } from './r2-uploader';
import { ContainerLane, acquireHostContainerSlot, parseMemoryLimitMb } from './host-container-semaphore';
import { decryptCredentialBundle, encryptCredentialBundle } from './vault';
import { PrismaClient } from '../../../packages/db/generated/client';

let sharedWorkerPrisma: any = null;
export function setWorkerPrismaClient(client: any): void {
    sharedWorkerPrisma = client;
}
function getWorkerPrisma(): any {
    if (!sharedWorkerPrisma) {
        sharedWorkerPrisma = new PrismaClient();
    }
    return sharedWorkerPrisma;
}

function isUserOwnedMediaKey(key: string, userId: string): boolean {
    if (!key || key.includes('..')) return false;
    return (
        key.startsWith(`video-agent-uploads/${userId}/`) ||
        key.startsWith(`library-media/${userId}/`) ||
        key.startsWith(`library-raw/${userId}/`)
    );
}

/**
 * Ensures the workspace filename carries the actual container extension matching `resolvedKey`
 * (e.g. `.mp4` for materialized HLS `.m3u8` streams, `.webp`/`.m4a` for transcoded Library items).
 */
function resolveWorkspaceAssetFilename(rawFilename: string | undefined, resolvedKey: string, fallbackName: string): string {
    const rawSafe = String(rawFilename || fallbackName).replace(/[^a-zA-Z0-9._-]/g, '_') || fallbackName;
    const stem = rawSafe.replace(/\.[^.]+$/, '') || fallbackName;
    if (resolvedKey.endsWith('.m3u8')) {
        return `${stem}.mp4`;
    }
    const keyExt = path.posix.extname(resolvedKey).toLowerCase();
    if (keyExt && (resolvedKey.startsWith('library-media/') || rawSafe === stem)) {
        return `${stem}${keyExt}`;
    }
    return rawSafe;
}

/**
 * Resolves `library-raw/{userId}/{assetId}/...` (or `library-media/...`) to the latest compressed
 * `library-media/...` R2 key, waiting briefly if the Library compression worker is actively compressing it.
 */
export async function resolveLibraryKeyForRender(
    rawKey: string,
    userId: string,
    onWaiting?: () => Promise<void> | void,
): Promise<string> {
    const match = rawKey.match(/^library-(?:raw|media)\/([^/]+)\/([^/]+)\//);
    if (!match || match[1] !== userId) return rawKey;
    const assetId = match[2];
    const deadline = Date.now() + 6 * 60_000;
    let notifiedWait = false;
    while (true) {
        const asset = await getWorkerPrisma().studioMediaAsset
            ?.findFirst?.({
                where: { id: assetId, userId, deletedAt: null },
                select: { r2Key: true, hlsMasterKey: true, rawR2Key: true, compressionStatus: true },
            })
            .catch(() => null);
        if (!asset) return rawKey;
        if (asset.compressionStatus === 'ready' && (asset.hlsMasterKey || asset.r2Key)) {
            return String(asset.hlsMasterKey || asset.r2Key);
        }
        const stillWorking =
            asset.compressionStatus === 'uploading' ||
            asset.compressionStatus === 'queued' ||
            asset.compressionStatus === 'processing' ||
            asset.compressionStatus === 'compressing';
        if (!stillWorking || Date.now() >= deadline) {
            return String(asset.hlsMasterKey || asset.r2Key || asset.rawR2Key || rawKey);
        }
        if (!notifiedWait && onWaiting) {
            notifiedWait = true;
            await Promise.resolve(onWaiting()).catch(() => {});
        }
        await new Promise((r) => setTimeout(r, 2000));
    }
}

export const MAX_CAPSULE_CACHE_BYTES = Math.max(
    512 * 1024 * 1024,
    Number(process.env.RENDER_CAPSULE_CACHE_MAX_MB || 5120) * 1024 * 1024,
);

export function resolveDefaultCapsuleCacheDir(env: Record<string, string | undefined> = process.env): string {
    const explicit = env.RENDER_CAPSULE_CACHE_DIR?.trim();
    if (explicit) return explicit;
    const nvmeDir = '/var/cache/trimqa-capsules';
    try {
        if (process.platform !== 'win32' && (fs.existsSync(nvmeDir) || fs.existsSync('/var/cache'))) {
            fs.mkdirSync(nvmeDir, { recursive: true, mode: 0o777 });
            return nvmeDir;
        }
    } catch {}
    return path.join(os.tmpdir(), 'trimqa-capsules');
}

export function buildExpectedCapsuleR2Key(
    userId: string,
    projectId: string | null | undefined,
    templateId: string,
): string {
    const safeUser = String(userId || '').trim();
    const scopedPid = String(projectId || '_root').trim().replace(/[^a-zA-Z0-9._-]/g, '_') || '_root';
    const safeTpl = String(templateId || 'tpl').trim().replace(/[^a-zA-Z0-9._-]/g, '_') || 'tpl';
    return `video-agent/capsules/${safeUser}/${scopedPid}/${safeTpl}/capsule.tar.gz`;
}

export function pruneCapsuleCacheLru(cacheDir: string, maxBytes: number = MAX_CAPSULE_CACHE_BYTES): number {
    if (!cacheDir || !fs.existsSync(cacheDir)) return 0;
    const files: Array<{ full: string; mtimeMs: number; size: number }> = [];
    let total = 0;
    const walk = (dir: string, depth = 0) => {
        if (depth > 3) return;
        for (const ent of fs.readdirSync(dir, { withFileTypes: true })) {
            const full = path.join(dir, ent.name);
            try {
                if (ent.isDirectory()) walk(full, depth + 1);
                else if (ent.isFile()) {
                    const st = fs.statSync(full);
                    total += st.size;
                    files.push({ full, mtimeMs: st.mtimeMs, size: st.size });
                }
            } catch {}
        }
    };
    walk(cacheDir);
    if (total <= maxBytes) return 0;
    files.sort((a, b) => a.mtimeMs - b.mtimeMs);
    let evicted = 0;
    const targetBytes = Math.floor(maxBytes * 0.8);
    for (const f of files) {
        if (total <= targetBytes) break;
        try {
            fs.rmSync(f.full, { force: true });
            total -= f.size;
            evicted += f.size;
        } catch {}
    }
    return evicted;
}

export function ensurePersistentCapsuleCacheDir(
    cacheDir: string = resolveDefaultCapsuleCacheDir(),
    maxBytes: number = MAX_CAPSULE_CACHE_BYTES,
): string | null {
    try {
        fs.mkdirSync(cacheDir, { recursive: true, mode: 0o777 });
        pruneCapsuleCacheLru(cacheDir, maxBytes);
        return cacheDir;
    } catch {
        return null;
    }
}

export const SANDBOX_IMAGE = process.env.RENDER_SANDBOX_IMAGE || 'trimqa/render-sandbox:latest';
const SANDBOX_PIDS_LIMIT = process.env.RENDER_SANDBOX_PIDS_LIMIT || '2048';
const SANDBOX_TIMEOUT_MS = Number(process.env.RENDER_SANDBOX_TIMEOUT_MS || 30 * 60 * 1000);
const STALL_TIMEOUT_MS = Number(process.env.RENDER_STALL_TIMEOUT_MS || 10 * 60 * 1000);
const DEFAULT_WEBPACK_CACHE_DIR =
    process.env.RENDER_WEBPACK_CACHE_DIR || path.join(os.tmpdir(), 'trimqa-remotion-webpack-cache');
const MAX_WEBPACK_CACHE_BYTES = Math.max(
    256 * 1024 * 1024,
    Number(process.env.RENDER_WEBPACK_CACHE_MAX_MB || 1536) * 1024 * 1024,
);

const HEAVY_3D_TOOL_IDS = new Set([
    'threejs_r3f_postprocessing',
    'rapier3d',
    'blender',
    'rbx_story_engine',
    'gl_html_renderer',
    'engineering_cutaway_3d',
]);

export interface SandboxResourceProfile {
    workloadClass: '2d' | '3d';
    memory: string;
    cpus: string;
}

/**
 * Classifies render jobs into 2D (`2800m` / `2 CPU` on multi-slot hosts) vs heavy 3D (`3800m`–`4200m` / `3 CPU`)
 * so concurrent 2D renders fit cleanly without starving co-located Postgres/Redis/API services.
 */
export function isCaptionEditorInstructions(instructions: unknown): boolean {
    return Boolean(instructions && typeof instructions === 'object' && (instructions as Record<string, unknown>).jobType === 'caption_editor');
}

export function estimateJobContainerRequirement(job: {
    prompt?: string;
    instructions?: Record<string, unknown> | null;
}): { lane: ContainerLane; memoryMb: number; workloadClass: '2d' | '3d' } {
    const ins = job?.instructions && typeof job.instructions === 'object' ? (job.instructions as Record<string, unknown>) : null;
    const isCaption = isCaptionEditorInstructions(ins);
    const durSec = Number(ins?.durationSec || 60);
    const lane: ContainerLane =
        (isCaption && (durSec === 0 || durSec <= 90)) || ins?.lane === 'fast' ? 'fast' : 'heavy';
    const profile = resolveSandboxResourceProfile({
        prompt: job?.prompt,
        instructions: ins,
    });
    return {
        lane,
        memoryMb: parseMemoryLimitMb(profile.memory, lane === 'fast' ? 2500 : 2800),
        workloadClass: profile.workloadClass,
    };
}

export function resolveSandboxResourceProfile(params: {
    prompt?: string;
    instructions?: Record<string, unknown> | null;
    cpuCount?: number;
    totalMemBytes?: number;
    env?: Record<string, string | undefined>;
}): SandboxResourceProfile {
    const env = params.env || process.env;
    const cpuCount = Math.max(1, params.cpuCount ?? os.cpus().length);
    const totalMemBytes = Math.max(1, params.totalMemBytes ?? os.totalmem());
    const instructions = params.instructions || {};
    if (isCaptionEditorInstructions(instructions)) {
        return {
            workloadClass: '2d',
            memory: env.RENDER_CAPTION_EDITOR_MEMORY?.trim() || '2500m',
            cpus: env.RENDER_SANDBOX_CPUS?.trim() || String(Math.max(1, Math.min(2, cpuCount))),
        };
    }
    const prompt = String(params.prompt || '');
    const simplicityOnly = /\b(simple 2d|minimalist flat|no 3d|skip 3d|plain text only)\b/i.test(prompt);
    const toolPlan = (instructions.toolPlan && typeof instructions.toolPlan === 'object'
        ? (instructions.toolPlan as Record<string, any>)
        : null);
    const selectedTools = Array.isArray(toolPlan?.selectedTools) ? toolPlan.selectedTools.map(String) : [];

    const is3d =
        !simplicityOnly &&
        (String(instructions.stylePreset || '') === '3d_studio' ||
            toolPlan?.archetype === 'cinematic_3d_physics' ||
            selectedTools.some((t) => HEAVY_3D_TOOL_IDS.has(t)) ||
            /\b(3d|three\.?js|blender|roblox|rbx|webgl|rapier|n8ao|cutaway|jet engine|mechanical watch|human heart|robot arm|custom 3d model)\b/i.test(prompt));

    const maxConcurrent = Number(env.MAX_CONCURRENT_RENDERS || 0);
    const singleSlotHost = maxConcurrent === 1 || cpuCount < 4 || totalMemBytes < 6_500_000_000;
    const defaultCpus = is3d
        ? String(Math.max(1, Math.min(4, cpuCount >= 4 ? cpuCount - 1 : cpuCount)))
        : String(Math.max(1, Math.min(2, cpuCount)));
    const defaultMemory = is3d ? (singleSlotHost ? '4200m' : '3800m') : '2800m';

    return {
        workloadClass: is3d ? '3d' : '2d',
        memory: env.RENDER_SANDBOX_MEMORY?.trim() || defaultMemory,
        cpus: env.RENDER_SANDBOX_CPUS?.trim() || defaultCpus,
    };
}

/**
 * Prepares a host-persisted Webpack cache directory so ephemeral `--rm` containers reuse compiled
 * Remotion/Three.js modules instead of rebuilding from cold `/tmp` on every job.
 */
export function ensurePersistentWebpackCacheDir(
    cacheDir: string = DEFAULT_WEBPACK_CACHE_DIR,
    maxBytes: number = MAX_WEBPACK_CACHE_BYTES,
): string | null {
    try {
        fs.mkdirSync(cacheDir, { recursive: true, mode: 0o777 });
        fs.chmodSync(cacheDir, 0o777);

        // Opportunistic size cap check on top-level subdirs/files (prunes oldest entries if > 1.5 GB)
        const entries: Array<{ full: string; mtimeMs: number; size: number }> = [];
        let total = 0;
        const walkSize = (dir: string, depth = 0): number => {
            if (depth > 3) return 0;
            let bytes = 0;
            for (const ent of fs.readdirSync(dir, { withFileTypes: true })) {
                const full = path.join(dir, ent.name);
                try {
                    if (ent.isDirectory()) bytes += walkSize(full, depth + 1);
                    else if (ent.isFile()) bytes += fs.statSync(full).size;
                } catch {}
            }
            return bytes;
        };
        for (const ent of fs.readdirSync(cacheDir, { withFileTypes: true })) {
            const full = path.join(cacheDir, ent.name);
            try {
                const st = fs.statSync(full);
                const size = ent.isDirectory() ? walkSize(full) : st.size;
                total += size;
                entries.push({ full, mtimeMs: st.mtimeMs, size });
            } catch {}
        }
        if (total > maxBytes) {
            entries.sort((a, b) => a.mtimeMs - b.mtimeMs);
            for (const item of entries) {
                if (total <= maxBytes * 0.7) break;
                fs.rmSync(item.full, { recursive: true, force: true });
                total -= item.size;
            }
        }
        return cacheDir;
    } catch {
        return null;
    }
}

const PROVIDER_ADAPTERS: Record<AgentProviderId, AgentProviderAdapter> = {
    CLAUDE_CODE: claudeCodeAdapter,
    ANTIGRAVITY: antigravityAdapter,
    DEVIN: devinAdapter,
    CODEX_CLI: codexCliAdapter,
    KIRO_CLI: kiroCliAdapter,
    CLINE_CLI: clineCliAdapter,
    GOOSE_CLI: gooseCliAdapter,
    KILO_CODE: kiloCodeAdapter,
    GITHUB_COPILOT: githubCopilotAdapter,
    GEMINI_CLI: geminiCliAdapter,
    OPENCODE: opencodeAdapter,
    QWEN_CODE: qwenCodeAdapter,
    AIDER_CLI: aiderCliAdapter,
    MISTRAL_VIBE: mistralVibeAdapter,
    ROVO_DEV: rovoDevAdapter,
};

export function getAdapter(provider: AgentProviderId): AgentProviderAdapter {
    return PROVIDER_ADAPTERS[provider] || antigravityAdapter;
}

export async function tryReuseCachedPreEnhancedAssets(params: {
    assetsDir: string;
    projectDir: string;
    rawSourceAssets: Array<{ filename?: string; category?: string; sizeBytes?: number }>;
}): Promise<{
    reused: boolean;
    entries: Array<{ path: string; category: string; filename: string; mimeType: string; sizeBytes: number }>;
} | null> {
    if (!params.rawSourceAssets.length) return null;
    const cacheDir = path.join(params.projectDir, '.trimqa_cache');
    const cachedManifestPath = path.join(cacheDir, 'MANIFEST.json');
    const cachedReportPath = path.join(cacheDir, 'ENHANCEMENT_REPORT.json');
    if (!fs.existsSync(cachedManifestPath) || !fs.existsSync(cachedReportPath)) return null;

    try {
        const parsed: any[] = JSON.parse(await fs.promises.readFile(cachedManifestPath, 'utf8'));
        if (!Array.isArray(parsed) || parsed.length !== params.rawSourceAssets.length) return null;

        for (let i = 0; i < params.rawSourceAssets.length; i++) {
            const reqAsset = params.rawSourceAssets[i];
            const cachedEntry = parsed[i];
            if (!cachedEntry || typeof cachedEntry !== 'object') return null;
            const reqSafeName = String(reqAsset.filename || `asset_${i}`).replace(/[^a-zA-Z0-9._-]/g, '_');
            if (String(cachedEntry.filename || '') !== reqSafeName) return null;
            if (Number(reqAsset.sizeBytes || 0) > 0 && Number(cachedEntry.sizeBytes || 0) !== Number(reqAsset.sizeBytes || 0)) {
                return null;
            }
            const pubFile = String(cachedEntry.publicFile || '').trim();
            if (!pubFile) return null;
            const pubPath = path.join(params.projectDir, 'public', pubFile);
            if (!fs.existsSync(pubPath) || fs.statSync(pubPath).size <= 0) return null;
        }

        for (const f of ['MANIFEST.json', 'ENHANCEMENT_REPORT.json', 'CLIPS_ANALYSIS.json', 'merged_transcript.json', 'VIDEO_ANALYSIS.md', 'ASSET_ANALYSIS.md']) {
            const src = path.join(cacheDir, f);
            if (fs.existsSync(src)) {
                await fs.promises.copyFile(src, path.join(params.assetsDir, f));
            }
        }
        return {
            reused: true,
            entries: parsed.map((e) => ({
                path: String(e.path || ''),
                category: String(e.category || 'unknown'),
                filename: String(e.filename || ''),
                mimeType: String(e.mimeType || ''),
                sizeBytes: Number(e.sizeBytes || 0),
            })),
        };
    } catch {
        return null;
    }
}

export interface RunRenderJobInput {
    job: {
        id: string;
        userId: string;
        projectId?: string | null;
        agentAccountId: string;
        provider: AgentProviderId;
        parentJobId: string | null;
        styleId?: string | null;
        sourceBundleKey?: string | null;
        prompt: string;
        instructions: unknown;
        sourceAssetUrls: string[];
    };
    account?: {
        id: string;
        userId: string;
        provider: AgentProviderId;
        authMode: string;
        credentialBundleEnc: string | null;
    } | null;
    parentSourceBundleKey?: string | null;
    isCancelled?: () => Promise<boolean>;
    onProgress: (status: string, percent: number, message: string) => Promise<void>;
    onCheckpoint?: (sourceBundleKey: string) => Promise<void>;
    onUpdatedCredentialBundle: (encrypted: string, keyId: string) => Promise<void>;
}

const activeCheckpointFlushes = new Map<string, () => Promise<string | null>>();

export async function flushActiveJobCheckpoints(jobIds: Iterable<string>): Promise<Record<string, string>> {
    const out: Record<string, string> = {};
    for (const id of Array.from(jobIds)) {
        const fn = activeCheckpointFlushes.get(String(id));
        if (!fn) continue;
        try {
            const key = await fn();
            if (key) out[String(id)] = key;
        } catch {}
    }
    return out;
}

export interface CaptionEditorOutputFiles {
    srtKey?: string | null;
    srtUrl?: string | null;
    vttKey?: string | null;
    vttUrl?: string | null;
    assKey?: string | null;
    assUrl?: string | null;
    captionsJsonKey?: string | null;
    captionsJsonUrl?: string | null;
    extractedAudioKey?: string | null;
    extractedAudioUrl?: string | null;
    extractedAudioFormat?: string | null;
}

export interface RunRenderJobOutput {
    outputVideoKey: string;
    outputVideoUrl: string;
    outputThumbnailKey: string | null;
    outputThumbnailUrl: string | null;
    sourceBundleKey: string | null;
    durationMs: number | null;
    fileSizeBytes: number;
    logsSnippet: string;
    learnedStyleNotes?: string | null;
    transcriptText?: string | null;
    captionEditorOutputs?: CaptionEditorOutputFiles | null;
    capsuleResult?: {
        templateId: string;
        capsuleR2Key: string;
        capsuleSha256: string;
        capsuleBytes: number;
        learnedSummaryMd: string;
        reusableFiles: string[];
    } | null;
}

export class SandboxRenderError extends Error {
    sourceBundleKey: string | null;
    logsSnippet: string | null;
    constructor(message: string, sourceBundleKey: string | null = null, logsSnippet: string | null = null) {
        super(message);
        this.name = 'SandboxRenderError';
        this.sourceBundleKey = sourceBundleKey;
        this.logsSnippet = logsSnippet;
    }
}

export function parseStageFromLogs(
    chunk: string,
    lastPct: number
): { status: string; percent: number; message: string } | null {
    // Remotion frame counter: e.g. "Rendered 450/1800" or "450/1800 frames" or "Rendered 450 of 1800"
    const frameMatch = chunk.match(/(?:Rendered|Frames?)\s+(\d+)\s*(?:\/|of)\s*(\d+)/i);
    if (frameMatch) {
        const done = Number(frameMatch[1]);
        const total = Number(frameMatch[2]);
        if (total > 0 && done >= 0 && done <= total) {
            const pct = Math.min(83, Math.max(49, 49 + Math.round((done / total) * 34)));
            const ratioPct = Math.round((done / total) * 100);
            return {
                status: 'RENDERING',
                percent: Math.max(lastPct, pct),
                message: `Rendering video frames: ${done}/${total} (${ratioPct}%)`,
            };
        }
    }
    if (/\[enhance-media\]|Upscaling video|Cleaning voice/i.test(chunk)) {
        return {
            status: lastPct >= 80 ? 'RENDERING' : 'PLANNING',
            percent: lastPct >= 80 ? Math.max(lastPct, 85) : Math.max(lastPct, 19),
            message: lastPct >= 80 ? 'Upscaling video & mastering clarity...' : 'Enhancing source video quality & voice clarity...',
        };
    }
    if (/Finalizing faststart|Encoding audio|loudnorm|ffmpeg.*final\.mp4/i.test(chunk)) {
        return { status: 'RENDERING', percent: Math.max(lastPct, 84), message: 'Mastering audio (-14 LUFS) & finalizing MP4...' };
    }
    if (/Bundling/i.test(chunk)) {
        return { status: 'RENDERING', percent: Math.max(lastPct, 45), message: 'Bundling composition for 30fps render...' };
    }
    if (/whisper-transcribe/i.test(chunk)) {
        return { status: 'GENERATING_SCENES', percent: Math.max(lastPct, 28), message: 'Syncing word-level Whisper captions...' };
    }
    if (/tts-generate/i.test(chunk)) {
        return { status: 'GENERATING_SCENES', percent: Math.max(lastPct, 24), message: 'Synthesizing voiceover track...' };
    }
    return null;
}

export async function runDockerContainer(
    args: string[],
    timeoutMs: number,
    containerName: string,
    outDir: string,
    isCancelled?: () => Promise<boolean>,
    onLiveProgress?: (status: string, percent: number, message: string) => Promise<void>,
    lane: ContainerLane = 'heavy',
    memoryMb?: number,
): Promise<{ code: number; logs: string; cancelled: boolean }> {
    const slot = await acquireHostContainerSlot(containerName, isCancelled, lane, memoryMb);
    if (slot.cancelled) {
        return { code: 130, logs: 'Cancelled while waiting for host container slot.', cancelled: true };
    }
    try {
    return await new Promise((resolve) => {
        const proc = spawn('docker', args, { stdio: ['ignore', 'pipe', 'pipe'] });
        let logs = '';
        let cancelled = false;
        let finished = false;
        let lastSentPct = 15;
        let lastSentMsg = '';
        let lastSentAt = 0;
        let lastActivityAt = Date.now();
        let lastProgressRaw = '';

        const reportProgress = (status: string, percent: number, message: string) => {
            if (!onLiveProgress) return;
            const now = Date.now();
            const clampedPct = Math.min(84, Math.max(lastSentPct, Math.round(percent)));
            if (clampedPct === lastSentPct && message === lastSentMsg) return;
            if (clampedPct - lastSentPct < 1 && now - lastSentAt < 2500 && message === lastSentMsg) return;
            lastSentPct = clampedPct;
            lastSentMsg = message;
            lastSentAt = now;
            void onLiveProgress(status, clampedPct, message).catch(() => {});
        };

        const append = (chunk: Buffer) => {
            lastActivityAt = Date.now();
            const text = chunk.toString('utf8');
            logs += text;
            if (logs.length > 16_000) {
                logs = logs.slice(-16_000);
            }
            const parsed = parseStageFromLogs(text, lastSentPct);
            if (parsed) {
                reportProgress(parsed.status, parsed.percent, parsed.message);
            }
        };
        proc.stdout.on('data', append);
        proc.stderr.on('data', append);

        const cleanupAll = () => {
            clearTimeout(timer);
            clearInterval(progressPoll);
            clearInterval(stallCheck);
            if (cancelPoll) clearInterval(cancelPoll);
        };

        const progressFile = path.join(outDir, 'progress.json');
        const progressPoll = setInterval(() => {
            fs.promises
                .readFile(progressFile, 'utf8')
                .then((raw) => {
                    if (raw !== lastProgressRaw) {
                        lastProgressRaw = raw;
                        lastActivityAt = Date.now();
                    }
                    const obj = JSON.parse(raw);
                    if (typeof obj?.percent === 'number' && typeof obj?.message === 'string') {
                        const st = typeof obj?.status === 'string' && obj.status ? obj.status : 'GENERATING_SCENES';
                        reportProgress(st, obj.percent, obj.message);
                    }
                })
                .catch(() => {});
        }, 2000);

        const cancelPoll = isCancelled
            ? setInterval(() => {
                  isCancelled()
                      .then((stop) => {
                          if (stop && !cancelled && !finished) {
                              cancelled = true;
                              spawn('docker', ['kill', containerName], { stdio: 'ignore' });
                              try {
                                  proc.kill('SIGKILL');
                              } catch {
                                  // ignore
                              }
                          }
                      })
                      .catch(() => {});
              }, 3000)
            : null;

        const stallCheck = setInterval(() => {
            if (finished || cancelled) return;
            if (Date.now() - lastActivityAt > STALL_TIMEOUT_MS) {
                finished = true;
                spawn('docker', ['kill', containerName], { stdio: 'ignore' });
                try {
                    proc.kill('SIGKILL');
                } catch {
                    // ignore
                }
                cleanupAll();
                resolve({
                    code: 124,
                    logs: `${logs}\n[stall-timeout] No render progress or logs for ${Math.round(STALL_TIMEOUT_MS / 60000)} minutes.`,
                    cancelled: false,
                });
            }
        }, 15_000);

        const timer = setTimeout(() => {
            if (finished) return;
            finished = true;
            spawn('docker', ['kill', containerName], { stdio: 'ignore' });
            try {
                proc.kill('SIGKILL');
            } catch {
                // ignore
            }
            cleanupAll();
            resolve({ code: 124, logs: `${logs}\n[timeout] Render exceeded ${timeoutMs}ms limit.`, cancelled: false });
        }, timeoutMs);

        proc.on('close', (code) => {
            if (finished) return;
            finished = true;
            cleanupAll();
            resolve({ code: code ?? 1, logs, cancelled });
        });
        proc.on('error', (err) => {
            if (finished) return;
            finished = true;
            cleanupAll();
            resolve({ code: 1, logs: `${logs}\n[spawn-error] ${err.message}`, cancelled });
        });
    });
    } finally {
        slot.release();
    }
}

    const allowedGeminiVoices = new Set(['Kore', 'Puck', 'Charon', 'Aoede', 'Fenrir', 'Sulafat']);

function wrapPcm24kMonoWav(pcm: Buffer, sampleRate = 24000): Buffer {
    if (pcm.length >= 12 && pcm.subarray(0, 4).toString('ascii') === 'RIFF') {
        return pcm;
    }
    const header = Buffer.alloc(44);
    header.write('RIFF', 0);
    header.writeUInt32LE(36 + pcm.length, 4);
    header.write('WAVE', 8);
    header.write('fmt ', 12);
    header.writeUInt32LE(16, 16); // PCM chunk size
    header.writeUInt16LE(1, 20); // PCM format
    header.writeUInt16LE(1, 22); // mono
    header.writeUInt32LE(sampleRate, 24);
    header.writeUInt32LE(sampleRate * 2, 28); // byte rate
    header.writeUInt16LE(2, 32); // block align
    header.writeUInt16LE(16, 34); // bits per sample
    header.write('data', 36);
    header.writeUInt32LE(pcm.length, 40);
    return Buffer.concat([header, pcm]);
}

function startHostGeminiTtsProxy(socketPath: string): Promise<{ close: () => Promise<void> } | null> {
    const geminiKey = (process.env.GEMINI_API_KEY || '').trim();
    const openaiKey = (process.env.OPENAI_API_KEY || '').trim();
    if (!geminiKey && !openaiKey) return Promise.resolve(null);

    let ttsCallCount = 0;
    let visionCallCount = 0;
    const maxTtsCalls = 36;
    const maxVisionCalls = 12;

    const server = http.createServer(async (req, res) => {
        if (req.method !== 'POST' || (req.url !== '/tts' && req.url !== '/analyze-media')) {
            res.writeHead(404);
            res.end('Not found');
            return;
        }

        if (req.url === '/analyze-media') {
            if (visionCallCount >= maxVisionCalls) {
                res.writeHead(429);
                res.end('Vision analysis per-job quota exceeded');
                return;
            }
            visionCallCount += 1;
            try {
                const chunks: Buffer[] = [];
                let totalLen = 0;
                for await (const ch of req) {
                    const b = Buffer.from(ch);
                    totalLen += b.length;
                    if (totalLen > 6 * 1024 * 1024) {
                        res.writeHead(413);
                        res.end('Payload too large');
                        return;
                    }
                    chunks.push(b);
                }
                const parsed = JSON.parse(Buffer.concat(chunks).toString('utf8'));
                const promptText = String(parsed.prompt || '').trim().slice(0, 12_000);
                const rawImages: Array<{ mimeType?: string; dataBase64?: string }> = Array.isArray(parsed.images)
                    ? parsed.images.slice(0, 8)
                    : [];
                if (!promptText) {
                    res.writeHead(400);
                    res.end('Missing prompt');
                    return;
                }

                if (geminiKey) {
                    const parts: any[] = [{ text: promptText }];
                    for (const img of rawImages) {
                        const b64 = String(img?.dataBase64 || '').trim();
                        if (!b64) continue;
                        parts.push({
                            inlineData: {
                                mimeType: String(img?.mimeType || 'image/jpeg'),
                                data: b64,
                            },
                        });
                    }
                    for (const model of ['gemini-3.1-flash-lite', 'gemini-3.5-flash', 'gemini-3.8-flash']) {
                        const gRes = await fetch(
                            `https://generativelanguage.googleapis.com/v1beta/models/${model}:generateContent`,
                            {
                                method: 'POST',
                                headers: { 'x-goog-api-key': geminiKey, 'Content-Type': 'application/json' },
                                signal: AbortSignal.timeout(15_000),
                                body: JSON.stringify({
                                    contents: [{ role: 'user', parts: parts }],
                                    generationConfig: { temperature: 0.2, maxOutputTokens: 2800 },
                                }),
                            },
                        ).catch(() => null);
                        if (gRes && gRes.ok) {
                            const gJson: any = await gRes.json().catch(() => null);
                            const outText = (gJson?.candidates?.[0]?.content?.parts || [])
                                .map((p: any) => p?.text || '')
                                .join('')
                                .trim();
                            if (outText) {
                                const body = JSON.stringify({ ok: true, model, analysis: outText });
                                res.writeHead(200, { 'Content-Type': 'application/json', 'Content-Length': String(Buffer.byteLength(body)) });
                                res.end(body);
                                return;
                            }
                        }
                    }
                }

                if (openaiKey) {
                    const content: any[] = [{ type: 'text', text: promptText }];
                    for (const img of rawImages) {
                        const b64 = String(img?.dataBase64 || '').trim();
                        if (!b64) continue;
                        const mime = String(img?.mimeType || 'image/jpeg');
                        content.push({ type: 'image_url', image_url: { url: `data:${mime};base64,${b64}` } });
                    }
                    const oRes = await fetch('https://api.openai.com/v1/chat/completions', {
                        method: 'POST',
                        headers: { Authorization: `Bearer ${openaiKey}`, 'Content-Type': 'application/json' },
                        body: JSON.stringify({
                            model: 'gpt-4o-mini',
                            messages: [{ role: 'user', content }],
                            max_tokens: 2400,
                            temperature: 0.2,
                        }),
                    }).catch(() => null);
                    if (oRes && oRes.ok) {
                        const oJson: any = await oRes.json().catch(() => null);
                        const outText = String(oJson?.choices?.[0]?.message?.content || '').trim();
                        if (outText) {
                            const body = JSON.stringify({ ok: true, model: 'gpt-4o-mini', analysis: outText });
                            res.writeHead(200, { 'Content-Type': 'application/json', 'Content-Length': String(Buffer.byteLength(body)) });
                            res.end(body);
                            return;
                        }
                    }
                }

                res.writeHead(502);
                res.end('Multimodal vision analysis unavailable');
            } catch (err: any) {
                res.writeHead(500);
                res.end(String(err?.message || 'Analyze proxy error').slice(0, 300));
            }
            return;
        }

        if (!geminiKey) {
            res.writeHead(503);
            res.end('Gemini TTS API key not configured');
            return;
        }
        if (ttsCallCount >= maxTtsCalls) {
            res.writeHead(429);
            res.end('TTS per-job quota exceeded');
            return;
        }
        ttsCallCount += 1;

        try {
            const chunks: Buffer[] = [];
            for await (const ch of req) {
                chunks.push(Buffer.from(ch));
                if (Buffer.concat(chunks).length > 32_768) {
                    res.writeHead(413);
                    res.end('Payload too large');
                    return;
                }
            }
            const parsed = JSON.parse(Buffer.concat(chunks).toString('utf8'));
            const text = String(parsed.text || '').trim().slice(0, 4500);
            const rawVoice = String(parsed.voice || 'Kore').trim();
            const voice = allowedGeminiVoices.has(rawVoice) ? rawVoice : 'Kore';
            const style = String(parsed.style || '').trim().slice(0, 260);
            if (!text) {
                res.writeHead(400);
                res.end('Missing text');
                return;
            }

            const contentItem: Record<string, unknown> = { type: 'text', text };
            if (style) {
                contentItem.annotations = [{ type: 'speech_metadata', style }];
            }

            let lastStatus = 502;
            let lastErr = '';

            // Cascade 1: Interactions TTS models with retry on transient 429/5xx
            for (const model of ['gemini-3.8-flash-tts', 'gemini-3.8-flash-lite-tts', 'gemini-3.1-flash-tts-preview']) {
                for (let attempt = 0; attempt < 2; attempt++) {
                    const apiRes = await fetch('https://generativelanguage.googleapis.com/v1beta/interactions', {
                        method: 'POST',
                        headers: { 'x-goog-api-key': geminiKey, 'Content-Type': 'application/json' },
                        signal: AbortSignal.timeout(18_000),
                        body: JSON.stringify({
                            model,
                            input: [{ type: 'user_input', content: [contentItem] }],
                            response_format: { type: 'audio' },
                            generation_config: { speech_config: [{ voice }] },
                            store: false,
                        }),
                    }).catch(() => null);

                    if (apiRes && apiRes.ok) {
                        const json: any = await apiRes.json().catch(() => null);
                        const audioBlock = (json?.steps || [])
                            .flatMap((s: any) => s?.content || [])
                            .find((c: any) => c?.type === 'audio' && c?.data);
                        if (audioBlock?.data) {
                            const wavBuf = wrapPcm24kMonoWav(Buffer.from(audioBlock.data, 'base64'));
                            res.writeHead(200, { 'Content-Type': 'audio/wav', 'Content-Length': String(wavBuf.length) });
                            res.end(wavBuf);
                            return;
                        }
                    } else if (apiRes) {
                        lastStatus = apiRes.status;
                        lastErr = await apiRes.text().catch(() => '');
                        if (apiRes.status === 429 || apiRes.status >= 500) {
                            await new Promise((r) => setTimeout(r, (attempt + 1) * 900 + Math.round(Math.random() * 350)));
                            continue;
                        }
                    }
                    break;
                }
            }

            // Cascade 2: generateContent AUDIO fallback (gemini-2.5-flash-preview-tts)
            const styledPrompt = style ? `${style}:\n${text}` : text;
            const gcRes = await fetch(
                'https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash-preview-tts:generateContent',
                {
                    method: 'POST',
                    headers: { 'x-goog-api-key': geminiKey, 'Content-Type': 'application/json' },
                    signal: AbortSignal.timeout(20_000),
                    body: JSON.stringify({
                        contents: [{ parts: [{ text: styledPrompt }] }],
                        generationConfig: {
                            responseModalities: ['AUDIO'],
                            speechConfig: { voiceConfig: { prebuiltVoiceConfig: { voiceName: voice } } },
                        },
                    }),
                },
            ).catch(() => null);
            if (gcRes && gcRes.ok) {
                const gcJson: any = await gcRes.json().catch(() => null);
                const inline = (gcJson?.candidates?.[0]?.content?.parts || []).find((p: any) => p?.inlineData?.data)?.inlineData;
                if (inline?.data) {
                    const wavBuf = wrapPcm24kMonoWav(Buffer.from(inline.data, 'base64'));
                    res.writeHead(200, { 'Content-Type': 'audio/wav', 'Content-Length': String(wavBuf.length) });
                    res.end(wavBuf);
                    return;
                }
            } else if (gcRes) {
                lastStatus = gcRes.status;
                lastErr = await gcRes.text().catch(() => lastErr);
            }

            res.writeHead(lastStatus);
            res.end((lastErr || 'Gemini TTS failed').slice(0, 400));
        } catch (err: any) {
            res.writeHead(500);
            res.end(String(err?.message || 'TTS proxy error').slice(0, 300));
        }
    });

    return new Promise((resolve) => {
        server.on('error', () => resolve(null));
        server.listen(socketPath, () => {
            fs.promises.chmod(socketPath, 0o600).catch(() => {});
            resolve({
                close: () =>
                    new Promise<void>((done) => {
                        server.close(() => {
                            fs.promises.rm(socketPath, { force: true }).finally(done);
                        });
                    }),
            });
        });
    });
}

/**
 * Executes a single 2D/3D video render job inside a strictly isolated ephemeral container.
 * - Verifies userId and provider ownership before decrypting credentials.
 * - Never passes DB, Redis, JWT, or R2 secrets into the container.
 * - Always deletes temporary workspace and decrypted home directory in `finally`.
 */
export async function runIsolatedRenderJob(input: RunRenderJobInput): Promise<RunRenderJobOutput> {
    const { job, account } = input;
    const isDeterministicCaptionJob = isCaptionEditorInstructions(job.instructions);
    if (isDeterministicCaptionJob) {
        throw new SandboxRenderError(
            'CAPTION_EDITOR_ON_DEVICE_ONLY: Shorts Caption Editor exports directly on the user device and is not routed to the Cloud CLI Sandbox.',
        );
    }

    // Strict ownership enforcement (defense in depth)
    if (account && (job.userId !== account.userId || (!isDeterministicCaptionJob && job.provider !== account.provider))) {
        throw new Error('ACCOUNT_OWNERSHIP_MISMATCH: Refusing to run job with another user or provider account.');
    }
    if (!isDeterministicCaptionJob && (!account || !account.credentialBundleEnc)) {
        throw new Error('AGENT_CREDENTIAL_MISSING: User agent account has no encrypted credentials.');
    }

    const baseDir = await fs.promises.mkdtemp(path.join(os.tmpdir(), `trimqa-job-${job.id}-`));
    const workspaceDir = path.join(baseDir, 'workspace');
    const projectDir = path.join(workspaceDir, 'project');
    const outDir = path.join(workspaceDir, 'out');
    const homeDir = path.join(baseDir, 'home');
    let ttsProxy: { close: () => Promise<void> } | null = null;
    let aad: { userId: string; provider: AgentProviderId } | null = null;
    let bundle: any = null;
    let credMaterial: Awaited<ReturnType<AgentProviderAdapter['prepareCredentials']>> | null = null;

    try {
        await input.onProgress('PREPARING_SANDBOX', 10, 'Setting up your workspace...');
        await fs.promises.mkdir(projectDir, { recursive: true, mode: 0o700 });
        await fs.promises.mkdir(outDir, { recursive: true, mode: 0o700 });
        await fs.promises.mkdir(homeDir, { recursive: true, mode: 0o700 });

        if (!isDeterministicCaptionJob && account?.credentialBundleEnc) {
            ttsProxy = await startHostGeminiTtsProxy(path.join(workspaceDir, '.tts.sock'));
            // Decrypt ONLY this user's credentials (AAD-bound to userId:provider)
            aad = { userId: job.userId, provider: job.provider };
            bundle = decryptCredentialBundle(account.credentialBundleEnc, aad);
            const adapter = getAdapter(job.provider);
            credMaterial = await adapter.prepareCredentials(homeDir, bundle, account.authMode);
        }

        // If resuming from saved checkpoint (revision or cross-provider failover), download source.tar.gz
        const bundleKeyToRestore = input.job.sourceBundleKey || input.parentSourceBundleKey || null;
        let checkpointRestored = false;
        if (bundleKeyToRestore) {
            const prevArchive = path.join(workspaceDir, 'prev-source.tar.gz');
            await downloadArtifactFromR2(bundleKeyToRestore, prevArchive);
            await new Promise<void>((resolve, reject) => {
                const untar = spawn('tar', ['-xzf', prevArchive, '-C', projectDir]);
                untar.on('close', (c) => (c === 0 ? resolve() : reject(new Error(`tar extract failed (${c})`))));
                untar.on('error', reject);
            });
            await fs.promises.rm(prevArchive, { force: true });
            checkpointRestored = true;
        }

        // Materialize base + user-selected skills into /workspace/skills/ for the CLI agent
        const skillsDir = path.join(workspaceDir, 'skills');
        await fs.promises.mkdir(skillsDir, { recursive: true, mode: 0o700 });
        const instructionsObj = (job.instructions && typeof job.instructions === 'object'
            ? (job.instructions as Record<string, unknown>)
            : {});

        // Restore private (userId, projectId, templateId) persistent workspace capsule if not already restoring a revision/resume
        const capsuleMeta =
            instructionsObj.capsuleMeta && typeof instructionsObj.capsuleMeta === 'object'
                ? (instructionsObj.capsuleMeta as Record<string, unknown>)
                : null;
        const restoreTplId = String(capsuleMeta?.templateId || input.job.styleId || '').trim();
        const expectedRestoreKey = restoreTplId
            ? buildExpectedCapsuleR2Key(input.job.userId, input.job.projectId, restoreTplId)
            : '';
        if (
            !checkpointRestored &&
            capsuleMeta?.hasCapsule === true &&
            typeof capsuleMeta.capsuleR2Key === 'string' &&
            expectedRestoreKey &&
            capsuleMeta.capsuleR2Key === expectedRestoreKey
        ) {
            const capsuleCacheDir = ensurePersistentCapsuleCacheDir() || resolveDefaultCapsuleCacheDir();
            const safeTpl = restoreTplId.replace(/[^a-zA-Z0-9._-]/g, '_');
            const scopedPid = String(input.job.projectId || '_root').replace(/[^a-zA-Z0-9._-]/g, '_') || '_root';
            const sha = String(capsuleMeta.capsuleSha256 || 'latest').replace(/[^a-zA-Z0-9._-]/g, '_');
            const cachedTar = path.join(capsuleCacheDir, input.job.userId, scopedPid, `${safeTpl}_${sha}.tar.gz`);
            let capsuleSourcePath: string | null = null;
            const verifyTarGz = async (filePath: string, expectedSha?: string): Promise<{ ok: boolean; actualSha: string }> => {
                try {
                    const st = await fs.promises.stat(filePath);
                    if (!st.isFile() || st.size <= 64) return { ok: false, actualSha: '' };
                    const buf = await fs.promises.readFile(filePath);
                    const actualSha = crypto.createHash('sha256').update(buf).digest('hex');
                    if (expectedSha && expectedSha !== 'latest' && actualSha !== expectedSha) {
                        return { ok: false, actualSha };
                    }
                    const testCode = await new Promise<number>((resolve) => {
                        const t = spawn('tar', ['-tzf', filePath], { stdio: 'ignore' });
                        t.on('close', (c) => resolve(typeof c === 'number' ? c : 1));
                        t.on('error', () => resolve(1));
                    });
                    return { ok: testCode === 0, actualSha };
                } catch {
                    return { ok: false, actualSha: '' };
                }
            };

            if (fs.existsSync(cachedTar)) {
                const check = await verifyTarGz(cachedTar, sha);
                if (check.ok) {
                    capsuleSourcePath = cachedTar;
                    const nowTouch = new Date();
                    await fs.promises.utimes(cachedTar, nowTouch, nowTouch).catch(() => {});
                } else {
                    await fs.promises.rm(cachedTar, { force: true }).catch(() => {});
                }
            }
            if (!capsuleSourcePath) {
                const tmpTar = `${cachedTar}.tmp_${process.pid}_${Date.now()}`;
                try {
                    await fs.promises.mkdir(path.dirname(cachedTar), { recursive: true, mode: 0o700 });
                    await downloadArtifactFromR2(capsuleMeta.capsuleR2Key, tmpTar);
                    const dlCheck = await verifyTarGz(tmpTar);
                    if (dlCheck.ok && dlCheck.actualSha) {
                        // Store under the archive's actual SHA-256 so concurrent updates never poison another hash slot
                        const targetTar = path.join(capsuleCacheDir, input.job.userId, scopedPid, `${safeTpl}_${dlCheck.actualSha}.tar.gz`);
                        await fs.promises.rename(tmpTar, targetTar);
                        capsuleSourcePath = targetTar;
                        pruneCapsuleCacheLru(capsuleCacheDir);
                    } else {
                        await fs.promises.rm(tmpTar, { force: true }).catch(() => {});
                    }
                } catch {
                    await fs.promises.rm(tmpTar, { force: true }).catch(() => {});
                }
            }
            if (capsuleSourcePath) {
                const untarCode = await new Promise<number>((resolve) => {
                    const untar = spawn('tar', ['-xzf', capsuleSourcePath!, '-C', projectDir], { stdio: 'ignore' });
                    untar.on('close', (c) => resolve(typeof c === 'number' ? c : 1));
                    untar.on('error', () => resolve(1));
                });
                if (untarCode !== 0) {
                    await fs.promises.rm(capsuleSourcePath, { force: true }).catch(() => {});
                }
            }
        }

        const revisionPlan =
            instructionsObj.revisionPlan && typeof instructionsObj.revisionPlan === 'object'
                ? (instructionsObj.revisionPlan as Record<string, unknown>)
                : null;
        const selectedSkills = Array.isArray(instructionsObj.selectedSkills)
            ? (instructionsObj.selectedSkills as Array<{ slug?: string; name?: string; category?: string; isCustom?: boolean; instructionsMd?: string }>)
            : [];
        const indexLines: string[] = ['# Active Skills for This Render Job', ''];
        for (const skill of selectedSkills) {
            const safeSlug = String(skill.slug || 'skill').replace(/[^a-zA-Z0-9._-]/g, '_');
            const md = String(skill.instructionsMd || '').trim();
            if (md) {
                await fs.promises.writeFile(path.join(skillsDir, `${safeSlug}.md`), md, 'utf8');
                indexLines.push(`- **${skill.name || safeSlug}** (\`${skill.category || 'custom'}\`) -> \`/workspace/skills/${safeSlug}.md\``);
            } else {
                // Built-in skills live pre-baked inside /opt/video-skills/<slug>.md (zero DB bloat!)
                indexLines.push(`- **${skill.name || safeSlug}** (\`${skill.category || 'builtin'}\`) -> \`/opt/video-skills/${safeSlug}.md\``);
            }
        }
        await fs.promises.writeFile(path.join(skillsDir, 'INDEX.md'), indexLines.join('\n') + '\n', 'utf8');

        // Download any user-attached videos, images, or audio files into /workspace/assets/
        // OR reuse restored pre-enhanced media cache cleanly when revision settings keep enhancements identical.
        const assetsDir = path.join(workspaceDir, 'assets');
        await fs.promises.mkdir(assetsDir, { recursive: true, mode: 0o700 });
        const rawSourceAssets = Array.isArray(instructionsObj.sourceAssets)
            ? (instructionsObj.sourceAssets as Array<{
                  key?: string;
                  category?: string;
                  filename?: string;
                  mimeType?: string;
                  sizeBytes?: number;
              }>)
            : [];
        const cachedAssets =
            (Boolean(job.parentJobId) || instructionsObj.resumeCheckpoint === true) &&
            checkpointRestored &&
            revisionPlan?.preservePreEnhancedAssets === true
                ? await tryReuseCachedPreEnhancedAssets({ assetsDir, projectDir, rawSourceAssets })
                : null;
        const reusedCachedMedia = Boolean(cachedAssets?.reused);
        const downloadedAssets: Array<{
            path: string;
            category: string;
            filename: string;
            mimeType: string;
            sizeBytes: number;
        }> = cachedAssets?.entries || [];

        if (!reusedCachedMedia) {
            for (let idx = 0; idx < rawSourceAssets.length; idx++) {
                const asset = rawSourceAssets[idx];
                const requestedKey = String(asset.key || '').trim();
                if (!isUserOwnedMediaKey(requestedKey, input.job.userId)) {
                    throw new Error('ATTACHMENT_OWNERSHIP_MISMATCH: Refusing to download asset outside user workspace.');
                }
                const resolvedKey = await resolveLibraryKeyForRender(
                    requestedKey,
                    input.job.userId,
                    () => input.onProgress('PREPARING_SANDBOX', 16, 'Waiting for media optimization to finish...'),
                );
                const safeName = resolveWorkspaceAssetFilename(asset.filename, resolvedKey, `asset_${idx}`);
                const localName = `${String(idx + 1).padStart(2, '0')}_${safeName}`;
                const destPath = path.join(assetsDir, localName);
                if (resolvedKey.endsWith('.m3u8')) {
                    await materializeHlsToMp4(resolvedKey, destPath, ['1080p', '360p']);
                } else {
                    await downloadArtifactFromR2(resolvedKey, destPath);
                }
                downloadedAssets.push({
                    path: `/workspace/assets/${localName}`,
                    category: String(asset.category || 'unknown'),
                    filename: safeName,
                    mimeType: String(asset.mimeType || ''),
                    sizeBytes: Number(asset.sizeBytes || 0),
                });
            }
            if (downloadedAssets.length > 0) {
                await fs.promises.writeFile(
                    path.join(assetsDir, 'MANIFEST.json'),
                    JSON.stringify(downloadedAssets, null, 2),
                    'utf8'
                );
            }
        }

        // Materialize user's Personal Editing Style + Reference MP4 videos (or auto-learned memory) into /workspace/style/
        let styleGuidePath: string | null = null;
        const editingStyle =
            instructionsObj.editingStyle && typeof instructionsObj.editingStyle === 'object'
                ? (instructionsObj.editingStyle as Record<string, unknown>)
                : null;
        const personalStyleMemory =
            typeof instructionsObj.personalStyleMemory === 'string'
                ? instructionsObj.personalStyleMemory.trim()
                : '';
        if (editingStyle) {
            const styleDir = path.join(workspaceDir, 'style');
            const styleRefDir = path.join(styleDir, 'references');
            await fs.promises.mkdir(styleRefDir, { recursive: true, mode: 0o700 });

            const rawRefs = Array.isArray(editingStyle.referenceAssets)
                ? (editingStyle.referenceAssets as Array<{
                      key?: string;
                      category?: string;
                      filename?: string;
                  }>)
                : [];
            const refLines: string[] = [];
            for (let idx = 0; idx < rawRefs.length; idx++) {
                const refAsset = rawRefs[idx];
                const requestedKey = String(refAsset.key || '').trim();
                if (!isUserOwnedMediaKey(requestedKey, input.job.userId)) {
                    throw new Error('STYLE_REFERENCE_OWNERSHIP_DENIED: Refusing to download another user’s style reference.');
                }
                const resolvedKey = await resolveLibraryKeyForRender(
                    requestedKey,
                    input.job.userId,
                    () => input.onProgress('PREPARING_SANDBOX', 16, 'Waiting for media optimization to finish...'),
                );
                const safeName = resolveWorkspaceAssetFilename(refAsset.filename, resolvedKey, `ref_${idx}`);
                const localName = `ref_${String(idx + 1).padStart(2, '0')}_${safeName}`;
                const destPath = path.join(styleRefDir, localName);
                if (resolvedKey.endsWith('.m3u8')) {
                    await materializeHlsToMp4(resolvedKey, destPath, ['1080p', '360p']);
                } else {
                    await downloadArtifactFromR2(resolvedKey, destPath);
                }
                refLines.push(`- \`/workspace/style/references/${localName}\` (${String(refAsset.category || 'video')})`);
            }

            const styleMdParts = [
                `# Template Profile: ${String(editingStyle.name || 'Custom Template')}`,
                editingStyle.renderMode ? `- Capability Tier: ${String(editingStyle.renderMode).toUpperCase()}` : '',
                editingStyle.description ? `\n## Overview\n${String(editingStyle.description)}` : '',
                `\n## Guidelines & Aesthetic Rules\n${String(editingStyle.guidelinesPrompt || '')}`,
                editingStyle.colorGuidelines
                    ? `\n## Template Color Palette Rules\n${String(editingStyle.colorGuidelines)}`
                    : '',
                refLines.length > 0
                    ? `\n## Reference Media Files (Visual contact sheets auto-generated alongside)\n${refLines.join('\n')}`
                    : '',
                editingStyle.learnedNotesMd
                    ? `\n## Learned Style Memory (From Your Prior Renders)\n${String(editingStyle.learnedNotesMd)}`
                    : '',
            ]
                .filter(Boolean)
                .join('\n');

            await fs.promises.writeFile(path.join(styleDir, 'STYLE.md'), styleMdParts + '\n', 'utf8');
            styleGuidePath = '/workspace/style/STYLE.md';
        } else if (personalStyleMemory) {
            const styleDir = path.join(workspaceDir, 'style');
            await fs.promises.mkdir(styleDir, { recursive: true, mode: 0o700 });
            await fs.promises.writeFile(
                path.join(styleDir, 'STYLE.md'),
                `# Personal Workspace Memory (Auto-Learned)\n${personalStyleMemory}\n`,
                'utf8'
            );
            styleGuidePath = '/workspace/style/STYLE.md';
        }

        // Materialize Speaking Character (when enabled in script/voice mode) & Opt-In Curated Stock Media
        let characterGuidePath: string | null = null;
        const speakingChar =
            instructionsObj.inputMode !== 'video' &&
            instructionsObj.speakingCharacter &&
            typeof instructionsObj.speakingCharacter === 'object'
                ? (instructionsObj.speakingCharacter as Record<string, unknown>)
                : null;
        if (speakingChar) {
            const charDir = path.join(workspaceDir, 'character');
            await fs.promises.mkdir(charDir, { recursive: true, mode: 0o700 });
            const publicDir = path.join(projectDir, 'public');
            await fs.promises.mkdir(publicDir, { recursive: true, mode: 0o700 });

            let charPreviewRel: string | null = null;
            const previewKey = typeof speakingChar.previewImageKey === 'string' ? speakingChar.previewImageKey.trim() : '';
            if (previewKey && previewKey.startsWith(`video-agent-characters/${input.job.userId}/`)) {
                const charPng = path.join(charDir, 'preview.png');
                await downloadArtifactFromR2(previewKey, charPng).catch(() => {});
                if (fs.existsSync(charPng)) {
                    await fs.promises.copyFile(charPng, path.join(publicDir, 'character_preview.png')).catch(() => {});
                    charPreviewRel = 'character_preview.png';
                }
            }
            const rawCharacterCode =
                typeof speakingChar.characterCode === 'string' ? speakingChar.characterCode.trim() : '';
            const hasCustomCode = rawCharacterCode.length >= 20;
            if (hasCustomCode) {
                await fs.promises.writeFile(path.join(charDir, 'CustomCharacter.tsx'), `${rawCharacterCode}\n`, 'utf8');
                const projectLibDir = path.join(projectDir, 'src', 'lib');
                await fs.promises.mkdir(projectLibDir, { recursive: true, mode: 0o700 });
                await fs.promises.writeFile(path.join(projectLibDir, 'CustomCharacter.tsx'), `${rawCharacterCode}\n`, 'utf8');
            }
            await fs.promises.writeFile(
                path.join(charDir, 'character_spec.json'),
                JSON.stringify(speakingChar.visualSpecJson || {}, null, 2),
                'utf8'
            );
            const charMd = [
                `# Speaking Character: ${String(speakingChar.name || 'Creator Host')}`,
                `- Description: ${String(speakingChar.descriptionPrompt || '')}`,
                hasCustomCode
                    ? `- Primary Custom Character Component (MUST USE): import \`{ CustomCharacter }\` from \`./lib/CustomCharacter\` (\`/workspace/character/CustomCharacter.tsx\`)`
                    : `- Remotion Rig Component: import \`{ SpeakingCharacter }\` from \`./lib/SpeakingCharacter\``,
                charPreviewRel ? `- Generated Portrait Preview: \`staticFile('${charPreviewRel}')\` (/workspace/character/preview.png)` : '',
                `- Visual Spec JSON: \`/workspace/character/character_spec.json\``,
                '- Behavior: Render this character in Script/Voice videos synced to `captions.json` word intervals (`frame`, `fps`, `captions`, `isSpeaking`), blink naturally, and present using split-screen or presenter stage.',
            ]
                .filter(Boolean)
                .join('\n');
            await fs.promises.writeFile(path.join(charDir, 'CHARACTER.md'), charMd + '\n', 'utf8');
            characterGuidePath = '/workspace/character/CHARACTER.md';
        }

        let stockManifestPath: string | null = null;
        const curatedStock =
            instructionsObj.curatedStockAssets && typeof instructionsObj.curatedStockAssets === 'object'
                ? (instructionsObj.curatedStockAssets as Record<string, any>)
                : null;
        if (curatedStock) {
            const stockDir = path.join(assetsDir, 'stock');
            const publicStockDir = path.join(projectDir, 'public', 'stock');
            await fs.promises.mkdir(stockDir, { recursive: true, mode: 0o700 });
            await fs.promises.mkdir(publicStockDir, { recursive: true, mode: 0o700 });

            const downloadStockList = async (
                items: Array<Record<string, any>>,
                subdir: 'images' | 'music' | 'sfx',
                defaultExt: string
            ) => {
                const subPath = path.join(stockDir, subdir);
                const pubSubPath = path.join(publicStockDir, subdir);
                await fs.promises.mkdir(subPath, { recursive: true, mode: 0o700 });
                await fs.promises.mkdir(pubSubPath, { recursive: true, mode: 0o700 });
                const out: Array<Record<string, unknown>> = [];
                for (let i = 0; i < (Array.isArray(items) ? items.length : 0); i++) {
                    const item = items[i];
                    const url = typeof item?.url === 'string' ? item.url.trim() : '';
                    if (!url.startsWith('https://')) continue;
                    const extMatch = url.split('?')[0].match(/\.(jpg|jpeg|png|webp|mp3|wav|ogg|m4a)$/i);
                    const ext = extMatch ? extMatch[0].toLowerCase() : defaultExt;
                    const fileName = `${subdir}_${i + 1}${ext}`;
                    const dest = path.join(subPath, fileName);
                    const pubDest = path.join(pubSubPath, fileName);
                    try {
                        const r = await fetch(url, { signal: AbortSignal.timeout(12_000) });
                        if (!r.ok) continue;
                        const buf = Buffer.from(await r.arrayBuffer());
                        if (buf.length < 256) continue;
                        await fs.promises.writeFile(dest, buf);
                        await fs.promises.copyFile(dest, pubDest);
                        out.push({
                            ...item,
                            localPath: `/workspace/assets/stock/${subdir}/${fileName}`,
                            staticFilePath: `stock/${subdir}/${fileName}`,
                        });
                    } catch {
                        // Skip single unreachable stock asset cleanly
                    }
                }
                return out;
            };

            const [dlImages, dlMusic, dlSfx] = await Promise.all([
                curatedStock.enabledChannels?.images
                    ? downloadStockList(curatedStock.images || [], 'images', '.jpg')
                    : Promise.resolve([]),
                curatedStock.enabledChannels?.music
                    ? downloadStockList(curatedStock.music || [], 'music', '.mp3')
                    : Promise.resolve([]),
                curatedStock.enabledChannels?.sfx
                    ? downloadStockList(curatedStock.sfx || [], 'sfx', '.mp3')
                    : Promise.resolve([]),
            ]);

            await fs.promises.writeFile(
                path.join(stockDir, 'STOCK_MANIFEST.json'),
                JSON.stringify(
                    {
                        enabledChannels: curatedStock.enabledChannels || {},
                        aiDecisionSummary: curatedStock.aiDecisionSummary || '',
                        images: dlImages,
                        music: dlMusic,
                        sfx: dlSfx,
                        proceduralSfxPresets: curatedStock.proceduralSfxPresets || [],
                    },
                    null,
                    2
                ),
                'utf8'
            );
            stockManifestPath = '/workspace/assets/stock/STOCK_MANIFEST.json';
        }

        if (isDeterministicCaptionJob && instructionsObj.captionEditorSpec && typeof instructionsObj.captionEditorSpec === 'object') {
            const capSpec = instructionsObj.captionEditorSpec as Record<string, any>;
            const stockDir = path.join(assetsDir, 'stock');
            const musicDir = path.join(stockDir, 'music');
            const sfxDir = path.join(stockDir, 'sfx');
            const isSafeStockUrl = (rawUrl: unknown): string | null => {
                const s = typeof rawUrl === 'string' ? rawUrl.trim() : '';
                if (!s) return null;
                try {
                    const u = new URL(s);
                    if (u.protocol !== 'https:') return null;
                    const h = u.hostname.toLowerCase();
                    if (
                        h === 'localhost' ||
                        h.endsWith('.local') ||
                        h.endsWith('.internal') ||
                        /^(127\.|10\.|192\.168\.|169\.254\.|0\.|::1$|fc|fd)/i.test(h) ||
                        /^172\.(1[6-9]|2\d|3[01])\./.test(h)
                    ) {
                        return null;
                    }
                    return u.toString();
                } catch {
                    return null;
                }
            };

            const downloadStockAudio = async (rawUrl: string, destDir: string, stem: string): Promise<string | null> => {
                const safe = isSafeStockUrl(rawUrl);
                if (!safe) return null;
                await fs.promises.mkdir(destDir, { recursive: true, mode: 0o700 });
                const extMatch = safe.split('?')[0].match(/\.(mp3|wav|ogg|m4a)$/i);
                const ext = extMatch ? extMatch[0].toLowerCase() : '.mp3';
                const dest = path.join(destDir, `${stem}${ext}`);
                try {
                    const res = await fetch(safe, { signal: AbortSignal.timeout(15_000) });
                    if (!res.ok) return null;
                    const buf = Buffer.from(await res.arrayBuffer());
                    if (buf.length < 256 || buf.length > 35 * 1024 * 1024) return null;
                    await fs.promises.writeFile(dest, buf);
                    return `/workspace/assets/stock/${path.basename(destDir)}/${stem}${ext}`;
                } catch {
                    return null;
                }
            };

            const rawBgmUrl = capSpec.bgmUrl || capSpec.bgm?.url;
            if (typeof rawBgmUrl === 'string' && capSpec.bgmAssetIndex == null) {
                const localBgm = await downloadStockAudio(rawBgmUrl, musicDir, 'bgm_stock');
                if (localBgm) capSpec.bgmStockPath = localBgm;
            }
            if (Array.isArray(capSpec.sfx) && capSpec.sfx.length > 0) {
                const resolvedSfx: any[] = [];
                for (let i = 0; i < Math.min(12, capSpec.sfx.length); i++) {
                    const item = capSpec.sfx[i];
                    if (!item || typeof item !== 'object') continue;
                    const localSfx = typeof item.url === 'string'
                        ? await downloadStockAudio(item.url, sfxDir, `sfx_${i}`)
                        : null;
                    resolvedSfx.push({
                        ...item,
                        ...(localSfx ? { localPath: localSfx } : {}),
                    });
                }
                capSpec.sfx = resolvedSfx;
            }
        }

        let projectContextPath: string | null = null;
        const useBrandIdentity = instructionsObj.useBrandIdentity !== false;
        const projCtx =
            instructionsObj.projectContext && typeof instructionsObj.projectContext === 'object'
                ? (instructionsObj.projectContext as Record<string, any>)
                : null;
        if (projCtx || !useBrandIdentity) {
            const ctxLines: string[] = useBrandIdentity && projCtx
                ? [
                      `# Strict Project Brand Identity & Preferences (${String(projCtx.projectName || 'Workspace')})`,
                      `- Project ID: ${String(projCtx.projectId || job.projectId || 'default')}`,
                      `- Brand Identity Mode: ENABLED (Apply Brand Name, Niche, Tone, Audience, Content Language, and Restrictions while following the selected Template's visual colors & look.)`,
                      projCtx.tone ? `- Brand Tone: ${String(projCtx.tone)}` : '',
                      projCtx.targetAudience ? `- Target Audience: ${String(projCtx.targetAudience)}` : '',
                      projCtx.spokenLanguage?.label
                          ? `- Spoken Voiceover Language: ${String(projCtx.spokenLanguage.label)} (code=${String(projCtx.spokenLanguage.code || '')}, scriptMode=${String(projCtx.spokenLanguage.scriptMode || projCtx.spokenLanguage.script || 'native')})`
                          : '',
                      projCtx.spokenLanguage?.directive ? `\n### Spoken Script & Voiceover Language Rule\n${String(projCtx.spokenLanguage.directive)}` : '',
                      projCtx.textLanguage?.label
                          ? `- On-Screen Captions & Titles Language: ${String(projCtx.textLanguage.label)} (code=${String(projCtx.textLanguage.code || '')})`
                          : '',
                      Array.isArray(projCtx.forbiddenWords) && projCtx.forbiddenWords.length > 0
                          ? `- Forbidden Words (NEVER use): ${projCtx.forbiddenWords.join(', ')}`
                          : '',
                      projCtx.promptContext ? `\n## Brand Positioning Context\n${String(projCtx.promptContext)}` : '',
                      typeof projCtx.learnedPreferencesMd === 'string' && projCtx.learnedPreferencesMd.trim()
                          ? `\n## Learned User Editing Preferences (Strictly for This Project)\n${projCtx.learnedPreferencesMd.trim()}`
                          : '',
                  ].filter(Boolean)
                : [
                      `# Workspace Context (${String(projCtx?.projectName || 'Workspace')})`,
                      `- Project ID: ${String(projCtx?.projectId || job.projectId || 'default')}`,
                      `- Brand Identity Mode: DISABLED (User unchecked Brand Identity in Template — follow ONLY the Template guidelines/colors, user prompt, script, and uploaded voice/audio.)`,
                  ];
            if (ctxLines.length > 0) {
                await fs.promises.writeFile(
                    path.join(workspaceDir, 'PROJECT_CONTEXT.md'),
                    ctxLines.join('\n') + '\n',
                    'utf8'
                );
                projectContextPath = '/workspace/PROJECT_CONTEXT.md';
            }
        }

        // Write job instructions
        const rawTargetDur = Number(instructionsObj.durationSec);
        const hasExplicitDuration =
            instructionsObj.durationMode !== 'auto' &&
            Number.isFinite(rawTargetDur) &&
            rawTargetDur > 0;
        const targetDurationSec = hasExplicitDuration ? rawTargetDur : 0;
        const promptLen = String(job.prompt || '').length;
        const hasAttachedVideo =
            instructionsObj.inputMode === 'video' ||
            downloadedAssets.some((a) => String(a.category || '').toLowerCase() === 'video');
        const adaptiveTimeoutMs =
            targetDurationSec > 90 || hasAttachedVideo || (!hasExplicitDuration && promptLen > 450)
                ? 45 * 60 * 1000
                : SANDBOX_TIMEOUT_MS;
        await fs.promises.writeFile(
            path.join(workspaceDir, 'REQUEST.json'),
            JSON.stringify(
                {
                    jobId: job.id,
                    projectId: job.projectId || null,
                    ...(isDeterministicCaptionJob ? { jobType: 'caption_editor' } : {}),
                    prompt: job.prompt,
                    instructions: job.instructions || {},
                    sourceAssetUrls: job.sourceAssetUrls || [],
                    assetsManifest: downloadedAssets.length > 0 ? '/workspace/assets/MANIFEST.json' : null,
                    characterGuide: characterGuidePath,
                    stockManifest: stockManifestPath,
                    skillsIndex: '/workspace/skills/INDEX.md',
                    styleGuide: styleGuidePath,
                    projectContext: projectContextPath,
                    toolPlan: instructionsObj.toolPlan || null,
                    revisionPlan: revisionPlan || null,
                    reuseCachedMedia: reusedCachedMedia,
                    isRevision: Boolean(job.parentJobId),
                    isResume: Boolean(instructionsObj.resumeCheckpoint),
                },
                null,
                2
            ),
            'utf8'
        );

        const resourceProfile = resolveSandboxResourceProfile({
            prompt: job.prompt,
            instructions: instructionsObj,
        });
        const webpackCacheDir = ensurePersistentWebpackCacheDir();
        await input.onProgress(
            'GENERATING_SCENES',
            35,
            resourceProfile.workloadClass === '3d' ? 'Creating your 3D scenes...' : 'Creating your 2D scenes...'
        );

        const uid = typeof process.getuid === 'function' ? process.getuid() : 1000;
        const gid = typeof process.getgid === 'function' ? process.getgid() : 1000;
        const containerName = `trimqa-render-${job.id.slice(0, 10)}-${Date.now().toString(36)}`;
        const dockerArgs: string[] = [
            'run',
            '--rm',
            '--user', `${uid}:${gid}`,
            '--name', containerName,
            '--label', `trimqa.jobId=${job.id}`,
            '--cpus', resourceProfile.cpus,
            '--memory', resourceProfile.memory,
            '--shm-size=1g',
            '--pids-limit', SANDBOX_PIDS_LIMIT,
            '--read-only',
            '--cap-drop=ALL',
            '--tmpfs', '/tmp:rw,noexec,nosuid,size=1536m',
            '--security-opt', 'no-new-privileges',
            '-v', `${workspaceDir}:/workspace`,
            '-v', `${homeDir}:/home/renderuser`,
            ...(webpackCacheDir ? ['-v', `${webpackCacheDir}:/tmp/remotion-webpack-cache:rw`] : []),
            '-e', `JOB_ID=${job.id}`,
            '-e', 'REQUEST_JSON=/workspace/REQUEST.json',
            '-e', 'OUT_DIR=/workspace/out',
            '-e', `TRIMQA_USE_BRAND_IDENTITY=${useBrandIdentity ? '1' : '0'}`,
            ...(useBrandIdentity && projCtx?.spokenLanguage?.code
                ? ['-e', `TRIMQA_SPOKEN_LANG=${String(projCtx.spokenLanguage.code)}:${String(projCtx.spokenLanguage.scriptMode || 'native')}`]
                : []),
        ];

        if (credMaterial && bundle && aad) {
            for (const [k, v] of Object.entries(credMaterial.env)) {
                dockerArgs.push('-e', `${k}=${v}`);
            }
        } else {
            dockerArgs.push('-e', 'DETERMINISTIC_CAPTION_JOB=1');
        }
        dockerArgs.push(SANDBOX_IMAGE);

        const r2Prefix = `video-agent/${job.userId}/${job.id}`;
        let midCheckpointUploadedKey: string | null = null;
        let inFlightCheckpointPromise: Promise<string | null> | null = null;

        const uploadProjectCheckpointToR2 = (): Promise<string | null> => {
            if (inFlightCheckpointPromise) return inFlightCheckpointPromise;
            inFlightCheckpointPromise = (async () => {
                if (!fs.existsSync(projectDir)) return midCheckpointUploadedKey;
                const entries = await fs.promises.readdir(projectDir).catch(() => [] as string[]);
                if (entries.length === 0) return midCheckpointUploadedKey;
                const ckptPath = path.join(outDir, `checkpoint-stage2-${Date.now()}-${Math.random().toString(36).slice(2, 7)}.tar.gz`);
                try {
                    await new Promise<void>((resolve) => {
                        const pack = spawn(
                            'tar',
                            ['--exclude=node_modules', '--exclude=.env*', '--exclude=.git', '-czf', ckptPath, '-C', projectDir, '.'],
                            { stdio: 'ignore' },
                        );
                        pack.on('close', () => resolve());
                        pack.on('error', () => resolve());
                    });
                    const st = await fs.promises.stat(ckptPath).catch(() => null);
                    if (!st || st.size <= 100) return midCheckpointUploadedKey;
                    const uploaded = await uploadArtifactToR2(ckptPath, `${r2Prefix}/source.tar.gz`, 'application/gzip').catch(() => null);
                    if (uploaded?.key) {
                        midCheckpointUploadedKey = uploaded.key;
                        if (input.onCheckpoint) {
                            await input.onCheckpoint(uploaded.key).catch(() => {});
                        }
                    }
                    return midCheckpointUploadedKey;
                } finally {
                    await fs.promises.rm(ckptPath, { force: true }).catch(() => {});
                }
            })().finally(() => {
                inFlightCheckpointPromise = null;
            });
            return inFlightCheckpointPromise;
        };

        activeCheckpointFlushes.set(String(job.id), uploadProjectCheckpointToR2);
        const containerLane: ContainerLane =
            (isDeterministicCaptionJob && (targetDurationSec === 0 || targetDurationSec <= 90)) ||
            instructionsObj?.lane === 'fast'
                ? 'fast'
                : 'heavy';

        const wrappedProgress = async (status: string, percent: number, message: string) => {
            await input.onProgress(status, percent, message);
            // Once Stage 2 audio/captions/scenes reach >=48%, snapshot workspace to R2 once so Spot evictions resume cleanly.
            if (percent >= 48 && !midCheckpointUploadedKey && !inFlightCheckpointPromise) {
                void uploadProjectCheckpointToR2();
            }
        };

        const requiredMemMb = parseMemoryLimitMb(resourceProfile.memory, containerLane === 'fast' ? 2500 : 2800);

        let result: { code: number; logs: string; cancelled: boolean };
        try {
            result = await runDockerContainer(
                dockerArgs,
                adaptiveTimeoutMs,
                containerName,
                outDir,
                input.isCancelled,
                wrappedProgress,
                containerLane,
                requiredMemMb,
            );
        } finally {
            activeCheckpointFlushes.delete(String(job.id));
        }

        // Persist refreshed OAuth session back to the owning user's vault if changed
        if (credMaterial && bundle && aad) {
            const refreshedBundle = await credMaterial.captureUpdatedBundle(homeDir, bundle).catch(() => null);
            if (refreshedBundle) {
                const { encrypted, keyId } = encryptCredentialBundle(refreshedBundle, aad);
                await input.onUpdatedCredentialBundle(encrypted, keyId);
            }
        }

        if (result.cancelled) {
            throw new Error('JOB_CANCELLED: Render job was cancelled by user.');
        }

        const videoPath = path.join(outDir, 'final.mp4');
        const rawFallbackPath = path.join(outDir, 'final_raw.mp4');
        const thumbPath = path.join(outDir, 'thumb.jpg');
        const sourcePath = path.join(outDir, 'source.tar.gz');
        const probePath = path.join(outDir, 'probe.json');

        let rescuedTimedOutVideo = false;
        if (result.code === 124) {
            if (!fs.existsSync(videoPath) && fs.existsSync(rawFallbackPath)) {
                const rawStat = await fs.promises.stat(rawFallbackPath).catch(() => null);
                if (rawStat && rawStat.size >= 256 * 1024) {
                    await new Promise<void>((resolve) => {
                        const remux = spawn(
                            'ffmpeg',
                            ['-y', '-i', rawFallbackPath, '-c', 'copy', '-movflags', '+faststart', videoPath],
                            { stdio: 'ignore' }
                        );
                        remux.on('close', () => resolve());
                        remux.on('error', () => resolve());
                    });
                }
            }
            const finStat = await fs.promises.stat(videoPath).catch(() => null);
            if (finStat && finStat.size >= 256 * 1024) {
                const probeOk = await new Promise<boolean>((resolve) => {
                    const p = spawn(
                        'ffprobe',
                        ['-v', 'error', '-select_streams', 'v:0', '-show_entries', 'stream=width,height:format=duration', '-of', 'json', videoPath],
                        { stdio: ['ignore', 'pipe', 'ignore'] }
                    );
                    let out = '';
                    p.stdout.on('data', (d) => { out += d.toString(); });
                    p.on('close', (code) => {
                        if (code !== 0) return resolve(false);
                        try {
                            const parsed = JSON.parse(out);
                            const dur = Number(parsed?.format?.duration || 0);
                            const hasV = Array.isArray(parsed?.streams) && parsed.streams.length > 0;
                            if (hasV && dur > 1.0) {
                                fs.writeFileSync(probePath, out, 'utf8');
                                return resolve(true);
                            }
                        } catch {}
                        resolve(false);
                    });
                    p.on('error', () => resolve(false));
                });
                if (probeOk) {
                    rescuedTimedOutVideo = true;
                }
            }
        }

        let sourceBundleKey: string | null = midCheckpointUploadedKey;
        if (!fs.existsSync(sourcePath) && fs.existsSync(projectDir)) {
            const entries = await fs.promises.readdir(projectDir).catch(() => [] as string[]);
            if (entries.length > 0) {
                await new Promise<void>((resolve) => {
                    const pack = spawn(
                        'tar',
                        ['--exclude=node_modules', '--exclude=.env*', '--exclude=.git', '-czf', sourcePath, '-C', projectDir, '.'],
                        { stdio: 'ignore' }
                    );
                    pack.on('close', () => resolve());
                    pack.on('error', () => resolve());
                });
            }
        }
        if (fs.existsSync(sourcePath)) {
            const st = await fs.promises.stat(sourcePath).catch(() => null);
            if (st && st.size > 100) {
                const uploadedSrc = await uploadArtifactToR2(sourcePath, `${r2Prefix}/source.tar.gz`, 'application/gzip').catch(() => null);
                if (uploadedSrc) sourceBundleKey = uploadedSrc.key;
            }
        }

        if (result.code !== 0 && !rescuedTimedOutVideo) {
            throw new SandboxRenderError(
                `Sandbox render failed (exit ${result.code}): ${result.logs.slice(-1500)}`,
                sourceBundleKey,
                result.logs.slice(-2000)
            );
        }

        await input.onProgress('UPLOADING', 85, 'Uploading your finished video...');

        const uploadedVideo = await uploadArtifactToR2(videoPath, `${r2Prefix}/final.mp4`, 'video/mp4');

        let outputThumbnailKey: string | null = null;
        let outputThumbnailUrl: string | null = null;
        if (fs.existsSync(thumbPath)) {
            const uploadedThumb = await uploadArtifactToR2(thumbPath, `${r2Prefix}/thumb.jpg`, 'image/jpeg');
            outputThumbnailKey = uploadedThumb.key;
            outputThumbnailUrl = uploadedThumb.url;
        }

        let durationMs: number | null = null;
        if (fs.existsSync(probePath)) {
            try {
                const probe = JSON.parse(await fs.promises.readFile(probePath, 'utf8'));
                const durSec = Number(probe?.format?.duration);
                if (Number.isFinite(durSec) && durSec > 0) {
                    durationMs = Math.round(durSec * 1000);
                }
            } catch {
                // Non-fatal
            }
        }

        let learnedStyleNotes: string | null = null;
        const styleNotesPath = path.join(outDir, 'style_notes.md');
        if (fs.existsSync(styleNotesPath)) {
            try {
                const rawNotes = (await fs.promises.readFile(styleNotesPath, 'utf8')).trim();
                if (rawNotes) learnedStyleNotes = rawNotes.slice(0, 4000);
            } catch {
                // Non-fatal
            }
        }

        let transcriptText: string | null = null;
        const transcriptCandidates = [
            path.join(outDir, 'transcript.json'),
            path.join(outDir, 'captions.json'),
            path.join(projectDir, 'public', 'transcript.json'),
            path.join(projectDir, 'public', 'captions.json'),
            path.join(outDir, 'subtitles.srt'),
        ];
        for (const cand of transcriptCandidates) {
            if (!fs.existsSync(cand)) continue;
            try {
                const rawTxt = await fs.promises.readFile(cand, 'utf8');
                if (cand.endsWith('.json')) {
                    const parsed: any = JSON.parse(rawTxt);
                    const text =
                        typeof parsed?.text === 'string'
                            ? parsed.text
                            : Array.isArray(parsed)
                              ? parsed.map((x: any) => x?.text || x?.word || '').join(' ')
                              : Array.isArray(parsed?.segments)
                                ? parsed.segments.map((s: any) => s?.text || '').join(' ')
                                : Array.isArray(parsed?.words)
                                  ? parsed.words.map((w: any) => w?.word || w?.text || '').join(' ')
                                  : '';
                    if (text.trim().length > 10) {
                        transcriptText = text.replace(/\s+/g, ' ').trim().slice(0, 2500);
                        break;
                    }
                } else {
                    const cleaned = rawTxt
                        .replace(/^\d+\s*$/gm, '')
                        .replace(/\d{2}:\d{2}:\d{2}[,.]\d{3}\s*-->\s*\d{2}:\d{2}:\d{2}[,.]\d{3}/g, '')
                        .replace(/\s+/g, ' ')
                        .trim();
                    if (cleaned.length > 10) {
                        transcriptText = cleaned.slice(0, 2500);
                        break;
                    }
                }
            } catch {
                // Ignore malformed optional transcript file
            }
        }

        let captionEditorOutputs: CaptionEditorOutputFiles | null = null;
        if (isDeterministicCaptionJob) {
            const extras: CaptionEditorOutputFiles = {};
            const tryUploadExtra = async (filename: string, mime: string) => {
                const p = path.join(outDir, filename);
                if (!fs.existsSync(p)) return null;
                const st = await fs.promises.stat(p).catch(() => null);
                if (!st || st.size <= 0) return null;
                return uploadArtifactToR2(p, `${r2Prefix}/${filename}`, mime).catch(() => null);
            };
            const [srtUp, vttUp, assUp, capJsonUp, mp3Up, wavUp, m4aUp] = await Promise.all([
                tryUploadExtra('subtitles.srt', 'application/x-subrip'),
                tryUploadExtra('subtitles.vtt', 'text/vtt'),
                tryUploadExtra('subtitles.ass', 'text/plain'),
                tryUploadExtra('captions.json', 'application/json'),
                tryUploadExtra('extracted_audio.mp3', 'audio/mpeg'),
                tryUploadExtra('extracted_audio.wav', 'audio/wav'),
                tryUploadExtra('extracted_audio.m4a', 'audio/mp4'),
            ]);
            if (srtUp) { extras.srtKey = srtUp.key; extras.srtUrl = srtUp.url; }
            if (vttUp) { extras.vttKey = vttUp.key; extras.vttUrl = vttUp.url; }
            if (assUp) { extras.assKey = assUp.key; extras.assUrl = assUp.url; }
            if (capJsonUp) { extras.captionsJsonKey = capJsonUp.key; extras.captionsJsonUrl = capJsonUp.url; }
            if (mp3Up) { extras.extractedAudioKey = mp3Up.key; extras.extractedAudioUrl = mp3Up.url; extras.extractedAudioFormat = 'mp3'; }
            else if (wavUp) { extras.extractedAudioKey = wavUp.key; extras.extractedAudioUrl = wavUp.url; extras.extractedAudioFormat = 'wav'; }
            else if (m4aUp) { extras.extractedAudioKey = m4aUp.key; extras.extractedAudioUrl = m4aUp.url; extras.extractedAudioFormat = 'm4a'; }
            if (Object.keys(extras).length > 0) {
                captionEditorOutputs = extras;
            }
        }

        // Pack thin private (userId, projectId, templateId) reusable capsule -> R2 Vault + NVMe LRU Cache
        let capsuleResult: RunRenderJobOutput['capsuleResult'] = null;
        const activeTemplateId =
            (capsuleMeta && typeof capsuleMeta.templateId === 'string' && capsuleMeta.templateId.trim()) ||
            (editingStyle && typeof editingStyle.id === 'string' && editingStyle.id.trim()) ||
            (typeof input.job.styleId === 'string' && input.job.styleId.trim()) ||
            '';
        if (activeTemplateId && fs.existsSync(projectDir)) {
            try {
                const tplMemPath = path.join(projectDir, 'TEMPLATE_MEMORY.md');
                let learnedSummary = '';
                const existingMem = fs.existsSync(tplMemPath)
                    ? (await fs.promises.readFile(tplMemPath, 'utf8')).trim()
                    : '';
                if (learnedStyleNotes && (!existingMem || learnedStyleNotes.trim().length > existingMem.length * 0.4)) {
                    learnedSummary = learnedStyleNotes.slice(0, 1800);
                    await fs.promises.writeFile(tplMemPath, learnedSummary + '\n', 'utf8');
                } else if (existingMem) {
                    learnedSummary = existingMem.slice(0, 1800);
                }

                const reusableDirs: string[] = [];
                for (const rel of ['src/scenes', 'src/theme.tokens.ts', 'TEMPLATE_MEMORY.md', 'package.json']) {
                    if (fs.existsSync(path.join(projectDir, rel))) reusableDirs.push(rel);
                }

                if (reusableDirs.length > 0 && reusableDirs.some((r) => r !== 'package.json')) {
                    const capTarPath = path.join(outDir, 'capsule.tar.gz');
                    await new Promise<void>((resolve) => {
                        const pack = spawn(
                            'tar',
                            ['--exclude=node_modules', '--exclude=.env*', '--exclude=.git', '-czf', capTarPath, '-C', projectDir, ...reusableDirs],
                            { stdio: 'ignore' }
                        );
                        pack.on('close', () => resolve());
                        pack.on('error', () => resolve());
                    });
                    if (fs.existsSync(capTarPath)) {
                        const capBuf = await fs.promises.readFile(capTarPath);
                        if (capBuf.length > 64 && capBuf.length <= 20 * 1024 * 1024) {
                            const sha = crypto.createHash('sha256').update(capBuf).digest('hex');
                            const scopedPid = String(input.job.projectId || '_root').replace(/[^a-zA-Z0-9._-]/g, '_') || '_root';
                            const safeTpl = activeTemplateId.replace(/[^a-zA-Z0-9._-]/g, '_');
                            const r2Key = buildExpectedCapsuleR2Key(input.job.userId, input.job.projectId, activeTemplateId);
                            const uploadedCap = await uploadArtifactToR2(capTarPath, r2Key, 'application/gzip').catch(() => null);
                            if (uploadedCap) {
                                const capsuleCacheDir = ensurePersistentCapsuleCacheDir() || resolveDefaultCapsuleCacheDir();
                                const localCached = path.join(capsuleCacheDir, input.job.userId, scopedPid, `${safeTpl}_${sha}.tar.gz`);
                                await fs.promises.mkdir(path.dirname(localCached), { recursive: true, mode: 0o700 }).catch(() => {});
                                await fs.promises.copyFile(capTarPath, localCached).catch(() => {});
                                pruneCapsuleCacheLru(capsuleCacheDir);
                                capsuleResult = {
                                    templateId: activeTemplateId,
                                    capsuleR2Key: uploadedCap.key,
                                    capsuleSha256: sha,
                                    capsuleBytes: capBuf.length,
                                    learnedSummaryMd: learnedSummary,
                                    reusableFiles: reusableDirs,
                                };
                            }
                        }
                    }
                }
            } catch {
                // Non-fatal capsule sync
            }
        }

        return {
            outputVideoKey: uploadedVideo.key,
            outputVideoUrl: uploadedVideo.url,
            outputThumbnailKey,
            outputThumbnailUrl,
            sourceBundleKey,
            durationMs,
            fileSizeBytes: uploadedVideo.sizeBytes,
            logsSnippet: result.logs.slice(-2000),
            learnedStyleNotes,
            transcriptText,
            captionEditorOutputs,
            capsuleResult,
        };
    } finally {
        if (ttsProxy) {
            await ttsProxy.close().catch(() => {});
        }
        // Always wipe temporary workspace and decrypted credentials immediately
        await fs.promises.rm(baseDir, { recursive: true, force: true }).catch(() => {});
    }
}

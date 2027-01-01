import crypto from 'crypto';
import { execFile, spawn } from 'child_process';
import fs from 'fs';
import os from 'os';
import path from 'path';
import { promisify } from 'util';
import { prisma, bumpNamespaceVersion } from '@workspace/db';
import {
    LIBRARY_QUOTA_BYTES,
    LIBRARY_URL_IMPORT_QUEUE_KEY,
    MAX_SINGLE_LIBRARY_FILE_BYTES,
    SocialDomainError,
    StudioLibraryService,
    processMediaForLibrary,
    type ProcessedMediaResult,
} from '@workspace/social-media';
import {
    YtDlpService,
    assertSafePublicUrl,
    classifyYtDlpError,
    detectPlatform,
    extractByPlatformFallback,
    fetchOpenGraphMeta,
    resolveSocialUrl,
} from '@workspace/video-engine-runtime';

const execFileAsync = promisify(execFile);
import {
    deleteObjectFromR2,
    getR2PublicUrl,
    isR2Configured,
    streamFileToR2,
    uploadDirectoryToR2Prefix,
} from '../storage/r2-storage';
import { NotificationService } from '../notifications/notification.service';
import { redis } from '../../config/redis';

export type UrlImportStatus = 'queued' | 'downloading' | 'processing' | 'completed' | 'failed';

export interface UrlImportJob {
    id: string;
    userId: string;
    projectId: string | null;
    folderId: string | null;
    url: string;
    extractAudio: boolean;
    status: UrlImportStatus;
    progress: number;
    stage: string;
    counts: { videos: number; audios: number; images: number; documents: number };
    importedAssetIds: string[];
    importedAssets: any[];
    error: string | null;
    errorCode?: string | null;
    createdAt: string;
    updatedAt: string;
}

export interface DownloadedCandidate {
    localPath: string;
    filename: string;
    type: 'video' | 'audio' | 'image';
    title: string;
    durationMs?: number;
}

export interface UrlImportDeps {
    db?: any;
    resolveDownload?: (params: {
        url: string;
        workDir: string;
        extractAudio: boolean;
        onProgress?: (pct: number, stage: string) => void;
    }) => Promise<{ title: string; items: DownloadedCandidate[] }>;
    compressAsset?: (params: {
        inputPath: string;
        workDir: string;
        type: 'video' | 'audio' | 'image';
        filename: string;
    }) => Promise<{ finalPath: string; finalExt: string; contentType: string } | ProcessedMediaResult>;
    uploadToR2?: (filePath: string, key: string, contentType: string) => Promise<string>;
    uploadDirToR2?: (
        localDir: string,
        prefix: string,
        concurrency?: number
    ) => Promise<{ uploadedCount: number; totalBytes: number; uploadedKeys: string[] }>;
    deleteFromR2?: (key: string) => Promise<void>;
    r2Configured?: () => boolean;
    notify?: (params: { userId: string; projectId: string | null; title: string; body: string; data?: Record<string, string> }) => Promise<void>;
}

const jobs = new Map<string, UrlImportJob>();
const inFlightProcesses = new Map<string, Promise<UrlImportJob>>();
const JOB_TTL_MS = 2 * 60 * 60 * 1000;
const JOB_TTL_SEC = 2 * 60 * 60;
const ACTIVE_SLOT_STALE_MS = 15 * 60 * 1000;
const REDIS_JOB_PREFIX = 'trimqa:library:url_import:';
const REDIS_USER_JOBS_PREFIX = 'trimqa:library:url_import_user:';
const REDIS_ACTIVE_SLOTS_PREFIX = 'trimqa:library:url_import_active:';

const CLAIM_URL_IMPORT_SLOT_LUA = `
local key = KEYS[1]
local jobId = ARGV[1]
local nowMs = tonumber(ARGV[2])
local staleMs = tonumber(ARGV[3])
local maxSlots = tonumber(ARGV[4])
local ttlSec = tonumber(ARGV[5])
local entries = redis.call('HGETALL', key)
local active = 0
for i = 1, #entries, 2 do
    local jid = entries[i]
    local ts = tonumber(entries[i + 1]) or 0
    if (nowMs - ts) > staleMs then
        redis.call('HDEL', key, jid)
    else
        active = active + 1
    end
end
if active >= maxSlots then
    return 0
end
redis.call('HSET', key, jobId, tostring(nowMs))
redis.call('EXPIRE', key, ttlSec)
return 1
`;

async function acquireActiveImportSlot(userId: string, jobId: string): Promise<boolean> {
    if (redis && redis.status === 'ready') {
        try {
            const res = await redis.eval(
                CLAIM_URL_IMPORT_SLOT_LUA,
                1,
                `${REDIS_ACTIVE_SLOTS_PREFIX}${userId}`,
                jobId,
                Date.now(),
                ACTIVE_SLOT_STALE_MS,
                3,
                1800,
            );
            return Number(res) === 1;
        } catch {
            // Fall back safely to local tracking if Redis transiently fails
        }
    }
    const activeForUser = Array.from(jobs.values()).filter(
        (j) =>
            j.userId === userId &&
            (j.status === 'queued' || j.status === 'downloading' || j.status === 'processing') &&
            Date.now() - new Date(j.updatedAt).getTime() <= ACTIVE_SLOT_STALE_MS,
    );
    return activeForUser.length < 3;
}

async function releaseActiveImportSlot(userId: string, jobId: string): Promise<void> {
    if (redis && redis.status === 'ready') {
        await redis.hdel(`${REDIS_ACTIVE_SLOTS_PREFIX}${userId}`, jobId).catch(() => {});
    }
}

async function persistJob(job: UrlImportJob): Promise<void> {
    jobs.set(job.id, job);
    try {
        if (redis && redis.status === 'ready') {
            const payload = JSON.stringify(job);
            await redis.set(`${REDIS_JOB_PREFIX}${job.id}`, payload, 'EX', JOB_TTL_SEC);
            await redis.zadd(`${REDIS_USER_JOBS_PREFIX}${job.userId}`, Date.now(), job.id);
            await redis.expire(`${REDIS_USER_JOBS_PREFIX}${job.userId}`, JOB_TTL_SEC);
        }
    } catch {}
}

async function readJobFromStore(jobId: string): Promise<UrlImportJob | null> {
    const mem = jobs.get(jobId);
    if (mem) return mem;
    try {
        if (redis && redis.status === 'ready') {
            const raw = await redis.get(`${REDIS_JOB_PREFIX}${jobId}`);
            if (raw) {
                const parsed = JSON.parse(raw) as UrlImportJob;
                jobs.set(parsed.id, parsed);
                return parsed;
            }
        }
    } catch {}
    return null;
}

function pruneExpiredJobs() {
    const cutoff = Date.now() - JOB_TTL_MS;
    for (const [k, v] of jobs.entries()) {
        if (new Date(v.updatedAt).getTime() < cutoff) {
            jobs.delete(k);
        }
    }
}

function runProcess(bin: string, args: string[], timeoutMs = 5 * 60 * 1000): Promise<{ code: number; stdout: string; stderr: string }> {
    return new Promise((resolve) => {
        const proc = spawn(bin, args, { stdio: ['ignore', 'pipe', 'pipe'] });
        let stdout = '';
        let stderr = '';
        proc.stdout?.on('data', (d) => {
            stdout += d.toString();
        });
        proc.stderr?.on('data', (d) => {
            stderr = (stderr + d.toString()).slice(-3000);
        });
        const timer = setTimeout(() => {
            try {
                proc.kill('SIGKILL');
            } catch {}
            resolve({ code: 124, stdout, stderr: `${stderr}\n[timeout]` });
        }, timeoutMs);
        proc.on('close', (code) => {
            clearTimeout(timer);
            resolve({ code: code ?? 1, stdout, stderr });
        });
        proc.on('error', (err) => {
            clearTimeout(timer);
            resolve({ code: 1, stdout, stderr: err.message });
        });
    });
}

function resolveFfmpegBin(): string {
    return YtDlpService.getFfmpegPath() || process.env.FFMPEG_PATH || 'ffmpeg';
}

export async function defaultCompressForLibrary(params: {
    inputPath: string;
    workDir: string;
    type: 'video' | 'audio' | 'image';
    filename: string;
}): Promise<ProcessedMediaResult | { finalPath: string; finalExt: string; contentType: string }> {
    return processMediaForLibrary({
        inputPath: params.inputPath,
        workDir: params.workDir,
        type: params.type,
        filename: params.filename,
    });
}

async function fetchWithSafeRedirects(
    rawUrl: string,
    init: { method?: string; headers?: Record<string, string>; timeoutMs?: number },
    maxHops = 5,
): Promise<Response> {
    let current = rawUrl;
    for (let hop = 0; hop <= maxHops; hop++) {
        await assertSafePublicUrl(current);
        const resp = await fetch(current, {
            method: init.method || 'GET',
            redirect: 'manual',
            headers: init.headers,
            signal: AbortSignal.timeout(init.timeoutMs ?? 60_000),
        });
        if (resp.status >= 300 && resp.status < 400) {
            const loc = resp.headers.get('location');
            await resp.body?.cancel().catch(() => {});
            if (!loc) {
                throw new Error(`HTTP ${resp.status} redirect without Location header`);
            }
            current = new URL(loc, current).toString();
            continue;
        }
        return resp;
    }
    throw new Error('Too many HTTP redirects while downloading media');
}

async function streamResponseToFileWithCap(
    resp: Response,
    destPath: string,
    maxBytes: number,
): Promise<{ contentType: string; sizeBytes: number }> {
    const contentType = String(resp.headers.get('content-type') || '').toLowerCase();
    const contentLength = Number(resp.headers.get('content-length') || 0);
    if (Number.isFinite(contentLength) && contentLength > maxBytes) {
        await resp.body?.cancel().catch(() => {});
        throw new Error(`Downloaded file exceeds the ${Math.round(maxBytes / (1024 * 1024))} MB limit.`);
    }
    if (!resp.body) {
        const buf = Buffer.from(await resp.arrayBuffer());
        if (buf.length === 0) throw new Error('Downloaded file was empty.');
        if (buf.length > maxBytes) throw new Error(`Downloaded file exceeds the ${Math.round(maxBytes / (1024 * 1024))} MB limit.`);
        await fs.promises.writeFile(destPath, buf);
        return { contentType, sizeBytes: buf.length };
    }

    const reader = resp.body.getReader();
    const out = fs.createWriteStream(destPath);
    let total = 0;
    try {
        while (true) {
            const { done, value } = await reader.read();
            if (done) break;
            if (value && value.byteLength > 0) {
                total += value.byteLength;
                if (total > maxBytes) {
                    await reader.cancel().catch(() => {});
                    out.destroy();
                    await fs.promises.unlink(destPath).catch(() => {});
                    throw new Error(`Downloaded file exceeds the ${Math.round(maxBytes / (1024 * 1024))} MB limit.`);
                }
                if (!out.write(value)) {
                    await new Promise<void>((resolve, reject) => {
                        out.once('drain', resolve);
                        out.once('error', reject);
                    });
                }
            }
        }
        await new Promise<void>((resolve, reject) => {
            out.end(() => resolve());
            out.once('error', reject);
        });
    } catch (err) {
        out.destroy();
        await fs.promises.unlink(destPath).catch(() => {});
        throw err;
    }
    if (total === 0) {
        await fs.promises.unlink(destPath).catch(() => {});
        throw new Error('Downloaded file was empty.');
    }
    return { contentType, sizeBytes: total };
}

async function downloadPublicUrlToFile(url: string, destPath: string, maxBytes = MAX_SINGLE_LIBRARY_FILE_BYTES): Promise<{ contentType: string; sizeBytes: number }> {
    const resp = await fetchWithSafeRedirects(url, {
        method: 'GET',
        headers: { 'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/126.0 Safari/537.36' },
        timeoutMs: 60_000,
    });
    if (!resp.ok) {
        await resp.body?.cancel().catch(() => {});
        throw new Error(`HTTP ${resp.status} while downloading media`);
    }
    return streamResponseToFileWithCap(resp, destPath, maxBytes);
}

function extFromMime(mime: string, fallbackType: 'video' | 'audio' | 'image'): string {
    if (mime.includes('png')) return '.png';
    if (mime.includes('webp')) return '.webp';
    if (mime.includes('gif')) return '.gif';
    if (mime.includes('jpeg') || mime.includes('jpg')) return '.jpg';
    if (mime.includes('mpeg') || mime.includes('mp3')) return '.mp3';
    if (mime.includes('wav')) return '.wav';
    if (mime.includes('mp4') || mime.includes('m4a')) return fallbackType === 'audio' ? '.m4a' : '.mp4';
    if (mime.includes('webm')) return '.webm';
    return fallbackType === 'image' ? '.jpg' : fallbackType === 'audio' ? '.mp3' : '.mp4';
}

async function tryCobaltCarouselOrMedia(
    targetUrl: string,
    workDir: string,
    extractAudio: boolean,
): Promise<{ title: string; items: DownloadedCandidate[] } | null> {
    const endpoint = (process.env.COBALT_API_URL || '').trim().replace(/\/+$/, '');
    if (!endpoint) return null;
    try {
        await assertSafePublicUrl(endpoint);
        const resp = await fetch(endpoint, {
            method: 'POST',
            headers: {
                'Content-Type': 'application/json',
                Accept: 'application/json',
                ...(process.env.COBALT_API_KEY ? { Authorization: `Api-Key ${process.env.COBALT_API_KEY}` } : {}),
            },
            body: JSON.stringify({
                url: targetUrl,
                videoQuality: '1080',
                downloadMode: extractAudio ? 'audio' : 'auto',
            }),
            signal: AbortSignal.timeout(20_000),
        });
        if (!resp.ok) return null;
        const data: any = await resp.json().catch(() => null);
        if (!data || typeof data !== 'object') return null;

        // Carousel / picker response -> download EVERY slide (photos & videos)
        if (data.status === 'picker' && Array.isArray(data.picker) && data.picker.length > 0) {
            const items: DownloadedCandidate[] = [];
            const slides = data.picker.slice(0, 20);
            for (let idx = 0; idx < slides.length; idx++) {
                const slide = slides[idx];
                const slideUrl = typeof slide?.url === 'string' ? slide.url : '';
                if (!slideUrl) continue;
                const slideKind: 'video' | 'image' = slide?.type === 'photo' ? 'image' : 'video';
                const tmpPath = path.join(workDir, `slide_${idx + 1}${slideKind === 'image' ? '.jpg' : '.mp4'}`);
                try {
                    const dl = await downloadPublicUrlToFile(slideUrl, tmpPath);
                    const ext = extFromMime(dl.contentType, slideKind);
                    const finalTmp = tmpPath.endsWith(ext) ? tmpPath : `${tmpPath}${ext}`;
                    if (finalTmp !== tmpPath) fs.renameSync(tmpPath, finalTmp);
                    items.push({
                        localPath: finalTmp,
                        filename: `slide_${idx + 1}${ext}`,
                        type: extractAudio && slideKind === 'video' ? 'audio' : slideKind,
                        title: `Carousel Slide ${idx + 1}`,
                    });
                } catch {}
            }
            if (items.length > 0) {
                return { title: 'Imported Carousel', items };
            }
        }

        if ((data.status === 'tunnel' || data.status === 'redirect') && typeof data.url === 'string') {
            const kind: 'video' | 'audio' | 'image' = extractAudio ? 'audio' : 'video';
            const rawPath = path.join(workDir, `cobalt_dl_${Date.now()}`);
            const dl = await downloadPublicUrlToFile(data.url, rawPath);
            const detectedKind: 'video' | 'audio' | 'image' = extractAudio
                ? 'audio'
                : dl.contentType.startsWith('image/')
                  ? 'image'
                  : dl.contentType.startsWith('audio/')
                    ? 'audio'
                    : kind;
            const ext = extFromMime(dl.contentType, detectedKind);
            const finalTmp = `${rawPath}${ext}`;
            fs.renameSync(rawPath, finalTmp);
            const filename = (typeof data.filename === 'string' && data.filename.trim()) || `imported_media${ext}`;
            return {
                title: filename.replace(/\.[^.]+$/, ''),
                items: [{ localPath: finalTmp, filename, type: detectedKind, title: filename }],
            };
        }
        return null;
    } catch {
        return null;
    }
}

export async function defaultResolveAndDownloadUrl(params: {
    url: string;
    workDir: string;
    extractAudio: boolean;
    onProgress?: (pct: number, stage: string) => void;
}): Promise<{ title: string; items: DownloadedCandidate[] }> {
    const resolvedUrl = await resolveSocialUrl(params.url);
    await assertSafePublicUrl(resolvedUrl);

    params.onProgress?.(15, 'Inspecting media link...');

    // 1) Direct media file URL check (image/video/audio via Content-Type or file extension)
    try {
        const parsedDirect = new URL(resolvedUrl);
        const pathExt = path.extname(parsedDirect.pathname).toLowerCase();
        const directVideoExt = ['.mp4', '.mov', '.webm', '.mkv', '.m4v'].includes(pathExt);
        const directAudioExt = ['.mp3', '.m4a', '.wav', '.aac', '.ogg', '.flac'].includes(pathExt);
        const directImageExt = ['.png', '.jpg', '.jpeg', '.webp', '.gif'].includes(pathExt);

        const head = await fetchWithSafeRedirects(resolvedUrl, {
            method: 'HEAD',
            headers: { 'User-Agent': 'Mozilla/5.0 (compatible; TrimqaBot/1.0)' },
            timeoutMs: 8_000,
        });
        const ct = String(head.headers.get('content-type') || '').toLowerCase();
        const isMediaMime = ct.startsWith('video/') || ct.startsWith('audio/') || ct.startsWith('image/');
        if (head.ok && (isMediaMime || directVideoExt || directAudioExt || directImageExt)) {
            const mediaType: 'video' | 'audio' | 'image' = params.extractAudio
                ? 'audio'
                : ct.startsWith('image/') || (!isMediaMime && directImageExt)
                  ? 'image'
                  : ct.startsWith('audio/') || (!isMediaMime && directAudioExt)
                    ? 'audio'
                    : 'video';
            const ext = isMediaMime ? extFromMime(ct, mediaType) : (pathExt || extFromMime(ct, mediaType));
            const fname = path.basename(parsedDirect.pathname) || `media${ext}`;
            const safeName = fname.includes('.') ? fname : `${fname}${ext}`;
            const dest = path.join(params.workDir, `direct_${safeName.replace(/[^a-zA-Z0-9._-]/g, '_')}`);
            params.onProgress?.(35, 'Downloading media...');
            await downloadPublicUrlToFile(resolvedUrl, dest);
            return {
                title: safeName.replace(/\.[^.]+$/, ''),
                items: [{ localPath: dest, filename: safeName, type: mediaType, title: safeName }],
            };
        }
    } catch {}

    // 2) Cobalt (supports TikTok/IG/Twitter/Reddit/YouTube + multi-slide carousels!)
    params.onProgress?.(25, 'Fetching media from platform...');
    const cobaltRes = await tryCobaltCarouselOrMedia(resolvedUrl, params.workDir, params.extractAudio);
    if (cobaltRes && cobaltRes.items.length > 0) {
        return cobaltRes;
    }

    // 3) Multi-tier yt-dlp (Deno/Node EJS + proxy/cookies + multi-client YouTube cascade + platform extractors)
    let title = 'Imported Media';
    let lastExtractionErrorCode: 'DATACENTER_BOT_BLOCK' | 'AUTH_REQUIRED' | 'EXTRACTION_FAILED' | null = null;
    const ffmpeg = YtDlpService.getFfmpegPath() || resolveFfmpegBin();
    const outDirFilesBefore = new Set(await fs.promises.readdir(params.workDir).catch(() => []));
    const hasNewDownloadedFiles = async () => {
        const cur = await fs.promises.readdir(params.workDir).catch(() => []);
        return cur.some((f) => !outDirFilesBefore.has(f) && !f.endsWith('.part') && !f.endsWith('.ytdl'));
    };

    try {
        params.onProgress?.(35, params.extractAudio ? 'Downloading audio...' : 'Downloading video...');
        await YtDlpService.downloadAnyPublicMedia({
            url: resolvedUrl,
            outputTemplate: path.join(params.workDir, '%(autonumber)s_%(id)s.%(ext)s'),
            extractAudio: params.extractAudio,
            maxFilesize: '500M',
            maxDurationSeconds: 605,
        });
    } catch (dlpErr: any) {
        const rawErr = String(dlpErr?.stderr || dlpErr?.message || dlpErr);
        if (/does not pass filter/i.test(rawErr) && /duration/i.test(rawErr)) {
            throw new SocialDomainError(
                'MEDIA_TOO_LONG',
                413,
                'URL media exceeds the 10-minute (600s) maximum import limit.',
            );
        }
        lastExtractionErrorCode = classifyYtDlpError(rawErr);
        console.warn(`[LibraryUrlImportService] yt-dlp attempt failed (${lastExtractionErrorCode}):`, String(dlpErr?.message || dlpErr).slice(0, 200));
    }

    // 4) Fast native/embed platform extractors (X FxTwitter, IG /embed/captioned/, FB HD, LinkedIn data-sources, TikTok rehydration, YouTube InnerTube)
    if (!(await hasNewDownloadedFiles())) {
        try {
            const fallback = await extractByPlatformFallback(resolvedUrl);
            if (fallback?.requiresAuth && fallback.candidates.length === 0) {
                lastExtractionErrorCode = 'AUTH_REQUIRED';
            } else if (fallback && fallback.candidates.length > 0) {
                if (fallback.title) title = fallback.title;
                const wantedCandidates = params.extractAudio
                    ? fallback.candidates.filter((c) => c.type === 'audio' || c.type === 'video').slice(0, 1)
                    : fallback.candidates;

                const dlPaths: Array<{ path: string; type: 'video' | 'audio' | 'image'; title?: string }> = [];
                for (let idx = 0; idx < wantedCandidates.length; idx++) {
                    const c = wantedCandidates[idx];
                    try {
                        const resp = await fetchWithSafeRedirects(c.url, {
                            method: 'GET',
                            headers: {
                                'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/133.0.0.0 Safari/537.36',
                                ...(c.headers || {}),
                            },
                            timeoutMs: 45_000,
                        });
                        if (!resp.ok) {
                            await resp.body?.cancel().catch(() => {});
                            continue;
                        }
                        const dst = path.join(params.workDir, `${String(idx + 1).padStart(2, '0')}_fallback${c.ext || '.mp4'}`);
                        const dl = await streamResponseToFileWithCap(resp, dst, MAX_SINGLE_LIBRARY_FILE_BYTES);
                        if (dl.sizeBytes < 1024) {
                            await fs.promises.unlink(dst).catch(() => {});
                            continue;
                        }
                        dlPaths.push({ path: dst, type: c.type, title: c.title });
                    } catch {}
                }

                // If YouTube InnerTube returned separate 1080p video-only + m4a audio-only, mux cleanly into single MP4.
                const vidOnly = dlPaths.find((d) => d.type === 'video');
                const audOnly = dlPaths.find((d) => d.type === 'audio');
                if (!params.extractAudio && vidOnly && audOnly) {
                    const muxedDst = path.join(params.workDir, '00_muxed_1080p.mp4');
                    try {
                        await execFileAsync(ffmpeg, ['-y', '-i', vidOnly.path, '-i', audOnly.path, '-c:v', 'copy', '-c:a', 'aac', muxedDst], {
                            timeout: 60_000,
                        });
                        if (fs.existsSync(muxedDst) && fs.statSync(muxedDst).size > 4096) {
                            await fs.promises.rm(vidOnly.path, { force: true }).catch(() => {});
                            await fs.promises.rm(audOnly.path, { force: true }).catch(() => {});
                        }
                    } catch {}
                }
            }
        } catch {}
    }

    const files = fs
        .readdirSync(params.workDir)
        .filter((f) => !f.startsWith('comp_') && /\.(mp4|mov|webm|mkv|m4a|mp3|wav|ogg|jpg|jpeg|png|webp)$/i.test(f))
        .sort();

    if (files.length > 0) {
        try {
            const og = await fetchOpenGraphMeta(resolvedUrl);
            if (og.title) title = og.title.slice(0, 120);
        } catch {}
        const items: DownloadedCandidate[] = files.slice(0, 20).map((f, idx) => {
            const ext = path.extname(f).toLowerCase();
            const isImg = ['.jpg', '.jpeg', '.png', '.webp'].includes(ext);
            const isAud = params.extractAudio || ['.m4a', '.mp3', '.wav', '.ogg'].includes(ext);
            const kind: 'video' | 'audio' | 'image' = isImg ? 'image' : isAud ? 'audio' : 'video';
            return {
                localPath: path.join(params.workDir, f),
                filename: f,
                type: kind,
                title: files.length > 1 ? `${title} (${idx + 1})` : title,
            };
        });
        return { title, items };
    }

    // 4) OpenGraph / HTML image & video fallback (run BEFORE failing on yt-dlp 403/bot-block so Snapchat, Threads, IG & FB still succeed if OG tags exist)
    params.onProgress?.(45, 'Extracting post media...');
    const og = await fetchOpenGraphMeta(resolvedUrl);
    if (og.title) title = og.title.slice(0, 120);
    const items: DownloadedCandidate[] = [];

    if (!params.extractAudio && og.videoUrl) {
        try {
            const tmp = path.join(params.workDir, `og_video_${Date.now()}.mp4`);
            await downloadPublicUrlToFile(og.videoUrl, tmp);
            items.push({ localPath: tmp, filename: `${title.slice(0, 40) || 'video'}.mp4`, type: 'video', title });
        } catch {}
    }

    if (items.length === 0 && !params.extractAudio) {
        const candidateImages = new Set<string>();
        if (og.image) candidateImages.add(og.image);
        try {
            const htmlResp = await fetch(resolvedUrl, {
                headers: { 'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) Chrome/126.0 Safari/537.36' },
                signal: AbortSignal.timeout(7_000),
            });
            if (htmlResp.ok) {
                const html = (await htmlResp.text()).slice(0, 512 * 1024);
                const imgRe = /<meta[^>]+(?:property|name)=["'](?:og:image(?::secure_url)?|twitter:image)["'][^>]+content=["']([^"']+)["']/gi;
                let m: RegExpExecArray | null;
                while ((m = imgRe.exec(html)) !== null && candidateImages.size < 15) {
                    const candidate = m[1]?.replace(/&amp;/g, '&').trim();
                    if (candidate && /^https?:\/\//i.test(candidate)) {
                        candidateImages.add(candidate);
                    }
                }
            }
        } catch {}

        let idx = 0;
        for (const imgUrl of candidateImages) {
            idx++;
            try {
                const tmp = path.join(params.workDir, `og_image_${idx}_${Date.now()}`);
                const dl = await downloadPublicUrlToFile(imgUrl, tmp);
                const ext = extFromMime(dl.contentType, 'image');
                const renamed = `${tmp}${ext}`;
                fs.renameSync(tmp, renamed);
                items.push({
                    localPath: renamed,
                    filename: candidateImages.size > 1 ? `slide_${idx}${ext}` : `${title.slice(0, 40) || 'photo'}${ext}`,
                    type: 'image',
                    title: candidateImages.size > 1 ? `${title} (${idx})` : title,
                });
            } catch {}
        }
    }

    if (items.length === 0) {
        if (lastExtractionErrorCode === 'DATACENTER_BOT_BLOCK' || lastExtractionErrorCode === 'AUTH_REQUIRED') {
            const plat = detectPlatform(resolvedUrl);
            const err: any = new Error(
                lastExtractionErrorCode === 'DATACENTER_BOT_BLOCK'
                    ? (plat === 'youtube'
                        ? 'Server IP requires YouTube verification — retrying directly via device connection.'
                        : `Server IP was rate-limited by ${plat} — retrying directly via device connection.`)
                    : `This ${plat === 'unknown' ? 'media' : plat} post appears private or requires sign-in.`,
            );
            err.errorCode = lastExtractionErrorCode;
            throw err;
        }
        const platform = detectPlatform(resolvedUrl, null);
        throw new Error(
            platform === 'unknown'
                ? 'Could not extract downloadable video, audio, or photo from this URL.'
                : `Could not download media from this ${platform} link (it may be private or require sign-in).`,
        );
    }

    return { title, items };
}

async function getUserStorageUsage(userId: string, dbOverride?: any) {
    if (dbOverride && typeof dbOverride.studioMediaAsset?.findMany === 'function') {
        const rows: any[] = await dbOverride.studioMediaAsset.findMany({
            where: { userId, deletedAt: null },
            select: { fileSizeBytes: true, rawSizeBytes: true, r2Key: true, rawR2Key: true },
        });
        let usedBytes = 0;
        for (const r of rows) {
            if (!r.r2Key && !r.rawR2Key) continue;
            const size = Number(r.fileSizeBytes || 0);
            const rawSize = Number(r.rawSizeBytes || 0);
            usedBytes += size > 0 ? size : rawSize;
        }
        return {
            quotaBytes: LIBRARY_QUOTA_BYTES,
            usedBytes,
            remainingBytes: Math.max(0, LIBRARY_QUOTA_BYTES - usedBytes),
        };
    }
    return StudioLibraryService.getStorageUsage(userId);
}

export interface ResolvedUrlCandidate {
    url: string;
    type: 'video' | 'audio' | 'image';
    ext: string;
    mime: string;
    title?: string;
    headers?: Record<string, string>;
    durationMs?: number;
}

export class LibraryUrlImportService {
    /**
     * Stateless lightweight resolver returning direct CDN media URLs so the mobile app downloads
     * and extracts audio directly on-device with zero EC2 media bandwidth, FFmpeg CPU, or R2 storage.
     */
    static async resolveUrlCandidates(
        rawUrl: string,
        extractAudio = false,
    ): Promise<{ title: string; source: string; items: ResolvedUrlCandidate[] }> {
        const trimmed = String(rawUrl || '').trim();
        if (!trimmed) {
            throw new SocialDomainError('URL_REQUIRED', 400, 'Please paste a media or social post URL.');
        }
        const normalizedUrl = /^https?:\/\//i.test(trimmed) ? trimmed : `https://${trimmed}`;
        try {
            await assertSafePublicUrl(normalizedUrl);
        } catch (err: any) {
            throw new SocialDomainError('INVALID_URL', 400, err?.message || 'Invalid or disallowed URL.');
        }

        const resolvedUrl = await resolveSocialUrl(normalizedUrl);
        await assertSafePublicUrl(resolvedUrl);

        // 1) Direct downloadable file URL (mp4/mov/webm/mp3/m4a/wav/png/jpg/webp)
        // Note: Google Cloud Storage / S3 signed URLs often return 403/405 to HEAD while GET (Range: bytes=0-0) succeeds.
        try {
            const parsedDirect = new URL(resolvedUrl);
            const pathExt = path.extname(parsedDirect.pathname).toLowerCase();
            const directVideoExt = ['.mp4', '.mov', '.webm', '.mkv', '.m4v'].includes(pathExt);
            const directAudioExt = ['.mp3', '.m4a', '.wav', '.aac', '.ogg', '.flac'].includes(pathExt);
            const directImageExt = ['.png', '.jpg', '.jpeg', '.webp', '.gif'].includes(pathExt);
            let probeResp = await fetchWithSafeRedirects(resolvedUrl, {
                method: 'HEAD',
                headers: { 'User-Agent': 'Mozilla/5.0 (compatible; TrimqaBot/1.0)' },
                timeoutMs: 6_000,
            });
            if (!probeResp.ok) {
                await probeResp.body?.cancel().catch(() => {});
                probeResp = await fetchWithSafeRedirects(resolvedUrl, {
                    method: 'GET',
                    headers: {
                        'User-Agent': 'Mozilla/5.0 (compatible; TrimqaBot/1.0)',
                        Range: 'bytes=0-0',
                    },
                    timeoutMs: 6_000,
                });
            }
            const ct = String(probeResp.headers.get('content-type') || '').toLowerCase();
            await probeResp.body?.cancel().catch(() => {});
            const isMediaMime = ct.startsWith('video/') || ct.startsWith('audio/') || ct.startsWith('image/');
            if (probeResp.ok && (isMediaMime || directVideoExt || directAudioExt || directImageExt)) {
                const mediaType: 'video' | 'audio' | 'image' =
                    ct.startsWith('image/') || (!isMediaMime && directImageExt)
                        ? 'image'
                        : ct.startsWith('audio/') || (!isMediaMime && directAudioExt)
                          ? 'audio'
                          : 'video';
                const ext = (isMediaMime ? extFromMime(ct, mediaType) : pathExt || extFromMime(ct, mediaType)).replace(/^\./, '');
                const fname = path.basename(parsedDirect.pathname) || `media.${ext}`;
                const title = fname.replace(/\.[^.]+$/, '') || 'Imported Media';
                if (!(extractAudio && mediaType === 'image')) {
                    return {
                        title,
                        source: 'direct',
                        items: [
                            {
                                url: resolvedUrl,
                                type: mediaType,
                                ext,
                                mime: ct.split(';')[0] || (mediaType === 'audio' ? 'audio/mp4' : mediaType === 'image' ? 'image/jpeg' : 'video/mp4'),
                                title,
                            },
                        ],
                    };
                }
            }
        } catch {}

        // 2) Cobalt JSON resolver (picker carousel or redirect/tunnel URL without storing on EC2)
        const cobaltEndpoint = (process.env.COBALT_API_URL || '').trim().replace(/\/+$/, '');
        if (cobaltEndpoint) {
            try {
                await assertSafePublicUrl(cobaltEndpoint);
                const resp = await fetch(cobaltEndpoint, {
                    method: 'POST',
                    headers: {
                        'Content-Type': 'application/json',
                        Accept: 'application/json',
                        ...(process.env.COBALT_API_KEY ? { Authorization: `Api-Key ${process.env.COBALT_API_KEY}` } : {}),
                    },
                    body: JSON.stringify({
                        url: resolvedUrl,
                        videoQuality: '1080',
                        downloadMode: extractAudio ? 'audio' : 'auto',
                    }),
                    signal: AbortSignal.timeout(15_000),
                });
                if (resp.ok) {
                    const data: any = await resp.json().catch(() => null);
                    if (data?.status === 'picker' && Array.isArray(data.picker) && data.picker.length > 0) {
                        const items: ResolvedUrlCandidate[] = [];
                        for (let i = 0; i < Math.min(20, data.picker.length); i++) {
                            const slide = data.picker[i];
                            const su = typeof slide?.url === 'string' ? slide.url : '';
                            if (!su.startsWith('http')) continue;
                            const isPhoto = slide?.type === 'photo';
                            if (extractAudio && isPhoto) continue;
                            items.push({
                                url: su,
                                type: isPhoto ? 'image' : 'video',
                                ext: isPhoto ? 'jpg' : 'mp4',
                                mime: isPhoto ? 'image/jpeg' : 'video/mp4',
                                title: `Carousel Slide ${i + 1}`,
                            });
                        }
                        if (items.length > 0) return { title: 'Imported Carousel', source: 'cobalt', items };
                    }
                    if ((data?.status === 'redirect' || data?.status === 'tunnel') && typeof data.url === 'string') {
                        const isAudio = Boolean(extractAudio);
                        return {
                            title: String(data.filename || 'Imported Media').replace(/\.[^.]+$/, ''),
                            source: 'cobalt',
                            items: [
                                {
                                    url: data.url,
                                    type: isAudio ? 'audio' : 'video',
                                    ext: isAudio ? 'm4a' : 'mp4',
                                    mime: isAudio ? 'audio/mp4' : 'video/mp4',
                                    title: String(data.filename || 'Imported Media'),
                                },
                            ],
                        };
                    }
                }
            } catch {}
        }

        // 3) Fast native platform extractors (X FxTwitter, IG /embed/captioned/, FB HD, LinkedIn, TikTok, InnerTube)
        try {
            const fallback = await extractByPlatformFallback(resolvedUrl);
            if (fallback && fallback.candidates.length > 0) {
                const filtered = extractAudio
                    ? fallback.candidates.filter((c) => c.type === 'audio' || c.type === 'video').slice(0, 1)
                    : fallback.candidates;
                if (filtered.length > 0) {
                    return {
                        title: (fallback.title || 'Imported Media').slice(0, 140),
                        source: 'platform_extractor',
                        items: filtered.slice(0, 20).map((c) => ({
                            url: c.url,
                            type: c.type,
                            ext: String(c.ext || (c.type === 'image' ? 'jpg' : c.type === 'audio' ? 'm4a' : 'mp4')).replace(/^\./, ''),
                            mime: c.type === 'image' ? 'image/jpeg' : c.type === 'audio' ? 'audio/mp4' : 'video/mp4',
                            title: c.title || fallback.title,
                            ...(c.headers ? { headers: c.headers } : {}),
                        })),
                    };
                }
            }
        } catch {}

        // 4) yt-dlp dumpSingleJson metadata-only resolution (no media bytes downloaded to EC2!)
        try {
            const isYouTube = /(?:youtube\.com|youtu\.be)/i.test(resolvedUrl);
            const info: any = await YtDlpService.executeWithFallback(
                resolvedUrl,
                {
                    ...YtDlpService.buildBaseFlags({ isYouTube }),
                    dumpSingleJson: true,
                    noPlaylist: true,
                },
                isYouTube,
            );
            const durSec = Number(info?.duration || 0);
            if (durSec > 605) {
                throw new SocialDomainError(
                    'MEDIA_TOO_LONG',
                    413,
                    'URL media exceeds the 10-minute (600s) maximum import limit.',
                );
            }
            const formats: any[] = Array.isArray(info?.formats) ? info.formats : [];
            const title = String(info?.title || 'Imported Media').slice(0, 140);
            const httpHeaders =
                info?.http_headers && typeof info.http_headers === 'object' ? (info.http_headers as Record<string, string>) : undefined;

            if (extractAudio) {
                const audioOnly = formats
                    .filter((f) => f?.url && f?.vcodec === 'none' && f?.acodec && f.acodec !== 'none' && String(f.protocol || '').startsWith('http'))
                    .sort((a, b) => Number(b.abr || b.tbr || 0) - Number(a.abr || a.tbr || 0))[0];
                const fallbackMuxed = formats
                    .filter((f) => f?.url && f?.vcodec && f.vcodec !== 'none' && f?.acodec && f.acodec !== 'none' && String(f.protocol || '').startsWith('http'))
                    .sort((a, b) => Number(b.height || 0) - Number(a.height || 0))[0];
                const picked = audioOnly || fallbackMuxed;
                if (picked?.url) {
                    const isPureAudio = picked.vcodec === 'none';
                    return {
                        title,
                        source: 'ytdlp_json',
                        items: [
                            {
                                url: String(picked.url),
                                type: isPureAudio ? 'audio' : 'video',
                                ext: String(picked.ext || (isPureAudio ? 'm4a' : 'mp4')),
                                mime: isPureAudio ? 'audio/mp4' : 'video/mp4',
                                title,
                                durationMs: durSec > 0 ? Math.round(durSec * 1000) : 0,
                                ...(httpHeaders ? { headers: httpHeaders } : {}),
                            },
                        ],
                    };
                }
            } else {
                const bestMuxed = formats
                    .filter(
                        (f) =>
                            f?.url &&
                            f?.vcodec &&
                            f.vcodec !== 'none' &&
                            f?.acodec &&
                            f.acodec !== 'none' &&
                            (Number(f.height || 0) <= 1080) &&
                            String(f.protocol || '').startsWith('http'),
                    )
                    .sort((a, b) => Number(b.height || 0) - Number(a.height || 0) || Number(b.tbr || 0) - Number(a.tbr || 0))[0];
                const directUrl = bestMuxed?.url || (typeof info?.url === 'string' && String(info?.protocol || '').startsWith('http') ? info.url : null);
                if (directUrl) {
                    return {
                        title,
                        source: 'ytdlp_json',
                        items: [
                            {
                                url: String(directUrl),
                                type: 'video',
                                ext: String(bestMuxed?.ext || info?.ext || 'mp4'),
                                mime: 'video/mp4',
                                title,
                                durationMs: durSec > 0 ? Math.round(durSec * 1000) : 0,
                                ...(httpHeaders ? { headers: httpHeaders } : {}),
                            },
                        ],
                    };
                }
            }
        } catch (err: any) {
            if (err instanceof SocialDomainError) throw err;
        }

        // 5) OpenGraph HTML video / image metadata
        try {
            const og = await fetchOpenGraphMeta(resolvedUrl);
            const title = (og.title || 'Imported Media').slice(0, 120);
            if (og.videoUrl) {
                return {
                    title,
                    source: 'opengraph',
                    items: [{ url: og.videoUrl, type: 'video', ext: 'mp4', mime: 'video/mp4', title }],
                };
            }
            if (!extractAudio && og.image) {
                return {
                    title,
                    source: 'opengraph',
                    items: [{ url: og.image, type: 'image', ext: 'jpg', mime: 'image/jpeg', title }],
                };
            }
        } catch {}

        throw new SocialDomainError(
            'URL_RESOLVE_FAILED',
            422,
            'Could not resolve a direct media link from this URL (it may be private or require sign-in).',
        );
    }

    static async startImport(
        params: {
            userId: string;
            projectId?: string | null;
            folderId?: string | null;
            url: string;
            extractAudio?: boolean;
        },
        deps: UrlImportDeps = {},
    ): Promise<UrlImportJob> {
        pruneExpiredJobs();
        const rawUrl = String(params.url || '').trim();
        if (!rawUrl) {
            throw new SocialDomainError('URL_REQUIRED', 400, 'Please paste a media or social post URL.');
        }

        const normalizedUrl = /^https?:\/\//i.test(rawUrl) ? rawUrl : `https://${rawUrl}`;
        try {
            await assertSafePublicUrl(normalizedUrl);
        } catch (err: any) {
            throw new SocialDomainError('INVALID_URL', 400, err?.message || 'Invalid or disallowed URL.');
        }

        const r2Ready = deps.r2Configured ? deps.r2Configured() : isR2Configured();
        if (!r2Ready) {
            throw new SocialDomainError('STORAGE_UNAVAILABLE', 503, 'Cloud library storage is temporarily unavailable.');
        }

        const db = deps.db ?? (prisma as any);
        if (params.projectId && typeof db.project?.findFirst === 'function') {
            const ownedProject = await db.project.findFirst({
                where: { id: String(params.projectId), userId: params.userId, deletedAt: null },
                select: { id: true },
            });
            if (!ownedProject) {
                throw new SocialDomainError('NOT_FOUND', 404, 'Project not found.');
            }
        }
        if (params.projectId) {
            if (typeof db.project?.findFirst === 'function') {
                const ownedProject = await db.project.findFirst({
                    where: { id: String(params.projectId), userId: params.userId },
                    select: { id: true, deletedAt: true },
                });
                if (!ownedProject || ownedProject.deletedAt != null) {
                    throw new SocialDomainError('NOT_FOUND', 404, 'Project not found.');
                }
            }
        }
        if (params.folderId && typeof db.studioMediaFolder?.findFirst === 'function') {
            const ownedFolder = await db.studioMediaFolder.findFirst({
                where: { id: String(params.folderId), userId: params.userId, deletedAt: null },
                select: { id: true, projectId: true },
            });
            if (!ownedFolder) {
                throw new SocialDomainError('NOT_FOUND', 404, 'Target folder not found.');
            }
            if ((ownedFolder.projectId ?? null) !== (params.projectId ?? null)) {
                throw new SocialDomainError('CROSS_PROJECT_CONFLICT', 409, 'Target folder belongs to a different project.');
            }
        }

        const candidateJobId = `liburl_${crypto.randomUUID().replace(/-/g, '').slice(0, 16)}`;
        const slotAcquired = await acquireActiveImportSlot(params.userId, candidateJobId);
        if (!slotAcquired) {
            throw new SocialDomainError(
                'TOO_MANY_IMPORTS',
                429,
                'Up to 3 simultaneous URL imports are allowed at once. Wait for one to finish.',
            );
        }

        let usage: Awaited<ReturnType<typeof getUserStorageUsage>>;
        try {
            usage = await getUserStorageUsage(params.userId, deps.db);
        } catch (err) {
            await releaseActiveImportSlot(params.userId, candidateJobId);
            throw err;
        }
        if (usage.remainingBytes <= 0 || usage.usedBytes >= LIBRARY_QUOTA_BYTES) {
            await releaseActiveImportSlot(params.userId, candidateJobId);
            throw new SocialDomainError(
                'STORAGE_QUOTA_EXCEEDED',
                413,
                '2 GB Library storage limit reached. Delete some files from your Library to import more.',
            );
        }

        const nowIso = new Date().toISOString();
        const job: UrlImportJob = {
            id: candidateJobId,
            userId: params.userId,
            projectId: params.projectId || null,
            folderId: params.folderId || null,
            url: normalizedUrl,
            extractAudio: Boolean(params.extractAudio),
            status: 'queued',
            progress: 5,
            stage: 'Queued for download...',
            counts: { videos: 0, audios: 0, images: 0, documents: 0 },
            importedAssetIds: [],
            importedAssets: [],
            error: null,
            errorCode: null,
            createdAt: nowIso,
            updatedAt: nowIso,
        };
        await persistJob(job);

        const hasInlineProcessorStubs = Boolean(
            deps.resolveDownload || deps.compressAsset || deps.uploadToR2 || deps.uploadDirToR2,
        );
        const shouldOffload =
            !hasInlineProcessorStubs &&
            process.env.URL_IMPORT_OFFLOAD_TO_WORKER === 'true' &&
            redis &&
            redis.status === 'ready';

        if (shouldOffload) {
            try {
                await redis.rpush(LIBRARY_URL_IMPORT_QUEUE_KEY, job.id);
                return { ...job };
            } catch {
                // Fall back to in-process execution if queue push fails
            }
        }

        setImmediate(() => {
            this.processJob(job.id, deps).catch((err) => {
                console.error('[LibraryUrlImportService] Background job crashed:', err);
            });
        });

        return { ...job };
    }

    static async getJob(userId: string, jobId: string, projectId?: string | null): Promise<UrlImportJob> {
        pruneExpiredJobs();
        const job = await readJobFromStore(jobId);
        if (!job || job.userId !== userId || (projectId && job.projectId && job.projectId !== projectId)) {
            throw new SocialDomainError('NOT_FOUND', 404, 'URL import job not found.');
        }
        return { ...job };
    }

    static async listJobs(userId: string, projectId?: string | null): Promise<UrlImportJob[]> {
        pruneExpiredJobs();
        try {
            if (redis && redis.status === 'ready') {
                const ids = await redis.zrevrange(`${REDIS_USER_JOBS_PREFIX}${userId}`, 0, 19);
                for (const jid of ids || []) {
                    await readJobFromStore(jid);
                }
            }
        } catch {}
        return Array.from(jobs.values())
            .filter((j) => j.userId === userId && (!projectId || j.projectId === projectId))
            .sort((a, b) => new Date(b.createdAt).getTime() - new Date(a.createdAt).getTime())
            .slice(0, 20)
            .map((j) => ({ ...j }));
    }

    static async processJob(jobId: string, deps: UrlImportDeps = {}): Promise<UrlImportJob> {
        const existingPromise = inFlightProcesses.get(jobId);
        if (existingPromise) return existingPromise;

        const job = await readJobFromStore(jobId);
        if (!job) throw new Error(`Job ${jobId} missing`);
        if (job.status === 'completed' || job.status === 'failed') {
            return { ...job };
        }

        const run = this._runProcessJob(job, deps).finally(() => {
            inFlightProcesses.delete(jobId);
        });
        inFlightProcesses.set(jobId, run);
        return run;
    }

    static async processQueuedJobById(jobId: string, deps: UrlImportDeps = {}): Promise<boolean> {
        const job = await readJobFromStore(jobId);
        if (!job) return false;
        if (job.status === 'completed' || job.status === 'failed') {
            await releaseActiveImportSlot(job.userId, job.id);
            return false;
        }
        await this.processJob(jobId, deps);
        return true;
    }

    private static async _runProcessJob(job: UrlImportJob, deps: UrlImportDeps = {}): Promise<UrlImportJob> {

        const db = deps.db ?? (prisma as any);
        const resolveDownloadFn = deps.resolveDownload ?? defaultResolveAndDownloadUrl;
        const compressFn = deps.compressAsset ?? defaultCompressForLibrary;
        const uploadR2Fn = deps.uploadToR2 ?? streamFileToR2;
        const uploadDirFn = deps.uploadDirToR2 ?? uploadDirectoryToR2Prefix;
        const deleteR2Fn = deps.deleteFromR2 ?? deleteObjectFromR2;
        const notifyFn =
            deps.notify ??
            (async (n) => {
                await NotificationService.dispatch({
                    userId: n.userId,
                    projectId: n.projectId,
                    type: 'library_import',
                    title: n.title.slice(0, 180),
                    message: n.body.slice(0, 1000),
                    route: '/library',
                    link: '/library',
                    data: n.data || {},
                }).catch(() => null);
            });

        const update = (patch: Partial<UrlImportJob>) => {
            Object.assign(job, patch, { updatedAt: new Date().toISOString() });
            void persistJob(job);
        };

        const workDir = await fs.promises.mkdtemp(path.join(os.tmpdir(), `trimqa-url-lib-${job.id}-`));
        try {
            update({ status: 'downloading', progress: 15, stage: 'Downloading from URL...' });
            const downloaded = await resolveDownloadFn({
                url: job.url,
                workDir,
                extractAudio: job.extractAudio,
                onProgress: (pct, stage) => update({ progress: Math.min(55, Math.max(15, pct)), stage }),
            });

            const items = downloaded.items || [];
            if (items.length === 0) {
                throw new Error('No downloadable media found at that URL.');
            }

            update({ status: 'processing', progress: 60, stage: `Optimizing ${items.length} file${items.length > 1 ? 's' : ''} for R2...` });

            const importedAssets: any[] = [];
            const importedAssetIds: string[] = [];
            const counts = { videos: 0, audios: 0, images: 0, documents: 0 };

            for (let i = 0; i < items.length; i++) {
                const candidate = items[i];
                const assetId = `lib_${crypto.randomUUID().replace(/-/g, '').slice(0, 20)}`;
                const rawStat = await fs.promises.stat(candidate.localPath);

                const compressed = await compressFn({
                    inputPath: candidate.localPath,
                    workDir,
                    type: candidate.type,
                    filename: candidate.filename,
                });

                const isHls = 'kind' in compressed && compressed.kind === 'hls';
                const probedDurMs = isHls
                    ? compressed.durationMs
                    : Number((compressed as any).durationMs || candidate.durationMs || 0);
                if (probedDurMs > 605_000) {
                    if (isHls) {
                        await fs.promises.rm(compressed.hlsDir, { recursive: true, force: true }).catch(() => {});
                    } else if ((compressed as any).finalPath && (compressed as any).finalPath !== candidate.localPath) {
                        await fs.promises.rm((compressed as any).finalPath, { force: true }).catch(() => {});
                    }
                    await fs.promises.rm(candidate.localPath, { force: true }).catch(() => {});
                    throw new SocialDomainError(
                        'MEDIA_TOO_LONG',
                        413,
                        'URL media exceeds the 10-minute (600s) maximum import limit.',
                    );
                }
                const compSize = isHls
                    ? compressed.totalBytes
                    : (await fs.promises.stat((compressed as any).finalPath)).size;
                const usage = await getUserStorageUsage(job.userId, deps.db);
                if (usage.usedBytes + compSize > LIBRARY_QUOTA_BYTES) {
                    throw new SocialDomainError(
                        'STORAGE_QUOTA_EXCEEDED',
                        413,
                        '2 GB Library storage limit reached while saving imported media.',
                    );
                }

                const baseNoExt = path.basename(candidate.filename).replace(/\.[^.]+$/, '').replace(/[^a-zA-Z0-9._-]/g, '_').slice(0, 80) || assetId;
                const rawKeyIfAny = `library-raw/${job.userId}/${assetId}/${baseNoExt}`;

                let finalKey: string;
                let publicUrl: string;
                let thumbKey: string | null = null;
                let thumbUrl: string | null = null;
                let mediaMetadata: any = { format: 'single' };
                let finalDurationMs = candidate.durationMs || 0;
                let contentType = 'application/octet-stream';

                if (isHls) {
                    const hlsPrefix = `library-media/${job.userId}/${assetId}/hls`;
                    await uploadDirFn(compressed.hlsDir, hlsPrefix, 8);
                    finalKey = `${hlsPrefix}/${compressed.masterFilename}`;
                    publicUrl = getR2PublicUrl(finalKey);
                    if (compressed.thumbPath && fs.existsSync(compressed.thumbPath)) {
                        thumbKey = `${hlsPrefix}/thumb.jpg`;
                        thumbUrl = getR2PublicUrl(thumbKey);
                    }
                    contentType = compressed.contentType;
                    finalDurationMs = compressed.durationMs > 0 ? compressed.durationMs : finalDurationMs;
                    mediaMetadata = {
                        format: 'hls_fmp4',
                        variants: compressed.variants,
                        width: compressed.width,
                        height: compressed.height,
                        fps: compressed.fps,
                        segmentCount: compressed.segmentCount,
                        processingMs: compressed.processingMs,
                    };
                    await fs.promises.rm(compressed.hlsDir, { recursive: true, force: true }).catch(() => {});
                } else {
                    const single = compressed as { finalPath: string; finalExt: string; contentType: string; durationMs?: number };
                    finalKey = `library-media/${job.userId}/${assetId}/${baseNoExt}${single.finalExt}`;
                    contentType = single.contentType;
                    publicUrl = await uploadR2Fn(single.finalPath, finalKey, single.contentType);
                    if (single.durationMs && single.durationMs > 0) finalDurationMs = single.durationMs;
                    if (single.finalPath !== candidate.localPath) {
                        await fs.promises.rm(single.finalPath, { force: true }).catch(() => {});
                    }
                }

                await deleteR2Fn(rawKeyIfAny).catch(() => {});
                await fs.promises.rm(candidate.localPath, { force: true }).catch(() => {});

                const displayTitle =
                    items.length > 1
                        ? `${(downloaded.title || candidate.title || 'Slide').slice(0, 140)} (${i + 1}/${items.length})`
                        : (candidate.title || downloaded.title || baseNoExt).slice(0, 180);

                const createdRow = await db.studioMediaAsset.create({
                    data: {
                        id: assetId,
                        userId: job.userId,
                        projectId: job.projectId,
                        folderId: job.folderId,
                        name: displayTitle,
                        type: candidate.type,
                        durationMs: finalDurationMs,
                        fileSizeBytes: BigInt(compSize),
                        rawSizeBytes: BigInt(rawStat.size),
                        compressedSizeBytes: BigInt(compSize),
                        mimeType: contentType,
                        rawR2Key: null,
                        r2Key: finalKey,
                        r2Url: publicUrl,
                        ...(isHls ? { hlsMasterKey: finalKey, hlsMasterUrl: publicUrl, thumbnailKey: thumbKey, thumbnailUrl: thumbUrl, mediaMetadata } : {}),
                        compressionStatus: 'ready',
                        compressionError: null,
                        tags: [candidate.type, 'url-import', 'cloud-library'],
                        deletedAt: null,
                    },
                });

                if (candidate.type === 'video') counts.videos++;
                else if (candidate.type === 'audio') counts.audios++;
                else if (candidate.type === 'image') counts.images++;
                else counts.documents++;

                importedAssetIds.push(assetId);
                importedAssets.push({
                    ...createdRow,
                    fileSizeBytes: Number(createdRow.fileSizeBytes ?? compSize),
                    rawSizeBytes: Number(createdRow.rawSizeBytes ?? rawStat.size),
                    compressedSizeBytes: Number(createdRow.compressedSizeBytes ?? compSize),
                });

                const pct = 60 + Math.round(((i + 1) / items.length) * 35);
                update({
                    progress: Math.min(96, pct),
                    stage: `Saved ${i + 1}/${items.length} compressed to R2...`,
                    counts: { ...counts },
                    importedAssetIds: [...importedAssetIds],
                    importedAssets: [...importedAssets],
                });
            }

            update({
                status: 'completed',
                progress: 100,
                stage: 'Downloaded & saved to Library',
                counts,
                importedAssetIds,
                importedAssets,
            });

            const summaryParts = [
                counts.videos > 0 ? `${counts.videos} video${counts.videos > 1 ? 's' : ''}` : null,
                counts.images > 0 ? `${counts.images} photo${counts.images > 1 ? 's' : ''}` : null,
                counts.audios > 0 ? `${counts.audios} audio` : null,
            ].filter(Boolean);

            await notifyFn({
                userId: job.userId,
                projectId: job.projectId,
                title: 'Library import ready',
                body: `Downloaded & optimized ${summaryParts.join(', ') || 'media'} to your Library.`,
                data: { jobId: job.id },
            });

            return { ...job };
        } catch (err: any) {
            const msg = String(err?.message || 'URL download failed').slice(0, 260);
            const errorCode = typeof err?.errorCode === 'string' ? err.errorCode : null;
            update({
                status: 'failed',
                progress: 100,
                stage: 'Download failed',
                error: msg,
                errorCode,
            });
            if (errorCode !== 'DATACENTER_BOT_BLOCK') {
                await notifyFn({
                    userId: job.userId,
                    projectId: job.projectId,
                    title: 'Library URL import failed',
                    body: msg,
                    data: { jobId: job.id },
                });
            }
            return { ...job };
        } finally {
            await releaseActiveImportSlot(job.userId, job.id);
            await bumpNamespaceVersion(`lib:${job.userId}`).catch(() => {});
            await fs.promises.rm(workDir, { recursive: true, force: true }).catch(() => {});
        }
    }
}

import crypto from 'crypto';
import { execFile, spawn } from 'child_process';
import fs from 'fs';
import os from 'os';
import path from 'path';
import { promisify } from 'util';
import { prisma } from '@workspace/db';
import {
    LIBRARY_QUOTA_BYTES,
    MAX_SINGLE_LIBRARY_FILE_BYTES,
    SocialDomainError,
    StudioLibraryService,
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
import { deleteObjectFromR2, isR2Configured, streamFileToR2 } from '../storage/r2-storage';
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
    }) => Promise<{ finalPath: string; finalExt: string; contentType: string }>;
    uploadToR2?: (filePath: string, key: string, contentType: string) => Promise<string>;
    deleteFromR2?: (key: string) => Promise<void>;
    r2Configured?: () => boolean;
    notify?: (params: { userId: string; projectId: string | null; title: string; body: string; data?: Record<string, string> }) => Promise<void>;
}

const jobs = new Map<string, UrlImportJob>();
const inFlightProcesses = new Map<string, Promise<UrlImportJob>>();
const JOB_TTL_MS = 2 * 60 * 60 * 1000;
const JOB_TTL_SEC = 2 * 60 * 60;
const REDIS_JOB_PREFIX = 'trimqa:library:url_import:';
const REDIS_USER_JOBS_PREFIX = 'trimqa:library:url_import_user:';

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
}): Promise<{ finalPath: string; finalExt: string; contentType: string }> {
    const ffmpeg = resolveFfmpegBin();
    const ext = path.extname(params.filename).toLowerCase();
    const rawStat = await fs.promises.stat(params.inputPath);

    if (params.type === 'video') {
        const outPath = path.join(params.workDir, `comp_${crypto.randomUUID().slice(0, 8)}.mp4`);
        const res = await runProcess(ffmpeg, [
            '-y',
            '-i',
            params.inputPath,
            '-c:v',
            'libx264',
            '-crf',
            '20',
            '-preset',
            'medium',
            '-profile:v',
            'high',
            '-pix_fmt',
            'yuv420p',
            '-vf',
            "scale='min(1920,iw)':'min(1920,ih)':force_original_aspect_ratio=decrease:force_divisible_by=2",
            '-c:a',
            'aac',
            '-b:a',
            '128k',
            '-movflags',
            '+faststart',
            outPath,
        ]);
        if (res.code === 0 && fs.existsSync(outPath)) {
            const outStat = await fs.promises.stat(outPath);
            if (outStat.size > 0 && (outStat.size < rawStat.size || rawStat.size > 25 * 1024 * 1024)) {
                return { finalPath: outPath, finalExt: '.mp4', contentType: 'video/mp4' };
            }
        }
        return {
            finalPath: params.inputPath,
            finalExt: ext || '.mp4',
            contentType: ext === '.webm' ? 'video/webm' : 'video/mp4',
        };
    }

    const isVideoInputForAudio = ['.mp4', '.mov', '.webm', '.mkv', '.m4v', '.wav', '.flac'].includes(ext);
    if (params.type === 'audio' && (isVideoInputForAudio || rawStat.size > 128 * 1024)) {
        const outPath = path.join(params.workDir, `comp_${crypto.randomUUID().slice(0, 8)}.m4a`);
        const res = await runProcess(ffmpeg, [
            '-y',
            '-i',
            params.inputPath,
            '-vn',
            '-c:a',
            'aac',
            '-b:a',
            '128k',
            '-movflags',
            '+faststart',
            outPath,
        ]);
        if (res.code === 0 && fs.existsSync(outPath)) {
            const outStat = await fs.promises.stat(outPath);
            if (outStat.size > 0 && (isVideoInputForAudio || outStat.size < rawStat.size * 0.98)) {
                return { finalPath: outPath, finalExt: '.m4a', contentType: 'audio/mp4' };
            }
        }
        return {
            finalPath: params.inputPath,
            finalExt: ext || '.mp3',
            contentType: ext === '.wav' ? 'audio/wav' : ext === '.m4a' ? 'audio/mp4' : 'audio/mpeg',
        };
    }

    if (params.type === 'image' && ext !== '.svg' && ext !== '.gif' && rawStat.size > 150 * 1024) {
        const outPath = path.join(params.workDir, `comp_${crypto.randomUUID().slice(0, 8)}.webp`);
        const res = await runProcess(ffmpeg, [
            '-y',
            '-i',
            params.inputPath,
            '-vf',
            "scale='min(2048,iw)':'min(2048,ih)':force_original_aspect_ratio=decrease",
            '-quality',
            '86',
            outPath,
        ]);
        if (res.code === 0 && fs.existsSync(outPath)) {
            const outStat = await fs.promises.stat(outPath);
            if (outStat.size > 0 && outStat.size < rawStat.size * 0.95) {
                return { finalPath: outPath, finalExt: '.webp', contentType: 'image/webp' };
            }
        }
    }

    const mimeMap: Record<string, string> = {
        '.mp4': 'video/mp4',
        '.mov': 'video/quicktime',
        '.webm': 'video/webm',
        '.mp3': 'audio/mpeg',
        '.m4a': 'audio/mp4',
        '.wav': 'audio/wav',
        '.png': 'image/png',
        '.jpg': 'image/jpeg',
        '.jpeg': 'image/jpeg',
        '.webp': 'image/webp',
        '.gif': 'image/gif',
    };
    return {
        finalPath: params.inputPath,
        finalExt: ext || (params.type === 'image' ? '.jpg' : params.type === 'audio' ? '.mp3' : '.mp4'),
        contentType: mimeMap[ext] || (params.type === 'image' ? 'image/jpeg' : params.type === 'audio' ? 'audio/mpeg' : 'video/mp4'),
    };
}

async function downloadPublicUrlToFile(url: string, destPath: string, maxBytes = MAX_SINGLE_LIBRARY_FILE_BYTES): Promise<{ contentType: string; sizeBytes: number }> {
    await assertSafePublicUrl(url);
    const resp = await fetch(url, {
        redirect: 'follow',
        headers: { 'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/126.0 Safari/537.36' },
        signal: AbortSignal.timeout(60_000),
    });
    if (!resp.ok) {
        throw new Error(`HTTP ${resp.status} while downloading media`);
    }
    const contentType = String(resp.headers.get('content-type') || '').toLowerCase();
    const buf = Buffer.from(await resp.arrayBuffer());
    if (buf.length === 0) throw new Error('Downloaded file was empty.');
    if (buf.length > maxBytes) throw new Error('Downloaded file exceeds the 1 GB limit.');
    await fs.promises.writeFile(destPath, buf);
    return { contentType, sizeBytes: buf.length };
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

        const head = await fetch(resolvedUrl, {
            method: 'HEAD',
            redirect: 'follow',
            headers: { 'User-Agent': 'Mozilla/5.0 (compatible; TrimqaBot/1.0)' },
            signal: AbortSignal.timeout(8_000),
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
    const ffmpeg = YtDlpService.getFfmpegPath() || process.env.FFMPEG_PATH || 'ffmpeg';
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
        });
    } catch (dlpErr: any) {
        lastExtractionErrorCode = classifyYtDlpError(dlpErr?.stderr || dlpErr?.message || dlpErr);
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
                        await assertSafePublicUrl(c.url);
                        const resp = await fetch(c.url, {
                            headers: {
                                'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/133.0.0.0 Safari/537.36',
                                ...(c.headers || {}),
                            },
                            signal: AbortSignal.timeout(45_000),
                        });
                        if (!resp.ok) continue;
                        const buf = Buffer.from(await resp.arrayBuffer());
                        if (buf.length < 1024 || buf.length > 500 * 1024 * 1024) continue;
                        const dst = path.join(params.workDir, `${String(idx + 1).padStart(2, '0')}_fallback${c.ext || '.mp4'}`);
                        await fs.promises.writeFile(dst, buf);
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

export class LibraryUrlImportService {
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
        if (params.folderId && typeof db.studioMediaFolder?.findFirst === 'function') {
            const ownedFolder = await db.studioMediaFolder.findFirst({
                where: { id: String(params.folderId), userId: params.userId, deletedAt: null },
                select: { id: true },
            });
            if (!ownedFolder) {
                throw new SocialDomainError('NOT_FOUND', 404, 'Target folder not found.');
            }
        }

        const usage = await getUserStorageUsage(params.userId, deps.db);
        if (usage.remainingBytes <= 0 || usage.usedBytes >= LIBRARY_QUOTA_BYTES) {
            throw new SocialDomainError(
                'STORAGE_QUOTA_EXCEEDED',
                413,
                '2 GB Library storage limit reached. Delete some files from your Library to import more.',
            );
        }

        const nowIso = new Date().toISOString();
        const job: UrlImportJob = {
            id: `liburl_${crypto.randomUUID().replace(/-/g, '').slice(0, 16)}`,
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

        setImmediate(() => {
            this.processJob(job.id, deps).catch((err) => {
                console.error('[LibraryUrlImportService] Background job crashed:', err);
            });
        });

        return { ...job };
    }

    static async getJob(userId: string, jobId: string): Promise<UrlImportJob> {
        pruneExpiredJobs();
        const job = await readJobFromStore(jobId);
        if (!job || job.userId !== userId) {
            throw new SocialDomainError('NOT_FOUND', 404, 'URL import job not found.');
        }
        return { ...job };
    }

    static async listJobs(userId: string): Promise<UrlImportJob[]> {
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
            .filter((j) => j.userId === userId)
            .sort((a, b) => new Date(b.createdAt).getTime() - new Date(a.createdAt).getTime())
            .slice(0, 20)
            .map((j) => ({ ...j }));
    }

    static async processJob(jobId: string, deps: UrlImportDeps = {}): Promise<UrlImportJob> {
        const existingPromise = inFlightProcesses.get(jobId);
        if (existingPromise) return existingPromise;

        const job = jobs.get(jobId);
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

    private static async _runProcessJob(job: UrlImportJob, deps: UrlImportDeps = {}): Promise<UrlImportJob> {

        const db = deps.db ?? (prisma as any);
        const resolveDownloadFn = deps.resolveDownload ?? defaultResolveAndDownloadUrl;
        const compressFn = deps.compressAsset ?? defaultCompressForLibrary;
        const uploadR2Fn = deps.uploadToR2 ?? streamFileToR2;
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

                const compStat = await fs.promises.stat(compressed.finalPath);
                const usage = await getUserStorageUsage(job.userId, deps.db);
                if (usage.usedBytes + compStat.size > LIBRARY_QUOTA_BYTES) {
                    throw new SocialDomainError(
                        'STORAGE_QUOTA_EXCEEDED',
                        413,
                        '2 GB Library storage limit reached while saving imported media.',
                    );
                }

                const baseNoExt = path.basename(candidate.filename).replace(/\.[^.]+$/, '').replace(/[^a-zA-Z0-9._-]/g, '_').slice(0, 80) || assetId;
                const finalKey = `library-media/${job.userId}/${assetId}/${baseNoExt}${compressed.finalExt}`;
                const rawKeyIfAny = `library-raw/${job.userId}/${assetId}/${baseNoExt}`;

                const publicUrl = await uploadR2Fn(compressed.finalPath, finalKey, compressed.contentType);
                // Ensure raw object is deleted if any raw key existed
                await deleteR2Fn(rawKeyIfAny).catch(() => {});

                // Delete local uncompressed & compressed temp files immediately after R2 upload
                await fs.promises.rm(candidate.localPath, { force: true }).catch(() => {});
                if (compressed.finalPath !== candidate.localPath) {
                    await fs.promises.rm(compressed.finalPath, { force: true }).catch(() => {});
                }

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
                        durationMs: candidate.durationMs || 0,
                        fileSizeBytes: BigInt(compStat.size),
                        rawSizeBytes: BigInt(rawStat.size),
                        compressedSizeBytes: BigInt(compStat.size),
                        mimeType: compressed.contentType,
                        rawR2Key: null,
                        r2Key: finalKey,
                        r2Url: publicUrl,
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
                    fileSizeBytes: Number(createdRow.fileSizeBytes ?? compStat.size),
                    rawSizeBytes: Number(createdRow.rawSizeBytes ?? compStat.size),
                    compressedSizeBytes: Number(createdRow.compressedSizeBytes ?? compStat.size),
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
            await fs.promises.rm(workDir, { recursive: true, force: true }).catch(() => {});
        }
    }
}

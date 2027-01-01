/**
 * Shared YouTube/Instagram-style Parallel Media Processing Pipeline.
 *
 * - Enforces hard 300 MB size cap & 5-minute (300s) max duration via ffprobe.
 * - Transcodes videos into CMAF/fMP4 chunked HLS (`master.m3u8` + `360p` + `1080p` variants)
 *   using single-decode dual-scale filter graphs, parallel GOP-chunk encoding for >= 45s clips,
 *   and perceptual H.264 tuning (`CRF 24` / `aq-mode 3` for 1080p; `CRF 28` for 360p).
 * - Compresses audio (AAC-LC 96k/64k `.m4a`), images (WebP q82 capped at 2048px), and PDFs.
 * - Uses only Node core modules (`child_process`, `fs`, `os`, `path`) so both `apps/backend`
 *   and `services/render-worker` share one authoritative implementation.
 */
import { spawn } from 'child_process';
import fs from 'fs';
import os from 'os';
import path from 'path';

export const MAX_LIBRARY_FILE_BYTES = 300 * 1024 * 1024; // 300 MB strict upload ceiling
export const MAX_LIBRARY_MEDIA_DURATION_SEC = 600; // 10 minutes (supports AI Video <=3m and Caption Editor <=10m)
export const MAX_LIBRARY_MEDIA_DURATION_TOLERANCE_SEC = 605; // +5s container rounding grace
export const LIBRARY_PROCESS_QUEUE_KEY = 'trimqa:library:process_queue';
export const LIBRARY_URL_IMPORT_QUEUE_KEY = 'trimqa:library:url_import_queue';

export class MediaLimitError extends Error {
    code: 'MEDIA_TOO_LARGE' | 'MEDIA_TOO_LONG' | 'MEDIA_CORRUPT';
    constructor(code: 'MEDIA_TOO_LARGE' | 'MEDIA_TOO_LONG' | 'MEDIA_CORRUPT', message: string) {
        super(message);
        this.name = 'MediaLimitError';
        this.code = code;
    }
}

export interface MediaProbeInfo {
    durationSec: number;
    width: number;
    height: number;
    fps: number;
    hasVideo: boolean;
    hasAudio: boolean;
    audioChannels: number;
    videoCodec: string | null;
    bitrateBps: number;
}

export type ProcessedMediaResult =
    | {
          kind: 'hls';
          hlsDir: string;
          masterFilename: 'master.m3u8';
          thumbPath: string | null;
          totalBytes: number;
          rawBytes: number;
          durationMs: number;
          width: number;
          height: number;
          fps: number;
          variants: Array<'1080p' | '360p'>;
          segmentCount: number;
          processingMs: number;
          contentType: 'application/vnd.apple.mpegurl';
          compressed: true;
      }
    | {
          kind: 'single';
          finalPath: string;
          finalExt: string;
          contentType: string;
          rawBytes: number;
          finalBytes: number;
          durationMs: number;
          processingMs: number;
          compressed: boolean;
      };

export function runMediaCmd(
    bin: string,
    args: string[],
    timeoutMs = 10 * 60 * 1000,
    captureStdout = false,
    cwd?: string
): Promise<{ code: number; stdout: string; stderr: string }> {
    return new Promise((resolve) => {
        const proc = spawn(bin, args, {
            ...(cwd ? { cwd } : {}),
            stdio: ['ignore', captureStdout ? 'pipe' : 'ignore', 'pipe'],
        });
        let stdout = '';
        let stderr = '';
        if (captureStdout) {
            proc.stdout?.on('data', (d) => {
                stdout += d.toString();
            });
        }
        proc.stderr?.on('data', (d) => {
            stderr = (stderr + d.toString()).slice(-3000);
        });
        const timer = setTimeout(() => {
            try {
                proc.kill('SIGKILL');
            } catch {
                // ignore
            }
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

function parseFrameRate(raw?: string): number {
    if (!raw) return 30;
    const parts = raw.split('/').map((n) => Number(n));
    if (parts.length === 2 && parts[0] > 0 && parts[1] > 0) {
        const val = parts[0] / parts[1];
        return Number.isFinite(val) && val > 0 ? Math.min(120, val) : 30;
    }
    const single = Number(raw);
    return Number.isFinite(single) && single > 0 ? Math.min(120, single) : 30;
}

export async function probeMediaFile(inputPath: string): Promise<MediaProbeInfo> {
    const res = await runMediaCmd(
        'ffprobe',
        ['-v', 'quiet', '-print_format', 'json', '-show_format', '-show_streams', inputPath],
        30_000,
        true
    );
    if (res.code !== 0 || !res.stdout.trim()) {
        return {
            durationSec: 0,
            width: 0,
            height: 0,
            fps: 30,
            hasVideo: false,
            hasAudio: false,
            audioChannels: 2,
            videoCodec: null,
            bitrateBps: 0,
        };
    }

    let parsed: any = {};
    try {
        parsed = JSON.parse(res.stdout);
    } catch {
        return {
            durationSec: 0,
            width: 0,
            height: 0,
            fps: 30,
            hasVideo: false,
            hasAudio: false,
            audioChannels: 2,
            videoCodec: null,
            bitrateBps: 0,
        };
    }

    const streams: any[] = Array.isArray(parsed.streams) ? parsed.streams : [];
    const vStream = streams.find((s) => s.codec_type === 'video' && s.disposition?.attached_pic !== 1);
    const aStream = streams.find((s) => s.codec_type === 'audio');
    const formatDur = Number(parsed.format?.duration || 0);
    const streamDur = Number(vStream?.duration || aStream?.duration || 0);
    const durationSec = Number.isFinite(formatDur) && formatDur > 0 ? formatDur : Number.isFinite(streamDur) ? streamDur : 0;

    return {
        durationSec: Math.max(0, durationSec),
        width: Number(vStream?.width || 0),
        height: Number(vStream?.height || 0),
        fps: parseFrameRate(vStream?.avg_frame_rate || vStream?.r_frame_rate),
        hasVideo: Boolean(vStream),
        hasAudio: Boolean(aStream),
        audioChannels: Math.max(1, Number(aStream?.channels || 2)),
        videoCodec: vStream?.codec_name ? String(vStream.codec_name) : null,
        bitrateBps: Number(parsed.format?.bit_rate || 0),
    };
}

function makeEven(n: number): number {
    const v = Math.max(2, Math.round(n));
    return v % 2 === 0 ? v : v - 1;
}

function computeScaledDimensions(srcW: number, srcH: number, maxLongEdge: number, targetShortEdge?: number): { w: number; h: number } {
    if (srcW <= 0 || srcH <= 0) {
        return targetShortEdge ? { w: 360, h: 640 } : { w: 1080, h: 1920 };
    }
    const isPortrait = srcH >= srcW;
    if (targetShortEdge) {
        const short = Math.min(srcW, srcH, targetShortEdge);
        if (isPortrait) {
            return { w: makeEven(short), h: makeEven((short * srcH) / srcW) };
        }
        return { w: makeEven((short * srcW) / srcH), h: makeEven(short) };
    }
    const long = Math.max(srcW, srcH);
    if (long <= maxLongEdge) {
        return { w: makeEven(srcW), h: makeEven(srcH) };
    }
    const ratio = maxLongEdge / long;
    return { w: makeEven(srcW * ratio), h: makeEven(srcH * ratio) };
}

async function folderStats(dir: string): Promise<{ totalBytes: number; segmentCount: number }> {
    let totalBytes = 0;
    let segmentCount = 0;
    const walk = async (cur: string) => {
        const entries = await fs.promises.readdir(cur, { withFileTypes: true });
        for (const ent of entries) {
            const full = path.join(cur, ent.name);
            if (ent.isDirectory()) {
                await walk(full);
            } else if (ent.isFile()) {
                const st = await fs.promises.stat(full);
                totalBytes += st.size;
                if (ent.name.endsWith('.m4s')) segmentCount += 1;
            }
        }
    };
    await walk(dir);
    return { totalBytes, segmentCount };
}

async function encodeChunkToMp4Pair(params: {
    inputPath: string;
    out1080Path: string | null;
    out360Path: string;
    dim1080: { w: number; h: number };
    dim360: { w: number; h: number };
    hasAudio: boolean;
    targetFps: number;
    threadsPerJob: number;
}): Promise<void> {
    const audioArgs1080 = params.hasAudio ? ['-map', '0:a:0', '-c:a', 'aac', '-b:a', '96k', '-ac', '2', '-ar', '44100'] : ['-an'];
    const audioArgs360 = params.hasAudio ? ['-map', '0:a:0', '-c:a', 'aac', '-b:a', '64k', '-ac', '2', '-ar', '44100'] : ['-an'];
    const gop = Math.max(48, Math.round(params.targetFps * 4));

    const args: string[] = ['-y', '-i', params.inputPath, '-threads', String(params.threadsPerJob)];

    if (params.out1080Path) {
        args.push(
            '-filter_complex',
            `[0:v]fps=${params.targetFps},split=2[v1][v2];[v1]scale=${params.dim1080.w}:${params.dim1080.h}:flags=lanczos,format=yuv420p[out1080];[v2]scale=${params.dim360.w}:${params.dim360.h}:flags=bilinear,format=yuv420p[out360]`,
            '-map',
            '[out1080]',
            ...audioArgs1080,
            '-c:v',
            'libx264',
            '-preset',
            'veryfast',
            '-profile:v',
            'high',
            '-level:v',
            '4.1',
            '-crf',
            '26',
            '-maxrate',
            '1900k',
            '-bufsize',
            '3800k',
            '-aq-mode',
            '3',
            '-psy-rd',
            '1.0:0.15',
            '-g',
            String(gop),
            '-keyint_min',
            String(gop),
            '-sc_threshold',
            '0',
            '-avoid_negative_ts',
            'make_zero',
            params.out1080Path,
            '-map',
            '[out360]',
            ...audioArgs360,
            '-c:v',
            'libx264',
            '-preset',
            'veryfast',
            '-profile:v',
            'main',
            '-level:v',
            '3.1',
            '-crf',
            '30',
            '-maxrate',
            '360k',
            '-bufsize',
            '720k',
            '-aq-mode',
            '2',
            '-g',
            String(gop),
            '-keyint_min',
            String(gop),
            '-sc_threshold',
            '0',
            '-avoid_negative_ts',
            'make_zero',
            params.out360Path
        );
    } else {
        const audioArgsSd = params.hasAudio ? ['-map', '0:a:0', '-c:a', 'aac', '-b:a', '80k', '-ac', '2', '-ar', '44100'] : ['-an'];
        args.push(
            '-vf',
            `fps=${params.targetFps},scale=${params.dim360.w}:${params.dim360.h}:flags=lanczos,format=yuv420p`,
            '-map',
            '0:v:0',
            ...audioArgsSd,
            '-c:v',
            'libx264',
            '-preset',
            'veryfast',
            '-profile:v',
            'main',
            '-level:v',
            '3.1',
            '-crf',
            '27',
            '-maxrate',
            '850k',
            '-bufsize',
            '1700k',
            '-aq-mode',
            '3',
            '-g',
            String(gop),
            '-keyint_min',
            String(gop),
            '-sc_threshold',
            '0',
            '-avoid_negative_ts',
            'make_zero',
            params.out360Path
        );
    }

    const res = await runMediaCmd('ffmpeg', args, 10 * 60 * 1000);
    if (res.code !== 0) {
        throw new Error(`Chunk encode failed (${res.code}): ${res.stderr}`);
    }
}

async function packageMp4ChunksToFmp4Hls(chunkFiles: string[], outDir: string, listDir: string): Promise<void> {
    await fs.promises.mkdir(outDir, { recursive: true });
    const concatPath = path.join(listDir, `concat_${path.basename(outDir)}.txt`);
    const lines = chunkFiles.map((f) => `file '${f.replace(/\\/g, '/').replace(/'/g, "'\\''")}'`);
    await fs.promises.writeFile(concatPath, lines.join('\n'), 'utf8');

    const res = await runMediaCmd(
        'ffmpeg',
        [
            '-y',
            '-f',
            'concat',
            '-safe',
            '0',
            '-i',
            concatPath,
            '-c',
            'copy',
            '-f',
            'hls',
            '-hls_time',
            '4',
            '-hls_playlist_type',
            'vod',
            '-hls_flags',
            'independent_segments',
            '-hls_segment_type',
            'fmp4',
            '-hls_fmp4_init_filename',
            'init.mp4',
            '-hls_segment_filename',
            'seg_%03d.m4s',
            'playlist.m3u8',
        ],
        2 * 60 * 1000,
        false,
        outDir
    );
    if (res.code !== 0) {
        throw new Error(`HLS fMP4 packaging failed (${res.code}): ${res.stderr}`);
    }
}

async function processVideoToDualTierHls(params: {
    inputPath: string;
    workDir: string;
    rawBytes: number;
    concurrency?: number;
}): Promise<ProcessedMediaResult> {
    const startedAt = Date.now();
    const probe = await probeMediaFile(params.inputPath);
    if (probe.durationSec > MAX_LIBRARY_MEDIA_DURATION_TOLERANCE_SEC) {
        throw new MediaLimitError(
            'MEDIA_TOO_LONG',
            `Video is ${Math.round(probe.durationSec)}s long — maximum supported duration is 10 minutes (600 seconds).`
        );
    }

    const hlsDir = path.join(params.workDir, 'hls');
    const chunksDir = path.join(params.workDir, 'chunks');
    await fs.promises.mkdir(hlsDir, { recursive: true });
    await fs.promises.mkdir(chunksDir, { recursive: true });

    const shortEdge = Math.min(probe.width || 1080, probe.height || 1920);
    // Use dual 1080p + 360p HLS for HD/FullHD/4K (>= 640p); single crisp adaptive tier for <= 540p clips
    // so already-small WhatsApp/screen-share clips compress 50-70% without storing two redundant tiers.
    const include1080 = probe.width === 0 || probe.height === 0 || shortEdge >= 640;
    const dim1080 = computeScaledDimensions(probe.width, probe.height, 1920);
    const dim360 = include1080
        ? computeScaledDimensions(probe.width, probe.height, 640, 360)
        : computeScaledDimensions(probe.width, probe.height, 960, Math.min(shortEdge || 480, 480));
    const targetFps = Math.max(15, Math.min(30, Math.round(probe.fps || 30)));

    // Extract lightweight JPEG poster (< 25 KB) for Library grid/sheet previews
    const thumbPath = path.join(hlsDir, 'thumb.jpg');
    const thumbSeek = Math.min(1.0, Math.max(0.1, probe.durationSec * 0.25)).toFixed(2);
    const thumbRes = await runMediaCmd(
        'ffmpeg',
        ['-y', '-ss', thumbSeek, '-i', params.inputPath, '-vframes', '1', '-vf', "scale='min(480,iw)':-2", '-q:v', '4', thumbPath],
        20_000
    );
    const hasThumb = thumbRes.code === 0 && fs.existsSync(thumbPath) && fs.statSync(thumbPath).size > 0;

    // Parallel GOP chunk split for >= 45s videos (like YouTube's chunk pipeline)
    let sourceChunks: string[] = [params.inputPath];
    if (probe.durationSec >= 45) {
        const splitPattern = path.join(chunksDir, 'raw_%03d.mp4');
        const splitRes = await runMediaCmd(
            'ffmpeg',
            [
                '-y',
                '-i',
                params.inputPath,
                '-map',
                '0:v:0',
                ...(probe.hasAudio ? ['-map', '0:a:0'] : []),
                '-c',
                'copy',
                '-f',
                'segment',
                '-segment_time',
                '24',
                '-reset_timestamps',
                '1',
                splitPattern,
            ],
            60_000
        );
        if (splitRes.code === 0) {
            const found = (await fs.promises.readdir(chunksDir))
                .filter((f) => f.startsWith('raw_') && f.endsWith('.mp4'))
                .sort()
                .map((f) => path.join(chunksDir, f));
            if (found.length >= 2) {
                sourceChunks = found;
            }
        }
    }

    const totalCores = Math.max(1, os.cpus().length);
    const parallelWorkers = Math.max(1, Math.min(sourceChunks.length, params.concurrency ?? Math.min(4, totalCores)));
    const threadsPerJob = Math.max(1, Math.floor(totalCores / parallelWorkers));

    const out1080Chunks: Array<string | null> = new Array(sourceChunks.length).fill(null);
    const out360Chunks: string[] = new Array(sourceChunks.length);
    let cursor = 0;

    await Promise.all(
        Array.from({ length: parallelWorkers }, async () => {
            while (cursor < sourceChunks.length) {
                const idx = cursor++;
                const p1080 = include1080 ? path.join(chunksDir, `enc_1080_${String(idx).padStart(3, '0')}.mp4`) : null;
                const p360 = path.join(chunksDir, `enc_360_${String(idx).padStart(3, '0')}.mp4`);
                await encodeChunkToMp4Pair({
                    inputPath: sourceChunks[idx],
                    out1080Path: p1080,
                    out360Path: p360,
                    dim1080,
                    dim360,
                    hasAudio: probe.hasAudio,
                    targetFps,
                    threadsPerJob,
                });
                out1080Chunks[idx] = p1080;
                out360Chunks[idx] = p360;
            }
        })
    );

    const variants: Array<'1080p' | '360p'> = [];
    if (include1080) {
        await packageMp4ChunksToFmp4Hls(
            out1080Chunks.filter((x): x is string => Boolean(x)),
            path.join(hlsDir, '1080p'),
            chunksDir
        );
        variants.push('1080p');
    }
    await packageMp4ChunksToFmp4Hls(out360Chunks, path.join(hlsDir, '360p'), chunksDir);
    variants.push('360p');

    const masterLines = ['#EXTM3U', '#EXT-X-VERSION:7'];
    if (include1080) {
        masterLines.push(`#EXT-X-STREAM-INF:BANDWIDTH=2600000,RESOLUTION=${dim1080.w}x${dim1080.h},CODECS="avc1.640029,mp4a.40.2"`);
        masterLines.push('1080p/playlist.m3u8');
    }
    masterLines.push(`#EXT-X-STREAM-INF:BANDWIDTH=500000,RESOLUTION=${dim360.w}x${dim360.h},CODECS="avc1.4d401f,mp4a.40.2"`);
    masterLines.push('360p/playlist.m3u8');
    await fs.promises.writeFile(path.join(hlsDir, 'master.m3u8'), `${masterLines.join('\n')}\n`, 'utf8');

    // Remove intermediate temp chunks before sizing `hlsDir`
    await fs.promises.rm(chunksDir, { recursive: true, force: true }).catch(() => {});

    const { totalBytes, segmentCount } = await folderStats(hlsDir);
    return {
        kind: 'hls',
        hlsDir,
        masterFilename: 'master.m3u8',
        thumbPath: hasThumb ? thumbPath : null,
        totalBytes,
        rawBytes: params.rawBytes,
        durationMs: Math.round((probe.durationSec || 0) * 1000),
        width: include1080 ? dim1080.w : dim360.w,
        height: include1080 ? dim1080.h : dim360.h,
        fps: targetFps,
        variants,
        segmentCount,
        processingMs: Date.now() - startedAt,
        contentType: 'application/vnd.apple.mpegurl',
        compressed: true,
    };
}

export async function processMediaForLibrary(params: {
    inputPath: string;
    workDir: string;
    type: string;
    filename: string;
    concurrency?: number;
}): Promise<ProcessedMediaResult> {
    const startedAt = Date.now();
    await fs.promises.mkdir(params.workDir, { recursive: true });
    const ext = path.extname(params.filename).toLowerCase();
    const rawStat = await fs.promises.stat(params.inputPath);
    if (rawStat.size > MAX_LIBRARY_FILE_BYTES) {
        throw new MediaLimitError('MEDIA_TOO_LARGE', `File exceeds the 300 MB maximum limit.`);
    }

    if (params.type === 'video') {
        return processVideoToDualTierHls({
            inputPath: params.inputPath,
            workDir: params.workDir,
            rawBytes: rawStat.size,
            concurrency: params.concurrency,
        });
    }

    if (params.type === 'audio') {
        const probe = await probeMediaFile(params.inputPath);
        if (probe.durationSec > MAX_LIBRARY_MEDIA_DURATION_TOLERANCE_SEC) {
            throw new MediaLimitError(
                'MEDIA_TOO_LONG',
                `Audio is ${Math.round(probe.durationSec)}s long — maximum supported duration is 10 minutes (600 seconds).`
            );
        }
        const bitrate = probe.audioChannels === 1 ? '64k' : '96k';
        const outPath = path.join(params.workDir, 'compressed.m4a');
        const res = await runMediaCmd('ffmpeg', [
            '-y',
            '-i',
            params.inputPath,
            '-vn',
            '-c:a',
            'aac',
            '-b:a',
            bitrate,
            '-movflags',
            '+faststart',
            outPath,
        ]);
        if (res.code === 0 && fs.existsSync(outPath)) {
            const outStat = await fs.promises.stat(outPath);
            if (outStat.size > 0 && outStat.size < rawStat.size) {
                return {
                    kind: 'single',
                    finalPath: outPath,
                    finalExt: '.m4a',
                    contentType: 'audio/mp4',
                    rawBytes: rawStat.size,
                    finalBytes: outStat.size,
                    durationMs: Math.round((probe.durationSec || 0) * 1000),
                    processingMs: Date.now() - startedAt,
                    compressed: true,
                };
            }
        }
        return {
            kind: 'single',
            finalPath: params.inputPath,
            finalExt: ext || '.m4a',
            contentType: ext === '.mp3' ? 'audio/mpeg' : ext === '.wav' ? 'audio/wav' : 'audio/mp4',
            rawBytes: rawStat.size,
            finalBytes: rawStat.size,
            durationMs: Math.round((probe.durationSec || 0) * 1000),
            processingMs: Date.now() - startedAt,
            compressed: false,
        };
    }

    if (params.type === 'image' && ext !== '.svg' && ext !== '.gif' && rawStat.size > 80 * 1024) {
        const outPath = path.join(params.workDir, 'compressed.webp');
        const res = await runMediaCmd('ffmpeg', [
            '-y',
            '-i',
            params.inputPath,
            '-vf',
            "scale='min(2048,iw)':'min(2048,ih)':force_original_aspect_ratio=decrease",
            '-c:v',
            'libwebp',
            '-quality',
            '82',
            '-compression_level',
            '6',
            outPath,
        ]);
        if (res.code === 0 && fs.existsSync(outPath)) {
            const outStat = await fs.promises.stat(outPath);
            if (outStat.size > 0 && outStat.size < rawStat.size * 0.98) {
                return {
                    kind: 'single',
                    finalPath: outPath,
                    finalExt: '.webp',
                    contentType: 'image/webp',
                    rawBytes: rawStat.size,
                    finalBytes: outStat.size,
                    durationMs: 0,
                    processingMs: Date.now() - startedAt,
                    compressed: true,
                };
            }
        }
    }

    if (params.type === 'document' && ext === '.pdf' && rawStat.size > 150 * 1024) {
        const outPath = path.join(params.workDir, 'compressed.pdf');
        const res = await runMediaCmd('gs', [
            '-sDEVICE=pdfwrite',
            '-dCompatibilityLevel=1.4',
            '-dPDFSETTINGS=/ebook',
            '-dNOPAUSE',
            '-dQUIET',
            '-dBATCH',
            `-sOutputFile=${outPath}`,
            params.inputPath,
        ]);
        if (res.code === 0 && fs.existsSync(outPath)) {
            const outStat = await fs.promises.stat(outPath);
            if (outStat.size > 0 && outStat.size < rawStat.size * 0.96) {
                return {
                    kind: 'single',
                    finalPath: outPath,
                    finalExt: '.pdf',
                    contentType: 'application/pdf',
                    rawBytes: rawStat.size,
                    finalBytes: outStat.size,
                    durationMs: 0,
                    processingMs: Date.now() - startedAt,
                    compressed: true,
                };
            }
        }
    }

    const mimeByExt: Record<string, string> = {
        '.png': 'image/png',
        '.jpg': 'image/jpeg',
        '.jpeg': 'image/jpeg',
        '.webp': 'image/webp',
        '.svg': 'image/svg+xml',
        '.gif': 'image/gif',
        '.mp3': 'audio/mpeg',
        '.m4a': 'audio/mp4',
        '.wav': 'audio/wav',
        '.pdf': 'application/pdf',
    };
    return {
        kind: 'single',
        finalPath: params.inputPath,
        finalExt: ext || '.bin',
        contentType: mimeByExt[ext] || 'application/octet-stream',
        rawBytes: rawStat.size,
        finalBytes: rawStat.size,
        durationMs: 0,
        processingMs: Date.now() - startedAt,
        compressed: false,
    };
}

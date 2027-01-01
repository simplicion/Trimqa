import { execFile } from 'child_process';
import crypto from 'crypto';
import fs from 'fs';
import os from 'os';
import path from 'path';
import { prisma } from '@workspace/db';
import { StudioLibraryService } from '@workspace/social-media';
import { resolveCaptionTemplate, CAPTION_TEMPLATES } from '@workspace/video-contracts';
import {
    downloadR2ObjectToFile,
    getR2PublicUrl,
    headR2Object,
    materializeHlsToMp4,
    streamFileToR2,
} from '../../../services/storage/r2-storage';
import { redis } from '../../../config/redis';
import {
    AUTO_LANGUAGE,
    buildTranscriptionPrompt,
    enhanceAudioBuffer,
    formatTranscriptionWords,
    normalizeRequestLanguage,
    normalizeScriptMode,
    transcribeAudioBuffer,
    type WordTimestamp,
} from '../media-editor/media-transcription';
import { ensureDefaultStarterAgents, enqueueRenderJobId, toPublicJob } from '../video-agent/video-agent.service';
import {
    ATTACHMENT_LIMITS,
    MAX_TOTAL_ATTACHMENTS,
    MAX_TOTAL_ATTACHMENT_BYTES,
    classifyAndValidateUpload,
} from '../video-agent/video-agent-guard';
import { assertSafePublicUrl } from '@workspace/video-engine-runtime';

export class CaptionEditorError extends Error {
    statusCode: number;
    code: string;
    details?: Record<string, unknown>;
    constructor(statusCode: number, code: string, message: string, details?: Record<string, unknown>) {
        super(message);
        this.name = 'CaptionEditorError';
        this.statusCode = statusCode;
        this.code = code;
        this.details = details;
    }
}

export const ALLOWED_AUDIO_EQ_PRESETS = ['flat', 'voice_clarity', 'bass_boost', 'warm_podcast', 'bright_crisp'] as const;
export const ALLOWED_COLOR_PRESETS = ['none', 'clean_creator', 'warm_film', 'crisp_tech', 'moody_noir', 'punchy_pop'] as const;
export const ALLOWED_CLIP_TRANSITIONS = [
    'none',
    'dissolve',
    'fadeToBlack',
    'fadeToWhite',
    'slide',
    'push',
    'wipe',
    'zoomIn',
    'whipPan',
    'iris',
    'diagonalWipe',
    'clockWipe',
] as const;

export const ALLOWED_17_COLOR_SLIDERS = [
    'brightness',
    'contrast',
    'exposure',
    'highlights',
    'shadows',
    'whites',
    'blacks',
    'saturation',
    'vibrance',
    'temperature',
    'tint',
    'clarity',
    'sharpness',
    'vignette',
    'fade',
    'noiseReduction',
    'preset',
] as const;

const FFMPEG_BIN = (process.env.FFMPEG_PATH || 'ffmpeg').trim();
const FFPROBE_BIN = (process.env.FFPROBE_PATH || 'ffprobe').trim();

function runBin(bin: string, args: string[], timeoutMs = 120_000): Promise<{ code: number; stdout: string; stderr: string }> {
    return new Promise((resolve) => {
        execFile(bin, args, { timeout: timeoutMs, maxBuffer: 12 * 1024 * 1024 }, (err, stdout, stderr) => {
            const code = err && typeof (err as any).code === 'number' ? Number((err as any).code) : err ? 1 : 0;
            resolve({ code, stdout: String(stdout || ''), stderr: String(stderr || '') });
        });
    });
}

export function isOwnedCaptionMediaKey(userId: string, rawKeyOrUrl: string): string {
    let key = String(rawKeyOrUrl || '').trim();
    if (!key) {
        throw new CaptionEditorError(400, 'MEDIA_KEY_REQUIRED', 'Media R2 key is required.');
    }
    if (/^https?:\/\//i.test(key)) {
        try {
            const parsed = new URL(key);
            key = parsed.pathname.replace(/^\/+/, '');
        } catch {
            throw new CaptionEditorError(400, 'INVALID_MEDIA_URL', 'Invalid media URL.');
        }
    }
    if (key.includes('..') || key.startsWith('/')) {
        throw new CaptionEditorError(403, 'FORBIDDEN_MEDIA_KEY', 'Invalid media key path.');
    }
    const ownedPrefix =
        key.startsWith(`video-agent-uploads/${userId}/`) ||
        key.startsWith(`library-media/${userId}/`) ||
        key.startsWith(`library-raw/${userId}/`);
    if (!ownedPrefix) {
        throw new CaptionEditorError(403, 'FORBIDDEN_MEDIA_KEY', 'You can only edit media uploaded by your account.');
    }
    return key;
}

export async function resolveOwnedR2Key(userId: string, rawKeyOrUrl: string): Promise<string> {
    const key = isOwnedCaptionMediaKey(userId, rawKeyOrUrl);
    if (key.startsWith(`library-raw/${userId}/`) || key.startsWith(`library-media/${userId}/`)) {
        await StudioLibraryService.assertLibraryAssetsReady(userId, [key]);
        const match = key.match(/^library-(?:raw|media)\/([^/]+)\/([^/]+)\//);
        if (match && typeof (prisma as any).studioMediaAsset?.findFirst === 'function') {
            const row = await (prisma as any).studioMediaAsset
                .findFirst({
                    where: { id: match[2], userId },
                    select: { r2Key: true, hlsMasterKey: true },
                })
                .catch(() => null);
            if (row?.hlsMasterKey || row?.r2Key) {
                return String(row.hlsMasterKey || row.r2Key);
            }
        }
    }
    return key;
}

async function materializeOwnedMedia(userId: string, key: string, destPath: string): Promise<void> {
    if (key.endsWith('.m3u8')) {
        await materializeHlsToMp4(key, destPath, ['1080p', '360p']);
        return;
    }
    await downloadR2ObjectToFile(key, destPath);
}

export async function probeMediaFile(filePath: string): Promise<{
    durationMs: number;
    width: number;
    height: number;
    hasAudio: boolean;
}> {
    const res = await runBin(
        FFPROBE_BIN,
        ['-v', 'quiet', '-print_format', 'json', '-show_format', '-show_streams', filePath],
        30_000
    );
    if (res.code !== 0 || !res.stdout.trim()) {
        return { durationMs: 0, width: 1080, height: 1920, hasAudio: true };
    }
    try {
        const parsed = JSON.parse(res.stdout);
        const streams = Array.isArray(parsed.streams) ? parsed.streams : [];
        const v = streams.find((s: any) => s.codec_type === 'video') || {};
        const hasAudio = streams.some((s: any) => s.codec_type === 'audio');
        const durSec = Number(parsed?.format?.duration || v.duration || 0);
        return {
            durationMs: Number.isFinite(durSec) && durSec > 0 ? Math.round(durSec * 1000) : 0,
            width: Number(v.width || 1080) || 1080,
            height: Number(v.height || 1920) || 1920,
            hasAudio,
        };
    } catch {
        return { durationMs: 0, width: 1080, height: 1920, hasAudio: true };
    }
}

export function parseSilenceDetectLog(stderr: string, durationMs: number): Array<{ startMs: number; endMs: number; durationMs: number }> {
    const silences: Array<{ startMs: number; endMs: number; durationMs: number }> = [];
    let currentStartMs: number | null = null;
    for (const line of String(stderr || '').split(/\r?\n/)) {
        const startMatch = line.match(/silence_start:\s*([0-9]+(?:\.[0-9]+)?)/);
        if (startMatch) {
            currentStartMs = Math.max(0, Math.round(Number(startMatch[1]) * 1000));
            continue;
        }
        const endMatch = line.match(/silence_end:\s*([0-9]+(?:\.[0-9]+)?)/);
        if (endMatch) {
            const endMs = Math.max(0, Math.round(Number(endMatch[1]) * 1000));
            const sMs = currentStartMs ?? Math.max(0, endMs - 450);
            if (endMs > sMs) {
                silences.push({ startMs: sMs, endMs, durationMs: endMs - sMs });
            }
            currentStartMs = null;
        }
    }
    if (currentStartMs !== null && durationMs > currentStartMs) {
        silences.push({ startMs: currentStartMs, endMs: durationMs, durationMs: durationMs - currentStartMs });
    }
    return silences;
}

export interface CaptionSegment {
    id: string;
    startMs: number;
    endMs: number;
    text: string;
    words: Array<{ word: string; startMs: number; endMs: number; speaker?: string }>;
}

export function groupWordsIntoCaptionSegments(words: WordTimestamp[], maxWordsPerSegment = 4): CaptionSegment[] {
    const segments: CaptionSegment[] = [];
    if (!Array.isArray(words) || words.length === 0) return segments;
    const cappedMaxWords = Math.min(4, Math.max(1, Math.round(maxWordsPerSegment || 4)));
    let buf: WordTimestamp[] = [];
    const flush = () => {
        if (buf.length === 0) return;
        const first = buf[0];
        const last = buf[buf.length - 1];
        segments.push({
            id: `seg_${segments.length}`,
            startMs: first.startMs,
            endMs: Math.max(first.startMs + 140, last.endMs),
            text: buf.map((w) => w.text).join(' ').trim(),
            words: buf.map((w) => ({
                word: w.text,
                startMs: w.startMs,
                endMs: Math.max(w.startMs + 140, w.endMs),
                ...(w.speaker ? { speaker: w.speaker } : {}),
            })),
        });
        buf = [];
    };

    for (let i = 0; i < words.length; i++) {
        const w = words[i];
        const prev = buf.length > 0 ? buf[buf.length - 1] : null;
        const gapMs = prev ? w.startMs - prev.endMs : 0;
        const speakerChanged = Boolean(prev?.speaker && w.speaker && prev.speaker !== w.speaker);
        const projectedChars = buf.reduce((acc, x) => acc + x.text.length + 1, 0) + w.text.length;
        if (buf.length >= cappedMaxWords || projectedChars > 28 || gapMs > 650 || speakerChanged) {
            flush();
        }
        buf.push(w);
        if (/[.!?।]$/.test(w.text) && buf.length >= 2) {
            flush();
        }
    }
    flush();
    return segments;
}

const CAPTION_STT_CACHE_TTL_SEC = 24 * 60 * 60;

/**
 * Computes acoustic non-silent speech islands (complement of silence intervals >= 80ms)
 * and aligns STT word timestamps so leading pauses / Gemini offset drift never leave
 * speakers talking before their captions appear.
 */
export function alignWordsToSpeechIslands<
    T extends { startMs: number; endMs: number }
>(
    words: T[],
    silences: Array<{ startMs: number; endMs: number }>,
    durationMs: number,
    provider?: string
): T[] {
    if (!Array.isArray(words) || words.length === 0) return words;
    if (!Array.isArray(silences) || silences.length === 0) return words;

    const totalMs = Math.max(
        durationMs > 0 ? Math.round(durationMs) : 0,
        words[words.length - 1].endMs,
        ...silences.map((s) => Number(s.endMs) || 0)
    );
    if (totalMs <= 0) return words;

    const sortedSilences = silences
        .map((s) => ({
            startMs: Math.max(0, Math.round(Number(s.startMs) || 0)),
            endMs: Math.min(totalMs, Math.round(Number(s.endMs) || 0)),
        }))
        .filter((s) => s.endMs > s.startMs)
        .sort((a, b) => a.startMs - b.startMs);

    if (sortedSilences.length === 0) return words;

    const islands: Array<{ startMs: number; endMs: number }> = [];
    let cursor = 0;
    for (const s of sortedSilences) {
        if (s.startMs - cursor >= 80) {
            islands.push({ startMs: cursor, endMs: s.startMs });
        }
        cursor = Math.max(cursor, s.endMs);
    }
    if (totalMs - cursor >= 80) {
        islands.push({ startMs: cursor, endMs: totalMs });
    }
    if (islands.length === 0) return words;

    const firstSpeechStart = islands[0].startMs;
    const firstWordStart = words[0].startMs;
    const globalDelta = firstWordStart - firstSpeechStart;
    const isGemini = provider === 'gemini';

    // Only adjust if model-estimated (Gemini) or first word disagrees with acoustic speech onset by >140ms
    if (!isGemini && Math.abs(globalDelta) <= 140) {
        return words;
    }

    // Group words into utterances separated by >= 360ms pause so each spoken phrase snaps to its speech island
    const groups: T[][] = [];
    let currentGroup: T[] = [];
    for (let i = 0; i < words.length; i++) {
        const w = words[i];
        const prev = currentGroup.length > 0 ? currentGroup[currentGroup.length - 1] : null;
        if (prev && w.startMs - prev.endMs >= 360) {
            groups.push(currentGroup);
            currentGroup = [];
        }
        currentGroup.push(w);
    }
    if (currentGroup.length > 0) groups.push(currentGroup);

    const out: T[] = [];
    let prevEndMs = 0;
    let islandCursor = 0;

    for (let gi = 0; gi < groups.length; gi++) {
        const grp = groups[gi];
        const grpStart = grp[0].startMs;
        let shiftMs = 0;

        if (groups.length === islands.length) {
            const targetIsland = islands[gi];
            const delta = grpStart - targetIsland.startMs;
            if (isGemini || Math.abs(delta) > 140) {
                shiftMs = -delta;
            }
        } else {
            // Find closest acoustic speech island around this utterance (within ±1200ms)
            let bestIdx = -1;
            let bestDist = 1200;
            for (let ii = islandCursor; ii < islands.length; ii++) {
                const dist = Math.abs(grpStart - islands[ii].startMs);
                if (dist < bestDist) {
                    bestDist = dist;
                    bestIdx = ii;
                }
            }
            if (bestIdx >= 0) {
                const delta = grpStart - islands[bestIdx].startMs;
                if (Math.abs(delta) > 110 || (isGemini && Math.abs(delta) > 40)) {
                    shiftMs = -delta;
                }
                islandCursor = bestIdx + 1;
            } else if (gi === 0 && (Math.abs(globalDelta) > 140 || (isGemini && Math.abs(globalDelta) > 50))) {
                shiftMs = -globalDelta;
            }
        }

        for (const w of grp) {
            const dur = Math.max(80, w.endMs - w.startMs);
            const rawStart = Math.max(prevEndMs, Math.min(totalMs - 80, Math.round(w.startMs + shiftMs)));
            const rawEnd = Math.min(totalMs, Math.max(rawStart + 80, rawStart + dur));
            prevEndMs = rawEnd;
            out.push({
                ...w,
                startMs: rawStart,
                endMs: rawEnd,
            });
        }
    }

    return out;
}

/**
 * Audio-only STT + 24h Redis SHA-256 cache for Caption Editor:
 * receives only the 1-3 MB extracted M4A/WAV audio buffer from the phone (zero video upload!).
 */
export async function prepareCaptionEditorAudioBuffer(params: {
    audioBuffer: Buffer;
    filename: string;
    mimeType: string;
    durationMs?: number;
    language?: string;
    scriptMode?: string;
    cleanVoiceNoise?: boolean;
    punctuation?: boolean;
    titleCase?: boolean;
    showCurseWords?: boolean;
    maxWordsPerSegment?: number;
    silences?: Array<{ startMs: number; endMs: number }>;
}) {
    if (!params.audioBuffer || params.audioBuffer.length < 32) {
        throw new CaptionEditorError(400, 'AUDIO_REQUIRED', 'Uploaded audio file is empty.');
    }
    if (params.durationMs != null && Number.isFinite(params.durationMs) && params.durationMs > 605_000) {
        throw new CaptionEditorError(
            400,
            'MEDIA_TOO_LONG',
            'Shorts Caption Editor supports clips up to 10 minutes (600 seconds).'
        );
    }
    const lang = normalizeRequestLanguage(params.language ?? AUTO_LANGUAGE);
    const scriptMode = normalizeScriptMode(params.scriptMode);
    const cleanVoiceNoise = params.cleanVoiceNoise !== false;
    const punctuation = params.punctuation !== false;
    const titleCase = params.titleCase === true;
    const showCurseWords = params.showCurseWords !== false;
    const maxWords = Math.min(4, Math.max(1, Number(params.maxWordsPerSegment || 4)));

    const audioSha = crypto.createHash('sha256').update(params.audioBuffer).digest('hex');
    const cacheKey = `trimqa:cap:stt:v2:${audioSha}:${lang}:${scriptMode}:${cleanVoiceNoise ? 1 : 0}:${punctuation ? 1 : 0}:${titleCase ? 1 : 0}:${showCurseWords ? 1 : 0}:${maxWords}`;

    if (redis && redis.status === 'ready') {
        try {
            const cachedRaw = await redis.get(cacheKey);
            if (cachedRaw) {
                const parsed = JSON.parse(cachedRaw);
                if (parsed && Array.isArray(parsed.segments)) {
                    return { ...parsed, cacheHit: true };
                }
            }
        } catch {}
    }

    const enhRes = cleanVoiceNoise
        ? await enhanceAudioBuffer(params.audioBuffer, params.filename || 'audio.m4a', params.mimeType || 'audio/mp4').catch(() => ({
              buffer: params.audioBuffer,
              filename: params.filename || 'audio.m4a',
              mimeType: params.mimeType || 'audio/mp4',
              enhanced: false,
          }))
        : {
              buffer: params.audioBuffer,
              filename: params.filename || 'audio.m4a',
              mimeType: params.mimeType || 'audio/mp4',
              enhanced: false,
          };

    const prompt = buildTranscriptionPrompt(undefined, scriptMode);
    const stt = await transcribeAudioBuffer(
        enhRes.buffer,
        enhRes.filename,
        enhRes.mimeType,
        lang,
        fetch,
        undefined,
        prompt
    );
    const alignedWords = alignWordsToSpeechIslands(
        stt.words || [],
        params.silences || [],
        Math.max(0, Math.round(Number(params.durationMs || 0))),
        stt.provider
    );
    const formattedWords = formatTranscriptionWords(alignedWords, {
        punctuation,
        titleCase,
        showCurseWords,
    });
    const segments = groupWordsIntoCaptionSegments(formattedWords, maxWords);
    const payload = {
        durationMs: Math.max(0, Math.round(Number(params.durationMs || 0))),
        hasAudio: true,
        language: stt.language || lang,
        words: formattedWords.map((w) => ({
            word: w.text,
            startMs: w.startMs,
            endMs: Math.max(w.startMs + 140, w.endMs),
            ...(w.speaker ? { speaker: w.speaker } : {}),
        })),
        segments,
        cacheHit: false,
    };

    if (redis && redis.status === 'ready') {
        await redis.set(cacheKey, JSON.stringify(payload), 'EX', CAPTION_STT_CACHE_TTL_SEC).catch(() => {});
    }
    return payload;
}

export async function prepareCaptionEditorClip(params: {
    userId: string;
    r2Key: string;
    language?: string;
    scriptMode?: string;
    cleanVoiceNoise?: boolean;
    punctuation?: boolean;
    titleCase?: boolean;
    showCurseWords?: boolean;
    maxWordsPerSegment?: number;
}) {
    const resolvedKey = await resolveOwnedR2Key(params.userId, params.r2Key);
    const tmpDir = await fs.promises.mkdtemp(path.join(os.tmpdir(), 'trimqa-capedit-prep-'));
    try {
        const inputPath = path.join(tmpDir, 'input.mp4');
        await materializeOwnedMedia(params.userId, resolvedKey, inputPath);
        const probe = await probeMediaFile(inputPath);
        if (probe.durationMs > 605_000) {
            throw new CaptionEditorError(
                400,
                'MEDIA_TOO_LONG',
                'Shorts Caption Editor supports clips up to 10 minutes (600 seconds).'
            );
        }
        if (!probe.hasAudio) {
            return {
                durationMs: probe.durationMs,
                width: probe.width,
                height: probe.height,
                hasAudio: false,
                language: normalizeRequestLanguage(params.language),
                silences: [],
                words: [],
                segments: [],
            };
        }

        const audioWav = path.join(tmpDir, 'audio16k.wav');
        const [silenceRes, extractRes] = await Promise.all([
            runBin(
                FFMPEG_BIN,
                ['-hide_banner', '-i', inputPath, '-af', 'silencedetect=noise=-32dB:d=0.45', '-f', 'null', '-'],
                120_000
            ),
            runBin(
                FFMPEG_BIN,
                ['-y', '-i', inputPath, '-vn', '-ac', '1', '-ar', '16000', '-c:a', 'pcm_s16le', audioWav],
                120_000
            ),
        ]);

        const silences = parseSilenceDetectLog(silenceRes.stderr, probe.durationMs);
        if (extractRes.code !== 0 || !fs.existsSync(audioWav)) {
            return {
                durationMs: probe.durationMs,
                width: probe.width,
                height: probe.height,
                hasAudio: true,
                language: normalizeRequestLanguage(params.language),
                silences,
                words: [],
                segments: [],
            };
        }

        const rawBuf = await fs.promises.readFile(audioWav);
        const enhRes =
            params.cleanVoiceNoise === false
                ? { buffer: rawBuf, filename: 'audio.wav', mimeType: 'audio/wav', enhanced: false }
                : await enhanceAudioBuffer(rawBuf, 'audio.wav', 'audio/wav').catch(() => ({
                      buffer: rawBuf,
                      filename: 'audio.wav',
                      mimeType: 'audio/wav',
                      enhanced: false,
                  }));
        const lang = normalizeRequestLanguage(params.language ?? AUTO_LANGUAGE);
        const scriptMode = normalizeScriptMode(params.scriptMode);
        const prompt = buildTranscriptionPrompt(undefined, scriptMode);

        const stt = await transcribeAudioBuffer(
            enhRes.buffer,
            enhRes.filename,
            enhRes.mimeType,
            lang,
            fetch,
            undefined,
            prompt
        );
        const alignedWords = alignWordsToSpeechIslands(
            stt.words || [],
            silences,
            probe.durationMs,
            stt.provider
        );
        const formattedWords = formatTranscriptionWords(alignedWords, {
            punctuation: params.punctuation !== false,
            titleCase: params.titleCase === true,
            showCurseWords: params.showCurseWords !== false,
        });
        const maxWords = Math.min(8, Math.max(1, Number(params.maxWordsPerSegment || 4)));
        const segments = groupWordsIntoCaptionSegments(formattedWords, maxWords);

        return {
            durationMs: probe.durationMs,
            width: probe.width,
            height: probe.height,
            hasAudio: true,
            language: stt.language || lang,
            silences,
            words: formattedWords.map((w) => ({
                word: w.text,
                startMs: w.startMs,
                endMs: w.endMs,
                ...(w.speaker ? { speaker: w.speaker } : {}),
            })),
            segments,
        };
    } finally {
        await fs.promises.rm(tmpDir, { recursive: true, force: true }).catch(() => {});
    }
}

export async function extractAudioFromOwnedClip(params: {
    userId: string;
    r2Key: string;
    format: 'mp3' | 'wav' | 'm4a';
    masterAudio?: boolean;
}) {
    const resolvedKey = await resolveOwnedR2Key(params.userId, params.r2Key);
    const fmt = params.format;
    const tmpDir = await fs.promises.mkdtemp(path.join(os.tmpdir(), 'trimqa-extract-aud-'));
    try {
        const inputPath = path.join(tmpDir, 'input.mp4');
        await materializeOwnedMedia(params.userId, resolvedKey, inputPath);
        const probe = await probeMediaFile(inputPath);
        if (probe.durationMs > 605_000) {
            throw new CaptionEditorError(
                400,
                'MEDIA_TOO_LONG',
                'Shorts Caption Editor supports clips up to 10 minutes (600 seconds).'
            );
        }
        if (!probe.hasAudio) {
            throw new CaptionEditorError(400, 'NO_AUDIO_STREAM', 'Selected clip does not have an audio track to extract.');
        }

        const outPath = path.join(tmpDir, `extracted.${fmt}`);
        const args = ['-y', '-i', inputPath, '-vn'];
        if (params.masterAudio !== false) {
            args.push('-af', 'loudnorm=I=-14:TP=-1.5:LRA=11');
        }
        if (fmt === 'mp3') {
            args.push('-c:a', 'libmp3lame', '-ar', '44100', '-ac', '2', '-b:a', '192k');
        } else if (fmt === 'wav') {
            args.push('-c:a', 'pcm_s16le', '-ar', '48000', '-ac', '2');
        } else {
            args.push('-c:a', 'aac', '-ar', '48000', '-ac', '2', '-b:a', '192k');
        }
        args.push(outPath);

        const res = await runBin(FFMPEG_BIN, args, 180_000);
        if (res.code !== 0 || !fs.existsSync(outPath)) {
            throw new CaptionEditorError(500, 'AUDIO_EXTRACT_FAILED', 'Could not extract audio from this video.');
        }

        const stat = await fs.promises.stat(outPath);
        const outKey = `video-agent-uploads/${params.userId}/extracted-${crypto.randomUUID()}.${fmt}`;
        const mime = fmt === 'mp3' ? 'audio/mpeg' : fmt === 'wav' ? 'audio/wav' : 'audio/mp4';
        const url = await streamFileToR2(outPath, outKey, mime);

        return {
            key: outKey,
            url,
            format: fmt,
            mimeType: mime,
            sizeBytes: stat.size,
            durationMs: probe.durationMs,
        };
    } finally {
        await fs.promises.rm(tmpDir, { recursive: true, force: true }).catch(() => {});
    }
}

export interface ValidatedCaptionEditorPayload {
    prompt: string;
    captionEditorSpec: Record<string, any>;
    sourceAssets: Array<{
        key: string;
        url: string;
        category: 'video' | 'image' | 'audio';
        filename: string;
        mimeType: string;
        sizeBytes: number;
    }>;
    durationSec: number;
}

function clampNum(val: unknown, min: number, max: number, fallback: number): number {
    const n = Number(val);
    if (!Number.isFinite(n)) return fallback;
    return Math.min(max, Math.max(min, n));
}

export function sanitizeColorGrade(raw: any): Record<string, any> {
    if (!raw || typeof raw !== 'object') return {};
    const out: Record<string, any> = {};
    for (const key of ALLOWED_17_COLOR_SLIDERS) {
        if (key === 'preset') {
            const p = String(raw.preset || 'none').trim();
            if ((ALLOWED_COLOR_PRESETS as readonly string[]).includes(p)) {
                out.preset = p;
            }
            continue;
        }
        if (raw[key] !== undefined && raw[key] !== null) {
            out[key] = clampNum(raw[key], -1.0, 2.0, 0);
        }
    }
    // Intentionally drops unsupported legacy keys (`hsl`, `curves`, `lensEffects`, etc.)
    return out;
}

export async function validateCaptionEditorRenderBody(userId: string, body: any): Promise<ValidatedCaptionEditorPayload> {
    if (!body || typeof body !== 'object') {
        throw new CaptionEditorError(400, 'INVALID_PAYLOAD', 'Caption editor render body is required.');
    }

    const rawClips = Array.isArray(body.clips) ? body.clips : [];
    if (rawClips.length === 0 || rawClips.length > 12) {
        throw new CaptionEditorError(400, 'CLIPS_REQUIRED', 'Attach between 1 and 12 video clips to render.');
    }

    const sourceAssets: ValidatedCaptionEditorPayload['sourceAssets'] = [];
    const countsByCat: Record<'video' | 'image' | 'audio', number> = { video: 0, image: 0, audio: 0 };
    let totalAssetBytes = 0;

    const registerAsset = (
        rawKey: string,
        category: 'video' | 'image' | 'audio',
        filename: string,
        mimeType: string,
        sizeBytes = 0
    ): number => {
        const ownedKey = isOwnedCaptionMediaKey(userId, rawKey);
        const existingIdx = sourceAssets.findIndex((a) => a.key === ownedKey);
        if (existingIdx >= 0) return existingIdx;
        if (sourceAssets.length >= MAX_TOTAL_ATTACHMENTS) {
            throw new CaptionEditorError(400, 'TOO_MANY_ASSETS', `Maximum ${MAX_TOTAL_ATTACHMENTS} assets allowed per render.`);
        }
        const safeBytes = Number.isFinite(Number(sizeBytes)) && Number(sizeBytes) > 0 ? Math.round(Number(sizeBytes)) : 1024;
        if (countsByCat[category] >= ATTACHMENT_LIMITS[category].maxFiles) {
            throw new CaptionEditorError(
                400,
                'TOO_MANY_ASSETS',
                `At most ${ATTACHMENT_LIMITS[category].maxFiles} ${category} assets allowed per render.`
            );
        }
        if (totalAssetBytes + safeBytes > MAX_TOTAL_ATTACHMENT_BYTES) {
            throw new CaptionEditorError(413, 'BATCH_TOO_LARGE', 'Total attached media exceeds 1 GB limit.');
        }
        classifyAndValidateUpload({ filename, mimeType, sizeBytes: safeBytes, key: ownedKey });
        const idx = sourceAssets.length;
        countsByCat[category] += 1;
        totalAssetBytes += safeBytes;
        sourceAssets.push({
            key: ownedKey,
            url: getR2PublicUrl(ownedKey),
            category,
            filename,
            mimeType,
            sizeBytes: safeBytes,
        });
        return idx;
    };

    let estimatedDurationMs = 0;
    const clips = rawClips.map((c: any, idx: number) => {
        const key = String(c?.key || c?.r2Key || c?.url || '').trim();
        const filename = String(c?.filename || `clip_${idx + 1}.mp4`);
        const mimeType = String(c?.mimeType || 'video/mp4');
        const assetIndex = registerAsset(key, 'video', filename, mimeType, Number(c?.sizeBytes || 0));
        const trimStartMs = Math.max(0, Math.round(Number(c?.trimStartMs || 0)));
        const rawTrimEndMs = c?.trimEndMs != null ? Math.round(Number(c.trimEndMs)) : null;
        const speed = clampNum(c?.speed, 0.25, 4.0, 1.0);
        const clipLenMs = rawTrimEndMs != null && rawTrimEndMs > trimStartMs ? Math.round((rawTrimEndMs - trimStartMs) / speed) : 15_000;
        estimatedDurationMs += clipLenMs;

        const trRaw = String(c?.transition || 'none').trim();
        const transition = (ALLOWED_CLIP_TRANSITIONS as readonly string[]).includes(trRaw) ? trRaw : 'none';
        const rawCropMode = String(c?.cropMode || 'fit').trim().toLowerCase();
        const cropMode = ['fill', 'fit', 'focus'].includes(rawCropMode) ? rawCropMode : 'fit';

        return {
            assetIndex,
            trimStartMs,
            ...(rawTrimEndMs != null && rawTrimEndMs > trimStartMs ? { trimEndMs: rawTrimEndMs } : {}),
            slipMs: Math.round(clampNum(c?.slipMs, -600_000, 600_000, 0)),
            speed,
            flipH: Boolean(c?.flipH),
            cropMode,
            volumeDb: clampNum(c?.volumeDb, -60, 12, 0),
            transition,
        };
    });

    const requestedTemplateId = String(body.captionTemplateId || 'FOUNDER_PUNCH').trim();
    const resolvedTpl = resolveCaptionTemplate(requestedTemplateId) || CAPTION_TEMPLATES[0];

    const exportMode = ['video', 'green_screen', 'blue_screen'].includes(String(body.exportMode || ''))
        ? String(body.exportMode)
        : 'video';
    const upscaleQuality = String(body.upscaleQuality || 'hd_1080').trim() === 'uhd_2k' ? 'uhd_2k' : 'hd_1080';
    const eqPreset = (ALLOWED_AUDIO_EQ_PRESETS as readonly string[]).includes(String(body.audioEqPreset || ''))
        ? String(body.audioEqPreset)
        : 'voice_clarity';
    const extractAudioFormat = ['mp3', 'wav', 'm4a'].includes(String(body.extractAudioFormat || ''))
        ? String(body.extractAudioFormat)
        : null;

    let bgmAssetIndex: number | null = null;
    let bgmUrl: string | null = null;
    if (body.bgm && typeof body.bgm === 'object') {
        const rawBgmKey = typeof body.bgm.key === 'string' ? body.bgm.key.trim() : '';
        const rawBgmUrl = typeof body.bgm.url === 'string' ? body.bgm.url.trim() : '';
        if (rawBgmKey) {
            bgmAssetIndex = registerAsset(
                rawBgmKey,
                'audio',
                String(body.bgm.filename || 'bgm.mp3'),
                String(body.bgm.mimeType || 'audio/mpeg'),
                Number(body.bgm.sizeBytes || 0)
            );
        } else if (rawBgmUrl) {
            try {
                const safeBgmUrl = await assertSafePublicUrl(rawBgmUrl);
                bgmUrl = safeBgmUrl.toString();
            } catch {
                throw new CaptionEditorError(400, 'INVALID_BGM_URL', 'Background music URL must be a safe public HTTPS audio link.');
            }
        }
    }

    const sfxList: Array<{ url?: string; atMs: number; title: string; volumeDb: number }> = [];
    if (Array.isArray(body.sfx)) {
        for (let i = 0; i < Math.min(12, body.sfx.length); i++) {
            const item = body.sfx[i];
            if (!item || typeof item !== 'object') continue;
            const rawUrl = typeof item.url === 'string' ? item.url.trim() : '';
            if (!rawUrl) continue;
            try {
                const safeSfx = await assertSafePublicUrl(rawUrl);
                sfxList.push({
                    url: safeSfx.toString(),
                    atMs: Math.max(0, Math.round(Number(item.atMs || 0))),
                    title: String(item.title || 'SFX').slice(0, 80),
                    volumeDb: clampNum(item.volumeDb, -35, 6, -6),
                });
            } catch {
                // Skip unsafe URL cleanly
            }
        }
    }

    const mediaOverlays = Array.isArray(body.mediaOverlays)
        ? body.mediaOverlays
              .slice(0, 16)
              .map((ov: any, idx: number) => {
                  const key = String(ov?.key || ov?.r2Key || ov?.url || '').trim();
                  if (!key) return null;
                  const isVid = String(ov?.mimeType || '').startsWith('video/') || /\.(mp4|mov|webm|m4v)(\?|$)/i.test(key);
                  const assetIndex = registerAsset(
                      key,
                      isVid ? 'video' : 'image',
                      String(ov?.filename || (isVid ? `overlay_${idx}.mp4` : `overlay_${idx}.png`)),
                      String(ov?.mimeType || (isVid ? 'video/mp4' : 'image/png')),
                      Number(ov?.sizeBytes || 0)
                  );
                  const layout = ['pip', 'cutaway', 'split_top_bottom', 'split_left_right'].includes(String(ov?.layout || ''))
                      ? String(ov.layout)
                      : 'pip';
                  return {
                      id: String(ov?.id || `ov_${idx}`),
                      assetIndex,
                      kind: isVid ? 'video' : 'image',
                      layout,
                      startMs: Math.max(0, Math.round(Number(ov?.startMs || 0))),
                      endMs: Math.max(200, Math.round(Number(ov?.endMs || 3000))),
                      x: clampNum(ov?.x, 0.05, 0.95, 0.72),
                      y: clampNum(ov?.y, 0.05, 0.95, 0.25),
                      scale: clampNum(ov?.scale, 0.15, 0.85, 0.34),
                      chromaKey: ov?.chromaKey === true,
                      chromaColor: typeof ov?.chromaColor === 'string' ? ov.chromaColor : '#00FF00',
                  };
              })
              .filter(Boolean)
        : [];

    const textOverlays = Array.isArray(body.textOverlays)
        ? body.textOverlays.slice(0, 32).map((t: any, idx: number) => ({
              id: String(t?.id || `txt_${idx}`),
              text: String(t?.text || '').slice(0, 240),
              templateId: typeof t?.templateId === 'string' ? t.templateId : 'hook_banner',
              fontFamily: typeof t?.fontFamily === 'string' ? t.fontFamily : 'Montserrat',
              fontSize: clampNum(t?.fontSize, 18, 120, 48),
              color: typeof t?.color === 'string' ? t.color : '#FFFFFF',
              bgColor: typeof t?.bgColor === 'string' ? t.bgColor : null,
              x: clampNum(t?.x, 0.05, 0.95, 0.5),
              y: clampNum(t?.y, 0.08, 0.92, 0.22),
              startMs: Math.max(0, Math.round(Number(t?.startMs || 0))),
              endMs: Math.max(200, Math.round(Number(t?.endMs || estimatedDurationMs || 5000))),
              expandToFullVideo: Boolean(t?.expandToFullVideo),
          }))
        : [];

    const auto = body.auto && typeof body.auto === 'object' ? body.auto : {};
    const rawOverrides = body.captionOverrides && typeof body.captionOverrides === 'object' ? { ...body.captionOverrides } : {};
    if (auto.autoEmoji !== undefined || body.autoEmoji !== undefined) {
        rawOverrides.autoEmoji = Boolean(auto.autoEmoji ?? body.autoEmoji);
    }
    if (auto.keywordEmphasis !== undefined || body.keywordEmphasis !== undefined) {
        rawOverrides.keywordEmphasis = auto.keywordEmphasis !== false && body.keywordEmphasis !== false;
    }
    if (auto.faceAvoid !== undefined || body.faceAvoid !== undefined) {
        rawOverrides.faceAvoid = auto.faceAvoid !== false && body.faceAvoid !== false;
    }

    const captionEditorSpec = {
        version: 1,
        clips,
        autoCutSilences: Boolean(auto.autoCutSilences ?? body.autoCutSilences),
        autoCutFillers: Boolean(auto.autoCutFillers ?? body.autoCutFillers),
        autoReframe: Boolean(auto.autoReframe ?? body.autoReframe),
        stabilizeVideo: Boolean(auto.stabilizeVideo ?? body.stabilizeVideo),
        cleanVoiceNoise: auto.cleanVoiceNoise !== false && body.cleanVoiceNoise !== false,
        levelVolume: auto.levelVolume !== false && body.levelVolume !== false,
        enhanceVideoQuality: Boolean(auto.enhanceVideoQuality ?? body.enhanceVideoQuality),
        autoCaptions: auto.autoCaptions !== false && body.autoCaptions !== false,
        language: normalizeRequestLanguage(body.language),
        scriptMode: normalizeScriptMode(body.scriptMode),
        colorGrade: sanitizeColorGrade(body.colorGrade),
        audioEqPreset: eqPreset,
        masterVolumeDb: clampNum(body.masterVolumeDb, -60, 12, 0),
        bgmAssetIndex,
        ...(bgmUrl ? { bgmUrl } : {}),
        bgmVolumeDb: clampNum(body.bgm?.volumeDb ?? body.bgmVolumeDb, -40, 6, -16),
        autoDuck: body.autoDuck !== false,
        ...(sfxList.length > 0 ? { sfx: sfxList } : {}),
        captionTemplateId: resolvedTpl.id,
        captionOverrides: rawOverrides,
        captionWords: Array.isArray(body.captionWords) ? body.captionWords.slice(0, 4000) : [],
        captionSegments: Array.isArray(body.captionSegments) ? body.captionSegments.slice(0, 1000) : [],
        secondaryCaptionSegments: Array.isArray(body.secondaryCaptionSegments) ? body.secondaryCaptionSegments.slice(0, 1000) : [],
        textOverlays,
        mediaOverlays,
        exportMode,
        upscaleQuality,
        extractAudioFormat,
    };

    const rawDurSec = Number(body.durationSec);
    if (Number.isFinite(rawDurSec) && rawDurSec > 600) {
        throw new CaptionEditorError(
            400,
            'MEDIA_TOO_LONG',
            'Caption Editor supports videos up to 10 minutes (600 seconds).'
        );
    }
    const maxSourceDurMs = sourceAssets.reduce((mx, a: any) => Math.max(mx, Number(a?.durationMs || 0)), 0);
    if (maxSourceDurMs > 605_000) {
        throw new CaptionEditorError(
            400,
            'MEDIA_TOO_LONG',
            'Caption Editor supports videos up to 10 minutes (600 seconds).'
        );
    }
    const durationSec = Number.isFinite(rawDurSec) && rawDurSec > 0
        ? Math.min(600, Math.max(1, Math.round(rawDurSec)))
        : Math.max(5, Math.min(600, Math.round(estimatedDurationMs / 1000)));

    const prompt = `Shorts Caption Editor render (${resolvedTpl.name}${exportMode !== 'video' ? `, ${exportMode}` : ''})`;

    return {
        prompt,
        captionEditorSpec,
        sourceAssets,
        durationSec,
    };
}

export async function createCaptionEditorRenderJob(params: {
    userId: string;
    projectId?: string | null;
    payload: ValidatedCaptionEditorPayload;
}) {
    const db = prisma as any;
    const scopedProjectId = String(params.projectId || '').trim();

    if (params.payload.sourceAssets.length > 0) {
        await StudioLibraryService.assertLibraryAssetsReady(
            params.userId,
            params.payload.sourceAssets.map((a) => a.key),
            params.projectId ?? undefined
        );
    }

    // Ensure FK satisfaction for VideoRenderJob.agentAccountId without requiring CLI OAuth
    let account = await db.userVideoAgentAccount
        ?.findFirst?.({
            where: { userId: params.userId, projectId: scopedProjectId },
            select: { id: true, provider: true },
        })
        .catch(() => null);

    if (!account) {
        await ensureDefaultStarterAgents(db, params.userId, scopedProjectId).catch(() => false);
        account = await db.userVideoAgentAccount
            ?.findFirst?.({
                where: { userId: params.userId, projectId: scopedProjectId },
                select: { id: true, provider: true },
            })
            .catch(() => null);
    }

    if (!account && typeof db.userVideoAgentAccount?.findFirst === 'function') {
        account = await db.userVideoAgentAccount
            .findFirst({
                where: { userId: params.userId },
                select: { id: true, provider: true },
            })
            .catch(() => null);
    }

    if (!account) {
        throw new CaptionEditorError(
            500,
            'RENDER_ACCOUNT_INIT_FAILED',
            'Could not initialize a render slot for this workspace.'
        );
    }

    const instructions = {
        jobType: 'caption_editor',
        studioType: 'shorts_caption',
        inputMode: 'video',
        aspectRatio: '9:16',
        durationSec: params.payload.durationSec,
        sourceAssets: params.payload.sourceAssets,
        captionEditorSpec: params.payload.captionEditorSpec,
    };

    const job = await db.videoRenderJob.create({
        data: {
            userId: params.userId,
            agentAccountId: account.id,
            provider: account.provider || 'KILO_CODE',
            projectId: params.projectId || null,
            prompt: params.payload.prompt,
            instructions,
            sourceAssetUrls: params.payload.sourceAssets.map((a) => a.url),
            status: 'QUEUED',
            progressPercent: 0,
            progressMessage: 'Queued for Shorts Caption & Media Sandbox...',
        },
    });

    await enqueueRenderJobId(String(job.id));
    return toPublicJob(job);
}

export async function verifyR2KeyExistsForUser(userId: string, rawKey: string) {
    const owned = isOwnedCaptionMediaKey(userId, rawKey);
    const head = await headR2Object(owned);
    return { key: owned, exists: Boolean(head), ...(head || {}) };
}

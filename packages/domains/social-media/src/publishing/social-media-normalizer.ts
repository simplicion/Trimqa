/**
 * Server-side social media image normalizer.
 *
 * Guarantees that images & carousel slides published to Instagram, Facebook, and LinkedIn satisfy every strict
 * platform rule automatically — even when uploaded directly from a phone gallery as PNG/WebP/HEIC or a 9:16
 * screenshot, or rendered client-side as PNG:
 *   - Instagram image / carousel (non-Story): JPEG only (<= 8 MB), aspect strictly within [0.8 (4:5), 1.91:1],
 *     and every carousel item shares slide 1's exact aspect ratio.
 *   - Facebook / LinkedIn carousels & images: JPEG (<= 10 MB, < 36 MP), safe aspect clamped to [0.8, 1.91].
 *
 * Uses @napi-rs/canvas (already a workspace dependency) with zero extra binaries.
 * Out-of-ratio images use cover-crop when close (<= 12% ratio delta) and blurred-background contain-fit when far
 * (e.g. 9:16 -> 4:5), so text and subjects are never chopped off.
 */
import crypto from 'crypto';
import { execFile } from 'child_process';
import fs from 'fs';
import os from 'os';
import path from 'path';
import { promisify } from 'util';
import type { MediaItem, PublishInput } from '../adapters/types';
import { isInstagramStory } from '../adapters/meta.adapter';
import { downloadMedia } from './http';

export interface NormalizedImageResult {
    buffer: Buffer;
    width: number;
    height: number;
    mimeType: 'image/jpeg';
    changed: boolean;
    originalWidth: number;
    originalHeight: number;
}

export interface NormalizeImageOptions {
    /** Minimum allowed width/height ratio (default 0.8 = 4:5). */
    minAspect?: number;
    /** Maximum allowed width/height ratio (default 1.91). */
    maxAspect?: number;
    /** Force an exact target width/height ratio (used for carousel slide 2..N to match slide 1). */
    forceAspect?: number;
    /** Target output width cap (default 1080). */
    maxWidth?: number;
    /** Max byte size target (default 8 MB for Instagram). */
    maxBytes?: number;
    /** Force JPEG output even if dimensions already fit (default true). */
    forceJpeg?: boolean;
}

export type PublishMediaUploader = (key: string, body: Buffer, contentType: string) => Promise<string>;
export type PublishMediaReader = (url: string) => Promise<{ bytes: Buffer; contentType: string } | null>;
export type PublishHlsVideoMaterializer = (hlsUrl: string, postId: string) => Promise<{ url: string; mimeType: 'video/mp4'; sizeBytes?: number } | null>;

let mediaUploader: PublishMediaUploader | null = null;
let mediaReader: PublishMediaReader | null = null;
let hlsVideoMaterializer: PublishHlsVideoMaterializer | null = null;

/** Registers the storage uploader (R2 or EC2 /uploads fallback) used when auto-normalizing social images. */
export function setPublishMediaUploader(fn: PublishMediaUploader | null) {
    mediaUploader = fn;
    normalizedUrlCache.clear();
}

export function setPublishHlsVideoMaterializer(fn: PublishHlsVideoMaterializer | null) {
    hlsVideoMaterializer = fn;
}

export function hasPublishMediaUploader(): boolean {
    return mediaUploader !== null;
}

/** Optional local disk reader (avoids loopback HTTP fetches for files hosted on this server's /uploads directory). */
export function setPublishMediaReader(fn: PublishMediaReader | null) {
    mediaReader = fn;
}

const MAX_CACHE_ENTRIES = 200;
const normalizedUrlCache = new Map<string, { url: string; width: number; height: number; sizeBytes: number; mimeType: 'image/jpeg' }>();

function cacheSet(k: string, v: { url: string; width: number; height: number; sizeBytes: number; mimeType: 'image/jpeg' }) {
    normalizedUrlCache.delete(k);
    normalizedUrlCache.set(k, v);
    while (normalizedUrlCache.size > MAX_CACHE_ENTRIES) {
        const oldest = normalizedUrlCache.keys().next().value;
        if (oldest !== undefined) normalizedUrlCache.delete(oldest);
    }
}

function canvasLib(): any {
    // eslint-disable-next-line @typescript-eslint/no-var-requires
    return require('@napi-rs/canvas');
}

export const IG_IMAGE_MIN_ASPECT = 0.8; // 4:5 portrait
export const IG_IMAGE_MAX_ASPECT = 1.91; // landscape
export const IG_IMAGE_MAX_BYTES = 8 * 1024 * 1024;
export const FB_IMAGE_MAX_BYTES = 10 * 1024 * 1024;
export const DEFAULT_CAROUSEL_WIDTH = 1080;

/**
 * Computes canonical target pixel dimensions within [minAspect, maxAspect] (or matching forceAspect).
 * Uses even pixel dimensions for maximum encoder/platform compatibility.
 */
export function computeSocialTargetSize(
    srcW: number,
    srcH: number,
    opts: Pick<NormalizeImageOptions, 'minAspect' | 'maxAspect' | 'forceAspect' | 'maxWidth'> = {},
): { width: number; height: number; aspect: number } {
    const minA = opts.minAspect ?? IG_IMAGE_MIN_ASPECT;
    const maxA = opts.maxAspect ?? IG_IMAGE_MAX_ASPECT;
    const maxW = opts.maxWidth ?? DEFAULT_CAROUSEL_WIDTH;
    const rawAspect = srcW > 0 && srcH > 0 ? srcW / srcH : 0.8;
    const clampedAspect = opts.forceAspect != null
        ? opts.forceAspect
        : Math.min(maxA, Math.max(minA, rawAspect));

    // Standardize high-res/small social images onto clean canonical widths (cap at 1080px wide, max 1350px tall).
    let width = Math.min(maxW, Math.max(600, Math.round(srcW > 0 ? Math.min(srcW, maxW) : maxW)));
    if (opts.forceAspect != null) width = Math.min(maxW, DEFAULT_CAROUSEL_WIDTH);
    let height = Math.round(width / clampedAspect);
    if (height > 1350 && Math.abs(clampedAspect - 0.8) < 0.02) {
        width = 1080;
        height = 1350;
    }
    if (width % 2 !== 0) width += 1;
    if (height % 2 !== 0) height += 1;
    return { width, height, aspect: width / height };
}

function isJpegMimeOrUrl(mimeType?: string, url?: string): boolean {
    if (mimeType && mimeType.toLowerCase() === 'image/jpeg') {
        if (!url) return true;
        return !/\.(png|gif|webp|heic|heif|bmp)(\?|$)/i.test(url);
    }
    if (!mimeType && url) {
        return /\.(jpe?g)(\?|$)/i.test(url);
    }
    return false;
}

/** Checks if raw bytes start with the JPEG SOI magic header (0xFF 0xD8 0xFF). */
export function isJpegBuffer(buf: Buffer): boolean {
    return buf.length >= 3 && buf[0] === 0xff && buf[1] === 0xd8 && buf[2] === 0xff;
}

/** Samples opaque border pixels to pick dark vs light backdrop when flattening transparent PNGs. */
function pickMatteColor(ctx: any, w: number, h: number): string {
    try {
        const pts: Array<[number, number]> = [
            [0, 0],
            [w - 1, 0],
            [0, h - 1],
            [w - 1, h - 1],
            [Math.floor(w / 2), 0],
            [Math.floor(w / 2), h - 1],
        ];
        let lumSum = 0;
        let count = 0;
        for (const [x, y] of pts) {
            const d = ctx.getImageData(Math.max(0, x), Math.max(0, y), 1, 1).data;
            if (d[3] > 20) {
                lumSum += 0.2126 * d[0] + 0.7152 * d[1] + 0.0722 * d[2];
                count++;
            }
        }
        if (count === 0) return '#09090B';
        return lumSum / count >= 140 ? '#FFFFFF' : '#09090B';
    } catch {
        return '#09090B';
    }
}

/**
 * Decodes PNG/WebP/GIF/JPEG bytes and returns an Instagram/Meta/LinkedIn-compliant opaque JPEG.
 * Preserves full visual content when aspect differs noticeably (> 12%) by placing the image centered over a
 * softly darkened/blurred cover backdrop instead of cropping off edges or text.
 */
export async function normalizeImageBufferForPlatform(
    bytes: Buffer,
    mimeType?: string,
    opts: NormalizeImageOptions = {},
): Promise<NormalizedImageResult> {
    const { createCanvas, loadImage } = canvasLib();
    const img = await loadImage(bytes);
    const srcW = Number(img.width);
    const srcH = Number(img.height);
    if (!srcW || !srcH) throw new Error('Image has invalid dimensions');

    const minA = opts.minAspect ?? IG_IMAGE_MIN_ASPECT;
    const maxA = opts.maxAspect ?? IG_IMAGE_MAX_ASPECT;
    const maxBytes = opts.maxBytes ?? IG_IMAGE_MAX_BYTES;
    const srcAspect = srcW / srcH;

    const aspectOk = opts.forceAspect != null
        ? Math.abs(srcAspect - opts.forceAspect) <= 0.015
        : srcAspect >= minA - 0.005 && srcAspect <= maxA + 0.005;
    const formatOk = (opts.forceJpeg !== false)
        ? isJpegBuffer(bytes) && (!mimeType || mimeType.toLowerCase() === 'image/jpeg')
        : true;
    const sizeOk = bytes.length <= maxBytes && srcW <= (opts.maxWidth ?? DEFAULT_CAROUSEL_WIDTH);

    if (aspectOk && formatOk && sizeOk) {
        return {
            buffer: bytes,
            width: srcW,
            height: srcH,
            mimeType: 'image/jpeg',
            changed: false,
            originalWidth: srcW,
            originalHeight: srcH,
        };
    }

    const target = computeSocialTargetSize(srcW, srcH, opts);
    const outW = target.width;
    const outH = target.height;
    const outAspect = outW / outH;

    const canvas = createCanvas(outW, outH);
    const ctx = canvas.getContext('2d');

    // Measure matte colour from source if transparent PNG/WebP
    const probeW = Math.min(64, srcW);
    const probeH = Math.min(64, srcH);
    const probeCanvas = createCanvas(probeW, probeH);
    const probeCtx = probeCanvas.getContext('2d');
    probeCtx.drawImage(img, 0, 0, probeW, probeH);
    const matte = pickMatteColor(probeCtx, probeW, probeH);

    const ratioDiff = Math.abs(srcAspect - outAspect) / outAspect;
    if (ratioDiff <= 0.12) {
        // Close aspect ratio: clean center cover-crop (no thin sidebars).
        ctx.fillStyle = matte;
        ctx.fillRect(0, 0, outW, outH);
        const scale = Math.max(outW / srcW, outH / srcH);
        const drawW = srcW * scale;
        const drawH = srcH * scale;
        ctx.drawImage(img, (outW - drawW) / 2, (outH - drawH) / 2, drawW, drawH);
    } else {
        // Noticeably different aspect (e.g. 9:16 screenshot -> 4:5 carousel):
        // blurred cover backdrop + full uncropped contain foreground so captions/text never clip.
        ctx.fillStyle = matte;
        ctx.fillRect(0, 0, outW, outH);
        const bgScale = Math.max(outW / srcW, outH / srcH);
        const bgW = srcW * bgScale;
        const bgH = srcH * bgScale;
        ctx.save();
        try {
            ctx.filter = 'blur(26px)';
        } catch {
            // Older canvas builds ignore filter; translucent tint below keeps backdrop subtle.
        }
        ctx.drawImage(img, (outW - bgW) / 2, (outH - bgH) / 2, bgW, bgH);
        ctx.restore();
        ctx.fillStyle = matte === '#FFFFFF' ? 'rgba(255,255,255,0.45)' : 'rgba(9,9,11,0.48)';
        ctx.fillRect(0, 0, outW, outH);

        const fgScale = Math.min(outW / srcW, outH / srcH);
        const fgW = srcW * fgScale;
        const fgH = srcH * fgScale;
        ctx.drawImage(img, (outW - fgW) / 2, (outH - fgH) / 2, fgW, fgH);
    }

    let jpeg: Buffer = canvas.toBuffer('image/jpeg', 92);
    for (const q of [82, 72, 60]) {
        if (jpeg.length <= maxBytes) break;
        jpeg = canvas.toBuffer('image/jpeg', q);
    }

    return {
        buffer: jpeg,
        width: outW,
        height: outH,
        mimeType: 'image/jpeg',
        changed: true,
        originalWidth: srcW,
        originalHeight: srcH,
    };
}

/** Reads width/height without re-encoding, using @napi-rs/canvas. */
export async function inspectImageDimensions(bytes: Buffer): Promise<{ width: number; height: number } | null> {
    try {
        const { loadImage } = canvasLib();
        const img = await loadImage(bytes);
        const width = Number(img.width);
        const height = Number(img.height);
        return width > 0 && height > 0 ? { width, height } : null;
    } catch {
        return null;
    }
}

async function fetchSourceBytes(platform: string, url: string): Promise<{ bytes: Buffer; contentType: string }> {
    if (mediaReader) {
        const local = await mediaReader(url).catch(() => null);
        if (local && local.bytes.length > 0) return local;
    }
    const downloaded = await downloadMedia(platform, url, 25 * 1024 * 1024);
    return { bytes: downloaded.bytes, contentType: downloaded.contentType };
}

/**
 * Checks whether an image publish input needs JPEG / ratio normalization for `platform`.
 * Strictly enforces Instagram (image + carousel, non-Story), and harmonizes extreme ratios or WebP/oversized
 * files for Facebook / LinkedIn as well.
 */
export async function normalizePublishInputMedia(input: PublishInput): Promise<{ input: PublishInput; normalizedCount: number }> {
    if (input.format === 'video' && hlsVideoMaterializer) {
        const idx = input.media.findIndex((m) => m.kind === 'video' && /\.m3u8(\?|$)/i.test(m.url));
        if (idx >= 0) {
            const target = input.media[idx];
            const remuxed = await hlsVideoMaterializer(target.url, input.postId);
            if (remuxed) {
                const nextMedia = [...input.media];
                nextMedia[idx] = {
                    ...target,
                    url: remuxed.url,
                    mimeType: remuxed.mimeType,
                    ...(remuxed.sizeBytes ? { sizeBytes: remuxed.sizeBytes } : {}),
                };
                return { input: { ...input, media: nextMedia }, normalizedCount: 1 };
            }
        }
    }
    if (input.format !== 'image' && input.format !== 'carousel') {
        return { input, normalizedCount: 0 };
    }
    if (input.platform === 'youtube') {
        return { input, normalizedCount: 0 };
    }
    if (input.platform === 'instagram' && isInstagramStory(input)) {
        return { input, normalizedCount: 0 };
    }
    if (!mediaUploader) {
        return { input, normalizedCount: 0 };
    }

    const imageIndices = input.media
        .map((m, idx) => (m.kind === 'image' ? idx : -1))
        .filter((idx) => idx >= 0);
    if (imageIndices.length === 0) {
        return { input, normalizedCount: 0 };
    }

    const strictIg = input.platform === 'instagram';
    const maxBytes = strictIg ? IG_IMAGE_MAX_BYTES : FB_IMAGE_MAX_BYTES;
    const isCarousel = input.format === 'carousel' && imageIndices.length > 1;
    let carouselAspect: number | undefined;
    let normalizedCount = 0;
    const nextMedia: MediaItem[] = [...input.media];

    for (let pos = 0; pos < imageIndices.length; pos++) {
        const idx = imageIndices[pos];
        const item = nextMedia[idx];
        const looksJpeg = isJpegMimeOrUrl(item.mimeType, item.url);
        const hasDims = Boolean(item.width && item.height);
        const srcAspect = hasDims ? item.width! / item.height! : undefined;

        // If already a compliant JPEG with known matching dimensions & safe size, skip downloading.
        const dimsOk = srcAspect != null && (
            carouselAspect != null
                ? Math.abs(srcAspect - carouselAspect) <= 0.015
                : srcAspect >= IG_IMAGE_MIN_ASPECT - 0.005 && srcAspect <= IG_IMAGE_MAX_ASPECT + 0.005
        );
        const sizeOk = item.sizeBytes == null || item.sizeBytes <= maxBytes;
        if (looksJpeg && dimsOk && sizeOk && !strictIg) {
            if (isCarousel && carouselAspect == null) carouselAspect = srcAspect;
            continue;
        }
        if (looksJpeg && dimsOk && sizeOk && strictIg && hasDims) {
            if (isCarousel && carouselAspect == null) carouselAspect = srcAspect;
            continue;
        }

        // Check in-memory cache first when we know the target ratio.
        const cacheKeyBase = `${item.url}|${strictIg ? 'ig' : input.platform}|${carouselAspect ? carouselAspect.toFixed(3) : 'auto'}`;
        const cached = normalizedUrlCache.get(cacheKeyBase);
        if (cached) {
            if (isCarousel && carouselAspect == null) carouselAspect = cached.width / cached.height;
            nextMedia[idx] = {
                ...item,
                url: cached.url,
                mimeType: cached.mimeType,
                width: cached.width,
                height: cached.height,
                sizeBytes: cached.sizeBytes,
            };
            normalizedCount++;
            continue;
        }

        let source: { bytes: Buffer; contentType: string };
        try {
            source = await fetchSourceBytes(input.platform, item.url);
        } catch (err: any) {
            console.warn(`[social-media-normalizer] Skipping ${item.url} (${err?.message || err})`);
            continue;
        }

        let normalized: NormalizedImageResult;
        try {
            normalized = await normalizeImageBufferForPlatform(source.bytes, source.contentType, {
                minAspect: IG_IMAGE_MIN_ASPECT,
                maxAspect: IG_IMAGE_MAX_ASPECT,
                forceAspect: isCarousel && pos > 0 ? carouselAspect : undefined,
                maxWidth: DEFAULT_CAROUSEL_WIDTH,
                maxBytes,
                forceJpeg: true,
            });
        } catch (err: any) {
            console.warn(`[social-media-normalizer] Decode/normalize failed for ${item.url} (${err?.message || err})`);
            if (strictIg && !/\.(jpe?g)(\?|$)/i.test(item.url)) {
                throw new Error(`Instagram requires JPEG images; automatic image normalization failed for slide ${pos + 1}: ${err?.message || err}`);
            }
            continue;
        }

        if (isCarousel && pos === 0) {
            carouselAspect = normalized.width / normalized.height;
        }

        const urlLooksJpeg = /\.(jpe?g)(\?|$)/i.test(item.url);
        if (!normalized.changed && urlLooksJpeg && item.mimeType === 'image/jpeg') {
            nextMedia[idx] = {
                ...item,
                width: normalized.width,
                height: normalized.height,
                sizeBytes: source.bytes.length,
            };
            continue;
        }

        const hash = crypto
            .createHash('sha1')
            .update(`${item.url}|${normalized.width}x${normalized.height}|${normalized.buffer.length}`)
            .digest('hex')
            .slice(0, 14);
        const key = `social-media/normalized/${input.postId || 'post'}_${idx + 1}_${hash}.jpg`;
        const uploadedUrl = await mediaUploader(key, normalized.buffer, 'image/jpeg');
        const entry = {
            url: uploadedUrl,
            width: normalized.width,
            height: normalized.height,
            sizeBytes: normalized.buffer.length,
            mimeType: 'image/jpeg' as const,
        };
        cacheSet(cacheKeyBase, entry);
        nextMedia[idx] = { ...item, ...entry };
        normalizedCount++;
    }

    return {
        input: { ...input, media: nextMedia },
        normalizedCount,
    };
}

const execFileAsync = promisify(execFile);

/**
 * Compiles a list of carousel image URLs into a crisp 1080×1920 (9:16) H.264 MP4 slideshow Short
 * with silent stereo AAC audio so creators can opt-in to auto-posting carousels as YouTube Shorts.
 */
export async function convertCarouselImagesToShortMp4(
    postId: string,
    imageUrls: string[],
    onProgress?: (percent: number, stage: string) => void,
): Promise<{ url: string; width: number; height: number; durationSec: number; mimeType: 'video/mp4'; sizeBytes: number }> {
    if (!mediaUploader) {
        throw new Error('Media uploader is not configured for carousel-to-Short conversion.');
    }
    const cleanUrls = imageUrls.filter((u) => typeof u === 'string' && /^https?:\/\//i.test(u)).slice(0, 12);
    if (!cleanUrls.length) {
        throw new Error('No downloadable image URLs found for YouTube Short conversion.');
    }

    const workDir = fs.mkdtempSync(path.join(os.tmpdir(), 'yt_short_'));
    try {
        const frameFiles: string[] = [];
        for (let i = 0; i < cleanUrls.length; i++) {
            onProgress?.(
                10 + Math.round(((i + 1) / cleanUrls.length) * 14),
                `Preparing slide ${i + 1}/${cleanUrls.length} for Short...`,
            );
            const src = await fetchSourceBytes('youtube', cleanUrls[i]);
            const normalized = await normalizeImageBufferForPlatform(src.bytes, src.contentType, {
                minAspect: 9 / 16,
                maxAspect: 9 / 16,
                forceAspect: 9 / 16,
                maxWidth: 1080,
                maxBytes: 6 * 1024 * 1024,
                forceJpeg: true,
            });
            const framePath = path.join(workDir, `slide_${String(i).padStart(3, '0')}.jpg`);
            fs.writeFileSync(framePath, normalized.buffer);
            frameFiles.push(framePath);
        }

        const secPerSlide = cleanUrls.length <= 4 ? 3 : 2.5;
        const durationSec = Math.max(3, Math.round(cleanUrls.length * secPerSlide));
        const concatPath = path.join(workDir, 'slides.txt');
        const concatLines: string[] = [];
        for (const fp of frameFiles) {
            concatLines.push(`file '${fp.replace(/'/g, "'\\''")}'`);
            concatLines.push(`duration ${secPerSlide}`);
        }
        concatLines.push(`file '${frameFiles[frameFiles.length - 1].replace(/'/g, "'\\''")}'`);
        fs.writeFileSync(concatPath, concatLines.join('\n'), 'utf8');

        onProgress?.(28, 'Rendering 1080x1920 YouTube Short...');
        const outPath = path.join(workDir, 'short.mp4');
        let ffmpegBin = 'ffmpeg';
        try {
            const mod = require('@ffmpeg-installer/ffmpeg');
            if (mod?.path) ffmpegBin = mod.path;
        } catch {}

        await execFileAsync(
            ffmpegBin,
            [
                '-y',
                '-f', 'concat',
                '-safe', '0',
                '-i', concatPath,
                '-f', 'lavfi',
                '-i', 'anullsrc=channel_layout=stereo:sample_rate=44100',
                '-t', String(durationSec),
                '-vf', 'scale=1080:1920:force_original_aspect_ratio=decrease,pad=1080:1920:(ow-iw)/2:(oh-ih)/2:black,setsar=1,format=yuv420p',
                '-c:v', 'libx264',
                '-preset', 'veryfast',
                '-crf', '22',
                '-r', '30',
                '-c:a', 'aac',
                '-b:a', '128k',
                '-movflags', '+faststart',
                outPath,
            ],
            { timeout: 120_000 },
        );

        const mp4Bytes = fs.readFileSync(outPath);
        onProgress?.(38, 'Uploading rendered Short...');
        const key = `social-media/yt-shorts/${postId}_${crypto.randomUUID().slice(0, 8)}.mp4`;
        const uploadedUrl = await mediaUploader(key, mp4Bytes, 'video/mp4');
        return {
            url: uploadedUrl,
            width: 1080,
            height: 1920,
            durationSec,
            mimeType: 'video/mp4',
            sizeBytes: mp4Bytes.length,
        };
    } finally {
        fs.rmSync(workDir, { recursive: true, force: true });
    }
}

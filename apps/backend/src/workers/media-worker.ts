/**
 * Dedicated Always-On Media Processing Worker (`180socialstudio-media-worker`).
 *
 * Wakes up in < 200ms via Redis BLPOP on `trimqa:library:process_queue` whenever a file upload finishes,
 * encodes videos into dual-tier CMAF/fMP4 HLS (`360p` + `1080p`), compresses audio/images/PDFs, deletes
 * raw R2 objects immediately, sweeps abandoned `library-raw/` keys older than 2 hours, and sends
 * in-app + push notifications through `NotificationService`.
 */
import 'dotenv/config';
import path from 'path';
import dotenv from 'dotenv';
import os from 'os';
import fs from 'fs';
import { bumpNamespaceVersion, prisma } from '@workspace/db';
import {
    LIBRARY_PROCESS_QUEUE_KEY,
    LIBRARY_URL_IMPORT_QUEUE_KEY,
    MAX_LIBRARY_FILE_BYTES,
    MediaLimitError,
    type ProcessedMediaResult,
    processMediaForLibrary,
} from '@workspace/social-media';
import { LibraryUrlImportService } from '../services/library/url-import.service';
import { redis } from '../config/redis';
import {
    deleteObjectFromR2,
    deletePrefixFromR2,
    downloadR2ObjectToFile,
    getR2PublicUrl,
    isR2Configured,
    listR2KeysByPrefix,
    streamFileToR2,
    uploadDirectoryToR2Prefix,
} from '../services/storage/r2-storage';
import { NotificationService } from '../services/notifications/notification.service';

dotenv.config({ path: path.resolve(__dirname, '../.env') });
dotenv.config({ path: path.resolve(__dirname, '../../.env') });
dotenv.config({ path: path.resolve(process.cwd(), 'apps/backend/.env') });

// Keep max 1 active encode job per <=4 vCPU host so Postgres, Redis & Express never starve under libx264 bursts.
const WORKER_CONCURRENCY = Math.max(1, Number(process.env.MEDIA_WORKER_CONCURRENCY || (os.cpus().length >= 8 ? 2 : 1)));
const DB_FALLBACK_POLL_MS = 2500;
const RAW_GC_INTERVAL_MS = 60 * 60 * 1000; // Hourly GC sweep
const RAW_GC_MIN_AGE_MS = 2 * 60 * 60 * 1000; // Orphan raw files > 2h old

let shuttingDown = false;
let activeJobs = 0;
let idleSinceMs: number | null = Date.now();
const HOST_NAME = os.hostname();
const MEDIA_PRESENCE_KEY = `trimqa:worker:media:${HOST_NAME}`;
const DRAIN_FLAG_KEY = `trimqa:worker:draining:${HOST_NAME}`;

async function publishMediaPresence(): Promise<void> {
    if (!redis || redis.status !== 'ready') return;
    if (activeJobs > 0) {
        idleSinceMs = null;
    } else if (idleSinceMs === null) {
        idleSinceMs = Date.now();
    }
    await redis
        .set(
            MEDIA_PRESENCE_KEY,
            JSON.stringify({
                hostname: HOST_NAME,
                activeJobs,
                idleSinceMs,
                draining: shuttingDown,
                updatedAtMs: Date.now(),
            }),
            'EX',
            60,
        )
        .catch(() => {});
}

async function isNodeDraining(): Promise<boolean> {
    if (shuttingDown) return true;
    if (!redis || redis.status !== 'ready') return false;
    try {
        const val = await redis.get(DRAIN_FLAG_KEY);
        if (val === '1' || val === 'true') {
            shuttingDown = true;
            await publishMediaPresence();
            return true;
        }
    } catch {}
    return false;
}

function formatBytesCompact(bytes: number): string {
    if (bytes <= 0) return '0 B';
    if (bytes < 1024 * 1024) return `${(bytes / 1024).toFixed(0)} KB`;
    return `${(bytes / (1024 * 1024)).toFixed(1)} MB`;
}

async function processSingleAsset(assetId?: string): Promise<boolean> {
    if (!isR2Configured()) return false;
    const db = prisma as any;

    const staleCutoff = new Date(Date.now() - 10 * 60 * 1000);
    await db.studioMediaAsset
        .updateMany({
            where: {
                compressionStatus: { in: ['processing', 'compressing'] },
                updatedAt: { lt: staleCutoff },
                deletedAt: null,
            },
            data: { compressionStatus: 'media_queued' },
        })
        .catch(() => {});

    const candidate = assetId
        ? await db.studioMediaAsset.findFirst({
              where: {
                  id: assetId,
                  compressionStatus: { in: ['media_queued', 'queued'] },
                  deletedAt: null,
                  rawR2Key: { not: null },
              },
          })
        : await db.studioMediaAsset.findFirst({
              where: {
                  compressionStatus: { in: ['media_queued', 'queued'] },
                  deletedAt: null,
                  rawR2Key: { not: null },
              },
              orderBy: { updatedAt: 'asc' },
          });
    if (!candidate) return false;

    const lockKey = `trimqa:library:lock:${candidate.id}`;
    let lockHeld = false;
    if (redis && redis.status === 'ready') {
        const locked = await redis.set(lockKey, '1', 'EX', 360, 'NX').catch(() => null);
        if (locked !== 'OK') return false;
        lockHeld = true;
    }

    const claimed = await db.studioMediaAsset.updateMany({
        where: { id: candidate.id, compressionStatus: { in: ['media_queued', 'queued'] } },
        data: { compressionStatus: 'processing' },
    });
    if (!claimed.count) {
        if (lockHeld) await redis.del(lockKey).catch(() => {});
        return false;
    }

    activeJobs++;
    void publishMediaPresence();
    const workDir = await fs.promises.mkdtemp(path.join(os.tmpdir(), 'trimqa-media-wk-'));
    const rawKey = String(candidate.rawR2Key || '');
    try {
        const rawFilename = path.basename(rawKey) || `${candidate.id}.bin`;
        const localRaw = path.join(workDir, rawFilename);
        await downloadR2ObjectToFile(rawKey, localRaw);

        const localStat = await fs.promises.stat(localRaw);
        if (localStat.size > MAX_LIBRARY_FILE_BYTES) {
            throw new MediaLimitError('MEDIA_TOO_LARGE', 'File exceeds the 300 MB maximum limit.');
        }

        const chunkWorkers = Math.max(1, Number(process.env.MEDIA_CHUNK_CONCURRENCY || (os.cpus().length >= 8 ? 3 : 2)));
        const result: ProcessedMediaResult = await processMediaForLibrary({
            inputPath: localRaw,
            workDir,
            type: String(candidate.type || 'document'),
            filename: rawFilename,
            concurrency: chunkWorkers,
        });

        const rawBytes = Number(candidate.rawSizeBytes || candidate.fileSizeBytes || localStat.size || 0);
        if (result.kind === 'hls') {
            const hlsPrefix = `library-media/${candidate.userId}/${candidate.id}/hls`;
            const uploadedDir = await uploadDirectoryToR2Prefix(result.hlsDir, hlsPrefix, 8);
            const masterKey = `${hlsPrefix}/${result.masterFilename}`;
            const masterUrl = getR2PublicUrl(masterKey);
            const hasThumb = Boolean(result.thumbPath && fs.existsSync(result.thumbPath));
            const thumbKey = hasThumb ? `${hlsPrefix}/thumb.jpg` : null;
            const thumbUrl = thumbKey ? getR2PublicUrl(thumbKey) : null;

            if (rawKey) {
                await deleteObjectFromR2(rawKey).catch(() => {});
            }
            await deletePrefixFromR2(`library-raw/${candidate.userId}/${candidate.id}/`).catch(() => {});

            await db.studioMediaAsset.update({
                where: { id: candidate.id },
                data: {
                    r2Key: masterKey,
                    r2Url: masterUrl,
                    hlsMasterKey: masterKey,
                    hlsMasterUrl: masterUrl,
                    thumbnailKey: thumbKey,
                    thumbnailUrl: thumbUrl,
                    rawR2Key: null,
                    rawSizeBytes: BigInt(Math.max(0, rawBytes)),
                    compressedSizeBytes: BigInt(uploadedDir.totalBytes),
                    fileSizeBytes: BigInt(uploadedDir.totalBytes),
                    durationMs: result.durationMs > 0 ? result.durationMs : candidate.durationMs,
                    mimeType: result.contentType,
                    mediaMetadata: {
                        format: 'hls_fmp4',
                        variants: result.variants,
                        width: result.width,
                        height: result.height,
                        fps: result.fps,
                        segmentCount: result.segmentCount,
                        processingMs: result.processingMs,
                    },
                    compressionStatus: 'ready',
                    compressionError: null,
                },
            });

            const pct = rawBytes > 0 ? Math.max(0, Math.round((1 - uploadedDir.totalBytes / rawBytes) * 100)) : 0;
            console.log(
                `[media-worker] HLS ready ${candidate.id} (${result.variants.join('+')}): ${rawBytes} -> ${uploadedDir.totalBytes} (-${pct}%) in ${result.processingMs}ms`
            );
            await NotificationService.dispatch({
                userId: candidate.userId,
                projectId: candidate.projectId ?? null,
                type: 'library_media_ready',
                title: 'Media Ready in Library',
                message: `${candidate.name}: ${formatBytesCompact(rawBytes)} → ${formatBytesCompact(uploadedDir.totalBytes)}${pct > 0 ? ` (${pct}% smaller)` : ''}`,
                route: '/library',
                link: '/library',
                data: { assetId: candidate.id, kind: 'hls' },
            }).catch(() => {});
        } else {
            const baseNoExt = rawFilename.replace(/\.[^.]+$/, '') || candidate.id;
            const destKey = `library-media/${candidate.userId}/${candidate.id}/${baseNoExt}${result.finalExt}`;
            const publicUrl = await streamFileToR2(result.finalPath, destKey, result.contentType);
            if (rawKey && rawKey !== destKey) {
                await deleteObjectFromR2(rawKey).catch(() => {});
            }
            await deletePrefixFromR2(`library-raw/${candidate.userId}/${candidate.id}/`).catch(() => {});

            await db.studioMediaAsset.update({
                where: { id: candidate.id },
                data: {
                    r2Key: destKey,
                    r2Url: publicUrl,
                    rawR2Key: null,
                    rawSizeBytes: BigInt(Math.max(0, rawBytes)),
                    compressedSizeBytes: BigInt(result.finalBytes),
                    fileSizeBytes: BigInt(result.finalBytes),
                    durationMs: result.durationMs > 0 ? result.durationMs : candidate.durationMs,
                    mimeType: result.contentType,
                    mediaMetadata: {
                        format: 'single',
                        compressed: result.compressed,
                        processingMs: result.processingMs,
                    },
                    compressionStatus: 'ready',
                    compressionError: null,
                },
            });

            const pct = rawBytes > 0 ? Math.max(0, Math.round((1 - result.finalBytes / rawBytes) * 100)) : 0;
            console.log(
                `[media-worker] Ready ${candidate.id} (${candidate.type}): ${rawBytes} -> ${result.finalBytes} (-${pct}%)`
            );
            await NotificationService.dispatch({
                userId: candidate.userId,
                projectId: candidate.projectId ?? null,
                type: 'library_media_ready',
                title: 'Media Ready in Library',
                message: `${candidate.name}: ${formatBytesCompact(rawBytes)} → ${formatBytesCompact(result.finalBytes)}${pct > 0 ? ` (${pct}% smaller)` : ''}`,
                route: '/library',
                link: '/library',
                data: { assetId: candidate.id, kind: 'single' },
            }).catch(() => {});
        }
    } catch (err: any) {
        const msg = String(err?.message || err).slice(0, 400);
        console.error(`[media-worker] Failed ${candidate.id}: ${msg}`);
        if (rawKey) await deleteObjectFromR2(rawKey).catch(() => {});
        await deletePrefixFromR2(`library-raw/${candidate.userId}/${candidate.id}/`).catch(() => {});
        await db.studioMediaAsset
            .update({
                where: { id: candidate.id },
                data: {
                    compressionStatus: 'failed',
                    compressionError: msg,
                    rawR2Key: null,
                    r2Key: null,
                    r2Url: null,
                    fileSizeBytes: BigInt(0),
                },
            })
            .catch(() => {});

        await NotificationService.dispatch({
            userId: candidate.userId,
            projectId: candidate.projectId ?? null,
            type: 'library_media_failed',
            title: 'Media Processing Failed',
            message: `${candidate.name}: ${msg}`,
            route: '/library',
            link: '/library',
            data: { assetId: candidate.id },
        }).catch(() => {});
    } finally {
        activeJobs--;
        void publishMediaPresence();
        await bumpNamespaceVersion(`lib:${candidate.userId}`).catch(() => {});
        await fs.promises.rm(workDir, { recursive: true, force: true }).catch(() => {});
        if (lockHeld) await redis.del(lockKey).catch(() => {});
    }
    return true;
}

async function sweepAbandonedRawObjects(): Promise<void> {
    if (!isR2Configured()) return;
    try {
        const stale = await listR2KeysByPrefix('library-raw/', { olderThanMs: RAW_GC_MIN_AGE_MS });
        if (!stale.length) return;
        const db = prisma as any;
        let purged = 0;
        for (const obj of stale) {
            const activeRef = await db.studioMediaAsset
                .findFirst({
                    where: {
                        rawR2Key: obj.key,
                        deletedAt: null,
                        compressionStatus: { in: ['uploading', 'media_queued', 'queued', 'processing', 'compressing'] },
                    },
                    select: { id: true },
                })
                .catch(() => null);
            if (!activeRef) {
                await deleteObjectFromR2(obj.key).catch(() => {});
                purged++;
            }
        }
        if (purged > 0) {
            console.log(`[media-worker] GC swept ${purged} abandoned library-raw/ R2 object(s).`);
        }
    } catch (err: any) {
        console.warn('[media-worker] Raw GC sweep error:', err?.message || err);
    }
}

async function runWorkerSlot(slotId: number): Promise<void> {
    const blockingRedis = redis && typeof redis.duplicate === 'function' ? redis.duplicate({ lazyConnect: true }) : null;
    if (blockingRedis) {
        blockingRedis.on('error', () => {});
        await blockingRedis.connect().catch(() => {});
    }
    while (!shuttingDown) {
        if (await isNodeDraining()) break;
        try {
            let processed = false;
            if (blockingRedis && blockingRedis.status === 'ready') {
                const popped = await blockingRedis.blpop(
                    LIBRARY_PROCESS_QUEUE_KEY,
                    LIBRARY_URL_IMPORT_QUEUE_KEY,
                    5,
                ).catch(() => null);
                if (popped && popped[1]) {
                    if (popped[0] === LIBRARY_URL_IMPORT_QUEUE_KEY) {
                        activeJobs++;
                        void publishMediaPresence();
                        try {
                            processed = await LibraryUrlImportService.processQueuedJobById(popped[1]);
                        } finally {
                            activeJobs--;
                            void publishMediaPresence();
                        }
                    } else {
                        processed = await processSingleAsset(popped[1]);
                    }
                }
            }
            if (!processed && !(await isNodeDraining())) {
                processed = await processSingleAsset();
            }
            if (!processed) {
                await new Promise((r) => setTimeout(r, DB_FALLBACK_POLL_MS));
            }
        } catch (err: any) {
            console.warn(`[media-worker slot=${slotId}] loop error:`, err?.message || err);
            await new Promise((r) => setTimeout(r, 4000));
        }
    }
    blockingRedis?.disconnect();
}

async function main() {
    console.log(`[media-worker] Starting with concurrency=${WORKER_CONCURRENCY} host=${HOST_NAME}`);
    void sweepAbandonedRawObjects();
    void publishMediaPresence();
    const presenceTimer = setInterval(() => void publishMediaPresence(), 15_000);
    presenceTimer.unref?.();
    const gcTimer = setInterval(() => void sweepAbandonedRawObjects(), RAW_GC_INTERVAL_MS);
    gcTimer.unref?.();
    await Promise.all(Array.from({ length: WORKER_CONCURRENCY }, (_, idx) => runWorkerSlot(idx + 1)));
    clearInterval(presenceTimer);
    clearInterval(gcTimer);
}

process.on('SIGINT', () => {
    shuttingDown = true;
    const check = setInterval(() => {
        if (activeJobs <= 0) {
            clearInterval(check);
            process.exit(0);
        }
    }, 500);
});
process.on('SIGTERM', () => {
    shuttingDown = true;
    const check = setInterval(() => {
        if (activeJobs <= 0) {
            clearInterval(check);
            process.exit(0);
        }
    }, 500);
});

if (require.main === module) {
    void main();
}

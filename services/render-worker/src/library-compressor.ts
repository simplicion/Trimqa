/**
 * Shared Library Media Compressor & Dual-Tier HLS Packager Worker.
 *
 * Claims `StudioMediaAsset` rows in `compressionStatus = 'queued'`, downloads `rawR2Key`,
 * enforces 300 MB & 5-minute limits, produces chunked fMP4 HLS (`360p` + `1080p` + `thumb.jpg`)
 * for videos and optimized WebP/M4A/PDF for images/audio/docs, deletes raw uncompressed objects
 * from Cloudflare R2 immediately, and marks assets `ready` with exact byte savings.
 */
import fs from 'fs';
import os from 'os';
import path from 'path';
import {
    MAX_LIBRARY_FILE_BYTES,
    MediaLimitError,
    type ProcessedMediaResult,
    processMediaForLibrary,
} from '../../../packages/domains/social-media/src/media-pipeline';
import {
    deleteArtifactFromR2,
    downloadArtifactFromR2,
    uploadArtifactToR2,
    uploadDirectoryToR2Prefix,
} from './r2-uploader';

const POLL_MS = Number(process.env.LIBRARY_COMPRESS_POLL_MS || 4000);
const STALE_PROCESSING_MS = 10 * 60 * 1000;

export interface LegacyCompressOutput {
    finalPath: string;
    finalExt: string;
    contentType: string;
    compressed: boolean;
}

export interface LibraryCompressorDeps {
    db: any;
    redis?: any;
    concurrency?: number;
    download?: (key: string, destPath: string) => Promise<void>;
    upload?: (filePath: string, key: string, contentType: string) => Promise<{ key: string; url: string; sizeBytes: number }>;
    uploadDir?: (
        localDir: string,
        prefix: string,
        concurrency?: number
    ) => Promise<{ uploadedCount: number; totalBytes: number; uploadedKeys: string[]; baseUrl: string }>;
    del?: (key: string) => Promise<void>;
    compress?: (params: {
        inputPath: string;
        workDir: string;
        type: string;
        filename: string;
        concurrency?: number;
    }) => Promise<ProcessedMediaResult | LegacyCompressOutput>;
    notify?: (params: {
        userId: string;
        projectId: string | null;
        assetId: string;
        status: 'ready' | 'failed';
        title: string;
        message: string;
    }) => Promise<void>;
}

function formatBytesCompact(bytes: number): string {
    if (bytes <= 0) return '0 B';
    if (bytes < 1024 * 1024) return `${(bytes / 1024).toFixed(0)} KB`;
    return `${(bytes / (1024 * 1024)).toFixed(1)} MB`;
}

export async function processLibraryAssetById(
    assetId: string | null,
    deps: LibraryCompressorDeps
): Promise<boolean> {
    const db = deps.db;
    const downloadFn = deps.download ?? downloadArtifactFromR2;
    const uploadFn = deps.upload ?? uploadArtifactToR2;
    const uploadDirFn = deps.uploadDir ?? uploadDirectoryToR2Prefix;
    const delFn = deps.del ?? deleteArtifactFromR2;
    const compressFn = deps.compress ?? processMediaForLibrary;

    // Recover any stale processing/compressing row older than 10 min
    const staleCutoff = new Date(Date.now() - STALE_PROCESSING_MS);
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

    let redisLockAcquired = false;
    const lockKey = `trimqa:library:lock:${candidate.id}`;
    if (deps.redis && deps.redis.status === 'ready') {
        const res = await deps.redis.set(lockKey, '1', 'EX', 360, 'NX').catch(() => null);
        if (res !== 'OK') return false;
        redisLockAcquired = true;
    }

    const claimed = await db.studioMediaAsset.updateMany({
        where: { id: candidate.id, compressionStatus: { in: ['media_queued', 'queued'] } },
        data: { compressionStatus: 'processing' },
    });
    if (!claimed.count) {
        if (redisLockAcquired) await deps.redis.del(lockKey).catch(() => {});
        return !assetId;
    }

    const workDir = await fs.promises.mkdtemp(path.join(os.tmpdir(), 'trimqa-lib-comp-'));
    const rawKey = String(candidate.rawR2Key || '');
    try {
        const rawFilename = path.basename(rawKey) || `${candidate.id}.bin`;
        const localRaw = path.join(workDir, rawFilename);
        await downloadFn(rawKey, localRaw);

        const localStat = await fs.promises.stat(localRaw);
        if (localStat.size > MAX_LIBRARY_FILE_BYTES) {
            throw new MediaLimitError('MEDIA_TOO_LARGE', 'File exceeds the 300 MB maximum limit.');
        }

        const chunkWorkers = deps.concurrency ?? Math.max(1, Number(process.env.MEDIA_CHUNK_CONCURRENCY || (os.cpus().length >= 8 ? 3 : 2)));
        const out = await compressFn({
            inputPath: localRaw,
            workDir,
            type: String(candidate.type || 'document'),
            filename: rawFilename,
            concurrency: chunkWorkers,
        });

        // Normalize legacy `{ finalPath, finalExt, contentType, compressed }` test mocks
        const rawBytes = Number(candidate.rawSizeBytes || candidate.fileSizeBytes || localStat.size || 0);

        if ('kind' in out && out.kind === 'hls') {
            const hlsPrefix = `library-media/${candidate.userId}/${candidate.id}/hls`;
            const uploadedDir = await uploadDirFn(out.hlsDir, hlsPrefix, 8);
            const masterKey = `${hlsPrefix}/${out.masterFilename}`;
            const masterUrl = `${uploadedDir.baseUrl.replace(/\/+$/, '')}/${out.masterFilename}`;
            const hasThumb = Boolean(out.thumbPath && fs.existsSync(out.thumbPath));
            const thumbKey = hasThumb ? `${hlsPrefix}/thumb.jpg` : null;
            const thumbUrl = thumbKey ? `${uploadedDir.baseUrl.replace(/\/+$/, '')}/thumb.jpg` : null;

            if (rawKey) {
                await delFn(rawKey).catch((err) => {
                    console.warn(`[library-compressor] Failed to delete raw R2 key ${rawKey}:`, err?.message || err);
                });
            }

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
                    durationMs: out.durationMs > 0 ? out.durationMs : candidate.durationMs,
                    mimeType: out.contentType,
                    mediaMetadata: {
                        format: 'hls_fmp4',
                        variants: out.variants,
                        width: out.width,
                        height: out.height,
                        fps: out.fps,
                        segmentCount: out.segmentCount,
                        processingMs: out.processingMs,
                    },
                    compressionStatus: 'ready',
                    compressionError: null,
                },
            });

            const pct = rawBytes > 0 ? Math.max(0, Math.round((1 - uploadedDir.totalBytes / rawBytes) * 100)) : 0;
            console.log(
                `[library-compressor] HLS ready ${candidate.id} (${out.variants.join('+')}): raw=${rawBytes} -> final=${uploadedDir.totalBytes} (-${pct}%) in ${out.processingMs}ms`
            );
            if (deps.notify) {
                await deps
                    .notify({
                        userId: candidate.userId,
                        projectId: candidate.projectId ?? null,
                        assetId: candidate.id,
                        status: 'ready',
                        title: 'Media Ready in Library',
                        message: `${candidate.name}: ${formatBytesCompact(rawBytes)} → ${formatBytesCompact(uploadedDir.totalBytes)}${pct > 0 ? ` (${pct}% smaller)` : ''}`,
                    })
                    .catch(() => {});
            }
        } else {
            const single = out as LegacyCompressOutput | Extract<ProcessedMediaResult, { kind: 'single' }>;
            const baseNoExt = rawFilename.replace(/\.[^.]+$/, '') || candidate.id;
            const destKey = `library-media/${candidate.userId}/${candidate.id}/${baseNoExt}${single.finalExt}`;
            const uploaded = await uploadFn(single.finalPath, destKey, single.contentType);

            if (rawKey && rawKey !== uploaded.key) {
                await delFn(rawKey).catch((err) => {
                    console.warn(`[library-compressor] Failed to delete raw R2 key ${rawKey}:`, err?.message || err);
                });
            }

            const finalBytes = Number(uploaded.sizeBytes || (single as any).finalBytes || 0);
            const durMs = 'durationMs' in single && single.durationMs > 0 ? single.durationMs : candidate.durationMs;
            await db.studioMediaAsset.update({
                where: { id: candidate.id },
                data: {
                    r2Key: uploaded.key,
                    r2Url: uploaded.url,
                    rawR2Key: null,
                    rawSizeBytes: BigInt(Math.max(0, rawBytes)),
                    compressedSizeBytes: BigInt(finalBytes),
                    fileSizeBytes: BigInt(finalBytes),
                    durationMs: durMs,
                    mimeType: single.contentType,
                    mediaMetadata: {
                        format: 'single',
                        compressed: Boolean(single.compressed),
                    },
                    compressionStatus: 'ready',
                    compressionError: null,
                },
            });

            const pct = rawBytes > 0 ? Math.max(0, Math.round((1 - finalBytes / rawBytes) * 100)) : 0;
            console.log(
                `[library-compressor] Processed ${candidate.id} (${candidate.type}): raw=${rawBytes} -> final=${finalBytes} (-${pct}%)`
            );
            if (deps.notify) {
                await deps
                    .notify({
                        userId: candidate.userId,
                        projectId: candidate.projectId ?? null,
                        assetId: candidate.id,
                        status: 'ready',
                        title: 'Media Ready in Library',
                        message: `${candidate.name}: ${formatBytesCompact(rawBytes)} → ${formatBytesCompact(finalBytes)}${pct > 0 ? ` (${pct}% smaller)` : ''}`,
                    })
                    .catch(() => {});
            }
        }
    } catch (err: any) {
        const msg = String(err?.message || err).slice(0, 400);
        console.error(`[library-compressor] Failed for ${candidate.id}: ${msg}`);

        // Always delete raw R2 object on hard validation errors (duration > 5 min / > 300 MB) or when fallback exists
        const isLimitRejection = err instanceof MediaLimitError || err?.name === 'MediaLimitError';
        const fallbackKey = candidate.r2Key ? String(candidate.r2Key) : null;
        if (isLimitRejection) {
            if (rawKey) await delFn(rawKey).catch(() => {});
            if (fallbackKey && fallbackKey !== rawKey) await delFn(fallbackKey).catch(() => {});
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
            if (deps.notify) {
                await deps
                    .notify({
                        userId: candidate.userId,
                        projectId: candidate.projectId ?? null,
                        assetId: candidate.id,
                        status: 'failed',
                        title: 'Media Processing Failed',
                        message: `${candidate.name}: ${msg}`,
                    })
                    .catch(() => {});
            }
        } else {
            if (rawKey && fallbackKey && rawKey !== fallbackKey) {
                await delFn(rawKey).catch(() => {});
            }
            const nextStatus = fallbackKey && !fallbackKey.startsWith('library-raw/') ? 'ready' : 'failed';
            await db.studioMediaAsset
                .update({
                    where: { id: candidate.id },
                    data: {
                        compressionStatus: nextStatus,
                        compressionError: msg,
                        ...(rawKey && fallbackKey && rawKey !== fallbackKey ? { rawR2Key: null } : {}),
                    },
                })
                .catch(() => {});
        }
    } finally {
        await fs.promises.rm(workDir, { recursive: true, force: true }).catch(() => {});
        if (redisLockAcquired) await deps.redis.del(lockKey).catch(() => {});
    }
    return true;
}

export async function processNextLibraryCompressionJob(deps: LibraryCompressorDeps): Promise<boolean> {
    return processLibraryAssetById(null, deps);
}

export function startLibraryCompressionWorker(db: any, opts?: { redis?: any; notify?: LibraryCompressorDeps['notify'] }): NodeJS.Timeout {
    let busy = false;
    return setInterval(() => {
        if (busy) return;
        busy = true;
        void (async () => {
            try {
                while (await processNextLibraryCompressionJob({ db, redis: opts?.redis, notify: opts?.notify })) {
                    // Drain queued assets cleanly
                }
            } catch (err: any) {
                console.warn('[library-compressor] loop error:', err?.message || err);
            } finally {
                busy = false;
            }
        })();
    }, POLL_MS);
}

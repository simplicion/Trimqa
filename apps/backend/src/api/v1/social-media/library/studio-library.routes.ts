import fs from 'fs';
import os from 'os';
import path from 'path';
import { Router, Request, Response } from 'express';
import { LIBRARY_PROCESS_QUEUE_KEY, StudioLibraryService, SocialDomainError } from '@workspace/social-media';
import { prisma, requestContext } from '@workspace/db';
import { resolveHttpProjectScope, sendRouteError } from '../route-errors';
import { LibraryUrlImportService } from '../../../../services/library/url-import.service';
import { redis } from '../../../../config/redis';
import {
    abortR2MultipartUpload,
    completeR2MultipartUpload,
    createR2PresignedPartUrl,
    createR2PresignedPutUrl,
    deleteObjectFromR2,
    deletePrefixFromR2,
    getR2ObjectStream,
    getR2PublicUrl,
    headR2Object,
    initR2MultipartUpload,
    isR2Configured,
    materializeHlsToMp4,
} from '../../../../services/storage/r2-storage';

/**
 * Studio library metadata + R2 cloud storage (strict 2 GB quota per account).
 */
const router = Router();
const MULTIPART_CHUNK_BYTES = 8 * 1024 * 1024;

function getUserId(req: Request): string {
    const id = requestContext.getStore()?.userId || (req as any).user?.id;
    if (!id) throw new SocialDomainError('UNAUTHENTICATED', 401, 'Authentication required');
    return String(id);
}

async function purgeR2KeysAndPrefixes(keys: string[], prefixes: string[] = []) {
    if ((!keys.length && !prefixes.length) || !isR2Configured()) return;
    await Promise.all([
        ...keys.map((k) => deleteObjectFromR2(k).catch(() => {})),
        ...prefixes.map((p) => deletePrefixFromR2(p).catch(() => {})),
    ]);
}

router.get('/storage', async (req: Request, res: Response) => {
    try {
        const usage = await StudioLibraryService.getStorageUsage(getUserId(req));
        res.json({ success: true, ...usage });
    } catch (error: any) {
        sendRouteError(res, error, 'library');
    }
});

router.post('/import-url', async (req: Request, res: Response) => {
    try {
        const userId = getUserId(req);
        const b = req.body || {};
        const projectId = await resolveHttpProjectScope(req, userId, { fromBody: true, requiredIfUserHasProjects: true });
        const job = await LibraryUrlImportService.startImport({
            userId,
            projectId,
            folderId: b.folderId ? String(b.folderId) : null,
            url: String(b.url || ''),
            extractAudio: Boolean(b.extractAudio),
        });
        res.status(202).json({ success: true, job });
    } catch (error: any) {
        sendRouteError(res, error, 'library.import-url');
    }
});

router.get('/import-url', async (req: Request, res: Response) => {
    try {
        const userId = getUserId(req);
        const projectId = await resolveHttpProjectScope(req, userId);
        const jobs = await LibraryUrlImportService.listJobs(userId, projectId);
        res.json({ success: true, jobs });
    } catch (error: any) {
        sendRouteError(res, error, 'library.import-url');
    }
});

router.get('/import-url/:jobId', async (req: Request, res: Response) => {
    try {
        const userId = getUserId(req);
        const projectId = await resolveHttpProjectScope(req, userId);
        const job = await LibraryUrlImportService.getJob(userId, String(req.params.jobId), projectId);
        res.json({ success: true, job });
    } catch (error: any) {
        sendRouteError(res, error, 'library.import-url');
    }
});

router.post('/uploads/multipart/start', async (req: Request, res: Response) => {
    try {
        const userId = getUserId(req);
        if (!isR2Configured()) {
            throw new SocialDomainError('STORAGE_UNAVAILABLE', 503, 'Cloud library storage is temporarily unavailable.');
        }
        const b = req.body || {};
        const projectId = await resolveHttpProjectScope(req, userId, { fromBody: true, requiredIfUserHasProjects: true });
        const sizeBytes = Number(b.sizeBytes || 0);
        const requestedChunk = Number(b.partSizeBytes || MULTIPART_CHUNK_BYTES);
        const partSizeBytes = Math.min(
            64 * 1024 * 1024,
            Math.max(5 * 1024 * 1024, Number.isFinite(requestedChunk) ? Math.round(requestedChunk) : MULTIPART_CHUNK_BYTES),
        );

        const reserved = await StudioLibraryService.reserveCloudUpload(userId, {
            assetId: b.assetId ? String(b.assetId) : undefined,
            projectId,
            folderId: b.folderId ? String(b.folderId) : null,
            name: b.name ? String(b.name) : undefined,
            filename: String(b.filename || ''),
            mimeType: b.mimeType ? String(b.mimeType) : undefined,
            sizeBytes,
            durationMs: b.durationMs != null ? Number(b.durationMs) : 0,
            deviceId: b.deviceId ? String(b.deviceId) : null,
            pieceId: b.pieceId ? String(b.pieceId) : null,
            takeIndex: b.takeIndex != null ? Number(b.takeIndex) : null,
            tags: Array.isArray(b.tags) ? b.tags : undefined,
        });

        const partCount = Math.max(1, Math.ceil(sizeBytes / partSizeBytes));
        const init = await initR2MultipartUpload(reserved.rawR2Key, reserved.mimeType);
        const parts = Array.from({ length: partCount }, (_, idx) =>
            createR2PresignedPartUrl(init.key, init.uploadId, idx + 1, 3600),
        );
        const putFallback = createR2PresignedPutUrl(init.key, 3600);

        res.status(201).json({
            success: true,
            asset: reserved.asset,
            key: init.key,
            uploadId: init.uploadId,
            partSizeBytes,
            parts,
            putUrl: putFallback.uploadUrl,
            storage: reserved.usage,
        });
    } catch (error: any) {
        sendRouteError(res, error, 'library');
    }
});

router.post('/uploads/multipart/complete', async (req: Request, res: Response) => {
    try {
        const userId = getUserId(req);
        if (!isR2Configured()) {
            throw new SocialDomainError('STORAGE_UNAVAILABLE', 503, 'Cloud library storage is temporarily unavailable.');
        }
        const b = req.body || {};
        const assetId = String(b.assetId || '').trim();
        const key = String(b.key || '').trim();
        const uploadId = String(b.uploadId || '').trim();
        if (!key.startsWith(`library-raw/${userId}/`) || key.includes('..')) {
            throw new SocialDomainError('FORBIDDEN', 403, 'Invalid library storage key.');
        }
        const rawParts = Array.isArray(b.parts) ? (b.parts as Array<{ partNumber?: unknown; etag?: unknown }>) : [];
        const parts = rawParts
            .map((p) => ({ partNumber: Number(p?.partNumber || 0), etag: String(p?.etag || '').trim() }))
            .filter((p) => Number.isFinite(p.partNumber) && p.partNumber >= 1 && p.etag.length > 0);

        let publicUrl = getR2PublicUrl(key);
        if (uploadId && parts.length > 0) {
            const out = await completeR2MultipartUpload(key, uploadId, parts);
            publicUrl = out.publicUrl;
        }
        const head = await headR2Object(key).catch(() => null);
        if (!head) {
            throw new SocialDomainError('UPLOAD_NOT_FOUND', 404, 'Uploaded file was not found in cloud storage.');
        }
        const projectId = await resolveHttpProjectScope(req, userId, { fromBody: true });
        let done: Awaited<ReturnType<typeof StudioLibraryService.markCloudUploadComplete>>;
        try {
            done = await StudioLibraryService.markCloudUploadComplete(userId, {
                assetId,
                rawKey: key,
                publicUrl,
                sizeBytes: b.sizeBytes != null ? Number(b.sizeBytes) : undefined,
                verifiedSizeBytes: head.sizeBytes,
                ...(projectId ? { projectId } : {}),
            });
        } catch (err) {
            // If user lied about sizeBytes and exceeded file/account quota, delete the oversized R2 object immediately
            if (err instanceof SocialDomainError && (err.statusCode === 413 || err.code === 'FILE_TOO_LARGE' || err.code === 'STORAGE_QUOTA_EXCEEDED')) {
                await deleteObjectFromR2(key).catch(() => {});
            }
            throw err;
        }
        if (
            (done.asset?.compressionStatus === 'media_queued' || done.asset?.compressionStatus === 'queued') &&
            redis &&
            redis.status === 'ready'
        ) {
            await redis.lpush(LIBRARY_PROCESS_QUEUE_KEY, assetId).catch(() => {});
        }
        res.json({ success: true, asset: done.asset, storage: done.usage });
    } catch (error: any) {
        sendRouteError(res, error, 'library');
    }
});

router.post('/uploads/multipart/abort', async (req: Request, res: Response) => {
    try {
        const userId = getUserId(req);
        const b = req.body || {};
        const assetId = String(b.assetId || '').trim();
        const key = String(b.key || '').trim();
        const uploadId = String(b.uploadId || '').trim();
        if (key && (!key.startsWith(`library-raw/${userId}/`) || key.includes('..'))) {
            throw new SocialDomainError('FORBIDDEN', 403, 'Invalid library storage key.');
        }
        if (isR2Configured() && key && uploadId) {
            await abortR2MultipartUpload(key, uploadId).catch(() => {});
        }
        const aborted = assetId
            ? await StudioLibraryService.abortCloudUpload(userId, assetId)
            : {
                  usage: await StudioLibraryService.getStorageUsage(userId),
                  r2KeysToDelete: [] as string[],
                  r2PrefixesToDelete: [] as string[],
              };
        await purgeR2KeysAndPrefixes(aborted.r2KeysToDelete, aborted.r2PrefixesToDelete);
        res.json({ success: true, storage: aborted.usage });
    } catch (error: any) {
        sendRouteError(res, error, 'library');
    }
});

router.get('/assets/:id/download', async (req: Request, res: Response) => {
    try {
        const userId = getUserId(req);
        const assetId = String(req.params.id || '').trim();
        const projectId = await resolveHttpProjectScope(req, userId);
        const asset = await (prisma as any).studioMediaAsset.findFirst({
            where: { id: assetId, userId, deletedAt: null, ...(projectId ? { projectId } : {}) },
        });
        if (!asset) {
            throw new SocialDomainError('NOT_FOUND', 404, 'Library asset not found.');
        }
        if (asset.type !== 'note' && asset.compressionStatus !== 'ready') {
            throw new SocialDomainError(
                'MEDIA_STILL_PROCESSING',
                409,
                'Media is still processing. Please wait until processing finishes.'
            );
        }

        const key = String(asset.hlsMasterKey || asset.r2Key || '').trim();
        if (!key || !isR2Configured()) {
            throw new SocialDomainError('NOT_FOUND', 404, 'Processed media file is unavailable.');
        }

        if (key.endsWith('.m3u8')) {
            const tmpDir = await fs.promises.mkdtemp(path.join(os.tmpdir(), 'trimqa-dl-'));
            const mp4Path = path.join(tmpDir, `${assetId}.mp4`);
            try {
                await materializeHlsToMp4(key, mp4Path, ['1080p', '360p']);
                const stat = await fs.promises.stat(mp4Path);
                const cleanName = `${String(asset.name || assetId).replace(/[^a-zA-Z0-9._-]/g, '_').replace(/\.[^.]+$/, '')}.mp4`;
                res.setHeader('Content-Type', 'video/mp4');
                res.setHeader('Content-Length', String(stat.size));
                res.setHeader('Content-Disposition', `attachment; filename="${cleanName}"`);
                await new Promise<void>((resolve, reject) => {
                    const stream = fs.createReadStream(mp4Path);
                    stream.pipe(res);
                    res.on('finish', resolve);
                    stream.on('error', reject);
                });
            } finally {
                await fs.promises.rm(tmpDir, { recursive: true, force: true }).catch(() => {});
            }
            return;
        }

        const obj = await getR2ObjectStream(key);
        if (!obj.Body) throw new SocialDomainError('NOT_FOUND', 404, 'Media stream empty.');
        if (asset.mimeType) res.setHeader('Content-Type', String(asset.mimeType));
        if (obj.ContentLength) res.setHeader('Content-Length', String(obj.ContentLength));
        (obj.Body as NodeJS.ReadableStream).pipe(res);
    } catch (error: any) {
        if (!res.headersSent) sendRouteError(res, error, 'library.download');
    }
});

router.delete('/assets/:id', async (req: Request, res: Response) => {
    try {
        const userId = getUserId(req);
        const projectId = await resolveHttpProjectScope(req, userId);
        const out = await StudioLibraryService.softDeleteAsset(userId, String(req.params.id), projectId || undefined);
        await purgeR2KeysAndPrefixes(out.r2KeysToDelete, out.r2PrefixesToDelete);
        res.json({ success: true, deletedId: out.deletedId, storage: out.usage });
    } catch (error: any) {
        sendRouteError(res, error, 'library');
    }
});

router.get('/sync', async (req: Request, res: Response) => {
    try {
        const userId = getUserId(req);
        const projectId = await resolveHttpProjectScope(req, userId, { requiredIfUserHasProjects: true });
        const since = typeof req.query.since === 'string' ? req.query.since : null;
        res.json({ success: true, ...(await StudioLibraryService.pull(userId, { projectId, since })) });
    } catch (error: any) {
        sendRouteError(res, error, 'library');
    }
});

router.put('/sync', async (req: Request, res: Response) => {
    try {
        const userId = getUserId(req);
        const projectId = await resolveHttpProjectScope(req, userId, { fromBody: true, requiredIfUserHasProjects: true });
        const out = await StudioLibraryService.push(userId, { ...(req.body || {}), projectId });
        await purgeR2KeysAndPrefixes(out.r2KeysToDelete || [], (out as any).r2PrefixesToDelete || []);
        res.json({
            success: true,
            folders: out.folders,
            items: out.items,
            deleted: out.deleted,
            storage: out.storage,
        });
    } catch (error: any) {
        sendRouteError(res, error, 'library');
    }
});

export default router;

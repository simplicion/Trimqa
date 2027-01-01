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

router.get('/storage', async (_req: Request, res: Response) => {
    res.json({
        success: true,
        mode: 'local_only',
        quotaBytes: 0,
        usedBytes: 0,
        remainingBytes: 0,
        assetCount: 0,
    });
});

router.post('/resolve-url', async (req: Request, res: Response) => {
    try {
        getUserId(req);
        const b = req.body || {};
        const resolved = await LibraryUrlImportService.resolveUrlCandidates(
            String(b.url || ''),
            Boolean(b.extractAudio),
        );
        res.json({ success: true, ...resolved });
    } catch (error: any) {
        sendRouteError(res, error, 'library.resolve-url');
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

router.post('/uploads/multipart/start', async (_req: Request, res: Response) => {
    res.status(410).json({
        success: false,
        code: 'CLOUD_LIBRARY_RETIRED',
        message: 'Library files stay local on your device. Upload directly when submitting an AI Studio render or scheduling a post.',
    });
});

router.post('/uploads/multipart/complete', async (_req: Request, res: Response) => {
    res.status(410).json({
        success: false,
        code: 'CLOUD_LIBRARY_RETIRED',
        message: 'Library files stay local on your device. Upload directly when submitting an AI Studio render or scheduling a post.',
    });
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

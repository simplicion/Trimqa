/**
 * Run: npx tsx --test --test-force-exit apps/backend/src/api/v1/social-media/library/studio-library-cloud.test.ts
 */
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { setPublishingDb } from '../../../../../../../packages/domains/social-media/src/publishing/http';
import {
    LIBRARY_QUOTA_BYTES,
    MAX_SINGLE_LIBRARY_FILE_BYTES,
    StudioLibraryService,
} from '../../../../../../../packages/domains/social-media/src/studio-library.service';
import { LibraryUrlImportService } from '../../../../services/library/url-import.service';

function createFakeLibraryDb() {
    const assets: any[] = [];
    const folders: any[] = [];
    const projects: any[] = [
        { id: 'proj_1', userId: 'u_alice' },
        { id: 'proj_b', userId: 'u_bob' },
    ];

    const match = (row: any, where: any): boolean =>
        Object.entries(where || {}).every(([k, v]: [string, any]) => {
            if (k === 'NOT' && v && typeof v === 'object') return !match(row, v);
            if (v && typeof v === 'object' && 'not' in v) {
                return v.not === null ? row[k] != null : row[k] !== v.not;
            }
            if (v && typeof v === 'object' && 'in' in v) {
                return Array.isArray(v.in) && v.in.includes(row[k]);
            }
            if (v && typeof v === 'object' && 'lt' in v) {
                return new Date(row[k]).getTime() < new Date(v.lt).getTime();
            }
            return (row[k] ?? null) === v;
        });

    const db: any = {
        project: {
            findFirst: async ({ where }: any) => projects.find((p) => match(p, where)) ?? null,
        },
        studioMediaFolder: {
            findMany: async ({ where }: any) => folders.filter((f) => match(f, where)),
            findFirst: async ({ where }: any) => folders.find((f) => match(f, where)) ?? null,
            create: async ({ data }: any) => {
                const row = { ...data, createdAt: new Date(), updatedAt: new Date(), deletedAt: null };
                folders.push(row);
                return { ...row };
            },
            updateMany: async ({ where, data }: any) => {
                let count = 0;
                for (const f of folders) {
                    if (match(f, where)) {
                        Object.assign(f, data, { updatedAt: new Date() });
                        count++;
                    }
                }
                return { count };
            },
        },
        studioMediaAsset: {
            findMany: async ({ where }: any) => assets.filter((a) => match(a, where)),
            findFirst: async ({ where }: any) => assets.find((a) => match(a, where)) ?? null,
            create: async ({ data }: any) => {
                const row = { ...data, createdAt: new Date(), updatedAt: new Date(), deletedAt: null };
                assets.push(row);
                return { ...row };
            },
            update: async ({ where, data }: any) => {
                const idx = assets.findIndex((a) => match(a, where));
                if (idx < 0) throw new Error('Not found');
                assets[idx] = { ...assets[idx], ...data, updatedAt: new Date() };
                return { ...assets[idx] };
            },
            updateMany: async ({ where, data }: any) => {
                let count = 0;
                for (const a of assets) {
                    if (match(a, where)) {
                        Object.assign(a, data, { updatedAt: new Date() });
                        count++;
                    }
                }
                return { count };
            },
        },
    };
    return { db, assets, folders };
}

test('Library cloud storage enforces 300 MB single-file, 10-min duration & 2 GB quota caps and frees space on delete', async () => {
    const { db, assets } = createFakeLibraryDb();
    setPublishingDb(db);
    try {
        assert.equal(LIBRARY_QUOTA_BYTES, 2 * 1024 * 1024 * 1024);
        assert.equal(MAX_SINGLE_LIBRARY_FILE_BYTES, 300 * 1024 * 1024);

        // Over 300 MB -> 413 FILE_TOO_LARGE
        await assert.rejects(
            StudioLibraryService.reserveCloudUpload('u_alice', {
                assetId: 'clip_oversize',
                projectId: 'proj_1',
                filename: 'oversize.mp4',
                mimeType: 'video/mp4',
                sizeBytes: 301 * 1024 * 1024,
            }),
            (e: any) => e.code === 'FILE_TOO_LARGE' && e.statusCode === 413,
        );

        // Over 10 minutes -> 413 MEDIA_TOO_LONG
        await assert.rejects(
            StudioLibraryService.reserveCloudUpload('u_alice', {
                assetId: 'clip_toolong',
                projectId: 'proj_1',
                filename: 'toolong.mp4',
                mimeType: 'video/mp4',
                sizeBytes: 50 * 1024 * 1024,
                durationMs: 620 * 1000,
            }),
            (e: any) => e.code === 'MEDIA_TOO_LONG' && e.statusCode === 413,
        );

        // Reserve seven 280 MB clips -> first 7 = 1.96 GB fits; 8th exceeds 2 GB quota
        for (let i = 1; i <= 7; i++) {
            const res = await StudioLibraryService.reserveCloudUpload('u_alice', {
                assetId: `clip_${i}`,
                projectId: 'proj_1',
                filename: `clip_${i}.mp4`,
                mimeType: 'video/mp4',
                sizeBytes: 280 * 1024 * 1024,
                durationMs: 120 * 1000,
            });
            if (i === 1) {
                assert.equal(res.asset.compressionStatus, 'uploading');
                await StudioLibraryService.markCloudUploadComplete('u_alice', {
                    assetId: 'clip_1',
                    rawKey: res.rawR2Key,
                    publicUrl: `https://r2.example/${res.rawR2Key}`,
                });
            }
        }

        await assert.rejects(
            StudioLibraryService.reserveCloudUpload('u_alice', {
                assetId: 'clip_8',
                projectId: 'proj_1',
                filename: 'clip_8.mp4',
                mimeType: 'video/mp4',
                sizeBytes: 200 * 1024 * 1024,
            }),
            (e: any) => e.code === 'STORAGE_QUOTA_EXCEEDED' && e.statusCode === 413,
        );

        // Soft-deleting clip_1 reclaims 280 MB and returns both raw key & HLS prefix for purge
        const del = await StudioLibraryService.softDeleteAsset('u_alice', 'clip_1');
        assert.ok(del.r2PrefixesToDelete.includes('library-media/u_alice/clip_1/'));
        assert.equal(del.usage.usedBytes, 6 * 280 * 1024 * 1024);
        assert.ok(assets.find((a) => a.id === 'clip_1')?.deletedAt != null);

        // 8th upload now fits cleanly
        const r8 = await StudioLibraryService.reserveCloudUpload('u_alice', {
            assetId: 'clip_8',
            projectId: 'proj_1',
            filename: 'clip_8.mp4',
            mimeType: 'video/mp4',
            sizeBytes: 200 * 1024 * 1024,
        });
        assert.equal(r8.asset.id, 'clip_8');
    } finally {
        setPublishingDb(null);
    }
});

test('LibraryUrlImportService downloads multi-slide carousel + audio, compresses to R2 library-media, deletes raw, & sends notification', async () => {
    const { db } = createFakeLibraryDb();
    setPublishingDb(db);

    const uploadedKeys: string[] = [];
    const deletedKeys: string[] = [];
    const notifications: any[] = [];

    try {
        // 1) SSRF block on private IP / localhost
        await assert.rejects(
            () =>
                LibraryUrlImportService.startImport(
                    { userId: 'u_alice', projectId: 'proj_1', url: 'http://127.0.0.1/secret.mp4' },
                    { r2Configured: () => true },
                ),
            (err: any) => err?.code === 'INVALID_URL' && err?.statusCode === 400,
        );

        // 2) Carousel + video + audio import flow
        const deps = {
            db,
            r2Configured: () => true,
            resolveDownload: async ({ workDir }: any) => {
                const vid = path.join(workDir, 'slide_1.mp4');
                const img = path.join(workDir, 'slide_2.jpg');
                const aud = path.join(workDir, 'track_3.mp3');
                fs.writeFileSync(vid, Buffer.alloc(1200, 1));
                fs.writeFileSync(img, Buffer.alloc(900, 2));
                fs.writeFileSync(aud, Buffer.alloc(800, 3));
                return {
                    title: 'IG Carousel Drop',
                    items: [
                        { localPath: vid, filename: 'slide_1.mp4', type: 'video' as const, title: 'Slide 1' },
                        { localPath: img, filename: 'slide_2.jpg', type: 'image' as const, title: 'Slide 2' },
                        { localPath: aud, filename: 'track_3.mp3', type: 'audio' as const, title: 'Slide 3' },
                    ],
                };
            },
            compressAsset: async ({ inputPath, workDir, type }: any) => {
                const outExt = type === 'video' ? '.mp4' : type === 'image' ? '.webp' : '.m4a';
                const outPath = path.join(workDir, `compressed_${Math.random().toString(36).slice(2, 7)}${outExt}`);
                fs.writeFileSync(outPath, Buffer.alloc(300, 9));
                assert.equal(fs.existsSync(inputPath), true);
                return {
                    finalPath: outPath,
                    finalExt: outExt,
                    contentType: type === 'video' ? 'video/mp4' : type === 'image' ? 'image/webp' : 'audio/mp4',
                };
            },
            uploadToR2: async (filePath: string, key: string) => {
                assert.equal(fs.existsSync(filePath), true);
                assert.ok(key.startsWith('library-media/u_alice/'));
                uploadedKeys.push(key);
                return `https://cdn.example.com/${key}`;
            },
            deleteFromR2: async (key: string) => {
                deletedKeys.push(key);
            },
            notify: async (n: any) => {
                notifications.push(n);
            },
        };

        const queued = await LibraryUrlImportService.startImport(
            { userId: 'u_alice', projectId: 'proj_1', url: 'https://www.instagram.com/p/carousel123/' },
            deps,
        );
        assert.equal(queued.status, 'queued');

        const done = await LibraryUrlImportService.processJob(queued.id, deps);
        assert.equal(done.status, 'completed');
        assert.equal(done.progress, 100);
        assert.deepEqual(done.counts, { videos: 1, audios: 1, images: 1, documents: 0 });
        assert.equal(uploadedKeys.length, 3);
        assert.equal(deletedKeys.length, 3);
        assert.equal(done.importedAssets.every((a) => a.compressionStatus === 'ready' && a.rawR2Key === null), true);
        assert.equal(notifications.length, 1);
        assert.match(notifications[0].body, /1 video, 1 photo, 1 audio/);

        const pull = await StudioLibraryService.pull('u_alice', { projectId: 'proj_1' });
        assert.equal(pull.items.length, 3);
        assert.equal(pull.storage.usedBytes, 900);

        // 3) IDOR guard: u_alice cannot import into u_bob's project (proj_b) or foreign folder
        await assert.rejects(
            () =>
                LibraryUrlImportService.startImport(
                    { userId: 'u_alice', projectId: 'proj_b', url: 'https://www.instagram.com/p/abc/' },
                    deps,
                ),
            (err: any) => err?.code === 'NOT_FOUND' && err?.statusCode === 404,
        );

        // 4) Failure path sends notification cleanly
        const failNotifications: any[] = [];
        const failJob = await LibraryUrlImportService.startImport(
            { userId: 'u_alice', projectId: 'proj_1', url: 'https://www.instagram.com/p/private_post/' },
            {
                ...deps,
                resolveDownload: async () => {
                    throw new Error('Post is private');
                },
                notify: async (n: any) => {
                    failNotifications.push(n);
                },
            },
        );
        const failDone = await LibraryUrlImportService.processJob(failJob.id, {
            ...deps,
            resolveDownload: async () => {
                throw new Error('Post is private');
            },
            notify: async (n: any) => {
                failNotifications.push(n);
            },
        });
        assert.equal(failDone.status, 'failed');
        assert.equal(failNotifications.length, 1);
        assert.match(failNotifications[0].title, /failed/i);

        // 4b) DATACENTER_BOT_BLOCK errorCode propagates and suppresses premature failure notification for device handoff
        const botBlockNotifications: any[] = [];
        const botJob = await LibraryUrlImportService.startImport(
            { userId: 'u_alice', projectId: 'proj_1', url: 'https://youtube.com/shorts/HMs_b25bDbg' },
            {
                ...deps,
                resolveDownload: async () => {
                    const err: any = new Error('Server IP requires YouTube verification — retrying directly via device connection.');
                    err.errorCode = 'DATACENTER_BOT_BLOCK';
                    throw err;
                },
                notify: async (n: any) => {
                    botBlockNotifications.push(n);
                },
            },
        );
        const botDone = await LibraryUrlImportService.processJob(botJob.id, {
            ...deps,
            resolveDownload: async () => {
                const err: any = new Error('Server IP requires YouTube verification — retrying directly via device connection.');
                err.errorCode = 'DATACENTER_BOT_BLOCK';
                throw err;
            },
            notify: async (n: any) => {
                botBlockNotifications.push(n);
            },
        });
        assert.equal(botDone.status, 'failed');
        assert.equal(botDone.errorCode, 'DATACENTER_BOT_BLOCK');
        assert.equal(botBlockNotifications.length, 0);

        // 5) Cross-user getJob isolation
        await assert.rejects(
            () => LibraryUrlImportService.getJob('u_bob', queued.id),
            (err: any) => err?.code === 'NOT_FOUND' && err?.statusCode === 404,
        );

        // 6) Quota full guard blocks startImport with 413 STORAGE_QUOTA_EXCEEDED
        await db.studioMediaAsset.create({
            data: {
                id: 'lib_full_blocker',
                userId: 'u_alice',
                projectId: 'proj_1',
                name: 'huge.mp4',
                type: 'video',
                r2Key: 'library-media/u_alice/lib_full_blocker/huge.mp4',
                fileSizeBytes: BigInt(LIBRARY_QUOTA_BYTES),
                compressionStatus: 'ready',
            },
        });
        await assert.rejects(
            () =>
                LibraryUrlImportService.startImport(
                    { userId: 'u_alice', projectId: 'proj_1', url: 'https://www.youtube.com/watch?v=dQw4w9WgXcQ' },
                    deps,
                ),
            (err: any) => err?.code === 'STORAGE_QUOTA_EXCEEDED' && err?.statusCode === 413,
        );
    } finally {
        setPublishingDb(null);
    }
});

test('HTTP /library/sync enforces required projectId, strict multi-project isolation, and blocks duplicate Required Assets', async () => {
    const express = (await import('express')).default;
    const http = await import('node:http');
    const { prisma } = await import('@workspace/db');
    const studioLibraryRoutes = (await import('./studio-library.routes')).default;

    const { db } = createFakeLibraryDb();
    // Add second project for u_alice under prisma.project
    const aliceProjects = [
        { id: 'proj_1', userId: 'u_alice', deletedAt: null },
        { id: 'proj_2', userId: 'u_alice', deletedAt: null },
    ];
    const origProject = (prisma as any).project;
    (prisma as any).project = {
        findFirst: async ({ where }: any) => {
            if (where?.id) {
                return aliceProjects.find((p) => p.id === where.id && p.userId === where.userId && p.deletedAt == null) ?? null;
            }
            return aliceProjects.find((p) => p.userId === where?.userId && p.deletedAt == null) ?? null;
        },
    };
    db.project = (prisma as any).project;
    setPublishingDb(db);

    const app = express();
    app.use(express.json());
    app.use(
        '/api/v1/social-media/library',
        (req: any, _res: any, next: any) => {
            req.user = { id: 'u_alice' };
            next();
        },
        studioLibraryRoutes,
    );

    const server = await new Promise<import('node:http').Server>((resolve) => {
        const s = http.createServer(app);
        s.listen(0, '127.0.0.1', () => resolve(s));
    });
    const addr = server.address() as import('node:net').AddressInfo;
    const base = `http://127.0.0.1:${addr.port}/api/v1/social-media/library`;

    try {
        // 1. Missing projectId when user owns projects -> 400 PROJECT_ID_REQUIRED (never dumps all projects!)
        const missingPull = await fetch(`${base}/sync`);
        assert.equal(missingPull.status, 400);
        const missingPullJson: any = await missingPull.json();
        assert.equal(missingPullJson.code, 'PROJECT_ID_REQUIRED');

        const missingPush = await fetch(`${base}/sync`, {
            method: 'PUT',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({ folders: [{ id: 'f_orphan', name: 'Leak' }] }),
        });
        assert.equal(missingPush.status, 400);

        // 2. Push custom folder into proj_1 and pull proj_1 -> gets Required Assets + Shoot 12/29
        const p1Push = await fetch(`${base}/sync`, {
            method: 'PUT',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({
                projectId: 'proj_1',
                folders: [{ id: 'f_shoot_1', name: 'Shoot · 12/29' }],
            }),
        });
        assert.equal(p1Push.status, 200);
        const p1Pull: any = await (await fetch(`${base}/sync?projectId=proj_1`)).json();
        assert.equal(p1Pull.folders.length, 2);

        // 3. Pull proj_2 -> gets ONLY proj_2's own single Required Assets folder, zero proj_1 folders!
        const p2Pull: any = await (await fetch(`${base}/sync?projectId=proj_2`)).json();
        assert.equal(p2Pull.folders.length, 1);
        assert.equal(p2Pull.folders[0].name, 'Required Assets');
        assert.equal(p2Pull.folders[0].projectId, 'proj_2');

        // 4. Attempting to push proj_1's folder into proj_2 -> 409 CROSS_PROJECT_CONFLICT
        const p1Req = p1Pull.folders.find((f: any) => f.name === 'Required Assets');
        const crossReq = await fetch(`${base}/sync`, {
            method: 'PUT',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({ projectId: 'proj_2', folders: [{ id: p1Req.id, name: 'Required Assets' }] }),
        });
        assert.equal(crossReq.status, 409);

        // 5. Foreign projectId -> 404 PROJECT_NOT_FOUND
        const foreignPull = await fetch(`${base}/sync?projectId=proj_foreign`);
        assert.equal(foreignPull.status, 404);
    } finally {
        await new Promise<void>((resolve) => server.close(() => resolve()));
        const { redis } = await import('../../../../config/redis');
        redis?.disconnect?.();
        await prisma.$disconnect().catch(() => {});
        (prisma as any).project = origProject;
        setPublishingDb(null);
    }
});

test('reserveCloudUpload preserves pieceId, takeIndex, and strips local-only tag when uploading a teleprompter clip', async () => {
    const { db, folders, assets } = createFakeLibraryDb();
    folders.push({ id: 'f_shoot', userId: 'u_alice', projectId: null, name: 'Teleprompter Takes', deletedAt: null });
    setPublishingDb(db);
    try {
        const res = await StudioLibraryService.reserveCloudUpload('u_alice', {
            assetId: 'clip-uuid-1234',
            folderId: 'f_shoot',
            name: 'Clip 1 (00:14)',
            filename: 'Clip 1 (00:14).mp4',
            mimeType: 'video/mp4',
            sizeBytes: 12 * 1024 * 1024,
            durationMs: 14000,
            pieceId: 'piece_99',
            takeIndex: 2,
            tags: ['take-2', 'teleprompter', 'local-only'],
        });
        assert.equal(res.asset.id, 'clip-uuid-1234');
        assert.equal(res.asset.name, 'Clip 1 (00:14)');
        assert.equal(res.asset.pieceId, 'piece_99');
        assert.equal(res.asset.takeIndex, 2);
        assert.deepEqual(res.asset.tags, ['take-2', 'teleprompter', 'cloud-library']);
        assert.equal(assets[0].rawR2Key, 'library-raw/u_alice/clip-uuid-1234/Clip_1__00_14_.mp4');
    } finally {
        setPublishingDb(null);
    }
});

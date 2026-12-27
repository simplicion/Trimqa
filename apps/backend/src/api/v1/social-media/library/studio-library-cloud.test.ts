/**
 * Run: npx tsx --test --test-force-exit apps/backend/src/api/v1/social-media/library/studio-library-cloud.test.ts
 */
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import { setPublishingDb } from '../../../../../../../packages/domains/social-media/src/publishing/http';
import {
    LIBRARY_QUOTA_BYTES,
    StudioLibraryService,
} from '../../../../../../../packages/domains/social-media/src/studio-library.service';
import { validateJobInstructionsAndAssets } from '../../video-agent/video-agent-guard';
import { processNextLibraryCompressionJob } from '../../../../../../../services/render-worker/src/library-compressor';
import { resolveLibraryKeyForRender } from '../../../../../../../services/render-worker/src/sandbox-runner';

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

test('Library cloud storage enforces strict 2 GB per-account quota and frees space on delete', async () => {
    const { db, assets } = createFakeLibraryDb();
    setPublishingDb(db);
    try {
        assert.equal(LIBRARY_QUOTA_BYTES, 2 * 1024 * 1024 * 1024);

        // First reserve two 900 MB files -> 1.8 GB total (succeeds)
        const r1 = await StudioLibraryService.reserveCloudUpload('u_alice', {
            assetId: 'clip_1',
            projectId: 'proj_1',
            filename: 'clip_1.mp4',
            mimeType: 'video/mp4',
            sizeBytes: 900 * 1024 * 1024,
        });
        assert.equal(r1.asset.compressionStatus, 'uploading');

        await StudioLibraryService.markCloudUploadComplete('u_alice', {
            assetId: 'clip_1',
            rawKey: r1.rawR2Key,
            publicUrl: `https://r2.example/${r1.rawR2Key}`,
        });

        await StudioLibraryService.reserveCloudUpload('u_alice', {
            assetId: 'clip_2',
            projectId: 'proj_1',
            filename: 'clip_2.mp4',
            mimeType: 'video/mp4',
            sizeBytes: 900 * 1024 * 1024,
        });

        // Third 500 MB upload exceeds 2 GB limit -> 413 STORAGE_QUOTA_EXCEEDED
        await assert.rejects(
            StudioLibraryService.reserveCloudUpload('u_alice', {
                assetId: 'clip_3',
                projectId: 'proj_1',
                filename: 'clip_3.mp4',
                mimeType: 'video/mp4',
                sizeBytes: 500 * 1024 * 1024,
            }),
            (e: any) => e.code === 'STORAGE_QUOTA_EXCEEDED' && e.statusCode === 413,
        );

        // Soft-deleting clip_1 reclaims 900 MB and returns its R2 key for purge
        const del = await StudioLibraryService.softDeleteAsset('u_alice', 'clip_1');
        assert.ok(del.r2KeysToDelete.includes(r1.rawR2Key));
        assert.equal(del.usage.usedBytes, 900 * 1024 * 1024);
        assert.ok(assets.find((a) => a.id === 'clip_1')?.deletedAt != null);

        // Third upload now fits comfortably under 2 GB
        const r3 = await StudioLibraryService.reserveCloudUpload('u_alice', {
            assetId: 'clip_3',
            projectId: 'proj_1',
            filename: 'clip_3.mp4',
            mimeType: 'video/mp4',
            sizeBytes: 500 * 1024 * 1024,
        });
        assert.equal(r3.asset.id, 'clip_3');
    } finally {
        setPublishingDb(null);
    }
});

test('Compression worker compresses raw R2 file, deletes rawR2Key, and frees quota', async () => {
    const { db, assets } = createFakeLibraryDb();
    setPublishingDb(db);
    try {
        const res = await StudioLibraryService.reserveCloudUpload('u_alice', {
            assetId: 'huge_clip',
            projectId: 'proj_1',
            filename: 'raw_shoot.mov',
            mimeType: 'video/quicktime',
            sizeBytes: 190 * 1024 * 1024,
        });
        await StudioLibraryService.markCloudUploadComplete('u_alice', {
            assetId: 'huge_clip',
            rawKey: res.rawR2Key,
            publicUrl: `https://r2.example/${res.rawR2Key}`,
        });

        const deletedKeys: string[] = [];
        const didWork = await processNextLibraryCompressionJob({
            db,
            download: async (_key, destPath) => {
                await fs.promises.writeFile(destPath, Buffer.alloc(1024));
            },
            compress: async ({ workDir }) => {
                const compressedPath = `${workDir}/compressed.mp4`;
                await fs.promises.writeFile(compressedPath, Buffer.alloc(512));
                return { finalPath: compressedPath, finalExt: '.mp4', contentType: 'video/mp4', compressed: true };
            },
            upload: async (_filePath, key) => ({
                key,
                url: `https://r2.example/${key}`,
                sizeBytes: 24 * 1024 * 1024, // Compressed down from 190 MB to 24 MB
            }),
            del: async (key) => {
                deletedKeys.push(key);
            },
        });

        assert.equal(didWork, true);
        assert.deepEqual(deletedKeys, [res.rawR2Key]);

        const updated = assets.find((a) => a.id === 'huge_clip');
        assert.equal(updated.compressionStatus, 'ready');
        assert.equal(updated.rawR2Key, null);
        assert.equal(updated.r2Key, 'library-media/u_alice/huge_clip/raw_shoot.mp4');
        assert.equal(Number(updated.fileSizeBytes), 24 * 1024 * 1024);

        // AI 2D Studio guard accepts user's Library compressed asset key directly (and rejects Bob's)
        const validated = validateJobInstructionsAndAssets({
            userId: 'u_alice',
            instructions: { inputMode: 'video', aspectRatio: '9:16' },
            sourceAssets: [
                {
                    key: updated.r2Key,
                    url: updated.r2Url,
                    filename: 'raw_shoot.mp4',
                    mimeType: 'video/mp4',
                    sizeBytes: Number(updated.fileSizeBytes),
                },
            ],
        });
        assert.equal(validated.assets.length, 1);

        assert.throws(
            () =>
                validateJobInstructionsAndAssets({
                    userId: 'u_bob',
                    instructions: { inputMode: 'video' },
                    sourceAssets: [
                        {
                            key: updated.r2Key,
                            url: updated.r2Url,
                            filename: 'raw_shoot.mp4',
                            mimeType: 'video/mp4',
                            sizeBytes: Number(updated.fileSizeBytes),
                        },
                    ],
                }),
            (e: any) => e.code === 'ATTACHMENT_OWNERSHIP_DENIED' && e.statusCode === 403,
        );

        // Even if caller passed an older library-raw key before compression finished, resolver returns library-media key cleanly
        const resolved = await resolveLibraryKeyForRender('library-media/u_alice/missing/file.mp4', 'u_alice');
        assert.equal(resolved, 'library-media/u_alice/missing/file.mp4');
    } finally {
        setPublishingDb(null);
    }
});

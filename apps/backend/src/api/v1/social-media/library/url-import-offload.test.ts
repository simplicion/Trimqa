import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import test from 'node:test';
import { registerSharedCacheAdapter } from '../../../../../../../packages/db/src';
import { LIBRARY_URL_IMPORT_QUEUE_KEY } from '../../../../../../../packages/domains/social-media/src/media-pipeline';
import { redis } from '../../../../config/redis';
import { LibraryUrlImportService } from '../../../../services/library/url-import.service';

test('LibraryUrlImportService tracks active slots in Redis and offloads queued jobs to worker', async () => {
    const prevEnv = process.env.URL_IMPORT_OFFLOAD_TO_WORKER;
    process.env.URL_IMPORT_OFFLOAD_TO_WORKER = 'true';

    const kv = new Map<string, string>();
    const hashes = new Map<string, Map<string, string>>();
    const zsets = new Map<string, Map<string, number>>();
    const lists = new Map<string, string[]>();

    const r = redis as any;
    const orig = {
        status: r.status,
        set: r.set,
        get: r.get,
        zadd: r.zadd,
        expire: r.expire,
        rpush: r.rpush,
        hdel: r.hdel,
        eval: r.eval,
    };

    try {
        r.status = 'ready';
        r.set = async (k: string, v: string) => {
            kv.set(k, v);
            return 'OK';
        };
        r.get = async (k: string) => kv.get(k) ?? null;
        r.zadd = async (k: string, score: number, member: string) => {
            const z = zsets.get(k) ?? new Map<string, number>();
            z.set(member, score);
            zsets.set(k, z);
            return 1;
        };
        r.expire = async () => 1;
        r.rpush = async (k: string, val: string) => {
            const arr = lists.get(k) ?? [];
            arr.push(val);
            lists.set(k, arr);
            return arr.length;
        };
        r.hdel = async (k: string, field: string) => {
            return hashes.get(k)?.delete(field) ? 1 : 0;
        };
        r.eval = async (_script: string, _numKeys: number, ...args: any[]) => {
            const key = String(args[0]);
            const jobId = String(args[1]);
            const nowMs = Number(args[2]);
            const staleMs = Number(args[3]);
            const maxSlots = Number(args[4]);
            const bucket = hashes.get(key) ?? new Map<string, string>();
            for (const [fid, ts] of bucket.entries()) {
                if (nowMs - Number(ts) > staleMs) bucket.delete(fid);
            }
            if (bucket.size >= maxSlots) return 0;
            bucket.set(jobId, String(nowMs));
            hashes.set(key, bucket);
            return 1;
        };

        registerSharedCacheAdapter({
            isReady: () => true,
            get: async (k) => kv.get(k) ?? null,
            setEx: async (k, v) => {
                kv.set(k, v);
            },
            del: async (...keys) => {
                for (const k of keys) kv.delete(k);
            },
            incrEx: async () => 1,
            setNxEx: async () => true,
        });

        const fakeDb = {
            project: {
                findFirst: async () => ({ id: 'proj_offload', deletedAt: null }),
            },
            studioMediaFolder: {
                findFirst: async () => null,
            },
            studioMediaAsset: {
                aggregate: async () => ({ _sum: { fileSizeBytes: 0, rawSizeBytes: 0 }, _count: { id: 0 } }),
                findMany: async () => [],
                create: async ({ data }: any) => ({ ...data }),
            },
        };

        const createdIds: string[] = [];
        for (let i = 0; i < 3; i++) {
            const job = await LibraryUrlImportService.startImport(
                {
                    userId: 'u_offload_1',
                    projectId: 'proj_offload',
                    url: `https://example.com/clip-${i}`,
                },
                { db: fakeDb, r2Configured: () => true },
            );
            createdIds.push(job.id);
        }

        // Queue received all 3 offloaded job IDs across workers
        assert.deepEqual(lists.get(LIBRARY_URL_IMPORT_QUEUE_KEY), createdIds);

        // 4th concurrent request is rejected by the cluster-wide atomic Lua slot counter (429)
        await assert.rejects(
            () =>
                LibraryUrlImportService.startImport(
                    {
                        userId: 'u_offload_1',
                        projectId: 'proj_offload',
                        url: 'https://example.com/clip-4',
                    },
                    { db: fakeDb, r2Configured: () => true },
                ),
            (err: any) => err?.code === 'TOO_MANY_IMPORTS' && err?.statusCode === 429,
        );

        // Simulate worker node claiming job 1 cleanly from Redis, then verify a 4th slot opens
        let calledUpload = false;
        const ran = await LibraryUrlImportService.processQueuedJobById(createdIds[0], {
            db: fakeDb,
            r2Configured: () => true,
            resolveDownload: async ({ workDir }) => {
                const p = path.join(workDir, 'sample.webp');
                fs.writeFileSync(p, Buffer.from([0x52, 0x49, 0x46, 0x46, 0, 0, 0, 0, 0x57, 0x45, 0x42, 0x50]));
                return {
                    title: 'Sample',
                    items: [{ localPath: p, filename: 'sample.webp', type: 'image', title: 'Sample' }],
                };
            },
            compressAsset: async ({ inputPath }) => ({
                finalPath: inputPath,
                finalExt: '.webp',
                contentType: 'image/webp',
            }),
            uploadToR2: async (_p, key) => {
                calledUpload = true;
                return `https://cdn.example/${key}`;
            },
            deleteFromR2: async () => {},
            notify: async () => {},
        });
        assert.equal(ran, true);
        assert.equal(calledUpload, true);

        const jobAfter = await LibraryUrlImportService.getJob('u_offload_1', createdIds[0], 'proj_offload');
        assert.equal(jobAfter.status, 'completed');

        // Releasing slot 0 allows another import
        const fourth = await LibraryUrlImportService.startImport(
            {
                userId: 'u_offload_1',
                projectId: 'proj_offload',
                url: 'https://example.com/clip-after-release',
            },
            { db: fakeDb, r2Configured: () => true },
        );
        assert.equal(fourth.status, 'queued');
    } finally {
        process.env.URL_IMPORT_OFFLOAD_TO_WORKER = prevEnv;
        Object.assign(r, orig);
        registerSharedCacheAdapter(null);
    }
});

test('LibraryUrlImportService.resolveUrlCandidates rejects local URLs and resolves direct media URLs without R2 storage', async () => {
    await assert.rejects(
        () => LibraryUrlImportService.resolveUrlCandidates('http://127.0.0.1/secret.mp4', false),
        (err: any) => err?.code === 'INVALID_URL' && err?.statusCode === 400,
    );

    const origFetch = globalThis.fetch;
    globalThis.fetch = (async (_url: any, init?: any) => {
        if (init?.method === 'HEAD') {
            return new Response(null, { status: 200, headers: { 'content-type': 'video/mp4' } });
        }
        return new Response('', { status: 200 });
    }) as any;

    try {
        const res = await LibraryUrlImportService.resolveUrlCandidates('https://example.com/clips/hero.mp4', false);
        assert.equal(res.source, 'direct');
        assert.equal(res.items.length, 1);
        assert.equal(res.items[0].type, 'video');
        assert.equal(res.items[0].url, 'https://example.com/clips/hero.mp4');
    } finally {
        globalThis.fetch = origFetch;
    }
});

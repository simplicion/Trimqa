/**
 * Run: npx tsx --test --test-force-exit apps/backend/src/api/v1/social-media/creative/creative.routes.test.ts
 * HTTP contract of the creative engine routes, with the real CreativeService over an in-memory DB, a fake LLM,
 * a fake image provider and an in-memory asset store.
 */
import test from 'node:test';
import assert from 'node:assert/strict';
import express from 'express';
import type { AddressInfo } from 'net';
import { CreativeService } from '../../../../../../../packages/domains/social-media/src/creative/creative.service';
import { createCreativeRouter } from './creative.routes';

// eslint-disable-next-line @typescript-eslint/no-var-requires
const { createCanvas } = require('@napi-rs/canvas');

const SLIDES = {
    slides: [
        { layout: 'cover', title: 'Hook title', body: 'Sub', imagePrompt: 'a cafe at dawn', emphasis: 'Hook' },
        { layout: 'point', title: 'Point one', body: 'Body', imagePrompt: null, emphasis: null },
        { layout: 'stat', title: '42%', body: 'Stat body', imagePrompt: null, emphasis: null },
        { layout: 'list', title: 'List', body: 'a\nb\nc', imagePrompt: null, emphasis: null },
        { layout: 'cta', title: 'Follow', body: 'Now', imagePrompt: null, emphasis: null },
    ],
};

function photo() {
    const c = createCanvas(200, 250);
    const x = c.getContext('2d');
    x.fillStyle = '#886644';
    x.fillRect(0, 0, 200, 250);
    return c.toBuffer('image/jpeg');
}

function build(opts: { generative?: boolean } = {}) {
    const posts: any[] = [{ id: 'post-1', companyId: 'co-1', projectId: 'p1', status: 'draft', title: 'Coffee myths', content: 'Five coffee myths, busted.', mediaUrls: [], metadata: {} }];
    const projects = [
        { id: 'p1', companyId: 'co-1' },
        { id: 'p2', companyId: 'co-2' },
    ];
    const eq = (row: any, where: any) => Object.entries(where).every(([k, v]) => (typeof v === 'object' && v !== null ? true : (row[k] ?? null) === v));
    const service = new CreativeService({
        db: {
            project: { findFirst: async (a: any) => projects.find((p) => p.id === a.where.id && p.companyId === a.where.companyId) ?? null },
            calendarContentPiece: { findFirst: async () => null, updateMany: async () => ({ count: 0 }) },
            socialPost: {
                findFirst: async (a: any) => posts.find((p) => eq(p, a.where)) ?? null,
                updateMany: async (a: any) => {
                    const hits = posts.filter((p) => eq(p, a.where));
                    hits.forEach((h) => Object.assign(h, a.data));
                    return { count: hits.length };
                },
                create: async (a: any) => a.data,
            },
        },
        store: { put: async (key) => `https://cdn.test/${key}` },
        loadBrand: async () => ({
            name: 'Acme',
            colors: { primary: '#123456', accent: '#FFAA00', background: '#101010', text: '#FFFFFF' },
            font: 'Inter',
            promptContext: 'Brand: Acme',
            forbiddenWords: [],
            standardCtas: [],
        }),
        getLlm: async () => ({ generate: async () => JSON.stringify(SLIDES) }),
        getImageProviders: async () => ({
            generative: opts.generative === false ? [] : [{ id: 'fake', kind: 'generative', model: 'fake-1', generate: async () => ({ buffer: photo(), mimeType: 'image/jpeg', provider: 'fake', model: 'fake-1', kind: 'generative' }) }],
            stock: [],
        }),
        font: { allowNetwork: false },
    });
    const app = express();
    app.use(express.json());
    app.use((req, _res, next) => {
        const co = req.header('x-test-company');
        if (co) (req as any).user = { id: 'u1', companyId: co };
        next();
    });
    app.use('/projects/:id/creative', createCreativeRouter(() => service));
    const server = app.listen(0);
    const base = `http://127.0.0.1:${(server.address() as AddressInfo).port}`;
    const call = async (method: string, path: string, body?: any, company = 'co-1') => {
        const res = await fetch(base + path, {
            method,
            headers: { 'content-type': 'application/json', ...(company ? { 'x-test-company': company } : {}) },
            body: body ? JSON.stringify(body) : undefined,
        });
        return { status: res.status, body: (await res.json()) as any };
    };
    return { service, server, call, posts };
}

test('POST carousels -> 202 job, GET job -> completed with slide URLs attached to the post', async () => {
    const { service, server, call, posts } = build();
    try {
        const start = await call('POST', '/projects/p1/creative/carousels', { postId: 'post-1', format: 'square', useImageModel: true });
        assert.equal(start.status, 202);
        assert.match(start.body.job.id, /^crj_/);
        await service.idle();
        const got = await call('GET', `/projects/p1/creative/jobs/${start.body.job.id}`);
        assert.equal(got.status, 200);
        assert.equal(got.body.job.status, 'completed', JSON.stringify(got.body.job.error));
        assert.equal(got.body.job.result.slides.length, 5);
        assert.equal(got.body.job.result.slides[0].width, 1080);
        assert.equal(got.body.job.result.slides[0].height, 1080);
        assert.deepEqual(posts[0].mediaUrls, got.body.job.result.mediaUrls);
        assert.equal(posts[0].mediaType, 'carousel');

        const regen = await call('POST', `/projects/p1/creative/jobs/${start.body.job.id}/slides/2/regenerate`, { slide: { title: '57%' } });
        assert.equal(regen.status, 202);
        await service.idle();
        const after = await call('GET', `/projects/p1/creative/jobs/${start.body.job.id}`);
        assert.equal(after.body.job.slides[2].title, '57%');
        assert.match(after.body.job.result.mediaUrls[2], /slide-03-v2\.png$/);

        const status = await call('GET', '/projects/p1/creative/status');
        assert.equal(status.status, 200);
        assert.equal(status.body.imageModel.configured, true);
    } finally {
        server.close();
    }
});

test('typed errors: 401 without company, 404 across tenants, 400 invalid body, 503 missing image model', async () => {
    const { service, server, call } = build({ generative: false });
    try {
        assert.equal((await call('POST', '/projects/p1/creative/carousels', { brief: 'hello world' }, '')).status, 401);

        const noKey = await call('POST', '/projects/p1/creative/carousels', { brief: 'hello world', useImageModel: true });
        assert.equal(noKey.status, 503);
        assert.equal(noKey.body.code, 'IMAGE_MODEL_NOT_CONFIGURED');

        const bad = await call('POST', '/projects/p1/creative/carousels', { format: 'banner' });
        assert.equal(bad.status, 400);
        assert.equal(bad.body.code, 'INVALID_INPUT');

        const ok = await call('POST', '/projects/p1/creative/carousels', { brief: 'hello world', useImageModel: false });
        assert.equal(ok.status, 202);
        await service.idle();
        const foreignProject = await call('GET', `/projects/p1/creative/jobs/${ok.body.job.id}`, undefined, 'co-2');
        assert.equal(foreignProject.status, 404);
        const foreignJob = await call('GET', `/projects/p2/creative/jobs/${ok.body.job.id}`, undefined, 'co-2');
        assert.equal(foreignJob.status, 404);
        assert.equal(foreignJob.body.code, 'JOB_NOT_FOUND');
    } finally {
        server.close();
    }
});

test('allowStockFallback falls back from failing generative model to stock photo, and object carouselBrief does not become [object Object]', async () => {
    const promptsSeen: string[] = [];
    const piece = {
        id: 'piece-car-1',
        calendarId: 'cal-1',
        headline: '5 myths about funnels',
        adCopyFull: 'Stop guessing.',
        contentType: 'Carousel',
        platform: 'instagram',
        videoScriptOrHooks: JSON.stringify({
            carouselBrief: {
                title: 'Funnel myths busted',
                slides: [{ role: 'hook', headline: 'Myth 1', body: 'More traffic fixes conversions.' }],
            },
            visualBrief: 'Minimal editorial dark cards',
        }),
    };
    const service = new CreativeService({
        db: {
            project: { findFirst: async (a: any) => (a.where.id === 'p1' && a.where.companyId === 'co-1' ? { id: 'p1', companyId: 'co-1' } : null) },
            calendarContentPiece: {
                findFirst: async (a: any) => (a.where.id === 'piece-car-1' ? piece : null),
                updateMany: async () => ({ count: 1 }),
            },
            socialPost: {
                findFirst: async () => null,
                updateMany: async () => ({ count: 1 }),
                create: async (a: any) => ({ id: 'post-new', ...a.data }),
            },
        },
        store: { put: async (key) => `https://cdn.test/${key}` },
        loadBrand: async () => ({
            name: 'Acme',
            colors: { primary: '#123456', accent: '#FFAA00', background: '#101010', text: '#FFFFFF' },
            font: 'Inter',
            promptContext: 'Brand: Acme',
            forbiddenWords: [],
            standardCtas: [],
        }),
        getLlm: async () => ({
            generate: async (prompt: string) => {
                promptsSeen.push(prompt);
                return JSON.stringify(SLIDES);
            },
        }),
        getImageProviders: async () => ({
            generative: [{ id: 'broken', kind: 'generative', model: 'broken-1', generate: async () => { throw new Error('quota exceeded'); } }],
            stock: [{ id: 'pexels', kind: 'stock', model: 'pexels-search', generate: async () => ({ buffer: photo(), mimeType: 'image/jpeg', provider: 'pexels', model: 'pexels-search', kind: 'stock', sourceId: 'pexels_1' }) }],
        }),
        font: { allowNetwork: false },
    });
    const app = express();
    app.use(express.json());
    app.use((req, _res, next) => {
        (req as any).user = { id: 'u1', companyId: 'co-1' };
        next();
    });
    app.use('/projects/:id/creative', createCreativeRouter(() => service));
    const server = app.listen(0);
    const base = `http://127.0.0.1:${(server.address() as AddressInfo).port}`;
    try {
        const start = await fetch(`${base}/projects/p1/creative/carousels`, {
            method: 'POST',
            headers: { 'content-type': 'application/json' },
            body: JSON.stringify({ pieceId: 'piece-car-1', format: 'portrait', useImageModel: true, allowStockFallback: true }),
        });
        assert.equal(start.status, 202);
        const startBody = (await start.json()) as any;
        await service.idle();
        const got = await (await fetch(`${base}/projects/p1/creative/jobs/${startBody.job.id}`)).json() as any;
        assert.equal(got.job.status, 'completed', JSON.stringify(got.job.error));
        assert.equal(got.job.result.slides.length, 5);
        assert.equal(got.job.result.slides[0].imageSource.kind, 'stock');
        assert.ok(got.job.warnings.some((w: string) => /stock photo/i.test(w)));
        assert.ok(promptsSeen[0].includes('Funnel myths busted'));
        assert.ok(!promptsSeen[0].includes('[object Object]'));

        // Empty-body regenerate is rejected; regenerateImage: true succeeds!
        const emptyRegen = await fetch(`${base}/projects/p1/creative/jobs/${startBody.job.id}/slides/0/regenerate`, {
            method: 'POST',
            headers: { 'content-type': 'application/json' },
            body: '{}',
        });
        assert.equal(emptyRegen.status, 400);
        const okRegen = await fetch(`${base}/projects/p1/creative/jobs/${startBody.job.id}/slides/0/regenerate`, {
            method: 'POST',
            headers: { 'content-type': 'application/json' },
            body: JSON.stringify({ regenerateImage: true }),
        });
        assert.equal(okRegen.status, 202);
        await service.idle();
        const afterRegen = await (await fetch(`${base}/projects/p1/creative/jobs/${startBody.job.id}`)).json() as any;
        assert.equal(afterRegen.job.status, 'completed');
    } finally {
        server.close();
    }
});

test('r2-storage builds public CDN URL from REELS_CDN_URL and throws loudly when unconfigured', () => {
    const { getR2PublicUrl, assertR2Configured, StorageNotConfiguredError } = require('../../../../services/storage/r2-storage');
    const prev = {
        R2_ENDPOINT: process.env.R2_ENDPOINT,
        R2_ACCESS_KEY: process.env.R2_ACCESS_KEY,
        R2_SECRET_KEY: process.env.R2_SECRET_KEY,
        R2_BUCKET_NAME: process.env.R2_BUCKET_NAME,
        REELS_CDN_URL: process.env.REELS_CDN_URL,
        R2_PUBLIC_URL: process.env.R2_PUBLIC_URL,
        CLOUDFLARE_R2_PUBLIC_URL: process.env.CLOUDFLARE_R2_PUBLIC_URL,
        CLOUDFLARE_R2_ENDPOINT: process.env.CLOUDFLARE_R2_ENDPOINT,
        CLOUDFLARE_R2_ACCESS_KEY_ID: process.env.CLOUDFLARE_R2_ACCESS_KEY_ID,
        CLOUDFLARE_R2_SECRET_ACCESS_KEY: process.env.CLOUDFLARE_R2_SECRET_ACCESS_KEY,
        CLOUDFLARE_R2_BUCKET_NAME: process.env.CLOUDFLARE_R2_BUCKET_NAME,
    };
    try {
        for (const k of Object.keys(prev)) delete process.env[k];
        assert.throws(() => assertR2Configured(), StorageNotConfiguredError);
        process.env.REELS_CDN_URL = 'https://pub-test.r2.dev/';
        assert.equal(getR2PublicUrl('/social-media/creative/a/slide-01.png'), 'https://pub-test.r2.dev/social-media/creative/a/slide-01.png');
    } finally {
        for (const [k, v] of Object.entries(prev)) {
            if (v === undefined) delete process.env[k];
            else process.env[k] = v;
        }
    }
});

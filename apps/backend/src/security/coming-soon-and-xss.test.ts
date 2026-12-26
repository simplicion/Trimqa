import test from 'node:test';
import assert from 'node:assert/strict';
import express from 'express';
import http from 'http';
import socialBillingRoutes from '../api/v1/social-media/billing/social-billing.routes';
import { ingestAutoClipHandler } from '../api/v1/media-editor/media-ingest.routes';

async function withServer(app: express.Express, fn: (baseUrl: string) => Promise<void>) {
    const server = http.createServer(app);
    await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', resolve));
    const port = (server.address() as any).port;
    try {
        await fn(`http://127.0.0.1:${port}`);
    } finally {
        await new Promise<void>((resolve) => server.close(() => resolve()));
    }
}

test('ingestAutoClipHandler returns 503 FEATURE_COMING_SOON when ENABLE_AUTO_CLIPPER is unset', async () => {
    const prev = process.env.ENABLE_AUTO_CLIPPER;
    delete process.env.ENABLE_AUTO_CLIPPER;
    const app = express();
    app.use(express.json());
    app.post('/auto-clip', ingestAutoClipHandler);

    try {
        await withServer(app, async (base) => {
            const res = await fetch(`${base}/auto-clip`, {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({ url: 'https://youtube.com/watch?v=dQw4w9WgXcQ' }),
            });
            assert.equal(res.status, 503);
            const body: any = await res.json();
            assert.equal(body.error, 'FEATURE_COMING_SOON');
        });
    } finally {
        if (prev !== undefined) process.env.ENABLE_AUTO_CLIPPER = prev;
    }
});

test('ingestAutoClipHandler blocks localPath traversal outside uploads root when enabled', async () => {
    const prev = process.env.ENABLE_AUTO_CLIPPER;
    process.env.ENABLE_AUTO_CLIPPER = 'true';
    const app = express();
    app.use(express.json());
    app.post('/auto-clip', ingestAutoClipHandler);

    try {
        await withServer(app, async (base) => {
            const res = await fetch(`${base}/auto-clip`, {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({ localPath: '/etc/passwd' }),
            });
            assert.equal(res.status, 400);
            const body: any = await res.json();
            assert.equal(body.error, 'INVALID_LOCAL_PATH');
        });
    } finally {
        if (prev === undefined) delete process.env.ENABLE_AUTO_CLIPPER;
        else process.env.ENABLE_AUTO_CLIPPER = prev;
    }
});

test('billing pay-modal escapes HTML/JS payloads and rejects javascript: returnUrl schemes', async () => {
    const app = express();
    app.use('/billing', socialBillingRoutes);

    await withServer(app, async (base) => {
        const res = await fetch(
            `${base}/billing/pay-modal?session_id=%3Cscript%3Ealert(1)%3C%2Fscript%3E&returnUrl=javascript%3Aalert(document.cookie)&days=999999&amount=NaN`
        );
        assert.equal(res.status, 200);
        const html = await res.text();
        assert.equal(html.includes('javascript:alert'), false);
        assert.equal(html.includes('<script>alert(1)</script>'), false);
        assert.equal(html.includes('180social://oauth-callback?status=success'), true);
    });
});

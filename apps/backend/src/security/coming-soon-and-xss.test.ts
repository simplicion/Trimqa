import test from 'node:test';
import assert from 'node:assert/strict';
import express from 'express';
import http from 'http';
import socialBillingRoutes from '../api/v1/social-media/billing/social-billing.routes';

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

import test from 'node:test';
import assert from 'node:assert/strict';
import http from 'node:http';
import crypto from 'node:crypto';
import express from 'express';
import { metaWebhookRouter } from './meta-webhook.routes';

async function withServer(app: express.Express, fn: (base: string) => Promise<void>) {
    const server = http.createServer(app);
    await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', resolve));
    const addr = server.address() as { port: number };
    try {
        await fn(`http://127.0.0.1:${addr.port}`);
    } finally {
        server.closeAllConnections?.();
        await new Promise<void>((resolve) => server.close(() => resolve()));
    }
}

test('meta-webhook HTTP routes enforce challenge, HMAC fail-closed, signed_request, and deletion code validation', async () => {
    const prevVerify = process.env.META_WEBHOOK_VERIFY_TOKEN;
    const prevSecret = process.env.META_WEBHOOK_APP_SECRET;
    const prevAppSecret = process.env.META_APP_SECRET;

    try {
        delete process.env.META_WEBHOOK_APP_SECRET;
        delete process.env.META_APP_SECRET;
        process.env.META_WEBHOOK_VERIFY_TOKEN = 'test_verify_tok';

        const app = express();
        app.use(
            express.json({
                verify: (req: any, _res, buf) => {
                    req.rawBody = buf;
                },
            }),
        );
        app.use('/webhooks/meta', metaWebhookRouter);

        await withServer(app, async (base) => {
            // 1. Verify challenge
            const okChallenge = await fetch(`${base}/webhooks/meta?hub.mode=subscribe&hub.verify_token=test_verify_tok&hub.challenge=chal_123`);
            assert.equal(okChallenge.status, 200);
            assert.equal(await okChallenge.text(), 'chal_123');

            const badChallenge = await fetch(`${base}/webhooks/meta?hub.mode=subscribe&hub.verify_token=wrong&hub.challenge=chal_123`);
            assert.equal(badChallenge.status, 403);

            // 2. Fail closed (503) when app secret is missing
            const missingSecretRes = await fetch(`${base}/webhooks/meta`, {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({ object: 'instagram', entry: [] }),
            });
            assert.equal(missingSecretRes.status, 503);

            // 3. Configure secret -> reject invalid HMAC (403), accept valid HMAC (200)
            process.env.META_WEBHOOK_APP_SECRET = 'wh_test_secret_abc';
            const bodyStr = JSON.stringify({ object: 'instagram', entry: [] });
            const badSigRes = await fetch(`${base}/webhooks/meta`, {
                method: 'POST',
                headers: { 'Content-Type': 'application/json', 'x-hub-signature-256': 'sha256=' + '0'.repeat(64) },
                body: bodyStr,
            });
            assert.equal(badSigRes.status, 403);

            const goodSig = 'sha256=' + crypto.createHmac('sha256', 'wh_test_secret_abc').update(Buffer.from(bodyStr, 'utf8')).digest('hex');
            const goodSigRes = await fetch(`${base}/webhooks/meta`, {
                method: 'POST',
                headers: { 'Content-Type': 'application/json', 'x-hub-signature-256': goodSig },
                body: bodyStr,
            });
            assert.equal(goodSigRes.status, 200);
            assert.equal(((await goodSigRes.json()) as any).status, 'EVENT_RECEIVED');

            // 4. Deauthorize & data-deletion require signed_request
            const deauthMissing = await fetch(`${base}/webhooks/meta/deauthorize`, {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({}),
            });
            assert.equal(deauthMissing.status, 400);

            const delMissing = await fetch(`${base}/webhooks/meta/data-deletion`, {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({}),
            });
            assert.equal(delMissing.status, 400);

            // 5. Status lookup rejects malformed confirmation code
            const badCode = await fetch(`${base}/webhooks/meta/data-deletion-status?id=badcode`);
            assert.equal(badCode.status, 400);
        });
    } finally {
        if (prevVerify === undefined) delete process.env.META_WEBHOOK_VERIFY_TOKEN;
        else process.env.META_WEBHOOK_VERIFY_TOKEN = prevVerify;
        if (prevSecret === undefined) delete process.env.META_WEBHOOK_APP_SECRET;
        else process.env.META_WEBHOOK_APP_SECRET = prevSecret;
        if (prevAppSecret === undefined) delete process.env.META_APP_SECRET;
        else process.env.META_APP_SECRET = prevAppSecret;
    }
});

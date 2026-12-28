import assert from 'node:assert/strict';
import test from 'node:test';
import express from 'express';
import http from 'node:http';
import {
    clearIdempotencyStoreForTests,
    createIdempotencyMiddleware,
} from './idempotency';

function startTestServer() {
    clearIdempotencyStoreForTests();
    const app = express();
    app.use(express.json());
    app.use(createIdempotencyMiddleware({ useRedis: false }));

    let executionCount = 0;
    app.post('/api/v1/test-create', async (req, res) => {
        executionCount += 1;
        const countNow = executionCount;
        const delayMs = Number(req.body?.delayMs || 0);
        if (delayMs > 0) {
            await new Promise((r) => setTimeout(r, delayMs));
        }
        return res.status(201).json({
            success: true,
            executionCount: countNow,
            prompt: req.body?.prompt || '',
        });
    });

    const server = app.listen(0);
    const addr = server.address() as any;
    const baseUrl = `http://127.0.0.1:${addr.port}`;
    return {
        baseUrl,
        getExecutionCount: () => executionCount,
        close: () => new Promise<void>((resolve) => server.close(() => resolve())),
    };
}

test('idempotencyMiddleware coalesces concurrent double/triple clicks and replays completed response once', async () => {
    const srv = startTestServer();
    try {
        const key = 'double-tap-key-001';
        const headers = {
            'Content-Type': 'application/json',
            Authorization: 'Bearer test-user-jwt-1',
            'Idempotency-Key': key,
        };
        const body = JSON.stringify({ prompt: 'Launch Day Reel', delayMs: 80 });

        // Concurrent triple-click while first request is still executing
        const [r1, r2, r3] = await Promise.all([
            fetch(`${srv.baseUrl}/api/v1/test-create`, { method: 'POST', headers, body }),
            fetch(`${srv.baseUrl}/api/v1/test-create`, { method: 'POST', headers, body }),
            fetch(`${srv.baseUrl}/api/v1/test-create`, { method: 'POST', headers, body }),
        ]);

        const statuses = [r1.status, r2.status, r3.status].sort((a, b) => a - b);
        assert.deepEqual(statuses, [201, 409, 409]);
        assert.equal(srv.getExecutionCount(), 1, 'server logic executes strictly once across concurrent taps');

        // Post-completion replay with same key + same body returns cached 201 without re-executing
        const replay = await fetch(`${srv.baseUrl}/api/v1/test-create`, { method: 'POST', headers, body });
        assert.equal(replay.status, 201);
        assert.equal(replay.headers.get('x-idempotent-replay'), 'true');
        const replayJson = (await replay.json()) as any;
        assert.equal(replayJson.executionCount, 1);
        assert.equal(srv.getExecutionCount(), 1);

        // Same key with DIFFERENT payload is rejected cleanly (422)
        const mismatch = await fetch(`${srv.baseUrl}/api/v1/test-create`, {
            method: 'POST',
            headers,
            body: JSON.stringify({ prompt: 'Completely Different Video' }),
        });
        assert.equal(mismatch.status, 422);
        assert.equal(srv.getExecutionCount(), 1);
    } finally {
        await srv.close();
    }
});

import test from 'node:test';
import assert from 'node:assert/strict';
import http from 'node:http';
import {
    SpotLifecycleWatcher,
    checkEc2InterruptionNotice,
    requeueInterruptedJobsForDrain,
    workerDrainingKey,
} from './spot-lifecycle';

function makeMockRedis(initial: Record<string, string> = {}) {
    const store = new Map<string, string>(Object.entries(initial));
    const lists = new Map<string, string[]>();
    return {
        status: 'ready',
        store,
        lists,
        async mget(...keys: string[]) {
            return keys.map((k) => store.get(k) ?? null);
        },
        async set(key: string, val: string) {
            store.set(key, val);
            return 'OK';
        },
        async rpush(key: string, val: string) {
            const arr = lists.get(key) || [];
            arr.push(val);
            lists.set(key, arr);
            return arr.length;
        },
    } as any;
}

test('IMDSv2 2-minute Spot Interruption Notice triggers SpotLifecycleWatcher drain immediately', async () => {
    const srv = http.createServer((req, res) => {
        if (req.url === '/latest/api/token' && req.method === 'PUT') {
            res.writeHead(200, { 'Content-Type': 'text/plain' });
            res.end('mock-imds-token');
            return;
        }
        if (req.url === '/latest/meta-data/spot/instance-action') {
            res.writeHead(200, { 'Content-Type': 'application/json' });
            res.end(JSON.stringify({ action: 'terminate', time: '2026-12-30T19:00:00Z' }));
            return;
        }
        res.writeHead(404);
        res.end();
    });

    await new Promise<void>((resolve) => srv.listen(0, '127.0.0.1', resolve));
    const addr = srv.address() as any;
    const baseUrl = `http://127.0.0.1:${addr.port}`;

    try {
        const notice = await checkEc2InterruptionNotice({ baseUrl });
        assert.equal(notice?.reason, 'spot-itn');
        assert.equal(notice?.action, 'terminate');

        const mockRedis = makeMockRedis();
        const triggered: any[] = [];
        const watcher = new SpotLifecycleWatcher({
            hostname: 'ip-172-31-99-1',
            instanceId: 'i-0testspotworker',
            redis: mockRedis,
            metadataOpts: { baseUrl },
            onDrainTriggered: async (n) => {
                triggered.push(n);
            },
        });

        await watcher.pollOnce();
        assert.equal(watcher.isDraining(), true);
        assert.equal(triggered.length, 1);
        assert.equal(triggered[0].reason, 'spot-itn');
        // Both hostname and instanceId drain flags written so media-worker + render-worker halt new claims
        assert.equal(mockRedis.store.get(workerDrainingKey('ip-172-31-99-1')), '1');
        assert.equal(mockRedis.store.get(workerDrainingKey('i-0testspotworker')), '1');

        // Repeated poll does not double-trigger
        await watcher.pollOnce();
        assert.equal(triggered.length, 1);
    } finally {
        await new Promise<void>((resolve) => srv.close(() => resolve()));
    }
});

test('IMDSv2 ASG Terminating:Wait signal triggers asg-terminating drain cleanly', async () => {
    const srv = http.createServer((req, res) => {
        if (req.url === '/latest/api/token') {
            res.writeHead(200);
            res.end('tok-2');
            return;
        }
        if (req.url === '/latest/meta-data/autoscaling/target-lifecycle-state') {
            res.writeHead(200);
            res.end('Terminating:Wait');
            return;
        }
        res.writeHead(404);
        res.end();
    });

    await new Promise<void>((resolve) => srv.listen(0, '127.0.0.1', resolve));
    const addr = srv.address() as any;
    const baseUrl = `http://127.0.0.1:${addr.port}`;

    try {
        const notice = await checkEc2InterruptionNotice({ baseUrl });
        assert.equal(notice?.reason, 'asg-terminating');
        assert.equal(notice?.action, 'Terminating:Wait');
    } finally {
        await new Promise<void>((resolve) => srv.close(() => resolve()));
    }
});

test('External Redis draining flag triggers SpotLifecycleWatcher without re-extending TTL loop', async () => {
    const mockRedis = makeMockRedis({
        [workerDrainingKey('ip-172-31-99-2')]: '1',
    });
    let setCalls = 0;
    const origSet = mockRedis.set;
    mockRedis.set = async (k: string, v: string) => {
        setCalls++;
        return origSet.call(mockRedis, k, v);
    };
    const reasons: string[] = [];
    const watcher = new SpotLifecycleWatcher({
        hostname: 'ip-172-31-99-2',
        instanceId: null,
        redis: mockRedis,
        metadataOpts: { baseUrl: 'http://127.0.0.1:1' },
        onDrainTriggered: (n) => {
            reasons.push(n.reason);
        },
    });
    await watcher.pollOnce();
    assert.deepEqual(reasons, ['external-drain']);
    assert.equal(setCalls, 0);
});

test('requeueInterruptedJobsForDrain transitions active jobs back to QUEUED without marking FAILED', async () => {
    const rows = new Map<string, any>([
        ['job_running_1', { id: 'job_running_1', status: 'RENDERING', workerId: 'ip-1-99' }],
        ['job_done_2', { id: 'job_done_2', status: 'COMPLETED', workerId: 'ip-1-99' }],
    ]);
    const mockDb = {
        videoRenderJob: {
            async updateMany({ where, data }: any) {
                const row = rows.get(where.id);
                if (!row || !where.status.in.includes(row.status)) return { count: 0 };
                Object.assign(row, data);
                return { count: 1 };
            },
        },
    };
    const mockRedis = makeMockRedis();

    const count = await requeueInterruptedJobsForDrain({
        db: mockDb,
        activeJobIds: ['job_running_1', 'job_done_2'],
        runningStatuses: ['PREPARING_SANDBOX', 'PLANNING', 'GENERATING_SCENES', 'RENDERING', 'UPLOADING'],
        redis: mockRedis,
        queueKey: 'trimqa:video_agent:render_queue',
    });

    assert.equal(count, 1);
    assert.equal(rows.get('job_running_1').status, 'QUEUED');
    assert.equal(rows.get('job_running_1').workerId, null);
    // Completed job is untouched
    assert.equal(rows.get('job_done_2').status, 'COMPLETED');
    assert.deepEqual(mockRedis.lists.get('trimqa:video_agent:render_queue'), ['job_running_1']);
});

test('requeueInterruptedJobsForDrain sets resumeCheckpoint:true when Stage-2 bundle or >=48% progress exists', async () => {
    const rows = new Map<string, any>([
        [
            'job_ckpt',
            {
                id: 'job_ckpt',
                status: 'RENDERING',
                workerId: 'ip-1-99',
                progressPercent: 62,
                sourceBundleKey: 'video-agent/u1/job_ckpt/source.tar.gz',
                instructions: { aspectRatio: '9:16' },
            },
        ],
    ]);
    const mockDb = {
        videoRenderJob: {
            async findUnique({ where }: any) {
                return rows.get(where.id) || null;
            },
            async update({ where, data }: any) {
                const row = rows.get(where.id);
                if (!row) return null;
                Object.assign(row, data);
                return row;
            },
            async updateMany({ where, data }: any) {
                const row = rows.get(where.id);
                if (!row || !where.status.in.includes(row.status)) return { count: 0 };
                Object.assign(row, data);
                return { count: 1 };
            },
        },
    };
    const mockRedis = makeMockRedis();

    const count = await requeueInterruptedJobsForDrain({
        db: mockDb,
        activeJobIds: ['job_ckpt'],
        runningStatuses: ['PREPARING_SANDBOX', 'PLANNING', 'GENERATING_SCENES', 'RENDERING', 'UPLOADING'],
        redis: mockRedis,
        queueKey: 'trimqa:video_agent:render_queue',
    });

    assert.equal(count, 1);
    assert.equal(rows.get('job_ckpt').status, 'QUEUED');
    assert.equal(rows.get('job_ckpt').instructions.resumeCheckpoint, true);
});

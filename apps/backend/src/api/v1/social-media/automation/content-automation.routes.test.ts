/**
 * Run: npx tsx --test apps/backend/src/api/v1/social-media/automation/content-automation.routes.test.ts
 * HTTP integration tests for /api/v1/social-media/projects/:id/automation
 */
import test from 'node:test';
import assert from 'node:assert/strict';
import express from 'express';
import http from 'http';
import { ContentAutomationService } from '@workspace/social-media';
import { createContentAutomationRouter } from './content-automation.routes';

function makeApp() {
    const profiles: any[] = [];
    const accounts: any[] = [
        { id: 'acc-ig-1', companyId: 'co-1', projectId: 'p1', platform: 'instagram', accountName: '@brand', isActive: true },
        { id: 'acc-li-1', companyId: 'co-1', projectId: 'p1', platform: 'linkedin', accountName: 'Brand Co', isActive: true },
        { id: 'acc-foreign', companyId: 'co-2', projectId: 'p2', platform: 'instagram', accountName: '@other', isActive: true },
    ];
    const projects = [{ id: 'p1', companyId: 'co-1', name: 'Trimqa', deletedAt: null, socialSettings: { defaultTimezone: 'Asia/Kolkata' } }];
    const db: any = {
        project: {
            findFirst: async (a: any) => projects.find((p) => p.id === a.where.id && p.companyId === a.where.companyId) ?? null,
        },
        brandVoiceProfile: {
            findFirst: async (a: any) => profiles.find((p) => p.projectId === a.where.projectId && p.companyId === a.where.companyId) ?? null,
            create: async (a: any) => { const r = { id: `bv-${profiles.length + 1}`, ...a.data }; profiles.push(r); return r; },
            update: async (a: any) => { const r = profiles.find((p) => p.id === a.where.id); Object.assign(r, a.data); return r; },
        },
        socialAccount: {
            findMany: async (a: any) => accounts.filter((ac) => ac.projectId === a.where.projectId && ac.companyId === a.where.companyId && ac.isActive),
            findFirst: async (a: any) => accounts.find((ac) => ac.id === a.where.id && ac.companyId === a.where.companyId && ac.projectId === a.where.projectId && ac.isActive) ?? null,
        },
        socialPost: {
            findMany: async () => [],
        },
    };
    const svc = new ContentAutomationService({ db, now: () => new Date('2026-12-24T04:00:00Z') });
    const app = express();
    app.use(express.json());
    app.use((req, _res, next) => {
        const co = req.headers['x-test-company'];
        if (co) (req as any).user = { id: 'u1', companyId: String(co) };
        next();
    });
    app.use('/projects/:id/automation', createContentAutomationRouter(() => svc));
    const server = http.createServer(app);
    return new Promise<{ server: http.Server; call: (method: string, path: string, body?: any, company?: string) => Promise<{ status: number; body: any }> }>((resolve) => {
        server.listen(0, '127.0.0.1', () => {
            const addr = server.address() as { port: number };
            const call = async (method: string, path: string, body?: any, company = 'co-1') => {
                const res = await fetch(`http://127.0.0.1:${addr.port}${path}`, {
                    method,
                    headers: {
                        'content-type': 'application/json',
                        ...(company ? { 'x-test-company': company } : {}),
                    },
                    body: body !== undefined ? JSON.stringify(body) : undefined,
                });
                return { status: res.status, body: await res.json() };
            };
            resolve({ server, call });
        });
    });
}

test('automation HTTP routes enforce auth, tenant isolation, capability matrix, and account ownership', async () => {
    const { server, call } = await makeApp();
    try {
        assert.equal((await call('GET', '/projects/p1/automation/capabilities', undefined, '')).status, 401);
        assert.equal((await call('GET', '/projects/p1/automation/capabilities', undefined, 'co-2')).status, 404);

        const caps = await call('GET', '/projects/p1/automation/capabilities');
        assert.equal(caps.status, 200);
        assert.equal(caps.body.capabilities.find((c: any) => c.platform === 'instagram').supportsTextPost, false);
        assert.equal(caps.body.capabilities.find((c: any) => c.platform === 'youtube').supportsCarousel, false);

        const badIg = await call('PUT', '/projects/p1/automation/settings', {
            enabled: true,
            textPost: { enabled: true, platforms: ['instagram'], times: ['12:00'] },
        });
        assert.equal(badIg.status, 400);
        assert.equal(badIg.body.code, 'UNSUPPORTED_FORMAT');

        const badAcc = await call('PUT', '/projects/p1/automation/settings', {
            enabled: true,
            carousel: { enabled: true, platforms: ['instagram'], times: ['10:00'], accountIds: { instagram: 'acc-foreign' } },
        });
        assert.equal(badAcc.status, 400);
        assert.equal(badAcc.body.code, 'INVALID_ACCOUNT');

        const ok = await call('PUT', '/projects/p1/automation/settings', {
            enabled: true,
            mode: 'draft_for_review',
            timezone: 'Asia/Kolkata',
            daysOfWeek: [4],
            carousel: { enabled: true, platforms: ['instagram', 'linkedin'], times: ['10:00'], accountIds: { instagram: 'acc-ig-1', linkedin: 'acc-li-1' } },
        });
        assert.equal(ok.status, 200);
        assert.equal(ok.body.config.enabled, true);

        const hist = await call('GET', '/projects/p1/automation/history');
        assert.equal(hist.status, 200);
        assert.deepEqual(hist.body.items, []);
    } finally {
        server.closeAllConnections?.();
        await new Promise<void>((r) => server.close(() => r()));
    }
});

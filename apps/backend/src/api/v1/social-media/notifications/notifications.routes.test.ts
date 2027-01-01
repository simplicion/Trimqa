/**
 * Run: npx tsx --test apps/backend/src/api/v1/social-media/notifications/notifications.routes.test.ts
 * HTTP integration tests for /api/v1/social-media/notifications
 */
import test from 'node:test';
import assert from 'node:assert/strict';
import express from 'express';
import http from 'http';
import { createNotificationsRouter } from './notifications.routes';

test('notifications HTTP routes isolate users, report unreadCount, and mark read', async () => {
    const rows: any[] = [
        { id: 'n1', userId: 'u1', type: 'auto_post_published', title: 'Auto-Posted', message: 'Live on IG', isRead: false, createdAt: new Date() },
        { id: 'n2', userId: 'u2', type: 'auto_post_published', title: 'Other User', message: 'Secret', isRead: false, createdAt: new Date() },
    ];
    const db: any = {
        notification: {
            findMany: async (a: any) => rows.filter((r) => r.userId === a.where.userId),
            updateMany: async (a: any) => {
                let count = 0;
                for (const r of rows) {
                    if (r.userId !== a.where.userId) continue;
                    if (a.where.id?.in && !a.where.id.in.includes(r.id)) continue;
                    if (a.where.isRead === false && r.isRead) continue;
                    Object.assign(r, a.data);
                    count++;
                }
                return { count };
            },
        },
    };
    const app = express();
    app.use(express.json());
    app.use((req, _res, next) => {
        const uid = req.headers['x-test-user'];
        if (uid) (req as any).user = { id: String(uid) };
        next();
    });
    app.use('/notifications', createNotificationsRouter(db));
    const server = http.createServer(app);
    await new Promise<void>((r) => server.listen(0, '127.0.0.1', () => r()));
    const addr = server.address() as { port: number };
    const call = async (method: string, path: string, body?: any, user = 'u1') => {
        const res = await fetch(`http://127.0.0.1:${addr.port}${path}`, {
            method,
            headers: { 'content-type': 'application/json', ...(user ? { 'x-test-user': user } : {}) },
            body: body !== undefined ? JSON.stringify(body) : undefined,
        });
        return { status: res.status, body: await res.json() };
    };
    try {
        assert.equal((await call('GET', '/notifications', undefined, '')).status, 401);
        const list = await call('GET', '/notifications');
        assert.equal(list.status, 200);
        assert.equal(list.body.items.length, 1);
        assert.equal(list.body.items[0].id, 'n1');
        assert.equal(list.body.unreadCount, 1);

        const mark = await call('POST', '/notifications/read', { all: true });
        assert.equal(mark.status, 200);
        assert.equal(rows[0].isRead, true);
        assert.equal(rows[1].isRead, false, 'other user notification must stay untouched');
    } finally {
        server.closeAllConnections?.();
        await new Promise<void>((r) => server.close(() => r()));
    }
});

test('notifications strictly isolate projects while keeping account billing notices', async () => {
    const rows: any[] = [
        { id: 'n_pA', userId: 'u1', projectId: 'p_A', type: 'auto_post_published', title: 'Alpha Post', message: 'Live', isRead: false, createdAt: new Date() },
        { id: 'n_pB', userId: 'u1', projectId: 'p_B', type: 'auto_post_published', title: 'Beta Post', message: 'Live', isRead: false, createdAt: new Date() },
        { id: 'n_untagged_leak', userId: 'u1', projectId: null, type: 'auto_post_published', title: 'Legacy Noise', message: 'Should not leak', isRead: false, createdAt: new Date() },
        { id: 'n_trial', userId: 'u1', projectId: null, type: 'trial_active', title: 'Trial Active', message: '3 days', isRead: false, createdAt: new Date() },
    ];
    const matchesOr = (r: any, orList: any[]) =>
        orList.some((clause) =>
            Object.entries(clause).every(([k, v]: [string, any]) =>
                v && typeof v === 'object' && Array.isArray(v.in) ? v.in.includes(r[k]) : r[k] === v,
            ),
        );
    const matchesWhere = (r: any, w: any) => {
        if (r.userId !== w.userId) return false;
        if (w.isRead !== undefined && r.isRead !== w.isRead) return false;
        if (Array.isArray(w.OR) && !matchesOr(r, w.OR)) return false;
        return true;
    };
    const db: any = {
        notification: {
            findMany: async (a: any) => rows.filter((r) => matchesWhere(r, a.where)),
            count: async (a: any) => rows.filter((r) => matchesWhere(r, a.where)).length,
            updateMany: async (a: any) => {
                let count = 0;
                for (const r of rows) {
                    if (!matchesWhere(r, a.where)) continue;
                    Object.assign(r, a.data);
                    count++;
                }
                return { count };
            },
        },
    };
    const app = express();
    app.use(express.json());
    app.use((req, _res, next) => {
        (req as any).user = { id: 'u1' };
        next();
    });
    app.use('/notifications', createNotificationsRouter(db));
    const server = http.createServer(app);
    await new Promise<void>((r) => server.listen(0, '127.0.0.1', () => r()));
    const addr = server.address() as { port: number };
    const call = async (method: string, path: string, body?: any) => {
        const res = await fetch(`http://127.0.0.1:${addr.port}${path}`, {
            method,
            headers: { 'content-type': 'application/json' },
            body: body !== undefined ? JSON.stringify(body) : undefined,
        });
        return { status: res.status, body: await res.json() };
    };
    try {
        const listA = await call('GET', '/notifications?projectId=p_A');
        assert.deepEqual(listA.body.items.map((x: any) => x.id).sort(), ['n_pA', 'n_trial']);
        assert.equal(listA.body.unreadCount, 2);

        const listB = await call('GET', '/notifications?projectId=p_B');
        assert.deepEqual(listB.body.items.map((x: any) => x.id).sort(), ['n_pB', 'n_trial']);

        await call('POST', '/notifications/read', { all: true, projectId: 'p_A' });
        assert.equal(rows.find((r) => r.id === 'n_pA').isRead, true);
        assert.equal(rows.find((r) => r.id === 'n_pB').isRead, false, 'marking p_A read must NOT affect p_B');
    } finally {
        server.closeAllConnections?.();
        await new Promise<void>((r) => server.close(() => r()));
    }
});

test('notifications /clear supports ids batch delete and all=true clear all within scope', async () => {
    let rows: any[] = [
        { id: 'n1', userId: 'u1', projectId: 'p1', type: 'auto_post_published', title: '1', message: 'A', isRead: false, createdAt: new Date() },
        { id: 'n2', userId: 'u1', projectId: 'p1', type: 'auto_post_published', title: '2', message: 'B', isRead: true, createdAt: new Date() },
        { id: 'n3', userId: 'u1', projectId: 'p1', type: 'auto_post_published', title: '3', message: 'C', isRead: false, createdAt: new Date() },
        { id: 'n4', userId: 'u2', projectId: 'p1', type: 'auto_post_published', title: 'Other', message: 'D', isRead: false, createdAt: new Date() },
    ];
    const db: any = {
        notification: {
            deleteMany: async (a: any) => {
                const before = rows.length;
                rows = rows.filter((r) => {
                    if (r.userId !== a.where.userId) return true;
                    if (a.where.id?.in && !a.where.id.in.includes(r.id)) return true;
                    if (a.where.isRead !== undefined && r.isRead !== a.where.isRead) return true;
                    return false;
                });
                return { count: before - rows.length };
            },
        },
    };
    const app = express();
    app.use(express.json());
    app.use((req, _res, next) => {
        (req as any).user = { id: 'u1' };
        next();
    });
    app.use('/notifications', createNotificationsRouter(db));
    const server = http.createServer(app);
    await new Promise<void>((r) => server.listen(0, '127.0.0.1', () => r()));
    const addr = server.address() as { port: number };
    try {
        const resSel = await fetch(`http://127.0.0.1:${addr.port}/notifications/clear`, {
            method: 'POST',
            headers: { 'content-type': 'application/json' },
            body: JSON.stringify({ ids: ['n1', 'n3'], projectId: 'p1' }),
        });
        const selJson: any = await resSel.json();
        assert.equal(resSel.status, 200);
        assert.equal(selJson.cleared, 2);
        assert.deepEqual(rows.map((r) => r.id), ['n2', 'n4']);

        const resAll = await fetch(`http://127.0.0.1:${addr.port}/notifications/clear`, {
            method: 'POST',
            headers: { 'content-type': 'application/json' },
            body: JSON.stringify({ all: true, projectId: 'p1' }),
        });
        const allJson: any = await resAll.json();
        assert.equal(resAll.status, 200);
        assert.equal(allJson.cleared, 1);
        assert.deepEqual(rows.map((r) => r.id), ['n4']);
    } finally {
        server.closeAllConnections?.();
        await new Promise<void>((r) => server.close(() => r()));
    }
});

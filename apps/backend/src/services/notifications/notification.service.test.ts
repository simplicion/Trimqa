/**
 * Run: npx tsx --test apps/backend/src/services/notifications/notification.service.test.ts
 */
import test from 'node:test';
import assert from 'node:assert/strict';
import express from 'express';
import http from 'http';
import {
    NotificationService,
    inferNotificationCategory,
    setNotificationTestHooks,
} from './notification.service';
import { createNotificationsRouter } from '../../api/v1/social-media/notifications/notifications.routes';

test('inferNotificationCategory covers all product, automation, billing, and lead event types', () => {
    assert.equal(inferNotificationCategory('video_render_completed'), 'videoRenders');
    assert.equal(inferNotificationCategory('video_render_failed'), 'videoRenders');
    assert.equal(inferNotificationCategory('calendar_ready'), 'calendarAndPosts');
    assert.equal(inferNotificationCategory('auto_post_published'), 'calendarAndPosts');
    assert.equal(inferNotificationCategory('post_outlier'), 'calendarAndPosts');
    assert.equal(inferNotificationCategory('trend_ready'), 'trendsAndResearch');
    assert.equal(inferNotificationCategory('library_import'), 'trendsAndResearch');
    assert.equal(inferNotificationCategory('shared_content_ready'), 'trendsAndResearch');
    assert.equal(inferNotificationCategory('lead_captured'), 'leadsAndEngagement');
    assert.equal(inferNotificationCategory('social_lead_qualified'), 'leadsAndEngagement');
    assert.equal(inferNotificationCategory('trial_expiring'), 'billingAndSecurity');
    assert.equal(inferNotificationCategory('billing_activated'), 'billingAndSecurity');
    assert.equal(inferNotificationCategory('account_reauth'), 'billingAndSecurity');
});

test('NotificationService respects preferences, enforces mandatory billing/security alerts, and deduplicates bursts', async () => {
    const createdRows: any[] = [];
    const pushedMessages: any[] = [];
    const userState: Record<string, any> = {
        u1: {
            id: 'u1',
            billingMetadata: {
                notificationPrefs: {
                    videoRenders: false,
                    calendarAndPosts: true,
                    trendsAndResearch: true,
                    leadsAndEngagement: true,
                },
            },
        },
    };

    const fakeDb: any = {
        user: {
            findUnique: async ({ where }: any) => userState[where.id] || null,
            update: async ({ where, data }: any) => {
                userState[where.id] = { ...(userState[where.id] || { id: where.id }), ...data };
                return userState[where.id];
            },
        },
        notification: {
            create: async ({ data }: any) => {
                const row = { id: `n_${createdRows.length + 1}`, ...data, isRead: false, createdAt: new Date() };
                createdRows.push(row);
                return row;
            },
        },
    };

    setNotificationTestHooks({
        db: fakeDb,
        sendPush: async (p: any) => {
            pushedMessages.push(p);
            return { sent: 1, failed: 0 };
        },
    });

    try {
        // 1. Muted category skips OS push but still saves in-app row
        const muted = await NotificationService.dispatch({
            userId: 'u1',
            projectId: 'p1',
            type: 'video_render_completed',
            title: '2D Video Ready',
            message: 'Render finished',
            route: '/video-agent/j1',
        });
        assert.equal(muted.inAppCreated, true);
        assert.equal(muted.pushSent, 0);
        assert.equal(muted.skippedByPreference, true);

        // 2. Enabled category persists in-app AND sends FCM push with normalized route
        const enabled = await NotificationService.dispatch({
            userId: 'u1',
            projectId: 'p1',
            type: 'trend_ready',
            title: 'Trend Report Ready',
            message: 'Top angles found',
            route: '/trend-lab/reports/tr1?projectId=p1',
        });
        assert.equal(enabled.inAppCreated, true);
        assert.equal(enabled.pushSent, 1);
        assert.equal(pushedMessages[0].data.route, '/trend-lab/reports/tr1?projectId=p1');

        // 3. Dedupe key prevents duplicate dispatch inside the window
        const first = await NotificationService.dispatch({
            userId: 'u1',
            type: 'lead_captured',
            title: 'New Lead',
            message: 'Lead found',
            route: '/inbox?tab=leads',
            dedupeKey: 'lead_scan:u1:p1',
        });
        const second = await NotificationService.dispatch({
            userId: 'u1',
            type: 'lead_captured',
            title: 'New Lead',
            message: 'Lead found',
            route: '/inbox?tab=leads',
            dedupeKey: 'lead_scan:u1:p1',
        });
        assert.equal(first.inAppCreated, true);
        assert.equal(second.deduped, true);
        assert.equal(second.inAppCreated, false);

        // 4. Critical billing & security cannot be silenced
        const critical = await NotificationService.dispatch({
            userId: 'u1',
            type: 'account_reauth',
            title: 'Reconnect Instagram',
            message: 'Token expired',
            route: '/projects/p1/accounts',
        });
        assert.equal(critical.inAppCreated, true);
        assert.equal(critical.pushSent, 1);
    } finally {
        setNotificationTestHooks(null);
    }
});

test('notifications HTTP router exposes preferences GET/PUT and DELETE /:id with user isolation', async () => {
    const rows: any[] = [
        { id: 'n1', userId: 'u1', projectId: 'p1', type: 'trend_ready', title: 'T1', message: 'M1', isRead: false, createdAt: new Date() },
        { id: 'n2', userId: 'u2', projectId: 'p2', type: 'trend_ready', title: 'T2', message: 'Secret', isRead: false, createdAt: new Date() },
    ];
    const userState: Record<string, any> = {
        u1: { id: 'u1', billingMetadata: {} },
        u2: { id: 'u2', billingMetadata: {} },
    };
    const db: any = {
        user: {
            findUnique: async ({ where }: any) => userState[where.id] || null,
            update: async ({ where, data }: any) => {
                userState[where.id] = { ...(userState[where.id] || { id: where.id }), ...data };
                return userState[where.id];
            },
        },
        notification: {
            findMany: async ({ where }: any) => rows.filter((r) => r.userId === where.userId),
            updateMany: async () => ({ count: 0 }),
            deleteMany: async ({ where }: any) => {
                const before = rows.length;
                for (let i = rows.length - 1; i >= 0; i--) {
                    if (rows[i].id === where.id && rows[i].userId === where.userId) rows.splice(i, 1);
                }
                return { count: before - rows.length };
            },
        },
    };
    setNotificationTestHooks({ db });
    const app = express();
    app.use(express.json());
    app.use((req, _res, next) => {
        if (req.headers['x-test-user']) (req as any).user = { id: String(req.headers['x-test-user']) };
        next();
    });
    app.use('/notifications', createNotificationsRouter(db));
    const server = http.createServer(app);
    await new Promise<void>((r) => server.listen(0, '127.0.0.1', () => r()));
    const port = (server.address() as any).port;
    try {
        const prefPut = await fetch(`http://127.0.0.1:${port}/notifications/preferences`, {
            method: 'PUT',
            headers: { 'content-type': 'application/json', 'x-test-user': 'u1' },
            body: JSON.stringify({ trendsAndResearch: false, billingAndSecurity: false }),
        });
        assert.equal(prefPut.status, 200);
        const prefJson: any = await prefPut.json();
        assert.equal(prefJson.preferences.trendsAndResearch, false);
        assert.equal(prefJson.preferences.billingAndSecurity, true, 'billingAndSecurity stays forced true');

        // User 1 cannot delete User 2's notification
        const delOther = await fetch(`http://127.0.0.1:${port}/notifications/n2`, {
            method: 'DELETE',
            headers: { 'x-test-user': 'u1' },
        });
        assert.equal((await delOther.json() as any).deleted, 0);
        assert.equal(rows.length, 2);

        const delOwn = await fetch(`http://127.0.0.1:${port}/notifications/n1`, {
            method: 'DELETE',
            headers: { 'x-test-user': 'u1' },
        });
        assert.equal((await delOwn.json() as any).deleted, 1);
        assert.equal(rows.length, 1);

        // Clear read notifications only
        rows.push(
            { id: 'n3', userId: 'u1', projectId: 'p1', type: 'trend_ready', title: 'Read1', message: 'M', isRead: true, createdAt: new Date() },
            { id: 'n4', userId: 'u1', projectId: 'p1', type: 'trend_ready', title: 'Unread1', message: 'M', isRead: false, createdAt: new Date() },
        );
        const origDeleteMany = db.notification.deleteMany;
        db.notification.deleteMany = async ({ where }: any) => {
            const before = rows.length;
            for (let i = rows.length - 1; i >= 0; i--) {
                const r = rows[i];
                if (where.userId && r.userId !== where.userId) continue;
                if (where.isRead !== undefined && r.isRead !== where.isRead) continue;
                if (where.id && r.id !== where.id) continue;
                rows.splice(i, 1);
            }
            return { count: before - rows.length };
        };
        const clearRes = await fetch(`http://127.0.0.1:${port}/notifications/clear`, {
            method: 'POST',
            headers: { 'content-type': 'application/json', 'x-test-user': 'u1' },
            body: JSON.stringify({ projectId: 'p1' }),
        });
        assert.equal(clearRes.status, 200);
        assert.equal((await clearRes.json() as any).cleared, 1);
        assert.ok(rows.some((r) => r.id === 'n4'), 'unread notification must survive clear');
        assert.ok(!rows.some((r) => r.id === 'n3'), 'read notification must be deleted');
        db.notification.deleteMany = origDeleteMany;
    } finally {
        setNotificationTestHooks(null);
        server.closeAllConnections?.();
        await new Promise<void>((r) => server.close(() => r()));
    }
});

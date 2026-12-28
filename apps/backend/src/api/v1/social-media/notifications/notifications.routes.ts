/**
 * In-app Notification Center endpoints.
 * Mounted at /api/v1/social-media/notifications
 *
 *   GET  /       Lists the signed-in user's notifications (auto-posted, ready-to-review, failed, scheduled)
 *   POST /read   Marks selected IDs (or all) as read
 */
import { Router, Request, Response } from 'express';
import { prisma } from '@workspace/db';
import { z } from 'zod';
import { NotificationService } from '../../../../services/notifications/notification.service';

const ACCOUNT_LEVEL_NOTIFICATION_TYPES = [
    'trial_active',
    'trial_expiring',
    'trial_expired',
    'billing_activated',
    'subscription_expired',
    'billing_paused',
    'billing_reactivated',
    'extra_project_activated',
];

const PreferencesPatchSchema = z.object({
    videoRenders: z.boolean().optional(),
    calendarAndPosts: z.boolean().optional(),
    trendsAndResearch: z.boolean().optional(),
    leadsAndEngagement: z.boolean().optional(),
});

const MarkReadSchema = z.object({
    all: z.boolean().optional(),
    ids: z.array(z.string().min(1).max(128)).max(100).optional(),
    projectId: z.string().trim().min(1).max(128).optional(),
});

function buildNotificationScopeWhere(userId: string, projectId: string): Record<string, unknown> {
    if (!projectId) return { userId };
    return {
        userId,
        OR: [
            { projectId },
            { projectId: null, type: { in: ACCOUNT_LEVEL_NOTIFICATION_TYPES } },
        ],
    };
}

export function createNotificationsRouter(dbOverride?: any) {
    const router = Router();
    const db = () => dbOverride ?? (prisma as any);

    router.get('/', async (req: Request, res: Response) => {
        try {
            const userId = (req as any).user?.id;
            if (!userId) return res.status(401).json({ success: false, code: 'UNAUTHORIZED', error: 'Authentication required.' });
            const limit = Math.min(50, Math.max(1, Number(req.query.limit) || 25));
            const projectId = typeof req.query.projectId === 'string' ? req.query.projectId.trim() : '';
            const where = buildNotificationScopeWhere(userId, projectId);
            const [items, unreadCount] = await Promise.all([
                db().notification.findMany({
                    where,
                    orderBy: [{ createdAt: 'desc' }],
                    take: limit,
                }),
                typeof db().notification.count === 'function'
                    ? db().notification.count({ where: { ...where, isRead: false } })
                    : Promise.resolve(0),
            ]);
            const resolvedUnread = typeof db().notification.count === 'function'
                ? unreadCount
                : items.filter((n: any) => !n.isRead).length;
            return res.json({ success: true, items, unreadCount: resolvedUnread });
        } catch (err: any) {
            console.error('[notifications.routes] list failed:', err?.message || err);
            return res.status(500).json({ success: false, error: 'Could not load notifications.' });
        }
    });

    router.post('/read', async (req: Request, res: Response) => {
        try {
            const userId = (req as any).user?.id;
            if (!userId) return res.status(401).json({ success: false, code: 'UNAUTHORIZED', error: 'Authentication required.' });
            const parsed = MarkReadSchema.safeParse(req.body ?? {});
            if (!parsed.success) {
                return res.status(400).json({ success: false, code: 'INVALID_BODY', error: 'Invalid mark-read request.' });
            }
            const all = parsed.data.all === true;
            const ids = parsed.data.ids ?? [];
            const projectId = parsed.data.projectId?.trim() || '';
            const scopeWhere = buildNotificationScopeWhere(userId, projectId);
            if (all) {
                await db().notification.updateMany({ where: { ...scopeWhere, isRead: false }, data: { isRead: true } });
            } else if (ids.length > 0) {
                await db().notification.updateMany({ where: { ...scopeWhere, id: { in: ids } }, data: { isRead: true } });
            }
            return res.json({ success: true });
        } catch (err: any) {
            console.error('[notifications.routes] mark read failed:', err?.message || err);
            return res.status(500).json({ success: false, error: 'Could not update notifications.' });
        }
    });

    router.get('/preferences', async (req: Request, res: Response) => {
        try {
            const userId = (req as any).user?.id;
            if (!userId) return res.status(401).json({ success: false, code: 'UNAUTHORIZED', error: 'Authentication required.' });
            const preferences = await NotificationService.getPreferences(String(userId));
            return res.json({ success: true, preferences });
        } catch (err: any) {
            console.error('[notifications.routes] get preferences failed:', err?.message || err);
            return res.status(500).json({ success: false, error: 'Could not load notification preferences.' });
        }
    });

    router.put('/preferences', async (req: Request, res: Response) => {
        try {
            const userId = (req as any).user?.id;
            if (!userId) return res.status(401).json({ success: false, code: 'UNAUTHORIZED', error: 'Authentication required.' });
            const parsed = PreferencesPatchSchema.safeParse(req.body ?? {});
            if (!parsed.success) {
                return res.status(400).json({ success: false, code: 'INVALID_BODY', error: 'Invalid preferences payload.' });
            }
            const preferences = await NotificationService.updatePreferences(String(userId), parsed.data);
            return res.json({ success: true, preferences });
        } catch (err: any) {
            console.error('[notifications.routes] update preferences failed:', err?.message || err);
            return res.status(500).json({ success: false, error: 'Could not save notification preferences.' });
        }
    });

    router.delete('/:id', async (req: Request, res: Response) => {
        try {
            const userId = (req as any).user?.id;
            if (!userId) return res.status(401).json({ success: false, code: 'UNAUTHORIZED', error: 'Authentication required.' });
            const result = await db().notification.deleteMany({ where: { id: String(req.params.id), userId: String(userId) } });
            return res.json({ success: true, deleted: Number(result?.count ?? 0) });
        } catch (err: any) {
            console.error('[notifications.routes] delete failed:', err?.message || err);
            return res.status(500).json({ success: false, error: 'Could not delete notification.' });
        }
    });

    router.post('/clear', async (req: Request, res: Response) => {
        try {
            const userId = (req as any).user?.id;
            if (!userId) return res.status(401).json({ success: false, code: 'UNAUTHORIZED', error: 'Authentication required.' });
            const projectId = typeof req.body?.projectId === 'string' ? req.body.projectId.trim() : '';
            const scopeWhere = buildNotificationScopeWhere(String(userId), projectId);
            const result = await db().notification.deleteMany({ where: { ...scopeWhere, isRead: true } });
            return res.json({ success: true, cleared: Number(result?.count ?? 0) });
        } catch (err: any) {
            console.error('[notifications.routes] clear failed:', err?.message || err);
            return res.status(500).json({ success: false, error: 'Could not clear notifications.' });
        }
    });

    return router;
}

export default createNotificationsRouter();

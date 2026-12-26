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

const ACCOUNT_LEVEL_NOTIFICATION_TYPES = [
    'trial_active',
    'trial_expired',
    'billing_activated',
    'subscription_expired',
];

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

    return router;
}

export default createNotificationsRouter();

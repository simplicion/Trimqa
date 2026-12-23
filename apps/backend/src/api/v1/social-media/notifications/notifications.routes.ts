/**
 * In-app Notification Center endpoints.
 * Mounted at /api/v1/social-media/notifications
 *
 *   GET  /       Lists the signed-in user's notifications (auto-posted, ready-to-review, failed, scheduled)
 *   POST /read   Marks selected IDs (or all) as read
 */
import { Router, Request, Response } from 'express';
import { prisma } from '@workspace/db';

export function createNotificationsRouter(dbOverride?: any) {
    const router = Router();
    const db = () => dbOverride ?? (prisma as any);

    router.get('/', async (req: Request, res: Response) => {
        try {
            const userId = (req as any).user?.id;
            if (!userId) return res.status(401).json({ success: false, code: 'UNAUTHORIZED', error: 'Authentication required.' });
            const limit = Math.min(50, Math.max(1, Number(req.query.limit) || 25));
            const items = await db().notification.findMany({
                where: { userId },
                orderBy: [{ createdAt: 'desc' }],
                take: limit,
            });
            const unreadCount = items.filter((n: any) => !n.isRead).length;
            return res.json({ success: true, items, unreadCount });
        } catch (err: any) {
            console.error('[notifications.routes] list failed:', err?.message || err);
            return res.status(500).json({ success: false, error: 'Could not load notifications.' });
        }
    });

    router.post('/read', async (req: Request, res: Response) => {
        try {
            const userId = (req as any).user?.id;
            if (!userId) return res.status(401).json({ success: false, code: 'UNAUTHORIZED', error: 'Authentication required.' });
            const all = req.body?.all === true;
            const ids = Array.isArray(req.body?.ids) ? req.body.ids.map(String).filter(Boolean) : [];
            if (all) {
                await db().notification.updateMany({ where: { userId, isRead: false }, data: { isRead: true } });
            } else if (ids.length > 0) {
                await db().notification.updateMany({ where: { userId, id: { in: ids } }, data: { isRead: true } });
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

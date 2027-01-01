/**
 * In-app Notification Center endpoints.
 * Mounted at /api/v1/social-media/notifications
 *
 *   GET  /       Lists the signed-in user's notifications (auto-posted, ready-to-review, failed, scheduled)
 *   POST /read   Marks selected IDs (or all) as read
 */
import { Router, Request, Response } from 'express';
import { bumpNamespaceVersion, getNamespaceVersion, getOrSetCacheJson, prisma } from '@workspace/db';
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
            if (projectId && !dbOverride) {
                const pVer = await getNamespaceVersion(`proj:${userId}`).catch(() => '1');
                const owned = await getOrSetCacheJson<boolean>(
                    `proj:scope:v${pVer}:${userId}:${projectId}`,
                    20,
                    async () => {
                        const row = await (prisma as any).project?.findFirst?.({
                            where: { id: projectId, userId, deletedAt: null },
                            select: { id: true },
                        });
                        return Boolean(row?.id);
                    },
                    { l1CapSec: 5, shouldCache: (v) => v === true },
                );
                if (!owned) {
                    return res.status(404).json({ success: false, code: 'PROJECT_NOT_FOUND', error: 'Project not found.' });
                }
            }
            const searchQuery = typeof req.query.q === 'string' ? req.query.q.trim().toLowerCase() : '';
            const typeFilter = typeof req.query.type === 'string' ? req.query.type.trim().toLowerCase() : '';
            const baseWhere = buildNotificationScopeWhere(userId, projectId);
            const where: Record<string, unknown> = { ...baseWhere };
            if (searchQuery) {
                where.AND = [
                    baseWhere,
                    {
                        OR: [
                            { title: { contains: searchQuery, mode: 'insensitive' } },
                            { message: { contains: searchQuery, mode: 'insensitive' } },
                        ],
                    },
                ];
            }

            const loadNotifs = async () => {
                const [rawItems, unreadCount] = await Promise.all([
                    db().notification.findMany({
                        where: searchQuery ? where : baseWhere,
                        orderBy: [{ createdAt: 'desc' }],
                        take: typeFilter || searchQuery ? 50 : limit,
                    }),
                    typeof db().notification.count === 'function'
                        ? db().notification.count({ where: { ...baseWhere, isRead: false } })
                        : Promise.resolve(0),
                ]);
                const filtered = (Array.isArray(rawItems) ? rawItems : []).filter((n: any) => {
                    if (searchQuery) {
                        const hay = `${String(n?.title || '')} ${String(n?.message || '')}`.toLowerCase();
                        if (!hay.includes(searchQuery)) return false;
                    }
                    if (typeFilter && typeFilter !== 'all') {
                        const t = String(n?.type || '').toLowerCase();
                        if (typeFilter === 'failed') {
                            return t.includes('failed') || t.includes('skipped') || t.includes('error') || t.includes('quota_paused');
                        }
                        if (typeFilter === 'automation') {
                            return t.includes('auto_') || t.includes('automation_') || t.includes('calendar');
                        }
                        if (typeFilter === 'studio') {
                            return t.includes('video_') || t.includes('library');
                        }
                        if (typeFilter === 'published') {
                            return t === 'auto_post_published' || t.includes('publish') || t === 'post_outlier';
                        }
                        return t === typeFilter;
                    }
                    return true;
                });
                const items = filtered.slice(0, limit);
                const resolvedUnread = typeof db().notification.count === 'function'
                    ? unreadCount
                    : items.filter((n: any) => !n.isRead).length;
                return { success: true, items, unreadCount: resolvedUnread };
            };

            if (!dbOverride && !searchQuery) {
                const ver = await getNamespaceVersion(`notif:${userId}`);
                const cached = await getOrSetCacheJson(
                    `notif:list:v${ver}:${userId}:${projectId || 'all'}:${typeFilter || 'all'}:${limit}`,
                    25,
                    loadNotifs,
                    { l1CapSec: 5 },
                );
                return res.json(cached);
            }
            return res.json(await loadNotifs());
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
            const ids = Array.isArray(req.body?.ids)
                ? req.body.ids.map((v: any) => String(v || '').trim()).filter(Boolean)
                : [];
            const all = req.body?.all === true;
            const whereClause =
                ids.length > 0
                    ? { ...scopeWhere, id: { in: ids } }
                    : all
                      ? scopeWhere
                      : { ...scopeWhere, isRead: true };
            const result = await db().notification.deleteMany({ where: whereClause });
            return res.json({ success: true, cleared: Number(result?.count ?? 0) });
        } catch (err: any) {
            console.error('[notifications.routes] clear failed:', err?.message || err);
            return res.status(500).json({ success: false, error: 'Could not clear notifications.' });
        }
    });

    return router;
}

export default createNotificationsRouter();

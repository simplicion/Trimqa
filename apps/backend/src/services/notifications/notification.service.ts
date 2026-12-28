import { prisma } from '@workspace/db';
import {
    setSocialNotificationDispatcher,
    type NotificationCategory,
    type NotificationDispatchPayload,
} from '@workspace/social-media';
import { sendPushToUser } from '../push/fcm.service';

export interface NotificationPreferences {
    videoRenders: boolean;
    calendarAndPosts: boolean;
    trendsAndResearch: boolean;
    leadsAndEngagement: boolean;
    billingAndSecurity: boolean;
}

export const DEFAULT_NOTIFICATION_PREFERENCES: NotificationPreferences = {
    videoRenders: true,
    calendarAndPosts: true,
    trendsAndResearch: true,
    leadsAndEngagement: true,
    billingAndSecurity: true,
};

let notifDbOverride: any = null;
let pushFnOverride: typeof sendPushToUser | null = null;
const recentDedupeMap = new Map<string, number>();

export function setNotificationTestHooks(hooks: { db?: any; sendPush?: typeof sendPushToUser } | null) {
    notifDbOverride = hooks?.db ?? null;
    pushFnOverride = hooks?.sendPush ?? null;
    recentDedupeMap.clear();
}

function getNotifDb(): any {
    return notifDbOverride ?? (prisma as any);
}

function parseMeta(raw: unknown): Record<string, any> {
    if (!raw || typeof raw !== 'object') return {};
    return raw as Record<string, any>;
}

export function inferNotificationCategory(type: string): NotificationCategory {
    const t = String(type || '').toLowerCase();
    if (t.startsWith('video_render')) return 'videoRenders';
    if (
        t.startsWith('calendar_') ||
        t.startsWith('carousel_') ||
        t.startsWith('auto_post_') ||
        t.startsWith('social_publish') ||
        t.startsWith('social_post') ||
        t === 'post_outlier'
    ) {
        return 'calendarAndPosts';
    }
    if (t.startsWith('trend_') || t.startsWith('shared_content_') || t.startsWith('library_')) {
        return 'trendsAndResearch';
    }
    if (t.startsWith('lead_') || t.startsWith('inbox_') || t.startsWith('social_lead_')) {
        return 'leadsAndEngagement';
    }
    if (
        t.startsWith('trial_') ||
        t.startsWith('billing_') ||
        t.startsWith('subscription_') ||
        t.startsWith('extra_project_') ||
        t.startsWith('account_reauth')
    ) {
        return 'billingAndSecurity';
    }
    return 'calendarAndPosts';
}

export class NotificationService {
    static async getPreferences(userId: string): Promise<NotificationPreferences> {
        const db = getNotifDb();
        const user = db.user?.findUnique
            ? await db.user.findUnique({ where: { id: userId }, select: { billingMetadata: true } }).catch(() => null)
            : null;
        const meta = parseMeta(user?.billingMetadata);
        const prefs = parseMeta(meta.notificationPrefs);
        return {
            videoRenders: prefs.videoRenders !== false,
            calendarAndPosts: prefs.calendarAndPosts !== false,
            trendsAndResearch: prefs.trendsAndResearch !== false,
            leadsAndEngagement: prefs.leadsAndEngagement !== false,
            billingAndSecurity: true, // critical billing & security alerts stay enabled
        };
    }

    static async updatePreferences(
        userId: string,
        patch: Partial<NotificationPreferences>,
    ): Promise<NotificationPreferences> {
        const db = getNotifDb();
        const user = db.user?.findUnique
            ? await db.user.findUnique({ where: { id: userId }, select: { billingMetadata: true } }).catch(() => null)
            : null;
        const prevMeta = parseMeta(user?.billingMetadata);
        const prevPrefs = parseMeta(prevMeta.notificationPrefs);
        const nextPrefs: NotificationPreferences = {
            videoRenders: typeof patch.videoRenders === 'boolean' ? patch.videoRenders : prevPrefs.videoRenders !== false,
            calendarAndPosts: typeof patch.calendarAndPosts === 'boolean' ? patch.calendarAndPosts : prevPrefs.calendarAndPosts !== false,
            trendsAndResearch: typeof patch.trendsAndResearch === 'boolean' ? patch.trendsAndResearch : prevPrefs.trendsAndResearch !== false,
            leadsAndEngagement: typeof patch.leadsAndEngagement === 'boolean' ? patch.leadsAndEngagement : prevPrefs.leadsAndEngagement !== false,
            billingAndSecurity: true,
        };
        if (db.user?.update) {
            await db.user.update({
                where: { id: userId },
                data: {
                    billingMetadata: {
                        ...prevMeta,
                        notificationPrefs: nextPrefs,
                    },
                },
            });
        }
        return nextPrefs;
    }

    static async dispatch(payload: NotificationDispatchPayload): Promise<{
        inAppCreated: boolean;
        pushSent: number;
        deduped?: boolean;
        skippedByPreference?: boolean;
    }> {
        const userId = String(payload.userId || '').trim();
        if (!userId) return { inAppCreated: false, pushSent: 0 };

        // 1. Deduplication guard (prevents duplicate alerts during retry storms / webhook replays)
        if (payload.dedupeKey) {
            const now = Date.now();
            const windowMs = Math.max(5_000, payload.dedupeWindowMs ?? 10 * 60_000);
            const fullKey = `${userId}:${payload.dedupeKey}`;
            const exp = recentDedupeMap.get(fullKey);
            if (exp && exp > now) {
                return { inAppCreated: false, pushSent: 0, deduped: true };
            }
            recentDedupeMap.set(fullKey, now + windowMs);
            if (recentDedupeMap.size > 5000) {
                for (const [k, v] of recentDedupeMap.entries()) {
                    if (v <= now) recentDedupeMap.delete(k);
                }
            }
        }

        const category = payload.category ?? inferNotificationCategory(payload.type);
        const channels = payload.channels ?? ['in_app', 'push'];
        const db = getNotifDb();

        // 2. Always persist in-app notification row unless caller opted out
        let inAppCreated = false;
        const resolvedLink = payload.link ?? payload.route ?? null;
        if (channels.includes('in_app') && db.notification?.create) {
            try {
                await db.notification.create({
                    data: {
                        userId,
                        projectId: payload.projectId ?? null,
                        title: String(payload.title || '').slice(0, 180),
                        message: String(payload.message || '').slice(0, 1000),
                        type: String(payload.type || 'system'),
                        link: resolvedLink,
                    },
                });
                inAppCreated = true;
            } catch (err: any) {
                console.warn('[NotificationService] in-app persist failed:', err?.message || err);
            }
        }

        // 3. Check per-category push preference before sending OS push
        let pushEnabled = true;
        if (!payload.skipPreferenceCheck && category !== 'billingAndSecurity') {
            const prefs = await this.getPreferences(userId);
            pushEnabled = prefs[category] !== false;
        }
        if (!channels.includes('push') || !pushEnabled) {
            return {
                inAppCreated,
                pushSent: 0,
                skippedByPreference: !pushEnabled,
            };
        }

        const pushData: Record<string, string> = {
            type: String(payload.type || 'system'),
            ...(payload.projectId ? { projectId: String(payload.projectId) } : {}),
            ...(payload.route ? { route: String(payload.route) } : {}),
            ...(resolvedLink ? { link: String(resolvedLink) } : {}),
            ...(payload.data || {}),
        };

        try {
            const sendFn = pushFnOverride ?? sendPushToUser;
            const res = await sendFn({
                userId,
                title: payload.title,
                body: payload.message,
                data: pushData,
            });
            return { inAppCreated, pushSent: res.sent };
        } catch {
            return { inAppCreated, pushSent: 0 };
        }
    }
}

let installed = false;
export function installSocialNotificationDispatcher(): void {
    setSocialNotificationDispatcher(async (payload) => {
        await NotificationService.dispatch(payload);
    });
    if (!installed) {
        installed = true;
    }
}

import { prisma } from '@workspace/db';
import { getDb } from '../publishing/http';

export type NotificationCategory =
    | 'videoRenders'
    | 'calendarAndPosts'
    | 'trendsAndResearch'
    | 'leadsAndEngagement'
    | 'billingAndSecurity';

export interface NotificationDispatchPayload {
    userId: string;
    projectId?: string | null;
    type: string;
    category?: NotificationCategory;
    title: string;
    message: string;
    link?: string;
    route?: string;
    data?: Record<string, string>;
    dedupeKey?: string;
    dedupeWindowMs?: number;
    channels?: Array<'in_app' | 'push'>;
    skipPreferenceCheck?: boolean;
}

export type SocialNotificationDispatcherFn = (payload: NotificationDispatchPayload) => Promise<void>;

let externalDispatcher: SocialNotificationDispatcherFn | null = null;

/** Registers the full backend NotificationService dispatcher (in-app DB + FCM push + dedupe). */
export function setSocialNotificationDispatcher(fn: SocialNotificationDispatcherFn | null): void {
    externalDispatcher = fn;
}

/**
 * Emits a notification from any `@workspace/social-media` service.
 * When running inside the Express backend, forwards to `NotificationService.dispatch` (writes DB row + sends FCM push).
 * In standalone domain unit tests without the backend installed, falls back cleanly to `getDb().notification.create`.
 */
export async function dispatchSocialNotification(payload: NotificationDispatchPayload): Promise<void> {
    if (externalDispatcher) {
        await externalDispatcher(payload).catch(() => {});
        return;
    }
    const db = getDb() || (prisma as any);
    if (!db?.notification?.create) return;
    const channels = payload.channels ?? ['in_app', 'push'];
    if (!channels.includes('in_app')) return;
    await db.notification
        .create({
            data: {
                userId: payload.userId,
                projectId: payload.projectId ?? null,
                title: payload.title,
                message: payload.message,
                type: payload.type,
                link: payload.link ?? payload.route ?? null,
            },
        })
        .catch(() => {});
}

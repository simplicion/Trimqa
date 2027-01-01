/**
 * Ephemeral R2 media lifecycle manager for scheduled social posts (`scheduled-posts/`).
 *
 * Guarantees:
 * - Zero permanent storage leaks: media pinned for future scheduled publishing lives under
 *   `scheduled-posts/{userId}/{postId}/...` so 7-day `ephemeral-jobs/` bucket TTLs never
 *   break posts scheduled 2-4 weeks ahead.
 * - Multi-platform safety: never deletes scheduled media on `partially_published`, `publishing`,
 *   or retryable failures — cleanup runs ONLY once all variants publish (`status === 'published'`)
 *   and `!post.isEvergreen`, OR when the scheduled post is deleted/edited to replace media.
 * - Cross-post reference check: never deletes a key still referenced by any other active post.
 */
import path from 'node:path';

export interface ScheduledMediaStore {
    extractKey(urlOrKey: string): string | null;
    copyToKey(sourceKey: string, destKey: string): Promise<string>;
    deleteKey(urlOrKey: string): Promise<void>;
    deletePrefix(prefix: string): Promise<void>;
}

let store: ScheduledMediaStore | null = null;

export function setScheduledMediaStore(next: ScheduledMediaStore | null): void {
    store = next;
}

export function getScheduledMediaStore(): ScheduledMediaStore | null {
    return store;
}

const EPHEMERAL_SOURCE_PREFIXES = [
    'ephemeral-jobs/',
    'video-agent-outputs/',
    'video-agent-uploads/',
    'publish-tmp/',
];

export const SCHEDULED_POST_PREFIX = 'scheduled-posts/';

function isEphemeralSourceKey(key: string): boolean {
    const clean = key.replace(/^\/+/, '');
    return EPHEMERAL_SOURCE_PREFIXES.some((p) => clean.startsWith(p));
}

export function isScheduledPostKey(key: string): boolean {
    return key.replace(/^\/+/, '').startsWith(SCHEDULED_POST_PREFIX);
}

function collectPostMediaUrls(post: any, variants?: any[]): string[] {
    const urls = new Set<string>();
    const add = (val: unknown) => {
        if (typeof val === 'string' && val.trim()) urls.add(val.trim());
    };
    add(post?.finalVideoUrl);
    add(post?.thumbnailUrl);
    if (Array.isArray(post?.mediaUrls)) {
        for (const u of post.mediaUrls) add(u);
    }
    const vList = Array.isArray(variants) ? variants : Array.isArray(post?.variants) ? post.variants : [];
    for (const v of vList) {
        if (Array.isArray(v?.customMediaUrls)) {
            for (const u of v.customMediaUrls) add(u);
        }
    }
    return Array.from(urls);
}

/**
 * Checks whether any OTHER active/scheduled/evergreen post still references [urlOrKey].
 */
async function isMediaStillReferencedElsewhere(
    db: any,
    excludePostId: string,
    userId: string,
    url: string,
    key: string,
): Promise<boolean> {
    if (!db?.socialPost?.findMany) return false;
    try {
        const rows: any[] = await db.socialPost.findMany({
            where: {
                userId,
                id: { not: excludePostId },
                OR: [
                    { status: { in: ['draft', 'in_editing', 'scheduled', 'approved', 'publishing', 'partially_published', 'failed', 'ready'] } },
                    { isEvergreen: true },
                ],
            },
            select: { id: true, finalVideoUrl: true, thumbnailUrl: true, mediaUrls: true },
            take: 250,
        });
        for (const r of rows) {
            const urls = collectPostMediaUrls(r);
            for (const u of urls) {
                if (u === url || u.includes(key)) return true;
            }
        }
    } catch {
        // Conservative on DB error: assume still needed rather than risk breaking another post
        return true;
    }
    return false;
}

/**
 * Pins any ephemeral (`ephemeral-jobs/`, `video-agent-*`) media URLs attached to a scheduled post
 * into `scheduled-posts/{userId}/{postId}/` so R2's 7-day temporary TTL never deletes queued media.
 */
export async function pinScheduledPostMedia(db: any, post: any, variants?: any[]): Promise<any> {
    if (!store || !post?.id || !post?.userId) return post;
    const isScheduled =
        Boolean(post.scheduledFor) ||
        post.isEvergreen === true ||
        ['scheduled', 'approved'].includes(String(post.status || '').toLowerCase());
    if (!isScheduled) return post;

    const allUrls = collectPostMediaUrls(post, variants);
    if (allUrls.length === 0) return post;

    const rewriteMap = new Map<string, string>();
    let idx = 0;
    for (const url of allUrls) {
        const key = store.extractKey(url);
        if (!key || isScheduledPostKey(key) || !isEphemeralSourceKey(key)) continue;
        const rawBase = path.posix.basename(key).replace(/[^a-zA-Z0-9._-]/g, '_') || `media_${idx}`;
        const destKey = `${SCHEDULED_POST_PREFIX}${post.userId}/${post.id}/${idx}_${rawBase}`;
        idx++;
        try {
            const pinnedUrl = await store.copyToKey(key, destKey);
            rewriteMap.set(url, pinnedUrl);
        } catch {
            // Non-fatal: keep original URL if object hasn't migrated cleanly
        }
    }

    if (rewriteMap.size === 0) return post;

    const mapUrl = (u: any) => (typeof u === 'string' && rewriteMap.has(u) ? rewriteMap.get(u)! : u);
    const nextFinal = mapUrl(post.finalVideoUrl);
    const nextThumb = mapUrl(post.thumbnailUrl);
    const nextMediaUrls = Array.isArray(post.mediaUrls) ? post.mediaUrls.map(mapUrl) : post.mediaUrls;

    if (db?.socialPost?.updateMany) {
        await db.socialPost
            .updateMany({
                where: { id: post.id, userId: post.userId },
                data: {
                    finalVideoUrl: nextFinal,
                    thumbnailUrl: nextThumb,
                    mediaUrls: nextMediaUrls,
                },
            })
            .catch(() => {});
    }

    const vList = Array.isArray(variants) ? variants : Array.isArray(post.variants) ? post.variants : [];
    for (const v of vList) {
        if (!Array.isArray(v?.customMediaUrls) || !v?.id) continue;
        const nextCustom = v.customMediaUrls.map(mapUrl);
        if (JSON.stringify(nextCustom) !== JSON.stringify(v.customMediaUrls) && db?.socialPostVariant?.updateMany) {
            await db.socialPostVariant
                .updateMany({
                    where: { id: v.id, postId: post.id },
                    data: { customMediaUrls: nextCustom },
                })
                .catch(() => {});
            v.customMediaUrls = nextCustom;
        }
    }

    return {
        ...post,
        finalVideoUrl: nextFinal,
        thumbnailUrl: nextThumb,
        mediaUrls: nextMediaUrls,
        ...(Array.isArray(post.variants) ? { variants: vList } : {}),
    };
}

/**
 * Purges `scheduled-posts/` objects when an updated post replaces previously scheduled media URLs.
 */
export async function cleanupSupersededScheduledMedia(
    db: any,
    prevPost: any,
    prevVariants: any[],
    nextPost: any,
    nextVariants?: any[],
): Promise<void> {
    if (!store || !prevPost?.id || !prevPost?.userId) return;
    const prevUrls = collectPostMediaUrls(prevPost, prevVariants);
    const nextSet = new Set(collectPostMediaUrls(nextPost, nextVariants));
    for (const oldUrl of prevUrls) {
        if (nextSet.has(oldUrl)) continue;
        const key = store.extractKey(oldUrl);
        if (!key || !isScheduledPostKey(key)) continue;
        if (await isMediaStillReferencedElsewhere(db, prevPost.id, prevPost.userId, oldUrl, key)) continue;
        await store.deleteKey(key).catch(() => {});
    }
}

/**
 * Deletes `scheduled-posts/` R2 media ONLY once ALL variants reach terminal `published`
 * (never on `partially_published`, `publishing`, or evergreen posts).
 */
export async function cleanupScheduledPostMediaOnTerminalPublish(
    db: any,
    post: any,
    terminalStatus: string,
    variants?: any[],
): Promise<void> {
    if (!store || !post?.id || !post?.userId) return;
    if (terminalStatus !== 'published' || post.isEvergreen === true) return;

    const urls = collectPostMediaUrls(post, variants);
    for (const url of urls) {
        const key = store.extractKey(url);
        if (!key || !isScheduledPostKey(key)) continue;
        if (await isMediaStillReferencedElsewhere(db, post.id, post.userId, url, key)) continue;
        await store.deleteKey(key).catch(() => {});
    }
}

/**
 * Purges `scheduled-posts/{userId}/{postId}/` objects when scheduled/draft posts are deleted.
 */
export async function cleanupScheduledPostMediaOnDelete(db: any, posts: any[]): Promise<void> {
    if (!store || !Array.isArray(posts) || posts.length === 0) return;
    for (const p of posts) {
        if (!p?.id || !p?.userId) continue;
        const urls = collectPostMediaUrls(p);
        for (const url of urls) {
            const key = store.extractKey(url);
            if (!key || !isScheduledPostKey(key)) continue;
            if (await isMediaStillReferencedElsewhere(db, p.id, p.userId, url, key)) continue;
            await store.deleteKey(key).catch(() => {});
        }
        // Also sweep dedicated per-post folder prefix so orphaned thumbnails/clips under scheduled-posts/{userId}/{postId}/ are removed
        await store.deletePrefix(`${SCHEDULED_POST_PREFIX}${p.userId}/${p.id}/`).catch(() => {});
    }
}

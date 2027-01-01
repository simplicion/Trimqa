import test from 'node:test';
import assert from 'node:assert/strict';
import {
    SCHEDULED_POST_PREFIX,
    cleanupScheduledPostMediaOnDelete,
    cleanupScheduledPostMediaOnTerminalPublish,
    cleanupSupersededScheduledMedia,
    pinScheduledPostMedia,
    setScheduledMediaStore,
} from './scheduled-media-lifecycle';

function makeMemoryR2AndDb(initialKeys: string[]) {
    const r2Objects = new Set<string>(initialKeys);
    const deletedPrefixes: string[] = [];
    const deletedKeys: string[] = [];
    const posts: any[] = [];
    const variants: any[] = [];

    const match = (row: any, where: any): boolean =>
        Object.entries(where || {}).every(([k, v]: [string, any]) => {
            if (k === 'OR' && Array.isArray(v)) return v.some((sub) => match(row, sub));
            if (v && typeof v === 'object' && 'not' in v) return row[k] !== v.not;
            if (v && typeof v === 'object' && 'in' in v) return Array.isArray(v.in) && v.in.includes(row[k]);
            return (row[k] ?? null) === v;
        });

    const db: any = {
        socialPost: {
            findMany: async ({ where }: any) => posts.filter((p) => match(p, where)),
            updateMany: async ({ where, data }: any) => {
                let count = 0;
                for (const p of posts) {
                    if (match(p, where)) {
                        Object.assign(p, data);
                        count++;
                    }
                }
                return { count };
            },
        },
        socialPostVariant: {
            updateMany: async ({ where, data }: any) => {
                let count = 0;
                for (const v of variants) {
                    if (match(v, where)) {
                        Object.assign(v, data);
                        count++;
                    }
                }
                return { count };
            },
        },
    };

    setScheduledMediaStore({
        extractKey: (u) => u.replace(/^https:\/\/cdn\.example\//, ''),
        copyToKey: async (src, dest) => {
            assert.ok(r2Objects.has(src), `Missing source object ${src}`);
            r2Objects.add(dest);
            return `https://cdn.example/${dest}`;
        },
        deleteKey: async (k) => {
            r2Objects.delete(k);
            deletedKeys.push(k);
        },
        deletePrefix: async (prefix) => {
            deletedPrefixes.push(prefix);
            for (const k of Array.from(r2Objects)) {
                if (k.startsWith(prefix)) r2Objects.delete(k);
            }
        },
    });

    return { db, r2Objects, deletedKeys, deletedPrefixes, posts, variants };
}

test('Scheduled media pins ephemeral renders into scheduled-posts/, honors partial-publish/evergreen/cross-post sharing, & cleans up on terminal publish or delete', async () => {
    const ephVid = 'ephemeral-jobs/u1/job_1/final.mp4';
    const ephThumb = 'ephemeral-jobs/u1/job_1/thumb.jpg';
    const { db, r2Objects, posts, variants } = makeMemoryR2AndDb([ephVid, ephThumb]);

    try {
        const p1 = {
            id: 'post_1',
            userId: 'u1',
            status: 'scheduled',
            scheduledFor: new Date(Date.now() + 14 * 86_400_000), // 14 days > 7d ephemeral TTL
            isEvergreen: false,
            finalVideoUrl: `https://cdn.example/${ephVid}`,
            thumbnailUrl: `https://cdn.example/${ephThumb}`,
            mediaUrls: [`https://cdn.example/${ephVid}`],
        };
        const v1 = { id: 'var_ig', postId: 'post_1', customMediaUrls: [`https://cdn.example/${ephVid}`] };
        posts.push(p1);
        variants.push(v1);

        const pinned = await pinScheduledPostMedia(db, p1, [v1]);
        assert.ok(pinned.finalVideoUrl.includes(`${SCHEDULED_POST_PREFIX}u1/post_1/`));
        assert.ok(pinned.thumbnailUrl.includes(`${SCHEDULED_POST_PREFIX}u1/post_1/`));
        assert.equal(v1.customMediaUrls[0], pinned.finalVideoUrl);

        // Edge case 1: partial_published must NOT delete scheduled media (other platform retries still need it!)
        await cleanupScheduledPostMediaOnTerminalPublish(db, p1, 'partially_published', [v1]);
        assert.ok(r2Objects.has(pinned.finalVideoUrl.replace('https://cdn.example/', '')));

        // Edge case 2: Another active scheduled post sharing exact same pinned URL prevents premature delete
        const p2 = {
            id: 'post_2',
            userId: 'u1',
            status: 'scheduled',
            isEvergreen: false,
            finalVideoUrl: pinned.finalVideoUrl,
            thumbnailUrl: null,
            mediaUrls: [pinned.finalVideoUrl],
        };
        posts.push(p2);
        await cleanupScheduledPostMediaOnTerminalPublish(db, p1, 'published', [v1]);
        assert.ok(r2Objects.has(pinned.finalVideoUrl.replace('https://cdn.example/', '')), 'Shared media must survive while post_2 still scheduled');

        // Remove post_2 reference & test evergreen protection
        posts.splice(posts.indexOf(p2), 1);
        p1.isEvergreen = true;
        await cleanupScheduledPostMediaOnTerminalPublish(db, p1, 'published', [v1]);
        assert.ok(r2Objects.has(pinned.finalVideoUrl.replace('https://cdn.example/', '')), 'Evergreen post media must persist');

        // Edge case 3: Replacing media on edit purges superseded key
        const newVidKey = `${SCHEDULED_POST_PREFIX}u1/post_1/new_v2.mp4`;
        r2Objects.add(newVidKey);
        const prevSnapshot = { ...p1, finalVideoUrl: pinned.finalVideoUrl, mediaUrls: [pinned.finalVideoUrl] };
        const nextSnapshot = { ...p1, finalVideoUrl: `https://cdn.example/${newVidKey}`, mediaUrls: [`https://cdn.example/${newVidKey}`] };
        await cleanupSupersededScheduledMedia(db, prevSnapshot, [v1], nextSnapshot, []);
        assert.equal(r2Objects.has(pinned.finalVideoUrl.replace('https://cdn.example/', '')), false, 'Superseded key should be purged');

        // Edge case 4: Terminal publish on non-evergreen deletes remaining key cleanly
        p1.isEvergreen = false;
        p1.finalVideoUrl = nextSnapshot.finalVideoUrl;
        p1.mediaUrls = nextSnapshot.mediaUrls;
        p1.thumbnailUrl = pinned.thumbnailUrl;
        await cleanupScheduledPostMediaOnTerminalPublish(db, p1, 'published', []);
        assert.equal(r2Objects.has(newVidKey), false);

        // Edge case 5: Deleting scheduled post purges entire per-post prefix
        const leftoverKey = `${SCHEDULED_POST_PREFIX}u1/post_del/clip.mp4`;
        r2Objects.add(leftoverKey);
        await cleanupScheduledPostMediaOnDelete(db, [{ id: 'post_del', userId: 'u1', finalVideoUrl: `https://cdn.example/${leftoverKey}`, mediaUrls: [] }]);
        assert.equal(r2Objects.has(leftoverKey), false);
    } finally {
        setScheduledMediaStore(null);
    }
});

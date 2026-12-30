/**
 * SocialPostService.listPosts status grouping and ordering verification (no DB required).
 * Run: npx tsx --test --test-force-exit packages/domains/social-media/test/social-post-list.test.ts
 */
import test from 'node:test';
import assert from 'node:assert/strict';
import { prisma, requestContext } from '@workspace/db';
import { SocialPostService } from '../src/social-post.service';

test('SocialPostService.listPosts groups status filters and sorts unscheduled lists newest-first', async () => {
    const origSocialPost = (prisma as any).socialPost;
    const origProject = (prisma as any).project;
    const calls: any[] = [];
    (prisma as any).project = {
        findFirst: async () => ({ id: 'p1', deletedAt: null }),
    };
    (prisma as any).socialPost = {
        findMany: async (args: any) => {
            calls.push(args);
            return [];
        },
    };

    try {
        await requestContext.run({ userId: 'u_test_1' } as any, async () => {
            await SocialPostService.listPosts({ projectId: 'p1', status: 'in_editing' });
            await SocialPostService.listPosts({ projectId: 'p1', status: 'failed' });
            await SocialPostService.listPosts({ projectId: 'p1', status: 'draft' });
            await SocialPostService.listPosts({ projectId: 'p1', status: 'scheduled' });
            await SocialPostService.listPosts({ projectId: 'p1' });
        });

        assert.deepEqual(calls[0].where.status, {
            in: ['in_editing', 'in_review', 'pending_review', 'publishing'],
        });
        assert.deepEqual(calls[0].orderBy, [{ updatedAt: 'desc' }, { createdAt: 'desc' }]);

        assert.deepEqual(calls[1].where.status, { in: ['failed', 'partially_published'] });
        assert.deepEqual(calls[2].where.status, { in: ['draft', 'ready', 'approved'] });

        assert.equal(calls[3].where.status, 'scheduled');
        assert.deepEqual(calls[3].orderBy, [{ scheduledFor: 'asc' }, { updatedAt: 'desc' }]);

        assert.equal(calls[4].where.status, undefined);
        assert.deepEqual(calls[4].orderBy, [{ updatedAt: 'desc' }, { createdAt: 'desc' }]);
    } finally {
        (prisma as any).socialPost = origSocialPost;
        (prisma as any).project = origProject;
    }
});

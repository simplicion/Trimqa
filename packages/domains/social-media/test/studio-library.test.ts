/**
 * Studio library metadata sync (PRODUCTION_READINESS_PLAN P2.8): idempotent upserts, company isolation, soft deletes,
 * input validation. In-memory Prisma; never a real database.
 */
import test, { beforeEach, after } from 'node:test';
import assert from 'node:assert/strict';
import { FakeModel, createFakeDb } from './publishing/fakes';
import { setPublishingDb } from '../src/publishing/http';
import { StudioLibraryService, requiredAssetsFolderId } from '../src/studio-library.service';
import { SocialInboxService } from '../src/social-inbox.service';
import { EngagementRuleService } from '../src/engagement/engagement-rule.service';

let db: any;
beforeEach(() => {
    db = createFakeDb();
    db.studioMediaFolder = new FakeModel('studioMediaFolder');
    db.studioMediaAsset = new FakeModel('studioMediaAsset');
    db.socialConversation = new FakeModel('socialConversation');
    db.socialEngagementRule = new FakeModel('socialEngagementRule');
    db.socialInteractionLog = new FakeModel('socialInteractionLog');
    db.socialAccount = new FakeModel('socialAccount');
    db.socialPost = new FakeModel('socialPost');
    db.project.rows.push({ id: 'pA', userId: 'A' }, { id: 'pA2', userId: 'A' }, { id: 'pB', userId: 'B' });
    setPublishingDb(db);
});
after(() => setPublishingDb(null));

const clip = (over: any = {}) => ({ id: 'clip1', type: 'video', name: 'Clip 1', pieceId: 'piece1', takeIndex: 1, durationMs: 4200, fileSizeBytes: 1024, localPath: '/data/clips/a.mp4', ...over });

test('push is an idempotent upsert; pull returns numbers for BigInt columns', async () => {
    await StudioLibraryService.push('A', { projectId: 'pA', deviceId: 'dev1', folders: [{ id: 'f1', name: 'Day 2', colorValue: 0xff4f46e5 }], items: [clip({ folderId: 'f1' })] });
    await StudioLibraryService.push('A', { projectId: 'pA', deviceId: 'dev1', items: [clip({ folderId: 'f1', name: 'Hook take' })] });
    assert.equal(db.studioMediaAsset.rows.length, 1);
    const r = await StudioLibraryService.pull('A', { projectId: 'pA' });
    assert.equal(r.items[0].name, 'Hook take');
    assert.equal(r.items[0].pieceId, 'piece1');
    assert.equal(r.items[0].deviceId, 'dev1');
    const customFolder = r.folders.find((f: any) => f.id === 'f1');
    assert.equal(customFolder.colorValue, 0xff4f46e5);
    assert.equal(typeof r.items[0].fileSizeBytes, 'number');
});

test('another company never sees or overwrites the rows', async () => {
    await StudioLibraryService.push('A', { projectId: 'pA', items: [clip()] });
    assert.deepEqual((await StudioLibraryService.pull('B')).items, []);
    await assert.rejects(StudioLibraryService.push('B', { items: [clip({ name: 'hijack' })] }), (e: any) => e.code === 'ID_CONFLICT');
    await assert.rejects(StudioLibraryService.push('B', { deletedItemIds: ['clip1'] }), (e: any) => e.code === 'ID_CONFLICT');
    await assert.rejects(StudioLibraryService.push('A', { projectId: 'pB', items: [] }), (e: any) => e.statusCode === 404);
    assert.equal(db.studioMediaAsset.rows[0].name, 'Clip 1');
});

test('same-user multi-project strict isolation: folders, Required Assets, items, inbox & engagement rules never leak across projects', async () => {
    const reqP1 = requiredAssetsFolderId('A', 'pA');
    const reqP2 = requiredAssetsFolderId('A', 'pA2');
    assert.notEqual(reqP1, reqP2);

    // Seed Project 1 with custom folder & asset, plus pull to create its Required Assets
    await StudioLibraryService.push('A', {
        projectId: 'pA',
        folders: [{ id: 'f_p1', name: 'Shoot 12/29', colorValue: 0xff18181b }],
        items: [clip({ id: 'lib_p1_clip', folderId: 'f_p1', r2Key: 'library-media/A/lib_p1_clip/v.mp4', compressionStatus: 'ready' })],
    });
    const pullP1 = await StudioLibraryService.pull('A', { projectId: 'pA' });
    assert.deepEqual(pullP1.folders.map((f: any) => f.name).sort(), ['Required Assets', 'Shoot 12/29']);

    // Project 2 must NEVER see Shoot 12/29 or Project 1's Required Assets
    const pullP2 = await StudioLibraryService.pull('A', { projectId: 'pA2' });
    assert.equal(pullP2.folders.length, 1);
    assert.equal(pullP2.folders[0].id, reqP2);
    assert.equal(pullP2.folders[0].name, 'Required Assets');
    assert.deepEqual(pullP2.items, []);

    // Omitted projectId never dumps pA or pA2 rows
    const pullNull = await StudioLibraryService.pull('A');
    assert.deepEqual(pullNull.folders, []);
    assert.deepEqual(pullNull.items, []);

    // Cross-project pushes, duplicate Required Assets, cross-project asset use & deletes are strictly rejected (409 CROSS_PROJECT_CONFLICT)
    await assert.rejects(
        StudioLibraryService.push('A', { projectId: 'pA2', folders: [{ id: 'f_p1', name: 'Steal' }] }),
        (e: any) => e.code === 'CROSS_PROJECT_CONFLICT' && e.statusCode === 409,
    );
    await assert.rejects(
        StudioLibraryService.push('A', { projectId: 'pA2', folders: [{ id: reqP1, name: 'Required Assets' }] }),
        (e: any) => e.code === 'CROSS_PROJECT_CONFLICT' && e.statusCode === 409,
    );
    await assert.rejects(
        StudioLibraryService.push('A', { projectId: 'pA2', items: [clip({ id: 'clip_p2_bad', folderId: 'f_p1' })] }),
        (e: any) => e.code === 'CROSS_PROJECT_CONFLICT' && e.statusCode === 409,
    );
    await assert.rejects(
        StudioLibraryService.softDeleteAsset('A', 'lib_p1_clip', 'pA2'),
        (e: any) => e.code === 'CROSS_PROJECT_CONFLICT' && e.statusCode === 409,
    );
    await assert.rejects(
        StudioLibraryService.assertLibraryAssetsReady('A', ['lib_p1_clip'], 'pA2'),
        (e: any) => e.code === 'CROSS_PROJECT_CONFLICT' && e.statusCode === 409,
    );

    // Inbox strict isolation: project null & pA rows must never appear in pA2 listConversations
    db.socialConversation.rows.push(
        { id: 'c_null', userId: 'A', projectId: null, platformThreadId: 'dm:0', lastMessageAt: new Date() },
        { id: 'c_p1', userId: 'A', projectId: 'pA', platformThreadId: 'dm:1', lastMessageAt: new Date() },
        { id: 'c_p2', userId: 'A', projectId: 'pA2', platformThreadId: 'dm:2', lastMessageAt: new Date() },
    );
    const convsP2 = await SocialInboxService.listConversations({ userId: 'A', projectId: 'pA2' });
    assert.deepEqual(convsP2.map((c: any) => c.id), ['c_p2']);

    // Engagement rules strict cross-project validation
    db.socialAccount.rows.push({ id: 'acc_p1', userId: 'A', projectId: 'pA', platform: 'instagram' });
    await assert.rejects(
        EngagementRuleService.createRule('A', {
            name: 'Cross-project rule',
            projectId: 'pA2',
            socialAccountId: 'acc_p1',
            triggerType: 'comment_any',
            actionDmTemplate: 'Hi',
        }),
        (e: any) => e.code === 'CROSS_PROJECT_CONFLICT' && e.statusCode === 409,
    );
});

test('deletes are soft so other devices learn about them; re-pushing restores', async () => {
    await StudioLibraryService.push('A', { items: [clip()] });
    await StudioLibraryService.push('A', { deletedItemIds: ['clip1'] });
    const r = await StudioLibraryService.pull('A');
    assert.ok(r.items[0].deletedAt);
    await StudioLibraryService.push('A', { items: [clip()] });
    assert.equal(db.studioMediaAsset.rows[0].deletedAt, null);
});

test('validation: bad ids, unknown types, oversized batches', async () => {
    await assert.rejects(StudioLibraryService.push('A', { items: [clip({ id: '../etc' })] }), (e: any) => e.statusCode === 400);
    await assert.rejects(StudioLibraryService.push('A', { items: [clip({ type: 'exe' })] }), (e: any) => e.statusCode === 400);
    await assert.rejects(StudioLibraryService.push('A', { items: Array.from({ length: 501 }, (_, i) => clip({ id: `c${i}` })) }), (e: any) => e.statusCode === 400);
    await assert.rejects(StudioLibraryService.pull('A', { since: 'yesterday' }), (e: any) => e.statusCode === 400);
});

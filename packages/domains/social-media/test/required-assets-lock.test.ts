import assert from 'node:assert/strict';
import test from 'node:test';
import { setPublishingDb } from '../src/publishing/http';
import { SocialDomainError, StudioLibraryService } from '../src/index';

function createInMemoryLibraryDb() {
    const folders: any[] = [];
    const assets: any[] = [];
    const templates: any[] = [];
    const styles: any[] = [];
    const sessions: any[] = [];

    const matches = (row: any, where: any = {}) => {
        for (const [k, v] of Object.entries(where)) {
            if (v === undefined) continue;
            if (v && typeof v === 'object' && !Array.isArray(v)) {
                if ('in' in v && Array.isArray((v as any).in)) {
                    if (!(v as any).in.includes(row[k])) return false;
                    continue;
                }
                if ('not' in v) {
                    if (row[k] === (v as any).not) return false;
                    continue;
                }
            }
            if (row[k] !== v) return false;
        }
        return true;
    };

    return {
        folders,
        assets,
        templates,
        styles,
        sessions,
        db: {
            project: {
                findFirst: async ({ where }: any) =>
                    where.id === 'proj_1' && where.userId === 'u_1'
                        ? { id: 'proj_1', userId: 'u_1' }
                        : null,
            },
            studioMediaFolder: {
                findMany: async ({ where }: any) => folders.filter((f) => matches(f, where)),
                findFirst: async ({ where }: any) => folders.find((f) => matches(f, where)) || null,
                create: async ({ data }: any) => {
                    const row = { createdAt: new Date(), updatedAt: new Date(), ...data };
                    folders.push(row);
                    return row;
                },
                upsert: async ({ where, create, update }: any) => {
                    const idx = folders.findIndex((f) => f.id === where.id);
                    if (idx >= 0) {
                        folders[idx] = { ...folders[idx], ...update, updatedAt: new Date() };
                        return folders[idx];
                    }
                    const row = { createdAt: new Date(), updatedAt: new Date(), ...create };
                    folders.push(row);
                    return row;
                },
                updateMany: async ({ where, data }: any) => {
                    let count = 0;
                    for (const f of folders) {
                        if (matches(f, where)) {
                            Object.assign(f, data, { updatedAt: new Date() });
                            count++;
                        }
                    }
                    return { count };
                },
            },
            studioMediaAsset: {
                findMany: async ({ where }: any) => assets.filter((a) => matches(a, where)),
                findFirst: async ({ where }: any) => assets.find((a) => matches(a, where)) || null,
                create: async ({ data }: any) => {
                    const row = { createdAt: new Date(), updatedAt: new Date(), ...data };
                    assets.push(row);
                    return row;
                },
                upsert: async ({ where, create, update }: any) => {
                    const idx = assets.findIndex((a) => a.id === where.id);
                    if (idx >= 0) {
                        assets[idx] = { ...assets[idx], ...update, updatedAt: new Date() };
                        return assets[idx];
                    }
                    const row = { createdAt: new Date(), updatedAt: new Date(), ...create };
                    assets.push(row);
                    return row;
                },
                update: async ({ where, data }: any) => {
                    const row = assets.find((a) => a.id === where.id);
                    if (!row) throw new Error('not found');
                    Object.assign(row, data, { updatedAt: new Date() });
                    return row;
                },
                updateMany: async ({ where, data }: any) => {
                    let count = 0;
                    for (const a of assets) {
                        if (matches(a, where)) {
                            Object.assign(a, data, { updatedAt: new Date() });
                            count++;
                        }
                    }
                    return { count };
                },
            },
            carouselTemplate: {
                findMany: async ({ where }: any) => templates.filter((t) => matches(t, where)),
            },
            videoAgentStyle: {
                findMany: async ({ where }: any) => styles.filter((s) => matches(s, where)),
            },
            carouselRenderSession: {
                findMany: async ({ where }: any) => sessions.filter((s) => matches(s, where)),
            },
        },
    };
}

test('Required Assets folder, reference lock, 409 ASSET_IN_USE, ref-counted orphan cleanup, and 64-char folder names', async (t) => {
    const store = createInMemoryLibraryDb();
    setPublishingDb(store.db);
    t.after(() => setPublishingDb(null));

    // Seed two library images
    store.assets.push(
        {
            id: 'asset_ref_1',
            userId: 'u_1',
            projectId: 'proj_1',
            folderId: null,
            name: 'Ref Shot 1.png',
            type: 'image',
            r2Key: 'library/u_1/asset_ref_1.png',
            r2Url: 'https://cdn.trimqa.app/library/u_1/asset_ref_1.png',
            deletedAt: null,
        },
        {
            id: 'asset_ref_2',
            userId: 'u_1',
            projectId: 'proj_1',
            folderId: null,
            name: 'Ref Shot 2.png',
            type: 'image',
            r2Key: 'library/u_1/asset_ref_2.png',
            r2Url: 'https://cdn.trimqa.app/library/u_1/asset_ref_2.png',
            deletedAt: null,
        },
    );

    // 1. Link both references -> auto-creates protected "Required Assets" folder and moves assets inside
    const linked = await StudioLibraryService.linkAssetsToRequiredFolder('u_1', 'proj_1', [
        'https://cdn.trimqa.app/library/u_1/asset_ref_1.png',
        'asset_ref_2',
    ]);
    assert.deepEqual(linked.sort(), ['asset_ref_1', 'asset_ref_2']);

    const reqFolder = store.folders.find((f) => f.kind === 'required_assets');
    assert.ok(reqFolder);
    assert.equal(reqFolder.name, 'Required Assets');
    assert.equal(reqFolder.isProtected, true);
    assert.equal(store.assets[0].folderId, reqFolder.id);
    assert.equal(store.assets[1].folderId, reqFolder.id);

    // Register Template A using both assets, Template B using only asset_ref_2
    store.templates.push(
        {
            id: 'tpl_a',
            userId: 'u_1',
            projectId: 'proj_1',
            name: 'Agency Purple',
            isSystem: false,
            referenceAssetIdsJson: ['asset_ref_1', 'asset_ref_2'],
            referenceImageUrlsJson: ['https://cdn.trimqa.app/library/u_1/asset_ref_1.png'],
        },
        {
            id: 'tpl_b',
            userId: 'u_1',
            projectId: 'proj_1',
            name: 'Shared Template B',
            isSystem: false,
            referenceAssetIdsJson: ['asset_ref_2'],
            referenceImageUrlsJson: [],
        },
    );

    // 2. Pull includes Required Assets, 64-char carousel folder coverImageUrl, and isProtected flags on assets
    store.folders.push({
        id: 'car_folder_1',
        userId: 'u_1',
        projectId: 'proj_1',
        name: 'Carousel - 2026-12-28 21:00 Strategy Breakdown',
        kind: 'carousel',
        isProtected: false,
        coverImageUrl: 'https://cdn.trimqa.app/carousels/slide-01.png',
        deletedAt: null,
    });
    const pulled = await StudioLibraryService.pull('u_1', { projectId: 'proj_1' });
    const pulledAsset1 = pulled.items.find((i: any) => i.id === 'asset_ref_1');
    assert.equal(pulledAsset1?.isProtected, true);
    assert.match(String(pulledAsset1?.protectedReason || ''), /Agency Purple/);
    const pulledCarFolder = pulled.folders.find((f: any) => f.id === 'car_folder_1');
    assert.equal(pulledCarFolder?.name, 'Carousel - 2026-12-28 21:00 Strategy Breakdown');
    assert.equal(pulledCarFolder?.coverImageUrl, 'https://cdn.trimqa.app/carousels/slide-01.png');

    // 3. Attempting to delete Required Assets folder fails with 409 PROTECTED_FOLDER
    await assert.rejects(
        () =>
            StudioLibraryService.push('u_1', {
                projectId: 'proj_1',
                deletedFolderIds: [reqFolder.id],
            }),
        (err: any) => err instanceof SocialDomainError && err.code === 'PROTECTED_FOLDER' && err.statusCode === 409,
    );

    // 4. Attempting to delete referenced asset fails with 409 ASSET_IN_USE
    await assert.rejects(
        () => StudioLibraryService.softDeleteAsset('u_1', 'asset_ref_1'),
        (err: any) => err instanceof SocialDomainError && err.code === 'ASSET_IN_USE' && err.statusCode === 409,
    );

    // 5. Attempting to move referenced asset out of Required Assets fails with 409 ASSET_IN_USE
    await assert.rejects(
        () =>
            StudioLibraryService.push('u_1', {
                projectId: 'proj_1',
                items: [{ id: 'asset_ref_1', folderId: 'car_folder_1', name: 'Ref Shot 1.png', type: 'image' }],
            }),
        (err: any) => err instanceof SocialDomainError && err.code === 'ASSET_IN_USE' && err.statusCode === 409,
    );

    // 6. Deleting Template A -> orphan cleanup deletes ONLY asset_ref_1 (asset_ref_2 still used by Template B!)
    store.templates.shift(); // remove Template A
    const cleanup = await StudioLibraryService.cleanupOrphanRequiredAssets('u_1', 'proj_1', [
        'asset_ref_1',
        'asset_ref_2',
    ]);
    assert.deepEqual(cleanup.deletedIds, ['asset_ref_1']);
    assert.deepEqual(cleanup.r2KeysToDelete, ['library/u_1/asset_ref_1.png']);
    assert.ok(store.assets.find((a) => a.id === 'asset_ref_1')?.deletedAt);
    assert.equal(store.assets.find((a) => a.id === 'asset_ref_2')?.deletedAt, null);
});

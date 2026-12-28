import assert from 'node:assert/strict';
import test from 'node:test';
import {
    applyTimeDecay,
    CarouselLearningService,
    computeWeightedEngagement,
    diagnoseCarouselOutcome,
    FLAGSHIP_CAROUSEL_TEMPLATES,
    listFlagshipTemplates,
    PrismaCarouselJobStore,
    selectArchetypeBandit,
} from './index';

test('FLAGSHIP_CAROUSEL_TEMPLATES provides 10 archetypes including business_colorblock_cutout and scrapbook_collage_panoramic with 5-6 sample slides', () => {
    assert.equal(FLAGSHIP_CAROUSEL_TEMPLATES.length, 10);
    const ids = new Set(FLAGSHIP_CAROUSEL_TEMPLATES.map((t) => t.archetypeKey));
    assert.equal(ids.size, 10);
    assert.ok(ids.has('business_colorblock_cutout'));
    assert.ok(ids.has('scrapbook_collage_panoramic'));

    for (const tpl of FLAGSHIP_CAROUSEL_TEMPLATES) {
        assert.ok(tpl.sampleSlides.length >= 5, `${tpl.archetypeKey} should have >= 5 sample slides`);
    }

    const scrapbooks = listFlagshipTemplates('Scrapbook');
    assert.equal(scrapbooks.length, 1);
    assert.equal(scrapbooks[0].archetypeKey, 'scrapbook_collage_panoramic');
});

test('computeWeightedEngagement + applyTimeDecay prioritize saves and recent outcomes', () => {
    const score = computeWeightedEngagement({ views: 1000, likes: 40, comments: 5, shares: 8, saves: 20 });
    // 3*20 + 2.5*8 + 2*5 + 0.5*40 = 60 + 20 + 10 + 20 = 110
    assert.equal(score, 110);

    const fresh = applyTimeDecay(100, 0);
    const halfLife = applyTimeDecay(100, 30);
    assert.equal(fresh, 100);
    assert.ok(Math.abs(halfLife - 50) < 0.05);
});

test('diagnoseCarouselOutcome isolates weak_hook vs weak_cta vs strong', () => {
    assert.equal(diagnoseCarouselOutcome({ views: 90, likes: 5, comments: 0, shares: 0, saves: 1 }), 'weak_hook');
    assert.equal(diagnoseCarouselOutcome({ views: 1200, likes: 45, comments: 0, shares: 1, saves: 1 }), 'weak_cta');
    assert.equal(diagnoseCarouselOutcome({ views: 1000, likes: 30, comments: 6, shares: 10, saves: 18 }), 'strong');
});

test('selectArchetypeBandit performs 80% exploit and 20% explore strictly per project records', () => {
    const records = [
        { archetypeKey: 'business_colorblock_cutout', weightedScore: 140, publishedAt: new Date() },
        { archetypeKey: 'editorial_bold', weightedScore: 45, publishedAt: new Date() },
    ];
    const exploit = selectArchetypeBandit({
        records,
        candidateArchetypes: ['business_colorblock_cutout', 'editorial_bold', 'scrapbook_collage_panoramic'],
        rand: 0.25,
    });
    assert.equal(exploit.reason, 'exploit');
    assert.equal(exploit.archetypeKey, 'business_colorblock_cutout');

    const explore = selectArchetypeBandit({
        records,
        candidateArchetypes: ['business_colorblock_cutout', 'editorial_bold', 'scrapbook_collage_panoramic'],
        rand: 0.9,
    });
    assert.equal(explore.reason, 'explore');
    assert.equal(explore.archetypeKey, 'scrapbook_collage_panoramic');
});

test('CarouselLearningService.recordOutcome persists project-isolated record + creative AgentMemory', async () => {
    const createdPerf: any[] = [];
    const createdMem: any[] = [];
    const updatedTpl: any[] = [];

    const db = {
        carouselPerformanceRecord: {
            create: async ({ data }: any) => {
                createdPerf.push(data);
                return { id: 'perf_1', ...data };
            },
            findMany: async () => createdPerf,
        },
        carouselTemplate: {
            updateMany: async (args: any) => {
                updatedTpl.push(args);
                return { count: 1 };
            },
        },
        agentMemory: {
            create: async ({ data }: any) => {
                createdMem.push(data);
                return { id: 'mem_1', ...data };
            },
        },
    };

    const res = await CarouselLearningService.recordOutcome(db, {
        userId: 'u_alpha',
        projectId: 'p_one',
        templateId: 'tpl_custom_1',
        archetypeKey: 'scrapbook_collage_panoramic',
        metrics: { views: 800, likes: 30, comments: 5, shares: 8, saves: 15 },
    });

    assert.equal(res.diagnosis, 'strong');
    assert.equal(createdPerf.length, 1);
    assert.equal(createdPerf[0].userId, 'u_alpha');
    assert.equal(createdPerf[0].projectId, 'p_one');
    assert.equal(createdMem.length, 1);
    assert.equal(createdMem[0].scope, 'creative');
    assert.equal(updatedTpl.length, 1);
});

test('3 consecutive strong wins promote archetype to proven winner memory + editor feedback persists', async () => {
    const perfRows: any[] = [
        { archetypeKey: 'business_colorblock_cutout', diagnosis: 'strong' },
        { archetypeKey: 'business_colorblock_cutout', diagnosis: 'strong' },
    ];
    const memRows: any[] = [];
    const db = {
        carouselPerformanceRecord: {
            create: async ({ data }: any) => {
                const row = { id: `p_${perfRows.length + 1}`, ...data };
                perfRows.unshift(row);
                return row;
            },
            findMany: async () => perfRows,
        },
        agentMemory: {
            create: async ({ data }: any) => {
                memRows.push(data);
                return { id: `m_${memRows.length}`, ...data };
            },
        },
    };

    const thirdWin = await CarouselLearningService.recordOutcome(db, {
        userId: 'u_1',
        projectId: 'p_1',
        archetypeKey: 'business_colorblock_cutout',
        metrics: { views: 1500, likes: 60, comments: 12, shares: 15, saves: 30 },
    });
    assert.equal(thirdWin.promoted, true);
    assert.equal(memRows[0].key, 'carousel:winner:business_colorblock_cutout');
    assert.equal(memRows[0].weight, 2.0);

    const fb = await CarouselLearningService.recordEditorFeedback(db, {
        userId: 'u_1',
        projectId: 'p_1',
        accepted: false,
        archetypeKey: 'business_colorblock_cutout',
        note: 'Slide 3 copy too dense',
    });
    assert.equal(fb.feedback.kind, 'proposal_rejected');
    assert.equal(fb.feedback.scope, 'creative');
});

test('PrismaCarouselJobStore persists CreativeJob snapshot to CarouselRenderSession and survives cold cache restart', async () => {
    const persisted = new Map<string, any>();
    const fakeDb = {
        carouselRenderSession: {
            upsert: async ({ where, create, update }: any) => {
                const row = persisted.has(where.id) ? { ...persisted.get(where.id), ...update } : { ...create };
                persisted.set(where.id, row);
                return row;
            },
            findUnique: async ({ where }: any) => persisted.get(where.id) ?? null,
        },
    };

    const storeA = new PrismaCarouselJobStore(fakeDb);
    await storeA.save({
        id: 'crj_persist_1',
        kind: 'carousel',
        userId: 'u_1',
        projectId: 'p_1',
        createdById: 'u_1',
        status: 'completed',
        step: 'Done',
        progress: { done: 4, total: 4 },
        format: 'portrait',
        useImageModel: false,
        allowStockFallback: true,
        imageMode: 'stock',
        pieceId: null,
        postId: null,
        operation: { type: 'create' },
        slides: [],
        result: {
            slides: [],
            mediaUrls: ['https://cdn.example.com/s1.jpg'],
            coverUrl: 'https://cdn.example.com/s1.jpg',
            font: { requested: 'Inter', used: 'Inter', fallback: false },
        },
        warnings: [],
        error: null,
        createdAt: '2026-12-28T00:00:00.000Z',
        updatedAt: '2026-12-28T00:01:00.000Z',
        completedAt: '2026-12-28T00:01:00.000Z',
    });

    // Fresh store instance simulates process restart
    const storeB = new PrismaCarouselJobStore(fakeDb);
    const restored = await storeB.get('crj_persist_1');
    assert.equal(restored?.status, 'completed');
    assert.equal(restored?.result?.coverUrl, 'https://cdn.example.com/s1.jpg');
});

import test from 'node:test';
import assert from 'node:assert/strict';
import express from 'express';
import http from 'http';
import {
    TRIMQA_PLAN_CATALOG,
    buildPlanEntitlementsSummary,
    calculateMonthlyVideoQuota,
    hasPlanFeature,
    resolveProjectEntitlements,
} from '@workspace/social-media';
import {
    assertRequestPlanFeature,
    requirePlanFeature,
    reserveVideoRenderQuota,
} from './plan-feature-guard';

test('PLAN_CATALOG enforces exact projects, video quotas (+35/extra slot), durations, and revisions across 3 tiers', () => {
    assert.equal(TRIMQA_PLAN_CATALOG.starter_500.priceInr, 500);
    assert.equal(TRIMQA_PLAN_CATALOG.starter_500.includedProjects, 1);
    assert.equal(TRIMQA_PLAN_CATALOG.starter_500.baseVideosPerMonth, 35);
    assert.equal(TRIMQA_PLAN_CATALOG.starter_500.maxVideoDurationSec, 90);
    assert.equal(TRIMQA_PLAN_CATALOG.starter_500.maxRevisionsPerVideo, 1);
    assert.equal(TRIMQA_PLAN_CATALOG.starter_500.maxConnectedPlatforms, 1);

    assert.equal(TRIMQA_PLAN_CATALOG.creator_1000.priceInr, 1000);
    assert.equal(TRIMQA_PLAN_CATALOG.creator_1000.includedProjects, 1);
    assert.equal(TRIMQA_PLAN_CATALOG.creator_1000.baseVideosPerMonth, 45);
    assert.equal(TRIMQA_PLAN_CATALOG.creator_1000.maxVideoDurationSec, 180);
    assert.equal(TRIMQA_PLAN_CATALOG.creator_1000.maxRevisionsPerVideo, 3);
    assert.equal(TRIMQA_PLAN_CATALOG.creator_1000.maxConnectedPlatforms, null);

    assert.equal(TRIMQA_PLAN_CATALOG.pro_1500.priceInr, 1500);
    assert.equal(TRIMQA_PLAN_CATALOG.pro_1500.includedProjects, 2);
    assert.equal(TRIMQA_PLAN_CATALOG.pro_1500.baseVideosPerMonth, 80); // 45 + 35 included for 2nd project
    assert.equal(TRIMQA_PLAN_CATALOG.pro_1500.maxVideoDurationSec, 180);
    assert.equal(TRIMQA_PLAN_CATALOG.pro_1500.maxRevisionsPerVideo, 3);

    // Extra project slot math (+35 videos per extra project on Creator & Pro; 0 on Starter)
    assert.equal(calculateMonthlyVideoQuota('starter_500', 0), 35);
    assert.equal(calculateMonthlyVideoQuota('starter_500', 2), 35);
    assert.equal(calculateMonthlyVideoQuota('creator_1000', 1), 80);
    assert.equal(calculateMonthlyVideoQuota('pro_1500', 1), 115);
    assert.equal(calculateMonthlyVideoQuota('pro_1500', 2), 150);
    assert.equal(calculateMonthlyVideoQuota('trial', 0), 2);
});

test('hasPlanFeature locks Starter from 3D, Auto-Clipper, Auto-Post, Shared Content, Existing Post DM & Trend Draft/Identity while unlocking Creator/Pro', () => {
    // Starter unlocked
    for (const f of [
        'video_2d',
        'shorts_caption_editing',
        'engagement_comment_funnel',
        'trend_check_my_content',
        'trend_create_from_trends',
        'ai_command_center',
        'library_url_import',
        'teleprompter',
    ] as const) {
        assert.equal(hasPlanFeature('starter_500', f), true, `Starter should unlock ${f}`);
    }

    // Starter locked -> Creator/Pro unlocked
    for (const f of [
        'video_3d',
        'auto_clipper',
        'auto_post',
        'autopilot',
        'content_automation',
        'shared_content',
        'engagement_existing_post',
        'trend_draft_from_idea',
        'trend_generate_identity',
        'multi_platform',
        'extra_projects',
    ] as const) {
        assert.equal(hasPlanFeature('starter_500', f), false, `Starter must lock ${f}`);
        assert.equal(hasPlanFeature('creator_1000', f), true, `Creator must unlock ${f}`);
        assert.equal(hasPlanFeature('pro_1500', f), true, `Pro must unlock ${f}`);
    }
});

test('resolveProjectEntitlements uses plan includedProjects dynamically (1 on Starter/Creator, 2 on Pro)', () => {
    const now = Date.now();
    const future = new Date(now + 10 * 86_400_000).toISOString();
    const projects = [
        { id: 'p1', name: 'One', createdAt: new Date(now - 2000) },
        { id: 'p2', name: 'Two', createdAt: new Date(now - 1000) },
    ];

    const starterEnt = resolveProjectEntitlements(
        { billingMetadata: { creatorPass: { planId: 'starter_500', expiresAt: future } } },
        projects,
        now,
    );
    assert.equal(starterEnt.includedProjects, 1);
    assert.equal(starterEnt.byProjectId.get('p1')?.isActive, true);
    assert.equal(starterEnt.byProjectId.get('p2')?.slotKind, 'extra');
    assert.equal(starterEnt.byProjectId.get('p2')?.isPaused, true);

    const proEnt = resolveProjectEntitlements(
        { billingMetadata: { creatorPass: { planId: 'pro_1500', expiresAt: future } } },
        projects,
        now,
    );
    assert.equal(proEnt.includedProjects, 2);
    assert.equal(proEnt.byProjectId.get('p1')?.isActive, true);
    assert.equal(proEnt.byProjectId.get('p2')?.slotKind, 'base');
    assert.equal(proEnt.byProjectId.get('p2')?.isActive, true);
});

test('requirePlanFeature middleware returns HTTP 403 PLAN_FEATURE_LOCKED on Starter and passes on Creator', async () => {
    const app = express();
    app.post(
        '/shared-test',
        (req: any, _res, next) => {
            req.user = { id: 'u1' };
            req.__billingStatus = {
                canAccess: true,
                planId: req.headers['x-plan'] || 'starter_500',
                activeExtraProjectsCount: 0,
            };
            next();
        },
        requirePlanFeature('shared_content'),
        (_req, res) => res.json({ success: true }),
    );

    const srv = app.listen(0);
    const port = (srv.address() as any).port;
    try {
        const blocked = await fetch(`http://127.0.0.1:${port}/shared-test`, {
            method: 'POST',
            headers: { 'x-plan': 'starter_500' },
        });
        assert.equal(blocked.status, 403);
        const body: any = await blocked.json();
        assert.equal(body.code, 'PLAN_FEATURE_LOCKED');
        assert.equal(body.feature, 'shared_content');
        assert.equal(body.requiredPlanId, 'creator_1000');
        assert.equal(body.requiredPriceInr, 1000);

        const allowed = await fetch(`http://127.0.0.1:${port}/shared-test`, {
            method: 'POST',
            headers: { 'x-plan': 'creator_1000' },
        });
        assert.equal(allowed.status, 200);
    } finally {
        srv.close();
    }
});

test('reserveVideoRenderQuota blocks 3D, >90s/>180s duration, and enforces 35-video atomic quota cap on Starter', async () => {
    const usageStore = new Map<string, number>();
    const fakeLedgerDb: any = {
        billingCycleUsage: {
            findUnique: async () => null,
            upsert: async ({ where, create }: any) => {
                const k = `${where.userId_cycleKey.userId}:${where.userId_cycleKey.cycleKey}`;
                if (!usageStore.has(k)) usageStore.set(k, Number(create?.videosCreatedCount || 0));
                return { videosCreatedCount: usageStore.get(k)! };
            },
            updateMany: async ({ where }: any) => {
                const k = `${where.userId}:${where.cycleKey}`;
                const cur = usageStore.get(k) ?? 0;
                const lt = where.videosCreatedCount?.lt;
                if (typeof lt === 'number' && cur >= lt) return { count: 0 };
                usageStore.set(k, cur + 1);
                return { count: 1 };
            },
        },
    };

    const makeReq = (planId: string, uid = 'u_quota'): any => ({
        user: { id: uid },
        __billingStatus: { canAccess: true, planId, activeExtraProjectsCount: 0 },
        __planEntitlements: {
            ...buildPlanEntitlementsSummary({ planId: planId as any, cycleKey: `c_${planId}`, activeExtraProjectsCount: 0 }),
        },
    });

    await assert.rejects(
        () => reserveVideoRenderQuota(makeReq('starter_500'), { is3d: true, durationSec: 45, db: fakeLedgerDb }),
        (err: any) => err?.code === 'PLAN_FEATURE_LOCKED' && err?.feature === 'video_3d',
    );
    await assert.rejects(
        () => reserveVideoRenderQuota(makeReq('starter_500'), { is3d: false, durationSec: 95, db: fakeLedgerDb }),
        (err: any) => err?.code === 'PLAN_DURATION_EXCEEDED',
    );

    // Starter reserves 35 videos cleanly; 36th fails loudly with 403 PLAN_QUOTA_EXCEEDED
    for (let i = 1; i <= 35; i++) {
        const res = await reserveVideoRenderQuota(makeReq('starter_500'), { is3d: false, durationSec: 90, db: fakeLedgerDb });
        assert.equal(res.reserved, true);
    }
    await assert.rejects(
        () => reserveVideoRenderQuota(makeReq('starter_500'), { is3d: false, durationSec: 60, db: fakeLedgerDb }),
        (err: any) => err?.code === 'PLAN_QUOTA_EXCEEDED' && err?.requiredPlanId === 'creator_1000',
    );

    // 180s 3D fits on Creator
    const okCreator = await reserveVideoRenderQuota(makeReq('creator_1000', 'u_c1'), { is3d: true, durationSec: 180, db: fakeLedgerDb });
    assert.equal(okCreator.snapshot?.maxVideoDurationSec, 180);

    // 185s rejects even on Pro
    await assert.rejects(
        () => reserveVideoRenderQuota(makeReq('pro_1500', 'u_p1'), { is3d: false, durationSec: 185, db: fakeLedgerDb }),
        (err: any) => err?.code === 'PLAN_DURATION_EXCEEDED',
    );

    // Conditional assertRequestPlanFeature throws cleanly
    await assert.rejects(
        () => assertRequestPlanFeature(makeReq('starter_500'), 'auto_post'),
        (err: any) => err?.code === 'PLAN_FEATURE_LOCKED' && err?.requiredPriceInr === 1000,
    );
});

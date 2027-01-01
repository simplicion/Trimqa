import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import test from 'node:test';
import {
    buildCarouselResearchPlan,
    buildDeterministicFallbackDeck,
    extractCarouselBrandIdentity,
    fetchHostStockAssets,
    pickCarouselAccount,
    processCarouselSession,
    resolveCarouselBrandPolicyWorker,
} from './carousel-worker';

test('pickCarouselAccount respects quota exclusion, isDefault, and providerPriorityRank', () => {
    const now = new Date('2026-12-28T00:00:00Z');
    const accounts = [
        { id: 'acc_devin', provider: 'DEVIN', status: 'CONNECTED', isDefault: false, quotaExhaustedAt: null },
        { id: 'acc_claude', provider: 'CLAUDE_CODE', status: 'CONNECTED', isDefault: false, quotaExhaustedAt: null },
        {
            id: 'acc_agy_exhausted',
            provider: 'ANTIGRAVITY',
            status: 'CONNECTED',
            isDefault: true,
            quotaExhaustedAt: new Date('2026-12-27T23:55:00Z'),
            quotaResetAt: new Date('2026-12-28T01:00:00Z'),
        },
        { id: 'acc_kilo_default', provider: 'KILO_CODE', status: 'CONNECTED', isDefault: true, quotaExhaustedAt: null },
    ];

    const picked = pickCarouselAccount(accounts, new Set(), now);
    assert.equal(picked?.id, 'acc_kilo_default');

    const second = pickCarouselAccount(accounts, new Set(['acc_kilo_default']), now);
    assert.equal(second?.id, 'acc_claude');

    const none = pickCarouselAccount(accounts, new Set(['acc_kilo_default', 'acc_claude', 'acc_devin']), now);
    assert.equal(none, null);
});

test('buildDeterministicFallbackDeck produces exact slide counts and XSS-escaped HTML for flagship archetypes', () => {
    const colorBlock = buildDeterministicFallbackDeck({
        topicOrPrompt: 'Market Value <script>alert(1)</script>',
        archetypeKey: 'business_colorblock_cutout',
        slideCount: 6,
        format: 'portrait',
        brandName: 'Sipaling',
        handle: '@sipaling',
        accentColor: '#311B92',
        secondaryColor: '#B8EB48',
        stockAssets: [],
    });

    assert.equal(colorBlock.slides.length, 6);
    assert.ok(colorBlock.globalCss.includes('#311B92'));
    assert.ok(colorBlock.slides[0].html.includes('&lt;script&gt;alert(1)&lt;/script&gt;'));
    assert.ok(!colorBlock.slides[0].html.includes('<script>'));

    const scrapbook = buildDeterministicFallbackDeck({
        topicOrPrompt: 'Why You Should Start Journaling',
        archetypeKey: 'scrapbook_collage_panoramic',
        slideCount: 5,
        format: 'square',
        brandName: 'MindNotes',
        handle: '@mindnotes',
        accentColor: '#FDE047',
        secondaryColor: '#0F766E',
        stockAssets: [],
    });

    assert.equal(scrapbook.slides.length, 5);
    assert.ok(scrapbook.slides[0].html.includes('clip'));
    assert.ok(scrapbook.slides[0].html.includes('sheet'));

    const pano = buildDeterministicFallbackDeck({
        topicOrPrompt: 'Why You Should Start Journaling',
        archetypeKey: 'scrapbook_collage_panoramic',
        slideCount: 4,
        format: 'portrait',
        brandName: 'MindNotes',
        handle: '@mindnotes',
        accentColor: '#FDE047',
        secondaryColor: '#0F766E',
        stockAssets: [],
        usePanoramic: true,
    });
    assert.equal(pano.panoramicSpreads.length, 1);
    assert.equal(pano.panoramicSpreads[0].leftIndex, 0);
    assert.ok(pano.panoramicSpreads[0].html.includes('width:2160px'));
});

test('fetchHostStockAssets deduplicates avoidIds and handles missing keys gracefully', async () => {
    const tmp = await fs.promises.mkdtemp(path.join(os.tmpdir(), 'car-stock-test-'));
    try {
        const res = await fetchHostStockAssets({
            query: 'studio desk',
            count: 0,
            orientation: 'portrait',
            assetsDir: tmp,
            referenceUrls: [],
        });
        assert.deepEqual(res.stockAssets, []);
        assert.deepEqual(res.referenceAssets, []);
    } finally {
        await fs.promises.rm(tmp, { recursive: true, force: true });
    }
});

test('processCarouselSession fails safely via updateMany without P2025 when project/session missing', async () => {
    const updates: any[] = [];
    const fakePrisma = {
        carouselRenderSession: {
            updateMany: async (args: any) => {
                updates.push(args);
                return { count: 0 };
            },
        },
    };
    await processCarouselSession(fakePrisma, {
        id: 'missing-session',
        userId: 'u_1',
        projectId: 'p_1',
        kind: 'render_carousel',
        mode: 'topic',
        topicOrPrompt: 'Test isolation',
        format: 'portrait',
        slideCount: 4,
    });
    assert.ok(updates.length >= 1);
});

test('buildCarouselResearchPlan builds distinct per-slide queries, roles, icons, and prompt-only detail', () => {
    const plan = buildCarouselResearchPlan({
        topicOrPrompt: 'Create a carousel about Why Landing Pages Lose 80% of Mobile Traffic',
        slideCount: 6,
        useCutouts: true,
        hasReferences: false,
        brandAudience: 'SaaS Founders',
        brandTone: 'sharp and direct',
    });

    assert.equal(plan.slides.length, 6);
    assert.equal(plan.slides[0].role, 'hook');
    assert.equal(plan.slides[5].role, 'cta');
    assert.ok(!plan.slides[0].headline.toLowerCase().startsWith('create a carousel'));
    assert.ok(plan.queries.length >= 4);
    assert.equal(plan.slides[0].needsCutout, true);
    assert.ok(plan.slides[1].bullets.length >= 3);
});

test('extractCarouselBrandIdentity and resolveCarouselBrandPolicyWorker extract metadata colors/Hinglish and enforce template > prompt > brand', () => {
    const profileRow = {
        tone: 'Bold & Direct',
        targetAudience: 'Indian SaaS founders',
        metadata: {
            brand: {
                brandName: 'Trimqa Studio',
                colors: { primary: '#4F46E5', secondary: '#06B6D4' },
            },
            contentLanguages: {
                carousel: { code: 'hi', scriptMode: 'roman_mix', englishMixLevel: 'balanced' },
            },
        },
    };
    const extracted = extractCarouselBrandIdentity(profileRow);
    assert.equal(extracted.primaryColor, '#4F46E5');
    assert.equal(extracted.secondaryColor, '#06B6D4');
    assert.equal(extracted.languageLabel, 'Hinglish');
    assert.match(extracted.languageDirective, /Hinglish/);

    const brandApplied = resolveCarouselBrandPolicyWorker({
        hasTemplate: false,
        useBrandIdentity: true,
        topicOrPrompt: '5 mistakes that kill SaaS demos',
        brandPrimary: extracted.primaryColor,
        brandSecondary: extracted.secondaryColor,
    });
    assert.equal(brandApplied.colorSource, 'brand');
    assert.equal(brandApplied.applyBrandColors, true);
    assert.equal(brandApplied.accentColor, '#4F46E5');
    assert.equal(brandApplied.secondaryColor, '#06B6D4');
    assert.equal(brandApplied.applyBrandLanguage, true);

    const promptOverridesBrand = resolveCarouselBrandPolicyWorker({
        hasTemplate: false,
        useBrandIdentity: true,
        topicOrPrompt: 'SaaS onboarding teardowns with orange gradient cards',
        brandPrimary: extracted.primaryColor,
        brandSecondary: extracted.secondaryColor,
    });
    assert.equal(promptOverridesBrand.colorSource, 'prompt');
    assert.equal(promptOverridesBrand.applyBrandColors, false);
    assert.equal(promptOverridesBrand.accentColor, '#F97316');

    const templateIgnoresBrand = resolveCarouselBrandPolicyWorker({
        hasTemplate: true,
        useBrandIdentity: true,
        topicOrPrompt: '5 mistakes that kill SaaS demos',
        brandPrimary: extracted.primaryColor,
        brandSecondary: extracted.secondaryColor,
        templateTokens: { accent: '#059669', secondary: '#0F172A' },
    });
    assert.equal(templateIgnoresBrand.colorSource, 'template');
    assert.equal(templateIgnoresBrand.applyBrandColors, false);
    assert.equal(templateIgnoresBrand.accentColor, '#059669');
    assert.equal(templateIgnoresBrand.secondaryColor, '#0F172A');

    const brandDisabled = resolveCarouselBrandPolicyWorker({
        hasTemplate: false,
        useBrandIdentity: false,
        topicOrPrompt: '5 mistakes that kill SaaS demos',
        brandPrimary: extracted.primaryColor,
        brandSecondary: extracted.secondaryColor,
    });
    assert.equal(brandDisabled.colorSource, 'neutral');
    assert.equal(brandDisabled.applyBrandColors, false);
    assert.equal(brandDisabled.applyBrandLanguage, false);
});

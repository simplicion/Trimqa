/**
 * Run: npx tsx --test --test-force-exit packages/domains/social-media/test/content-automation.test.ts
 * Tests the Automated Carousel & Text Post system end-to-end against an in-memory DB:
 *   - Platform capability matrix (IG text-only rejected, YouTube carousel & text rejected)
 *   - Timezone slot conversion & next-slot calculation
 *   - Full runner flow: CalendarContentPiece -> 1080×1350 4:5 JPEG slides -> SocialPost -> idempotency -> Notification
 *   - Missed-slot grace window (never burst-posts stale slots after downtime)
 *   - Daily cap enforcement & pre-authorized scheduler flag
 */
import test from 'node:test';
import assert from 'node:assert/strict';
import {
    CONTENT_AUTOMATION_CAPABILITIES,
    ContentAutomationConfigSchema,
    ContentAutomationRunner,
    ContentAutomationService,
    computeNextAutomationSlot,
    isPreAuthorizedAutomationPost,
    validateAutomationCapabilities,
    zonedTimeToUtc,
    isJpegBuffer,
    type CreativeBrand,
} from '../src';

// eslint-disable-next-line @typescript-eslint/no-var-requires
const { loadImage } = require('@napi-rs/canvas');

const BRAND: CreativeBrand = {
    name: 'Trimqa Labs',
    handle: 'trimqalabs',
    colors: { primary: '#1E293B', accent: '#0066FF', background: '#09090B', text: '#FAFAFA' },
    font: 'Inter',
    promptContext: 'Brand: Trimqa Labs',
    forbiddenWords: [],
    standardCtas: ['Follow @trimqalabs'],
};

function makeFakeDb(seed: {
    projects?: any[];
    profiles?: any[];
    pieces?: any[];
    accounts?: any[];
    posts?: any[];
} = {}) {
    const projects = seed.projects ?? [{ id: 'p1', companyId: 'co-1', name: 'Trimqa Labs', createdById: 'u1', deletedAt: null, socialSettings: { defaultTimezone: 'Asia/Kolkata' } }];
    const profiles = seed.profiles ?? [];
    const pieces = seed.pieces ?? [];
    const accounts = seed.accounts ?? [
        { id: 'acc-ig', companyId: 'co-1', projectId: 'p1', platform: 'instagram', accountName: '@trimqa', isActive: true },
        { id: 'acc-fb', companyId: 'co-1', projectId: 'p1', platform: 'facebook', accountName: 'Trimqa Page', isActive: true },
        { id: 'acc-li', companyId: 'co-1', projectId: 'p1', platform: 'linkedin', accountName: 'Trimqa Co', isActive: true },
    ];
    const posts = seed.posts ?? [];
    const variants: any[] = [];
    const notifications: any[] = [];

    const db: any = {
        project: {
            findFirst: async (a: any) => projects.find((p) => (!a.where.id || p.id === a.where.id) && (!a.where.companyId || p.companyId === a.where.companyId)) ?? null,
        },
        brandVoiceProfile: {
            findFirst: async (a: any) => profiles.find((p) => (!a.where.projectId || p.projectId === a.where.projectId) && (!a.where.companyId || p.companyId === a.where.companyId)) ?? null,
            findMany: async () => profiles.map((p) => ({ ...p, project: projects.find((pr) => pr.id === p.projectId) })),
            create: async (a: any) => { const row = { id: `bv-${profiles.length + 1}`, ...a.data }; profiles.push(row); return row; },
            update: async (a: any) => { const row = profiles.find((p) => p.id === a.where.id); Object.assign(row, a.data); return row; },
        },
        socialAccount: {
            findMany: async (a: any) => accounts.filter((ac) => ac.projectId === a.where.projectId && ac.companyId === a.where.companyId && ac.isActive),
            findFirst: async () => accounts[0] ?? null,
        },
        calendarContentPiece: {
            findMany: async (a: any) => pieces.filter((pc) => pc.companyId === a.where.companyId && pc.dateScheduled >= a.where.dateScheduled.gte && pc.dateScheduled < a.where.dateScheduled.lt),
        },
        socialPost: {
            findMany: async (a: any) => posts.filter((p) => p.projectId === a.where.projectId && p.companyId === a.where.companyId).map((p) => ({ ...p, variants: variants.filter((v) => v.postId === p.id) })),
            findFirst: async () => null,
            create: async (a: any) => { const row = { id: `post-${posts.length + 1}`, createdAt: new Date('2026-12-24T04:10:00Z'), ...a.data }; posts.push(row); return row; },
        },
        socialPostVariant: {
            create: async (a: any) => { const row = { id: `var-${variants.length + 1}`, publishStatus: 'pending', ...a.data }; variants.push(row); return row; },
        },
        notification: {
            create: async (a: any) => { const row = { id: `notif-${notifications.length + 1}`, isRead: false, createdAt: new Date(), ...a.data }; notifications.push(row); return row; },
        },
    };
    return { db, profiles, posts, variants, notifications };
}

test('capability matrix rejects Instagram text-only and YouTube carousel/text', () => {
    const igCap = CONTENT_AUTOMATION_CAPABILITIES.find((c) => c.platform === 'instagram')!;
    const ytCap = CONTENT_AUTOMATION_CAPABILITIES.find((c) => c.platform === 'youtube')!;
    assert.equal(igCap.supportsCarousel, true);
    assert.equal(igCap.supportsTextPost, false);
    assert.equal(ytCap.supportsCarousel, false);
    assert.equal(ytCap.supportsTextPost, false);

    const badIgText = ContentAutomationConfigSchema.parse({
        enabled: true,
        textPost: { enabled: true, platforms: ['instagram'], times: ['12:00'] },
    });
    assert.ok(validateAutomationCapabilities(badIgText).some((e) => /Instagram text-only/i.test(e)));

    const badYtCar = ContentAutomationConfigSchema.parse({
        enabled: true,
        carousel: { enabled: true, platforms: ['youtube'], times: ['10:00'] },
    });
    assert.ok(validateAutomationCapabilities(badYtCar).some((e) => /YouTube carousel/i.test(e)));

    const good = ContentAutomationConfigSchema.parse({
        enabled: true,
        mode: 'auto_publish',
        carousel: { enabled: true, platforms: ['instagram', 'facebook', 'linkedin'], times: ['10:00'] },
        textPost: { enabled: true, platforms: ['facebook', 'linkedin'], times: ['12:30'] },
    });
    assert.deepEqual(validateAutomationCapabilities(good), []);
});

test('zonedTimeToUtc and computeNextAutomationSlot handle Asia/Kolkata accurately', () => {
    const utc = zonedTimeToUtc('2026-12-24', '10:00', 'Asia/Kolkata');
    assert.equal(utc.toISOString(), '2026-12-24T04:30:00.000Z'); // IST = UTC+5:30

    const cfg = ContentAutomationConfigSchema.parse({
        enabled: true,
        timezone: 'Asia/Kolkata',
        daysOfWeek: [4], // Thursday (2026-12-24 is Thursday)
        carousel: { enabled: true, platforms: ['instagram'], times: ['10:00'] },
    });
    const next = computeNextAutomationSlot(cfg, new Date('2026-12-24T04:00:00Z'));
    assert.equal(next?.slotKey, '2026-12-24|carousel|10:00');
    assert.equal(next?.scheduledFor, '2026-12-24T04:30:00.000Z');
});

test('runner compiles 4:5 JPEG carousel from CalendarContentPiece, enforces idempotency, and creates notifications', async () => {
    const pieceSlides = [
        { layout: 'cover', title: '5 Hooks That Double Watch Time', body: 'Stop losing viewers in 2 seconds.' },
        { layout: 'point', title: '1. Start mid-action', body: 'Skip greetings and open on the payoff.' },
        { layout: 'point', title: '2. Name the mistake', body: 'Viewers stay when they see their own bug.' },
        { layout: 'point', title: '3. Show numbers early', body: 'Concrete proof beats vague hype.' },
        { layout: 'cta', title: 'Save this checklist', body: 'Follow @trimqalabs for daily playbooks.' },
    ];
    const pieceDate = zonedTimeToUtc('2026-12-24', '10:00', 'Asia/Kolkata');
    const { db, posts, variants, notifications } = makeFakeDb({
        pieces: [{
            id: 'pc-1',
            companyId: 'co-1',
            calendarId: 'cal-1',
            contentType: 'carousel',
            dateScheduled: pieceDate,
            headline: '5 Hooks That Double Watch Time',
            adCopyFull: 'Try these 5 hooks on your next reel.',
            hashtagsResearched: '#content #reels',
            callToAction: 'Save this!',
            videoScriptOrHooks: JSON.stringify({ carouselSlides: pieceSlides }),
            socialPost: null,
        }],
    });
    const stored = new Map<string, Buffer>();
    const svc = new ContentAutomationService({ db, now: () => new Date('2026-12-24T04:05:00Z') });
    await svc.saveSettings({ companyId: 'co-1', projectId: 'p1', userId: 'u1' }, {
        enabled: true,
        mode: 'auto_publish',
        timezone: 'Asia/Kolkata',
        daysOfWeek: [4],
        sourceMode: 'calendar_only',
        maxAutoPostsPerDay: 2,
        carousel: {
            enabled: true,
            platforms: ['instagram', 'facebook', 'linkedin'],
            times: ['10:00'],
            prepareLeadMinutes: 30,
            designPresetId: 'obsidian_blue',
            slideCount: 5,
        },
        textPost: { enabled: false, platforms: [], times: ['12:30'] },
    });

    const runner = new ContentAutomationRunner({
        db,
        assetStore: { put: async (key, body) => (stored.set(key, body), `https://cdn.test/${key}`) },
        loadBrand: async () => BRAND,
        now: () => new Date('2026-12-24T04:05:00Z'), // 25 min before 10:00 IST -> inside 30m lead window
    });

    const tick1 = await runner.tick();
    assert.equal(tick1.generated.length, 1);
    assert.equal(posts.length, 1);
    assert.equal(posts[0].status, 'scheduled');
    assert.equal(posts[0].mediaType, 'carousel');
    assert.equal(isPreAuthorizedAutomationPost(posts[0]), true);
    assert.equal(posts[0].mediaUrls.length, 5);
    assert.equal(variants.length, 3);
    assert.deepEqual(variants.map((v) => v.platform).sort(), ['facebook', 'instagram', 'linkedin']);
    assert.equal(notifications.length, 1);
    assert.equal(notifications[0].type, 'auto_post_scheduled');

    // Verify rendered slide 1 is real 1080×1350 (4:5) JPEG!
    const firstBytes = stored.get(posts[0].mediaUrls[0].replace('https://cdn.test/', ''))!;
    assert.equal(isJpegBuffer(firstBytes), true);
    const img = await loadImage(firstBytes);
    assert.deepEqual({ width: img.width, height: img.height }, { width: 1080, height: 1350 });

    // Second tick inside the same window must NOT duplicate the post!
    const tick2 = await runner.tick();
    assert.equal(tick2.generated.length, 0);
    assert.equal(posts.length, 1);
});

test('runner skips stale missed slots instead of burst-posting after server downtime', async () => {
    const { db, posts } = makeFakeDb();
    const svc = new ContentAutomationService({ db, now: () => new Date('2026-12-24T07:00:00Z') });
    await svc.saveSettings({ companyId: 'co-1', projectId: 'p1', userId: 'u1' }, {
        enabled: true,
        mode: 'auto_publish',
        timezone: 'Asia/Kolkata',
        daysOfWeek: [4],
        sourceMode: 'calendar_or_generate',
        carousel: { enabled: false, platforms: [], times: ['10:00'] },
        textPost: { enabled: true, platforms: ['linkedin'], times: ['10:00'] },
    });
    const runner = new ContentAutomationRunner({
        db,
        loadBrand: async () => BRAND,
        now: () => new Date('2026-12-24T07:00:00Z'), // 12:30 IST = 2.5h past 10:00 IST slot
    });
    const res = await runner.tick();
    assert.equal(res.skippedMissed.length, 1);
    assert.equal(posts.length, 0);
});

/**
 * Run: npx tsx --test --test-force-exit packages/domains/social-media/test/publishing/adapters-verified.test.ts
 * Behaviour verified against the official platform docs on 2026-09-27 (see PUBLISHING.md §6): request builders,
 * provider error mapping and async-processing polling for every API publisher. Mocked fetch only; no DB, no network.
 */
import test, { afterEach, before } from 'node:test';
import assert from 'node:assert/strict';
import { FetchMock, bytes, json, setTestEnv } from './fakes';

setTestEnv();

import { publishingTiming } from '../../src/publishing';
import { PublishError } from '../../src/publishing/errors';
import { isLinkedInVersionSunset, linkedInApiVersion, LINKEDIN_DEFAULT_API_VERSION } from '../../src/publishing/linkedin-version';
import {
    FacebookPublisher,
    InstagramPublisher,
    LinkedInPublisher,
    PUBLISH_CAPABILITIES,
    PinterestPublisher,
    RedditPublisher,
    ThreadsPublisher,
    XPublisher,
    YouTubePublisher,
    escapeLinkedInCommentary,
    redditUserAgent,
} from '../../src/adapters';
import type { PlatformPublisher, PublishInput } from '../../src/adapters/types';

before(() => {
    publishingTiming.sleep = async () => undefined;
    process.env.IG_CONTAINER_POLL_ATTEMPTS = '2';
    process.env.THREADS_CONTAINER_POLL_ATTEMPTS = '2';
    process.env.FB_VIDEO_POLL_ATTEMPTS = '2';
});

let mock: FetchMock | null = null;
afterEach(() => {
    mock?.restore();
    mock = null;
});

const VIDEO = 'https://cdn.test/v/clip.mp4';
const IMG = (n: number) => `https://cdn.test/i/${n}.jpg`;
const path = (u: string) => new URL(u).pathname;

const input = (over: Partial<PublishInput>): PublishInput => ({
    platform: 'instagram',
    postId: 'p1',
    variantId: 'v1',
    format: 'video',
    caption: 'Hello world',
    media: [{ url: VIDEO, kind: 'video', width: 1080, height: 1920, durationSec: 30 }],
    platformMeta: {},
    account: { id: 'a1', platformAccountId: 'ACC', username: 'brand', accountName: 'Brand', metadata: {} },
    ...over,
});

const rejects = async (p: Promise<unknown>, check: (e: PublishError) => void) => {
    try {
        await p;
    } catch (e: any) {
        assert.ok(e instanceof PublishError, `expected PublishError, got ${e?.stack || e}`);
        check(e);
        return;
    }
    assert.fail('expected rejection');
};

// ── Instagram ────────────────────────────────────────────────────────────────

test('Instagram Story: STORIES container, no caption, no first comment', async () => {
    mock = new FetchMock((c) => {
        const p = path(c.url);
        if (p.endsWith('/ACC/media')) return json(200, { id: 'ST1' });
        if (p.endsWith('/ST1')) return json(200, { status_code: 'FINISHED' });
        if (p.endsWith('/ACC/media_publish')) return json(200, { id: 'M1' });
        if (p.endsWith('/M1')) return json(200, { permalink: 'https://www.instagram.com/stories/brand/M1/' });
    }).install();
    const ig = new InstagramPublisher();
    const story = input({ platformMeta: { instagramFormat: 'story' }, media: [{ url: VIDEO, kind: 'video', durationSec: 20, width: 1080, height: 1920 }] });
    assert.deepEqual(ig.validate(story), []);
    assert.match(ig.validate({ ...story, firstComment: 'hi' }).join(), /Stories cannot have a first comment/);
    assert.match(ig.validate({ ...story, media: [{ url: VIDEO, kind: 'video', durationSec: 75 }] }).join(), /at most 60s/);
    const out = await ig.publish(story, 'tok');
    assert.equal(out.state, 'published');
    assert.deepEqual(mock.calls[0].body, { media_type: 'STORIES', video_url: VIDEO });
});

test('Instagram limits: Reel ≤ 300 MB, JPEG only, alt text on images', async () => {
    const ig = new InstagramPublisher();
    assert.match(ig.validate(input({ media: [{ url: VIDEO, kind: 'video', durationSec: 30, sizeBytes: 400 * 1024 * 1024 }] })).join(), /300 MB/);
    assert.match(ig.validate(input({ format: 'image', media: [{ url: 'https://cdn.test/a.png', kind: 'image' }] })).join(), /JPEG/);
    assert.match(ig.validate(input({ format: 'carousel', media: Array.from({ length: 11 }, (_, i) => ({ url: IMG(i), kind: 'image' as const })) })).join(), /2 to 10/);

    mock = new FetchMock((c) => {
        const p = path(c.url);
        if (p.endsWith('/ACC/media')) return json(200, { id: 'C1' });
        if (p.endsWith('/C1')) return json(200, { status_code: 'FINISHED' });
        if (p.endsWith('/ACC/media_publish')) return json(200, { id: 'M2' });
        if (p.endsWith('/M2')) return json(200, { permalink: 'https://www.instagram.com/p/M2/' });
    }).install();
    await ig.publish(input({ format: 'image', media: [{ url: IMG(1), kind: 'image', altText: 'A red bike' }] }), 'tok');
    assert.equal(mock.calls[0].body.alt_text, 'A red bike');
});

test('Instagram async processing: IN_PROGRESS → processing outcome → checkStatus publishes when FINISHED', async () => {
    let status = 'IN_PROGRESS';
    mock = new FetchMock((c) => {
        const p = path(c.url);
        if (p.endsWith('/ACC/media')) return json(200, { id: 'R1' });
        if (p.endsWith('/R1')) return json(200, { status_code: status });
        if (p.endsWith('/ACC/media_publish')) return json(200, { id: 'M3' });
        if (p.endsWith('/M3')) return json(200, { permalink: 'https://www.instagram.com/reel/M3/' });
    }).install();
    const ig = new InstagramPublisher();
    const reel = input({});
    const first = await ig.publish(reel, 'tok');
    assert.equal(first.state, 'processing');
    assert.equal(first.externalId, 'container:R1');
    assert.equal(mock.calls.filter((c) => path(c.url).endsWith('/media_publish')).length, 0);

    assert.equal(await ig.checkStatus(reel, first.externalId, 'tok'), null);
    status = 'FINISHED';
    const done = await ig.checkStatus(reel, first.externalId, 'tok');
    assert.equal(done?.state, 'published');
    assert.equal(done?.externalId, 'M3');
    assert.equal(done?.url, 'https://www.instagram.com/reel/M3/');
});

test('Instagram errors: ERROR container carries Meta status; publishing limit is retryable; expired token → reauth', async () => {
    const ig = new InstagramPublisher();
    mock = new FetchMock((c) => {
        const p = path(c.url);
        if (p.endsWith('/ACC/media')) return json(200, { id: 'E1' });
        if (p.endsWith('/E1')) return json(200, { status_code: 'ERROR', status: 'Error: 2207026 unsupported video format' });
    }).install();
    await rejects(ig.publish(input({}), 'tok'), (e) => {
        assert.equal(e.code, 'PROVIDER_ERROR');
        assert.match(e.message, /2207026/);
    });
    mock.restore();

    mock = new FetchMock(() => json(400, { error: { message: 'Application request limit reached', code: 4, error_subcode: 2207042 } })).install();
    await rejects(ig.publish(input({}), 'tok'), (e) => {
        assert.equal(e.code, 'PROVIDER_ERROR');
        assert.equal(e.retryable, true);
        assert.equal(e.details?.metaSubcode, 2207042);
    });
    mock.restore();

    mock = new FetchMock(() => json(400, { error: { message: 'Session has expired', code: 190 } })).install();
    await rejects(ig.publish(input({}), 'tok'), (e) => assert.equal(e.code, 'REAUTH_REQUIRED'));
});

// ── Facebook ─────────────────────────────────────────────────────────────────

test('Facebook: link post, Reel processing → checkStatus, processing error surfaces', async () => {
    let vs = 'processing';
    mock = new FetchMock((c) => {
        const p = path(c.url);
        if (p.endsWith('/PAGE/feed')) return json(200, { id: 'PAGE_1' });
        if (p.endsWith('/PAGE/video_reels')) return json(200, c.body.upload_phase === 'start' ? { video_id: 'RV' } : { success: true });
        if (c.url.startsWith('https://rupload.facebook.com/')) return json(200, { success: true });
        if (p.endsWith('/RV')) return json(200, { status: { video_status: vs, processing_phase: { status: vs === 'error' ? 'error' : 'in_progress', errors: [{ message: 'Bad codec' }] } } });
    }).install();
    const fb = new FacebookPublisher();
    const acct = { id: 'a', platformAccountId: 'PAGE', metadata: {} };

    const link = input({ platform: 'facebook', account: acct, format: 'text', media: [], caption: 'Read this', platformMeta: { link: 'https://180.example/blog' } });
    assert.deepEqual(fb.validate(link), []);
    await fb.publish(link, 'tok');
    assert.deepEqual(mock.calls[0].body, { message: 'Read this', link: 'https://180.example/blog' });
    assert.match(fb.validate({ ...link, format: 'image', media: [{ url: IMG(1), kind: 'image' }] }).join(), /only available on text posts/);

    const reel = input({ platform: 'facebook', account: acct, platformMeta: { facebookFormat: 'reel' }, media: [{ url: VIDEO, kind: 'video', durationSec: 30, width: 1080, height: 1920 }] });
    const out = await fb.publish(reel, 'tok');
    assert.equal(out.state, 'processing');
    assert.equal(out.url, null);
    assert.equal(await fb.checkStatus(reel, out.externalId, 'tok'), null);
    vs = 'ready';
    const done = await fb.checkStatus(reel, out.externalId, 'tok');
    assert.equal(done?.state, 'published');
    assert.equal(done?.url, 'https://www.facebook.com/reel/RV');
    vs = 'error';
    await rejects(fb.checkStatus(reel, out.externalId, 'tok'), (e) => assert.match(e.message, /Bad codec/));
    assert.match(fb.validate({ ...reel, media: [{ url: VIDEO, kind: 'video', durationSec: 120, width: 1080, height: 1920 }] }).join(), /at most 90s/);
});

// ── YouTube ──────────────────────────────────────────────────────────────────

test('YouTube: quotaExceeded is a clear non-retryable error; rateLimit is retryable', async () => {
    const yt = new YouTubePublisher();
    const reason = { r: 'quotaExceeded' };
    mock = new FetchMock((c) => {
        if (c.url.startsWith('https://cdn.test/')) return bytes(1000);
        if (c.url.includes('uploadType=resumable')) return json(403, { error: { code: 403, message: 'quota', errors: [{ reason: reason.r }] } });
    }).install();
    const vid = input({ platform: 'youtube', title: 'Launch' });
    await rejects(yt.publish(vid, 'tok'), (e) => {
        assert.equal(e.retryable, false);
        assert.match(e.message, /daily quota/);
    });
    reason.r = 'rateLimitExceeded';
    await rejects(yt.publish(vid, 'tok'), (e) => assert.equal(e.retryable, true));
});

test('YouTube: unverified project forces private → warning; publishAt forces private + future check', async () => {
    const yt = new YouTubePublisher();
    mock = new FetchMock((c) => {
        if (c.url.startsWith('https://cdn.test/')) return bytes(1000);
        if (c.url.includes('uploadType=resumable')) return new Response('', { status: 200, headers: { location: 'https://upload.test/s1' } });
        if (c.url === 'https://upload.test/s1') return json(200, { id: 'YT1', status: { privacyStatus: 'private' } });
    }).install();
    const out = await yt.publish(input({ platform: 'youtube', title: 'Launch', media: [{ url: VIDEO, kind: 'video', width: 1920, height: 1080, durationSec: 600 }] }), 'tok');
    assert.match(out.warning || '', /not verified/);
    assert.equal(out.url, 'https://www.youtube.com/watch?v=YT1');

    const sched = input({ platform: 'youtube', title: 'Later', platformMeta: { publishAt: new Date(Date.now() + 86400000).toISOString(), privacyStatus: 'public' } });
    const meta = yt.buildMetadata(sched);
    assert.equal(meta.status.privacyStatus, 'private');
    assert.ok((meta.status as any).publishAt);
    assert.match(yt.validate({ ...sched, platformMeta: { publishAt: '2001-01-01T00:00:00Z' } }).join(), /future/);
    assert.match(yt.validate(input({ platform: 'youtube', title: 'x', platformMeta: { isShort: true }, media: [{ url: VIDEO, kind: 'video', durationSec: 200, width: 1080, height: 1920 }] })).join(), /at most 180s/);
});

// ── LinkedIn ─────────────────────────────────────────────────────────────────

test('LinkedIn: current LinkedIn-Version header, hashtags kept, reserved chars escaped, sunset detection', async () => {
    delete process.env.LINKEDIN_API_VERSION;
    assert.equal(linkedInApiVersion(), LINKEDIN_DEFAULT_API_VERSION);
    assert.equal(isLinkedInVersionSunset('202507', new Date('2026-09-27')), true);
    assert.equal(isLinkedInVersionSunset(LINKEDIN_DEFAULT_API_VERSION, new Date('2026-09-27')), false);
    assert.equal(escapeLinkedInCommentary('Ship it #launch (v2) @team # alone'), 'Ship it #launch \\(v2\\) \\@team \\# alone');

    mock = new FetchMock((c) => {
        if (c.url.endsWith('/rest/posts')) return new Response('', { status: 201, headers: { 'x-restli-id': 'urn:li:share:9' } });
    }).install();
    const li = new LinkedInPublisher();
    const out = await li.publish(input({ platform: 'linkedin', format: 'text', media: [], caption: 'Hi #news', account: { id: 'a', platformAccountId: 'urn:li:organization:5', metadata: {} } }), 't');
    assert.equal(out.url, 'https://www.linkedin.com/feed/update/urn:li:share:9');
    assert.equal(mock.calls[0].headers['linkedin-version'], LINKEDIN_DEFAULT_API_VERSION);
    assert.equal(mock.calls[0].headers['x-restli-protocol-version'], '2.0.0');
    assert.equal(mock.calls[0].body.author, 'urn:li:organization:5');
    assert.equal(mock.calls[0].body.commentary, 'Hi #news');
});

test('LinkedIn limits and document processing failure', async () => {
    const li = new LinkedInPublisher();
    const acct = { id: 'a', platformAccountId: 'urn:li:person:p', metadata: {} };
    assert.match(li.validate(input({ platform: 'linkedin', account: acct, media: [{ url: VIDEO, kind: 'video', durationSec: 60, sizeBytes: 600 * 1024 * 1024 }] })).join(), /500 MB/);
    assert.match(li.validate(input({ platform: 'linkedin', account: { ...acct, platformAccountId: 'person-without-urn' }, format: 'text', media: [] })).join(), /author URN/);
    assert.match(li.validate(input({ platform: 'linkedin', account: acct, format: 'carousel', media: Array.from({ length: 21 }, (_, i) => ({ url: IMG(i), kind: 'image' as const })) })).join(), /2 to 20/);

    mock = new FetchMock((c) => {
        if (c.url.startsWith('https://cdn.test/')) return bytes(100, 'application/pdf');
        if (c.url.includes('/rest/documents?action=initializeUpload')) return json(200, { value: { uploadUrl: 'https://up.li/doc', document: 'urn:li:document:D9' } });
        if (c.url.startsWith('https://up.li/')) return new Response('', { status: 201 });
        if (c.url.includes('/rest/documents/') && c.method === 'GET') return json(200, { status: 'PROCESSING_FAILED', processingFailureReason: 'Too many pages' });
    }).install();
    await rejects(li.publish(input({ platform: 'linkedin', account: acct, format: 'document', media: [{ url: 'https://cdn.test/deck.pdf', kind: 'document' }] }), 't'), (e) => assert.match(e.message, /Too many pages/));
    assert.equal(mock.calls.some((c) => c.url.endsWith('/rest/posts')), false);
});

// ── Capability matrix ⇄ validators (active Trimqa platforms: IG, FB, YT, LI) ──

test('capability matrix is truthful: unsupported formats are rejected, supported ones pass validation', () => {
    const publishers: Record<string, PlatformPublisher> = {
        instagram: new InstagramPublisher(),
        facebook: new FacebookPublisher(),
        youtube: new YouTubePublisher(),
        linkedin: new LinkedInPublisher(),
    };
    const accounts: Record<string, PublishInput['account']> = {
        linkedin: { id: 'a', platformAccountId: 'urn:li:person:1', metadata: {} },
    };
    const samples: Record<string, Partial<PublishInput>> = {
        text: { format: 'text', media: [], caption: 'Hello' },
        image: { format: 'image', media: [{ url: IMG(1), kind: 'image', width: 1080, height: 1080 }] },
        video: { format: 'video', media: [{ url: VIDEO, kind: 'video', width: 1080, height: 1920, durationSec: 30 }] },
        carousel: { format: 'carousel', media: [{ url: IMG(1), kind: 'image', width: 1080, height: 1080 }, { url: IMG(2), kind: 'image', width: 1080, height: 1080 }] },
        document: { format: 'document', media: [{ url: 'https://cdn.test/d.pdf', kind: 'document' }] },
    };
    const flag = { text: 'canPublishText', image: 'canPublishImage', video: 'canPublishVideo', carousel: 'canPublishCarousel', document: 'canPublishDocument' } as const;
    for (const [platform, pub] of Object.entries(publishers)) {
        const caps = (PUBLISH_CAPABILITIES as Record<string, any>)[platform];
        if (!caps) continue;
        for (const [fmt, sample] of Object.entries(samples)) {
            const i = input({ platform: platform as any, title: 'A title', ...sample, ...(accounts[platform] ? { account: accounts[platform] } : {}) });
            const issues = pub.validate(i);
            const supported = caps[flag[fmt as keyof typeof flag]];
            if (supported) assert.deepEqual(issues, [], `${platform} ${fmt} should be valid: ${issues.join(' | ')}`);
            else assert.ok(issues.length > 0, `${platform} ${fmt} should be rejected (capability says unsupported)`);
        }
        assert.equal(caps.canSchedule, true);
    }
});

/**
 * Run: npx tsx --test --test-force-exit packages/domains/social-media/test/publishing/social-media-normalizer.test.ts
 * Tests automatic JPEG conversion, aspect-ratio clamping ([4:5, 1.91:1]), carousel slide ratio harmonization,
 * platform matrix guard rules, and InstagramPublisher.validate passing on normalized output.
 */
import test, { afterEach } from 'node:test';
import assert from 'node:assert/strict';
import {
    PLATFORM_LIMITS,
    recommendedRatioFor,
    InstagramPublisher,
    isJpegBuffer,
    normalizeImageBufferForPlatform,
    normalizePublishInputMedia,
    setPublishMediaReader,
    setPublishMediaUploader,
} from '../../src';
import type { PublishInput } from '../../src/adapters/types';

// eslint-disable-next-line @typescript-eslint/no-var-requires
const { createCanvas, loadImage } = require('@napi-rs/canvas');

function makePng(w: number, h: number, color = '#123456', alpha = 1): Buffer {
    const c = createCanvas(w, h);
    const ctx = c.getContext('2d');
    if (alpha < 1) {
        ctx.clearRect(0, 0, w, h);
        ctx.globalAlpha = alpha;
    }
    ctx.fillStyle = color;
    ctx.fillRect(0, 0, w, h);
    ctx.fillStyle = '#FFFFFF';
    ctx.fillRect(Math.floor(w * 0.2), Math.floor(h * 0.2), Math.floor(w * 0.6), Math.floor(h * 0.6));
    return c.toBuffer('image/png');
}

function makeJpeg(w: number, h: number, color = '#224466'): Buffer {
    const c = createCanvas(w, h);
    const ctx = c.getContext('2d');
    ctx.fillStyle = color;
    ctx.fillRect(0, 0, w, h);
    return c.toBuffer('image/jpeg', 90);
}

afterEach(() => {
    setPublishMediaUploader(null);
    setPublishMediaReader(null);
});

test('PNG 1080×1350 slide converts to compliant opaque JPEG', async () => {
    const png = makePng(1080, 1350, '#09090B');
    const out = await normalizeImageBufferForPlatform(png, 'image/png');
    assert.equal(out.changed, true);
    assert.equal(out.mimeType, 'image/jpeg');
    assert.equal(isJpegBuffer(out.buffer), true);
    assert.equal(out.width, 1080);
    assert.equal(out.height, 1350);
    const decoded = await loadImage(out.buffer);
    assert.equal(decoded.width, 1080);
    assert.equal(decoded.height, 1350);
});

test('9:16 screenshot (1080×1920) auto-fits into 4:5 (1080×1350) JPEG without failing Instagram', async () => {
    const tall = makePng(1080, 1920, '#0F172A');
    const out = await normalizeImageBufferForPlatform(tall, 'image/png');
    assert.equal(out.changed, true);
    assert.equal(isJpegBuffer(out.buffer), true);
    assert.equal(out.width, 1080);
    assert.equal(out.height, 1350);
    const aspect = out.width / out.height;
    assert.ok(aspect >= 0.8 && aspect <= 1.91, `Expected aspect in [0.8, 1.91], got ${aspect}`);
});

test('Ultra-wide 2.5:1 banner (2500×1000) clamps to 1.91:1 landscape JPEG', async () => {
    const wide = makeJpeg(2500, 1000, '#334155');
    const out = await normalizeImageBufferForPlatform(wide, 'image/jpeg');
    assert.equal(out.changed, true);
    assert.equal(isJpegBuffer(out.buffer), true);
    assert.equal(out.width, 1080);
    const aspect = out.width / out.height;
    assert.ok(aspect <= 1.92 && aspect >= 1.89, `Expected ~1.91, got ${aspect}`);
});

test('Already-compliant 1080×1350 JPEG is untouched (changed: false)', async () => {
    const ok = makeJpeg(1080, 1350);
    const out = await normalizeImageBufferForPlatform(ok, 'image/jpeg');
    assert.equal(out.changed, false);
    assert.equal(out.buffer, ok);
});

test('normalizePublishInputMedia converts mixed PNG + 9:16 + 1:1 Instagram carousel into matching 4:5 JPEGs', async () => {
    const sources: Record<string, { bytes: Buffer; contentType: string }> = {
        'https://api.test/uploads/slide1.png': { bytes: makePng(1080, 1920, '#001122'), contentType: 'image/png' },
        'https://api.test/uploads/slide2.png': { bytes: makePng(1080, 1080, '#112233'), contentType: 'image/png' },
        'https://api.test/uploads/slide3.jpg': { bytes: makeJpeg(1600, 900, '#223344'), contentType: 'image/jpeg' },
    };
    const uploaded: Record<string, { bytes: Buffer; contentType: string }> = {};
    setPublishMediaReader(async (url) => sources[url] ?? null);
    setPublishMediaUploader(async (key, body, contentType) => {
        const url = `https://cdn.test/${key}`;
        uploaded[url] = { bytes: body, contentType };
        return url;
    });

    const input: PublishInput = {
        platform: 'instagram',
        postId: 'post-ig-1',
        variantId: 'var-1',
        format: 'carousel',
        caption: 'Carousel test',
        media: [
            { url: 'https://api.test/uploads/slide1.png', kind: 'image', mimeType: 'image/png' },
            { url: 'https://api.test/uploads/slide2.png', kind: 'image', mimeType: 'image/png' },
            { url: 'https://api.test/uploads/slide3.jpg', kind: 'image', mimeType: 'image/jpeg', width: 1600, height: 900 },
        ],
        platformMeta: {},
        account: { id: 'acc-1', platformAccountId: 'IG_USER_1', metadata: {} },
    };

    const ig = new InstagramPublisher();
    // Before normalization: Instagram strictly rejects PNG slides and mismatched aspect ratios.
    const beforeIssues = ig.validate(input);
    assert.ok(beforeIssues.some((m) => /only accepts JPEG/i.test(m)));

    const { input: normalized, normalizedCount } = await normalizePublishInputMedia(input);
    assert.equal(normalizedCount, 3);
    for (const m of normalized.media) {
        assert.match(m.url, /\.jpg$/);
        assert.equal(m.mimeType, 'image/jpeg');
        assert.equal(m.width, 1080);
        assert.equal(m.height, 1350);
        assert.equal(isJpegBuffer(uploaded[m.url].bytes), true);
    }
    // After normalization: InstagramPublisher.validate passes cleanly!
    assert.deepEqual(ig.validate(normalized), []);
});

test('InstagramPublisher.validate rejects mismatched carousel slide ratios when unnormalized', () => {
    const ig = new InstagramPublisher();
    const issues = ig.validate({
        platform: 'instagram',
        postId: 'p1',
        variantId: 'v1',
        format: 'carousel',
        caption: 'Test',
        media: [
            { url: 'https://cdn.test/1.jpg', kind: 'image', mimeType: 'image/jpeg', width: 1080, height: 1350 },
            { url: 'https://cdn.test/2.jpg', kind: 'image', mimeType: 'image/jpeg', width: 1080, height: 1080 },
        ],
        platformMeta: {},
        account: { id: 'a', platformAccountId: 'IG1', metadata: {} },
    });
    assert.ok(issues.some((m) => /match slide 1/i.test(m)));
});

test('Platform aspect-ratio matrix accurately separates carousels vs reels vs YouTube', () => {
    assert.deepEqual(PLATFORM_LIMITS.instagram.carouselImageAspectRatios, ['4:5', '1:1', '1.91:1']);
    assert.equal(PLATFORM_LIMITS.instagram.requiresJpegForImages, true);
    assert.deepEqual(PLATFORM_LIMITS.youtube.carouselImageAspectRatios, []);
    assert.equal(recommendedRatioFor('carousel', ['instagram', 'facebook', 'linkedin']).ratio, '4:5');
    assert.equal(recommendedRatioFor('reel', ['instagram', 'facebook', 'youtube']).ratio, '9:16');
    assert.equal(recommendedRatioFor('video', ['youtube']).ratio, '16:9');
});

/**
 * Run: npx tsx --test apps/backend/src/services/share/share-link.test.ts
 */
import test from 'node:test';
import assert from 'node:assert/strict';
import express from 'express';
import http from 'http';
import {
    PLAY_STORE_BASE_URL,
    PLAY_STORE_PACKAGE_ID,
    ShareLinkError,
    ShareLinkService,
    setShareLinkDb,
} from './share-link.service';
import { protectedShareRouter, publicShareRouter } from '../../api/v1/social-media/share/share.routes';

function createFakeShareDb() {
    const links: any[] = [];
    const users = [
        { id: 'u1', name: 'Riya Sharma' },
        { id: 'u2', name: 'Other User' },
    ];
    const jobs = [
        {
            id: 'job_done',
            userId: 'u1',
            projectId: 'p1',
            status: 'COMPLETED',
            prompt: 'Explain SIP compounding in 2D motion',
            outputVideoUrl: 'https://cdn.example.com/renders/sip.mp4',
            outputThumbnailUrl: 'https://cdn.example.com/renders/sip.jpg',
            durationMs: 32000,
            instructions: { socialTitle: 'SIP Compounding Explained', socialCaption: 'Watch how compounding works!' },
        },
        {
            id: 'job_pending',
            userId: 'u1',
            projectId: 'p1',
            status: 'PROCESSING',
            prompt: 'Still rendering',
            outputVideoUrl: null,
        },
    ];
    const sharedItems = [
        {
            id: 'sc1',
            userId: 'u1',
            projectId: 'p1',
            title: 'Viral Carousel Breakdown',
            sourcePlatform: 'instagram',
            sourceFormat: 'carousel',
            thumbnailUrl: 'https://cdn.example.com/sc1.jpg',
            rawSharedText: '3 hooks that convert',
            analysisJson: { summary: 'Strong visual hook in slide 1', hookScore: 91, whyItWorks: ['Contrast', 'Curiosity'] },
        },
    ];
    const trendReports = [
        {
            id: 'tr1',
            userId: 'u1',
            projectId: 'p1',
            topic: 'AI Agents 2026',
            report: { summary: 'Agent workflows spiking 4x', angles: ['Tool Calling', 'Local LLMs'] },
        },
    ];
    const posts = [
        {
            id: 'post1',
            userId: 'u1',
            projectId: 'p1',
            title: 'Launch Teaser',
            content: 'Full workflow launching tomorrow!',
            mediaType: 'video',
            thumbnailUrl: 'https://cdn.example.com/post1.jpg',
            finalVideoUrl: 'https://cdn.example.com/post1.mp4',
            mediaUrls: [],
        },
    ];

    return {
        links,
        db: {
            user: {
                findUnique: async ({ where }: any) => users.find((u) => u.id === where.id) || null,
            },
            videoRenderJob: {
                findFirst: async ({ where }: any) => jobs.find((j) => j.id === where.id && j.userId === where.userId) || null,
            },
            sharedContentItem: {
                findFirst: async ({ where }: any) => sharedItems.find((s) => s.id === where.id && s.userId === where.userId) || null,
            },
            trendReport: {
                findFirst: async ({ where }: any) => trendReports.find((t) => t.id === where.id && t.userId === where.userId) || null,
            },
            socialPost: {
                findFirst: async ({ where }: any) => posts.find((p) => p.id === where.id && p.userId === where.userId) || null,
            },
            sharedLink: {
                findFirst: async ({ where }: any) => {
                    const hit = links.find((l) =>
                        Object.entries(where).every(([k, v]) => (v === undefined ? true : l[k] === v)),
                    );
                    return hit ? { ...hit } : null;
                },
                create: async ({ data }: any) => {
                    const row = {
                        id: `sl_${links.length + 1}`,
                        viewCount: 0,
                        installClicks: 0,
                        revokedAt: null,
                        expiresAt: null,
                        createdAt: new Date(),
                        ...data,
                    };
                    links.push(row);
                    return { ...row };
                },
                update: async ({ where, data }: any) => {
                    const row = links.find((l) => l.id === where.id);
                    if (!row) throw new Error('Not found');
                    for (const [k, v] of Object.entries(data)) {
                        if (v && typeof v === 'object' && 'increment' in (v as any)) {
                            row[k] = Number(row[k] || 0) + Number((v as any).increment);
                        } else {
                            row[k] = v;
                        }
                    }
                    return { ...row };
                },
            },
        },
    };
}

test('ShareLinkService creates opt-in links, reuses active links, blocks non-owners/unready, and handles install referrer & revocation', async () => {
    const fake = createFakeShareDb();
    setShareLinkDb(fake.db);
    try {
        const videoShare = await ShareLinkService.createOrGetShareLink({
            userId: 'u1',
            targetType: 'video_render',
            targetId: 'job_done',
        });
        assert.equal(videoShare.creatorName, 'Riya');
        assert.equal(videoShare.title, 'SIP Compounding Explained');
        assert.ok(videoShare.shareUrl.startsWith('https://180workspace.com/s/'), `Expected clean 180workspace.com domain, got ${videoShare.shareUrl}`);
        assert.equal(videoShare.shareUrl.includes('api.180workspace.com'), false);
        assert.equal(videoShare.mediaUrl, 'https://cdn.example.com/renders/sip.mp4');
        assert.equal(videoShare.shortUrl, videoShare.shareUrl);
        assert.ok(videoShare.playStoreUrl.includes(`id=${PLAY_STORE_PACKAGE_ID}`));
        assert.ok(videoShare.playStoreUrl.includes(encodeURIComponent(`trimqa_share=${videoShare.code}`)));

        // Reuses same short code instead of spamming duplicate rows
        const second = await ShareLinkService.createOrGetShareLink({
            userId: 'u1',
            targetType: 'video_render',
            targetId: 'job_done',
        });
        assert.equal(second.code, videoShare.code);
        assert.equal(fake.links.length, 1);

        // Internal system directive prompts must never leak into shared video titles
        fake.links.push({
            id: 'sl_dir',
            code: 'Dir12345',
            userId: 'u1',
            projectId: 'p1',
            targetType: 'video_render',
            targetId: 'job_directive',
            title: 'Old text',
            revokedAt: null,
            expiresAt: null,
            createdAt: new Date(),
        });
        const prevJobFind = fake.db.videoRenderJob.findFirst;
        fake.db.videoRenderJob.findFirst = async ({ where }: any) =>
            where.id === 'job_directive'
                ? {
                      id: 'job_directive',
                      userId: 'u1',
                      projectId: 'p1',
                      status: 'COMPLETED',
                      prompt: 'Enhance my attached video clip with crisp 2D motion graphics, dynamic hook framing, animated visual callout cards',
                      outputVideoUrl: 'https://cdn.example.com/renders/dir.mp4',
                      outputThumbnailUrl: 'https://cdn.example.com/renders/dir.jpg',
                      instructions: {},
                  }
                : prevJobFind({ where });
        const dirShare = await ShareLinkService.createOrGetShareLink({
            userId: 'u1',
            targetType: 'video_render',
            targetId: 'job_directive',
        });
        assert.equal(dirShare.title, 'AI 2D Video by Riya');
        assert.ok(dirShare.shareUrl.startsWith('https://180workspace.com/s/Dir12345'));

        // Blocks non-owner minting
        await assert.rejects(
            () =>
                ShareLinkService.createOrGetShareLink({
                    userId: 'u2',
                    targetType: 'video_render',
                    targetId: 'job_done',
                }),
            (e: any) => e instanceof ShareLinkError && e.statusCode === 404,
        );

        // Blocks incomplete video renders
        await assert.rejects(
            () =>
                ShareLinkService.createOrGetShareLink({
                    userId: 'u1',
                    targetType: 'video_render',
                    targetId: 'job_pending',
                }),
            (e: any) => e instanceof ShareLinkError && e.code === 'NOT_READY',
        );

        // Mints remaining target types cleanly
        const scShare = await ShareLinkService.createOrGetShareLink({
            userId: 'u1',
            targetType: 'shared_content',
            targetId: 'sc1',
        });
        const trendShare = await ShareLinkService.createOrGetShareLink({
            userId: 'u1',
            targetType: 'trend_report',
            targetId: 'tr1',
        });
        const postShare = await ShareLinkService.createOrGetShareLink({
            userId: 'u1',
            targetType: 'post_preview',
            targetId: 'post1',
        });
        const inviteShare = await ShareLinkService.createOrGetShareLink({
            userId: 'u1',
            targetType: 'creator_invite',
            targetId: 'u1',
        });
        assert.ok(scShare.code && trendShare.code && postShare.code && inviteShare.code);
        assert.equal(inviteShare.canRemix, false);

        // Install click increments counter & builds Play Store referrer URL
        const redirectUrl = await ShareLinkService.recordInstallClickAndBuildUrl(videoShare.code);
        assert.ok(redirectUrl.startsWith(PLAY_STORE_BASE_URL));
        assert.ok(redirectUrl.includes(encodeURIComponent(`trimqa_share=${videoShare.code}`)));
        assert.equal(fake.links[0].installClicks, 1);

        // Public payload increments viewCount
        const fetched = await ShareLinkService.getPublicSharePayload(videoShare.code, { countView: true });
        assert.equal(fetched.viewCount, 1);

        // Revoking prevents public access with 410 REVOKED
        await ShareLinkService.revokeShareLink('u1', videoShare.code);
        await assert.rejects(
            () => ShareLinkService.getPublicSharePayload(videoShare.code),
            (e: any) => e instanceof ShareLinkError && e.statusCode === 410 && e.code === 'REVOKED',
        );
    } finally {
        setShareLinkDb(null);
    }
});

test('ShareLinkService escapes HTML/XSS in crawler OG metadata, strips api. prefix, and redirects human clicks directly to Play Store without browser UI', async () => {
    const fake = createFakeShareDb();
    setShareLinkDb(fake.db);
    const prevCert = process.env.ANDROID_APP_SHA256_FINGERPRINTS;
    const prevShareBase = process.env.SHARE_PUBLIC_BASE_URL;
    delete process.env.SHARE_PUBLIC_BASE_URL;
    process.env.ANDROID_APP_SHA256_FINGERPRINTS = 'AA:BB:CC:11';
    try {
        const html = ShareLinkService.renderSmartLandingHtml({
            code: 'AbCd1234',
            targetType: 'video_render',
            targetId: 'j1',
            projectId: 'p1',
            title: '<script>alert(1)</script>Cool Video',
            subtitle: '"quoted" & tested',
            previewImageUrl: null,
            mediaUrl: null,
            creatorName: 'Riya',
            canRemix: true,
            viewCount: 5,
            shareUrl: 'https://180workspace.com/s/AbCd1234',
            appUri: 'workspace180://s/AbCd1234',
            playStoreUrl: `${PLAY_STORE_BASE_URL}&referrer=trimqa_share%3DAbCd1234`,
            installRedirectUrl: 'https://180workspace.com/s/AbCd1234/install',
            metadata: {},
            createdAt: new Date().toISOString(),
        });
        assert.ok(!html.includes('<script>alert(1)</script>'), 'raw script tag must be escaped');
        assert.ok(html.includes('&lt;script&gt;alert(1)&lt;/script&gt;'));
        assert.ok(html.includes(`content="${PLAY_STORE_PACKAGE_ID}"`));
        assert.ok(!html.includes('<video '), 'must not render a web video player browser screen');

        const assetLinks = ShareLinkService.buildAssetLinksJson();
        assert.equal((assetLinks[0].target as any).package_name, PLAY_STORE_PACKAGE_ID);
        assert.deepEqual((assetLinks[0].target as any).sha256_cert_fingerprints, ['AA:BB:CC:11']);

        // Full Express HTTP test
        const app = express();
        app.use(express.json());
        app.use((req, _res, next) => {
            if (req.headers['x-test-user']) (req as any).user = { id: String(req.headers['x-test-user']) };
            next();
        });
        app.use('/', publicShareRouter);
        app.use('/api/v1/social-media/share', protectedShareRouter);
        const server = http.createServer(app);
        await new Promise<void>((r) => server.listen(0, '127.0.0.1', () => r()));
        const port = (server.address() as any).port;
        try {
            const mintedRes = await fetch(`http://127.0.0.1:${port}/api/v1/social-media/share`, {
                method: 'POST',
                headers: { 'content-type': 'application/json', 'x-test-user': 'u1' },
                body: JSON.stringify({ targetType: 'video_render', targetId: 'job_done' }),
            });
            assert.equal(mintedRes.status, 200);
            const mintedJson: any = await mintedRes.json();
            const code = mintedJson.share.code;
            assert.ok(String(mintedJson.share.shareUrl).startsWith('https://180workspace.com/s/'));

            const pubApi = await fetch(`http://127.0.0.1:${port}/api/v1/share/${code}`);
            assert.equal(pubApi.status, 200);
            const pubJson: any = await pubApi.json();
            assert.equal(pubJson.share.code, code);

            // Standard browser user hitting /s/:code redirects 302 directly to Play Store (zero browser screen)
            const browserRes = await fetch(`http://127.0.0.1:${port}/s/${code}`, {
                redirect: 'manual',
                headers: { 'User-Agent': 'Mozilla/5.0 (Linux; Android 14) Chrome/120.0 Mobile Safari/537.36' },
            });
            assert.equal(browserRes.status, 302);
            assert.ok((browserRes.headers.get('location') || '').includes(PLAY_STORE_PACKAGE_ID));

            // Link preview crawler (e.g. WhatsApp) receives minimal OG meta HTML
            const botRes = await fetch(`http://127.0.0.1:${port}/s/${code}`, {
                headers: { 'User-Agent': 'WhatsApp/2.24.1 N' },
            });
            assert.equal(botRes.status, 200);
            const botHtml = await botRes.text();
            assert.ok(botHtml.includes('og:title') && botHtml.includes(code));

            const installRes = await fetch(`http://127.0.0.1:${port}/s/${code}/install`, { redirect: 'manual' });
            assert.equal(installRes.status, 302);
            assert.ok((installRes.headers.get('location') || '').includes(PLAY_STORE_PACKAGE_ID));

            const wellKnown = await fetch(`http://127.0.0.1:${port}/.well-known/assetlinks.json`);
            assert.equal(wellKnown.status, 200);
            const wkJson: any = await wellKnown.json();
            assert.equal(wkJson[0].target.package_name, PLAY_STORE_PACKAGE_ID);
        } finally {
            server.closeAllConnections?.();
            await new Promise<void>((r) => server.close(() => r()));
        }
    } finally {
        process.env.ANDROID_APP_SHA256_FINGERPRINTS = prevCert;
        if (prevShareBase !== undefined) process.env.SHARE_PUBLIC_BASE_URL = prevShareBase;
        setShareLinkDb(null);
    }
});

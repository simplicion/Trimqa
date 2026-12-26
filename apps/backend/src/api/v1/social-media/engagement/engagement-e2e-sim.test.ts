import test, { afterEach, beforeEach } from 'node:test';
import assert from 'node:assert/strict';
import http from 'node:http';
import express from 'express';
import engagementRouter from './engagement.routes';
import inboxRouter from '../inbox/social-inbox.routes';
import {
    EngagementDispatcher,
    EngagementMatcher,
    EngagementRateLimiter,
    MemoryLimiterStore,
    MetaEngagementPoller,
    planEngagementActions,
    setEngagementLlmResolver,
    setPublishingDb,
    SocialTokenVault,
} from '@workspace/social-media';
import { FakeModel, FetchMock, createFakeDb, json, setTestEnv } from '../../../../../../../packages/domains/social-media/test/publishing/fakes';

async function withServer(app: express.Express, fn: (base: string) => Promise<void>) {
    const server = http.createServer(app);
    await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', resolve));
    const addr = server.address() as { port: number };
    try {
        await fn(`http://127.0.0.1:${addr.port}`);
    } finally {
        server.closeAllConnections?.();
        await new Promise<void>((resolve) => server.close(() => resolve()));
    }
}

describeOrTest();

function describeOrTest() {
    let db: any;
    let fetchMock: FetchMock;
    let calls: Array<{ method: string; url: string; body: any }> = [];

    beforeEach(async () => {
        setTestEnv();
        db = createFakeDb();
        for (const n of ['socialEngagementRule', 'socialInteractionLog', 'lead', 'brandVoiceProfile', 'socialPost', 'socialPostVariant']) {
            if (!db[n]) db[n] = new FakeModel(n);
        }
        setPublishingDb(db);
        EngagementRateLimiter.useStore(new MemoryLimiterStore());
        EngagementMatcher.resetDedupCache();
        MetaEngagementPoller.resetThrottle();
        calls = [];
        const safeParseBody = (raw: any) => {
            if (!raw) return null;
            if (typeof raw === 'string') {
                try { return JSON.parse(raw); } catch { return raw; }
            }
            return raw;
        };
        fetchMock = new FetchMock((c) => {
            calls.push({ method: c.method, url: c.url, body: safeParseBody(c.body) });
            return json(200, { id: 'ok', success: true, data: [] });
        }).install();
    });

    afterEach(() => {
        fetchMock.restore();
        setEngagementLlmResolver(null);
        EngagementRateLimiter.useStore(null);
    });

    test('planEngagementActions runs AI public reply when actionPublicReplies is blank and actionEnableAiAgent is true', () => {
        const plan = planEngagementActions(
            'instagram',
            { actionAutoLike: true, actionPublicReplies: [], actionEnableAiAgent: true, actionSendDm: true, actionDmTemplate: 'Check DM!' },
            { eventType: 'comment', commentId: 'c-ai-1' },
            { nowMs: Date.now(), commentAtMs: Date.now() - 5000 },
        );
        const byAction = Object.fromEntries(plan.map((p) => [p.action, p]));
        assert.equal(byAction.like.run, true);
        assert.equal(byAction.reply.run, true);
        assert.equal(byAction.dm.run, true);
    });

    test('Instagram Facebook-login uses pageId for private reply / DM and igUserId/likes with comment_id for comment like', async () => {
        await db.socialAccount.create({
            data: {
                id: 'acc-ig-fb',
                userId: 'u-1',
                platform: 'instagram',
                platformAccountId: '178400001',
                accountName: 'Creator',
                username: 'creator',
                isActive: true,
                metadata: { pageId: '999000111', loginMode: 'facebook_login' },
            },
        });
        await SocialTokenVault.saveTokens('acc-ig-fb', 'u-1', { accessToken: 'EAAB_page_token_123' } as any);

        setEngagementLlmResolver(async () => ({
            generate: async () => JSON.stringify({ reply: 'Sent the guide to your DMs!', message: 'Sent!' }),
        }));

        const rule = {
            id: 'r-ai',
            userId: 'u-1',
            name: 'Guide Funnel',
            status: 'active',
            triggerType: 'comment_any',
            triggerKeywords: [],
            matchMode: 'contains',
            actionAutoLike: true,
            actionPublicReplies: [],
            actionEnableAiAgent: true,
            actionSendDm: true,
            actionDmTemplate: 'Here is the link: {deliverable_link}',
            actionDmDeliverableUrl: 'https://trimqa.com/guide',
        };

        const res = await EngagementDispatcher.executeEngagement(rule, {
            userId: 'u-1',
            socialAccountId: 'acc-ig-fb',
            platform: 'instagram',
            eventType: 'comment',
            commentId: 'c-100',
            mediaId: 'm-100',
            senderId: 'fan-1',
            senderHandle: 'fan_handle',
            senderName: 'Fan',
            text: 'send please!',
        });

        assert.equal(res.commentLiked, true);
        assert.ok(res.publicReplySent);
        assert.match(res.dmSent || '', /https:\/\/trimqa\.com\/guide/);

        const likeCall = calls.find((c) => c.url.includes('/178400001/likes'));
        assert.ok(likeCall, 'Expected POST /178400001/likes for IG comment like');
        assert.deepEqual(likeCall.body, { comment_id: 'c-100' });

        const replyCall = calls.find((c) => c.url.includes('/c-100/replies'));
        assert.ok(replyCall, 'Expected POST /c-100/replies for IG public comment reply');

        const dmCall = calls.find((c) => c.url.includes('/999000111/messages'));
        assert.ok(dmCall, 'Expected POST /999000111/messages using Facebook Page ID for private reply');
    });

    test('MetaEngagementPoller polls IG comments and executes comment_keyword rule once (idempotent against re-poll)', async () => {
        await db.socialAccount.create({
            data: {
                id: 'acc-ig-igaa',
                userId: 'u-1',
                platform: 'instagram',
                platformAccountId: '282000111',
                accountName: 'Creator',
                username: 'creator',
                isActive: true,
                reauthRequired: false,
                metadata: { igMessagingId: '1784000222', loginMode: 'instagram_business' },
            },
        });
        await SocialTokenVault.saveTokens('acc-ig-igaa', 'u-1', { accessToken: 'IGAA_direct_tok' } as any);

        await db.socialEngagementRule.create({
            data: {
                id: 'r-poll-1',
                userId: 'u-1',
                socialAccountId: 'acc-ig-igaa',
                platformMediaId: 'm-poll-1',
                name: 'Poll Keyword Funnel',
                status: 'active',
                triggerType: 'comment_keyword',
                triggerKeywords: ['PRICE'],
                matchMode: 'contains',
                actionAutoLike: true,
                actionPublicReplies: ['DM sent @{handle}!'],
                actionSendDm: true,
                actionDmTemplate: 'Hi {name}, pricing is https://trimqa.com/pricing',
                actionEnableAiAgent: true,
            },
        });

        const realFetch = globalThis.fetch;
        fetchMock.restore();
        fetchMock = new FetchMock((c) => {
            let parsedBody: any = null;
            if (typeof c.body === 'string') {
                try { parsedBody = JSON.parse(c.body); } catch { parsedBody = c.body; }
            } else {
                parsedBody = c.body ?? null;
            }
            calls.push({ method: c.method, url: c.url, body: parsedBody });
            if (c.url.includes('/m-poll-1/comments')) {
                return json(200, {
                    data: [
                        { id: 'c-own', text: 'PRICE info', from: { id: '282000111', username: 'creator' }, timestamp: new Date().toISOString() },
                        { id: 'c-real-1', text: 'What is the PRICE?', from: { id: 'prospect-44', username: 'buyer_ali' }, timestamp: new Date().toISOString() },
                    ],
                });
            }
            return json(200, { id: 'ok', success: true });
        }).install();
        void realFetch;

        const first = await MetaEngagementPoller.pollActiveComments({ userId: 'u-1', force: true });
        assert.equal(first.commentsFetched, 2);
        assert.equal(first.rulesExecuted, 1);
        assert.equal(db.socialInteractionLog.rows.length, 1);
        assert.equal(db.socialInteractionLog.rows[0].platformCommentId, 'c-real-1');

        // Uses graph.instagram.com for IGAA tokens
        assert.ok(
            calls.some((c) => c.url.startsWith('https://graph.instagram.com/') && c.url.includes('/1784000222/messages')),
            `Expected graph.instagram.com private reply call, got calls: ${JSON.stringify(calls.map((c) => `${c.method} ${c.url}`))}, log: ${JSON.stringify(db.socialInteractionLog.rows[0])}`,
        );

        // Second poll skips already-logged c-real-1
        const countBefore = calls.filter((c) => c.method === 'POST').length;
        const second = await MetaEngagementPoller.pollActiveComments({ userId: 'u-1', force: true });
        assert.equal(second.rulesExecuted, 0);
        const countAfter = calls.filter((c) => c.method === 'POST').length;
        assert.equal(countAfter, countBefore);
    });

    test('Engagement & Auto-DM HTTP routes (/sync, /ai-settings/bulk, /rules) work end-to-end', async () => {
        await db.project.create({ data: { id: 'proj-1', userId: 'u-1', name: 'Main Project' } });
        await db.socialAccount.create({
            data: {
                id: 'acc-ig-http',
                userId: 'u-1',
                projectId: 'proj-1',
                platform: 'instagram',
                platformAccountId: 'ig-http-1',
                accountName: 'Shop',
                username: 'shop',
                aiInboxMode: 'off',
                isActive: true,
                reauthRequired: false,
            },
        });
        await SocialTokenVault.saveTokens('acc-ig-http', 'u-1', { accessToken: 'tok-http-ig' } as any);

        setEngagementLlmResolver(async () => ({
            generate: async () => JSON.stringify({
                reply: 'Thanks for reaching out! Share your email and we will send details.',
                intent: 'lead',
                escalate: false,
                qualification: { need: 'Video growth', budget: null, timeline: null, authority: null, fit: 'good', score: 75, stage: 'engaged', reason: 'Asked about pricing' },
            }),
        }));

        fetchMock.restore();
        const prevGlobalFetch = globalThis.fetch;
        fetchMock = new FetchMock((c) => {
            let parsedBody: any = null;
            if (typeof c.body === 'string') {
                try { parsedBody = JSON.parse(c.body); } catch { parsedBody = c.body; }
            } else {
                parsedBody = c.body ?? null;
            }
            calls.push({ method: c.method, url: c.url, body: parsedBody });
            if (c.url.includes('/me?fields=')) return json(200, { id: 'ig-http-1', username: 'shop' });
            if (c.url.includes('/ig-http-1/conversations')) {
                return json(200, {
                    data: [
                        {
                            id: 'thread-1',
                            updated_time: new Date().toISOString(),
                            participants: { data: [{ id: 'ig-http-1', username: 'shop' }, { id: 'cust-77', username: 'sara_buyer', name: 'Sara' }] },
                            messages: {
                                data: [
                                    { id: 'msg-77', created_time: new Date().toISOString(), from: { id: 'cust-77', username: 'sara_buyer' }, message: 'Hey! How much are your packages?' },
                                ],
                            },
                        },
                    ],
                });
            }
            return json(200, { id: 'ok', success: true, data: [] });
        }).install();
        const mockFetch = globalThis.fetch;
        (globalThis as any).fetch = async (input: any, init?: any) => {
            const url = typeof input === 'string' ? input : input?.url || '';
            if (url.startsWith('http://127.0.0.1:')) return prevGlobalFetch(input, init);
            return mockFetch(input, init);
        };

        const app = express();
        app.use(express.json());
        app.use((req: any, _res, next) => {
            req.user = { id: 'u-1' };
            next();
        });
        app.use('/api/v1/social-media/engagement', engagementRouter);
        app.use('/api/v1/social-media/inbox', inboxRouter);

        await withServer(app, async (base) => {
            // Enable Auto-DM for Instagram
            const bulkRes = await fetch(`${base}/api/v1/social-media/inbox/ai-settings/bulk`, {
                method: 'PUT',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({ mode: 'qualify', platform: 'instagram', projectId: 'proj-1' }),
            });
            assert.equal(bulkRes.status, 200);
            const bulkJson: any = await bulkRes.json();
            assert.equal(bulkJson.updated, 1);

            // Call POST /engagement/sync -> syncs DM and triggers Auto-DM contextual reply
            const syncRes = await fetch(`${base}/api/v1/social-media/engagement/sync`, {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({ projectId: 'proj-1' }),
            });
            assert.equal(syncRes.status, 200);

            // Allow async fire-and-forget dispatchSyncedInboundDm tick to settle
            await new Promise((r) => setTimeout(r, 80));

            assert.ok(calls.some((c) => c.method === 'POST' && c.url.includes('/ig-http-1/messages')), 'Expected Auto-DM reply to be sent to cust-77');
            assert.ok(db.socialConversation.rows.some((c: any) => c.platformThreadId === 'cust-77' && c.leadStage === 'engaged'));
        }).finally(() => {
            (globalThis as any).fetch = prevGlobalFetch;
        });
    });

    test('Instagram unsupported comment-like & ineligible private-reply classify as skipped instead of partial/failed', async () => {
        await db.socialAccount.create({
            data: {
                id: 'acc-ig-skip',
                userId: 'u-1',
                platform: 'instagram',
                platformAccountId: '1784000999',
                accountName: 'Creator',
                username: 'creator',
                isActive: true,
                reauthRequired: false,
            },
        });
        await SocialTokenVault.saveTokens('acc-ig-skip', 'u-1', { accessToken: 'tok-fb-ig' } as any);

        const rule = {
            id: 'r-ig-skip',
            userId: 'u-1',
            socialAccountId: 'acc-ig-skip',
            name: 'Skip Test',
            status: 'active',
            triggerType: 'comment_keyword',
            triggerKeywords: ['INFO'],
            matchMode: 'contains',
            actionAutoLike: true,
            actionPublicReplies: ['Sent you a note @{handle}!'],
            actionSendDm: true,
            actionDmTemplate: 'Hi {name}',
            actionEnableAiAgent: false,
        };
        await db.socialEngagementRule.create({ data: rule });

        fetchMock.restore();
        fetchMock = new FetchMock((c) => {
            if (c.url.includes('/likes')) {
                return json(400, { error: { message: 'Unsupported post request. Object with ID \'28205\' does not support this operation', code: 100 } });
            }
            if (c.url.includes('/messages')) {
                return json(400, { error: { message: 'The comment is invalid for a private reply', code: 100 } });
            }
            return json(200, { id: 'reply-ok-1' });
        }).install();

        const out = await EngagementDispatcher.executeEngagement(rule, {
            userId: 'u-1',
            socialAccountId: 'acc-ig-skip',
            platform: 'instagram',
            eventType: 'comment',
            commentId: '28205',
            mediaId: 'm-skip-1',
            senderId: 'prince-1',
            senderHandle: 'prince_gupta_here',
            senderName: 'Prince',
            text: 'INFO please',
        });

        const byAction = Object.fromEntries((out.actions || []).map((a) => [a.action, a]));
        assert.equal(byAction.reply?.status, 'sent');
        assert.equal(byAction.like?.status, 'skipped');
        assert.equal(byAction.like?.reason, 'unsupported_on_platform');
        assert.equal(byAction.dm?.status, 'skipped');
        assert.equal(byAction.dm?.reason, 'private_reply_ineligible');

        const log = db.socialInteractionLog.rows[db.socialInteractionLog.rows.length - 1];
        assert.equal(log.status, 'success');
        assert.equal(log.errorMessage, 'like: unsupported_on_platform; dm: private_reply_ineligible');
    });
}

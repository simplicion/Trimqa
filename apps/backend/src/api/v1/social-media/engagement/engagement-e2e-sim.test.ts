import test, { afterEach, beforeEach } from 'node:test';
import assert from 'node:assert/strict';
import http from 'node:http';
import express from 'express';
import engagementRouter from './engagement.routes';
import inboxRouter from '../inbox/social-inbox.routes';
import {
    AccountMediaService,
    EngagementDispatcher,
    EngagementMatcher,
    EngagementRateLimiter,
    MemoryLimiterStore,
    MetaEngagementPoller,
    MetaWebhooksService,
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
        assert.equal(log.errorMessage ?? null, null);
    });

    test('actionAiPublicReply=false suppresses public replies while keeping DM delivery & AI follow-up enabled', async () => {
        await db.socialAccount.create({
            data: {
                id: 'acc-dm-only',
                userId: 'u-1',
                platform: 'instagram',
                platformAccountId: '1784000777',
                accountName: 'Creator',
                username: 'creator',
                isActive: true,
            },
        });
        await SocialTokenVault.saveTokens('acc-dm-only', 'u-1', { accessToken: 'IGAA_tok_dm_only' } as any);

        const rule = {
            id: 'r-no-pub',
            userId: 'u-1',
            socialAccountId: 'acc-dm-only',
            name: 'DM Only Rule',
            status: 'active',
            triggerType: 'comment_keyword',
            triggerKeywords: ['PROMPT'],
            matchMode: 'contains',
            actionAutoLike: false,
            actionPublicReplies: [],
            actionAiPublicReply: false,
            actionSendDm: true,
            actionDmTemplate: 'Here is your prompt: {deliverable_link}',
            actionDmDeliverableUrl: 'https://trimqa.com/prompt',
            actionEnableAiAgent: true,
        };

        const out = await EngagementDispatcher.executeEngagement(rule, {
            userId: 'u-1',
            socialAccountId: 'acc-dm-only',
            platform: 'instagram',
            eventType: 'comment',
            commentId: 'c-dm-only-1',
            mediaId: 'm-dm-only-1',
            senderId: 'fan-dm-only',
            senderHandle: 'fan_dm_only',
            text: 'PROMPT',
        });

        assert.equal(out.publicReplySent, undefined);
        assert.match(out.dmSent || '', /https:\/\/trimqa\.com\/prompt/);
        assert.equal(calls.some((c) => c.url.includes('/replies')), false, 'No public comment reply call should be made');
    });

    test('Meta webhook postback (I Followed) + duplicate dm_inbound rule falls through to AI Inbox Auto-Reply', async () => {
        await db.socialAccount.create({
            data: {
                id: 'acc-wh-full',
                userId: 'u-1',
                projectId: 'proj-1',
                platform: 'instagram',
                platformAccountId: '1784000888',
                accountName: 'Trimqa Creator',
                username: 'trimqa.creator',
                isActive: true,
                aiInboxMode: 'qualify',
                metadata: { igMessagingId: '1784000888', loginMode: 'instagram_business' },
            },
        });
        await SocialTokenVault.saveTokens('acc-wh-full', 'u-1', { accessToken: 'IGAA_wh_full_tok' } as any);

        await db.socialEngagementRule.create({
            data: {
                id: 'r-follow-postback',
                userId: 'u-1',
                projectId: 'proj-1',
                socialAccountId: null, // Universal rule!
                name: 'Follow Gate Rule',
                status: 'active',
                triggerType: 'comment_keyword',
                triggerKeywords: ['TOOL'],
                matchMode: 'contains',
                actionAutoLike: false,
                actionPublicReplies: [],
                actionAiPublicReply: false,
                actionSendDm: true,
                actionDmTemplate: 'Unlocked! {link}',
                actionDmDeliverableUrl: 'https://trimqa.com/tool',
                requireFollow: true,
                actionDmAfterFollowTemplate: 'Thanks for following! Link: {link}',
                actionEnableAiAgent: true,
            },
        });

        // Catch-all DM rule also active on project
        await db.socialEngagementRule.create({
            data: {
                id: 'r-dm-greeting',
                userId: 'u-1',
                projectId: 'proj-1',
                socialAccountId: null,
                name: 'First DM Greeting',
                status: 'active',
                triggerType: 'dm_inbound',
                triggerKeywords: [],
                matchMode: 'contains',
                actionAutoLike: false,
                actionPublicReplies: [],
                actionAiPublicReply: false,
                actionSendDm: true,
                actionDmTemplate: 'Welcome {name}! Ask anything here.',
                actionEnableAiAgent: true,
            },
        });

        setEngagementLlmResolver(async () => ({
            generate: async () =>
                JSON.stringify({
                    reply: 'Our plan is ₹1,499/mo with a 3-day free trial. Want me to send the setup guide?',
                    qualification: { need: 'pricing info', budget: null, timeline: null, authority: null, fit: 'good', score: 55, stage: 'engaged', reason: 'asked price' },
                }),
        }));

        // Step A: Fan is in pending_follow, taps "I've Followed" postback while is_user_follow_business=false -> reminder sent
        await db.socialInteractionLog.create({
            data: {
                id: 'log-pf-1',
                userId: 'u-1',
                ruleId: 'r-follow-postback',
                socialAccountId: 'acc-wh-full',
                platform: 'instagram',
                platformCommentId: 'c-pf-1',
                platformMediaId: 'm-pf-1',
                recipientId: 'fan-pb-1',
                recipientHandle: 'fan_pb',
                status: 'pending_follow',
                followStatus: 'pending',
            },
        });

        let followApiValue = false;
        fetchMock.restore();
        fetchMock = new FetchMock((c) => {
            calls.push({ method: c.method, url: c.url, body: (() => { try { return JSON.parse(String(c.body || '')); } catch { return c.body; } })() });
            if (c.url.includes('is_user_follow_business')) {
                return json(200, { id: 'fan-pb-1', username: 'fan_pb', is_user_follow_business: followApiValue });
            }
            return json(200, { recipient_id: 'fan-pb-1', message_id: 'msg-ok' });
        }).install();

        await MetaWebhooksService.handleWebhookEvent({
            object: 'instagram',
            entry: [
                {
                    id: '1784000888',
                    time: Math.floor(Date.now() / 1000),
                    messaging: [
                        {
                            sender: { id: 'fan-pb-1' },
                            recipient: { id: '1784000888' },
                            timestamp: Date.now(),
                            postback: { title: "I've Followed", payload: 'CONFIRM_FOLLOW' },
                        },
                    ],
                },
            ],
        });
        assert.ok(
            calls.some((c) => c.method === 'POST' && JSON.stringify(c.body || '').includes('CONFIRM_FOLLOW')),
            'Postback with is_user_follow_business=false should send interactive reminder card',
        );

        // Step B: Fan follows and taps postback again -> Reward DM delivered & pending_follow upgraded
        followApiValue = true;
        calls = [];
        await MetaWebhooksService.handleWebhookEvent({
            object: 'instagram',
            entry: [
                {
                    id: '1784000888',
                    time: Math.floor(Date.now() / 1000),
                    messaging: [
                        {
                            sender: { id: 'fan-pb-1' },
                            recipient: { id: '1784000888' },
                            timestamp: Date.now() + 5000,
                            postback: { title: "I've Followed", payload: 'CONFIRM_FOLLOW' },
                        },
                    ],
                },
            ],
        });
        const rewardCall = calls.find((c) => c.method === 'POST' && JSON.stringify(c.body || '').includes('trimqa.com/tool'));
        assert.ok(rewardCall, 'Postback after follow should deliver reward DM');
        const pfLog = await db.socialInteractionLog.findUnique({ where: { id: 'log-pf-1' } });
        assert.equal(pfLog.status, 'success');
        assert.equal(pfLog.followStatus, 'verified');

        // Step C: New DM user triggers greeting rule once -> 2nd DM falls through duplicate_skipped to AI Inbox Auto-Reply
        calls = [];
        await MetaWebhooksService.handleWebhookEvent({
            object: 'instagram',
            entry: [
                {
                    id: '1784000888',
                    time: Math.floor(Date.now() / 1000),
                    messaging: [
                        {
                            sender: { id: 'fan-dm-chat' },
                            recipient: { id: '1784000888' },
                            timestamp: Date.now(),
                            message: { mid: 'm-chat-1', text: 'Hey there!' },
                        },
                    ],
                },
            ],
        });
        assert.ok(
            calls.some((c) => c.method === 'POST' && JSON.stringify(c.body || '').includes('Welcome')),
            'First DM should trigger dm_inbound greeting rule',
        );

        calls = [];
        await MetaWebhooksService.handleWebhookEvent({
            object: 'instagram',
            entry: [
                {
                    id: '1784000888',
                    time: Math.floor(Date.now() / 1000),
                    messaging: [
                        {
                            sender: { id: 'fan-dm-chat' },
                            recipient: { id: '1784000888' },
                            timestamp: Date.now() + 3000,
                            message: { mid: 'm-chat-2', text: 'What is the monthly price?' },
                        },
                    ],
                },
            ],
        });
        assert.ok(
            calls.some((c) => c.method === 'POST' && JSON.stringify(c.body || '').includes('1,499')),
            'Second DM must fall through duplicate dm_inbound rule to AI Inbox Auto-Reply instead of dying silently',
        );
    });

    test('AccountMediaService lists recent videos/posts for YouTube and LinkedIn in addition to IG/FB', async () => {
        await db.socialAccount.create({
            data: { id: 'acc-yt-media', userId: 'u-1', platform: 'youtube', platformAccountId: 'UC_test_1', accountName: 'YT Test', isActive: true },
        });
        await SocialTokenVault.saveTokens('acc-yt-media', 'u-1', { accessToken: 'yt_tok' } as any);

        await db.socialAccount.create({
            data: { id: 'acc-li-media', userId: 'u-1', platform: 'linkedin', platformAccountId: 'urn:li:organization:123', accountName: 'LI Test', isActive: true },
        });
        await SocialTokenVault.saveTokens('acc-li-media', 'u-1', { accessToken: 'li_tok' } as any);

        fetchMock.restore();
        fetchMock = new FetchMock((c) => {
            if (c.url.includes('youtube/v3/channels')) return json(200, { items: [{ contentDetails: { relatedPlaylists: { uploads: 'UU_1' } } }] });
            if (c.url.includes('youtube/v3/playlistItems')) {
                return json(200, {
                    items: [{ contentDetails: { videoId: 'vid_abc' }, snippet: { title: 'My AI Tutorial', publishedAt: '2026-12-27T10:00:00Z', thumbnails: { medium: { url: 'https://i.ytimg.com/vi/vid_abc/mqdefault.jpg' } } } }],
                    nextPageToken: 'next_yt_2',
                });
            }
            if (c.url.includes('youtube/v3/videos')) return json(200, { items: [{ id: 'vid_abc', statistics: { commentCount: '14' } }] });
            if (c.url.includes('api.linkedin.com')) {
                return json(200, { elements: [{ id: 'urn:li:share:999', commentary: 'Launching Trimqa v2', createdAt: 1735296000000 }] });
            }
            return json(200, {});
        }).install();

        const ytPage = await AccountMediaService.listRecentMedia('u-1', 'acc-yt-media');
        assert.equal(ytPage.items.length, 1);
        assert.equal(ytPage.items[0].id, 'vid_abc');
        assert.equal(ytPage.items[0].commentsCount, 14);
        assert.equal(ytPage.nextCursor, 'next_yt_2');

        const liPage = await AccountMediaService.listRecentMedia('u-1', 'acc-li-media');
        assert.equal(liPage.items.length, 1);
        assert.equal(liPage.items[0].id, 'urn:li:share:999');
    });

    test('Universal rule stays strictly isolated by projectId & followReminderSent prevents reminder spam loops', async () => {
        await db.socialAccount.create({
            data: { id: 'acc-proj-a', userId: 'u-1', projectId: 'proj-A', platform: 'instagram', platformAccountId: 'ig_a', accountName: 'A', username: 'brand_a', isActive: true },
        });
        await db.socialAccount.create({
            data: { id: 'acc-proj-b', userId: 'u-1', projectId: 'proj-B', platform: 'instagram', platformAccountId: 'ig_b', accountName: 'B', username: 'brand_b', isActive: true },
        });
        await SocialTokenVault.saveTokens('acc-proj-a', 'u-1', { accessToken: 'tok_a' } as any);
        await SocialTokenVault.saveTokens('acc-proj-b', 'u-1', { accessToken: 'tok_b' } as any);

        await db.socialEngagementRule.create({
            data: {
                id: 'r-univ-a',
                userId: 'u-1',
                projectId: 'proj-A',
                socialAccountId: null, // Universal in Project A only!
                name: 'Proj A Universal',
                status: 'active',
                triggerType: 'comment_keyword',
                triggerKeywords: ['SECRET'],
                matchMode: 'contains',
                actionAutoLike: false,
                actionPublicReplies: [],
                actionAiPublicReply: false,
                actionSendDm: true,
                actionDmTemplate: 'A reward',
                actionEnableAiAgent: false,
            },
        });

        const matchOnB = await EngagementMatcher.findMatchingRule({
            userId: 'u-1',
            projectId: 'proj-B',
            socialAccountId: 'acc-proj-b',
            platform: 'instagram',
            eventType: 'comment',
            commentId: 'c-cross-1',
            mediaId: 'm-cross-1',
            senderId: 'fan-x',
            senderHandle: 'fan_x',
            text: 'SECRET',
        });
        assert.equal(matchOnB, null, 'Universal rule from Project A must never match Project B');

        const matchOnA = await EngagementMatcher.findMatchingRule({
            userId: 'u-1',
            projectId: 'proj-A',
            socialAccountId: 'acc-proj-a',
            platform: 'instagram',
            eventType: 'comment',
            commentId: 'c-own-1',
            mediaId: 'm-own-1',
            senderId: 'fan-x',
            senderHandle: 'fan_x',
            text: 'SECRET',
        });
        assert.equal(matchOnA?.id, 'r-univ-a', 'Universal rule from Project A matches Project A');

        // Anti-spam follow reminder guard: non-confirmation follow-up question after already reminded returns false cleanly
        await db.socialEngagementRule.create({
            data: {
                id: 'r-fg-cap',
                userId: 'u-1',
                projectId: 'proj-A',
                socialAccountId: 'acc-proj-a',
                name: 'FG Cap',
                status: 'active',
                triggerType: 'comment_keyword',
                triggerKeywords: ['PDF'],
                actionSendDm: true,
                actionDmTemplate: 'Here PDF',
                requireFollow: true,
            },
        });
        await db.socialInteractionLog.create({
            data: {
                id: 'log-cap-1',
                userId: 'u-1',
                ruleId: 'r-fg-cap',
                socialAccountId: 'acc-proj-a',
                platform: 'instagram',
                recipientId: 'fan-cap',
                recipientHandle: 'fan_cap',
                status: 'pending_follow',
                followStatus: 'pending',
                payload: { followReminderSent: true },
            },
        });

        fetchMock.restore();
        fetchMock = new FetchMock((c) => {
            calls.push({ method: c.method, url: c.url, body: c.body });
            if (c.url.includes('is_user_follow_business')) {
                return json(200, { id: 'fan-cap', is_user_follow_business: false });
            }
            return json(200, { recipient_id: 'fan-cap', message_id: 'm1' });
        }).install();

        const accA = await db.socialAccount.findUnique({ where: { id: 'acc-proj-a' } });
        const pendingLog = await db.socialInteractionLog.findUnique({ where: { id: 'log-cap-1' } });
        calls = [];
        const skippedSecondReminder = await EngagementDispatcher.resolveFollowGate(
            pendingLog,
            {
                userId: 'u-1',
                projectId: 'proj-A',
                socialAccountId: 'acc-proj-a',
                platform: 'instagram',
                eventType: 'dm',
                senderId: 'fan-cap',
                senderHandle: 'fan_cap',
                text: 'Wait what time is the webinar?',
            },
            accA,
        );
        assert.equal(skippedSecondReminder, false, 'Repeated non-confirmation question should not re-spam follow reminder');
        assert.equal(calls.some((c) => c.method === 'POST'), false);
    });

    test('Existing Post media discovery + replies work for LinkedIn, YouTube, and Facebook composite IDs', async () => {
        await db.project.create({ data: { id: 'proj-cross', userId: 'u-1', name: 'Cross Channel' } });
        await db.socialAccount.create({
            data: {
                id: 'acc-li-x',
                userId: 'u-1',
                projectId: 'proj-cross',
                platform: 'linkedin',
                platformAccountId: 'urn:li:organization:778899',
                accountName: 'Acme Corp',
                username: 'acme-corp',
                isActive: true,
                reauthRequired: false,
            },
        });
        await db.socialAccount.create({
            data: {
                id: 'acc-yt-x',
                userId: 'u-1',
                projectId: 'proj-cross',
                platform: 'youtube',
                platformAccountId: 'UC_BRAND_123',
                accountName: 'Acme YT',
                username: 'acmeyt',
                isActive: true,
                reauthRequired: false,
            },
        });
        await db.socialAccount.create({
            data: {
                id: 'acc-fb-x',
                userId: 'u-1',
                projectId: 'proj-cross',
                platform: 'facebook',
                platformAccountId: '11223344',
                accountName: 'Acme FB Page',
                username: 'acmefb',
                isActive: true,
                reauthRequired: false,
            },
        });
        await SocialTokenVault.saveTokens('acc-li-x', 'u-1', { accessToken: 'tok-li-x' } as any);
        await SocialTokenVault.saveTokens('acc-yt-x', 'u-1', { accessToken: 'tok-yt-x' } as any);
        await SocialTokenVault.saveTokens('acc-fb-x', 'u-1', { accessToken: 'tok-fb-x' } as any);

        await db.socialPost.create({
            data: {
                id: 'post-li-db-1',
                userId: 'u-1',
                projectId: 'proj-cross',
                title: 'LinkedIn Launch Post',
                content: 'Published via Trimqa',
                mediaUrls: ['https://cdn.example.com/li-cover.png'],
            },
        });
        await db.socialPostVariant.create({
            data: {
                id: 'var-li-db-1',
                postId: 'post-li-db-1',
                socialAccountId: 'acc-li-x',
                platform: 'linkedin',
                publishStatus: 'published',
                externalId: 'urn:li:ugcPost:99001122',
                externalUrl: 'https://www.linkedin.com/feed/update/urn:li:ugcPost:99001122/',
                publishedAt: new Date(),
            },
        });

        fetchMock.restore();
        fetchMock = new FetchMock((c) => {
            let parsedBody: any = null;
            if (typeof c.body === 'string') {
                try { parsedBody = JSON.parse(c.body); } catch { parsedBody = c.body; }
            } else {
                parsedBody = c.body ?? null;
            }
            calls.push({ method: c.method, url: c.url, body: parsedBody });
            if (c.url.includes('api.linkedin.com/rest/posts')) {
                return json(403, { message: 'Not enough permissions to access posts' });
            }
            if (c.url.includes('youtube/v3/channels') && c.url.includes('id=UC_BRAND_123')) {
                return json(200, { items: [{ contentDetails: { relatedPlaylists: { uploads: 'UU_BRAND_123' } } }] });
            }
            if (c.url.includes('youtube/v3/playlistItems')) {
                return json(200, {
                    items: [{ contentDetails: { videoId: 'yt_vid_55' }, snippet: { title: 'YT Existing Video', thumbnails: { medium: { url: 'https://i.ytimg.com/vi/yt_vid_55/mqdefault.jpg' } } } }],
                });
            }
            if (c.url.includes('youtube/v3/videos')) {
                return json(200, { items: [{ id: 'yt_vid_55', statistics: { commentCount: '12' } }] });
            }
            if (c.url.includes('11223344/posts')) {
                return json(200, { data: [{ id: '11223344_889900', message: 'FB Page Post' }] });
            }
            if (c.url.includes('11223344/videos')) {
                return json(200, { data: [{ id: '776655', title: 'FB Reel', permalink_url: '/reel/776655' }] });
            }
            return json(200, { id: 'ok', success: true });
        }).install();

        // 1. LinkedIn still surfaces Trimqa-published post even when /rest/posts lacks read scope
        const liMedia = await AccountMediaService.listRecentMedia('u-1', 'acc-li-x');
        assert.equal(liMedia.items.some((m) => m.id === 'urn:li:ugcPost:99001122'), true);

        // 2. YouTube resolves brand channel by ID first
        const ytMedia = await AccountMediaService.listRecentMedia('u-1', 'acc-yt-x');
        assert.equal(ytMedia.items.some((m) => m.id === 'yt_vid_55' && m.commentsCount === 12), true);

        // 3. Facebook merges /posts + /videos
        const fbMedia = await AccountMediaService.listRecentMedia('u-1', 'acc-fb-x');
        assert.equal(fbMedia.items.some((m) => m.id === '11223344_889900'), true);
        assert.equal(fbMedia.items.some((m) => m.id === '776655'), true);

        // 4. LinkedIn replyToComment targets rootPostUrn + parentComment instead of comment URN as object
        await db.socialEngagementRule.create({
            data: {
                id: 'r-li-reply',
                userId: 'u-1',
                projectId: 'proj-cross',
                socialAccountId: 'acc-li-x',
                platformMediaId: 'urn:li:ugcPost:99001122',
                name: 'LinkedIn Post Funnel',
                status: 'active',
                triggerType: 'comment_keyword',
                triggerKeywords: ['INFO'],
                actionAutoLike: false,
                actionPublicReplies: ['Thanks! Check out our docs.'],
                actionSendDm: false,
            },
        });
        const liRule = await db.socialEngagementRule.findUnique({ where: { id: 'r-li-reply' } });
        const liExec = await EngagementDispatcher.executeEngagement(liRule, {
            userId: 'u-1',
            projectId: 'proj-cross',
            socialAccountId: 'acc-li-x',
            platform: 'linkedin',
            eventType: 'comment',
            mediaId: 'urn:li:ugcPost:99001122',
            commentId: 'urn:li:comment:(urn:li:ugcPost:99001122,12345)',
            senderId: 'urn:li:person:alice',
            senderHandle: 'alice',
            text: 'Can you share INFO?',
        });
        assert.equal(liExec.publicReplySent, 'Thanks! Check out our docs.');
        const liReplyCall = calls.find((c) => c.method === 'POST' && c.url.includes('socialActions/urn%3Ali%3AugcPost%3A99001122/comments'));
        assert.ok(liReplyCall, 'LinkedIn reply must post to encoded rootPostUrn socialActions endpoint');
        assert.equal(liReplyCall.body.object, 'urn:li:ugcPost:99001122');
        assert.equal(liReplyCall.body.parentComment, 'urn:li:comment:(urn:li:ugcPost:99001122,12345)');

        // 5. Facebook composite ID matching: rule saved with '11223344_889900' matches webhook/polled mediaId '889900'
        await db.socialEngagementRule.create({
            data: {
                id: 'r-fb-comp',
                userId: 'u-1',
                projectId: 'proj-cross',
                socialAccountId: 'acc-fb-x',
                platformMediaId: '11223344_889900',
                name: 'FB Post Funnel',
                status: 'active',
                triggerType: 'comment_keyword',
                triggerKeywords: ['LINK'],
                actionAutoLike: false,
                actionPublicReplies: ['Sending link!'],
                actionSendDm: false,
            },
        });
        const matchedFb = await EngagementMatcher.findMatchingRule({
            userId: 'u-1',
            projectId: 'proj-cross',
            socialAccountId: 'acc-fb-x',
            platform: 'facebook',
            eventType: 'comment',
            mediaId: '889900',
            senderId: 'fb-user-1',
            senderHandle: 'fb_user',
            text: 'Send LINK please',
        });
        assert.equal(matchedFb?.id, 'r-fb-comp');
    });
}

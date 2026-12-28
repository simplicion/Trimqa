import { describe, it, afterEach } from 'node:test';
import assert from 'node:assert/strict';
import { EngagementMatcher, EngagementRuleService } from '@workspace/social-media';
import { prisma } from '@workspace/db';

describe('EngagementMatcher simulation & live scoping + rule telemetry', () => {
    const origFindMany = (prisma as any).socialEngagementRule.findMany;
    const origLogFindMany = (prisma as any).socialInteractionLog.findMany;

    afterEach(() => {
        (prisma as any).socialEngagementRule.findMany = origFindMany;
        (prisma as any).socialInteractionLog.findMany = origLogFindMany;
    });

    it('matches active Instagram specific-post comment_any rule during dry-run simulation without mediaId', async () => {
        const fakeRule = {
            id: 'rule_testing_1',
            userId: 'co_1',
            name: 'testing',
            status: 'active',
            socialAccountId: 'acc_ig_1',
            platformMediaId: '180222333444',
            postId: null,
            triggerType: 'comment_any',
            triggerKeywords: [],
            matchMode: 'contains',
            socialAccount: { id: 'acc_ig_1', platform: 'instagram', username: 'snapyio' },
        };

        (prisma as any).socialEngagementRule.findMany = async (args: any) => {
            // Confirm simulation did NOT restrict out platformMediaId rules when mediaId is omitted
            assert.equal(args.where.AND, undefined);
            return [fakeRule];
        };

        const igMatch = await EngagementMatcher.findMatchingRule(
            {
                userId: 'co_1',
                socialAccountId: '',
                platform: 'instagram',
                eventType: 'comment',
                text: 'Can you send me the free blueprint please?',
                senderId: 'sim_user_1',
                senderHandle: 'prospect_jane',
            },
            { isSimulation: true },
        );
        assert.equal(igMatch?.id, 'rule_testing_1');

        const fbMatch = await EngagementMatcher.findMatchingRule(
            {
                userId: 'co_1',
                socialAccountId: '',
                platform: 'facebook',
                eventType: 'comment',
                text: 'Can you send me the free blueprint please?',
                senderId: 'sim_user_1',
                senderHandle: 'prospect_jane',
            },
            { isSimulation: true },
        );
        assert.equal(fbMatch, null);
    });

    it('strictly skips specific-post rule in live webhook mode when mediaId does not match', async () => {
        const fakeRule = {
            id: 'rule_testing_1',
            userId: 'co_1',
            name: 'testing',
            status: 'active',
            socialAccountId: 'acc_ig_1',
            platformMediaId: '180222333444',
            postId: null,
            triggerType: 'comment_any',
            triggerKeywords: [],
            matchMode: 'contains',
        };
        (prisma as any).socialEngagementRule.findMany = async () => [fakeRule];

        const wrongPost = await EngagementMatcher.findMatchingRule({
            userId: 'co_1',
            socialAccountId: 'acc_ig_1',
            platform: 'instagram',
            eventType: 'comment',
            mediaId: '999999',
            text: 'hi',
            senderId: 'u1',
            senderHandle: 'jane',
        });
        assert.equal(wrongPost, null);

        const rightPost = await EngagementMatcher.findMatchingRule({
            userId: 'co_1',
            socialAccountId: 'acc_ig_1',
            platform: 'instagram',
            eventType: 'comment',
            mediaId: '180222333444',
            text: 'hi',
            senderId: 'u1',
            senderHandle: 'jane',
        });
        assert.equal(rightPost?.id, 'rule_testing_1');
    });

    it('enriches listRules with real comment replies, follow-verified count, and targetPostTitle', async () => {
        (prisma as any).socialEngagementRule.findMany = async () => [
            {
                id: 'r1',
                userId: 'co_1',
                name: 'Reel Funnel',
                status: 'active',
                statsTriggeredCount: 3,
                statsDmsSentCount: 1,
                statsCommentsLiked: 2,
                socialPost: { id: 'p1', title: 'How Meta Ads Rank', content: 'body' },
            },
        ];
        (prisma as any).socialInteractionLog.findMany = async () => [
            { ruleId: 'r1', publicReplySent: 'Check your DMs!', commentLiked: true, dmSent: 'Here is the link', followStatus: 'verified', createdAt: new Date('2026-12-28T10:15:00.000Z') },
            { ruleId: 'r1', publicReplySent: 'Sent!', commentLiked: true, dmSent: 'Sent link', followStatus: 'pending', createdAt: new Date('2026-12-28T12:30:00.000Z') },
            { ruleId: 'r1', publicReplySent: null, commentLiked: true, dmSent: null, followStatus: 'verified', createdAt: new Date('2026-12-28T09:00:00.000Z') },
        ];

        const rows = await EngagementRuleService.listRules('co_1');
        assert.equal(rows.length, 1);
        assert.equal(rows[0].targetPostTitle, 'How Meta Ads Rank');
        assert.equal(rows[0].totalCommentReplies, 2);
        assert.equal(rows[0].totalLiked, 3);
        assert.equal(rows[0].totalDmsSent, 2);
        assert.equal(rows[0].totalFollowVerified, 2);
        assert.equal(rows[0].lastTriggeredAt, '2026-12-28T12:30:00.000Z');
    });
});

/**
 * Meta & YouTube Engagement Poller:
 * Reliable background & pull-to-refresh fallback for comment & DM automations when real-time webhooks
 * are delayed, unsubscribed, or unavailable (e.g. YouTube, Meta App Review, Instagram Login edge cases).
 *
 * Strictly deduplicated against `SocialInteractionLog` so webhooks and polling never double-execute.
 */
import { InstagramPublisher } from '../adapters/meta.adapter';
import { LinkedInAdapter } from '../adapters/linkedin.adapter';
import { metaGraphUrl } from '../publishing/config';
import { getDb, providerFetch, readBody } from '../publishing/http';
import { SocialTokenVault } from '../publishing/token-vault';
import { VAULT_ACCOUNT_SELECT } from '../tenant-scope';
import { EngagementDispatcher } from './engagement-dispatcher';
import { EngagementMatcher } from './engagement-matcher';
import { LeadScannerService } from './lead-scanner.service';
import { InboundEngagementEvent } from './types';

export interface MetaPollResult {
    accountsChecked: number;
    mediaChecked: number;
    commentsFetched: number;
    rulesExecuted: number;
    errors: Array<{ accountId: string; error: string }>;
}

const MAX_COMMENT_AGE_MS = 7 * 24 * 60 * 60 * 1000;

export class MetaEngagementPoller {
    private static lastCommentPollMs = new Map<string, number>();
    private static lastDmPollMs = new Map<string, number>();
    private static readonly MIN_POLL_INTERVAL_MS = 120_000; // 2 min per account

    static resetThrottle(): void {
        this.lastCommentPollMs.clear();
        this.lastDmPollMs.clear();
    }

    /**
     * Polls comments on Instagram, Facebook, and YouTube for active comment rules.
     */
    static async pollActiveComments(opts: { userId?: string; force?: boolean } = {}): Promise<MetaPollResult> {
        const db = getDb();
        const result: MetaPollResult = {
            accountsChecked: 0,
            mediaChecked: 0,
            commentsFetched: 0,
            rulesExecuted: 0,
            errors: [],
        };

        const activeRules = await db.socialEngagementRule.findMany({
            where: {
                status: 'active',
                triggerType: { in: ['comment_keyword', 'comment_any'] },
                ...(opts.userId ? { userId: opts.userId } : {}),
            },
            include: {
                socialAccount: { select: VAULT_ACCOUNT_SELECT },
            },
        });
        if (!activeRules.length) return result;

        const targetAccounts = new Map<string, any>();
        for (const rule of activeRules) {
            if (rule.socialAccount) {
                const plat = String(rule.socialAccount.platform).toLowerCase();
                if (['instagram', 'facebook', 'youtube'].includes(plat) && rule.socialAccount.isActive && !rule.socialAccount.reauthRequired) {
                    targetAccounts.set(rule.socialAccount.id, rule.socialAccount);
                }
            } else {
                const userAccounts = await db.socialAccount.findMany({
                    where: {
                        userId: rule.userId,
                        ...(rule.projectId ? { projectId: rule.projectId } : {}),
                        platform: { in: ['instagram', 'facebook', 'youtube'] },
                        isActive: true,
                        reauthRequired: false,
                    },
                    select: VAULT_ACCOUNT_SELECT,
                });
                for (const acc of userAccounts) {
                    targetAccounts.set(acc.id, acc);
                }
            }
        }

        result.accountsChecked = targetAccounts.size;
        if (!targetAccounts.size) return result;

        const nowMs = Date.now();
        for (const account of targetAccounts.values()) {
            const lastMs = this.lastCommentPollMs.get(account.id) || 0;
            if (!opts.force && nowMs - lastMs < this.MIN_POLL_INTERVAL_MS) continue;
            this.lastCommentPollMs.set(account.id, nowMs);

            const platform = String(account.platform).toLowerCase();
            let token: string;
            try {
                token = await SocialTokenVault.getAccessToken(account);
            } catch (err: any) {
                result.errors.push({ accountId: account.id, error: err?.message || 'Token error' });
                continue;
            }

            try {
                const accountRules = activeRules.filter(
                    (r: any) =>
                        r.userId === account.userId &&
                        (!r.projectId || !account.projectId || r.projectId === account.projectId) &&
                        (r.socialAccountId === null || r.socialAccountId === account.id),
                );
                const mediaIds = new Set<string>();
                const ruleByMedia = new Map<string, string>(); // platformMediaId -> postId

                for (const r of accountRules) {
                    if (r.platformMediaId) {
                        mediaIds.add(String(r.platformMediaId));
                        if (r.postId) ruleByMedia.set(String(r.platformMediaId), String(r.postId));
                    } else if (r.postId) {
                        const post = await db.socialPost.findFirst({
                            where: { id: r.postId, userId: account.userId },
                            include: { variants: true },
                        });
                        for (const v of post?.variants || []) {
                            if (String(v.platform).toLowerCase() === platform && v.externalId) {
                                mediaIds.add(String(v.externalId));
                                ruleByMedia.set(String(v.externalId), String(r.postId));
                            }
                        }
                    }
                }

                // For global rules (all posts), also discover recent published variants & recent live media
                if (accountRules.some((r: any) => !r.postId && !r.platformMediaId)) {
                    const recentVariants = await db.socialPostVariant.findMany({
                        where: {
                            socialAccountId: account.id,
                            platform,
                            publishStatus: 'published',
                            publishedAt: { gte: new Date(nowMs - 14 * 86_400_000) },
                        },
                        select: { externalId: true, postId: true },
                        take: 8,
                        orderBy: { publishedAt: 'desc' },
                    });
                    for (const v of recentVariants) {
                        if (v.externalId) {
                            mediaIds.add(String(v.externalId));
                            if (v.postId) ruleByMedia.set(String(v.externalId), String(v.postId));
                        }
                    }

                    if (platform === 'instagram') {
                        const listUrl = metaGraphUrl(`${encodeURIComponent(account.platformAccountId)}/media?fields=id,timestamp&limit=8`, token, 'instagram');
                        const listRes = await providerFetch('instagram', listUrl, { headers: { Authorization: `Bearer ${token}` }, timeoutMs: 10_000 });
                        const listBody = await readBody(listRes);
                        for (const m of Array.isArray(listBody?.data) ? listBody.data : []) {
                            if (m?.id) mediaIds.add(String(m.id));
                        }
                    } else if (platform === 'facebook') {
                        const listUrl = metaGraphUrl(`${encodeURIComponent(account.platformAccountId)}/posts?fields=id,created_time&limit=8`, token, 'facebook');
                        const listRes = await providerFetch('facebook', listUrl, { headers: { Authorization: `Bearer ${token}` }, timeoutMs: 10_000 });
                        const listBody = await readBody(listRes);
                        for (const m of Array.isArray(listBody?.data) ? listBody.data : []) {
                            if (m?.id) mediaIds.add(String(m.id));
                        }
                    } else if (platform === 'youtube') {
                        const channelId = String(account.platformAccountId || '').trim();
                        let chBody: any = null;
                        if (channelId && channelId.startsWith('UC')) {
                            const byIdRes = await providerFetch(
                                'youtube',
                                `https://www.googleapis.com/youtube/v3/channels?part=contentDetails&id=${encodeURIComponent(channelId)}`,
                                { headers: { Authorization: `Bearer ${token}` }, timeoutMs: 10_000 },
                            );
                            if (byIdRes.ok) chBody = await readBody(byIdRes);
                        }
                        if (!chBody?.items?.length) {
                            const chRes = await providerFetch(
                                'youtube',
                                'https://www.googleapis.com/youtube/v3/channels?part=contentDetails&mine=true',
                                { headers: { Authorization: `Bearer ${token}` }, timeoutMs: 10_000 },
                            );
                            chBody = await readBody(chRes);
                        }
                        const uploadsId = chBody?.items?.[0]?.contentDetails?.relatedPlaylists?.uploads;
                        if (uploadsId) {
                            const plRes = await providerFetch(
                                'youtube',
                                `https://www.googleapis.com/youtube/v3/playlistItems?part=contentDetails&playlistId=${encodeURIComponent(uploadsId)}&maxResults=8`,
                                { headers: { Authorization: `Bearer ${token}` }, timeoutMs: 10_000 },
                            );
                            const plBody = await readBody(plRes);
                            for (const it of Array.isArray(plBody?.items) ? plBody.items : []) {
                                const vid = it?.contentDetails?.videoId;
                                if (vid) mediaIds.add(String(vid));
                            }
                        }
                    }
                }

                const meta = (account.metadata && typeof account.metadata === 'object' ? account.metadata : {}) as Record<string, any>;
                const selfIds = new Set<string>([
                    String(account.platformAccountId || ''),
                    String(meta.igUserId || ''),
                    String(meta.igMessagingId || ''),
                    String(meta.pageId || ''),
                ].filter(Boolean));
                const selfHandle = String(account.username || '').replace(/^@/, '').trim().toLowerCase();

                for (const mediaId of Array.from(mediaIds).slice(0, 10)) {
                    result.mediaChecked++;
                    const comments = await this.fetchCommentsForMedia(platform, mediaId, token);
                    result.commentsFetched += comments.length;

                    for (const c of comments) {
                        if (!c.commentId || !c.text) continue;
                        if (c.timestamp && nowMs - c.timestamp > MAX_COMMENT_AGE_MS) continue;
                        if (c.senderId && selfIds.has(c.senderId)) continue;
                        const handleNorm = c.senderHandle.replace(/^@/, '').trim().toLowerCase();
                        if (selfHandle && handleNorm && handleNorm === selfHandle) continue;

                        const existing = await db.socialInteractionLog.findFirst({
                            where: {
                                userId: account.userId,
                                platformCommentId: c.commentId,
                                status: { in: ['success', 'partial', 'pending_follow', 'rate_limited', 'duplicate_skipped'] },
                            },
                            select: { id: true },
                        });
                        if (existing) continue;

                        const event: InboundEngagementEvent = {
                            userId: account.userId,
                            projectId: account.projectId || undefined,
                            socialAccountId: account.id,
                            platform: platform as any,
                            eventType: 'comment',
                            commentId: c.commentId,
                            mediaId,
                            postId: ruleByMedia.get(mediaId),
                            senderId: c.senderId || c.senderHandle || c.commentId,
                            senderHandle: c.senderHandle || c.senderId || 'user',
                            senderName: c.senderName || c.senderHandle || 'User',
                            text: c.text,
                            timestamp: c.timestamp || nowMs,
                        };

                        await LeadScannerService.captureCommentLeadIfSignal({
                            userId: account.userId,
                            projectId: account.projectId || undefined,
                            platform,
                            commentId: c.commentId,
                            authorId: c.senderId,
                            authorHandle: c.senderHandle,
                            authorName: c.senderName,
                            postId: event.postId,
                            text: c.text,
                            ownUsernames: selfHandle ? [selfHandle] : [],
                        }).catch(() => 'skipped');

                        const matched = await EngagementMatcher.findMatchingRule(event);
                        if (matched) {
                            const exec = await EngagementDispatcher.executeEngagement(matched, event);
                            if (exec.matched && !exec.skippedReason) {
                                result.rulesExecuted++;
                            }
                        }
                    }
                }
            } catch (err: any) {
                result.errors.push({ accountId: account.id, error: err?.message || String(err) });
            }
        }

        return result;
    }

    /**
     * Triggers background DM sync + Auto-DM dispatch for accounts with `aiInboxMode != 'off'` or active `dm_inbound` rules.
     */
    static async pollActiveDms(opts: { userId?: string; force?: boolean } = {}): Promise<{ accountsSynced: number }> {
        const db = getDb();
        const { SocialInboxService } = require('../social-inbox.service');
        const activeRules = await db.socialEngagementRule.findMany({
            where: { status: 'active', triggerType: 'dm_inbound', ...(opts.userId ? { userId: opts.userId } : {}) },
            select: { userId: true, socialAccountId: true },
        });
        const dmRuleUsers = new Set<string>(activeRules.map((r: any) => String(r.userId)));

        const accounts = await db.socialAccount.findMany({
            where: {
                isActive: true,
                reauthRequired: false,
                platform: { in: ['instagram', 'facebook'] },
                ...(opts.userId ? { userId: opts.userId } : {}),
            },
            select: { id: true, userId: true, platform: true, aiInboxMode: true, projectId: true },
        });

        const nowMs = Date.now();
        const toSync = new Map<string, { userId: string; platform: string }>();
        for (const acc of accounts) {
            const wantsAi = acc.aiInboxMode && acc.aiInboxMode !== 'off';
            const wantsRule = dmRuleUsers.has(String(acc.userId));
            if (!wantsAi && !wantsRule) continue;

            const lastMs = this.lastDmPollMs.get(acc.id) || 0;
            if (!opts.force && nowMs - lastMs < this.MIN_POLL_INTERVAL_MS) continue;
            this.lastDmPollMs.set(acc.id, nowMs);
            toSync.set(`${acc.userId}:${acc.platform}`, { userId: String(acc.userId), platform: String(acc.platform) });
        }

        let accountsSynced = 0;
        for (const item of toSync.values()) {
            try {
                await SocialInboxService.syncConversations({ userId: item.userId, platform: item.platform });
                accountsSynced++;
            } catch (err: any) {
                console.warn(`[MetaEngagementPoller] DM sync warning for ${item.userId}/${item.platform}:`, err?.message);
            }
        }
        return { accountsSynced };
    }

    private static async fetchCommentsForMedia(
        platform: string,
        mediaId: string,
        token: string,
    ): Promise<Array<{ commentId: string; senderId: string; senderHandle: string; senderName: string; text: string; timestamp?: number }>> {
        try {
            if (platform === 'instagram') {
                const url = metaGraphUrl(
                    `${encodeURIComponent(mediaId)}/comments?fields=id,text,timestamp,username,from{id,username}&limit=25`,
                    token,
                    'instagram',
                );
                const res = await providerFetch('instagram', url, { headers: { Authorization: `Bearer ${token}` }, timeoutMs: 10_000 });
                const body = await readBody(res);
                if (!res.ok || !Array.isArray(body?.data)) return [];
                return body.data.map((c: any) => ({
                    commentId: String(c.id || ''),
                    senderId: String(c.from?.id || c.from?.username || c.username || ''),
                    senderHandle: String(c.from?.username || c.username || c.from?.id || ''),
                    senderName: String(c.from?.username || c.username || 'Instagram User'),
                    text: String(c.text || '').trim(),
                    timestamp: c.timestamp ? Date.parse(String(c.timestamp)) : undefined,
                }));
            }
            if (platform === 'facebook') {
                const url = metaGraphUrl(
                    `${encodeURIComponent(mediaId)}/comments?fields=id,message,created_time,from{id,name}&limit=25`,
                    token,
                    'facebook',
                );
                const res = await providerFetch('facebook', url, { headers: { Authorization: `Bearer ${token}` }, timeoutMs: 10_000 });
                const body = await readBody(res);
                if (!res.ok || !Array.isArray(body?.data)) return [];
                return body.data.map((c: any) => ({
                    commentId: String(c.id || ''),
                    senderId: String(c.from?.id || ''),
                    senderHandle: String(c.from?.name || c.from?.id || 'fb.user'),
                    senderName: String(c.from?.name || 'Facebook User'),
                    text: String(c.message || '').trim(),
                    timestamp: c.created_time ? Date.parse(String(c.created_time)) : undefined,
                }));
            }
            if (platform === 'youtube') {
                const url = `https://www.googleapis.com/youtube/v3/commentThreads?part=snippet&videoId=${encodeURIComponent(mediaId)}&maxResults=25`;
                const res = await providerFetch('youtube', url, { headers: { Authorization: `Bearer ${token}` }, timeoutMs: 10_000 });
                const body = await readBody(res);
                if (!res.ok || !Array.isArray(body?.items)) return [];
                return body.items.map((item: any) => {
                    const top = item?.snippet?.topLevelComment;
                    const sn = top?.snippet || {};
                    return {
                        commentId: String(top?.id || item?.id || ''),
                        senderId: String(sn.authorChannelId?.value || sn.authorDisplayName || ''),
                        senderHandle: String(sn.authorDisplayName || 'YouTube User'),
                        senderName: String(sn.authorDisplayName || 'YouTube User'),
                        text: String(sn.textOriginal || sn.textDisplay || '').trim(),
                        timestamp: sn.publishedAt ? Date.parse(String(sn.publishedAt)) : undefined,
                    };
                });
            }
        } catch (err: any) {
            console.warn(`[MetaEngagementPoller] fetchCommentsForMedia(${platform}, ${mediaId}) error:`, err?.message);
        }
        return [];
    }
}

/**
 * Unified per-platform media/video listing, aggregate Home platform summaries,
 * scoped video comments triage, and direct platform comment interactions (like & reply).
 */
import { getOrSetCacheJson, prisma } from '@workspace/db';
import { CraftPlatform, toCraftPlatform } from '@workspace/ai/content/craft';
import { LinkedInAdapter } from '../adapters/linkedin.adapter';
import { MetaAdapter, InstagramPublisher } from '../adapters/meta.adapter';
import { YouTubeLiveProvider } from '../youtube/live.provider';
import { metaGraphUrl } from '../publishing/config';
import { getDb, providerFetch } from '../publishing/http';
import { SocialTokenVault } from '../publishing/token-vault';
import { SAFE_ACCOUNT_SELECT, SocialDomainError, requireUserId, VAULT_ACCOUNT_SELECT } from '../tenant-scope';
import { triageComment } from './comment-triage';

export interface PlatformVideoItem {
    id: string;
    platform: CraftPlatform;
    socialAccountId: string | null;
    postId: string | null;
    title: string;
    caption: string;
    mediaType: string;
    thumbnailUrl: string | null;
    videoUrl: string | null;
    permalink: string | null;
    publishedAt: string | null;
    views: number;
    likes: number;
    commentsCount: number;
    sharesCount?: number;
    inquiries: number;
    conversions: number;
    unread: number;
    attachedRuleId: string | null;
}

export interface PlatformHomeSummary {
    platform: CraftPlatform;
    connected: boolean;
    audienceTerm: 'subscribers' | 'followers';
    contentTerm: 'videos' | 'posts';
    totalViews: number;
    totalLikes: number;
    totalComments: number;
    totalShares: number;
    totalVideosUploaded: number;
    followersCount: number;
    engagementRate: number;
    growthRatePct: number | null;
    viewsSeries: number[];
    latestVideo: PlatformVideoItem | null;
}

function buildViewsSeries(items: PlatformVideoItem[], rangeStartMs: number | null, endMs: number, buckets = 7): number[] {
    if (!items.length) return Array(buckets).fill(0);
    const validTs = items
        .map((it) => (it.publishedAt ? Date.parse(it.publishedAt) : NaN))
        .filter((ts) => Number.isFinite(ts));
    const minTs = rangeStartMs ?? (validTs.length ? Math.min(...validTs) : endMs - 30 * 86_400_000);
    const span = Math.max(1, endMs - minTs);
    const out = Array(buckets).fill(0);
    for (const it of items) {
        const rawTs = it.publishedAt ? Date.parse(it.publishedAt) : endMs;
        const ts = Number.isFinite(rawTs) ? Math.min(endMs, Math.max(minTs, rawTs)) : endMs;
        const ratio = (ts - minTs) / span;
        const idx = Math.min(buckets - 1, Math.max(0, Math.floor(ratio * buckets)));
        out[idx] += Number(it.views || 0);
    }
    return out;
}

export interface VideoCommentItem {
    id: string;
    authorName: string;
    authorHandle: string;
    authorAvatar: string | null;
    profileUrl: string | null;
    text: string;
    likeCount: number;
    createdAt: string | null;
    bucket: string;
    nextStep: string;
    autoReplied: boolean;
    autoReplyText: string | null;
    dmSent: boolean;
    replies: Array<{
        id: string;
        authorName: string;
        text: string;
        createdAt: string | null;
    }>;
}

function buildCommenterProfileUrl(platform: CraftPlatform, handleOrId: string, authorChannelUrl?: string | null): string | null {
    if (authorChannelUrl && /^https?:\/\//i.test(authorChannelUrl)) return authorChannelUrl;
    const raw = String(handleOrId || '').trim().replace(/^@/, '');
    if (!raw || raw === 'anonymous') return null;
    switch (platform) {
        case 'instagram':
            return `https://www.instagram.com/${encodeURIComponent(raw)}/`;
        case 'facebook':
            return `https://www.facebook.com/${encodeURIComponent(raw)}`;
        case 'youtube':
            return raw.startsWith('UC') ? `https://www.youtube.com/channel/${encodeURIComponent(raw)}` : `https://www.youtube.com/@${encodeURIComponent(raw)}`;
        case 'linkedin':
            return `https://www.linkedin.com/in/${encodeURIComponent(raw)}`;
        default:
            return null;
    }
}

async function safeJson(res: Response): Promise<any> {
    try {
        return await res.json();
    } catch {
        return null;
    }
}

export class PlatformVideosService {
    private static async resolveProject(userId: string, projectId: string) {
        const db = getDb() || (prisma as any);
        const p = await db.project.findFirst({
            where: { id: String(projectId), userId },
            select: { id: true, name: true },
        });
        if (!p) throw new SocialDomainError('NOT_FOUND', 404, 'Project not found');
        return db;
    }

    private static async fetchAccountFollowers(
        acc: any,
        token: string,
        platform: CraftPlatform,
    ): Promise<number> {
        const id = encodeURIComponent(acc.platformAccountId || '');
        const meta = acc?.metadata && typeof acc.metadata === 'object' ? (acc.metadata as Record<string, any>) : {};
        const storedFallback = Number(meta.followersCount ?? meta.subscriberCount ?? 0) || 0;
        if (!id) return storedFallback;
        try {
            if (platform === 'instagram') {
                const url = metaGraphUrl(`${id}?fields=followers_count,media_count`, token, 'instagram');
                const body = await safeJson(await providerFetch('instagram', url, {
                    headers: { Authorization: `Bearer ${token}` },
                    timeoutMs: 8_000,
                }));
                const live = Number(body?.followers_count);
                if (Number.isFinite(live) && live >= 0) return live;
            }
            if (platform === 'facebook') {
                const url = metaGraphUrl(`${id}?fields=followers_count,fan_count`, token, 'facebook');
                const body = await safeJson(await providerFetch('facebook', url, {
                    headers: { Authorization: `Bearer ${token}` },
                    timeoutMs: 8_000,
                }));
                const live = Number(body?.followers_count ?? body?.fan_count);
                if (Number.isFinite(live) && live >= 0) return live;
            }
            if (platform === 'youtube') {
                const body = await safeJson(await providerFetch(
                    'youtube',
                    'https://www.googleapis.com/youtube/v3/channels?part=statistics&mine=true',
                    { headers: { Authorization: `Bearer ${token}` }, timeoutMs: 8_000 },
                ));
                const live = Number(body?.items?.[0]?.statistics?.subscriberCount);
                if (Number.isFinite(live) && live >= 0) return live;
            }
            if (platform === 'linkedin') {
                const rawUrn = String(acc.platformAccountId || '');
                const urn = rawUrn.startsWith('urn:') ? rawUrn : `urn:li:organization:${rawUrn}`;
                const netUrl = `https://api.linkedin.com/v2/networkSizes/${encodeURIComponent(urn)}?edgeType=CompanyFollowedByMember`;
                const body = await safeJson(await providerFetch('linkedin', netUrl, {
                    headers: { Authorization: `Bearer ${token}`, 'X-Restli-Protocol-Version': '2.0.0' },
                    timeoutMs: 8_000,
                }));
                const live = Number(body?.firstDegreeSize);
                if (Number.isFinite(live) && live >= 0) return live;
            }
        } catch {}
        return storedFallback;
    }

    private static async enrichInstagramInsights(
        items: Array<Partial<PlatformVideoItem> & { id: string }>,
        token: string,
    ): Promise<void> {
        const slice = items.slice(0, 20);
        for (let i = 0; i < slice.length; i += 5) {
            const batch = slice.slice(i, i + 5);
            await Promise.all(batch.map(async (it) => {
                try {
                    const url = metaGraphUrl(
                        `${encodeURIComponent(it.id)}/insights?metric=views,reach,saved,shares`,
                        token,
                        'instagram',
                    );
                    let body = await safeJson(await providerFetch('instagram', url, {
                        headers: { Authorization: `Bearer ${token}` },
                        timeoutMs: 6_000,
                    }));
                    if (!Array.isArray(body?.data)) {
                        const fallbackUrl = metaGraphUrl(
                            `${encodeURIComponent(it.id)}/insights?metric=impressions,reach,saved,shares`,
                            token,
                            'instagram',
                        );
                        body = await safeJson(await providerFetch('instagram', fallbackUrl, {
                            headers: { Authorization: `Bearer ${token}` },
                            timeoutMs: 6_000,
                        }));
                    }
                    if (!Array.isArray(body?.data)) return;
                    let bestViews = it.views || 0;
                    let shares = it.sharesCount || 0;
                    for (const row of body.data) {
                        const v = Number(row?.values?.[0]?.value ?? row?.total_value?.value ?? 0) || 0;
                        if (row?.name === 'views' || row?.name === 'plays' || row?.name === 'impressions' || row?.name === 'reach') {
                            bestViews = Math.max(bestViews, v);
                        } else if (row?.name === 'shares') {
                            shares = Math.max(shares, v);
                        }
                    }
                    it.views = bestViews;
                    it.sharesCount = shares;
                } catch {}
            }));
        }
    }

    private static async enrichFacebookInsights(
        items: Array<Partial<PlatformVideoItem> & { id: string }>,
        token: string,
    ): Promise<void> {
        const slice = items.slice(0, 15);
        for (let i = 0; i < slice.length; i += 5) {
            const batch = slice.slice(i, i + 5);
            await Promise.all(batch.map(async (it) => {
                try {
                    const url = metaGraphUrl(
                        `${encodeURIComponent(it.id)}/insights?metric=post_impressions_unique,post_video_views`,
                        token,
                        'facebook',
                    );
                    const body = await safeJson(await providerFetch('facebook', url, {
                        headers: { Authorization: `Bearer ${token}` },
                        timeoutMs: 6_000,
                    }));
                    if (!Array.isArray(body?.data)) return;
                    let bestViews = it.views || 0;
                    for (const row of body.data) {
                        const v = Number(row?.values?.[0]?.value ?? 0) || 0;
                        if (v > bestViews) bestViews = v;
                    }
                    it.views = bestViews;
                } catch {}
            }));
        }
    }

    private static async fetchAccountMediaItems(
        acc: any,
        token: string,
        platform: CraftPlatform,
    ): Promise<Array<Partial<PlatformVideoItem> & { id: string }>> {
        const id = encodeURIComponent(acc.platformAccountId || '');
        if (!id) return [];

        try {
            if (platform === 'instagram') {
                const fields = 'id,caption,media_type,media_product_type,thumbnail_url,media_url,permalink,timestamp,like_count,comments_count';
                const url = metaGraphUrl(`${id}/media?fields=${fields}&limit=35`, token, 'instagram');
                const res = await providerFetch('instagram', url, {
                    headers: { Authorization: `Bearer ${token}` },
                    timeoutMs: 12_000,
                });
                const body = await safeJson(res);
                if (!res.ok || !Array.isArray(body?.data)) return [];
                const items: Array<Partial<PlatformVideoItem> & { id: string }> = body.data.map((m: any) => {
                    const caption = typeof m.caption === 'string' ? m.caption : '';
                    const isVideo = m.media_type === 'VIDEO' || m.media_product_type === 'REELS';
                    return {
                        id: String(m.id),
                        platform: 'instagram' as CraftPlatform,
                        socialAccountId: acc.id,
                        title: caption.split(/\r?\n/)[0]?.slice(0, 90) || (isVideo ? 'Instagram Reel' : 'Instagram Post'),
                        caption,
                        mediaType: m.media_product_type === 'REELS' ? 'REEL' : String(m.media_type || 'POST'),
                        thumbnailUrl: m.thumbnail_url || (!isVideo ? m.media_url : null) || null,
                        videoUrl: isVideo ? (m.media_url || null) : null,
                        permalink: m.permalink ?? null,
                        publishedAt: m.timestamp ?? null,
                        views: typeof m.video_views === 'number' ? m.video_views : 0,
                        likes: typeof m.like_count === 'number' ? m.like_count : 0,
                        commentsCount: typeof m.comments_count === 'number' ? m.comments_count : 0,
                    };
                });
                await this.enrichInstagramInsights(items, token);
                return items;
            }

            if (platform === 'facebook') {
                const fields = 'id,message,full_picture,permalink_url,created_time,attachments{media_type,url,source},reactions.summary(true).limit(0),comments.summary(true).limit(0)';
                const url = metaGraphUrl(`${id}/posts?fields=${fields}&limit=35`, token, 'facebook');
                const res = await providerFetch('facebook', url, {
                    headers: { Authorization: `Bearer ${token}` },
                    timeoutMs: 12_000,
                });
                const body = await safeJson(res);
                if (!res.ok || !Array.isArray(body?.data)) return [];
                const items: Array<Partial<PlatformVideoItem> & { id: string }> = body.data.map((p: any) => {
                    const caption = typeof p.message === 'string' ? p.message : '';
                    const att = Array.isArray(p.attachments?.data) ? p.attachments.data[0] : null;
                    const mediaType = String(att?.media_type || 'POST').toUpperCase();
                    return {
                        id: String(p.id),
                        platform: 'facebook' as CraftPlatform,
                        socialAccountId: acc.id,
                        title: caption.split(/\r?\n/)[0]?.slice(0, 90) || 'Facebook Post',
                        caption,
                        mediaType,
                        thumbnailUrl: p.full_picture ?? null,
                        videoUrl: mediaType.includes('VIDEO') ? (att?.source || att?.url || null) : null,
                        permalink: p.permalink_url ?? null,
                        publishedAt: p.created_time ?? null,
                        views: 0,
                        likes: typeof p.reactions?.summary?.total_count === 'number' ? p.reactions.summary.total_count : 0,
                        commentsCount: typeof p.comments?.summary?.total_count === 'number' ? p.comments.summary.total_count : 0,
                    };
                });
                await this.enrichFacebookInsights(items, token);
                return items;
            }

            if (platform === 'youtube') {
                const chRes = await providerFetch(
                    'youtube',
                    'https://www.googleapis.com/youtube/v3/channels?part=contentDetails,statistics&mine=true',
                    { headers: { Authorization: `Bearer ${token}` }, timeoutMs: 12_000 },
                );
                const chData = await safeJson(chRes);
                const uploadsId = chData?.items?.[0]?.contentDetails?.relatedPlaylists?.uploads;
                if (!uploadsId) return [];

                const plRes = await providerFetch(
                    'youtube',
                    `https://www.googleapis.com/youtube/v3/playlistItems?part=snippet,contentDetails&playlistId=${encodeURIComponent(uploadsId)}&maxResults=35`,
                    { headers: { Authorization: `Bearer ${token}` }, timeoutMs: 12_000 },
                );
                const plData = await safeJson(plRes);
                const plItems = Array.isArray(plData?.items) ? plData.items : [];
                const videoIds = plItems.map((it: any) => it.contentDetails?.videoId || it.snippet?.resourceId?.videoId).filter(Boolean);
                if (!videoIds.length) return [];

                const vidRes = await providerFetch(
                    'youtube',
                    `https://www.googleapis.com/youtube/v3/videos?part=snippet,statistics,contentDetails&id=${encodeURIComponent(videoIds.join(','))}`,
                    { headers: { Authorization: `Bearer ${token}` }, timeoutMs: 12_000 },
                );
                const vidData = await safeJson(vidRes);
                const vids = Array.isArray(vidData?.items) ? vidData.items : [];
                return vids.map((v: any) => {
                    const snip = v.snippet || {};
                    const stats = v.statistics || {};
                    const thumb = snip.thumbnails?.high?.url || snip.thumbnails?.medium?.url || snip.thumbnails?.default?.url || null;
                    return {
                        id: String(v.id),
                        platform: 'youtube' as CraftPlatform,
                        socialAccountId: acc.id,
                        title: String(snip.title || 'YouTube Video'),
                        caption: String(snip.description || ''),
                        mediaType: 'VIDEO',
                        thumbnailUrl: thumb,
                        videoUrl: `https://www.youtube.com/watch?v=${encodeURIComponent(String(v.id))}`,
                        permalink: `https://www.youtube.com/watch?v=${encodeURIComponent(String(v.id))}`,
                        publishedAt: snip.publishedAt ?? null,
                        views: Number(stats.viewCount) || 0,
                        likes: Number(stats.likeCount) || 0,
                        commentsCount: Number(stats.commentCount) || 0,
                    };
                });
            }

            if (platform === 'linkedin') {
                const posts = await LinkedInAdapter.fetchPosts(acc.platformAccountId, token, 30);
                return posts.map((p: any) => {
                    const postUrn = String(p.id || p.urn || '');
                    const caption = String(p.commentary || p.specificContent?.['com.linkedin.ugc.ShareContent']?.shareCommentary?.text || '');
                    return {
                        id: postUrn,
                        platform: 'linkedin' as CraftPlatform,
                        socialAccountId: acc.id,
                        title: caption.split(/\r?\n/)[0]?.slice(0, 90) || 'LinkedIn Post',
                        caption,
                        mediaType: p.content?.media ? 'VIDEO' : 'POST',
                        thumbnailUrl: null,
                        videoUrl: null,
                        permalink: postUrn.startsWith('urn:li:') ? `https://www.linkedin.com/feed/update/${encodeURIComponent(postUrn)}/` : null,
                        publishedAt: p.createdAt ? new Date(p.createdAt).toISOString() : null,
                        views: 0,
                        likes: 0,
                        commentsCount: 0,
                    };
                }).filter((p) => Boolean(p.id));
            }
        } catch (err: any) {
            console.warn(`[PlatformVideos] ${platform} media fetch notice:`, err?.message);
        }
        return [];
    }

    static normalizeAnalyticsRange(raw?: string | null): 'current_month' | '2m' | '3m' | '4m' | 'all' {
        const s = String(raw || '').trim().toLowerCase();
        if (s === '2m' || s === '2months' || s === '60d') return '2m';
        if (s === '3m' || s === '3months' || s === '90d') return '3m';
        if (s === '4m' || s === '4months' || s === '120d') return '4m';
        if (s === 'all' || s === 'all_time' || s === 'lifetime') return 'all';
        return 'current_month';
    }

    static resolveAnalyticsWindow(rawRange: string | undefined, now: Date): {
        range: 'current_month' | '2m' | '3m' | '4m' | 'all';
        start: Date | null;
        end: Date;
    } {
        const range = this.normalizeAnalyticsRange(rawRange);
        if (range === 'all') return { range, start: null, end: now };
        if (range === 'current_month') {
            return {
                range,
                start: new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), 1, 0, 0, 0, 0)),
                end: now,
            };
        }
        const monthsBack = range === '2m' ? 2 : range === '3m' ? 3 : 4;
        const start = new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth() - monthsBack, now.getUTCDate(), 0, 0, 0, 0));
        return { range, start, end: now };
    }

    /**
     * Unified list of all posts/videos/reels for a project & platform, with pipeline KPIs and per-video stats.
     */
    static async listPlatformVideos(
        rawPlatform: unknown,
        params: { userId: string; projectId: string; query?: string; range?: string },
    ) {
        const userId = requireUserId(params.userId);
        const platform = toCraftPlatform(rawPlatform);
        if (!platform) throw new SocialDomainError('INVALID_INPUT', 400, 'Unknown platform');
        const db = await this.resolveProject(userId, params.projectId);
        const projectId = String(params.projectId);
        const now = new Date();
        const window = this.resolveAnalyticsWindow(params.range, now);
        const scope = { userId, projectId };
        const onPlatform = {
            OR: [{ socialAccount: { platform } }, { variants: { some: { platform } } }],
        };

        const [accounts, totalPosts, publishedCount, scheduledCount, dbPosts, rules, logs] = await Promise.all([
            db.socialAccount.findMany({
                where: { ...scope, platform, isActive: true },
                select: { ...VAULT_ACCOUNT_SELECT },
            }),
            db.socialPost.count({ where: { ...scope, ...onPlatform } }),
            db.socialPost.count({ where: { ...scope, ...onPlatform, status: 'published' } }),
            db.socialPost.count({ where: { ...scope, ...onPlatform, status: { in: ['scheduled', 'approved'] }, scheduledFor: { gt: now } } }),
            db.socialPost.findMany({
                where: { ...scope, ...onPlatform, status: { in: ['published', 'partially_published'] } },
                orderBy: [{ publishedAt: 'desc' }, { createdAt: 'desc' }],
                take: 40,
                include: { variants: { where: { platform } } },
            }),
            db.socialEngagementRule.findMany({
                where: { ...scope, status: 'active' },
                select: { id: true, postId: true, platformMediaId: true, socialAccountId: true },
            }),
            db.socialInteractionLog.findMany({
                where: { userId, platform },
                orderBy: { createdAt: 'desc' },
                take: 250,
                select: { platformMediaId: true, status: true, dmSent: true, recipientId: true },
            }),
        ]);
        const pendingTasksCount = 0;

        const byId = new Map<string, PlatformVideoItem>();

        const logsByMedia = new Map<string, { inquiries: number; conversions: number; unread: number }>();
        for (const l of logs) {
            const key = String(l.platformMediaId || '');
            if (!key) continue;
            const entry = logsByMedia.get(key) ?? { inquiries: 0, conversions: 0, unread: 0 };
            entry.inquiries++;
            if (l.status === 'success' && l.dmSent) entry.conversions++;
            else if (l.status === 'pending_follow' || l.status === 'failed') entry.unread++;
            logsByMedia.set(key, entry);
        }

        const ruleFor = (mediaId: string | null, postId: string | null, accId: string | null): string | null => {
            if (mediaId) {
                const m = rules.find((r: any) => r.platformMediaId === mediaId);
                if (m) return m.id;
            }
            if (postId) {
                const p = rules.find((r: any) => r.postId === postId);
                if (p) return p.id;
            }
            if (accId) {
                const a = rules.find((r: any) => r.socialAccountId === accId && !r.postId && !r.platformMediaId);
                if (a) return a.id;
            }
            return null;
        };

        // 1. Seed from DB published posts/variants first
        for (const p of dbPosts) {
            for (const v of p.variants || []) {
                if (v.platform !== platform) continue;
                const mediaId = String(v.externalId || v.id);
                const m = (v.platformMeta as any)?.metrics || {};
                const logStats = logsByMedia.get(mediaId) ?? { inquiries: 0, conversions: 0, unread: 0 };
                byId.set(mediaId, {
                    id: mediaId,
                    platform,
                    socialAccountId: v.socialAccountId ?? p.socialAccountId ?? null,
                    postId: p.id,
                    title: p.title || (p.content ? String(p.content).split(/\r?\n/)[0].slice(0, 90) : 'Untitled'),
                    caption: v.customContent || p.content || '',
                    mediaType: String(p.mediaType || 'VIDEO').toUpperCase(),
                    thumbnailUrl: p.thumbnailUrl ?? null,
                    videoUrl: p.finalVideoUrl || (Array.isArray(p.mediaUrls) ? p.mediaUrls[0] : null) || null,
                    permalink: v.externalUrl ?? null,
                    publishedAt: (v.publishedAt || p.publishedAt || p.createdAt)?.toISOString() ?? null,
                    views: Number(m.views) || Number(m.impressions) || Number(m.reach) || 0,
                    likes: Number(m.likes) || 0,
                    commentsCount: Number(m.comments) || 0,
                    inquiries: logStats.inquiries,
                    conversions: logStats.conversions,
                    unread: logStats.unread,
                    attachedRuleId: ruleFor(mediaId, p.id, v.socialAccountId ?? p.socialAccountId ?? null),
                });
            }
        }

        // Seed follower fallback from stored metadata even if live token refresh is skipped/offline
        let followersCount = accounts.reduce((sum: number, a: any) => {
            const meta = a?.metadata && typeof a.metadata === 'object' ? (a.metadata as Record<string, any>) : {};
            return sum + (Number(meta.followersCount ?? meta.subscriberCount ?? 0) || 0);
        }, 0);
        // 2. Merge live platform media + real follower counts so analytics reflect actual platform insights
        let liveFollowerTotal = 0;
        let gotLiveFollower = false;
        for (const acc of accounts) {
            try {
                const token = await SocialTokenVault.getAccessToken(acc);
                const [live, followers] = await Promise.all([
                    this.fetchAccountMediaItems(acc, token, platform),
                    this.fetchAccountFollowers(acc, token, platform),
                ]);
                liveFollowerTotal += followers;
                gotLiveFollower = true;
                for (const item of live) {
                    const prev = byId.get(item.id);
                    const logStats = logsByMedia.get(item.id) ?? { inquiries: 0, conversions: 0, unread: 0 };
                    const merged: PlatformVideoItem = {
                        id: item.id,
                        platform,
                        socialAccountId: prev?.socialAccountId ?? acc.id,
                        postId: prev?.postId ?? null,
                        title: item.title || prev?.title || 'Untitled',
                        caption: item.caption || prev?.caption || '',
                        mediaType: item.mediaType || prev?.mediaType || 'VIDEO',
                        thumbnailUrl: item.thumbnailUrl || prev?.thumbnailUrl || null,
                        videoUrl: item.videoUrl || prev?.videoUrl || null,
                        permalink: item.permalink || prev?.permalink || null,
                        publishedAt: item.publishedAt || prev?.publishedAt || null,
                        views: Math.max(Number(item.views) || 0, prev?.views || 0),
                        likes: Math.max(Number(item.likes) || 0, prev?.likes || 0),
                        commentsCount: Math.max(Number(item.commentsCount) || 0, prev?.commentsCount || 0),
                        sharesCount: Math.max(Number(item.sharesCount) || 0, prev?.sharesCount || 0),
                        inquiries: prev?.inquiries ?? logStats.inquiries,
                        conversions: prev?.conversions ?? logStats.conversions,
                        unread: prev?.unread ?? logStats.unread,
                        attachedRuleId: prev?.attachedRuleId ?? ruleFor(item.id, prev?.postId ?? null, acc.id),
                    };
                    byId.set(item.id, merged);
                }
            } catch {}
        }

        if (gotLiveFollower) {
            followersCount = liveFollowerTotal;
        }

        const allSortedItems = Array.from(byId.values()).sort((a, b) => {
            const ta = a.publishedAt ? Date.parse(a.publishedAt) : 0;
            const tb = b.publishedAt ? Date.parse(b.publishedAt) : 0;
            return tb - ta;
        });

        // Filter items by selected analytics time range (defaults to current_month: 1st of month -> now)
        const startMs = window.start ? window.start.getTime() : null;
        const endMs = window.end.getTime();
        let items = startMs == null
            ? allSortedItems
            : allSortedItems.filter((it) => {
                if (!it.publishedAt) return true;
                const ts = Date.parse(it.publishedAt);
                return Number.isFinite(ts) ? ts >= startMs && ts <= endMs : true;
            });

        const totalViews = items.reduce((s, it) => s + (it.views || 0), 0);
        const totalLikes = items.reduce((s, it) => s + (it.likes || 0), 0);
        const totalComments = items.reduce((s, it) => s + (it.commentsCount || 0), 0);
        const totalShares = items.reduce((s, it) => s + (it.sharesCount || 0), 0);
        const engagementBase = totalViews > 0 ? totalViews : 0;
        const engagementRate = engagementBase > 0
            ? Math.round((((totalLikes + totalComments + totalShares) / engagementBase) * 100) * 10) / 10
            : 0;

        // Honest 30-day growth comparison using real published post timestamps (null when no prior period data).
        const nowMs = now.getTime();
        const d30 = 30 * 86_400_000;
        let cur30Views = 0;
        let prev30Views = 0;
        for (const it of allSortedItems) {
            const ts = it.publishedAt ? Date.parse(it.publishedAt) : NaN;
            if (!Number.isFinite(ts)) continue;
            if (nowMs - ts <= d30) cur30Views += it.views || 0;
            else if (nowMs - ts <= d30 * 2) prev30Views += it.views || 0;
        }
        const growthRatePct = prev30Views > 0
            ? Math.round((((cur30Views - prev30Views) / prev30Views) * 100) * 10) / 10
            : null;

        const totalVideosUploaded = items.length;
        const latestVideo = items[0] ?? allSortedItems[0] ?? null;

        const q = String(params.query || '').trim().toLowerCase();
        if (q) {
            items = items.filter(
                (it) => it.title.toLowerCase().includes(q) || it.caption.toLowerCase().includes(q) || it.mediaType.toLowerCase().includes(q),
            );
        }

        return {
            platform,
            range: window.range,
            rangeStart: window.start ? window.start.toISOString() : null,
            rangeEnd: window.end.toISOString(),
            connected: accounts.length > 0,
            accounts: accounts.map((a: any) => ({
                id: a.id,
                accountName: a.accountName,
                username: a.username,
                platform: a.platform,
            })),
            totalPosts,
            publishedCount,
            scheduledCount,
            pendingTasksCount,
            totalViews,
            totalLikes,
            totalComments,
            totalShares,
            followersCount,
            engagementRate,
            growthRatePct,
            totalVideosUploaded,
            latestVideo,
            items,
        };
    }

    /**
     * Fast 4-platform summary cards for the Home Screen (Facebook, Instagram, LinkedIn, YouTube).
     * Cached in Redis (180s) with single-flight coalescing so 1,000 concurrent app opens do not fan out into Graph/YouTube API storms.
     */
    static async getHomePlatformSummaries(params: { userId: string; projectId: string; range?: string }): Promise<PlatformHomeSummary[]> {
        const userId = requireUserId(params.userId);
        const range = this.normalizeAnalyticsRange(params.range);
        const cacheKey = `home:plat_summaries:v1:${userId}:${params.projectId}:${range}`;

        return getOrSetCacheJson(
            cacheKey,
            180,
            async () => {
                await this.resolveProject(userId, params.projectId);
                const platforms: CraftPlatform[] = ['instagram', 'youtube', 'linkedin', 'facebook'];
                const results = await Promise.all(
                    platforms.map(async (plat): Promise<PlatformHomeSummary> => {
                        const audienceTerm: 'subscribers' | 'followers' = plat === 'youtube' ? 'subscribers' : 'followers';
                        const contentTerm: 'videos' | 'posts' = plat === 'youtube' ? 'videos' : 'posts';
                        try {
                            const data = await this.listPlatformVideos(plat, {
                                userId,
                                projectId: params.projectId,
                                range,
                            });
                            const rangeStartMs = data.rangeStart ? Date.parse(data.rangeStart) : null;
                            const rangeEndMs = Date.parse(data.rangeEnd) || Date.now();
                            return {
                                platform: plat,
                                connected: data.connected,
                                audienceTerm,
                                contentTerm,
                                totalViews: data.totalViews,
                                totalLikes: data.totalLikes,
                                totalComments: data.totalComments,
                                totalShares: data.totalShares,
                                totalVideosUploaded: data.totalVideosUploaded,
                                followersCount: data.followersCount,
                                engagementRate: data.engagementRate,
                                growthRatePct: data.growthRatePct,
                                viewsSeries: buildViewsSeries(data.items || [], rangeStartMs, rangeEndMs),
                                latestVideo: data.latestVideo,
                            };
                        } catch {
                            return {
                                platform: plat,
                                connected: false,
                                audienceTerm,
                                contentTerm,
                                totalViews: 0,
                                totalLikes: 0,
                                totalComments: 0,
                                totalShares: 0,
                                totalVideosUploaded: 0,
                                followersCount: 0,
                                engagementRate: 0,
                                growthRatePct: null,
                                viewsSeries: [0, 0, 0, 0, 0, 0, 0],
                                latestVideo: null,
                            };
                        }
                    }),
                );
                return results;
            },
            { l1CapSec: 15 },
        );
    }

    /**
     * Scoped comments & automation logs for one video/post, with triage bucket and direct commenter profile URL.
     */
    static async getVideoComments(
        rawPlatform: unknown,
        mediaId: string,
        params: { userId: string; projectId: string; socialAccountId?: string; postId?: string },
    ) {
        const userId = requireUserId(params.userId);
        const platform = toCraftPlatform(rawPlatform);
        if (!platform) throw new SocialDomainError('INVALID_INPUT', 400, 'Unknown platform');
        const db = await this.resolveProject(userId, params.projectId);

        const account = await db.socialAccount.findFirst({
            where: {
                userId,
                projectId: params.projectId,
                platform,
                isActive: true,
                ...(params.socialAccountId ? { id: params.socialAccountId } : {}),
            },
            select: { ...VAULT_ACCOUNT_SELECT },
        });

        const logs = await db.socialInteractionLog.findMany({
            where: { userId, platform, platformMediaId: mediaId },
            orderBy: { createdAt: 'desc' },
            take: 150,
        });
        const logByComment = new Map<string, any>();
        for (const l of logs) {
            if (l.platformCommentId && !logByComment.has(l.platformCommentId)) {
                logByComment.set(String(l.platformCommentId), l);
            }
        }

        const rules = await db.socialEngagementRule.findMany({
            where: {
                userId,
                projectId: params.projectId,
                OR: [
                    { platformMediaId: mediaId },
                    ...(params.postId ? [{ postId: params.postId }] : []),
                ],
            },
            orderBy: { updatedAt: 'desc' },
            take: 5,
            select: { id: true, name: true, status: true, postId: true, platformMediaId: true },
        });

        const comments: VideoCommentItem[] = [];
        let commentsError: string | null = null;
        if (account) {
            try {
                const token = await SocialTokenVault.getAccessToken(account);
                if (platform === 'instagram') {
                    // Instagram Login API rejects `profile_picture_url` inside `from{...}` with HTTP 400 code 100.
                    const url = metaGraphUrl(
                        `${encodeURIComponent(mediaId)}/comments?fields=id,text,timestamp,username,from{id,username},like_count,replies{id,text,timestamp,username,from}&limit=50`,
                        token,
                        'instagram',
                    );
                    const res = await providerFetch('instagram', url, { headers: { Authorization: `Bearer ${token}` }, timeoutMs: 12_000 });
                    const body = await safeJson(res);
                    if (!res.ok || body?.error) {
                        commentsError = String(body?.error?.message || `Instagram comments HTTP ${res.status}`);
                        console.warn(`[PlatformVideos] IG comments error for ${mediaId}:`, commentsError);
                    }
                    for (const c of Array.isArray(body?.data) ? body.data : []) {
                        const cid = String(c.id || '');
                        if (!cid) continue;
                        const handle = String(c.from?.username || c.username || 'user');
                        const text = String(c.text || '');
                        const triaged = triageComment({ id: cid, author: handle, text });
                        const log = logByComment.get(cid);
                        const replies = (Array.isArray(c.replies?.data) ? c.replies.data : []).map((r: any) => ({
                            id: String(r.id || ''),
                            authorName: String(r.from?.username || r.username || 'Creator'),
                            text: String(r.text || ''),
                            createdAt: r.timestamp ?? null,
                        }));
                        comments.push({
                            id: cid,
                            authorName: handle,
                            authorHandle: handle,
                            authorAvatar: `https://unavatar.io/instagram/${handle}?fallback=https://api.dicebear.com/7.x/initials/png?seed=${encodeURIComponent(handle)}`,
                            profileUrl: buildCommenterProfileUrl('instagram', handle),
                            text,
                            likeCount: Number(c.like_count) || 0,
                            createdAt: c.timestamp ?? null,
                            bucket: triaged.bucket,
                            nextStep: triaged.nextStep,
                            autoReplied: Boolean(log?.publicReplySent) || replies.some((r: any) => r.authorName === account.username),
                            autoReplyText: log?.publicReplySent ?? null,
                            dmSent: Boolean(log?.dmSent),
                            replies,
                        });
                    }
                } else if (platform === 'facebook') {
                    const url = metaGraphUrl(
                        `${encodeURIComponent(mediaId)}/comments?fields=id,message,created_time,from,like_count,comments{id,message,created_time,from}&limit=50`,
                        token,
                        'facebook',
                    );
                    const body = await safeJson(await providerFetch('facebook', url, { headers: { Authorization: `Bearer ${token}` }, timeoutMs: 12_000 }));
                    for (const c of Array.isArray(body?.data) ? body.data : []) {
                        const cid = String(c.id || '');
                        if (!cid) continue;
                        const fromName = String(c.from?.name || 'Facebook User');
                        const fromId = String(c.from?.id || '');
                        const text = String(c.message || '');
                        const triaged = triageComment({ id: cid, author: fromName, text });
                        const log = logByComment.get(cid);
                        const replies = (Array.isArray(c.comments?.data) ? c.comments.data : []).map((r: any) => ({
                            id: String(r.id || ''),
                            authorName: String(r.from?.name || 'Page'),
                            text: String(r.message || ''),
                            createdAt: r.created_time ?? null,
                        }));
                        comments.push({
                            id: cid,
                            authorName: fromName,
                            authorHandle: fromId || fromName,
                            authorAvatar: fromId ? `https://graph.facebook.com/${fromId}/picture?type=square` : null,
                            profileUrl: buildCommenterProfileUrl('facebook', fromId || fromName),
                            text,
                            likeCount: Number(c.like_count) || 0,
                            createdAt: c.created_time ?? null,
                            bucket: triaged.bucket,
                            nextStep: triaged.nextStep,
                            autoReplied: Boolean(log?.publicReplySent),
                            autoReplyText: log?.publicReplySent ?? null,
                            dmSent: Boolean(log?.dmSent),
                            replies,
                        });
                    }
                } else if (platform === 'youtube') {
                    const yt = new YouTubeLiveProvider();
                    const ytComments = await yt.listComments(mediaId, token, 50);
                    for (const c of ytComments) {
                        const triaged = triageComment({ id: c.id, author: c.authorDisplayName, text: c.textDisplay });
                        const log = logByComment.get(c.id);
                        comments.push({
                            id: c.id,
                            authorName: c.authorDisplayName,
                            authorHandle: c.authorDisplayName,
                            authorAvatar: c.authorProfileImageUrl ?? null,
                            profileUrl: buildCommenterProfileUrl('youtube', c.authorDisplayName),
                            text: c.textDisplay,
                            likeCount: c.likeCount || 0,
                            createdAt: c.publishedAt ?? null,
                            bucket: triaged.bucket,
                            nextStep: triaged.nextStep,
                            autoReplied: Boolean(log?.publicReplySent),
                            autoReplyText: log?.publicReplySent ?? null,
                            dmSent: Boolean(log?.dmSent),
                            replies: [],
                        });
                    }
                } else if (platform === 'linkedin') {
                    const liComments = await LinkedInAdapter.fetchComments(mediaId, token, 50);
                    for (const c of liComments) {
                        const cid = String(c.id || c.urn || '');
                        if (!cid) continue;
                        const text = String(c.message?.text || '');
                        const handle = String(c.actor || 'member').replace(/^urn:li:(person|organization):/, '');
                        const triaged = triageComment({ id: cid, author: handle, text });
                        const log = logByComment.get(cid);
                        comments.push({
                            id: cid,
                            authorName: handle,
                            authorHandle: handle,
                            authorAvatar: null,
                            profileUrl: buildCommenterProfileUrl('linkedin', handle),
                            text,
                            likeCount: 0,
                            createdAt: c.created?.time ? new Date(c.created.time).toISOString() : null,
                            bucket: triaged.bucket,
                            nextStep: triaged.nextStep,
                            autoReplied: Boolean(log?.publicReplySent),
                            autoReplyText: log?.publicReplySent ?? null,
                            dmSent: Boolean(log?.dmSent),
                            replies: [],
                        });
                    }
                }
            } catch (err: any) {
                commentsError = String(err?.message || err);
                console.warn(`[PlatformVideos] Comments fetch notice for ${platform}/${mediaId}:`, err?.message);
            }
        }

        const bucketCounts: Record<string, number> = { LEAD: 0, QUESTION: 0, KEYWORD: 0, SUPPORT: 0, GENERAL: 0 };
        for (const cm of comments) {
            bucketCounts[cm.bucket] = (bucketCounts[cm.bucket] || 0) + 1;
        }
        const activeRule = rules.find((r: any) => r.status === 'active') ?? rules[0] ?? null;
        const inquiriesCount = logs.length || (bucketCounts.LEAD + bucketCounts.QUESTION + bucketCounts.KEYWORD + bucketCounts.SUPPORT);
        const conversionsCount = logs.filter((l: any) => l.status === 'success' && l.dmSent).length;
        const unreadCount = comments.filter((c) => !c.autoReplied && c.replies.length === 0).length;

        return {
            mediaId,
            platform,
            socialAccountId: account?.id ?? null,
            attachedRuleId: activeRule?.status === 'active' ? activeRule.id : null,
            availableRuleId: activeRule?.id ?? null,
            inquiriesCount,
            conversionsCount,
            unreadCount,
            bucketCounts,
            comments,
            ...(commentsError ? { commentsError } : {}),
        };
    }

    static async likeVideoComment(
        rawPlatform: unknown,
        commentId: string,
        params: { userId: string; projectId: string; socialAccountId?: string },
    ) {
        const userId = requireUserId(params.userId);
        const platform = toCraftPlatform(rawPlatform);
        if (!platform) throw new SocialDomainError('INVALID_INPUT', 400, 'Unknown platform');
        const db = await this.resolveProject(userId, params.projectId);

        const account = await db.socialAccount.findFirst({
            where: {
                userId,
                projectId: params.projectId,
                platform,
                isActive: true,
                ...(params.socialAccountId ? { id: params.socialAccountId } : {}),
            },
            select: { ...VAULT_ACCOUNT_SELECT },
        });
        if (!account) throw new SocialDomainError('ACCOUNT_NOT_CONNECTED', 400, `Connect your ${platform} account first.`);
        const token = await SocialTokenVault.getAccessToken(account);

        if (platform === 'instagram') {
            return InstagramPublisher.likeComment(commentId, token, account.platformAccountId);
        }
        if (platform === 'facebook') {
            const res = await providerFetch('facebook', metaGraphUrl(`${encodeURIComponent(commentId)}/likes`, token, 'facebook'), {
                method: 'POST',
                headers: { Authorization: `Bearer ${token}` },
            });
            return { success: res.ok };
        }
        if (platform === 'linkedin') {
            await LinkedInAdapter.likeComment(commentId, account.platformAccountId, token);
            return { success: true };
        }
        throw new SocialDomainError('UNSUPPORTED_OPERATION', 422, 'YouTube API does not support liking individual comments.');
    }

    static async replyToVideoComment(
        rawPlatform: unknown,
        commentId: string,
        params: { userId: string; projectId: string; socialAccountId?: string; text: string },
    ) {
        const userId = requireUserId(params.userId);
        const platform = toCraftPlatform(rawPlatform);
        if (!platform) throw new SocialDomainError('INVALID_INPUT', 400, 'Unknown platform');
        const text = String(params.text || '').trim();
        if (!text) throw new SocialDomainError('VALIDATION_FAILED', 400, 'Reply text is required.');
        const db = await this.resolveProject(userId, params.projectId);

        const account = await db.socialAccount.findFirst({
            where: {
                userId,
                projectId: params.projectId,
                platform,
                isActive: true,
                ...(params.socialAccountId ? { id: params.socialAccountId } : {}),
            },
            select: { ...VAULT_ACCOUNT_SELECT },
        });
        if (!account) throw new SocialDomainError('ACCOUNT_NOT_CONNECTED', 400, `Connect your ${platform} account first.`);
        const token = await SocialTokenVault.getAccessToken(account);

        if (platform === 'instagram') {
            return InstagramPublisher.replyToComment(commentId, text, token);
        }
        if (platform === 'facebook') {
            const res = await providerFetch('facebook', metaGraphUrl(`${encodeURIComponent(commentId)}/comments`, token, 'facebook'), {
                method: 'POST',
                headers: { Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' },
                body: JSON.stringify({ message: text }),
            });
            const data = await safeJson(res);
            if (!res.ok) throw new SocialDomainError('PROVIDER_ERROR', 502, data?.error?.message || 'Facebook reply failed');
            return { id: String(data?.id || commentId) };
        }
        if (platform === 'youtube') {
            const yt = new YouTubeLiveProvider();
            return yt.replyComment(commentId, text, token);
        }
        if (platform === 'linkedin') {
            return LinkedInAdapter.replyToComment(commentId, account.platformAccountId, text, token);
        }
        throw new SocialDomainError('UNSUPPORTED_OPERATION', 422, `Unsupported platform ${platform}`);
    }
}

import crypto from 'crypto';
import { prisma } from '@workspace/db';

export const PLAY_STORE_PACKAGE_ID = 'com.workspace180.social_studio_mobile';
export const PLAY_STORE_BASE_URL = `https://play.google.com/store/apps/details?id=${PLAY_STORE_PACKAGE_ID}`;

export const SHARE_TARGET_TYPES = [
    'video_render',
    'shared_content',
    'trend_report',
    'post_preview',
    'creator_invite',
] as const;

export type ShareTargetType = (typeof SHARE_TARGET_TYPES)[number];

let shareDbOverride: any = null;
export function setShareLinkDb(db: any) {
    shareDbOverride = db;
}
function getShareDb(): any {
    return shareDbOverride ?? (prisma as any);
}

const CODE_ALPHABET = '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz';
function generateShortCode(len = 8): string {
    const bytes = crypto.randomBytes(len);
    let out = '';
    for (let i = 0; i < len; i++) {
        out += CODE_ALPHABET[bytes[i] % CODE_ALPHABET.length];
    }
    return out;
}

export function getPublicShareOrigin(): string {
    const raw = (process.env.SHARE_PUBLIC_BASE_URL || 'https://180workspace.com').trim();
    return raw.replace(/\/+$/, '');
}

const CRAWLER_UA_RE =
    /(WhatsApp|facebookexternalhit|Facebot|TelegramBot|Twitterbot|Slackbot|Discordbot|LinkedInBot|vkShare|Pinterest|Googlebot|bingbot|Applebot)/i;

export function isPreviewCrawlerUserAgent(ua?: string | string[] | null): boolean {
    const raw = Array.isArray(ua) ? ua.join(' ') : String(ua || '');
    return CRAWLER_UA_RE.test(raw);
}

function sanitizeShareVideoTitle(rawTitle: string | null | undefined, firstName: string): string {
    const trimmed = String(rawTitle || '').trim();
    if (!trimmed) return `AI Video by ${firstName}`;
    const lower = trimmed.toLowerCase();
    const isInternalDirective =
        lower.startsWith('enhance my attached') ||
        lower.startsWith('create a 2d animated') ||
        lower.startsWith('create a 2d animation') ||
        lower.startsWith('create an ai video') ||
        lower.startsWith('make a 2d animated') ||
        lower.startsWith('render this 2d') ||
        lower.includes('dynamic hook framing, animated visual callout cards');
    if (isInternalDirective) {
        return `AI Video by ${firstName}`;
    }
    return trimmed.slice(0, 120);
}

export function buildSmartShareUrl(code: string): string {
    return `${getPublicShareOrigin()}/s/${encodeURIComponent(code)}`;
}

export function buildAppDeepLinkUri(code: string): string {
    return `workspace180://s/${encodeURIComponent(code)}`;
}

export function buildPlayStoreInstallUrl(code: string): string {
    const ref = `trimqa_share=${code}`;
    return `${PLAY_STORE_BASE_URL}&referrer=${encodeURIComponent(ref)}`;
}

function creatorFirstName(fullName?: string | null): string {
    const raw = String(fullName || '').trim();
    if (!raw) return 'A creator';
    const first = raw.split(/\s+/)[0]?.slice(0, 32) || '';
    return first || 'A creator';
}

function escapeHtml(value: unknown): string {
    return String(value ?? '')
        .replace(/&/g, '&amp;')
        .replace(/</g, '&lt;')
        .replace(/>/g, '&gt;')
        .replace(/"/g, '&quot;')
        .replace(/'/g, '&#39;');
}

export class ShareLinkError extends Error {
    constructor(
        public readonly code: string,
        public readonly statusCode: number,
        message: string,
    ) {
        super(message);
    }
}

export interface CreateShareLinkInput {
    userId: string;
    targetType: ShareTargetType;
    targetId: string;
    projectId?: string | null;
}

export interface PublicSharePayload {
    code: string;
    targetType: ShareTargetType;
    targetId: string;
    projectId: string | null;
    title: string;
    subtitle: string | null;
    previewImageUrl: string | null;
    mediaUrl: string | null;
    creatorName: string;
    canRemix: boolean;
    viewCount: number;
    shareUrl: string;
    appUri: string;
    playStoreUrl: string;
    installRedirectUrl: string;
    metadata: Record<string, unknown>;
    createdAt: string;
}

export class ShareLinkService {
    static async createOrGetShareLink(input: CreateShareLinkInput) {
        const db = getShareDb();
        const userId = String(input.userId || '').trim();
        if (!userId) throw new ShareLinkError('UNAUTHORIZED', 401, 'Authentication required.');
        if (!SHARE_TARGET_TYPES.includes(input.targetType)) {
            throw new ShareLinkError('INVALID_TARGET_TYPE', 400, `Unsupported share targetType: ${input.targetType}`);
        }
        const targetId = String(input.targetId || '').trim();
        if (!targetId) throw new ShareLinkError('INVALID_TARGET_ID', 400, 'targetId is required.');

        const user = db.user?.findUnique
            ? await db.user.findUnique({ where: { id: userId }, select: { id: true, name: true } }).catch(() => null)
            : null;
        const firstName = creatorFirstName(user?.name);

        let projectId: string | null = input.projectId ? String(input.projectId).trim() : null;
        let title = 'Made with Trimqa';
        let subtitle: string | null = null;
        let previewImageUrl: string | null = null;
        let mediaUrl: string | null = null;
        let canRemix = true;
        let extraMeta: Record<string, unknown> = { creatorName: firstName };

        if (input.targetType === 'video_render') {
            const job = await db.videoRenderJob.findFirst({ where: { id: targetId, userId } });
            if (!job) throw new ShareLinkError('NOT_FOUND', 404, 'Video not found.');
            if (String(job.status || '').toUpperCase() !== 'COMPLETED' || !job.outputVideoUrl) {
                throw new ShareLinkError('NOT_READY', 400, 'Only completed videos can be shared.');
            }
            projectId = job.projectId || projectId;
            const inst = job.instructions && typeof job.instructions === 'object' ? (job.instructions as Record<string, any>) : {};
            const socialTitle = typeof inst.socialTitle === 'string' && inst.socialTitle.trim() ? inst.socialTitle.trim() : '';
            title = sanitizeShareVideoTitle(socialTitle || String(job.prompt || '').trim(), firstName);
            const rawCaption = typeof inst.socialCaption === 'string' ? inst.socialCaption.trim() : '';
            subtitle = (rawCaption || `${firstName} shared a Trimqa AI video.`).slice(0, 260);
            previewImageUrl = job.outputThumbnailUrl || null;
            mediaUrl = job.outputVideoUrl || null;
            extraMeta = {
                creatorName: firstName,
                canRemix: true,
                prompt: String(job.prompt || '').slice(0, 600),
                durationMs: job.durationMs ?? null,
                aspectRatio: inst.aspectRatio || '9:16',
                voiceMode: inst.voiceMode || 'ai_voice',
            };
        } else if (input.targetType === 'shared_content') {
            const item = await db.sharedContentItem.findFirst({ where: { id: targetId, userId } });
            if (!item) throw new ShareLinkError('NOT_FOUND', 404, 'Shared content item not found.');
            projectId = item.projectId || projectId;
            title = (item.title?.trim() || `${item.sourcePlatform} Content Breakdown`).slice(0, 120);
            const analysis = item.analysisJson && typeof item.analysisJson === 'object' ? (item.analysisJson as Record<string, any>) : {};
            subtitle = (typeof analysis.summary === 'string' && analysis.summary.trim()
                ? analysis.summary.trim()
                : item.rawSharedText?.trim() || `Analyzed & repurposed in Trimqa`).slice(0, 260);
            previewImageUrl = item.thumbnailUrl || null;
            extraMeta = {
                creatorName: firstName,
                canRemix: true,
                sourcePlatform: item.sourcePlatform,
                sourceFormat: item.sourceFormat,
                hookScore: analysis.hookScore ?? null,
                whyItWorks: Array.isArray(analysis.whyItWorks) ? analysis.whyItWorks.slice(0, 4) : [],
            };
        } else if (input.targetType === 'trend_report') {
            const report = await db.trendReport.findFirst({ where: { id: targetId, userId } });
            if (!report) throw new ShareLinkError('NOT_FOUND', 404, 'Trend report not found.');
            projectId = report.projectId || projectId;
            title = `${report.topic} — Trend Brief`.slice(0, 120);
            const rJson = report.report && typeof report.report === 'object' ? (report.report as Record<string, any>) : {};
            subtitle = (typeof rJson.summary === 'string' && rJson.summary.trim()
                ? rJson.summary.trim()
                : `AI Trend Lab brief generated for ${report.topic}.`).slice(0, 260);
            extraMeta = {
                creatorName: firstName,
                canRemix: true,
                topic: report.topic,
                angles: Array.isArray(rJson.angles) ? rJson.angles.slice(0, 4) : [],
            };
        } else if (input.targetType === 'post_preview') {
            const post = await db.socialPost.findFirst({ where: { id: targetId, userId } });
            if (!post) throw new ShareLinkError('NOT_FOUND', 404, 'Post not found.');
            projectId = post.projectId || projectId;
            title = (post.title?.trim() || String(post.content || '').split('\n')[0] || 'Content Draft Preview').slice(0, 120);
            subtitle = String(post.content || '').trim().slice(0, 260) || 'Preview this post inside Trimqa.';
            previewImageUrl = post.thumbnailUrl || (Array.isArray(post.mediaUrls) && post.mediaUrls[0]) || null;
            mediaUrl = post.finalVideoUrl || null;
            extraMeta = {
                creatorName: firstName,
                canRemix: true,
                mediaType: post.mediaType || 'video',
                content: String(post.content || '').slice(0, 1200),
            };
        } else if (input.targetType === 'creator_invite') {
            canRemix = false;
            title = `${firstName} invited you to Trimqa`;
            subtitle = 'Create 2D animated videos, AI content calendars, captions & auto-DMs from one Android studio. Start a 1-day trial for ₹1.';
            extraMeta = {
                creatorName: firstName,
                canRemix: false,
                referralCode: userId,
                trialDays: 1,
                inviteBadge: '1-Day Free Trial (₹1 AutoPay)',
            };
        }

        const existing = await db.sharedLink.findFirst({
            where: { userId, targetType: input.targetType, targetId, revokedAt: null },
        });
        const now = new Date();
        const isExpired = existing?.expiresAt && new Date(existing.expiresAt).getTime() <= now.getTime();

        const record =
            existing && !isExpired
                ? await db.sharedLink.update({
                      where: { id: existing.id },
                      data: { title, subtitle, previewImageUrl, mediaUrl, projectId, metadata: extraMeta },
                  })
                : await db.sharedLink.create({
                      data: {
                          code: generateShortCode(8),
                          userId,
                          projectId,
                          targetType: input.targetType,
                          targetId,
                          title,
                          subtitle,
                          previewImageUrl,
                          mediaUrl,
                          metadata: extraMeta,
                      },
                  });

        const payload = this.formatPublicPayload(record);
        return {
            ...payload,
            shortUrl: payload.shareUrl,
            shareText:
                input.targetType === 'creator_invite'
                    ? `${title}\n${payload.shareUrl}`
                    : `${title} — Watch & remix in Trimqa:\n${payload.shareUrl}`,
        };
    }

    static async getPublicSharePayload(rawCode: string, opts?: { countView?: boolean }): Promise<PublicSharePayload> {
        const db = getShareDb();
        const code = String(rawCode || '').trim();
        if (!code || !/^[A-Za-z0-9_-]{4,32}$/.test(code)) {
            throw new ShareLinkError('NOT_FOUND', 404, 'Shared link not found.');
        }
        const record = await db.sharedLink.findFirst({ where: { code } });
        if (!record) throw new ShareLinkError('NOT_FOUND', 404, 'Shared link not found.');
        if (record.revokedAt) throw new ShareLinkError('REVOKED', 410, 'This shared link was revoked by the creator.');
        if (record.expiresAt && new Date(record.expiresAt).getTime() <= Date.now()) {
            throw new ShareLinkError('EXPIRED', 410, 'This shared link has expired.');
        }

        if (opts?.countView !== false) {
            await db.sharedLink
                .update({ where: { id: record.id }, data: { viewCount: { increment: 1 } } })
                .catch(() => {});
            record.viewCount = Number(record.viewCount || 0) + 1;
        }
        return this.formatPublicPayload(record);
    }

    static async recordInstallClickAndBuildUrl(rawCode: string): Promise<string> {
        const db = getShareDb();
        const code = String(rawCode || '').trim();
        if (!code || !/^[A-Za-z0-9_-]{4,32}$/.test(code)) {
            return PLAY_STORE_BASE_URL;
        }
        const record = await db.sharedLink.findFirst({ where: { code, revokedAt: null } }).catch(() => null);
        if (!record) return PLAY_STORE_BASE_URL;
        await db.sharedLink
            .update({ where: { id: record.id }, data: { installClicks: { increment: 1 } } })
            .catch(() => {});
        return buildPlayStoreInstallUrl(record.code);
    }

    static async revokeShareLink(userId: string, rawCode: string) {
        const db = getShareDb();
        const code = String(rawCode || '').trim();
        const record = await db.sharedLink.findFirst({ where: { code, userId } });
        if (!record) throw new ShareLinkError('NOT_FOUND', 404, 'Shared link not found.');
        await db.sharedLink.update({
            where: { id: record.id },
            data: { revokedAt: new Date() },
        });
        return { success: true, revokedCode: code };
    }

    private static formatPublicPayload(record: any): PublicSharePayload {
        const meta = record.metadata && typeof record.metadata === 'object' ? (record.metadata as Record<string, unknown>) : {};
        const code = String(record.code);
        return {
            code,
            targetType: record.targetType as ShareTargetType,
            targetId: String(record.targetId),
            projectId: record.projectId ? String(record.projectId) : null,
            title: String(record.title || 'Made with Trimqa'),
            subtitle: record.subtitle ? String(record.subtitle) : null,
            previewImageUrl: record.previewImageUrl ? String(record.previewImageUrl) : null,
            mediaUrl: record.mediaUrl ? String(record.mediaUrl) : null,
            creatorName: typeof meta.creatorName === 'string' ? meta.creatorName : 'A creator',
            canRemix: meta.canRemix !== false,
            viewCount: Number(record.viewCount || 0),
            shareUrl: buildSmartShareUrl(code),
            appUri: buildAppDeepLinkUri(code),
            playStoreUrl: buildPlayStoreInstallUrl(code),
            installRedirectUrl: `${getPublicShareOrigin()}/s/${encodeURIComponent(code)}/install`,
            metadata: meta,
            createdAt: record.createdAt ? new Date(record.createdAt).toISOString() : new Date().toISOString(),
        };
    }

    static buildAssetLinksJson(): Array<Record<string, unknown>> {
        const raw = String(process.env.ANDROID_APP_SHA256_FINGERPRINTS || '').trim();
        const fingerprints = raw
            ? raw
                  .split(',')
                  .map((s) => s.trim())
                  .filter(Boolean)
            : [];
        return [
            {
                relation: ['delegate_permission/common.handle_all_urls'],
                target: {
                    namespace: 'android_app',
                    package_name: PLAY_STORE_PACKAGE_ID,
                    sha256_cert_fingerprints: fingerprints,
                },
            },
        ];
    }

    static renderSmartLandingHtml(payload: PublicSharePayload | null, errorMessage?: string): string {
        if (!payload) {
            const safeMsg = escapeHtml(errorMessage || 'Opening Trimqa on Google Play.');
            const safeStore = escapeHtml(PLAY_STORE_BASE_URL);
            return `<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="utf-8" />
  <meta http-equiv="refresh" content="0;url=${safeStore}" />
  <title>Trimqa — AI Video & Social Studio</title>
  <meta name="description" content="${safeMsg}" />
</head>
<body>
  <script>window.location.replace(${JSON.stringify(PLAY_STORE_BASE_URL)});</script>
</body>
</html>`;
        }

        const safeTitle = escapeHtml(payload.title);
        const safeSub = escapeHtml(payload.subtitle || 'Watch & remix on Trimqa for Android.');
        const safeShareUrl = escapeHtml(payload.shareUrl);
        const safeAppUri = escapeHtml(payload.appUri);
        const safeInstallUrl = escapeHtml(payload.playStoreUrl || payload.installRedirectUrl);
        const safeImage = escapeHtml(payload.previewImageUrl || 'https://180workspace.com/og-image.png');
        const safeMedia = payload.mediaUrl ? escapeHtml(payload.mediaUrl) : '';

        // Minimal OpenGraph metadata for messaging link previews + instant Play Store redirect
        // (zero web player / browser landing screens when app is not installed).
        return `<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width,initial-scale=1" />
  <title>${safeTitle} — Trimqa</title>
  <meta name="description" content="${safeSub}" />
  <meta property="og:type" content="${safeMedia ? 'video.other' : 'website'}" />
  <meta property="og:title" content="${safeTitle}" />
  <meta property="og:description" content="${safeSub}" />
  <meta property="og:url" content="${safeShareUrl}" />
  <meta property="og:image" content="${safeImage}" />
  ${safeMedia ? `<meta property="og:video" content="${safeMedia}" /><meta property="og:video:type" content="video/mp4" />` : ''}
  <meta property="al:android:url" content="${safeAppUri}" />
  <meta property="al:android:package" content="${PLAY_STORE_PACKAGE_ID}" />
  <meta property="al:android:app_name" content="Trimqa" />
  <meta name="twitter:card" content="${safeImage ? 'summary_large_image' : 'summary'}" />
  <meta name="twitter:title" content="${safeTitle}" />
  <meta name="twitter:description" content="${safeSub}" />
  <meta name="twitter:image" content="${safeImage}" />
  <meta http-equiv="refresh" content="0;url=${safeInstallUrl}" />
</head>
<body>
  <script>window.location.replace(${JSON.stringify(payload.playStoreUrl || payload.installRedirectUrl)});</script>
</body>
</html>`;
    }
}

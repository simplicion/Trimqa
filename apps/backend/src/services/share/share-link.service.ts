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
    const raw =
        process.env.SHARE_PUBLIC_BASE_URL ||
        process.env.API_BASE_URL ||
        'https://api.180workspace.com';
    return raw.replace(/\/+$/, '');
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
            title = (socialTitle || String(job.prompt || '').trim() || 'AI 2D Video by ' + firstName).slice(0, 120);
            const rawCaption = typeof inst.socialCaption === 'string' ? inst.socialCaption.trim() : '';
            subtitle = (rawCaption || `${firstName} created this video in Trimqa AI 2D Studio.`).slice(0, 260);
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
            subtitle = 'Create 2D animated videos, AI content calendars, captions & auto-DMs from one Android studio. Try free for 3 days.';
            extraMeta = {
                creatorName: firstName,
                canRemix: false,
                referralCode: userId,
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
            const safeMsg = escapeHtml(errorMessage || 'This link is unavailable or has been revoked.');
            return `<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width,initial-scale=1" />
  <title>Trimqa — AI Video & Social Studio</title>
  <style>
    body{margin:0;font-family:system-ui,-apple-system,Segoe UI,Roboto,sans-serif;background:#09090b;color:#fafafa;display:flex;align-items:center;justify-content:center;min-height:100vh;padding:20px}
    .card{max-width:420px;width:100%;background:#141418;border:1px solid #27272a;border-radius:18px;padding:24px;text-align:center}
    h1{font-size:19px;margin:0 0 8px}p{font-size:14px;color:#a1a1aa;margin:0 0 18px;line-height:1.5}
    a.btn{display:inline-block;background:#6366f1;color:#fff;text-decoration:none;font-weight:700;font-size:14px;padding:12px 20px;border-radius:12px}
  </style>
</head>
<body>
  <div class="card">
    <h1>Link Unavailable</h1>
    <p>${safeMsg}</p>
    <a class="btn" href="${escapeHtml(PLAY_STORE_BASE_URL)}">Get Trimqa on Google Play</a>
  </div>
</body>
</html>`;
        }

        const safeTitle = escapeHtml(payload.title);
        const safeSub = escapeHtml(payload.subtitle || 'Watch & remix on Trimqa for Android.');
        const safeShareUrl = escapeHtml(payload.shareUrl);
        const safeAppUri = escapeHtml(payload.appUri);
        const safeInstallUrl = escapeHtml(payload.installRedirectUrl);
        const safeImage = escapeHtml(payload.previewImageUrl || 'https://trimqa.com/og-image.png');
        const safeMedia = payload.mediaUrl ? escapeHtml(payload.mediaUrl) : '';
        const safeCreator = escapeHtml(payload.creatorName);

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
  <meta name="twitter:card" content="${safeMedia ? 'player' : 'summary_large_image'}" />
  <meta name="twitter:title" content="${safeTitle}" />
  <meta name="twitter:description" content="${safeSub}" />
  <meta name="twitter:image" content="${safeImage}" />
  <style>
    *{box-sizing:border-box}
    body{margin:0;font-family:system-ui,-apple-system,Segoe UI,Roboto,sans-serif;background:#09090b;color:#fafafa;display:flex;align-items:center;justify-content:center;min-height:100vh;padding:18px}
    .card{max-width:440px;width:100%;background:#141418;border:1px solid #27272a;border-radius:20px;overflow:hidden;box-shadow:0 24px 64px rgba(0,0,0,.55)}
    .media{background:#000;width:100%;aspect-ratio:9/14;max-height:58vh;display:flex;align-items:center;justify-content:center}
    video,img.thumb{width:100%;height:100%;object-fit:contain;display:block}
    .body{padding:18px}
    .pill{display:inline-block;background:rgba(99,102,241,.16);color:#a5b4fc;font-size:11px;font-weight:700;padding:4px 9px;border-radius:999px;margin-bottom:8px}
    h1{font-size:18px;font-weight:700;margin:0 0 6px;line-height:1.3}
    p{font-size:13px;color:#a1a1aa;margin:0 0 16px;line-height:1.45}
    .actions{display:flex;flex-direction:column;gap:9px}
    a.primary{display:block;text-align:center;background:#6366f1;color:#fff;text-decoration:none;font-weight:700;font-size:14px;padding:13px 16px;border-radius:12px}
    a.secondary{display:block;text-align:center;background:#1f1f26;border:1px solid #3f3f46;color:#fafafa;text-decoration:none;font-weight:600;font-size:13px;padding:11px 16px;border-radius:12px}
  </style>
</head>
<body>
  <div class="card">
    ${
        safeMedia
            ? `<div class="media"><video controls autoplay muted loop playsinline poster="${safeImage}" src="${safeMedia}"></video></div>`
            : payload.previewImageUrl
              ? `<div class="media" style="aspect-ratio:16/10"><img class="thumb" src="${safeImage}" alt="${safeTitle}" /></div>`
              : ''
    }
    <div class="body">
      <div class="pill">Shared by ${safeCreator} · Trimqa</div>
      <h1>${safeTitle}</h1>
      <p>${safeSub}</p>
      <div class="actions">
        <a id="open-app" class="primary" href="${safeAppUri}">Watch &amp; Remix in Trimqa</a>
        <a class="secondary" href="${safeInstallUrl}">Get Trimqa on Google Play</a>
      </div>
    </div>
  </div>
  <script>
    (function(){
      var appUrl = ${JSON.stringify(payload.appUri)};
      var storeUrl = ${JSON.stringify(payload.installRedirectUrl)};
      var opened = false;
      document.addEventListener('visibilitychange', function(){ if (document.hidden) opened = true; });
      window.addEventListener('pagehide', function(){ opened = true; });
      if (/Android/i.test(navigator.userAgent)) {
        setTimeout(function(){ window.location.href = appUrl; }, 120);
        setTimeout(function(){ if (!opened && !document.hidden) { window.location.href = storeUrl; } }, 1650);
      }
    })();
  </script>
</body>
</html>`;
    }
}

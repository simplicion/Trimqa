import crypto from 'crypto';
import { prisma } from '@workspace/db';
import {
    PublishDispatcher,
    ProjectPausedBillingError,
    assertProjectActiveForBilling,
    compileCarousel,
    designCarousel,
    extractSlidesFromPiece,
    hasPlanFeature,
    PlanFeatureLockedError,
    toCreativeBrand,
    CONTENT_AUTOMATION_CAPABILITIES,
    type CreativeLlm,
    type Slide,
} from '@workspace/social-media';
import { sendPushToUser } from '../../../services/push/fcm.service';
import { NotificationService } from '../../../services/notifications/notification.service';
import { SocialBillingService } from '../social-media/billing/social-billing.service';
import { isR2Configured, uploadBufferToR2 } from '../../../services/storage/r2-storage';
import {
    VideoAgentError,
    VideoAgentProvider,
    createRenderJob,
    normalizeProvider,
    resumeRenderJob,
    selectBestProjectAgentAccount,
} from './video-agent.service';
import { ALLOWED_VOICE_IDS } from './video-agent-guard';
import {
    releaseVideoRenderQuotaOnSetupFailure,
    reserveVideoRenderQuota,
    resolveEntitlementSnapshotForUser,
} from '../../../middleware/plan-feature-guard';
import { getAccountQuotaStatus } from './video-agent-quota';
import { resolveSkillsForJob } from './video-agent-skills.service';
import { resolveEditingStyleForJob } from './video-agent-styles.service';
import { decideToolsForVideoJob } from './video-agent-tool-decider';
import {
    CalendarContentKind,
    buildCalendarPieceRenderPrompt,
    buildFallbackPostCopy,
    computeCalendarTriggerSchedule,
    contentPriorityOrder,
    evaluateAccountCompatibility,
    evaluatePlatformEligibilityForAccounts,
    normalizeCalendarContentType,
    normalizeCapabilityPlatformKey,
    normalizePostingTime,
} from './video-agent-calendar-utils';

const LOOKAHEAD_DAYS = 30;
const MAX_CONCURRENT_VIDEO_PER_USER = 2;
const MAX_GENERATION_RETRIES = 3;
const MAX_PUBLISH_RETRIES = 3;
const RETRY_BACKOFF_MINUTES = [1, 5, 15];

export interface ScheduleCalendarAi2dInput {
    userId: string;
    calendarId: string;
    calendarPieceIds: string[];
    provider?: VideoAgentProvider;
    styleId?: string | null;
    carouselTemplateId?: string | null;
    skillIds?: string[];
    voiceMode?: string;
    voiceId?: string;
    aspectRatio?: string;
    durationSec?: number;
    postingTime: string;
    timezone?: string;
    leadMinutes?: number;
    socialAccountIds: string[];
    productionConfig?: Record<string, unknown>;
    delayedPolicy?: 'notify_hold' | 'auto_publish_when_ready';
}

export interface CalendarEngineDeps {
    db?: any;
    now?: () => Date;
    pushFn?: typeof sendPushToUser;
    publishFn?: (postId: string, opts: { userId: string; trigger: 'scheduler'; onlyRetryable: boolean }) => Promise<any>;
    uploadFn?: (key: string, body: Buffer, contentType: string) => Promise<string>;
    getLlmFn?: (userId: string) => Promise<CreativeLlm | null>;
    loadBrandFn?: (projectId: string, userId: string) => Promise<any>;
    createRenderJobFn?: typeof createRenderJob;
    checkBillingFn?: (userId: string) => Promise<{ canAccess: boolean; message?: string }>;
    decideToolsFn?: typeof decideToolsForVideoJob;
}

function asObj(val: unknown): Record<string, any> {
    if (typeof val === 'string') {
        try {
            return JSON.parse(val) || {};
        } catch {
            return {};
        }
    }
    return val && typeof val === 'object' && !Array.isArray(val) ? (val as Record<string, any>) : {};
}

/**
 * Deterministic hash of user-editable CalendarContentPiece copy/media fields.
 * System-written columns (`finalVideoUrl`, `thumbnailUrl`, `status`, `updatedAt`) are excluded so
 * completing a render/post never looks like a user copy edit on the next scheduler tick.
 */
export function computePieceContentDigest(piece: any): string {
    if (!piece || typeof piece !== 'object') return '';
    const payload = {
        contentType: String(piece.contentType || '').trim().toLowerCase(),
        headline: String(piece.headline || '').trim(),
        adCopyFull: String(piece.adCopyFull || '').trim(),
        videoScriptOrHooks: String(piece.videoScriptOrHooks || '').trim(),
        visualAssetsBrief: String(piece.visualAssetsBrief || '').trim(),
        callToAction: String(piece.callToAction || '').trim(),
        hashtagsResearched: String(piece.hashtagsResearched || '').trim(),
        rawMediaUrls: Array.isArray(piece.rawMediaUrls) ? piece.rawMediaUrls.map(String) : [],
        dateScheduled: piece.dateScheduled ? new Date(piece.dateScheduled).toISOString().slice(0, 10) : '',
    };
    return crypto.createHash('sha256').update(JSON.stringify(payload)).digest('hex');
}

function buildRetryNotificationPayload(row: any, piece: any, errMsg: string) {
    const headline = String(piece?.headline || 'Scheduled item').trim() || 'Scheduled item';
    const calendarId = String(row.calendarId || '').trim();
    const pieceId = String(row.calendarPieceId || piece?.id || '').trim();
    const automationId = String(row.id || '').trim();
    const qs = `pieceId=${encodeURIComponent(pieceId)}&retryAutomationId=${encodeURIComponent(automationId)}`;
    const link = calendarId ? `/planner/${encodeURIComponent(calendarId)}?${qs}` : `/home?${qs}`;
    return {
        userId: row.userId,
        projectId: row.projectId ?? null,
        type: 'automation_item_skipped',
        title: `Skipped after ${MAX_GENERATION_RETRIES} attempts: ${headline.slice(0, 90)}`,
        message: `${errMsg.slice(0, 320)} — Remaining calendar days continue uninterrupted. Tap to review & retry.`,
        link,
        pushData: {
            automationId,
            calendarId,
            calendarPieceId: pieceId,
            retryable: 'true',
        },
    };
}

function toPublicAutomation(row: any) {
    return {
        id: row.id,
        calendarId: row.calendarId,
        calendarPieceId: row.calendarPieceId,
        projectId: row.projectId || null,
        enabled: Boolean(row.enabled),
        contentType: String(row.contentType || 'video'),
        priorityOrder: Number(row.priorityOrder || 3),
        provider: row.provider || null,
        styleId: row.styleId || null,
        carouselTemplateId: row.carouselTemplateId || row.productionConfig?.carouselTemplateId || null,
        skillIds: Array.isArray(row.skillIds) ? row.skillIds : [],
        voiceMode: row.voiceMode || 'ai_voice',
        voiceId: row.voiceId || 'auto',
        aspectRatio: row.aspectRatio || '9:16',
        durationSec: Number(row.durationSec || 60),
        postingTime: row.postingTime,
        timezone: row.timezone || 'UTC',
        leadMinutes: Number(row.leadMinutes || 0),
        targetPlatforms: Array.isArray(row.targetPlatforms) ? row.targetPlatforms : [],
        socialAccountIds: row.socialAccountIds || {},
        productionConfig: row.productionConfig || {},
        assetsPayload: row.assetsPayload || {},
        delayedPolicy: String(row.delayedPolicy || 'notify_hold'),
        delayedNotifiedAt: row.delayedNotifiedAt ? new Date(row.delayedNotifiedAt).toISOString() : null,
        generationRetryCount: Number(row.generationRetryCount || 0),
        publishAttemptCount: Number(row.publishAttemptCount || 0),
        scheduledPostAt: row.scheduledPostAt ? new Date(row.scheduledPostAt).toISOString() : null,
        intendedPostAt: row.intendedPostAt ? new Date(row.intendedPostAt).toISOString() : null,
        actualPublishedAt: row.actualPublishedAt ? new Date(row.actualPublishedAt).toISOString() : null,
        triggerAt: row.triggerAt ? new Date(row.triggerAt).toISOString() : null,
        status: String(row.status || 'SCHEDULED'),
        generationStatus: String(row.generationStatus || 'Pending'),
        publishingStatus: String(row.publishingStatus || 'Not Scheduled'),
        renderJobId: row.renderJobId || null,
        socialPostId: row.socialPostId || null,
        lastError: row.lastError || null,
        updatedAt: row.updatedAt ? new Date(row.updatedAt).toISOString() : null,
    };
}

async function defaultGetLlm(userId: string): Promise<CreativeLlm | null> {
    try {
        // eslint-disable-next-line @typescript-eslint/no-var-requires
        const { AICompanyConfigService, aiProviderService } = require('@workspace/ai');
        const { settings } = await AICompanyConfigService.getCompanyAISettings(userId);
        const probe = await aiProviderService.getClient(settings);
        if (!probe) return null;
        return {
            generate: async (prompt: string, options?: any) => {
                const out = await aiProviderService.generateWithFailover(settings, prompt, options || {}, { purpose: 'general' });
                return out.text;
            },
        };
    } catch {
        return null;
    }
}

async function defaultLoadBrand(projectId: string | null | undefined, userId: string, db: any) {
    try {
        // eslint-disable-next-line @typescript-eslint/no-var-requires
        const { getProjectBrandConsciousness } = require('@workspace/social-media');
        if (projectId) {
            const profile = await getProjectBrandConsciousness(projectId, userId);
            const account = await db.socialAccount
                .findFirst({ where: { projectId, userId, isActive: true }, orderBy: [{ createdAt: 'asc' }], select: { username: true } })
                .catch(() => null);
            return toCreativeBrand(profile, { handle: account?.username || undefined });
        }
    } catch {
        // Fall through
    }
    return toCreativeBrand({} as any, {});
}

async function writeNotification(
    db: any,
    pushFn: typeof sendPushToUser | undefined,
    opts: { userId: string; projectId?: string | null; type: string; title: string; message: string; link?: string; pushData?: Record<string, string> }
) {
    if (!pushFn) {
        const fallbackRoute = opts.pushData?.postId
            ? `/posts/${opts.pushData.postId}`
            : '/planner';
        await NotificationService.dispatch({
            userId: opts.userId,
            projectId: opts.projectId ?? null,
            type: opts.type,
            title: opts.title,
            message: opts.message,
            link: opts.link ?? fallbackRoute,
            route: fallbackRoute,
            data: opts.pushData,
        }).catch(() => null);
        return;
    }

    await db.notification
        ?.create({
            data: {
                userId: opts.userId,
                projectId: opts.projectId ?? null,
                type: opts.type,
                title: opts.title.slice(0, 180),
                message: opts.message.slice(0, 1000),
                link: opts.link ?? null,
            },
        })
        .catch(() => null);

    await pushFn({
        userId: opts.userId,
        title: opts.title,
        body: opts.message,
        data: {
            type: opts.type,
            ...(opts.projectId ? { projectId: String(opts.projectId) } : {}),
            ...(opts.pushData || {}),
        },
    }).catch(() => null);
}

export async function listCalendarAi2dAutomations(params: {
    userId: string;
    calendarId: string;
}) {
    const db = prisma as any;
    const calendar = await db.contentCalendar.findFirst({
        where: { id: params.calendarId, userId: params.userId },
        select: { id: true, projectId: true, metadata: true, name: true },
    });
    if (!calendar) {
        throw new VideoAgentError(404, 'CALENDAR_NOT_FOUND', 'Content calendar not found.');
    }

    const [automations, accounts] = await Promise.all([
        db.videoCalendarAutomation.findMany({
            where: { calendarId: calendar.id, userId: params.userId },
            orderBy: [{ scheduledPostAt: 'asc' }, { priorityOrder: 'asc' }],
        }),
        db.socialAccount.findMany({
            where: {
                userId: params.userId,
                isActive: true,
                ...(calendar.projectId ? { projectId: calendar.projectId } : {}),
            },
            select: {
                id: true,
                platform: true,
                platformAccountId: true,
                accountName: true,
                username: true,
                reauthRequired: true,
                isActive: true,
                metadata: true,
            },
            orderBy: { platform: 'asc' },
        }),
    ]);

    const eligibility = evaluatePlatformEligibilityForAccounts(accounts);
    const eligibilityByAccountId = new Map(eligibility.map((e) => [e.accountId, e]));

    const calMeta = asObj(calendar.metadata);
    const defaultTimezone = typeof calMeta.timezone === 'string' && calMeta.timezone ? calMeta.timezone : 'UTC';

    return {
        calendarId: calendar.id,
        projectId: calendar.projectId || null,
        defaultTimezone,
        automations: automations.map(toPublicAutomation),
        connectedAccounts: accounts.map((acc: any) => {
            const elig = eligibilityByAccountId.get(String(acc.id));
            return {
                id: acc.id,
                platform: normalizeCapabilityPlatformKey(acc.platform),
                accountName: acc.accountName,
                username: acc.username || null,
                reauthRequired: Boolean(acc.reauthRequired),
                eligibleFor: elig?.eligibleFor || { text: true, carousel: true, video: true },
                reasons: elig?.reasons || { text: null, carousel: null, video: null },
            };
        }),
        platformCapabilities: CONTENT_AUTOMATION_CAPABILITIES,
    };
}

export async function scheduleCalendarAi2dBatch(
    input: ScheduleCalendarAi2dInput,
    deps: CalendarEngineDeps = {}
) {
    const db = deps.db ?? (prisma as any);
    const now = deps.now ? deps.now() : new Date();
    const calendar = await db.contentCalendar.findFirst({
        where: { id: input.calendarId, userId: input.userId },
        select: { id: true, projectId: true, metadata: true },
    });
    if (!calendar) {
        throw new VideoAgentError(404, 'CALENDAR_NOT_FOUND', 'Content calendar not found.');
    }

    const pieceIds = Array.from(new Set((input.calendarPieceIds || []).map(String).filter(Boolean))).slice(0, 62);
    if (pieceIds.length === 0) {
        throw new VideoAgentError(400, 'PIECES_REQUIRED', 'Select at least one content calendar item or date.');
    }

    const pieces: any[] = await db.calendarContentPiece.findMany({
        where: { id: { in: pieceIds }, calendarId: calendar.id, userId: input.userId },
    });
    if (pieces.length === 0) {
        throw new VideoAgentError(404, 'PIECES_NOT_FOUND', 'Selected calendar items were not found.');
    }

    const scopedProjectId = String(calendar.projectId || '').trim();
    if (scopedProjectId) {
        await assertProjectActiveForBilling(db, input.userId, scopedProjectId);
    }
    const hasVideoPieces = pieces.some((p) => normalizeCalendarContentType(p.contentType) === 'video');

    // Only video generation requires a connected Video CLI engine inside THIS project; Text & Carousel run via Brand/AI synthesis directly.
    let provider: VideoAgentProvider | null = input.provider ?? null;
    if (hasVideoPieces) {
        let account: any = null;
        if (provider) {
            account = await db.userVideoAgentAccount.findFirst({
                where: { userId: input.userId, projectId: scopedProjectId, provider, status: 'CONNECTED' },
                select: { id: true, provider: true },
            });
        } else {
            account =
                (await db.userVideoAgentAccount.findFirst({
                    where: { userId: input.userId, projectId: scopedProjectId, status: 'CONNECTED', isDefault: true },
                    select: { id: true, provider: true },
                })) ||
                (await db.userVideoAgentAccount.findFirst({
                    where: { userId: input.userId, projectId: scopedProjectId, status: 'CONNECTED' },
                    select: { id: true, provider: true },
                }));
            provider = account?.provider ?? null;
        }
        if (!account || !provider) {
            throw new VideoAgentError(
                409,
                'AGENT_NOT_CONNECTED',
                'Connect Google Antigravity or Claude Code in this project first to enable AI Auto Post for video items.'
            );
        }
    } else if (provider) {
        // Optional engine stored cleanly
        const acc = await db.userVideoAgentAccount.findFirst({
            where: { userId: input.userId, projectId: scopedProjectId, provider, status: 'CONNECTED' },
            select: { provider: true },
        });
        if (!acc) provider = null;
    }

    // Validate selected connected social accounts belong strictly to calling user and project
    const selectedAccountIds = Array.from(new Set((input.socialAccountIds || []).map(String).filter(Boolean)));
    const accounts: any[] = selectedAccountIds.length
        ? await db.socialAccount.findMany({
              where: {
                  id: { in: selectedAccountIds },
                  userId: input.userId,
                  ...(scopedProjectId ? { projectId: scopedProjectId } : {}),
                  isActive: true,
              },
              select: {
                  id: true,
                  platform: true,
                  platformAccountId: true,
                  accountName: true,
                  username: true,
                  reauthRequired: true,
                  isActive: true,
                  metadata: true,
              },
          })
        : [];
    if (accounts.length === 0) {
        throw new VideoAgentError(400, 'PLATFORMS_REQUIRED', 'Select at least one connected social account for auto-publishing.');
    }

    const calMeta = asObj(calendar.metadata);
    const timezone = String(input.timezone || calMeta.timezone || 'UTC').trim() || 'UTC';
    const postingTime = normalizePostingTime(input.postingTime);
    const voiceMode = ['ai_voice', 'original_audio', 'silent'].includes(String(input.voiceMode || ''))
        ? String(input.voiceMode)
        : 'ai_voice';
    const voiceId = ALLOWED_VOICE_IDS.has(String(input.voiceId || '')) ? String(input.voiceId) : 'auto';
    const aspectRatio = ['9:16', '16:9', '1:1', 'original'].includes(String(input.aspectRatio || ''))
        ? String(input.aspectRatio)
        : '9:16';
    const requestedDuration = input.durationSec != null ? Number(input.durationSec) : 60;
    if (!Number.isFinite(requestedDuration) || requestedDuration < 15 || requestedDuration > 180) {
        throw new VideoAgentError(
            400,
            'INVALID_DURATION',
            'AI video duration must be between 15 and 180 seconds (3 minutes max).'
        );
    }
    const durationSec = Math.round(requestedDuration);
    const skillIds = Array.isArray(input.skillIds) ? input.skillIds.map(String).slice(0, 20) : [];
    const delayedPolicy = input.delayedPolicy === 'notify_hold' ? 'notify_hold' : 'auto_publish_when_ready';
    const productionConfig = asObj(input.productionConfig);

    const saved: any[] = [];
    const skippedPastIds: string[] = [];
    const incompatibilityErrors: string[] = [];

    for (const piece of pieces) {
        const contentType = normalizeCalendarContentType(piece.contentType);
        const priorityOrder = contentPriorityOrder(contentType);
        const { scheduledPostAt, triggerAt } = computeCalendarTriggerSchedule({
            dateScheduled: piece.dateScheduled,
            postingTime,
            timezone,
            leadMinutes: 0,
            now,
        });

        // Edge case: Past date/time protection (allow <=60s clock slack)
        if (scheduledPostAt.getTime() < now.getTime() - 60_000) {
            skippedPastIds.push(piece.id);
            continue;
        }

        // Strict platform compatibility filtering per item content type!
        const compatibleAccounts = accounts.filter((acc) => evaluateAccountCompatibility(acc, contentType).eligible);
        if (compatibleAccounts.length === 0) {
            const firstReason = evaluateAccountCompatibility(accounts[0], contentType).reason;
            incompatibilityErrors.push(
                `"${piece.headline || contentType}" (${contentType}): ${firstReason || 'None of the selected platforms support this content type.'}`
            );
            continue;
        }

        const targetPlatforms: string[] = [];
        const socialAccountMap: Record<string, string> = {};
        for (const acc of compatibleAccounts) {
            const plat = normalizeCapabilityPlatformKey(acc.platform);
            if (!plat || socialAccountMap[plat]) continue;
            socialAccountMap[plat] = acc.id;
            targetPlatforms.push(plat);
        }

        const idempotencyKey = `calauto:${piece.id}:${scheduledPostAt.toISOString()}`;

        const row = await db.videoCalendarAutomation.upsert({
            where: { calendarPieceId: piece.id },
            update: {
                enabled: true,
                contentType,
                priorityOrder,
                provider,
                styleId: input.styleId || null,
                carouselTemplateId: input.carouselTemplateId || null,
                skillIds,
                voiceMode,
                voiceId,
                aspectRatio,
                durationSec,
                postingTime,
                timezone,
                leadMinutes: 0,
                targetPlatforms,
                socialAccountIds: socialAccountMap,
                productionConfig,
                assetsPayload: {},
                scheduledPostAt,
                intendedPostAt: scheduledPostAt,
                actualPublishedAt: null,
                triggerAt,
                delayedPolicy,
                delayedNotifiedAt: null,
                generationRetryCount: 0,
                publishAttemptCount: 0,
                idempotencyKey,
                pieceUpdatedAt: piece.updatedAt || now,
                status: 'SCHEDULED',
                generationStatus: 'Queued',
                publishingStatus: 'Not Scheduled',
                renderJobId: null,
                socialPostId: null,
                lastError: null,
            },
            create: {
                userId: input.userId,
                calendarId: calendar.id,
                calendarPieceId: piece.id,
                projectId: calendar.projectId || null,
                enabled: true,
                contentType,
                priorityOrder,
                provider,
                styleId: input.styleId || null,
                carouselTemplateId: input.carouselTemplateId || null,
                skillIds,
                voiceMode,
                voiceId,
                aspectRatio,
                durationSec,
                postingTime,
                timezone,
                leadMinutes: 0,
                targetPlatforms,
                socialAccountIds: socialAccountMap,
                productionConfig,
                assetsPayload: {},
                scheduledPostAt,
                intendedPostAt: scheduledPostAt,
                actualPublishedAt: null,
                triggerAt,
                delayedPolicy,
                delayedNotifiedAt: null,
                generationRetryCount: 0,
                publishAttemptCount: 0,
                idempotencyKey,
                pieceUpdatedAt: piece.updatedAt || now,
                status: 'SCHEDULED',
                generationStatus: 'Queued',
                publishingStatus: 'Not Scheduled',
            },
        });
        saved.push(toPublicAutomation(row));
    }

    if (saved.length === 0) {
        if (incompatibilityErrors.length > 0) {
            throw new VideoAgentError(400, 'UNSUPPORTED_PLATFORM_COMBINATION', incompatibilityErrors[0]);
        }
        if (skippedPastIds.length > 0) {
            throw new VideoAgentError(
                400,
                'PAST_SCHEDULE_TIME',
                'Selected posting date/time has already passed. Pick a future date or later posting time.'
            );
        }
    }

    return {
        automations: saved,
        skippedPastIds,
        incompatibilityWarnings: incompatibilityErrors,
    };
}

export async function disableCalendarAi2dBatch(params: {
    userId: string;
    calendarId: string;
    calendarPieceIds: string[];
}) {
    const db = prisma as any;
    const pieceIds = Array.from(new Set((params.calendarPieceIds || []).map(String).filter(Boolean)));
    if (pieceIds.length === 0) {
        return { removedCount: 0 };
    }
    const res = await db.videoCalendarAutomation.updateMany({
        where: {
            userId: params.userId,
            calendarId: params.calendarId,
            calendarPieceId: { in: pieceIds },
        },
        data: {
            enabled: false,
            status: 'DISABLED',
            generationStatus: 'Cancelled',
            publishingStatus: 'Not Scheduled',
        },
    });
    return { removedCount: Number(res.count || 0) };
}

/** Upserts a scheduled SocialPost + compatible platform variants ready to publish at `scheduledPostAt`. */
async function upsertScheduledSocialPost(params: {
    db: any;
    automation: any;
    piece: any;
    title: string;
    caption: string;
    mediaUrls: string[];
    thumbnailUrl: string | null;
    mediaType: 'text' | 'carousel' | 'video';
    extraMetadata?: Record<string, unknown>;
}): Promise<string> {
    const { db, automation, piece, title, caption, mediaUrls, thumbnailUrl, mediaType } = params;
    const targetPlatforms: string[] = Array.isArray(automation.targetPlatforms) ? automation.targetPlatforms : [];
    const socialAccountMap: Record<string, string> = asObj(automation.socialAccountIds);
    const idempotencyKey =
        automation.idempotencyKey || `calauto:${automation.calendarPieceId}:${new Date(automation.scheduledPostAt).toISOString()}`;

    const metadata = {
        source: 'ai_auto_post',
        automationId: automation.id,
        idempotencyKey,
        contentType: mediaType,
        ...(params.extraMetadata || {}),
    };

    const existingPost = await db.socialPost
        .findFirst({
            where: {
                userId: automation.userId,
                OR: [
                    ...(automation.socialPostId ? [{ id: automation.socialPostId }] : []),
                    { calendarPieceId: piece.id },
                ],
            },
        })
        .catch(() => null);

    let post: any;
    if (existingPost && existingPost.status !== 'published') {
        post = await db.socialPost.update({
            where: { id: existingPost.id },
            data: {
                title: title.slice(0, 200),
                content: caption,
                finalVideoUrl: mediaType === 'video' ? mediaUrls[0] || null : existingPost.finalVideoUrl,
                thumbnailUrl,
                mediaUrls,
                mediaType,
                status: 'scheduled',
                scheduledFor: automation.scheduledPostAt,
                approvedVersion: existingPost.versionNumber || 1,
                metadata,
            },
        });
        if (db.socialPostVariant?.deleteMany) {
            await db.socialPostVariant.deleteMany({ where: { postId: post.id } }).catch(() => null);
        }
    } else if (existingPost && existingPost.status === 'published') {
        return existingPost.id;
    } else {
        post = await db.socialPost.create({
            data: {
                userId: automation.userId,
                projectId: automation.projectId || null,
                calendarId: automation.calendarId,
                calendarPieceId: piece.id,
                createdById: automation.userId,
                title: title.slice(0, 200),
                content: caption,
                finalVideoUrl: mediaType === 'video' ? mediaUrls[0] || null : null,
                thumbnailUrl,
                mediaUrls,
                mediaType,
                status: 'scheduled',
                scheduledFor: automation.scheduledPostAt,
                approvedVersion: 1,
                metadata,
            },
        });
    }

    for (const platform of targetPlatforms) {
        await db.socialPostVariant.create({
            data: {
                postId: post.id,
                platform,
                socialAccountId: socialAccountMap[platform] || null,
                customContent: caption,
                customMediaUrls: mediaUrls,
                publishStatus: 'pending',
                platformMeta: {
                    format: mediaType,
                    idempotencyKey: `${idempotencyKey}:${platform}`,
                },
            },
        });
    }

    return post.id;
}

/** Synthesizes immediate Text Post or Carousel assets & saves ready SocialPost prior to posting time. */
async function produceNonVideoAutomation(
    row: any,
    piece: any,
    deps: CalendarEngineDeps
): Promise<void> {
    const db = deps.db ?? (prisma as any);
    const now = deps.now ? deps.now() : new Date();
    const kind: CalendarContentKind = normalizeCalendarContentType(row.contentType || piece.contentType);
    const prodCfg = asObj(row.productionConfig);
    const fallbackCopy = buildFallbackPostCopy(piece);

    let title = fallbackCopy.title;
    let caption = fallbackCopy.caption;
    let mediaUrls: string[] = [];
    let thumbnailUrl: string | null = null;

    if (kind === 'carousel') {
        let selectedCarouselTplId = String(row.carouselTemplateId || prodCfg.carouselTemplateId || '').trim() || null;
        let carouselTpl: any = null;
        if (!selectedCarouselTplId) {
            try {
                // eslint-disable-next-line @typescript-eslint/no-var-requires
                const { CarouselLearningService } = require('@workspace/social-media');
                const rec = await CarouselLearningService.getProjectRecommendations(db, row.userId, row.projectId || '');
                if (rec?.bestPick?.archetypeKey) selectedCarouselTplId = String(rec.bestPick.archetypeKey);
            } catch {}
        }
        if (selectedCarouselTplId) {
            try {
                // eslint-disable-next-line @typescript-eslint/no-var-requires
                const { findFlagshipTemplate } = require('@workspace/social-media');
                carouselTpl = findFlagshipTemplate(selectedCarouselTplId) || null;
            } catch {}
            if (!carouselTpl && typeof db.carouselTemplate?.findFirst === 'function') {
                carouselTpl = await db.carouselTemplate
                    .findFirst({
                        where: { id: selectedCarouselTplId, userId: row.userId, ...(row.projectId ? { projectId: row.projectId } : {}) },
                    })
                    .catch(() => null);
            }
        }
        const tplSlideDefault = Number(carouselTpl?.slideCountDefault || 0);
        const slideCount = Math.min(12, Math.max(2, Number(prodCfg.slideCount || (tplSlideDefault >= 2 ? tplSlideDefault : 6))));
        let slides: Slide[] | null = extractSlidesFromPiece(piece, slideCount);
        const loadBrand = deps.loadBrandFn ?? ((pid, uid) => defaultLoadBrand(pid, uid, db));
        const loadedBrand = await loadBrand(row.projectId, row.userId);
        const tokens = carouselTpl?.designTokens || carouselTpl?.designTokensJson || null;
        const tplUseBrand = carouselTpl?.useBrandIdentity !== undefined ? Boolean(carouselTpl.useBrandIdentity) : true;
        // Option A: Never inject legacy loadedBrand.colors; colors follow CarouselTemplate -> Neutral clean paper.
        const brand = {
            ...loadedBrand,
            ...(tplUseBrand ? {} : { name: '', handle: '', tagline: undefined }),
            colors:
                tokens && typeof tokens === 'object'
                    ? {
                          primary: tokens.textHex || '#18181B',
                          accent: tokens.accentHex || '#2563EB',
                          background: tokens.bgHex || '#FFFFFF',
                          text: tokens.textHex || '#18181B',
                      }
                    : { primary: '#18181B', accent: '#2563EB', background: '#FFFFFF', text: '#18181B' },
            ...(tokens && typeof tokens === 'object' && tokens.headlineFont ? { font: tokens.headlineFont } : {}),
        };
        const carouselFormat = String(carouselTpl?.aspectRatio || '') === '1:1' ? 'square' : 'portrait';
        const styleDesc = carouselTpl?.description || carouselTpl?.colorGuidelines || '';

        if (!slides) {
            const getLlm = deps.getLlmFn ?? defaultGetLlm;
            const llm = await getLlm(row.userId);
            if (llm) {
                const styleHint = [
                    styleDesc ? `Template Style: ${styleDesc}` : '',
                    prodCfg.designPrompt ? `Visual/Tone note: ${prodCfg.designPrompt}` : '',
                ]
                    .filter(Boolean)
                    .join('\n');
                slides = await designCarousel(llm, {
                    brandContext: `${brand.promptContext || ''}${styleHint ? `\n${styleHint}` : ''}`,
                    headline: title || undefined,
                    brief: String(piece.visualAssetsBrief || piece.adCopyFull || piece.headline || 'Practical insights'),
                    caption: String(piece.adCopyFull || ''),
                    slideCount,
                    useImages: false,
                    forbiddenWords: brand.forbiddenWords,
                    ctas: brand.standardCtas,
                });
                if (!title || title === 'New Post') title = slides[0]?.title || 'Carousel Post';
            } else {
                // Deterministic slide synthesis when LLM key is absent so carousels never stall silently
                const lines = String(piece.adCopyFull || piece.headline || 'Key Insight')
                    .split(/\n+/)
                    .map((s) => s.trim())
                    .filter(Boolean);
                slides = [
                    { layout: 'cover', title: title || 'Key Takeaways', body: '', imagePrompt: '', emphasis: '' },
                    ...Array.from({ length: Math.max(1, Math.min(slideCount - 2, lines.length || 3)) }, (_, i) => ({
                        layout: 'point' as const,
                        title: `Point ${i + 1}`,
                        body: lines[i] || title,
                        imagePrompt: '',
                        emphasis: '',
                    })),
                    { layout: 'cta', title: String(piece.callToAction || 'Save & Share'), body: '', imagePrompt: '', emphasis: '' },
                ];
            }
        }

        const uploadFn =
            deps.uploadFn ??
            (async (key: string, body: Buffer, contentType: string) => {
                if (!isR2Configured()) throw new Error('R2 storage is not configured for carousel uploads.');
                const res = await uploadBufferToR2(body, key, contentType);
                return res.url;
            });

        const compiled = await compileCarousel({
            slides,
            brand,
            format: carouselFormat,
            mode: 'carousel',
        });
        const folderKey = `social-media/ai-auto-post/${row.userId}/${row.calendarId}/${piece.id}_${crypto.randomUUID().slice(0, 6)}`;
        for (const s of compiled.slides) {
            const url = await uploadFn(`${folderKey}/slide-${String(s.index + 1).padStart(2, '0')}.jpg`, s.jpeg, 'image/jpeg');
            mediaUrls.push(url);
        }
        thumbnailUrl = mediaUrls[0] || null;
        // Generate & upload LinkedIn vector-container PDF document from slide JPEGs when enabled
        var generatedCarouselPdfUrl: string | null = null;
        if (carouselTpl?.generatePdf !== false && compiled.slides.length > 0) {
            try {
                const { buildMultiPagePdfFromJpegs } = require('@workspace/social-media');
                if (typeof buildMultiPagePdfFromJpegs === 'function') {
                    const pdfBuf: Buffer = buildMultiPagePdfFromJpegs(
                        compiled.slides.map((s) => s.jpeg),
                        carouselFormat === 'square' ? 1080 : 1080,
                        carouselFormat === 'square' ? 1080 : 1350,
                    );
                    generatedCarouselPdfUrl = await uploadFn(`${folderKey}/carousel.pdf`, pdfBuf, 'application/pdf');
                }
            } catch {
                // Non-fatal: slide JPEGs still publish cleanly
            }
        }
    } else {
        // Text Post: refine only if piece body is sparse and LLM is available, and honor optional maxTextLength
        const maxTextLenRaw = Number(prodCfg.maxTextLength || 0);
        const maxTextLen = Number.isFinite(maxTextLenRaw) && maxTextLenRaw >= 40 ? Math.min(2900, Math.round(maxTextLenRaw)) : 0;
        const toneNote = prodCfg.textTone ? `Style: ${prodCfg.textTone}. ` : '';
        if (String(piece.adCopyFull || '').trim().length < 24) {
            const getLlm = deps.getLlmFn ?? defaultGetLlm;
            const llm = await getLlm(row.userId);
            if (llm) {
                let textLangDirective = '';
                try {
                    // eslint-disable-next-line @typescript-eslint/no-var-requires
                    const { buildLanguageDirective, getProjectContentLanguages } = require('@workspace/ai/content/multilingual');
                    // eslint-disable-next-line @typescript-eslint/no-var-requires
                    const { getProjectBrandConsciousness } = require('@workspace/social-media');
                    const profile = row.projectId
                        ? await getProjectBrandConsciousness(row.projectId, row.userId).catch(() => null)
                        : null;
                    textLangDirective = buildLanguageDirective(getProjectContentLanguages(profile).textPost, 'textPost');
                } catch {
                    // Ignore optional language lookup failure
                }
                const limitInstruction = maxTextLen > 0 ? `Keep the entire post under ${maxTextLen} characters.` : '';
                const textRes = await llm
                    .generate(
                        [
                            textLangDirective,
                            `Write one high-retention social media text post for LinkedIn/Facebook based on:\nTitle: ${piece.headline || piece.pillar}\nCTA: ${piece.callToAction || ''}\n${toneNote}${limitInstruction}\nPlain text only, clean short paragraphs, no markdown headers.`,
                        ].filter(Boolean).join('\n\n'),
                        { maxTokens: 600 }
                    )
                    .catch(() => '');
                if (textRes && textRes.trim().length > 20) {
                    caption = textRes.trim().slice(0, maxTextLen > 0 ? maxTextLen : 2900);
                    title = caption.split('\n')[0].slice(0, 95);
                }
            }
        }
        if (maxTextLen > 0 && caption.length > maxTextLen) {
            caption = caption.slice(0, maxTextLen).trimEnd();
        }
    }

    // Content Validation step (Validating -> Ready)
    await db.videoCalendarAutomation
        .update({
            where: { id: row.id },
            data: { generationStatus: 'Validating' },
        })
        .catch(() => null);

    if (!caption.trim()) {
        throw new Error('VALIDATION_FAILED: Generated post caption is empty.');
    }
    if (kind === 'carousel' && mediaUrls.length < 2) {
        throw new Error('VALIDATION_FAILED: Carousel post must contain at least 2 rendered slides.');
    }
    const targets: string[] = Array.isArray(row.targetPlatforms) ? row.targetPlatforms : [];
    if (targets.includes('instagram') && caption.length > 2200) {
        caption = caption.slice(0, 2200);
    }
    if (targets.includes('linkedin') && caption.length > 3000) {
        caption = caption.slice(0, 3000);
    }

    const socialPostId = await upsertScheduledSocialPost({
        db,
        automation: row,
        piece,
        title,
        caption,
        mediaUrls,
        thumbnailUrl,
        mediaType: kind === 'carousel' ? 'carousel' : 'text',
        extraMetadata:
            kind === 'carousel'
                ? {
                      ...(typeof generatedCarouselPdfUrl === 'string' && generatedCarouselPdfUrl
                          ? { carouselPdfUrl: generatedCarouselPdfUrl }
                          : {}),
                      ...(row.carouselTemplateId ? { carouselTemplateId: row.carouselTemplateId } : {}),
                  }
                : undefined,
    });

    const isDelayed = new Date(row.scheduledPostAt).getTime() <= now.getTime();
    const nextStatus =
        isDelayed && row.delayedPolicy === 'notify_hold' ? 'READY_DELAYED_APPROVAL' : 'READY_TO_POST';

    await db.videoCalendarAutomation.update({
        where: { id: row.id },
        data: {
            status: nextStatus,
            generationStatus: 'Ready',
            publishingStatus: nextStatus === 'READY_DELAYED_APPROVAL' ? 'Needs Attention' : 'Scheduled',
            socialPostId,
            pieceUpdatedAt: piece.updatedAt || now,
            assetsPayload: {
                title,
                caption,
                mediaUrls,
                thumbnailUrl,
                sourceDigest: computePieceContentDigest(piece),
                producedAt: now.toISOString(),
            },
            lastError: null,
        },
    });
}

async function handleGenerationFailureWithRetry(
    db: any,
    pushFn: typeof sendPushToUser | undefined,
    now: Date,
    row: any,
    piece: any,
    errMsg: string,
    opts: { isQuota?: boolean; retryable?: boolean } = {}
): Promise<{ skipped: boolean; retrying: boolean; retryCount: number }> {
    const nextRetries = Number(row.generationRetryCount || 0) + 1;
    const allowRetry = opts.retryable !== false && nextRetries < MAX_GENERATION_RETRIES;
    if (allowRetry) {
        const backoffMin = RETRY_BACKOFF_MINUTES[Math.min(nextRetries - 1, RETRY_BACKOFF_MINUTES.length - 1)];
        await db.videoCalendarAutomation.update({
            where: { id: row.id },
            data: {
                status: opts.isQuota ? 'PAUSED_QUOTA' : 'SCHEDULED',
                generationStatus: opts.isQuota ? 'Pending' : 'Queued',
                publishingStatus: 'Not Scheduled',
                generationRetryCount: nextRetries,
                triggerAt: new Date(now.getTime() + backoffMin * 60_000),
                lastError: `Retry ${nextRetries}/${MAX_GENERATION_RETRIES}: ${errMsg.slice(0, 600)}`,
            },
        });
        return { skipped: false, retrying: true, retryCount: nextRetries };
    }

    await db.videoCalendarAutomation.update({
        where: { id: row.id },
        data: {
            status: 'SKIPPED',
            generationStatus: 'Skipped',
            publishingStatus: 'Skipped',
            generationRetryCount: Math.max(nextRetries, MAX_GENERATION_RETRIES),
            lastError: errMsg.slice(0, 800),
        },
    });
    if (piece?.id && typeof db.calendarContentPiece?.update === 'function') {
        await db.calendarContentPiece
            .update({
                where: { id: piece.id },
                data: { status: 'failed' },
            })
            .catch(() => {});
    }
    await writeNotification(db, pushFn, buildRetryNotificationPayload(row, piece, errMsg));
    return { skipped: true, retrying: false, retryCount: nextRetries };
}

async function queueVideoAutomationRender(
    row: any,
    piece: any,
    deps: CalendarEngineDeps
): Promise<{ queued: boolean; quotaPaused: boolean; deferredConcurrency: boolean; reusedExisting?: boolean }> {
    const db = deps.db ?? (prisma as any);
    const now = deps.now ? deps.now() : new Date();
    const pushFn = deps.pushFn;
    const createJob = deps.createRenderJobFn ?? createRenderJob;

    // 0. Never duplicate an existing active or completed render job for the same calendar piece
    if (typeof db.videoRenderJob?.findFirst === 'function') {
        const existingJob = await db.videoRenderJob
            .findFirst({
                where: {
                    userId: row.userId,
                    calendarPieceId: piece.id,
                    status: {
                        in: [
                            'QUEUED',
                            'PREPARING_SANDBOX',
                            'PLANNING',
                            'GENERATING_SCENES',
                            'RENDERING',
                            'UPLOADING',
                            'COMPLETED',
                        ],
                    },
                },
                orderBy: { queuedAt: 'desc' },
            })
            .catch(() => null);

        if (existingJob) {
            if (existingJob.status === 'COMPLETED' && existingJob.outputVideoUrl) {
                await handleCalendarVideoOutcome(existingJob, deps).catch(() => null);
                return { queued: false, quotaPaused: false, deferredConcurrency: false, reusedExisting: true };
            }
            await db.videoCalendarAutomation.update({
                where: { id: row.id },
                data: {
                    status: 'RENDERING',
                    generationStatus: 'Rendering',
                    renderJobId: existingJob.id,
                    pieceUpdatedAt: piece.updatedAt || now,
                    assetsPayload: {
                        ...asObj(row.assetsPayload),
                        sourceDigest: computePieceContentDigest(piece),
                    },
                    lastError: null,
                },
            });
            return { queued: false, quotaPaused: false, deferredConcurrency: false, reusedExisting: true };
        }

        // If a FAILED/CANCELLED job already exists for this piece on live DB, resume it IN PLACE so Studio keeps 1 card
        if (typeof db.videoRenderJob?.update === 'function') {
            const failedJob = await db.videoRenderJob
                .findFirst({
                    where: {
                        userId: row.userId,
                        calendarPieceId: piece.id,
                        status: { in: ['FAILED', 'CANCELLED'] },
                    },
                    orderBy: { queuedAt: 'desc' },
                })
                .catch(() => null);
            if (failedJob?.id) {
                const targetProvider: VideoAgentProvider = row.provider
                    ? normalizeProvider(String(row.provider))
                    : ((failedJob.provider as VideoAgentProvider) || 'ANTIGRAVITY');
                const resumed = await resumeRenderJob({
                    userId: row.userId,
                    jobId: String(failedJob.id),
                    projectId: row.projectId || null,
                    provider: targetProvider,
                });
                await db.videoCalendarAutomation.update({
                    where: { id: row.id },
                    data: {
                        status: 'RENDERING',
                        generationStatus: 'Rendering',
                        renderJobId: resumed.id,
                        pieceUpdatedAt: piece.updatedAt || now,
                        assetsPayload: {
                            ...asObj(row.assetsPayload),
                            sourceDigest: computePieceContentDigest(piece),
                        },
                        lastError: null,
                    },
                });
                return { queued: true, quotaPaused: false, deferredConcurrency: false, reusedExisting: true };
            }
        }
    }

    // 1. Check active concurrency for this user (max 2 concurrent AI video renders per user)
    const activeUserJobs = await db.videoRenderJob.count({
        where: {
            userId: row.userId,
            status: { in: ['QUEUED', 'PREPARING_SANDBOX', 'PLANNING', 'GENERATING_SCENES', 'RENDERING', 'UPLOADING'] },
        },
    });
    if (activeUserJobs >= MAX_CONCURRENT_VIDEO_PER_USER) {
        return { queued: false, quotaPaused: false, deferredConcurrency: true };
    }

    // 2. Resolve exact provider account strictly inside this project using priority order
    const scopedProjectId = String(row.projectId || '').trim();
    const provider: VideoAgentProvider = row.provider
        ? normalizeProvider(String(row.provider))
        : (
              await selectBestProjectAgentAccount(db, {
                  userId: row.userId,
                  projectId: scopedProjectId,
                  now,
              }).catch(() => null)
          )?.account?.provider || 'ANTIGRAVITY';

    const account = await db.userVideoAgentAccount.findFirst({
        where: { userId: row.userId, projectId: scopedProjectId, provider, status: 'CONNECTED' },
        select: {
            id: true,
            provider: true,
            status: true,
            quotaExhaustedAt: true,
            quotaResetAt: true,
            lastQuotaMessage: true,
        },
    });

    if (!account) {
        await handleGenerationFailureWithRetry(
            db,
            pushFn,
            now,
            row,
            piece,
            `${provider} account disconnected. Connect it in Studio to resume.`,
            { isQuota: true, retryable: true }
        );
        return { queued: false, quotaPaused: true, deferredConcurrency: false };
    }

    const quota = getAccountQuotaStatus(account, now);
    if (quota.quotaExhausted) {
        const msg = quota.lastQuotaMessage || 'AI engine credits exhausted. Switch ID or wait for reset.';
        const failRes = await handleGenerationFailureWithRetry(db, pushFn, now, row, piece, msg, {
            isQuota: true,
            retryable: true,
        });
        if (failRes.retrying && failRes.retryCount === 1) {
            await writeNotification(db, pushFn, {
                userId: row.userId,
                projectId: row.projectId ?? null,
                type: 'auto_post_quota_paused',
                title: 'AI Auto Post paused — credits exhausted',
                message: `Paused "${piece.headline || 'Scheduled video'}" (retry 1/${MAX_GENERATION_RETRIES}). Link a fresh ${provider} ID or retry later; other calendar days continue cleanly.`,
                link: '/studio',
            });
        }
        return { queued: false, quotaPaused: true, deferredConcurrency: false };
    }

    let spokenLangLabel: string | null = null;
    let textLangLabel: string | null = null;
    try {
        // eslint-disable-next-line @typescript-eslint/no-var-requires
        const { getProjectBrandConsciousness } = require('@workspace/social-media');
        // eslint-disable-next-line @typescript-eslint/no-var-requires
        const { getProjectContentLanguages } = require('@workspace/ai/content/multilingual');
        if (row.projectId) {
            const profile = await getProjectBrandConsciousness(row.projectId, row.userId).catch(() => null);
            if (profile) {
                const langs = getProjectContentLanguages(profile);
                if (langs?.video?.label) {
                    spokenLangLabel = `${langs.video.label}${langs.video.script ? ` (${langs.video.script})` : ''}`;
                }
                const txt = langs?.textPost || langs?.carousel;
                if (txt?.label) {
                    textLangLabel = `${txt.label}${txt.script ? ` (${txt.script})` : ''}`;
                }
            }
        }
    } catch {
        // Ignore optional language lookup failure
    }

    const prompt = buildCalendarPieceRenderPrompt(piece, Number(row.durationSec || 60), {
        spoken: spokenLangLabel,
        text: textLangLabel,
    });
    const sourceAssetUrls = Array.isArray(piece.rawMediaUrls) ? piece.rawMediaUrls : [];
    const inputMode = sourceAssetUrls.length > 0 ? 'video' : 'script';

    if (sourceAssetUrls.length > 0 && typeof db.studioMediaAsset?.findMany === 'function') {
        const matchedAssets = await db.studioMediaAsset
            .findMany({
                where: {
                    userId: row.userId,
                    deletedAt: null,
                    OR: [{ url: { in: sourceAssetUrls } }, { r2Key: { in: sourceAssetUrls } }],
                },
                select: { id: true, filename: true, durationMs: true },
            })
            .catch(() => []);
        const tooLong = matchedAssets.find((a: any) => Number(a.durationMs || 0) > 180_000);
        if (tooLong) {
            await handleGenerationFailureWithRetry(
                db,
                pushFn,
                now,
                row,
                piece,
                `Source clip "${tooLong.filename || 'video'}" exceeds the 3-minute (180s) AI Video cap.`,
                { isQuota: false, retryable: false }
            );
            return { queued: false, quotaPaused: false, deferredConcurrency: false };
        }
    }

    let billingSnapshot: { planId: string; planTier: string } | undefined;
    try {
        const bStatus: any = await SocialBillingService.getBillingStatus(row.userId, undefined, { skipPendingVerify: true }).catch(() => null);
        const effPlanId = bStatus?.planId || (bStatus?.isTrial ? 'trial' : null);
        if (effPlanId) {
            const pidStr = String(effPlanId);
            const tier =
                pidStr === 'pro_1500'
                    ? 'SCALE'
                    : pidStr === 'creator_1000'
                      ? 'PRO'
                      : pidStr === 'starter_500'
                        ? 'STARTER'
                        : pidStr.toUpperCase();
            billingSnapshot = {
                planId: pidStr,
                planTier: tier,
            };
        }
    } catch {
        // Optional lookup when unit test mocks omit SocialBillingService
    }
    let editingStyle = null;
    if (row.styleId) {
        editingStyle = await resolveEditingStyleForJob({
            userId: row.userId,
            projectId: row.projectId || null,
            styleId: row.styleId,
        }).catch(() => null);
    }

    let capsuleMeta: Record<string, unknown> | null = null;
    if (editingStyle && typeof db.videoAgentTemplateCapsule?.findUnique === 'function') {
        const capRow = await db.videoAgentTemplateCapsule
            .findUnique({
                where: {
                    userId_projectId_templateId: {
                        userId: row.userId,
                        projectId: scopedProjectId,
                        templateId: editingStyle.id,
                    },
                },
            })
            .catch(() => null);
        capsuleMeta = capRow
            ? {
                  templateId: editingStyle.id,
                  hasCapsule: Number(capRow.renderCount || 0) > 0,
                  capsuleR2Key: String(capRow.capsuleR2Key || ''),
                  capsuleSha256: String(capRow.capsuleSha256 || ''),
                  renderCount: Number(capRow.renderCount || 0),
                  learnedSummaryMd: capRow.learnedSummaryMd ? String(capRow.learnedSummaryMd) : '',
              }
            : {
                  templateId: editingStyle.id,
                  hasCapsule: false,
                  renderCount: 0,
              };
    }

    const prodCfg = asObj(row.productionConfig);
    const decideTools = deps.decideToolsFn ?? decideToolsForVideoJob;
    const rawRenderMode = String(editingStyle?.renderMode || prodCfg.renderMode || (prodCfg.studioType === '3d' ? '3d' : '2d')).toLowerCase();
    const renderMode: 'normal' | '2d' | '3d' =
        rawRenderMode === 'normal' || rawRenderMode === '3d' || rawRenderMode === '2d' ? rawRenderMode : '2d';
    const effectiveUseBrandIdentity =
        typeof prodCfg.useBrandIdentity === 'boolean'
            ? prodCfg.useBrandIdentity
            : (editingStyle ? editingStyle.useBrandIdentity : true);
    const effectiveUpscaleQuality =
        prodCfg.upscaleQuality === 'uhd_2k' || prodCfg.upscaleQuality === 'hd_1080'
            ? String(prodCfg.upscaleQuality)
            : (editingStyle?.upscaleQuality || 'hd_1080');
    const effectiveEnhanceMedia =
        typeof prodCfg.enhanceMedia === 'boolean'
            ? prodCfg.enhanceMedia
            : (editingStyle ? editingStyle.enhanceMedia : true);
    const effectiveDenoiseVoice =
        typeof prodCfg.denoiseVoice === 'boolean'
            ? prodCfg.denoiseVoice
            : (editingStyle ? editingStyle.denoiseVoice : true);
    const effectiveEnhanceBeauty =
        typeof prodCfg.enhanceBeauty === 'boolean'
            ? prodCfg.enhanceBeauty
            : (editingStyle ? editingStyle.enhanceBeauty : true);
    const effectiveStabilizeVolume =
        typeof prodCfg.stabilizeVolume === 'boolean'
            ? prodCfg.stabilizeVolume
            : (editingStyle ? editingStyle.stabilizeVolume : true);
    const effectiveStabilizeVideo =
        inputMode === 'video' &&
        (typeof prodCfg.stabilizeVideo === 'boolean'
            ? prodCfg.stabilizeVideo
            : (editingStyle ? editingStyle.stabilizeVideo : false));
    const effectiveUseStockImages =
        typeof prodCfg.useStockImages === 'boolean' ? prodCfg.useStockImages : editingStyle?.useStockImages === true;
    const effectiveUseBgm =
        typeof prodCfg.useBackgroundMusic === 'boolean'
            ? prodCfg.useBackgroundMusic
            : editingStyle?.useBackgroundMusic === true;
    const effectiveUseSfx =
        typeof prodCfg.useSoundEffects === 'boolean' ? prodCfg.useSoundEffects : editingStyle?.useSoundEffects === true;
    const effectiveUseVfx =
        typeof prodCfg.useVideoEffects === 'boolean' ? prodCfg.useVideoEffects : editingStyle?.useVideoEffects === true;
    const prodOverrides =
        prodCfg.toolOverridesJson && typeof prodCfg.toolOverridesJson === 'object'
            ? (prodCfg.toolOverridesJson as Record<string, unknown>)
            : prodCfg.toolOverrides && typeof prodCfg.toolOverrides === 'object'
              ? (prodCfg.toolOverrides as Record<string, unknown>)
              : null;
    const styleOverrides =
        editingStyle?.toolOverridesJson && Object.keys(editingStyle.toolOverridesJson).length > 0
            ? editingStyle.toolOverridesJson
            : null;
    const mergedOverrides = styleOverrides || prodOverrides ? { ...(styleOverrides || {}), ...(prodOverrides || {}) } : null;

    // Enforce plan entitlements & monthly render quota when not running under unit-test deps.db mocks
    let reservedCycleKey = '';
    let didReserveQuota = false;
    const effectiveDurationSec = Number(row.durationSec || editingStyle?.preferredDurationSec || 60);
    if (!deps.db) {
        try {
            const bStatus: any = await SocialBillingService.getBillingStatus(row.userId, undefined, { skipPendingVerify: true }).catch(() => null);
            const ent = await resolveEntitlementSnapshotForUser(row.userId, bStatus, db);
            if (!hasPlanFeature(ent.planId, 'auto_post')) {
                await handleGenerationFailureWithRetry(
                    db,
                    pushFn,
                    now,
                    row,
                    piece,
                    `Auto-Posting requires Creator or Pro plan (current: ${ent.planName}).`,
                    { isQuota: false, retryable: false }
                );
                return { queued: false, quotaPaused: false, deferredConcurrency: false };
            }
            const fakeReq = { user: { id: row.userId }, __planEntitlements: ent } as any;
            const resQuota = await reserveVideoRenderQuota(fakeReq, {
                is3d: renderMode === '3d',
                durationSec: effectiveDurationSec,
                db,
            });
            didReserveQuota = resQuota.reserved;
            reservedCycleKey = resQuota.cycleKey;
        } catch (err: any) {
            if (err instanceof PlanFeatureLockedError || err?.code?.startsWith?.('PLAN_')) {
                await handleGenerationFailureWithRetry(
                    db,
                    pushFn,
                    now,
                    row,
                    piece,
                    err.message || 'Plan limit or feature lock reached for scheduled AI Auto Post.',
                    { isQuota: false, retryable: false }
                );
                return { queued: false, quotaPaused: false, deferredConcurrency: false };
            }
        }
    }

    const toolPlan = await decideTools({
        prompt,
        inputMode,
        renderMode,
        stylePreset: editingStyle ? editingStyle.name : undefined,
        clipCount: sourceAssetUrls.length,
        useStockImages: effectiveUseStockImages,
        useBackgroundMusic: effectiveUseBgm,
        useSoundEffects: effectiveUseSfx,
        useVideoEffects: effectiveUseVfx,
        enhanceMedia: effectiveEnhanceMedia,
        voiceMode: row.voiceMode || editingStyle?.preferredVoiceMode || 'ai_voice',
        hasSpeakingCharacter: Boolean(editingStyle?.linkedCharacterId && inputMode !== 'video'),
        allow3D: renderMode === '3d',
        hasCapsule: Boolean(capsuleMeta?.hasCapsule),
        toolOverrides: mergedOverrides,
    });

    const resolvedSkills = await resolveSkillsForJob({
        userId: row.userId,
        projectId: row.projectId || null,
        skillIds: Array.isArray(row.skillIds) && row.skillIds.length > 0
            ? row.skillIds
            : (editingStyle?.defaultSkillIds || []),
        prompt,
        renderMode,
        extraSkillSlugs: toolPlan.skillSlugs,
        omitBuiltInBody: true,
    });

    let job: any;
    try {
        job = await createJob({
            userId: row.userId,
            provider,
            prompt,
            projectId: row.projectId || null,
            calendarPieceId: piece.id,
            styleId: editingStyle ? editingStyle.id : null,
            instructions: {
                inputMode,
                renderMode,
                aspectRatio:
                    row.aspectRatio ||
                    (inputMode === 'video' && editingStyle?.isOfficial ? 'original' : editingStyle?.preferredAspectRatio) ||
                    (inputMode === 'video' ? 'original' : '9:16'),
                durationSec: effectiveDurationSec,
                voiceMode: inputMode === 'video' ? 'original_audio' : (row.voiceMode || editingStyle?.preferredVoiceMode || 'ai_voice'),
                voiceId: row.voiceId || editingStyle?.preferredVoiceId || 'auto',
                useBrandIdentity: effectiveUseBrandIdentity,
                upscaleQuality: effectiveUpscaleQuality,
                enhanceMedia: effectiveEnhanceMedia,
                denoiseVoice: effectiveDenoiseVoice,
                enhanceBeauty: effectiveEnhanceBeauty,
                stabilizeVolume: effectiveStabilizeVolume,
                stabilizeVideo: effectiveStabilizeVideo,
                useStockImages: effectiveUseStockImages,
                useBackgroundMusic: effectiveUseBgm,
                useSoundEffects: effectiveUseSfx,
                useVideoEffects: effectiveUseVfx,
                ...(mergedOverrides ? { toolOverrides: mergedOverrides } : {}),
                selectedSkills: resolvedSkills,
                toolPlan,
                ...(capsuleMeta ? { capsuleMeta } : {}),
                ...(editingStyle ? { editingStyle, style: editingStyle.name } : {}),
                ...(billingSnapshot ? { billingSnapshot } : {}),
                autoCalendarPost: true,
            },
            sourceAssetUrls,
        });
    } catch (err) {
        if (didReserveQuota && reservedCycleKey) {
            await releaseVideoRenderQuotaOnSetupFailure(row.userId, reservedCycleKey);
        }
        throw err;
    }

    await db.videoCalendarAutomation.update({
        where: { id: row.id },
        data: {
            status: 'RENDERING',
            generationStatus: 'Rendering',
            renderJobId: job.id,
            pieceUpdatedAt: piece.updatedAt || now,
            assetsPayload: {
                ...asObj(row.assetsPayload),
                sourceDigest: computePieceContentDigest(piece),
            },
            lastError: null,
        },
    });
    return { queued: true, quotaPaused: false, deferredConcurrency: false };
}

/**
 * Decoupled Background Content Production Engine (Part E):
 * - Auto-recovers PAUSED_QUOTA rows when provider reset window passes or fresh ID is linked
 * - Reconciles edits made to scheduled CalendarContentPiece items
 * - Produces up to 30 days ahead sorted by earliest scheduledPostAt ASC, then priorityOrder ASC (Text -> Carousel -> Video)
 * - Immediately saves finished Text, Carousel, and Video assets before scheduled posting time
 */
export async function producePendingCalendarItems(deps: CalendarEngineDeps = {}) {
    const db = deps.db ?? (prisma as any);
    const now = deps.now ? deps.now() : new Date();
    const pushFn = deps.pushFn;
    const checkBilling =
        deps.checkBillingFn ??
        (deps.db ? async () => ({ canAccess: true }) : (uid: string) => SocialBillingService.checkAccess(uid));
    const billingCache = new Map<string, { canAccess: boolean; message?: string }>();

    const stats = {
        recoveredQuota: 0,
        reconciledEdits: 0,
        producedText: 0,
        producedCarousel: 0,
        queuedVideo: 0,
        quotaPaused: 0,
        billingPaused: 0,
        deferredConcurrency: 0,
        errors: 0,
    };

    // 1. Recover PAUSED_QUOTA automations whose retry backoff elapsed and provider is ready (max 3 attempts)
    const pausedQuotaRows: any[] = await db.videoCalendarAutomation
        .findMany({
            where: { enabled: true, status: 'PAUSED_QUOTA' },
            include: { calendarPiece: true },
            take: 30,
        })
        .catch(() => []);

    for (const row of pausedQuotaRows) {
        const retries = Number(row.generationRetryCount || 0);
        if (retries >= MAX_GENERATION_RETRIES) {
            await handleGenerationFailureWithRetry(
                db,
                pushFn,
                now,
                row,
                row.calendarPiece,
                row.lastError || 'AI credits remained exhausted after 3 retries.',
                { isQuota: true, retryable: false }
            );
            continue;
        }
        const provider = row.provider || 'ANTIGRAVITY';
        const rowProjectId = String(row.projectId || '').trim();
        const acc = await db.userVideoAgentAccount
            .findFirst({ where: { userId: row.userId, projectId: rowProjectId, provider, status: 'CONNECTED' } })
            .catch(() => null);
        if (acc && !getAccountQuotaStatus(acc, now).quotaExhausted) {
            await db.videoCalendarAutomation.update({
                where: { id: row.id },
                data: { status: 'SCHEDULED', generationStatus: 'Queued', lastError: null },
            });
            stats.recoveredQuota++;
        } else if (retries > 0 && (!row.triggerAt || new Date(row.triggerAt).getTime() <= now.getTime())) {
            await handleGenerationFailureWithRetry(
                db,
                pushFn,
                now,
                row,
                row.calendarPiece,
                row.lastError || `${provider} credits still exhausted.`,
                { isQuota: true, retryable: true }
            );
        }
    }

    // 2. Reconcile genuine user copy edits on future READY items (never re-queue system finalVideoUrl/status writes)
    const futureReadyRows: any[] = await db.videoCalendarAutomation
        .findMany({
            where: {
                enabled: true,
                status: { in: ['READY_TO_POST', 'READY_DELAYED_APPROVAL'] },
                scheduledPostAt: { gt: now },
            },
            include: { calendarPiece: true },
            take: 30,
        })
        .catch(() => []);

    for (const row of futureReadyRows) {
        if (!row.calendarPiece || !row.pieceUpdatedAt) continue;
        const pieceMod = new Date(row.calendarPiece.updatedAt).getTime();
        const snapMod = new Date(row.pieceUpdatedAt).getTime();
        if (pieceMod <= snapMod + 1000) continue;

        const payloadObj = asObj(row.assetsPayload);
        const currentDigest = computePieceContentDigest(row.calendarPiece);
        const priorDigest = typeof payloadObj.sourceDigest === 'string' ? payloadObj.sourceDigest : '';
        const isUnchangedCopy = Boolean(priorDigest && priorDigest === currentDigest);

        // Also guard legacy rows that already produced the piece's finalVideoUrl / active renderJobId
        const isLegacySystemBump =
            !priorDigest &&
            Boolean(
                row.renderJobId ||
                    (row.calendarPiece.finalVideoUrl &&
                        Array.isArray(payloadObj.mediaUrls) &&
                        payloadObj.mediaUrls.includes(row.calendarPiece.finalVideoUrl))
            );

        if (isUnchangedCopy || isLegacySystemBump) {
            await db.videoCalendarAutomation.update({
                where: { id: row.id },
                data: {
                    pieceUpdatedAt: row.calendarPiece.updatedAt,
                    assetsPayload: {
                        ...payloadObj,
                        sourceDigest: currentDigest,
                    },
                },
            });
            continue;
        }

        // Strict "Create Once, Edit Only (Unless Deleted)":
        // Never duplicate an already-produced video when future copy changes without explicit delete/revise.
        const kind = normalizeCalendarContentType(row.contentType || row.calendarPiece.contentType);
        if (kind === 'video' && (row.renderJobId || row.calendarPiece.finalVideoUrl)) {
            await db.videoCalendarAutomation.update({
                where: { id: row.id },
                data: {
                    pieceUpdatedAt: row.calendarPiece.updatedAt,
                    assetsPayload: {
                        ...payloadObj,
                        sourceDigest: currentDigest,
                    },
                },
            });
            continue;
        }

        await db.videoCalendarAutomation.update({
            where: { id: row.id },
            data: {
                status: 'SCHEDULED',
                generationStatus: 'Queued',
                publishingStatus: 'Not Scheduled',
                pieceUpdatedAt: row.calendarPiece.updatedAt,
                assetsPayload: { sourceDigest: currentDigest },
                lastError: null,
            },
        });
        stats.reconciledEdits++;
    }

    // 3. Produce pending items up to 30 days ahead sorted by earliest date then Text -> Carousel -> Video
    const horizon = new Date(now.getTime() + LOOKAHEAD_DAYS * 86_400_000);
    const pendingRows: any[] = await db.videoCalendarAutomation.findMany({
        where: {
            enabled: true,
            status: 'SCHEDULED',
            triggerAt: { lte: horizon },
            scheduledPostAt: {
                lte: horizon,
                gte: new Date(now.getTime() - 24 * 3600_000),
            },
        },
        include: { calendarPiece: true },
        orderBy: [{ scheduledPostAt: 'asc' }, { priorityOrder: 'asc' }, { createdAt: 'asc' }],
        take: 20,
    });

    for (const row of pendingRows) {
        // Respect backoff triggerAt for retried generation jobs that failed transiently
        const retryWait = Number(row.generationRetryCount || 0) > 0 && row.triggerAt && new Date(row.triggerAt).getTime() > now.getTime();
        if (retryWait) continue;

        const piece = row.calendarPiece;
        if (!piece) continue;

        let access = billingCache.get(row.userId);
        if (!access) {
            access = await checkBilling(row.userId).catch(() => ({ canAccess: true }));
            billingCache.set(row.userId, access);
        }
        if (!access.canAccess) {
            await db.videoCalendarAutomation.update({
                where: { id: row.id },
                data: {
                    status: 'PAUSED_BILLING',
                    generationStatus: 'Pending',
                    publishingStatus: 'Needs Attention',
                    lastError: access.message || 'Active creator subscription or pass required.',
                },
            });
            stats.billingPaused++;
            continue;
        }

        // Verify connected target accounts before burning AI compute
        const accountIdsMap = asObj(row.socialAccountIds);
        const accIds = Object.values(accountIdsMap).map(String).filter(Boolean);
        const activeAccounts: any[] = accIds.length
            ? await db.socialAccount
                  .findMany({
                      where: { id: { in: accIds }, userId: row.userId, isActive: true, reauthRequired: false },
                      select: { id: true },
                  })
                  .catch(() => [])
            : [];
        if (activeAccounts.length === 0) {
            await db.videoCalendarAutomation.update({
                where: { id: row.id },
                data: {
                    status: 'PAUSED_ACCOUNT',
                    generationStatus: 'Pending',
                    publishingStatus: 'Needs Attention',
                    lastError: 'Target social account disconnected or requires re-authentication.',
                },
            });
            await writeNotification(db, pushFn, {
                userId: row.userId,
                projectId: row.projectId ?? null,
                type: 'auto_post_failed',
                title: 'AI Auto Post paused — account disconnected',
                message: `Reconnect your social account so "${piece.headline || 'Scheduled item'}" can publish cleanly.`,
            });
            continue;
        }

        // Atomic claim so overlapping ticks never double-produce
        const claim = await db.videoCalendarAutomation.updateMany({
            where: { id: row.id, status: 'SCHEDULED' },
            data: { status: 'PRODUCING', generationStatus: 'Generating', pieceUpdatedAt: piece.updatedAt || now },
        });
        if (!claim || Number(claim.count || 0) === 0) continue;

        const kind = normalizeCalendarContentType(row.contentType || piece.contentType);
        try {
            if (kind === 'video') {
                const outcome = await queueVideoAutomationRender(row, piece, deps);
                if (outcome.queued) stats.queuedVideo++;
                else if (outcome.quotaPaused) stats.quotaPaused++;
                else if (outcome.deferredConcurrency) {
                    await db.videoCalendarAutomation.update({
                        where: { id: row.id },
                        data: { status: 'SCHEDULED', generationStatus: 'Queued' },
                    });
                    stats.deferredConcurrency++;
                }
            } else {
                await produceNonVideoAutomation(row, piece, deps);
                if (kind === 'carousel') stats.producedCarousel++;
                else stats.producedText++;
            }
        } catch (err: any) {
            stats.errors++;
            const msg = String(err?.message || err);
            await handleGenerationFailureWithRetry(db, pushFn, now, row, piece, msg, {
                retryable: !msg.startsWith('VALIDATION_FAILED:'),
            });
        }
    }

    return stats;
}

/** Called immediately when worker completes or pauses a calendar video render job. */
export async function handleCalendarVideoOutcome(
    job: {
        id: string;
        userId: string;
        projectId?: string | null;
        status: string;
        errorCode?: string | null;
        errorMessage?: string | null;
        outputVideoUrl?: string | null;
        outputThumbnailUrl?: string | null;
        calendarPieceId?: string | null;
    },
    deps: CalendarEngineDeps = {}
): Promise<{ automationId: string; postId: string } | null> {
    if (!job.calendarPieceId) return null;
    const db = deps.db ?? (prisma as any);
    const now = deps.now ? deps.now() : new Date();
    const pushFn = deps.pushFn;

    const automation = await db.videoCalendarAutomation.findFirst({
        where: { calendarPieceId: job.calendarPieceId, userId: job.userId, enabled: true },
        include: { calendarPiece: true },
    });
    if (!automation || !automation.calendarPiece) return null;

    if (job.status === 'FAILED') {
        const isQuota = job.errorCode === 'AGENT_QUOTA_REACHED';
        const errMsg = job.errorMessage || (isQuota ? 'AI credits exhausted.' : 'Video render failed.');
        await handleGenerationFailureWithRetry(db, pushFn, now, automation, automation.calendarPiece, errMsg, {
            isQuota,
            retryable: true,
        });
        return null;
    }

    if (job.status !== 'COMPLETED' || !job.outputVideoUrl) return null;

    const copy = buildFallbackPostCopy(automation.calendarPiece);
    const postId = await upsertScheduledSocialPost({
        db,
        automation,
        piece: automation.calendarPiece,
        title: copy.title,
        caption: copy.caption,
        mediaUrls: [job.outputVideoUrl],
        thumbnailUrl: job.outputThumbnailUrl || null,
        mediaType: 'video',
        extraMetadata: { renderJobId: job.id },
    });

    const updatedPiece = await db.calendarContentPiece
        .update({
            where: { id: automation.calendarPieceId },
            data: {
                finalVideoUrl: job.outputVideoUrl,
                thumbnailUrl: job.outputThumbnailUrl || undefined,
                status: 'ready',
            },
        })
        .catch(() => null);

    const postDue = new Date(automation.scheduledPostAt).getTime() <= now.getTime();
    const holdDelayed = postDue && automation.delayedPolicy === 'notify_hold';
    const syncedPieceUpdatedAt = updatedPiece?.updatedAt || automation.calendarPiece.updatedAt || now;
    const sourceDigest = computePieceContentDigest(updatedPiece || automation.calendarPiece);

    await db.videoCalendarAutomation.update({
        where: { id: automation.id },
        data: {
            renderJobId: job.id,
            socialPostId: postId,
            pieceUpdatedAt: syncedPieceUpdatedAt,
            status: holdDelayed ? 'READY_DELAYED_APPROVAL' : 'READY_TO_POST',
            generationStatus: 'Ready',
            publishingStatus: holdDelayed ? 'Needs Attention' : 'Scheduled',
            assetsPayload: {
                title: copy.title,
                caption: copy.caption,
                mediaUrls: [job.outputVideoUrl],
                thumbnailUrl: job.outputThumbnailUrl || null,
                sourceDigest,
                producedAt: now.toISOString(),
            },
            lastError: null,
        },
    });

    await writeNotification(db, pushFn, {
        userId: job.userId,
        projectId: automation.projectId ?? job.projectId ?? null,
        type: holdDelayed ? 'auto_post_delayed_ready' : 'auto_post_ready',
        title: holdDelayed ? 'Delayed AI video is ready to publish' : 'AI video ready & saved for schedule',
        message: holdDelayed
            ? `"${copy.title}" finished after its scheduled slot. Review and tap Publish when ready.`
            : `"${copy.title}" finished early and is queued to auto-post at ${automation.postingTime} (${automation.timezone}).`,
        link: `/posts/${postId}`,
        pushData: { jobId: job.id, postId },
    });

    return { automationId: automation.id, postId };
}

/**
 * Scheduled Publishing Engine (Part F):
 * - Publishes due READY_TO_POST items cleanly at exact scheduled time with idempotency & duplicate-post guards
 * - Handles missed-deadline overruns honestly via DELAYED status & one-time push notification
 */
export async function publishDueCalendarPosts(deps: CalendarEngineDeps = {}) {
    const db = deps.db ?? (prisma as any);
    const now = deps.now ? deps.now() : new Date();
    const pushFn = deps.pushFn;
    const publishFn = deps.publishFn ?? ((postId, opts) => PublishDispatcher.publishPost(postId, opts));

    const summary = {
        published: 0,
        retried: 0,
        delayed: 0,
        failed: 0,
    };

    // 1. Flag delayed overruns where scheduled time arrived before production completed
    const overrunRows: any[] = await db.videoCalendarAutomation
        .findMany({
            where: {
                enabled: true,
                status: { in: ['SCHEDULED', 'PRODUCING', 'RENDERING', 'PAUSED_QUOTA'] },
                scheduledPostAt: { lte: now },
                delayedNotifiedAt: null,
            },
            include: { calendarPiece: { select: { headline: true } } },
            take: 25,
        })
        .catch(() => []);

    for (const row of overrunRows) {
        const nextStatus = row.status === 'SCHEDULED' ? 'DELAYED' : row.status;
        await db.videoCalendarAutomation.update({
            where: { id: row.id },
            data: {
                status: nextStatus,
                publishingStatus: 'Needs Attention',
                delayedNotifiedAt: now,
                lastError: 'Content production was still in progress at the scheduled publish time.',
            },
        });
        await writeNotification(db, pushFn, {
            userId: row.userId,
            projectId: row.projectId ?? null,
            type: 'auto_post_delayed',
            title: 'Scheduled post delayed',
            message: `"${row.calendarPiece?.headline || 'Scheduled item'}" was still finishing at ${row.postingTime}. You will be notified as soon as it is ready.`,
        });
        summary.delayed++;
    }

    // 2. Dispatch due READY_TO_POST items respecting retry backoff
    const dueReady: any[] = await db.videoCalendarAutomation
        .findMany({
            where: {
                enabled: true,
                status: 'READY_TO_POST',
                scheduledPostAt: { lte: now },
                triggerAt: { lte: now },
                socialPostId: { not: null },
            },
            include: { calendarPiece: { select: { headline: true } } },
            orderBy: [{ scheduledPostAt: 'asc' }, { priorityOrder: 'asc' }],
            take: 15,
        })
        .catch(() => []);

    for (const row of dueReady) {
        // Atomic lease guard to prevent concurrent dispatchers from publishing the same item twice
        const claim = await db.videoCalendarAutomation.updateMany({
            where: { id: row.id, status: 'READY_TO_POST' },
            data: { status: 'PUBLISHING', publishingStatus: 'Publishing', publishAttemptCount: { increment: 1 } },
        });
        if (!claim || Number(claim.count || 0) === 0) continue;

        try {
            if (row.projectId) {
                try {
                    await assertProjectActiveForBilling(db, row.userId, row.projectId);
                } catch (billErr: any) {
                    if (billErr instanceof ProjectPausedBillingError || billErr?.code === 'PROJECT_PAUSED_BILLING') {
                        await db.videoCalendarAutomation.update({
                            where: { id: row.id },
                            data: {
                                status: 'READY_TO_POST',
                                publishingStatus: 'Paused (Billing)',
                                lastError: billErr.message,
                            },
                        });
                        continue;
                    }
                    throw billErr;
                }
            }
            // Duplicate-publish guard against underlying SocialPost
            const post = await db.socialPost
                .findUnique({ where: { id: row.socialPostId }, select: { status: true, title: true } })
                .catch(() => null);
            if (post && post.status === 'published') {
                await db.videoCalendarAutomation.update({
                    where: { id: row.id },
                    data: { status: 'POSTED', publishingStatus: 'Published', actualPublishedAt: now, lastError: null },
                });
                summary.published++;
                continue;
            }

            const result = await publishFn(row.socialPostId, {
                userId: row.userId,
                trigger: 'scheduler',
                onlyRetryable: false,
            });

            if (result.status === 'published') {
                await db.videoCalendarAutomation.update({
                    where: { id: row.id },
                    data: { status: 'POSTED', publishingStatus: 'Published', actualPublishedAt: now, lastError: null },
                });
                if (row.calendarPieceId) {
                    await db.calendarContentPiece
                        .update({ where: { id: row.calendarPieceId }, data: { status: 'published' } })
                        .catch(() => {});
                }
                const links = Object.keys(result.publishedLinks || {});
                await writeNotification(db, pushFn, {
                    userId: row.userId,
                    projectId: row.projectId ?? null,
                    type: 'auto_post_published',
                    title: 'Auto-posted live!',
                    message: `"${post?.title || row.calendarPiece?.headline || 'Your content'}" is live${links.length ? ` on ${links.join(', ')}` : ''}.`,
                    link: `/posts/${row.socialPostId}`,
                    pushData: { postId: row.socialPostId },
                });
                summary.published++;
            } else if (result.status === 'partially_published') {
                const errStr = result.errors ? JSON.stringify(result.errors) : result.message;
                await db.videoCalendarAutomation.update({
                    where: { id: row.id },
                    data: { status: 'PARTIAL_POSTED', publishingStatus: 'Needs Attention', lastError: String(errStr || '').slice(0, 800) },
                });
                summary.failed++;
            } else {
                const hasRetryable = Array.isArray(result.variants) && result.variants.some((v: any) => v.retryable);
                const attempts = Number(row.publishAttemptCount || 0) + 1;
                if (hasRetryable && attempts < MAX_PUBLISH_RETRIES) {
                    const backoffMin = RETRY_BACKOFF_MINUTES[Math.min(attempts - 1, RETRY_BACKOFF_MINUTES.length - 1)];
                    await db.videoCalendarAutomation.update({
                        where: { id: row.id },
                        data: {
                            status: 'READY_TO_POST',
                            publishingStatus: 'Scheduled',
                            triggerAt: new Date(now.getTime() + backoffMin * 60_000),
                            lastError: String(result.message || 'Retrying publish...').slice(0, 800),
                        },
                    });
                    summary.retried++;
                } else {
                    await db.videoCalendarAutomation.update({
                        where: { id: row.id },
                        data: { status: 'FAILED', publishingStatus: 'Failed', lastError: String(result.message || 'Publishing failed.').slice(0, 800) },
                    });
                    await writeNotification(db, pushFn, {
                        userId: row.userId,
                        projectId: row.projectId ?? null,
                        type: 'auto_post_failed',
                        title: 'Scheduled auto-post failed',
                        message: String(result.message || 'Could not publish scheduled post.'),
                        link: `/posts/${row.socialPostId}`,
                    });
                    summary.failed++;
                }
            }
        } catch (err: any) {
            const errMsg = String(err?.message || err || 'Could not publish scheduled post.');
            await db.videoCalendarAutomation.update({
                where: { id: row.id },
                data: { status: 'FAILED', publishingStatus: 'Failed', lastError: errMsg.slice(0, 800) },
            });
            await writeNotification(db, pushFn, {
                userId: row.userId,
                projectId: row.projectId ?? null,
                type: 'auto_post_failed',
                title: 'Scheduled auto-post failed',
                message: errMsg.slice(0, 500),
                link: row.socialPostId ? `/posts/${row.socialPostId}` : '/posts',
            }).catch(() => {});
            summary.failed++;
        }
    }

    return summary;
}

export async function approveDelayedAutomation(params: { userId: string; automationId: string }, deps: CalendarEngineDeps = {}) {
    const db = deps.db ?? (prisma as any);
    const now = deps.now ? deps.now() : new Date();
    const row = await db.videoCalendarAutomation.findFirst({
        where: { id: params.automationId, userId: params.userId },
    });
    if (!row) {
        throw new VideoAgentError(404, 'AUTOMATION_NOT_FOUND', 'Calendar automation not found.');
    }
    if (row.status !== 'READY_DELAYED_APPROVAL' && row.status !== 'READY_TO_POST') {
        throw new VideoAgentError(409, 'NOT_READY', 'Delayed item is not ready to publish yet.');
    }
    await db.videoCalendarAutomation.update({
        where: { id: row.id },
        data: { status: 'READY_TO_POST', triggerAt: now, scheduledPostAt: now },
    });
    return publishDueCalendarPosts(deps);
}

/** Immediate manual trigger for one piece (Text / Carousel / Video) with strict single-flight claim. */
export async function triggerCalendarAutomationNow(
    params: { userId: string; automationId: string },
    deps: CalendarEngineDeps = {}
) {
    const db = deps.db ?? (prisma as any);
    const now = deps.now ? deps.now() : new Date();
    const row = await db.videoCalendarAutomation.findFirst({
        where: { id: params.automationId, userId: params.userId },
        include: { calendarPiece: true },
    });
    if (!row || !row.calendarPiece) {
        throw new VideoAgentError(404, 'AUTOMATION_NOT_FOUND', 'Calendar automation not found.');
    }
    if (['PRODUCING', 'RENDERING'].includes(String(row.status))) {
        throw new VideoAgentError(409, 'AUTOMATION_ALREADY_RUNNING', 'This calendar item is already generating.');
    }
    const kind = normalizeCalendarContentType(row.contentType || row.calendarPiece.contentType);
    if (kind === 'video' && (row.renderJobId || row.calendarPiece.finalVideoUrl) && ['READY_TO_POST', 'READY_DELAYED_APPROVAL', 'POSTED'].includes(String(row.status))) {
        throw new VideoAgentError(
            409,
            'VIDEO_ALREADY_EXISTS',
            'A video is already created for this calendar item. Edit the existing video or delete it first to recreate.'
        );
    }

    const claim = await db.videoCalendarAutomation.updateMany({
        where: {
            id: row.id,
            status: { in: ['SCHEDULED', 'FAILED', 'SKIPPED', 'PAUSED_QUOTA', 'PAUSED_ACCOUNT', 'PAUSED_BILLING'] },
        },
        data: { status: 'PRODUCING', generationStatus: 'Generating', pieceUpdatedAt: row.calendarPiece.updatedAt || now, lastError: null },
    });
    if (!claim || Number(claim.count || 0) === 0) {
        throw new VideoAgentError(409, 'AUTOMATION_BUSY_OR_DONE', 'This calendar item is already active or completed.');
    }

    if (kind === 'video') {
        const res = await queueVideoAutomationRender(row, row.calendarPiece, deps);
        return { kind, ...res };
    }
    await produceNonVideoAutomation(row, row.calendarPiece, deps);
    return { kind, produced: true };
}

/** User-initiated Retry for a failed, skipped, or paused calendar automation item. */
export async function retryCalendarAutomation(
    params: { userId: string; automationId: string },
    deps: CalendarEngineDeps = {}
) {
    const db = deps.db ?? (prisma as any);
    const now = deps.now ? deps.now() : new Date();
    const row = await db.videoCalendarAutomation.findFirst({
        where: { id: params.automationId, userId: params.userId },
        include: { calendarPiece: true },
    });
    if (!row || !row.calendarPiece) {
        throw new VideoAgentError(404, 'AUTOMATION_NOT_FOUND', 'Calendar automation not found.');
    }
    if (['PRODUCING', 'RENDERING'].includes(String(row.status))) {
        throw new VideoAgentError(409, 'AUTOMATION_ALREADY_RUNNING', 'This calendar item is already rendering.');
    }
    const kind = normalizeCalendarContentType(row.contentType || row.calendarPiece.contentType);
    if (kind === 'video' && typeof db.videoRenderJob?.findFirst === 'function') {
        const completedJob = await db.videoRenderJob
            .findFirst({
                where: {
                    userId: params.userId,
                    calendarPieceId: row.calendarPieceId,
                    status: 'COMPLETED',
                },
                select: { id: true },
            })
            .catch(() => null);
        if (completedJob) {
            throw new VideoAgentError(
                409,
                'VIDEO_ALREADY_EXISTS',
                'A video already exists for this calendar item. Edit the existing video or delete it first to recreate.',
                { existingJobId: completedJob.id }
            );
        }
    }

    await db.videoCalendarAutomation.update({
        where: { id: row.id },
        data: {
            enabled: true,
            status: 'SCHEDULED',
            generationStatus: 'Queued',
            publishingStatus: 'Not Scheduled',
            generationRetryCount: 0,
            triggerAt: now,
            lastError: null,
        },
    });
    if (typeof db.calendarContentPiece?.update === 'function') {
        await db.calendarContentPiece
            .update({ where: { id: row.calendarPieceId }, data: { status: 'planned' } })
            .catch(() => {});
    }

    const freshRow = await db.videoCalendarAutomation.findFirst({
        where: { id: row.id, userId: params.userId },
        include: { calendarPiece: true },
    });
    if (kind === 'video') {
        const claimed = await db.videoCalendarAutomation.updateMany({
            where: { id: row.id, status: 'SCHEDULED' },
            data: { status: 'PRODUCING', generationStatus: 'Generating', pieceUpdatedAt: row.calendarPiece.updatedAt || now },
        });
        if (claimed && Number(claimed.count || 0) > 0) {
            const res = await queueVideoAutomationRender(freshRow || row, row.calendarPiece, deps);
            const after = await db.videoCalendarAutomation.findFirst({ where: { id: row.id } }).catch(() => null);
            return { kind, ...res, automation: after ? toPublicAutomation(after) : null };
        }
        return { kind, queued: false, automation: freshRow ? toPublicAutomation(freshRow) : null };
    }

    await produceNonVideoAutomation(freshRow || row, row.calendarPiece, deps);
    const after = await db.videoCalendarAutomation.findFirst({ where: { id: row.id } }).catch(() => null);
    return { kind, produced: true, automation: after ? toPublicAutomation(after) : null };
}

/**
 * Reconciles READY_TO_POST rows whose linked SocialPost was published or failed externally
 * (via SocialPublishScheduler or manual Retry) back onto VideoCalendarAutomation.
 */
export async function reconcileReadyToPostAutomations(deps: CalendarEngineDeps = {}) {
    const db = deps.db ?? (prisma as any);
    const pushFn = deps.pushFn;

    const readyRows: any[] = await db.videoCalendarAutomation.findMany({
        where: {
            enabled: true,
            status: 'READY_TO_POST',
            socialPostId: { not: null },
        },
        take: 40,
    });

    if (readyRows.length === 0) {
        return { reconciledPosted: 0, reconciledFailed: 0 };
    }

    const postIds = Array.from(new Set(readyRows.map((r) => String(r.socialPostId)).filter(Boolean)));
    const posts: any[] = await db.socialPost.findMany({
        where: { id: { in: postIds } },
        select: { id: true, status: true, title: true },
    });
    const postById = new Map(posts.map((p) => [String(p.id), p]));

    let reconciledPosted = 0;
    let reconciledFailed = 0;

    for (const row of readyRows) {
        const post = postById.get(String(row.socialPostId));
        if (!post) continue;

        if (post.status === 'published') {
            await db.videoCalendarAutomation.update({
                where: { id: row.id },
                data: { status: 'POSTED', publishingStatus: 'Published', actualPublishedAt: new Date(), lastError: null },
            });
            if (row.calendarPieceId) {
                await db.calendarContentPiece
                    .update({ where: { id: row.calendarPieceId }, data: { status: 'published' } })
                    .catch(() => {});
            }
            const platList = Array.isArray(row.targetPlatforms) && row.targetPlatforms.length
                ? row.targetPlatforms.map((p: string) => p.toUpperCase()).join(', ')
                : 'connected socials';
            await writeNotification(db, pushFn, {
                userId: row.userId,
                projectId: row.projectId ?? null,
                type: 'auto_post_published',
                title: 'Auto-posted live!',
                message: `"${post.title || 'Your scheduled content'}" has been posted to ${platList}.`,
                link: `/posts/${post.id}`,
                pushData: { jobId: String(row.renderJobId || ''), postId: post.id },
            });
            reconciledPosted++;
        } else if (post.status === 'failed') {
            const latestAttempt = db.socialPublishAttempt?.findFirst
                ? await db.socialPublishAttempt
                      .findFirst({
                          where: { postId: post.id },
                          orderBy: { createdAt: 'desc' },
                          select: { errorMessage: true },
                      })
                      .catch(() => null)
                : null;
            const errMsg = latestAttempt?.errorMessage || 'Publishing failed. Tap post to retry.';
            await db.videoCalendarAutomation.update({
                where: { id: row.id },
                data: { status: 'FAILED', publishingStatus: 'Failed', lastError: errMsg },
            });
            await writeNotification(db, pushFn, {
                userId: row.userId,
                projectId: row.projectId ?? null,
                type: 'auto_post_failed',
                title: 'Auto-post failed',
                message: errMsg,
                link: `/posts/${post.id}`,
                pushData: { jobId: String(row.renderJobId || ''), postId: post.id },
            });
            reconciledFailed++;
        }
    }

    return { reconciledPosted, reconciledFailed };
}

export class VideoAgentCalendarScheduler {
    private static timer: NodeJS.Timeout | null = null;
    private static running = false;

    static async tick(): Promise<{
        triggered: number;
        reconciledPosted: number;
        reconciledFailed: number;
        published: number;
    }> {
        const prod = await producePendingCalendarItems();
        const pub = await publishDueCalendarPosts();
        const rec = await reconcileReadyToPostAutomations();
        return {
            triggered: prod.producedText + prod.producedCarousel + prod.queuedVideo,
            reconciledPosted: rec.reconciledPosted,
            reconciledFailed: rec.reconciledFailed,
            published: pub.published,
        };
    }

    static start(intervalMs = 30_000): void {
        if (this.timer) return;
        const run = async () => {
            if (this.running) return;
            this.running = true;
            try {
                const res = await this.tick();
                if (res.triggered > 0 || res.reconciledPosted > 0 || res.reconciledFailed > 0 || res.published > 0) {
                    console.log(
                        `[VideoAgentCalendarScheduler] produced=${res.triggered} published=${res.published} reconciledPosted=${res.reconciledPosted} reconciledFailed=${res.reconciledFailed}`
                    );
                }
            } catch (err: any) {
                console.warn('[VideoAgentCalendarScheduler] tick error:', err?.message || err);
            } finally {
                this.running = false;
            }
        };
        setTimeout(() => void run(), 8_000);
        this.timer = setInterval(() => void run(), Math.max(10_000, intervalMs));
        console.log(`[VideoAgentCalendarScheduler] polling every ${Math.round(intervalMs / 1000)}s`);
    }

    static stop(): void {
        if (this.timer) {
            clearInterval(this.timer);
            this.timer = null;
        }
    }
}

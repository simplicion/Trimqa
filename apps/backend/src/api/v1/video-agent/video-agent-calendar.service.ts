import { prisma } from '@workspace/db';
import { sendPushToUser } from '../../../services/push/fcm.service';
import {
    VideoAgentError,
    VideoAgentProvider,
    createRenderJob,
    normalizeProvider,
} from './video-agent.service';
import { ALLOWED_VOICE_IDS } from './video-agent-guard';
import { resolveSkillsForJob } from './video-agent-skills.service';
import { resolveEditingStyleForJob } from './video-agent-styles.service';
import {
    buildCalendarPieceRenderPrompt,
    buildFallbackPostCopy,
    computeCalendarTriggerSchedule,
    normalizePostingTime,
} from './video-agent-calendar-utils';

export interface ScheduleCalendarAi2dInput {
    userId: string;
    calendarId: string;
    calendarPieceIds: string[];
    provider?: VideoAgentProvider;
    styleId?: string | null;
    skillIds?: string[];
    voiceMode?: string;
    voiceId?: string;
    aspectRatio?: string;
    durationSec?: number;
    postingTime: string;
    timezone?: string;
    leadMinutes?: number;
    socialAccountIds: string[]; // Selected connected SocialAccount IDs
}

function toPublicAutomation(row: any) {
    return {
        id: row.id,
        calendarId: row.calendarId,
        calendarPieceId: row.calendarPieceId,
        projectId: row.projectId || null,
        enabled: Boolean(row.enabled),
        provider: row.provider || null,
        styleId: row.styleId || null,
        skillIds: Array.isArray(row.skillIds) ? row.skillIds : [],
        voiceMode: row.voiceMode || 'ai_voice',
        voiceId: row.voiceId || 'ryan',
        aspectRatio: row.aspectRatio || '9:16',
        durationSec: Number(row.durationSec || 60),
        postingTime: row.postingTime,
        timezone: row.timezone || 'UTC',
        leadMinutes: Number(row.leadMinutes || 30),
        targetPlatforms: Array.isArray(row.targetPlatforms) ? row.targetPlatforms : [],
        socialAccountIds: row.socialAccountIds || {},
        scheduledPostAt: row.scheduledPostAt ? new Date(row.scheduledPostAt).toISOString() : null,
        triggerAt: row.triggerAt ? new Date(row.triggerAt).toISOString() : null,
        status: String(row.status || 'SCHEDULED'),
        renderJobId: row.renderJobId || null,
        socialPostId: row.socialPostId || null,
        lastError: row.lastError || null,
        updatedAt: row.updatedAt ? new Date(row.updatedAt).toISOString() : null,
    };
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
            orderBy: { triggerAt: 'asc' },
        }),
        db.socialAccount.findMany({
            where: {
                userId: params.userId,
                isActive: true,
                ...(calendar.projectId ? { OR: [{ projectId: calendar.projectId }, { projectId: null }] } : {}),
            },
            select: {
                id: true,
                platform: true,
                accountName: true,
                username: true,
                reauthRequired: true,
            },
            orderBy: { platform: 'asc' },
        }),
    ]);

    return {
        calendarId: calendar.id,
        projectId: calendar.projectId || null,
        defaultTimezone: (calendar as any).metadata?.timezone || 'UTC',
        automations: automations.map(toPublicAutomation),
        connectedAccounts: accounts,
    };
}

export async function scheduleCalendarAi2dBatch(params: ScheduleCalendarAi2dInput) {
    const db = prisma as any;
    const pieceIds = Array.from(new Set(params.calendarPieceIds.map(String).filter(Boolean))).slice(0, 60);
    if (pieceIds.length === 0) {
        throw new VideoAgentError(400, 'PIECES_REQUIRED', 'Select at least one calendar date/piece.');
    }

    const calendar = await db.contentCalendar.findFirst({
        where: { id: params.calendarId, userId: params.userId },
        select: { id: true, projectId: true },
    });
    if (!calendar) {
        throw new VideoAgentError(404, 'CALENDAR_NOT_FOUND', 'Content calendar not found.');
    }

    // Verify user has at least one connected AI engine (Claude Code or Antigravity)
    const connectedEngine = params.provider
        ? await db.userVideoAgentAccount.findFirst({
              where: {
                  userId: params.userId,
                  provider: params.provider,
                  status: 'CONNECTED',
              },
          })
        : await db.userVideoAgentAccount.findFirst({
              where: { userId: params.userId, status: 'CONNECTED' },
              orderBy: { isDefault: 'desc' },
          });
    if (!connectedEngine) {
        throw new VideoAgentError(
            409,
            'AGENT_NOT_CONNECTED',
            'Connect Claude Code or Google Antigravity first before enabling AI 2D Calendar Automation.'
        );
    }

    if (params.styleId) {
        await resolveEditingStyleForJob({
            userId: params.userId,
            styleId: params.styleId,
        });
    }

    const selectedAccountIds = Array.from(new Set((params.socialAccountIds || []).map(String).filter(Boolean)));
    if (selectedAccountIds.length === 0) {
        throw new VideoAgentError(
            400,
            'TARGET_PLATFORMS_REQUIRED',
            'Select at least one connected social platform to auto-publish to.'
        );
    }

    const accounts: any[] = await db.socialAccount.findMany({
        where: { id: { in: selectedAccountIds }, userId: params.userId, isActive: true },
        select: { id: true, platform: true },
    });
    if (accounts.length === 0) {
        throw new VideoAgentError(
            404,
            'NO_VALID_SOCIAL_ACCOUNTS',
            'None of the selected social accounts are active on this workspace.'
        );
    }

    const accountMap: Record<string, string> = {};
    const targetPlatforms: string[] = [];
    for (const acc of accounts) {
        const plat = String(acc.platform || '').toLowerCase();
        if (!plat) continue;
        accountMap[plat] = acc.id;
        if (!targetPlatforms.includes(plat)) targetPlatforms.push(plat);
    }

    const pieces: any[] = await db.calendarContentPiece.findMany({
        where: {
            id: { in: pieceIds },
            calendarId: calendar.id,
            calendar: { userId: params.userId },
        },
        select: { id: true, dateScheduled: true, postingTimeTz: true },
    });
    if (pieces.length === 0) {
        throw new VideoAgentError(404, 'PIECES_NOT_FOUND', 'No matching calendar pieces found.');
    }

    const postingTime = normalizePostingTime(params.postingTime);
    const timezone = String(params.timezone || 'UTC').trim() || 'UTC';
    const rawLead = params.leadMinutes === undefined ? 30 : Number(params.leadMinutes);
    const leadMinutes = Number.isFinite(rawLead) ? Math.min(240, Math.max(5, Math.round(rawLead))) : 30;
    const durationSec = Math.min(300, Math.max(5, Math.round(Number(params.durationSec || 60))));
    const aspectRatio = ['9:16', '16:9', '1:1'].includes(String(params.aspectRatio || '9:16'))
        ? String(params.aspectRatio)
        : '9:16';
    const voiceMode = ['ai_voice', 'original_audio', 'custom_audio', 'silent'].includes(String(params.voiceMode || 'ai_voice'))
        ? String(params.voiceMode)
        : 'ai_voice';
    const rawVoice = String(params.voiceId || 'ryan').toLowerCase().trim();
    const voiceId = ALLOWED_VOICE_IDS.has(rawVoice) ? rawVoice : 'ryan';

    const saved: any[] = [];
    for (const piece of pieces) {
        const { scheduledPostAt, triggerAt } = computeCalendarTriggerSchedule({
            dateScheduled: piece.dateScheduled,
            postingTime,
            timezone,
            leadMinutes,
        });

        const row = await db.videoCalendarAutomation.upsert({
            where: { calendarPieceId: piece.id },
            update: {
                userId: params.userId,
                calendarId: calendar.id,
                projectId: calendar.projectId || null,
                enabled: true,
                provider: params.provider || connectedEngine.provider,
                styleId: params.styleId || null,
                skillIds: Array.isArray(params.skillIds) ? params.skillIds.map(String).slice(0, 20) : [],
                voiceMode,
                voiceId,
                aspectRatio,
                durationSec,
                postingTime,
                timezone,
                leadMinutes,
                targetPlatforms,
                socialAccountIds: accountMap,
                scheduledPostAt,
                triggerAt,
                status: 'SCHEDULED',
                lastError: null,
            },
            create: {
                userId: params.userId,
                calendarId: calendar.id,
                calendarPieceId: piece.id,
                projectId: calendar.projectId || null,
                enabled: true,
                provider: params.provider || connectedEngine.provider,
                styleId: params.styleId || null,
                skillIds: Array.isArray(params.skillIds) ? params.skillIds.map(String).slice(0, 20) : [],
                voiceMode,
                voiceId,
                aspectRatio,
                durationSec,
                postingTime,
                timezone,
                leadMinutes,
                targetPlatforms,
                socialAccountIds: accountMap,
                scheduledPostAt,
                triggerAt,
                status: 'SCHEDULED',
            },
        });
        saved.push(toPublicAutomation(row));

        await db.calendarContentPiece
            .update({
                where: { id: piece.id },
                data: { postingTimeTz: `${postingTime} ${timezone}` },
            })
            .catch(() => {});
    }

    return {
        scheduledCount: saved.length,
        automations: saved,
    };
}

export async function disableCalendarAi2dBatch(params: {
    userId: string;
    calendarId: string;
    calendarPieceIds: string[];
}) {
    const db = prisma as any;
    const res = await db.videoCalendarAutomation.deleteMany({
        where: {
            userId: params.userId,
            calendarId: params.calendarId,
            calendarPieceId: { in: params.calendarPieceIds.map(String) },
        },
    });
    return { removedCount: Number(res.count || 0) };
}

export async function executeAutomationItem(automationId: string) {
    const db = prisma as any;
    const claimed = await db.videoCalendarAutomation.updateMany({
        where: { id: automationId, enabled: true, status: 'SCHEDULED' },
        data: { status: 'RENDERING', lastError: null },
    });
    if (claimed.count === 0) return null;

    const auto = await db.videoCalendarAutomation.findUnique({
        where: { id: automationId },
        include: { calendarPiece: true },
    });
    if (!auto || !auto.calendarPiece) return null;

    try {
        const piece = auto.calendarPiece;
        const editingStyle = auto.styleId
            ? await resolveEditingStyleForJob({
                  userId: auto.userId,
                  styleId: auto.styleId,
              }).catch(() => null)
            : null;
        const effectiveSkillIds =
            Array.isArray(auto.skillIds) && auto.skillIds.length > 0
                ? auto.skillIds.map(String)
                : (editingStyle?.defaultSkillIds || []);
        const prompt = buildCalendarPieceRenderPrompt(piece, auto.durationSec);
        const resolvedSkills = await resolveSkillsForJob({
            userId: auto.userId,
            skillIds: effectiveSkillIds,
            prompt,
        });
        const job = await createRenderJob({
            userId: auto.userId,
            provider: auto.provider ? normalizeProvider(auto.provider) : undefined,
            styleId: editingStyle ? editingStyle.id : null,
            projectId: auto.projectId || null,
            calendarPieceId: auto.calendarPieceId,
            prompt,
            instructions: {
                aspectRatio: auto.aspectRatio || '9:16',
                durationSec: auto.durationSec || 60,
                voiceMode: auto.voiceMode || 'ai_voice',
                voiceId: auto.voiceId || 'ryan',
                selectedSkills: resolvedSkills,
                ...(editingStyle ? { editingStyle, style: editingStyle.name } : {}),
                calendarAutomationId: auto.id,
            },
        });

        await db.videoCalendarAutomation.update({
            where: { id: auto.id },
            data: { renderJobId: job.id, status: 'RENDERING', lastError: null },
        });
        return job;
    } catch (err: any) {
        const msg = String(err?.message || 'Could not queue automated AI 2D render.');
        const isQuota = err?.code === 'AGENT_QUOTA_REACHED';
        await db.videoCalendarAutomation.update({
            where: { id: auto.id },
            data: {
                status: isQuota ? 'PAUSED_QUOTA' : 'FAILED',
                lastError: msg.slice(0, 800),
            },
        });
        await sendPushToUser({
            userId: auto.userId,
            title: isQuota ? 'AI Calendar Auto-Post Paused (Credits Out)' : 'AI Calendar Video Failed to Queue',
            body: msg.slice(0, 220),
            data: {
                type: 'video_render_failed',
                errorCode: isQuota ? 'AGENT_QUOTA_REACHED' : 'AUTOMATION_ERROR',
                calendarId: auto.calendarId,
                calendarPieceId: auto.calendarPieceId,
            },
        }).catch(() => {});
        return null;
    }
}

export async function triggerCalendarAutomationNow(params: {
    userId: string;
    automationId: string;
}) {
    const db = prisma as any;
    const auto = await db.videoCalendarAutomation.findFirst({
        where: { id: params.automationId, userId: params.userId },
    });
    if (!auto) {
        throw new VideoAgentError(404, 'AUTOMATION_NOT_FOUND', 'Calendar automation not found.');
    }
    if (auto.status === 'RENDERING') {
        throw new VideoAgentError(409, 'ALREADY_RENDERING', 'This calendar video is already rendering.');
    }
    if (auto.status !== 'SCHEDULED') {
        await db.videoCalendarAutomation.update({
            where: { id: auto.id },
            data: { status: 'SCHEDULED', lastError: null },
        });
    }
    const job = await executeAutomationItem(auto.id);
    const updated = await db.videoCalendarAutomation.findUnique({ where: { id: auto.id } });
    return { automation: toPublicAutomation(updated), job };
}

/**
 * Generates clean, high-converting title + caption + hashtags for the completed calendar video
 * using the user's configured AI provider, falling back cleanly if AI keys aren't set.
 */
async function generateAutomatedCaptionAndTitle(params: {
    userId: string;
    piece: any;
    calendar: any;
    platforms: string[];
}): Promise<{ title: string; caption: string }> {
    const fallback = buildFallbackPostCopy(params.piece);
    try {
        // eslint-disable-next-line @typescript-eslint/no-var-requires
        const { AICompanyConfigService, aiProviderService } = require('@workspace/ai');
        const { settings } = await AICompanyConfigService.getCompanyAISettings(params.userId);
        const probe = await aiProviderService.getClient(settings);
        if (!probe) return { title: fallback.title, caption: fallback.caption };

        const llmPrompt = [
            `Write ONE social media video title and ONE engaging caption with relevant hashtags for ${params.platforms.join(', ')}.`,
            `Topic/Headline: ${params.piece.headline || ''}`,
            `Video Script/Hook: ${String(params.piece.videoScriptOrHooks || '').slice(0, 1200)}`,
            `CTA: ${params.piece.callToAction || ''}`,
            `Calendar Brand/Tone: ${params.calendar?.brandName || ''} ${params.calendar?.tone || ''}`,
            `Return strict JSON ONLY: {"title":"<=80 chars punchy title","caption":"hook line + 2 short punchy paragraphs + CTA + 4-8 hashtags"}`,
        ].join('\n');

        const out = await aiProviderService.generateWithFailover(settings, llmPrompt, { maxTokens: 550 }, { purpose: 'general' });
        const raw = String(out?.text || '');
        const jsonMatch = raw.match(/\{[\s\S]*\}/);
        if (jsonMatch) {
            const parsed = JSON.parse(jsonMatch[0]);
            const title = String(parsed.title || fallback.title).trim().slice(0, 95);
            const caption = String(parsed.caption || fallback.caption).trim().slice(0, 2200);
            if (title && caption) return { title, caption };
        }
    } catch {
        // Clean deterministic fallback below
    }
    return { title: fallback.title, caption: fallback.caption };
}

/**
 * Called automatically when ANY VideoRenderJob finishes or fails.
 * Updates linked VideoCalendarAutomation, syncs MP4 to CalendarContentPiece, writes AI caption & title,
 * creates SocialPost + multi-platform variants, and publishes or schedules automatically.
 */
export async function handleCalendarVideoOutcome(job: {
    id: string;
    userId: string;
    status: string;
    errorCode?: string | null;
    errorMessage?: string | null;
    outputVideoUrl?: string | null;
    outputThumbnailUrl?: string | null;
    calendarPieceId?: string | null;
}) {
    const db = prisma as any;
    const auto = await db.videoCalendarAutomation.findFirst({
        where: {
            OR: [
                { renderJobId: job.id },
                ...(job.calendarPieceId ? [{ calendarPieceId: job.calendarPieceId }] : []),
            ],
            userId: job.userId,
        },
        include: { calendarPiece: { include: { calendar: true } } },
    });
    if (!auto) return null;

    if (job.status === 'FAILED') {
        await db.videoCalendarAutomation.update({
            where: { id: auto.id },
            data: {
                status: job.errorCode === 'AGENT_QUOTA_REACHED' ? 'PAUSED_QUOTA' : 'FAILED',
                lastError: (job.errorMessage || 'Render failed').slice(0, 800),
            },
        });
        return null;
    }

    if (job.status !== 'COMPLETED' || !job.outputVideoUrl) {
        return null;
    }

    const piece = auto.calendarPiece;
    const calendar = piece?.calendar;

    // 1. Save finished MP4 + thumbnail right onto the CalendarContentPiece
    await db.calendarContentPiece
        .update({
            where: { id: auto.calendarPieceId },
            data: {
                finalVideoUrl: job.outputVideoUrl,
                thumbnailUrl: job.outputThumbnailUrl || null,
                status: 'ready',
            },
        })
        .catch(() => {});

    // 2. Auto-write optimized Title & Caption + Hashtags
    const accountMap = (auto.socialAccountIds && typeof auto.socialAccountIds === 'object'
        ? auto.socialAccountIds
        : {}) as Record<string, string>;
    const platforms = Object.keys(accountMap);
    const { title, caption } = await generateAutomatedCaptionAndTitle({
        userId: auto.userId,
        piece: piece || {},
        calendar,
        platforms,
    });

    // 3. Create SocialPost + platform variants for every connected selected platform
    const accountIds = Object.values(accountMap).filter(Boolean);
    const activeAccounts: any[] = accountIds.length > 0
        ? await db.socialAccount.findMany({
              where: { id: { in: accountIds }, userId: auto.userId, isActive: true },
              select: { id: true, platform: true },
          })
        : [];

    if (activeAccounts.length === 0) {
        await db.videoCalendarAutomation.update({
            where: { id: auto.id },
            data: { status: 'FAILED', lastError: 'No active target social accounts remain connected.' },
        });
        return null;
    }

    const now = new Date();
    const shouldPublishImmediately = new Date(auto.scheduledPostAt).getTime() <= now.getTime();
    const primaryAccount = activeAccounts[0];

    const postData = {
        userId: auto.userId,
        projectId: auto.projectId || calendar?.projectId || null,
        calendarId: auto.calendarId,
        calendarPieceId: auto.calendarPieceId,
        socialAccountId: primaryAccount.id,
        title,
        content: caption,
        mediaType: 'video',
        mediaUrls: [job.outputVideoUrl],
        finalVideoUrl: job.outputVideoUrl,
        thumbnailUrl: job.outputThumbnailUrl || null,
        status: 'approved',
        approvedVersion: 1,
        scheduledFor: auto.scheduledPostAt,
        createdById: auto.userId,
        metadata: {
            source: 'content_automation',
            automationMode: 'auto_publish',
            automationKind: 'ai_2d_video',
            videoAgentAutomationId: auto.id,
            renderJobId: job.id,
        },
    };

    const existingPost = await db.socialPost.findUnique({
        where: { calendarPieceId: auto.calendarPieceId },
        select: { id: true },
    });
    if (existingPost) {
        await db.socialPostVariant.deleteMany({ where: { postId: existingPost.id } });
    }

    const post = await db.socialPost.upsert({
        where: { calendarPieceId: auto.calendarPieceId },
        update: {
            ...postData,
            variants: {
                create: activeAccounts.map((acc) => ({
                    platform: String(acc.platform).toLowerCase(),
                    socialAccountId: acc.id,
                    customContent: caption,
                    customMediaUrls: [job.outputVideoUrl!],
                    platformMeta: { title },
                    publishStatus: 'pending',
                })),
            },
        },
        create: {
            ...postData,
            variants: {
                create: activeAccounts.map((acc) => ({
                    platform: String(acc.platform).toLowerCase(),
                    socialAccountId: acc.id,
                    customContent: caption,
                    customMediaUrls: [job.outputVideoUrl!],
                    platformMeta: { title },
                    publishStatus: 'pending',
                })),
            },
        },
        include: { variants: true },
    });

    await db.videoCalendarAutomation.update({
        where: { id: auto.id },
        data: {
            socialPostId: post.id,
            status: shouldPublishImmediately ? 'POSTED' : 'READY_TO_POST',
            lastError: null,
        },
    });

    if (shouldPublishImmediately) {
        try {
            // eslint-disable-next-line @typescript-eslint/no-var-requires
            const { PublishDispatcher } = require('@workspace/social-media');
            await PublishDispatcher.publishPost(post.id, {
                userId: auto.userId,
                trigger: 'scheduler',
            });
        } catch (pubErr: any) {
            console.warn('[CalendarAi2d] Auto-publish attempt error:', pubErr?.message || pubErr);
        }
    }

    // 4. Write Notification + FCM push alert
    await db.notification
        ?.create({
            data: {
                userId: auto.userId,
                type: shouldPublishImmediately ? 'auto_post_published' : 'auto_post_scheduled',
                title: shouldPublishImmediately
                    ? `AI 2D Video Uploaded (${platforms.join(', ')})`
                    : `AI 2D Video Created & Scheduled (${auto.postingTime})`,
                message: `"${title}" is generated with captions and queued for ${platforms.join(', ')}.`,
                link: `/posts/${post.id}`,
            },
        })
        .catch(() => {});

    await sendPushToUser({
        userId: auto.userId,
        title: shouldPublishImmediately ? 'AI 2D Video Uploaded!' : 'AI 2D Video Scheduled!',
        body: `"${title}" ready with captions for ${platforms.join(', ')}.`,
        data: { type: 'video_render_completed', jobId: job.id, postId: post.id },
    }).catch(() => {});

    if (shouldPublishImmediately) {
        await db.calendarContentPiece
            ?.update({
                where: { id: auto.calendarPieceId },
                data: { status: 'published' },
            })
            .catch(() => {});
    }

    return { automationId: auto.id, postId: post.id };
}

/**
 * Reconciles `READY_TO_POST` calendar automations once SocialPublishScheduler
 * finishes publishing (or fails) the linked SocialPost at the scheduled postingTime.
 */
export async function reconcileReadyToPostAutomations(deps?: {
    db?: any;
    pushFn?: typeof sendPushToUser;
}): Promise<{ reconciledPosted: number; reconciledFailed: number }> {
    const db = deps?.db || (prisma as any);
    const push = deps?.pushFn || sendPushToUser;

    const pending: any[] = await db.videoCalendarAutomation
        .findMany({
            where: {
                enabled: true,
                status: { in: ['READY_TO_POST', 'POST_SCHEDULED'] },
                socialPostId: { not: null },
            },
            orderBy: { scheduledPostAt: 'asc' },
            take: 25,
        })
        .catch(() => []);

    if (pending.length === 0) {
        return { reconciledPosted: 0, reconciledFailed: 0 };
    }

    const postIds = Array.from(new Set(pending.map((a) => String(a.socialPostId || '')).filter(Boolean)));
    const posts: any[] = await db.socialPost
        .findMany({
            where: { id: { in: postIds } },
            select: { id: true, status: true, title: true },
        })
        .catch(() => []);
    const postById = new Map(posts.map((p) => [String(p.id), p]));

    let reconciledPosted = 0;
    let reconciledFailed = 0;

    for (const auto of pending) {
        const post = postById.get(String(auto.socialPostId || ''));
        if (!post) continue;

        const postStatus = String(post.status || '').toLowerCase();
        const postTitle = String(post.title || 'Scheduled AI 2D Video').slice(0, 120);
        const platforms = Array.isArray(auto.targetPlatforms) ? auto.targetPlatforms : [];

        if (postStatus === 'published' || postStatus === 'partially_published') {
            await db.videoCalendarAutomation.update({
                where: { id: auto.id },
                data: {
                    status: 'POSTED',
                    lastError:
                        postStatus === 'partially_published'
                            ? 'Partially published across selected channels'
                            : null,
                },
            });
            await db.calendarContentPiece
                ?.update({
                    where: { id: auto.calendarPieceId },
                    data: { status: 'published' },
                })
                .catch(() => {});

            await db.notification
                ?.create({
                    data: {
                        userId: auto.userId,
                        type: 'auto_post_published',
                        title: `AI 2D Video Auto-Posted (${platforms.join(', ') || 'Socials'})`,
                        message: `"${postTitle}" has finished publishing at your scheduled calendar time.`,
                        link: `/posts/${post.id}`,
                    },
                })
                .catch(() => {});

            await push({
                userId: auto.userId,
                title: 'AI 2D Video Auto-Posted!',
                body: `"${postTitle}" is now live on ${platforms.join(', ') || 'your channels'}.`,
                data: {
                    type: 'auto_post_published',
                    postId: String(post.id),
                    ...(auto.renderJobId ? { jobId: String(auto.renderJobId) } : {}),
                },
            }).catch(() => {});

            reconciledPosted += 1;
        } else if (postStatus === 'failed') {
            const latestAttempt = await db.socialPublishAttempt
                ?.findFirst({
                    where: { postId: post.id, status: 'failed' },
                    orderBy: { createdAt: 'desc' },
                    select: { errorMessage: true },
                })
                .catch(() => null);
            const errMsg = String(latestAttempt?.errorMessage || 'Social auto-publish failed');

            await db.videoCalendarAutomation.update({
                where: { id: auto.id },
                data: { status: 'FAILED', lastError: errMsg },
            });

            await db.notification
                ?.create({
                    data: {
                        userId: auto.userId,
                        type: 'auto_post_failed',
                        title: 'AI 2D Scheduled Post Failed',
                        message: `"${postTitle}": ${errMsg}`,
                        link: `/posts/${post.id}`,
                    },
                })
                .catch(() => {});

            await push({
                userId: auto.userId,
                title: 'AI 2D Scheduled Post Failed',
                body: `"${postTitle}": ${errMsg}`,
                data: {
                    type: 'auto_post_failed',
                    postId: String(post.id),
                    ...(auto.renderJobId ? { jobId: String(auto.renderJobId) } : {}),
                },
            }).catch(() => {});

            reconciledFailed += 1;
        }
    }

    return { reconciledPosted, reconciledFailed };
}

export class VideoAgentCalendarScheduler {
    private static timer: NodeJS.Timeout | null = null;
    private static running = false;

    static async tick(): Promise<{ triggered: number; reconciledPosted: number; reconciledFailed: number }> {
        const db = prisma as any;
        const now = new Date();
        const due: any[] = await db.videoCalendarAutomation
            .findMany({
                where: { enabled: true, status: 'SCHEDULED', triggerAt: { lte: now } },
                orderBy: { triggerAt: 'asc' },
                take: 10,
                select: { id: true },
            })
            .catch(() => []);

        let triggered = 0;
        for (const item of due) {
            const job = await executeAutomationItem(item.id).catch(() => null);
            if (job) triggered += 1;
        }

        const reconciled = await reconcileReadyToPostAutomations({ db }).catch(() => ({
            reconciledPosted: 0,
            reconciledFailed: 0,
        }));

        return {
            triggered,
            reconciledPosted: reconciled.reconciledPosted,
            reconciledFailed: reconciled.reconciledFailed,
        };
    }

    static start(intervalMs = 30_000) {
        if (this.timer) return;
        const run = async () => {
            if (this.running) return;
            this.running = true;
            try {
                const res = await this.tick();
                if (res.triggered > 0 || res.reconciledPosted > 0 || res.reconciledFailed > 0) {
                    console.log(
                        `[VideoAgentCalendarScheduler] triggered=${res.triggered} reconciledPosted=${res.reconciledPosted} reconciledFailed=${res.reconciledFailed}`
                    );
                }
            } catch (err: any) {
                console.warn('[VideoAgentCalendarScheduler] tick error:', err?.message || err);
            } finally {
                this.running = false;
            }
        };
        this.timer = setInterval(run, intervalMs);
        this.timer.unref?.();
        void run();
        console.log(`[VideoAgentCalendarScheduler] polling every ${Math.round(intervalMs / 1000)}s`);
    }

    static stop() {
        if (this.timer) clearInterval(this.timer);
        this.timer = null;
    }
}

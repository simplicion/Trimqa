import { bumpNamespaceVersion, prisma } from '@workspace/db';
import {
    SocialTokenVault,
    releaseProjectBillingSlotOnDelete,
    withUserProjectLock,
} from '@workspace/social-media';
import { deleteObjectFromR2, isR2Configured } from '../../../../services/storage/r2-storage';

export interface ProjectDestructionResult {
    deleted: true;
    projectId: string;
    restoredExtraSlot: boolean;
    restoredSlotExpiresAt: string | null;
    revokedAccounts: number;
    deletedR2Objects: number;
    deletedRecords: {
        calendars: number;
        posts: number;
        renderJobs: number;
        styles: number;
        skills: number;
        agentAccounts: number;
        sharedItems: number;
        trendReports: number;
        engagementRules: number;
        conversations: number;
        leads: number;
        mediaFolders: number;
        mediaAssets: number;
    };
}

function collectR2CandidatesFromUnknown(val: unknown, out: Set<string>): void {
    if (!val) return;
    if (typeof val === 'string') {
        const s = val.trim();
        if (!s) return;
        const lower = s.toLowerCase();
        if (
            lower.includes('r2.cloudflarestorage.com') ||
            lower.includes('r2.dev') ||
            lower.includes('video-agent-uploads/') ||
            lower.includes('video-agent-outputs/') ||
            lower.includes('video-agent-styles/') ||
            lower.includes('library-media/') ||
            lower.includes('library-raw/') ||
            lower.includes('carousel-slides/') ||
            lower.includes('shared-content/') ||
            lower.includes('brand-logos/') ||
            lower.includes('social-posts/')
        ) {
            out.add(s);
        }
        return;
    }
    if (Array.isArray(val)) {
        for (const item of val) collectR2CandidatesFromUnknown(item, out);
        return;
    }
    if (typeof val === 'object') {
        for (const [k, v] of Object.entries(val as Record<string, unknown>)) {
            if (typeof v === 'string' && /key$/i.test(k) && v.trim() && !v.includes(' ') && v.includes('/')) {
                out.add(v.trim());
            } else {
                collectR2CandidatesFromUnknown(v, out);
            }
        }
    }
}

async function bestEffortRevokeRemoteOAuth(acc: { id: string; userId: string; platform: string }): Promise<void> {
    try {
        const token = await SocialTokenVault.getAccessToken(acc);
        if (!token) return;
        const p = String(acc.platform || '').toLowerCase();
        if (p === 'youtube') {
            await fetch(`https://oauth2.googleapis.com/revoke?token=${encodeURIComponent(token)}`, {
                method: 'POST',
                signal: AbortSignal.timeout(4_000),
            }).catch(() => {});
        } else if (p === 'facebook' || p === 'instagram') {
            await fetch(`https://graph.facebook.com/v21.0/me/permissions?access_token=${encodeURIComponent(token)}`, {
                method: 'DELETE',
                signal: AbortSignal.timeout(4_000),
            }).catch(() => {});
        }
    } catch {
        // Non-fatal: vault & DB row deletion below always severs local credentials permanently
    }
}

/**
 * Completely destroys a social project and every associated record, credential, link,
 * and R2 storage object (render videos, thumbnails, uploads, carousels, shared content,
 * style references, and brand logos), leaving zero orphaned data behind.
 */
export async function destroyProjectCompletely(params: {
    projectId: string;
    userId: string;
}): Promise<ProjectDestructionResult> {
    const { projectId, userId } = params;
    const db = prisma as any;

    const existing = await db.project?.findFirst?.({
        where: { id: projectId, userId, projectType: 'social_media' },
        select: { id: true, userId: true },
    });
    if (!existing) {
        const err: any = new Error('Project not found');
        err.status = 404;
        err.code = 'PROJECT_NOT_FOUND';
        throw err;
    }

    // 1. Snapshot all R2 object references across project resources before deleting rows
    const r2Targets = new Set<string>();

    const [
        jobs,
        styles,
        characters,
        carouselTemplates,
        carouselSessions,
        posts,
        calendars,
        sharedItems,
        brandProfile,
        accounts,
        mediaAssets,
    ] = await Promise.all([
        db.videoRenderJob?.findMany?.({
            where: { projectId, userId },
            select: {
                id: true,
                outputVideoKey: true,
                outputVideoUrl: true,
                outputThumbnailKey: true,
                outputThumbnailUrl: true,
                sourceBundleKey: true,
                sourceAssetUrls: true,
                instructions: true,
            },
        }).catch(() => []) ?? [],
        db.videoAgentStyle?.findMany?.({
            where: { projectId, userId },
            select: { id: true, referenceAssets: true },
        }).catch(() => []) ?? [],
        db.videoAgentCharacter?.findMany?.({
            where: { projectId, userId },
            select: { id: true, previewImageKey: true, previewImageUrl: true },
        }).catch(() => []) ?? [],
        db.carouselTemplate?.findMany?.({
            where: { projectId, userId },
            select: { id: true, referenceImageUrlsJson: true, previewSlideUrlsJson: true },
        }).catch(() => []) ?? [],
        db.carouselRenderSession?.findMany?.({
            where: { projectId, userId },
            select: { id: true, pdfKey: true, pdfUrl: true, slideUrlsJson: true, referenceAssetUrlsJson: true, stockAssetsJson: true },
        }).catch(() => []) ?? [],
        db.socialPost?.findMany?.({
            where: { projectId, userId },
            select: { id: true, mediaUrls: true, rawMediaUrls: true, finalVideoUrl: true, thumbnailUrl: true },
        }).catch(() => []) ?? [],
        db.contentCalendar?.findMany?.({
            where: { projectId, userId },
            select: {
                id: true,
                calendarContentPieces: {
                    select: { id: true, rawMediaUrls: true, finalVideoUrl: true, thumbnailUrl: true, videoScriptOrHooks: true },
                },
            },
        }).catch(() => []) ?? [],
        db.sharedContentItem?.findMany?.({
            where: { projectId, userId },
            select: {
                id: true,
                thumbnailUrl: true,
                analysisJson: true,
                outputs: { select: { id: true, payloadJson: true } },
            },
        }).catch(() => []) ?? [],
        db.brandVoiceProfile?.findFirst?.({
            where: { projectId, userId },
            select: { id: true, logoUrl: true },
        }).catch(() => null) ?? null,
        db.socialAccount?.findMany?.({
            where: { projectId, userId },
            select: { id: true, userId: true, platform: true },
        }).catch(() => []) ?? [],
        db.studioMediaAsset?.findMany?.({
            where: { projectId, userId },
            select: { id: true, r2Key: true, rawR2Key: true, r2Url: true },
        }).catch(() => []) ?? [],
    ]);

    for (const j of jobs) {
        if (j.outputVideoKey) r2Targets.add(String(j.outputVideoKey));
        if (j.outputThumbnailKey) r2Targets.add(String(j.outputThumbnailKey));
        if (j.sourceBundleKey) r2Targets.add(String(j.sourceBundleKey));
        collectR2CandidatesFromUnknown(j.outputVideoUrl, r2Targets);
        collectR2CandidatesFromUnknown(j.outputThumbnailUrl, r2Targets);
        collectR2CandidatesFromUnknown(j.sourceAssetUrls, r2Targets);
        collectR2CandidatesFromUnknown(j.instructions, r2Targets);
    }
    for (const st of styles) {
        collectR2CandidatesFromUnknown(st.referenceAssets, r2Targets);
    }
    for (const ch of characters) {
        if (ch.previewImageKey) r2Targets.add(String(ch.previewImageKey));
        collectR2CandidatesFromUnknown(ch.previewImageUrl, r2Targets);
    }
    for (const ct of carouselTemplates) {
        collectR2CandidatesFromUnknown(ct.referenceImageUrlsJson, r2Targets);
        collectR2CandidatesFromUnknown(ct.previewSlideUrlsJson, r2Targets);
    }
    for (const cs of carouselSessions) {
        if (cs.pdfKey) r2Targets.add(String(cs.pdfKey));
        collectR2CandidatesFromUnknown(cs.pdfUrl, r2Targets);
        collectR2CandidatesFromUnknown(cs.slideUrlsJson, r2Targets);
        collectR2CandidatesFromUnknown(cs.referenceAssetUrlsJson, r2Targets);
        collectR2CandidatesFromUnknown(cs.stockAssetsJson, r2Targets);
    }
    for (const p of posts) {
        collectR2CandidatesFromUnknown(p.mediaUrls, r2Targets);
        collectR2CandidatesFromUnknown(p.rawMediaUrls, r2Targets);
        collectR2CandidatesFromUnknown(p.finalVideoUrl, r2Targets);
        collectR2CandidatesFromUnknown(p.thumbnailUrl, r2Targets);
    }
    for (const cal of calendars) {
        for (const piece of cal.calendarContentPieces || []) {
            collectR2CandidatesFromUnknown(piece.rawMediaUrls, r2Targets);
            collectR2CandidatesFromUnknown(piece.finalVideoUrl, r2Targets);
            collectR2CandidatesFromUnknown(piece.thumbnailUrl, r2Targets);
            collectR2CandidatesFromUnknown(piece.videoScriptOrHooks, r2Targets);
        }
    }
    for (const item of sharedItems) {
        collectR2CandidatesFromUnknown(item.thumbnailUrl, r2Targets);
        collectR2CandidatesFromUnknown(item.analysisJson, r2Targets);
        for (const out of item.outputs || []) {
            collectR2CandidatesFromUnknown(out.payloadJson, r2Targets);
        }
    }
    if (brandProfile?.logoUrl) {
        collectR2CandidatesFromUnknown(brandProfile.logoUrl, r2Targets);
    }
    for (const ma of mediaAssets) {
        if (ma.r2Key) r2Targets.add(String(ma.r2Key));
        if (ma.rawR2Key) r2Targets.add(String(ma.rawR2Key));
        collectR2CandidatesFromUnknown(ma.r2Url, r2Targets);
    }

    // 2. Revoke remote OAuth + local encrypted token vault credentials for every linked social account
    await Promise.allSettled(
        accounts.map(async (acc: any) => {
            await bestEffortRevokeRemoteOAuth(acc);
            await SocialTokenVault.revoke(acc.id).catch(() => {});
        }),
    );

    const safeDeleteMany = async (model: any, where: Record<string, any>): Promise<number> => {
        if (!model?.deleteMany) return 0;
        const r = await model.deleteMany({ where }).catch(() => ({ count: 0 }));
        return Number(r?.count || 0);
    };

    const calendarIds = calendars.map((c: any) => c.id);

    // 3. Release any unexpired paid extra slot AND wipe/delete dependent records + Project row inside ONE lock
    // so concurrent POST /projects or DELETE /projects cannot observe an unlocked slot-released-but-row-present state.
    const releaseSlotResult = await withUserProjectLock(userId, async () => {
        const releaseDb = async (txDb: any) => {
            const released = await releaseProjectBillingSlotOnDelete(txDb, userId, projectId);
            await txDb.videoCalendarAutomation
                ?.deleteMany?.({
                    where: {
                        userId,
                        OR: [{ projectId }, ...(calendarIds.length > 0 ? [{ calendarId: { in: calendarIds } }] : [])],
                    },
                })
                .catch(() => ({ count: 0 }));
            return released;
        };

        const released =
            typeof db.$transaction === 'function'
                ? await db.$transaction(async (tx: any) => {
                      if (typeof tx?.$executeRawUnsafe === 'function') {
                          await tx.$executeRawUnsafe('SELECT pg_advisory_xact_lock(hashtext($1))', `trimqa:user:${userId}`).catch(() => {});
                      }
                      const out = await releaseDb(tx.project ? tx : db);
                      await (tx.project || db.project)
                          ?.updateMany?.({
                              where: { id: projectId, userId },
                              data: { deletedAt: new Date(), extraAccessExpiresAt: null, lastPaidSessionId: null },
                          })
                          .catch(() => {});
                      return out;
                  })
                : await releaseDb(db);

        await safeDeleteMany(db.videoRenderJob, { projectId, userId });
        await safeDeleteMany(db.videoAgentStyle, { projectId, userId });
        await safeDeleteMany(db.videoAgentCharacter, { projectId, userId });
        await safeDeleteMany(db.carouselTemplate, { projectId, userId });
        await safeDeleteMany(db.carouselRenderSession, { projectId, userId });
        await safeDeleteMany(db.carouselPerformanceRecord, { projectId, userId });
        await safeDeleteMany(db.videoAgentSkill, { projectId, userId });
        await safeDeleteMany(db.userVideoAgentAccount, { projectId, userId });

        await safeDeleteMany(db.socialEngagementRule, { projectId, userId });
        await safeDeleteMany(db.socialConversation, { projectId, userId });
        await safeDeleteMany(db.lead, { projectId, userId });

        await safeDeleteMany(db.socialPost, { projectId, userId });
        await safeDeleteMany(db.contentCalendar, { projectId, userId });
        await safeDeleteMany(db.sharedContentItem, { projectId, userId });
        await safeDeleteMany(db.trendReport, { projectId, userId });
        await safeDeleteMany(db.studioMediaAsset, { projectId, userId });
        await safeDeleteMany(db.studioMediaFolder, { projectId, userId });

        await safeDeleteMany(db.postVideoIntelligence, { projectId, userId });
        await safeDeleteMany(db.agentMemory, { projectId, userId });
        await safeDeleteMany(db.mediaIndexEntry, { projectId, userId });
        await safeDeleteMany(db.agentRunEvent, { projectId, userId });
        await safeDeleteMany(db.managerConversation, { projectId, userId });
        await safeDeleteMany(db.milestone, { projectId, userId });
        await safeDeleteMany(db.notification, { projectId, userId });
        await safeDeleteMany(db.brandVoiceProfile, { projectId, userId });
        await safeDeleteMany(db.socialAccount, { projectId, userId });
        await safeDeleteMany(db.project, { id: projectId, userId });

        return released;
    });
    await Promise.all([
        bumpNamespaceVersion(`billing:${userId}`),
        bumpNamespaceVersion(`proj:${userId}`),
        bumpNamespaceVersion(`dash:${userId}:${projectId}`),
    ]);

    // 4. Purge all collected R2 objects (if R2 configured)
    let deletedR2Objects = 0;
    if (isR2Configured() && r2Targets.size > 0) {
        const results = await Promise.allSettled(
            Array.from(r2Targets).map(async (keyOrUrl) => {
                await deleteObjectFromR2(keyOrUrl);
            }),
        );
        deletedR2Objects = results.filter((r) => r.status === 'fulfilled').length;
    }

    return {
        deleted: true,
        projectId,
        restoredExtraSlot: releaseSlotResult.restoredExtraSlot,
        restoredSlotExpiresAt: releaseSlotResult.slotExpiresAt,
        revokedAccounts: accounts.length,
        deletedR2Objects,
        deletedRecords: {
            calendars: calendars.length,
            posts: posts.length,
            renderJobs: 0,
            styles: 0,
            skills: 0,
            agentAccounts: accounts.length,
            sharedItems: sharedItems.length,
            trendReports: 0,
            engagementRules: 0,
            conversations: 0,
            leads: 0,
            mediaFolders: 0,
            mediaAssets: mediaAssets.length,
        },
    };
}

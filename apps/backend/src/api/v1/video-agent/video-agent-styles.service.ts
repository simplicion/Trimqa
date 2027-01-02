import { prisma } from '@workspace/db';
import { StudioLibraryService } from '@workspace/social-media';
import { deleteObjectFromR2, getR2PublicUrl, isR2Configured } from '../../../services/storage/r2-storage';
import { VideoAgentError, normalizeProjectId } from './video-agent.service';
import {
    ValidatedAttachment,
    assertSafeSkillInstructions,
    validateStyleReferenceAssets,
} from './video-agent-guard';
import {
    OFFICIAL_TEMPLATES,
    TemplateRenderMode,
    buildOfficialPreviewR2Keys,
    findOfficialTemplateBySlug,
    toPublicOfficialTemplate,
} from './official-templates-catalog';

export interface PublicVideoEditingStyle {
    id: string;
    name: string;
    description: string | null;
    guidelinesPrompt: string;
    colorGuidelines: string | null;
    renderMode: TemplateRenderMode;
    isOfficial: boolean;
    officialSlug: string | null;
    previewVideoUrl: string | null;
    previewThumbUrl: string | null;
    referenceAssets: ValidatedAttachment[];
    defaultSkillIds: string[];
    linkedCharacterId: string | null;
    useBrandIdentity: boolean;
    preferredAspectRatio: string | null;
    preferredDurationSec: number | null;
    preferredVoiceMode: string | null;
    preferredVoiceId: string | null;
    preferredVoiceStyle: string | null;
    upscaleQuality: string;
    enhanceMedia: boolean;
    denoiseVoice: boolean;
    enhanceBeauty: boolean;
    stabilizeVolume: boolean;
    stabilizeVideo: boolean;
    useStockImages: boolean;
    useBackgroundMusic: boolean;
    useSoundEffects: boolean;
    useVideoEffects: boolean;
    toolOverridesJson: Record<string, unknown>;
    learnedNotesMd: string | null;
    usageCount: number;
    isDefault: boolean;
    hasCapsule?: boolean;
    lastUsedAt: string | null;
    createdAt: string;
}

export { validateStyleReferenceAssets };

function normalizeRenderMode(raw: unknown): TemplateRenderMode {
    const clean = String(raw || '2d').toLowerCase().trim();
    if (clean === 'normal' || clean === '3d' || clean === '2d') return clean;
    return '2d';
}

function toPublicStyle(
    row: any,
    capsule?: { renderCount?: number; learnedSummaryMd?: string | null } | null
): PublicVideoEditingStyle {
    const rawRefs = Array.isArray(row.referenceAssets) ? row.referenceAssets : [];
    const firstVidRef = rawRefs.find((r: any) => String(r?.category || '').toLowerCase() === 'video');
    const firstImgRef = rawRefs.find((r: any) => String(r?.category || '').toLowerCase() === 'image');
    const capsuleSummary = capsule?.learnedSummaryMd ? String(capsule.learnedSummaryMd).trim() : '';
    const rowNotes = row.learnedNotesMd ? String(row.learnedNotesMd).trim() : '';
    return {
        id: String(row.id),
        name: String(row.name),
        description: row.description ? String(row.description) : null,
        guidelinesPrompt: String(row.guidelinesPrompt || ''),
        colorGuidelines: row.colorGuidelines ? String(row.colorGuidelines) : null,
        renderMode: normalizeRenderMode(row.renderMode),
        isOfficial: Boolean(row.isOfficial),
        officialSlug: row.officialSlug ? String(row.officialSlug) : null,
        previewVideoUrl: row.previewVideoUrl
            ? String(row.previewVideoUrl)
            : (typeof firstVidRef?.url === 'string' ? firstVidRef.url : null),
        previewThumbUrl: row.previewThumbUrl
            ? String(row.previewThumbUrl)
            : (typeof firstImgRef?.url === 'string' ? firstImgRef.url : null),
        referenceAssets: rawRefs,
        defaultSkillIds: Array.isArray(row.defaultSkillIds) ? row.defaultSkillIds.map(String) : [],
        linkedCharacterId: row.linkedCharacterId ? String(row.linkedCharacterId) : null,
        useBrandIdentity: row.useBrandIdentity !== false,
        preferredAspectRatio: row.preferredAspectRatio ? String(row.preferredAspectRatio) : null,
        preferredDurationSec:
            row.preferredDurationSec != null && Number.isFinite(Number(row.preferredDurationSec))
                ? Number(row.preferredDurationSec)
                : null,
        preferredVoiceMode: row.preferredVoiceMode ? String(row.preferredVoiceMode) : null,
        preferredVoiceId: row.preferredVoiceId ? String(row.preferredVoiceId) : null,
        preferredVoiceStyle: row.preferredVoiceStyle ? String(row.preferredVoiceStyle) : null,
        upscaleQuality: String(row.upscaleQuality || 'hd_1080'),
        enhanceMedia: row.enhanceMedia !== false,
        denoiseVoice: row.denoiseVoice !== false,
        enhanceBeauty: row.enhanceBeauty !== false,
        stabilizeVolume: row.stabilizeVolume !== false,
        stabilizeVideo: row.stabilizeVideo === true,
        useStockImages: row.useStockImages === true,
        useBackgroundMusic: row.useBackgroundMusic === true,
        useSoundEffects: row.useSoundEffects === true,
        useVideoEffects: row.useVideoEffects === true,
        toolOverridesJson:
            row.toolOverridesJson && typeof row.toolOverridesJson === 'object'
                ? (row.toolOverridesJson as Record<string, unknown>)
                : {},
        learnedNotesMd: capsuleSummary || rowNotes || null,
        usageCount: Number(row.usageCount || 0),
        isDefault: Boolean(row.isDefault),
        hasCapsule: Boolean(capsule && Number(capsule.renderCount || 0) > 0),
        lastUsedAt: row.lastUsedAt ? new Date(row.lastUsedAt).toISOString() : null,
        createdAt: row.createdAt ? new Date(row.createdAt).toISOString() : new Date().toISOString(),
    };
}

function getDefaultOfficialSlugFromBillingMeta(meta: unknown, scopedProjectId: string): string | null {
    if (!meta || typeof meta !== 'object') return null;
    const rec = meta as Record<string, unknown>;
    const byProject = rec.defaultTemplatesByProject;
    if (byProject && typeof byProject === 'object') {
        const key = scopedProjectId || '_root';
        if (Object.prototype.hasOwnProperty.call(byProject, key)) {
            const val = (byProject as Record<string, unknown>)[key];
            return typeof val === 'string' && val.trim() ? val.trim() : null;
        }
    }
    if (!scopedProjectId && typeof rec.defaultOfficialTemplateSlug === 'string' && rec.defaultOfficialTemplateSlug.trim()) {
        return rec.defaultOfficialTemplateSlug.trim();
    }
    return null;
}

async function clearProjectOfficialDefaultInBillingMeta(
    db: any,
    userId: string,
    scopedProjectId: string,
): Promise<void> {
    if (typeof db.user?.findUnique !== 'function' || typeof db.user?.update !== 'function') return;
    try {
        const userRow = await db.user.findUnique({
            where: { id: userId },
            select: { billingMetadata: true },
        });
        const curMeta =
            userRow?.billingMetadata && typeof userRow.billingMetadata === 'object'
                ? { ...(userRow.billingMetadata as Record<string, unknown>) }
                : null;
        if (!curMeta) return;
        const byProject =
            curMeta.defaultTemplatesByProject && typeof curMeta.defaultTemplatesByProject === 'object'
                ? { ...(curMeta.defaultTemplatesByProject as Record<string, unknown>) }
                : {};
        const key = scopedProjectId || '_root';
        byProject[key] = null;
        const nextMeta: Record<string, unknown> = {
            ...curMeta,
            defaultTemplatesByProject: byProject,
        };
        if (typeof curMeta.defaultTemplateId === 'string' && findOfficialTemplateBySlug(curMeta.defaultTemplateId)) {
            delete nextMeta.defaultTemplateId;
        }
        if (!scopedProjectId) {
            delete nextMeta.defaultOfficialTemplateSlug;
        }
        await db.user.update({
            where: { id: userId },
            data: { billingMetadata: nextMeta },
        });
    } catch {
        // Non-fatal metadata cleanup
    }
}

function resolveOfficialPreviewUrls(slug: string): { videoUrl: string; thumbUrl: string } {
    const keys = buildOfficialPreviewR2Keys(slug);
    const hasCustomCdn = Boolean(
        (process.env.CLOUDFLARE_R2_PUBLIC_URL || process.env.R2_PUBLIC_URL || process.env.REELS_CDN_URL || '').trim()
    );
    if (hasCustomCdn && isR2Configured()) {
        try {
            return {
                videoUrl: getR2PublicUrl(keys.videoKey),
                thumbUrl: getR2PublicUrl(keys.thumbKey),
            };
        } catch {}
    }
    return {
        videoUrl: `/api/v1/video-agent/templates/official/${encodeURIComponent(slug)}/media?kind=video`,
        thumbUrl: `/api/v1/video-agent/templates/official/${encodeURIComponent(slug)}/media?kind=thumb`,
    };
}

export async function listUserEditingStyles(params: {
    userId: string;
    projectId?: string | null;
    search?: string;
    includeOfficial?: boolean;
}): Promise<PublicVideoEditingStyle[]> {
    const db = prisma as any;
    const scopedProjectId = normalizeProjectId(params.projectId);
    const includeOfficial = params.includeOfficial !== false;

    const [rows, capsules, userRow] = await Promise.all([
        db.videoAgentStyle.findMany({
            where: { userId: params.userId, projectId: scopedProjectId, isOfficial: false },
            orderBy: [{ isDefault: 'desc' }, { updatedAt: 'desc' }],
        }) as Promise<any[]>,
        typeof db.videoAgentTemplateCapsule?.findMany === 'function'
            ? (db.videoAgentTemplateCapsule
                  .findMany({
                      where: { userId: params.userId, projectId: scopedProjectId },
                      select: { templateId: true, renderCount: true, learnedSummaryMd: true },
                  })
                  .catch(() => []) as Promise<any[]>)
            : Promise.resolve([] as any[]),
        db.user
            ?.findUnique?.({
                where: { id: params.userId },
                select: { billingMetadata: true },
            })
            .catch(() => null),
    ]);

    const capsuleByTpl = new Map<string, { renderCount: number; learnedSummaryMd: string | null }>();
    for (const c of capsules || []) {
        capsuleByTpl.set(String(c.templateId), {
            renderCount: Number(c.renderCount || 0),
            learnedSummaryMd: c.learnedSummaryMd ? String(c.learnedSummaryMd) : null,
        });
    }

    const hasCustomDefault = rows.some((r) => Boolean(r.isDefault));
    const storedDefaultOfficial = hasCustomDefault
        ? null
        : getDefaultOfficialSlugFromBillingMeta(userRow?.billingMetadata, scopedProjectId) ||
          'official_2d_editorial_white_orange';

    const customStyles = rows.map((r) => toPublicStyle(r, capsuleByTpl.get(String(r.id)) || null));
    const officialStyles = includeOfficial
        ? OFFICIAL_TEMPLATES.map((def) => {
              const cap = capsuleByTpl.get(def.slug);
              const urls = resolveOfficialPreviewUrls(def.slug);
              return toPublicOfficialTemplate(def, {
                  defaultOfficialSlug: storedDefaultOfficial,
                  videoUrl: urls.videoUrl,
                  thumbUrl: urls.thumbUrl,
                  hasCapsule: Boolean(cap && cap.renderCount > 0),
                  capsuleSummaryMd: cap?.learnedSummaryMd || null,
                  capsuleRenderCount: cap?.renderCount || 0,
              });
          })
        : [];

    const combined = [...customStyles, ...officialStyles];
    const q = (params.search || '').trim().toLowerCase();
    if (!q) return combined;
    return combined.filter((s) =>
        `${s.name} ${s.renderMode} ${s.description || ''} ${s.guidelinesPrompt} ${s.colorGuidelines || ''}`
            .toLowerCase()
            .includes(q)
    );
}

export async function createUserEditingStyle(params: {
    userId: string;
    projectId?: string | null;
    name: string;
    description?: string;
    guidelinesPrompt: string;
    colorGuidelines?: string | null;
    renderMode?: string;
    referenceAssets?: unknown[];
    defaultSkillIds?: string[];
    linkedCharacterId?: string | null;
    useBrandIdentity?: boolean;
    preferredAspectRatio?: string;
    preferredDurationSec?: number | null;
    preferredVoiceMode?: string;
    preferredVoiceId?: string;
    preferredVoiceStyle?: string | null;
    upscaleQuality?: string;
    enhanceMedia?: boolean;
    denoiseVoice?: boolean;
    enhanceBeauty?: boolean;
    stabilizeVolume?: boolean;
    stabilizeVideo?: boolean;
    useStockImages?: boolean;
    useBackgroundMusic?: boolean;
    useSoundEffects?: boolean;
    useVideoEffects?: boolean;
    toolOverridesJson?: Record<string, unknown>;
    isDefault?: boolean;
}): Promise<PublicVideoEditingStyle> {
    const name = String(params.name || '').trim();
    if (name.length < 2 || name.length > 80) {
        throw new VideoAgentError(400, 'INVALID_STYLE_NAME', 'Template name must be 2-80 characters.');
    }
    const guidelinesPrompt = assertSafeSkillInstructions(String(params.guidelinesPrompt || ''));
    const colorGuidelines = params.colorGuidelines
        ? String(params.colorGuidelines).trim().slice(0, 600)
        : null;
    const renderMode = normalizeRenderMode(params.renderMode);
    const referenceAssets = validateStyleReferenceAssets({
        userId: params.userId,
        rawAssets: params.referenceAssets,
    });

    const db = prisma as any;
    const scopedProjectId = normalizeProjectId(params.projectId);
    if (params.isDefault) {
        await db.videoAgentStyle.updateMany({
            where: { userId: params.userId, projectId: scopedProjectId },
            data: { isDefault: false },
        });
        await clearProjectOfficialDefaultInBillingMeta(db, params.userId, scopedProjectId);
    }

    const durVal =
        params.preferredDurationSec != null && Number.isFinite(Number(params.preferredDurationSec))
            ? Math.max(5, Math.min(180, Math.round(Number(params.preferredDurationSec))))
            : null;

    const row = await db.videoAgentStyle.create({
        data: {
            userId: params.userId,
            projectId: scopedProjectId,
            name,
            description: params.description ? String(params.description).trim() : null,
            guidelinesPrompt,
            colorGuidelines,
            renderMode,
            isOfficial: false,
            referenceAssets,
            defaultSkillIds: Array.isArray(params.defaultSkillIds)
                ? params.defaultSkillIds.map(String).slice(0, 20)
                : [],
            linkedCharacterId: params.linkedCharacterId ? String(params.linkedCharacterId).trim() : null,
            useBrandIdentity: params.useBrandIdentity !== false,
            preferredAspectRatio: params.preferredAspectRatio ? String(params.preferredAspectRatio) : null,
            preferredDurationSec: durVal,
            preferredVoiceMode: params.preferredVoiceMode ? String(params.preferredVoiceMode) : null,
            preferredVoiceId: params.preferredVoiceId ? String(params.preferredVoiceId) : null,
            preferredVoiceStyle: params.preferredVoiceStyle
                ? String(params.preferredVoiceStyle).trim().slice(0, 120)
                : null,
            upscaleQuality: params.upscaleQuality === 'uhd_2k' ? 'uhd_2k' : 'hd_1080',
            enhanceMedia: params.enhanceMedia !== false,
            denoiseVoice: params.denoiseVoice !== false,
            enhanceBeauty: params.enhanceBeauty !== false,
            stabilizeVolume: params.stabilizeVolume !== false,
            stabilizeVideo: params.stabilizeVideo === true,
            useStockImages: params.useStockImages === true,
            useBackgroundMusic: params.useBackgroundMusic === true,
            useSoundEffects: params.useSoundEffects === true,
            useVideoEffects: params.useVideoEffects === true,
            toolOverridesJson:
                params.toolOverridesJson && typeof params.toolOverridesJson === 'object'
                    ? params.toolOverridesJson
                    : {},
            isDefault: Boolean(params.isDefault),
        },
    });
    const refAssetIds = referenceAssets
        .map((a) => String((a as any)?.assetId || '').trim())
        .filter(Boolean);
    if (refAssetIds.length > 0 && scopedProjectId) {
        await StudioLibraryService.linkAssetsToRequiredFolder(
            params.userId,
            scopedProjectId,
            refAssetIds,
        ).catch(() => {});
    }
    return toPublicStyle(row);
}

export async function updateUserEditingStyle(params: {
    userId: string;
    styleId: string;
    projectId?: string | null;
    name?: string;
    description?: string | null;
    guidelinesPrompt?: string;
    colorGuidelines?: string | null;
    renderMode?: string;
    referenceAssets?: unknown[];
    defaultSkillIds?: string[];
    linkedCharacterId?: string | null;
    useBrandIdentity?: boolean;
    preferredAspectRatio?: string | null;
    preferredDurationSec?: number | null;
    preferredVoiceMode?: string | null;
    preferredVoiceId?: string | null;
    preferredVoiceStyle?: string | null;
    upscaleQuality?: string;
    enhanceMedia?: boolean;
    denoiseVoice?: boolean;
    enhanceBeauty?: boolean;
    stabilizeVolume?: boolean;
    stabilizeVideo?: boolean;
    useStockImages?: boolean;
    useBackgroundMusic?: boolean;
    useSoundEffects?: boolean;
    useVideoEffects?: boolean;
    toolOverridesJson?: Record<string, unknown>;
    isDefault?: boolean;
}): Promise<PublicVideoEditingStyle> {
    if (findOfficialTemplateBySlug(params.styleId)) {
        if (params.isDefault === true) {
            return setDefaultTemplate({
                userId: params.userId,
                projectId: params.projectId,
                templateId: params.styleId,
            });
        }
        throw new VideoAgentError(403, 'OFFICIAL_TEMPLATE_READONLY', 'Official templates cannot be edited or deleted.');
    }

    const db = prisma as any;
    const scopedProjectId = normalizeProjectId(params.projectId);
    const existing = await db.videoAgentStyle.findFirst({
        where: {
            id: params.styleId,
            userId: params.userId,
            projectId: scopedProjectId,
        },
    });
    if (!existing) {
        throw new VideoAgentError(404, 'STYLE_NOT_FOUND', 'Template not found.');
    }

    const data: Record<string, unknown> = {};
    if (params.name !== undefined) {
        const name = String(params.name).trim();
        if (name.length < 2 || name.length > 80) {
            throw new VideoAgentError(400, 'INVALID_STYLE_NAME', 'Template name must be 2-80 characters.');
        }
        data.name = name;
    }
    if (params.description !== undefined) {
        data.description = params.description ? String(params.description).trim() : null;
    }
    if (params.guidelinesPrompt !== undefined) {
        data.guidelinesPrompt = assertSafeSkillInstructions(String(params.guidelinesPrompt));
    }
    if (params.colorGuidelines !== undefined) {
        data.colorGuidelines = params.colorGuidelines ? String(params.colorGuidelines).trim().slice(0, 600) : null;
    }
    if (params.renderMode !== undefined) {
        data.renderMode = normalizeRenderMode(params.renderMode);
    }
    if (params.referenceAssets !== undefined) {
        data.referenceAssets = validateStyleReferenceAssets({
            userId: params.userId,
            rawAssets: params.referenceAssets,
        });
    }
    if (params.defaultSkillIds !== undefined) {
        data.defaultSkillIds = Array.isArray(params.defaultSkillIds)
            ? params.defaultSkillIds.map(String).slice(0, 20)
            : [];
    }
    if (params.linkedCharacterId !== undefined) {
        data.linkedCharacterId = params.linkedCharacterId ? String(params.linkedCharacterId).trim() : null;
    }
    if (params.useBrandIdentity !== undefined) data.useBrandIdentity = Boolean(params.useBrandIdentity);
    if (params.preferredAspectRatio !== undefined) data.preferredAspectRatio = params.preferredAspectRatio || null;
    if (params.preferredDurationSec !== undefined) {
        data.preferredDurationSec =
            params.preferredDurationSec != null && Number.isFinite(Number(params.preferredDurationSec))
                ? Math.max(5, Math.min(180, Math.round(Number(params.preferredDurationSec))))
                : null;
    }
    if (params.preferredVoiceMode !== undefined) data.preferredVoiceMode = params.preferredVoiceMode || null;
    if (params.preferredVoiceId !== undefined) data.preferredVoiceId = params.preferredVoiceId || null;
    if (params.preferredVoiceStyle !== undefined) {
        data.preferredVoiceStyle = params.preferredVoiceStyle
            ? String(params.preferredVoiceStyle).trim().slice(0, 120)
            : null;
    }
    if (params.upscaleQuality !== undefined) {
        data.upscaleQuality = params.upscaleQuality === 'uhd_2k' ? 'uhd_2k' : 'hd_1080';
    }
    if (params.enhanceMedia !== undefined) data.enhanceMedia = Boolean(params.enhanceMedia);
    if (params.denoiseVoice !== undefined) data.denoiseVoice = Boolean(params.denoiseVoice);
    if (params.enhanceBeauty !== undefined) data.enhanceBeauty = Boolean(params.enhanceBeauty);
    if (params.stabilizeVolume !== undefined) data.stabilizeVolume = Boolean(params.stabilizeVolume);
    if (params.stabilizeVideo !== undefined) data.stabilizeVideo = Boolean(params.stabilizeVideo);
    if (params.useStockImages !== undefined) data.useStockImages = Boolean(params.useStockImages);
    if (params.useBackgroundMusic !== undefined) data.useBackgroundMusic = Boolean(params.useBackgroundMusic);
    if (params.useSoundEffects !== undefined) data.useSoundEffects = Boolean(params.useSoundEffects);
    if (params.useVideoEffects !== undefined) data.useVideoEffects = Boolean(params.useVideoEffects);
    if (params.toolOverridesJson !== undefined && params.toolOverridesJson && typeof params.toolOverridesJson === 'object') {
        data.toolOverridesJson = params.toolOverridesJson;
    }

    if (params.isDefault === true) {
        const effectiveProj = normalizeProjectId(existing.projectId);
        await db.videoAgentStyle.updateMany({
            where: { userId: params.userId, projectId: effectiveProj },
            data: { isDefault: false },
        });
        await clearProjectOfficialDefaultInBillingMeta(db, params.userId, effectiveProj);
        data.isDefault = true;
    } else if (params.isDefault === false) {
        data.isDefault = false;
    }

    const updated = await db.videoAgentStyle.update({
        where: { id: existing.id },
        data,
    });
    if (params.referenceAssets !== undefined) {
        const effectiveProjId = normalizeProjectId(existing.projectId);
        const prevIds = Array.isArray(existing.referenceAssets)
            ? (existing.referenceAssets as any[]).map((a) => String(a?.assetId || '').trim()).filter(Boolean)
            : [];
        const nextIds = Array.isArray(data.referenceAssets)
            ? (data.referenceAssets as any[]).map((a) => String(a?.assetId || '').trim()).filter(Boolean)
            : [];
        if (effectiveProjId && nextIds.length > 0) {
            await StudioLibraryService.linkAssetsToRequiredFolder(params.userId, effectiveProjId, nextIds).catch(() => {});
        }
        const removedIds = prevIds.filter((x) => !nextIds.includes(x));
        if (removedIds.length > 0) {
            const cleaned = await StudioLibraryService.cleanupOrphanRequiredAssets(
                params.userId,
                effectiveProjId,
                removedIds,
            ).catch(() => ({ r2KeysToDelete: [] as string[] }));
            for (const key of cleaned.r2KeysToDelete || []) {
                await deleteObjectFromR2(key).catch(() => {});
            }
        }
    }
    return toPublicStyle(updated);
}

export async function setDefaultTemplate(params: {
    userId: string;
    templateId: string;
    projectId?: string | null;
}): Promise<PublicVideoEditingStyle> {
    const db = prisma as any;
    const scopedProjectId = normalizeProjectId(params.projectId);
    const official = findOfficialTemplateBySlug(params.templateId);
    if (official) {
        await db.videoAgentStyle.updateMany({
            where: { userId: params.userId, projectId: scopedProjectId },
            data: { isDefault: false },
        });
        const userRow = await db.user.findUnique({
            where: { id: params.userId },
            select: { billingMetadata: true },
        });
        const curMeta =
            userRow?.billingMetadata && typeof userRow.billingMetadata === 'object'
                ? { ...(userRow.billingMetadata as Record<string, unknown>) }
                : {};
        const byProject =
            curMeta.defaultTemplatesByProject && typeof curMeta.defaultTemplatesByProject === 'object'
                ? { ...(curMeta.defaultTemplatesByProject as Record<string, unknown>) }
                : {};
        byProject[scopedProjectId || '_root'] = official.slug;
        await db.user.update({
            where: { id: params.userId },
            data: {
                billingMetadata: {
                    ...curMeta,
                    defaultTemplateId: official.slug,
                    defaultOfficialTemplateSlug: official.slug,
                    defaultTemplatesByProject: byProject,
                },
            },
        });
        const urls = resolveOfficialPreviewUrls(official.slug);
        return toPublicOfficialTemplate(official, {
            defaultOfficialSlug: official.slug,
            videoUrl: urls.videoUrl,
            thumbUrl: urls.thumbUrl,
        });
    }

    return updateUserEditingStyle({
        userId: params.userId,
        styleId: params.templateId,
        projectId: params.projectId,
        isDefault: true,
    });
}

export async function deleteUserEditingStyle(params: {
    userId: string;
    styleId: string;
    projectId?: string | null;
}) {
    if (findOfficialTemplateBySlug(params.styleId)) {
        throw new VideoAgentError(403, 'OFFICIAL_TEMPLATE_READONLY', 'Official templates cannot be deleted.');
    }
    const db = prisma as any;
    const scopedProjectId = normalizeProjectId(params.projectId);
    const existing = await db.videoAgentStyle.findFirst({
        where: {
            id: params.styleId,
            userId: params.userId,
            projectId: scopedProjectId,
        },
    });
    if (!existing) {
        throw new VideoAgentError(404, 'STYLE_NOT_FOUND', 'Template not found.');
    }
    const prevAssetIds = Array.isArray(existing.referenceAssets)
        ? (existing.referenceAssets as any[]).map((a) => String(a?.assetId || '').trim()).filter(Boolean)
        : [];
    await db.videoAgentStyle.delete({ where: { id: existing.id } });
    if (existing.isDefault) {
        await clearProjectOfficialDefaultInBillingMeta(db, params.userId, scopedProjectId);
    }
    // Cascade clean private VideoAgentTemplateCapsule rows & R2 tarballs for this deleted custom template
    if (typeof db.videoAgentTemplateCapsule?.findMany === 'function') {
        const staleCaps: any[] = await db.videoAgentTemplateCapsule
            .findMany({
                where: { userId: params.userId, templateId: existing.id },
                select: { id: true, capsuleR2Key: true },
            })
            .catch(() => []);
        if (staleCaps.length > 0) {
            for (const c of staleCaps) {
                if (c?.capsuleR2Key) {
                    await deleteObjectFromR2(String(c.capsuleR2Key)).catch(() => {});
                }
            }
            await db.videoAgentTemplateCapsule
                .deleteMany({ where: { userId: params.userId, templateId: existing.id } })
                .catch(() => {});
        }
    }
    if (prevAssetIds.length > 0) {
        const cleaned = await StudioLibraryService.cleanupOrphanRequiredAssets(
            params.userId,
            scopedProjectId,
            prevAssetIds,
        ).catch(() => ({ r2KeysToDelete: [] as string[] }));
        for (const key of cleaned.r2KeysToDelete || []) {
            await deleteObjectFromR2(key).catch(() => {});
        }
    }
    return { deleted: true, id: existing.id };
}

export async function resolveEditingStyleForJob(params: {
    userId: string;
    styleId: string;
    projectId?: string | null;
}): Promise<PublicVideoEditingStyle> {
    const db = prisma as any;
    const scopedProjectId = normalizeProjectId(params.projectId);

    const official = findOfficialTemplateBySlug(params.styleId);
    if (official) {
        const [cap, userRow] = await Promise.all([
            typeof db.videoAgentTemplateCapsule?.findUnique === 'function'
                ? db.videoAgentTemplateCapsule
                      .findUnique({
                          where: {
                              userId_projectId_templateId: {
                                  userId: params.userId,
                                  projectId: scopedProjectId,
                                  templateId: official.slug,
                              },
                          },
                      })
                      .catch(() => null)
                : Promise.resolve(null),
            typeof db.user?.findUnique === 'function'
                ? db.user
                      .findUnique({
                          where: { id: params.userId },
                          select: { billingMetadata: true },
                      })
                      .catch(() => null)
                : Promise.resolve(null),
        ]);
        const urls = resolveOfficialPreviewUrls(official.slug);
        const defaultOfficialSlug = getDefaultOfficialSlugFromBillingMeta(userRow?.billingMetadata, scopedProjectId);
        return toPublicOfficialTemplate(official, {
            defaultOfficialSlug,
            videoUrl: urls.videoUrl,
            thumbUrl: urls.thumbUrl,
            hasCapsule: Boolean(cap && Number(cap.renderCount || 0) > 0),
            capsuleSummaryMd: cap?.learnedSummaryMd || null,
            capsuleRenderCount: cap?.renderCount || 0,
        });
    }

    const row = await db.videoAgentStyle.findFirst({
        where: {
            id: params.styleId,
            userId: params.userId,
            projectId: scopedProjectId,
        },
    });
    if (!row) {
        throw new VideoAgentError(404, 'STYLE_NOT_FOUND', 'Selected template not found.');
    }
    const cap =
        typeof db.videoAgentTemplateCapsule?.findUnique === 'function'
            ? await db.videoAgentTemplateCapsule
                  .findUnique({
                      where: {
                          userId_projectId_templateId: {
                              userId: params.userId,
                              projectId: scopedProjectId,
                              templateId: String(row.id),
                          },
                      },
                  })
                  .catch(() => null)
            : null;
    const pub = toPublicStyle(row, cap);
    // Re-validate ownership on read as defense-in-depth
    validateStyleReferenceAssets({
        userId: params.userId,
        rawAssets: pub.referenceAssets,
    });
    return pub;
}

import { prisma } from '@workspace/db';
import { StudioLibraryService } from '@workspace/social-media';
import { deleteObjectFromR2 } from '../../../../services/storage/r2-storage';
import { VideoAgentError, normalizeProjectId } from './video-agent.service';
import {
    ValidatedAttachment,
    assertSafeSkillInstructions,
    validateStyleReferenceAssets,
} from './video-agent-guard';

export interface PublicVideoEditingStyle {
    id: string;
    name: string;
    description: string | null;
    guidelinesPrompt: string;
    referenceAssets: ValidatedAttachment[];
    defaultSkillIds: string[];
    preferredAspectRatio: string | null;
    preferredVoiceMode: string | null;
    preferredVoiceId: string | null;
    learnedNotesMd: string | null;
    usageCount: number;
    isDefault: boolean;
    lastUsedAt: string | null;
    createdAt: string;
}

export { validateStyleReferenceAssets };

function toPublicStyle(row: any): PublicVideoEditingStyle {
    const rawRefs = Array.isArray(row.referenceAssets) ? row.referenceAssets : [];
    return {
        id: String(row.id),
        name: String(row.name),
        description: row.description ? String(row.description) : null,
        guidelinesPrompt: String(row.guidelinesPrompt || ''),
        referenceAssets: rawRefs,
        defaultSkillIds: Array.isArray(row.defaultSkillIds) ? row.defaultSkillIds.map(String) : [],
        preferredAspectRatio: row.preferredAspectRatio ? String(row.preferredAspectRatio) : null,
        preferredVoiceMode: row.preferredVoiceMode ? String(row.preferredVoiceMode) : null,
        preferredVoiceId: row.preferredVoiceId ? String(row.preferredVoiceId) : null,
        learnedNotesMd: row.learnedNotesMd ? String(row.learnedNotesMd) : null,
        usageCount: Number(row.usageCount || 0),
        isDefault: Boolean(row.isDefault),
        lastUsedAt: row.lastUsedAt ? new Date(row.lastUsedAt).toISOString() : null,
        createdAt: row.createdAt ? new Date(row.createdAt).toISOString() : new Date().toISOString(),
    };
}

export async function listUserEditingStyles(params: {
    userId: string;
    projectId?: string | null;
    search?: string;
}): Promise<PublicVideoEditingStyle[]> {
    const db = prisma as any;
    const scopedProjectId = normalizeProjectId(params.projectId);
    const rows: any[] = await db.videoAgentStyle.findMany({
        where: { userId: params.userId, projectId: scopedProjectId },
        orderBy: [{ isDefault: 'desc' }, { updatedAt: 'desc' }],
    });

    const q = (params.search || '').trim().toLowerCase();
    const mapped = rows.map(toPublicStyle);
    if (!q) return mapped;
    return mapped.filter((s) =>
        `${s.name} ${s.description || ''} ${s.guidelinesPrompt}`.toLowerCase().includes(q)
    );
}

export async function createUserEditingStyle(params: {
    userId: string;
    projectId?: string | null;
    name: string;
    description?: string;
    guidelinesPrompt: string;
    referenceAssets?: unknown[];
    defaultSkillIds?: string[];
    preferredAspectRatio?: string;
    preferredVoiceMode?: string;
    preferredVoiceId?: string;
    isDefault?: boolean;
}): Promise<PublicVideoEditingStyle> {
    const name = String(params.name || '').trim();
    if (name.length < 2 || name.length > 80) {
        throw new VideoAgentError(400, 'INVALID_STYLE_NAME', 'Editing style name must be 2-80 characters.');
    }
    const guidelinesPrompt = assertSafeSkillInstructions(String(params.guidelinesPrompt || ''));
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
    }

    const row = await db.videoAgentStyle.create({
        data: {
            userId: params.userId,
            projectId: scopedProjectId,
            name,
            description: params.description ? String(params.description).trim() : null,
            guidelinesPrompt,
            referenceAssets,
            defaultSkillIds: Array.isArray(params.defaultSkillIds)
                ? params.defaultSkillIds.map(String).slice(0, 20)
                : [],
            preferredAspectRatio: params.preferredAspectRatio ? String(params.preferredAspectRatio) : null,
            preferredVoiceMode: params.preferredVoiceMode ? String(params.preferredVoiceMode) : null,
            preferredVoiceId: params.preferredVoiceId ? String(params.preferredVoiceId) : null,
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
    referenceAssets?: unknown[];
    defaultSkillIds?: string[];
    preferredAspectRatio?: string | null;
    preferredVoiceMode?: string | null;
    preferredVoiceId?: string | null;
    isDefault?: boolean;
}): Promise<PublicVideoEditingStyle> {
    const db = prisma as any;
    const scopedProjectId = normalizeProjectId(params.projectId);
    const existing = await db.videoAgentStyle.findFirst({
        where: {
            id: params.styleId,
            userId: params.userId,
            ...(scopedProjectId ? { projectId: scopedProjectId } : {}),
        },
    });
    if (!existing) {
        throw new VideoAgentError(404, 'STYLE_NOT_FOUND', 'Editing style not found.');
    }

    const data: Record<string, unknown> = {};
    if (params.name !== undefined) {
        const name = String(params.name).trim();
        if (name.length < 2 || name.length > 80) {
            throw new VideoAgentError(400, 'INVALID_STYLE_NAME', 'Editing style name must be 2-80 characters.');
        }
        data.name = name;
    }
    if (params.description !== undefined) {
        data.description = params.description ? String(params.description).trim() : null;
    }
    if (params.guidelinesPrompt !== undefined) {
        data.guidelinesPrompt = assertSafeSkillInstructions(String(params.guidelinesPrompt));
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
    if (params.preferredAspectRatio !== undefined) data.preferredAspectRatio = params.preferredAspectRatio || null;
    if (params.preferredVoiceMode !== undefined) data.preferredVoiceMode = params.preferredVoiceMode || null;
    if (params.preferredVoiceId !== undefined) data.preferredVoiceId = params.preferredVoiceId || null;

    if (params.isDefault === true) {
        await db.videoAgentStyle.updateMany({
            where: { userId: params.userId, projectId: normalizeProjectId(existing.projectId) },
            data: { isDefault: false },
        });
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

export async function deleteUserEditingStyle(params: {
    userId: string;
    styleId: string;
    projectId?: string | null;
}) {
    const db = prisma as any;
    const scopedProjectId = normalizeProjectId(params.projectId);
    const existing = await db.videoAgentStyle.findFirst({
        where: {
            id: params.styleId,
            userId: params.userId,
            ...(scopedProjectId ? { projectId: scopedProjectId } : {}),
        },
    });
    if (!existing) {
        throw new VideoAgentError(404, 'STYLE_NOT_FOUND', 'Editing style not found.');
    }
    const prevAssetIds = Array.isArray(existing.referenceAssets)
        ? (existing.referenceAssets as any[]).map((a) => String(a?.assetId || '').trim()).filter(Boolean)
        : [];
    await db.videoAgentStyle.delete({ where: { id: existing.id } });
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
    const row = await db.videoAgentStyle.findFirst({
        where: {
            id: params.styleId,
            userId: params.userId,
            ...(scopedProjectId ? { projectId: scopedProjectId } : {}),
        },
    });
    if (!row) {
        throw new VideoAgentError(404, 'STYLE_NOT_FOUND', 'Selected editing style not found.');
    }
    const pub = toPublicStyle(row);
    // Re-validate ownership on read as defense-in-depth
    validateStyleReferenceAssets({
        userId: params.userId,
        rawAssets: pub.referenceAssets,
    });
    return pub;
}

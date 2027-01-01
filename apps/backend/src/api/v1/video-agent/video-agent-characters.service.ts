import { prisma } from '@workspace/db';
import { WorkerAutoscalerService } from '../../../services/infra/worker-autoscaler.service';
import { deleteObjectFromR2, isR2Configured } from '../../../services/storage/r2-storage';
import { assertSafeSkillInstructions } from './video-agent-guard';
import {
    VideoAgentError,
    VideoAgentProvider,
    getProviderDisplayName,
    normalizeProjectId,
    selectBestProjectAgentAccount,
} from './video-agent.service';

export interface CharacterVisualSpec {
    archetype: 'chibi_creator' | 'studio_founder' | 'minimal_mascot' | 'cartoon_expert';
    headShape: 'round' | 'oval' | 'square';
    skinTone: string;
    hairStyle: 'spiky' | 'short_parted' | 'curly' | 'bob' | 'bald' | 'ponytail';
    hairColor: string;
    outfitStyle: 'hoodie' | 'blazer' | 'tshirt' | 'sweater';
    outfitColor: string;
    accentColor: string;
    bgColor: string;
    glasses: 'none' | 'round' | 'square';
    headphones: boolean;
    beard: 'none' | 'stubble' | 'short_beard';
    expression: 'friendly' | 'confident' | 'excited' | 'thoughtful';
}

export interface PublicVideoAgentCharacter {
    id: string;
    projectId: string;
    name: string;
    descriptionPrompt: string;
    visualSpecJson: CharacterVisualSpec;
    characterCode: string | null;
    generatedByProvider: string | null;
    previewImageKey: string | null;
    previewImageUrl: string | null;
    createdAt: string;
    updatedAt: string;
}

export interface PublicCharacterGenerationSession {
    id: string;
    sessionId: string;
    projectId: string;
    provider: string;
    providerLabel: string;
    existingCharacterId: string | null;
    descriptionPrompt: string;
    status: 'queued' | 'running' | 'ready' | 'failed';
    progressMessage: string | null;
    suggestedName: string | null;
    visualSpecJson: CharacterVisualSpec;
    characterCode: string | null;
    previewImageKey: string | null;
    previewImageUrl: string | null;
    errorMessage: string | null;
    createdAt: string;
    updatedAt: string;
}

const DEFAULT_VISUAL_SPEC: CharacterVisualSpec = {
    archetype: 'chibi_creator',
    headShape: 'round',
    skinTone: '#F1C27D',
    hairStyle: 'spiky',
    hairColor: '#1E1B18',
    outfitStyle: 'hoodie',
    outfitColor: '#1E3A5F',
    accentColor: '#F97316',
    bgColor: '#2B1810',
    glasses: 'none',
    headphones: false,
    beard: 'short_beard',
    expression: 'confident',
};

const MAX_CHARACTER_CODE_CHARS = 120_000;

export function sanitizeVisualSpec(raw: any, fallback: CharacterVisualSpec = DEFAULT_VISUAL_SPEC): CharacterVisualSpec {
    const obj = raw && typeof raw === 'object' ? raw : {};
    const pickEnum = <T extends string>(val: unknown, allowed: readonly T[], def: T): T => {
        const s = String(val || '').toLowerCase().trim() as T;
        return allowed.includes(s) ? s : def;
    };
    const pickHex = (val: unknown, def: string): string => {
        const s = String(val || '').trim();
        return /^#[0-9a-fA-F]{6}$/.test(s) ? s : def;
    };

    return {
        archetype: pickEnum(obj.archetype, ['chibi_creator', 'studio_founder', 'minimal_mascot', 'cartoon_expert'], fallback.archetype),
        headShape: pickEnum(obj.headShape, ['round', 'oval', 'square'], fallback.headShape),
        skinTone: pickHex(obj.skinTone, fallback.skinTone),
        hairStyle: pickEnum(obj.hairStyle, ['spiky', 'short_parted', 'curly', 'bob', 'bald', 'ponytail'], fallback.hairStyle),
        hairColor: pickHex(obj.hairColor, fallback.hairColor),
        outfitStyle: pickEnum(obj.outfitStyle, ['hoodie', 'blazer', 'tshirt', 'sweater'], fallback.outfitStyle),
        outfitColor: pickHex(obj.outfitColor, fallback.outfitColor),
        accentColor: pickHex(obj.accentColor, fallback.accentColor),
        bgColor: pickHex(obj.bgColor, fallback.bgColor),
        glasses: pickEnum(obj.glasses, ['none', 'round', 'square'], fallback.glasses),
        headphones: typeof obj.headphones === 'boolean' ? obj.headphones : fallback.headphones,
        beard: pickEnum(obj.beard, ['none', 'stubble', 'short_beard'], fallback.beard),
        expression: pickEnum(obj.expression, ['friendly', 'confident', 'excited', 'thoughtful'], fallback.expression),
    };
}

export function sanitizeCharacterCode(raw: unknown): string | null {
    if (raw === undefined || raw === null) return null;
    const code = String(raw).trim();
    if (!code) return null;
    if (code.length > MAX_CHARACTER_CODE_CHARS) {
        throw new VideoAgentError(400, 'CHARACTER_CODE_TOO_LARGE', 'Character component code exceeds size limit.');
    }
    return code;
}

function toPublicCharacter(row: any): PublicVideoAgentCharacter {
    return {
        id: String(row.id),
        projectId: String(row.projectId || ''),
        name: String(row.name || 'Creator Character'),
        descriptionPrompt: String(row.descriptionPrompt || ''),
        visualSpecJson: sanitizeVisualSpec(row.visualSpecJson),
        characterCode: row.characterCode ? String(row.characterCode) : null,
        generatedByProvider: row.generatedByProvider ? String(row.generatedByProvider) : null,
        previewImageKey: row.previewImageKey ? String(row.previewImageKey) : null,
        previewImageUrl: row.previewImageUrl ? String(row.previewImageUrl) : null,
        createdAt: row.createdAt ? new Date(row.createdAt).toISOString() : new Date().toISOString(),
        updatedAt: row.updatedAt ? new Date(row.updatedAt).toISOString() : new Date().toISOString(),
    };
}

function toPublicCharacterSession(row: any): PublicCharacterGenerationSession {
    const prov = String(row.provider || 'ANTIGRAVITY') as VideoAgentProvider;
    const rawStatus = String(row.status || 'queued').toLowerCase();
    const status =
        rawStatus === 'ready' || rawStatus === 'failed' || rawStatus === 'running'
            ? rawStatus
            : 'queued';
    return {
        id: String(row.id),
        sessionId: String(row.id),
        projectId: String(row.projectId || ''),
        provider: prov,
        providerLabel: getProviderDisplayName(prov),
        existingCharacterId: row.existingCharacterId ? String(row.existingCharacterId) : null,
        descriptionPrompt: String(row.descriptionPrompt || ''),
        status,
        progressMessage: row.progressMessage ? String(row.progressMessage) : null,
        suggestedName: row.suggestedName ? String(row.suggestedName) : null,
        visualSpecJson: sanitizeVisualSpec(row.visualSpecJson),
        characterCode: row.characterCode ? String(row.characterCode) : null,
        previewImageKey: row.previewImageKey ? String(row.previewImageKey) : null,
        previewImageUrl: row.previewImageUrl ? String(row.previewImageUrl) : null,
        errorMessage: row.errorMessage ? String(row.errorMessage) : null,
        createdAt: row.createdAt ? new Date(row.createdAt).toISOString() : new Date().toISOString(),
        updatedAt: row.updatedAt ? new Date(row.updatedAt).toISOString() : new Date().toISOString(),
    };
}

export async function listUserCharacters(params: {
    userId: string;
    projectId?: string | null;
    search?: string;
}): Promise<PublicVideoAgentCharacter[]> {
    const db = prisma as any;
    const scopedProjectId = normalizeProjectId(params.projectId);
    const rows: any[] = await db.videoAgentCharacter.findMany({
        where: { userId: params.userId, projectId: scopedProjectId },
        orderBy: [{ updatedAt: 'desc' }, { createdAt: 'desc' }],
    });
    const mapped = rows.map(toPublicCharacter);
    const q = (params.search || '').trim().toLowerCase();
    if (!q) return mapped;
    return mapped.filter((c) => `${c.name} ${c.descriptionPrompt}`.toLowerCase().includes(q));
}

export async function startCharacterPreviewSession(params: {
    userId: string;
    projectId?: string | null;
    descriptionPrompt: string;
    existingCharacterId?: string;
    preferredProvider?: VideoAgentProvider;
}): Promise<PublicCharacterGenerationSession> {
    const descriptionPrompt = assertSafeSkillInstructions(String(params.descriptionPrompt || ''));
    if (descriptionPrompt.length < 4) {
        throw new VideoAgentError(400, 'INVALID_CHARACTER_PROMPT', 'Describe your character (appearance, gender, style, outfit).');
    }

    const db = prisma as any;
    const scopedProjectId = normalizeProjectId(params.projectId);
    let combinedPrompt = descriptionPrompt;

    if (params.existingCharacterId) {
        const existing = await db.videoAgentCharacter.findFirst({
            where: {
                id: String(params.existingCharacterId),
                userId: params.userId,
                projectId: scopedProjectId,
            },
        });
        if (!existing) {
            throw new VideoAgentError(404, 'CHARACTER_NOT_FOUND', 'Character not found in this project.');
        }
        combinedPrompt = `${String(existing.descriptionPrompt || '')}. Apply requested edit: ${descriptionPrompt}`;
    }

    const { account } = await selectBestProjectAgentAccount(db, {
        userId: params.userId,
        projectId: scopedProjectId,
        preferredProvider: params.preferredProvider,
    });

    const session = await db.videoAgentCharacterSession.create({
        data: {
            userId: params.userId,
            projectId: scopedProjectId,
            agentAccountId: account.id,
            provider: account.provider,
            existingCharacterId: params.existingCharacterId ? String(params.existingCharacterId) : null,
            descriptionPrompt: combinedPrompt,
            status: 'queued',
            progressMessage: `Queued for ${getProviderDisplayName(account.provider as VideoAgentProvider)}...`,
            expiresAt: new Date(Date.now() + 10 * 60 * 1000),
        },
    });

    void WorkerAutoscalerService.wakeForRenderDemand('character_gen').catch(() => {});

    return toPublicCharacterSession(session);
}

export async function getCharacterPreviewSession(params: {
    userId: string;
    projectId?: string | null;
    sessionId: string;
}): Promise<PublicCharacterGenerationSession> {
    const db = prisma as any;
    const scopedProjectId = normalizeProjectId(params.projectId);
    const row = await db.videoAgentCharacterSession.findFirst({
        where: {
            id: String(params.sessionId),
            userId: params.userId,
            projectId: scopedProjectId,
        },
    });
    if (!row) {
        throw new VideoAgentError(404, 'CHARACTER_SESSION_NOT_FOUND', 'Character generation session was not found.');
    }
    return toPublicCharacterSession(row);
}

export async function createUserCharacter(params: {
    userId: string;
    projectId?: string | null;
    name: string;
    descriptionPrompt: string;
    visualSpecJson?: unknown;
    characterCode?: string | null;
    generatedByProvider?: string | null;
    previewImageKey?: string | null;
    previewImageUrl?: string | null;
}): Promise<PublicVideoAgentCharacter> {
    const name = String(params.name || '').trim();
    if (name.length < 2 || name.length > 60) {
        throw new VideoAgentError(400, 'INVALID_CHARACTER_NAME', 'Character name must be 2-60 characters.');
    }
    const descriptionPrompt = assertSafeSkillInstructions(String(params.descriptionPrompt || ''));
    if (descriptionPrompt.length < 4) {
        throw new VideoAgentError(400, 'INVALID_CHARACTER_PROMPT', 'Describe your character first.');
    }

    const scopedProjectId = normalizeProjectId(params.projectId);
    const visualSpec = sanitizeVisualSpec(params.visualSpecJson);
    const characterCode = sanitizeCharacterCode(params.characterCode);
    const generatedByProvider = params.generatedByProvider ? String(params.generatedByProvider).trim().slice(0, 40) : null;
    const previewKey = params.previewImageKey ? String(params.previewImageKey).trim() : null;
    const previewUrl = params.previewImageUrl ? String(params.previewImageUrl).trim() : null;

    if (previewKey && !previewKey.startsWith(`video-agent-characters/${params.userId}/`)) {
        throw new VideoAgentError(403, 'CHARACTER_ASSET_OWNERSHIP_DENIED', 'Preview key does not belong to your account.');
    }
    if (!characterCode && !previewKey) {
        throw new VideoAgentError(400, 'CHARACTER_PREVIEW_REQUIRED', 'Generate the character with your CLI agent before saving.');
    }

    const db = prisma as any;
    const row = await db.videoAgentCharacter.create({
        data: {
            userId: params.userId,
            projectId: scopedProjectId,
            name,
            descriptionPrompt,
            visualSpecJson: visualSpec,
            characterCode,
            generatedByProvider,
            previewImageKey: previewKey,
            previewImageUrl: previewUrl,
        },
    });
    return toPublicCharacter(row);
}

export async function updateUserCharacter(params: {
    userId: string;
    projectId?: string | null;
    characterId: string;
    name?: string;
    descriptionPrompt?: string;
    visualSpecJson?: unknown;
    characterCode?: string | null;
    generatedByProvider?: string | null;
    previewImageKey?: string | null;
    previewImageUrl?: string | null;
}): Promise<PublicVideoAgentCharacter> {
    const db = prisma as any;
    const scopedProjectId = normalizeProjectId(params.projectId);
    const existing = await db.videoAgentCharacter.findFirst({
        where: { id: params.characterId, userId: params.userId, projectId: scopedProjectId },
    });
    if (!existing) {
        throw new VideoAgentError(404, 'CHARACTER_NOT_FOUND', 'Character not found in this project.');
    }

    const data: Record<string, any> = {};
    if (params.name !== undefined) {
        const name = String(params.name).trim();
        if (name.length < 2 || name.length > 60) {
            throw new VideoAgentError(400, 'INVALID_CHARACTER_NAME', 'Character name must be 2-60 characters.');
        }
        data.name = name;
    }
    if (params.descriptionPrompt !== undefined) {
        data.descriptionPrompt = assertSafeSkillInstructions(String(params.descriptionPrompt));
    }
    if (params.visualSpecJson !== undefined) {
        data.visualSpecJson = sanitizeVisualSpec(params.visualSpecJson, sanitizeVisualSpec(existing.visualSpecJson));
    }
    if (params.characterCode !== undefined) {
        data.characterCode = sanitizeCharacterCode(params.characterCode);
    }
    if (params.generatedByProvider !== undefined) {
        data.generatedByProvider = params.generatedByProvider
            ? String(params.generatedByProvider).trim().slice(0, 40)
            : null;
    }
    if (params.previewImageKey !== undefined) {
        const pk = params.previewImageKey ? String(params.previewImageKey).trim() : null;
        if (pk && !pk.startsWith(`video-agent-characters/${params.userId}/`)) {
            throw new VideoAgentError(403, 'CHARACTER_ASSET_OWNERSHIP_DENIED', 'Preview key does not belong to your account.');
        }
        const oldPreviewKey = existing.previewImageKey ? String(existing.previewImageKey) : null;
        data.previewImageKey = pk;
        data.previewImageUrl = params.previewImageUrl ? String(params.previewImageUrl).trim() : null;
        if (oldPreviewKey && pk && oldPreviewKey !== pk && isR2Configured()) {
            deleteObjectFromR2(oldPreviewKey).catch(() => {});
        }
    }

    const updated = await db.videoAgentCharacter.update({
        where: { id: existing.id },
        data,
    });
    return toPublicCharacter(updated);
}

export async function deleteUserCharacter(params: {
    userId: string;
    projectId?: string | null;
    characterId: string;
}): Promise<{ deleted: true; characterId: string }> {
    const db = prisma as any;
    const scopedProjectId = normalizeProjectId(params.projectId);
    const existing = await db.videoAgentCharacter.findFirst({
        where: { id: params.characterId, userId: params.userId, projectId: scopedProjectId },
    });
    if (!existing) {
        throw new VideoAgentError(404, 'CHARACTER_NOT_FOUND', 'Character not found in this project.');
    }
    await db.videoAgentCharacter.delete({ where: { id: existing.id } });
    if (existing.previewImageKey && isR2Configured()) {
        deleteObjectFromR2(String(existing.previewImageKey)).catch(() => {});
    }
    return { deleted: true, characterId: existing.id };
}

export async function resolveCharacterForJob(params: {
    userId: string;
    projectId?: string | null;
    characterId: string;
}): Promise<PublicVideoAgentCharacter> {
    const db = prisma as any;
    const scopedProjectId = normalizeProjectId(params.projectId);
    const row = await db.videoAgentCharacter.findFirst({
        where: { id: params.characterId, userId: params.userId, projectId: scopedProjectId },
    });
    if (!row) {
        throw new VideoAgentError(404, 'CHARACTER_NOT_FOUND', 'Selected speaking character was not found in this project.');
    }
    return toPublicCharacter(row);
}

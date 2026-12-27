import crypto from 'crypto';
import { prisma } from '@workspace/db';
import { deleteObjectFromR2, isR2Configured, uploadBufferToR2 } from '../../../services/storage/r2-storage';
import { assertSafeSkillInstructions } from './video-agent-guard';
import { VideoAgentError, normalizeProjectId } from './video-agent.service';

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
    previewImageKey: string | null;
    previewImageUrl: string | null;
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

function sanitizeVisualSpec(raw: any, fallback: CharacterVisualSpec = DEFAULT_VISUAL_SPEC): CharacterVisualSpec {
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

function heuristicCharacterSpec(prompt: string, base: CharacterVisualSpec = DEFAULT_VISUAL_SPEC): CharacterVisualSpec {
    const p = prompt.toLowerCase();
    const spec: CharacterVisualSpec = { ...base };
    if (/\b(founder|ceo|suit|blazer|corporate|expert)\b/.test(p)) {
        spec.archetype = 'studio_founder';
        spec.outfitStyle = 'blazer';
        spec.outfitColor = '#1E293B';
        spec.bgColor = '#EEF2FF';
    } else if (/\b(mascot|robot|bot|minimal)\b/.test(p)) {
        spec.archetype = 'minimal_mascot';
    } else if (/\b(t-?shirt|tee|casual)\b/.test(p)) {
        spec.outfitStyle = 'tshirt';
    } else if (/\b(hoodie|street|creator)\b/.test(p)) {
        spec.outfitStyle = 'hoodie';
    }

    if (/\b(round glasses|round specs|harry potter)\b/.test(p)) spec.glasses = 'round';
    else if (/\b(glasses|specs|eyewear|sunglasses)\b/.test(p)) spec.glasses = 'square';
    else if (/\b(no glasses|remove glasses|without glasses)\b/.test(p)) spec.glasses = 'none';

    if (/\b(no headphones|remove headphones|without headphones)\b/.test(p)) spec.headphones = false;
    else if (/\b(headphones|headset|earphones|podcaster)\b/.test(p)) spec.headphones = true;

    if (/\b(clean shaven|no beard|female|woman|girl|without beard)\b/.test(p)) spec.beard = 'none';
    else if (/\b(stubble)\b/.test(p)) spec.beard = 'stubble';
    else if (/\b(beard|goatee|facial hair)\b/.test(p)) spec.beard = 'short_beard';

    if (/\b(curly|afro)\b/.test(p)) spec.hairStyle = 'curly';
    else if (/\b(bob|woman|female|girl)\b/.test(p)) spec.hairStyle = 'bob';
    else if (/\b(ponytail)\b/.test(p)) spec.hairStyle = 'ponytail';
    else if (/\b(bald|shaved head)\b/.test(p)) spec.hairStyle = 'bald';
    else if (/\b(short hair|parted|clean cut|professional)\b/.test(p)) spec.hairStyle = 'short_parted';

    if (/\b(orange)\b/.test(p)) spec.outfitColor = '#EA580C';
    else if (/\b(blue|navy|cobalt)\b/.test(p)) spec.outfitColor = '#1D4ED8';
    else if (/\b(red|crimson)\b/.test(p)) spec.outfitColor = '#DC2626';
    else if (/\b(green|emerald)\b/.test(p)) spec.outfitColor = '#047857';
    else if (/\b(black|dark hoodie|dark suit)\b/.test(p)) spec.outfitColor = '#18181B';
    else if (/\b(white|cream)\b/.test(p)) spec.outfitColor = '#E4E4E7';
    else if (/\b(purple|violet)\b/.test(p)) spec.outfitColor = '#6D28D9';

    if (/\b(fair|light skin|pale)\b/.test(p)) spec.skinTone = '#FAD4B8';
    else if (/\b(deep brown|dark skin)\b/.test(p)) spec.skinTone = '#8D5524';
    else if (/\b(tan|wheatish|indian|warm)\b/.test(p)) spec.skinTone = '#D99B66';

    if (/\b(excited|hyped|energetic)\b/.test(p)) spec.expression = 'excited';
    else if (/\b(thoughtful|serious|calm)\b/.test(p)) spec.expression = 'thoughtful';
    else if (/\b(smile|smiling|happy|friendly)\b/.test(p)) spec.expression = 'friendly';

    return spec;
}

async function generateSpecAndImagePromptWithLlm(params: {
    descriptionPrompt: string;
    existingSpec?: CharacterVisualSpec;
}): Promise<{ visualSpecJson: CharacterVisualSpec; imagePrompt: string; suggestedName: string }> {
    const fallbackSpec = heuristicCharacterSpec(params.descriptionPrompt, params.existingSpec);
    const defaultResult = {
        visualSpecJson: fallbackSpec,
        imagePrompt: `Clean flat vector 2D character bust illustration centered front-facing for animated explainer video: ${params.descriptionPrompt}. Bold crisp dark outlines, solid warm studio background, expressive eyes, mouth relaxed ready for lip-sync, no text, no watermarks.`,
        suggestedName: 'Studio Host',
    };

    const openaiKey = (process.env.OPENAI_API_KEY || '').trim();
    if (!openaiKey) return defaultResult;

    try {
        const res = await fetch('https://api.openai.com/v1/chat/completions', {
            method: 'POST',
            headers: {
                'Content-Type': 'application/json',
                Authorization: `Bearer ${openaiKey}`,
            },
            body: JSON.stringify({
                model: 'gpt-4o-mini',
                temperature: 0.25,
                response_format: { type: 'json_object' },
                messages: [
                    {
                        role: 'system',
                        content: [
                            'You design consistent 2D animated presenter characters for short-form reels and explainers.',
                            'Return strict JSON with keys: suggestedName (2-3 words max), imagePrompt (concise vivid prompt for front-facing bust avatar illustration with zero text), and visualSpecJson.',
                            'visualSpecJson keys: archetype (chibi_creator|studio_founder|minimal_mascot|cartoon_expert), headShape (round|oval|square), skinTone (#RRGGBB), hairStyle (spiky|short_parted|curly|bob|bald|ponytail), hairColor (#RRGGBB), outfitStyle (hoodie|blazer|tshirt|sweater), outfitColor (#RRGGBB), accentColor (#RRGGBB), bgColor (#RRGGBB), glasses (none|round|square), headphones (boolean), beard (none|stubble|short_beard), expression (friendly|confident|excited|thoughtful).',
                            params.existingSpec
                                ? `Preserve unchanged traits from previous spec: ${JSON.stringify(params.existingSpec)}`
                                : '',
                        ]
                            .filter(Boolean)
                            .join(' '),
                    },
                    {
                        role: 'user',
                        content: params.descriptionPrompt,
                    },
                ],
            }),
            signal: AbortSignal.timeout(8_000),
        });
        if (!res.ok) return defaultResult;
        const data: any = await res.json();
        const rawText = String(data?.choices?.[0]?.message?.content || '').trim();
        const parsed = JSON.parse(rawText);
        return {
            visualSpecJson: sanitizeVisualSpec(parsed.visualSpecJson, fallbackSpec),
            imagePrompt:
                typeof parsed.imagePrompt === 'string' && parsed.imagePrompt.trim().length > 12
                    ? `${parsed.imagePrompt.trim()} Clean 2D vector illustration front-facing bust, crisp bold outlines, zero text or letters.`
                    : defaultResult.imagePrompt,
            suggestedName:
                typeof parsed.suggestedName === 'string' && parsed.suggestedName.trim().length >= 2
                    ? parsed.suggestedName.trim().slice(0, 40)
                    : defaultResult.suggestedName,
        };
    } catch {
        return defaultResult;
    }
}

async function generatePortraitToR2(params: {
    userId: string;
    projectId: string;
    imagePrompt: string;
}): Promise<{ previewImageKey: string | null; previewImageUrl: string | null }> {
    const openaiKey = (process.env.OPENAI_API_KEY || '').trim();
    if (!openaiKey || !isR2Configured()) {
        return { previewImageKey: null, previewImageUrl: null };
    }

    try {
        const models = ['gpt-image-1', 'dall-e-3'] as const;
        for (const model of models) {
            const payload: Record<string, unknown> = {
                model,
                prompt: params.imagePrompt,
                n: 1,
                size: '1024x1024',
            };
            if (model === 'dall-e-3') {
                payload.response_format = 'b64_json';
                payload.quality = 'standard';
            }

            const res = await fetch('https://api.openai.com/v1/images/generations', {
                method: 'POST',
                headers: {
                    'Content-Type': 'application/json',
                    Authorization: `Bearer ${openaiKey}`,
                },
                body: JSON.stringify(payload),
                signal: AbortSignal.timeout(25_000),
            });
            if (!res.ok) continue;
            const data: any = await res.json();
            const b64 = data?.data?.[0]?.b64_json;
            if (typeof b64 !== 'string' || !b64) continue;
            const buf = Buffer.from(b64, 'base64');
            if (buf.length < 512) continue;

            const key = `video-agent-characters/${params.userId}/${params.projectId || 'default'}/${crypto.randomUUID()}.png`;
            const uploaded = await uploadBufferToR2(buf, key, 'image/png');
            return {
                previewImageKey: uploaded.key,
                previewImageUrl: uploaded.url,
            };
        }
    } catch {
        // Non-fatal: Flutter & Remotion fall back cleanly to deterministic vector rig preview
    }

    return { previewImageKey: null, previewImageUrl: null };
}

function toPublicCharacter(row: any): PublicVideoAgentCharacter {
    return {
        id: String(row.id),
        projectId: String(row.projectId || ''),
        name: String(row.name || 'Creator Character'),
        descriptionPrompt: String(row.descriptionPrompt || ''),
        visualSpecJson: sanitizeVisualSpec(row.visualSpecJson),
        previewImageKey: row.previewImageKey ? String(row.previewImageKey) : null,
        previewImageUrl: row.previewImageUrl ? String(row.previewImageUrl) : null,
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

export async function generateCharacterPreview(params: {
    userId: string;
    projectId?: string | null;
    descriptionPrompt: string;
    existingCharacterId?: string;
}): Promise<{
    descriptionPrompt: string;
    suggestedName: string;
    visualSpecJson: CharacterVisualSpec;
    previewImageKey: string | null;
    previewImageUrl: string | null;
}> {
    const descriptionPrompt = assertSafeSkillInstructions(String(params.descriptionPrompt || ''));
    if (descriptionPrompt.length < 4) {
        throw new VideoAgentError(400, 'INVALID_CHARACTER_PROMPT', 'Describe your character (appearance, outfit, vibe).');
    }
    const scopedProjectId = normalizeProjectId(params.projectId);
    let existingSpec: CharacterVisualSpec | undefined;
    let combinedPrompt = descriptionPrompt;

    if (params.existingCharacterId) {
        const db = prisma as any;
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
        existingSpec = sanitizeVisualSpec(existing.visualSpecJson);
        combinedPrompt = `${String(existing.descriptionPrompt || '')}. Apply requested edit: ${descriptionPrompt}`;
    }

    const aiPlan = await generateSpecAndImagePromptWithLlm({
        descriptionPrompt: combinedPrompt,
        existingSpec,
    });
    const preview = await generatePortraitToR2({
        userId: params.userId,
        projectId: scopedProjectId,
        imagePrompt: aiPlan.imagePrompt,
    });

    return {
        descriptionPrompt: combinedPrompt,
        suggestedName: aiPlan.suggestedName,
        visualSpecJson: aiPlan.visualSpecJson,
        previewImageKey: preview.previewImageKey,
        previewImageUrl: preview.previewImageUrl,
    };
}

export async function createUserCharacter(params: {
    userId: string;
    projectId?: string | null;
    name: string;
    descriptionPrompt: string;
    visualSpecJson?: unknown;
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
    let visualSpec = params.visualSpecJson
        ? sanitizeVisualSpec(params.visualSpecJson, heuristicCharacterSpec(descriptionPrompt))
        : null;
    let previewKey = params.previewImageKey ? String(params.previewImageKey).trim() : null;
    let previewUrl = params.previewImageUrl ? String(params.previewImageUrl).trim() : null;

    if (previewKey && !previewKey.startsWith(`video-agent-characters/${params.userId}/`)) {
        throw new VideoAgentError(403, 'CHARACTER_ASSET_OWNERSHIP_DENIED', 'Preview key does not belong to your account.');
    }

    if (!visualSpec) {
        const generated = await generateCharacterPreview({
            userId: params.userId,
            projectId: scopedProjectId,
            descriptionPrompt,
        });
        visualSpec = generated.visualSpecJson;
        if (!previewKey) {
            previewKey = generated.previewImageKey;
            previewUrl = generated.previewImageUrl;
        }
    }

    const db = prisma as any;
    const row = await db.videoAgentCharacter.create({
        data: {
            userId: params.userId,
            projectId: scopedProjectId,
            name,
            descriptionPrompt,
            visualSpecJson: visualSpec,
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
    editPrompt?: string;
    descriptionPrompt?: string;
    visualSpecJson?: unknown;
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

    const editPrompt = typeof params.editPrompt === 'string' ? params.editPrompt.trim() : '';
    if (editPrompt) {
        const safeEdit = assertSafeSkillInstructions(editPrompt);
        const oldPreviewKey = existing.previewImageKey ? String(existing.previewImageKey) : null;
        const revised = await generateCharacterPreview({
            userId: params.userId,
            projectId: scopedProjectId,
            descriptionPrompt: safeEdit,
            existingCharacterId: existing.id,
        });
        data.descriptionPrompt = revised.descriptionPrompt;
        data.visualSpecJson = revised.visualSpecJson;
        if (revised.previewImageKey) {
            data.previewImageKey = revised.previewImageKey;
            data.previewImageUrl = revised.previewImageUrl;
            if (oldPreviewKey && isR2Configured()) {
                deleteObjectFromR2(oldPreviewKey).catch(() => {});
            }
        }
    } else {
        if (params.descriptionPrompt !== undefined) {
            data.descriptionPrompt = assertSafeSkillInstructions(String(params.descriptionPrompt));
        }
        if (params.visualSpecJson !== undefined) {
            data.visualSpecJson = sanitizeVisualSpec(params.visualSpecJson, sanitizeVisualSpec(existing.visualSpecJson));
        }
        if (params.previewImageKey !== undefined) {
            const pk = params.previewImageKey ? String(params.previewImageKey).trim() : null;
            if (pk && !pk.startsWith(`video-agent-characters/${params.userId}/`)) {
                throw new VideoAgentError(403, 'CHARACTER_ASSET_OWNERSHIP_DENIED', 'Preview key does not belong to your account.');
            }
            data.previewImageKey = pk;
            data.previewImageUrl = params.previewImageUrl ? String(params.previewImageUrl).trim() : null;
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

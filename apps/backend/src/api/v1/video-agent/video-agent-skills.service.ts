import { prisma } from '@workspace/db';
import { VideoAgentError } from './video-agent.service';
import { assertSafeSkillInstructions } from './video-agent-guard';
import { BUILT_IN_VIDEO_SKILLS, BuiltInVideoSkill } from './video-agent-skills-catalog';

export interface PublicVideoSkill {
    id: string;
    slug: string;
    name: string;
    category: string;
    source: string;
    isBase: boolean;
    isCustom: boolean;
    description: string;
    instructionsMd: string;
    tags: string[];
}

export const SKILL_CATEGORIES = [
    { id: 'base', label: 'Base Building Blocks' },
    { id: '2d_animation', label: '2D Animation' },
    { id: '3d_cgi', label: '3D Objects & PBR' },
    { id: 'reel_engine', label: 'Reel Engine' },
    { id: 'scripting', label: 'Scripting & Hooks' },
    { id: 'audio_voice', label: 'Audio & Voice' },
    { id: 'visuals_seo', label: 'Visuals & SEO' },
    { id: 'custom', label: 'My Custom Skills' },
];

function slugify(input: string): string {
    return String(input || '')
        .toLowerCase()
        .trim()
        .replace(/[^a-z0-9]+/g, '-')
        .replace(/^-+|-+$/g, '')
        .slice(0, 60);
}

function builtInToPublic(s: BuiltInVideoSkill): PublicVideoSkill {
    return {
        id: `builtin:${s.slug}`,
        slug: s.slug,
        name: s.name,
        category: s.category,
        source: s.source,
        isBase: s.isBase,
        isCustom: false,
        description: s.description,
        instructionsMd: s.instructionsMd,
        tags: s.tags,
    };
}

function customToPublic(row: any): PublicVideoSkill {
    return {
        id: String(row.id),
        slug: String(row.slug),
        name: String(row.name),
        category: String(row.category || 'custom'),
        source: 'user_custom',
        isBase: false,
        isCustom: true,
        description: String(row.description || ''),
        instructionsMd: String(row.instructionsMd || ''),
        tags: Array.isArray(row.tags) ? row.tags.map(String) : [],
    };
}

export async function listUserVideoSkills(params: {
    userId: string;
    companyId: string;
    search?: string;
    category?: string;
}): Promise<{ skills: PublicVideoSkill[]; categories: typeof SKILL_CATEGORIES }> {
    const db = prisma as any;
    const customRows: any[] = await db.videoAgentSkill.findMany({
        where: { userId: params.userId, companyId: params.companyId },
        orderBy: { createdAt: 'desc' },
    });

    const combined: PublicVideoSkill[] = [
        ...BUILT_IN_VIDEO_SKILLS.map(builtInToPublic),
        ...customRows.map(customToPublic),
    ];

    const category = (params.category || '').trim().toLowerCase();
    const search = (params.search || '').trim().toLowerCase();

    const filtered = combined.filter((skill) => {
        if (category && category !== 'all') {
            if (category === 'custom') {
                if (!skill.isCustom) return false;
            } else if (skill.category.toLowerCase() !== category) {
                return false;
            }
        }
        if (search) {
            const haystack = `${skill.name} ${skill.slug} ${skill.description} ${skill.tags.join(' ')}`.toLowerCase();
            if (!haystack.includes(search)) return false;
        }
        return true;
    });

    return { skills: filtered, categories: SKILL_CATEGORIES };
}

export async function createCustomVideoSkill(params: {
    userId: string;
    companyId: string;
    name: string;
    description: string;
    instructionsMd: string;
    category?: string;
    tags?: string[];
}): Promise<PublicVideoSkill> {
    const name = String(params.name || '').trim();
    const description = String(params.description || '').trim();
    const instructionsMd = String(params.instructionsMd || '').trim();

    if (name.length < 3) {
        throw new VideoAgentError(400, 'INVALID_SKILL_NAME', 'Skill name must be at least 3 characters.');
    }
    if (instructionsMd.length < 10) {
        throw new VideoAgentError(400, 'INVALID_SKILL_INSTRUCTIONS', 'Please write detailed skill instructions (at least 10 characters).');
    }
    assertSafeSkillInstructions(instructionsMd);

    const baseSlug = slugify(name) || `custom-skill-${Date.now()}`;
    const db = prisma as any;
    const existing = await db.videoAgentSkill.findFirst({
        where: { userId: params.userId, slug: baseSlug },
        select: { id: true },
    });
    const slug = existing ? `${baseSlug}-${Date.now().toString(36).slice(-4)}` : baseSlug;

    const tags = Array.isArray(params.tags)
        ? params.tags.map((t) => String(t).trim().toLowerCase()).filter(Boolean).slice(0, 12)
        : [];

    const row = await db.videoAgentSkill.create({
        data: {
            companyId: params.companyId,
            userId: params.userId,
            slug,
            name,
            category: params.category ? String(params.category).trim().toLowerCase() : 'custom',
            description: description || name,
            instructionsMd,
            tags,
        },
    });
    return customToPublic(row);
}

export async function updateCustomVideoSkill(params: {
    userId: string;
    companyId: string;
    skillId: string;
    name?: string;
    description?: string;
    instructionsMd?: string;
    tags?: string[];
}): Promise<PublicVideoSkill> {
    const db = prisma as any;
    const existing = await db.videoAgentSkill.findFirst({
        where: { id: params.skillId, userId: params.userId, companyId: params.companyId },
    });
    if (!existing) {
        throw new VideoAgentError(404, 'SKILL_NOT_FOUND', 'Custom skill not found.');
    }

    const safeInstructions = params.instructionsMd
        ? assertSafeSkillInstructions(String(params.instructionsMd))
        : undefined;

    const updated = await db.videoAgentSkill.update({
        where: { id: existing.id },
        data: {
            ...(params.name ? { name: String(params.name).trim() } : {}),
            ...(params.description !== undefined ? { description: String(params.description).trim() } : {}),
            ...(safeInstructions ? { instructionsMd: safeInstructions } : {}),
            ...(Array.isArray(params.tags)
                ? { tags: params.tags.map((t) => String(t).trim().toLowerCase()).filter(Boolean).slice(0, 12) }
                : {}),
        },
    });
    return customToPublic(updated);
}

export async function deleteCustomVideoSkill(params: {
    userId: string;
    companyId: string;
    skillId: string;
}): Promise<{ deleted: true; id: string }> {
    const db = prisma as any;
    const existing = await db.videoAgentSkill.findFirst({
        where: { id: params.skillId, userId: params.userId, companyId: params.companyId },
        select: { id: true },
    });
    if (!existing) {
        throw new VideoAgentError(404, 'SKILL_NOT_FOUND', 'Custom skill not found.');
    }
    await db.videoAgentSkill.delete({ where: { id: existing.id } });
    return { deleted: true, id: existing.id };
}

/**
 * Resolves the exact skill bundle injected into a render job's sandbox:
 * - Always includes all 5 Base Building-Block skills.
 * - Adds any built-in or owning-user custom skills explicitly selected by the user.
 * - Never leaks another user's custom skills.
 */
export async function resolveSkillsForJob(params: {
    userId: string;
    companyId: string;
    skillIds?: string[];
}): Promise<Array<{ slug: string; name: string; category: string; isBase: boolean; instructionsMd: string }>> {
    const baseSkills = BUILT_IN_VIDEO_SKILLS.filter((s) => s.isBase).map((s) => ({
        slug: s.slug,
        name: s.name,
        category: s.category,
        isBase: true,
        instructionsMd: s.instructionsMd,
    }));

    const seen = new Set(baseSkills.map((s) => s.slug));
    const resolved = [...baseSkills];
    const ids = Array.isArray(params.skillIds) ? params.skillIds.map(String).filter(Boolean) : [];
    if (ids.length === 0) return resolved;

    const builtInMap = new Map(BUILT_IN_VIDEO_SKILLS.map((s) => [`builtin:${s.slug}`, s]));
    const customIds: string[] = [];

    for (const id of ids) {
        const bi = builtInMap.get(id) || BUILT_IN_VIDEO_SKILLS.find((s) => s.slug === id);
        if (bi) {
            if (!seen.has(bi.slug)) {
                seen.add(bi.slug);
                resolved.push({
                    slug: bi.slug,
                    name: bi.name,
                    category: bi.category,
                    isBase: bi.isBase,
                    instructionsMd: bi.instructionsMd,
                });
            }
        } else {
            customIds.push(id);
        }
    }

    if (customIds.length > 0) {
        const db = prisma as any;
        const rows: any[] = await db.videoAgentSkill.findMany({
            where: {
                id: { in: customIds },
                userId: params.userId,
                companyId: params.companyId,
            },
        });
        for (const row of rows) {
            if (!seen.has(row.slug)) {
                seen.add(row.slug);
                resolved.push({
                    slug: row.slug,
                    name: row.name,
                    category: row.category || 'custom',
                    isBase: false,
                    instructionsMd: row.instructionsMd,
                });
            }
        }
    }

    return resolved;
}

import { bumpNamespaceVersion, getNamespaceVersion, getOrSetCacheJson, prisma } from '@workspace/db';

function normalizeProjId(projectId?: string | null): string {
    return String(projectId || '').trim();
}

export interface ProjectVideoBrandContext {
    projectId: string;
    projectName: string;
    tone: string;
    targetAudience: string;
    primaryColor?: string;
    secondaryColor?: string;
    brandFont?: string;
    spokenLanguage?: { code: string; label: string; script: string; scriptMode?: string; directive?: string };
    textLanguage?: { code: string; label: string; script: string; scriptMode?: string; directive?: string };
    forbiddenWords: string[];
    visualStyleSummary?: string;
    promptContext?: string;
}

export interface ProjectVideoLearningContext {
    projectId: string;
    brandContext: ProjectVideoBrandContext | null;
    learnedPreferencesMd: string | null;
    preferredVoiceId: string | null;
    preferredAspectRatio: string | null;
    preferredStyleName: string | null;
    preferenceBullets: string[];
}

interface ExtractedPrefSignal {
    key: string;
    text: string;
    weightBoost: number;
    payload?: Record<string, unknown>;
}

/**
 * Extracts structured, durable editing/style/voice/language preference signals from
 * a user's revision prompt, changed settings, and job instructions.
 */
export function extractVideoPreferenceSignals(params: {
    prompt?: string;
    revisionPrompt?: string;
    changedFields?: string[];
    instructions?: Record<string, any>;
}): ExtractedPrefSignal[] {
    const out: ExtractedPrefSignal[] = [];
    const ins = params.instructions && typeof params.instructions === 'object' ? params.instructions : {};
    const text = String(params.revisionPrompt || params.prompt || '').trim();
    const lower = text.toLowerCase();

    if (typeof ins.voiceId === 'string' && ins.voiceId.trim() && ins.voiceId !== 'auto') {
        out.push({
            key: 'video.voice_id',
            text: `Preferred AI voice model: ${ins.voiceId.trim()}`,
            weightBoost: 0.4,
            payload: { voiceId: ins.voiceId.trim(), voiceMode: ins.voiceMode || 'ai_voice' },
        });
    }
    if (typeof ins.aspectRatio === 'string' && ['9:16', '16:9', '1:1', 'original'].includes(ins.aspectRatio)) {
        out.push({
            key: 'video.aspect_ratio',
            text: `Preferred canvas aspect ratio: ${ins.aspectRatio}`,
            weightBoost: 0.3,
            payload: { aspectRatio: ins.aspectRatio },
        });
    }
    if (typeof ins.style === 'string' && ins.style.trim()) {
        out.push({
            key: 'video.style_preset',
            text: `Preferred visual style: ${ins.style.trim()}`,
            weightBoost: 0.35,
            payload: { style: ins.style.trim() },
        });
    }

    if (/\b(bigger|larger|bold|clean|high[- ]contrast|readable)\b.*\b(caption|subtitle|text|font)\b|\b(caption|subtitle)s?\b.*\b(bigger|larger|bold|high[- ]contrast)\b/i.test(lower)) {
        out.push({
            key: 'video.captions',
            text: 'Creator prefers large, bold, high-contrast kinetic captions inside safe zones.',
            weightBoost: 0.6,
        });
    } else if (/\b(small|subtle|minimal)\b.*\b(caption|subtitle)\b/i.test(lower)) {
        out.push({
            key: 'video.captions',
            text: 'Creator prefers compact, understated minimal captions.',
            weightBoost: 0.6,
        });
    }

    if (/\b(hinglish|hindi)\b.*\b(english)\b|\bkeep text in english\b/i.test(lower)) {
        out.push({
            key: 'video.language_split',
            text: 'Language split preference: Conversational Hinglish/Hindi spoken voiceover paired with crisp English on-screen text and titles.',
            weightBoost: 0.8,
        });
    }

    if (/\b(faster|snappier|quicker|punchier|stronger\s*3s\s*hook|hook\s*faster|less pause)\b/i.test(lower)) {
        out.push({
            key: 'video.pacing',
            text: 'Pacing preference: High-retention fast cuts, tighter pauses, and punchy 0-2s opening hook.',
            weightBoost: 0.6,
        });
    } else if (/\b(slower|calm|relaxed|breathing room)\b/i.test(lower)) {
        out.push({
            key: 'video.pacing',
            text: 'Pacing preference: Calm, unhurried explainer cadence with comfortable visual breathing room.',
            weightBoost: 0.6,
        });
    }

    if (/\b(softer\s*music|lower\s*bgm|no\s*music|subtle\s*music|louder\s*voice|clearer\s*voice)\b/i.test(lower)) {
        out.push({
            key: 'video.audio_balance',
            text: 'Audio balance preference: Keep speech crystal-clear forward in the mix and duck/minimize background music.',
            weightBoost: 0.6,
        });
    }

    if (params.revisionPrompt && text.length >= 6) {
        out.push({
            key: 'video.last_revision_note',
            text: `Recent creator edit directive: "${text.replace(/\s+/g, ' ').slice(0, 170)}"`,
            weightBoost: 0.5,
            payload: { changedFields: Array.isArray(params.changedFields) ? params.changedFields : [] },
        });
    }

    return out;
}

/**
 * Loads strict per-project BrandVoiceProfile + AgentMemory + learned VideoAgentStyle notes.
 * Never leaks data across projects or users.
 */
export async function loadProjectVideoContextAndMemory(params: {
    userId: string;
    projectId?: string | null;
}): Promise<ProjectVideoLearningContext> {
    const scopedProjectId = normalizeProjId(params.projectId);
    const ns = `va_learning:${params.userId}:${scopedProjectId || '_root'}`;
    const ver = await getNamespaceVersion(ns).catch(() => '1');
    return getOrSetCacheJson<ProjectVideoLearningContext>(
        `va:learning:v${ver}:${params.userId}:${scopedProjectId || '_root'}`,
        45,
        () => loadProjectVideoContextAndMemoryUncached(params.userId, scopedProjectId),
        { l1CapSec: 10 },
    );
}

async function loadProjectVideoContextAndMemoryUncached(
    userId: string,
    scopedProjectId: string,
): Promise<ProjectVideoLearningContext> {
    const params = { userId, projectId: scopedProjectId };
    const db = prisma as any;

    let brandContext: ProjectVideoBrandContext | null = null;
    const bullets: string[] = [];
    let preferredVoiceId: string | null = null;
    let preferredAspectRatio: string | null = null;
    let preferredStyleName: string | null = null;

    if (scopedProjectId) {
        const loadBrandProfile = async () => {
            try {
                // Reuse canonical @workspace/social-media & @workspace/ai brand consciousness helpers when loaded
                // eslint-disable-next-line @typescript-eslint/no-var-requires
                const { getProjectBrandConsciousness, extractBrandVisualColors } = require('@workspace/social-media');
                // eslint-disable-next-line @typescript-eslint/no-var-requires
                const { getProjectContentLanguages } = require('@workspace/ai/content/multilingual');
                // eslint-disable-next-line @typescript-eslint/no-var-requires
                const { formatContentLanguageLabel, buildLanguageDirectiveText } = require('@workspace/video-contracts');
                const profile = await getProjectBrandConsciousness(scopedProjectId, params.userId).catch(() => null);
                if (profile) {
                    const langs = getProjectContentLanguages(profile);
                    const videoLang = langs?.video;
                    const textLang = langs?.textPost || langs?.carousel;
                    const visual = extractBrandVisualColors(profile);
                    return {
                        projectId: scopedProjectId,
                        projectName: String(profile.brandName || profile.projectName || 'Project'),
                        tone: String(profile.tone || 'Clear & Engaging'),
                        targetAudience: String(profile.audience || profile.targetAudience || ''),
                        ...(visual.primaryColor ? { primaryColor: visual.primaryColor } : {}),
                        ...(visual.secondaryColor ? { secondaryColor: visual.secondaryColor } : {}),
                        ...(visual.font ? { brandFont: visual.font } : {}),
                        spokenLanguage: videoLang
                            ? {
                                  code: String(videoLang.code),
                                  label: formatContentLanguageLabel(videoLang),
                                  script: String(videoLang.scriptMode || 'native'),
                                  scriptMode: String(videoLang.scriptMode || 'native'),
                                  directive: buildLanguageDirectiveText(videoLang, { format: 'video' }),
                              }
                            : undefined,
                        textLanguage: textLang
                            ? {
                                  code: String(textLang.code),
                                  label: formatContentLanguageLabel(textLang),
                                  script: String(textLang.scriptMode || 'native'),
                                  scriptMode: String(textLang.scriptMode || 'native'),
                                  directive: buildLanguageDirectiveText(textLang, { format: 'textPost' }),
                              }
                            : undefined,
                        forbiddenWords: Array.isArray(profile.forbiddenWords) ? profile.forbiddenWords.map(String) : [],
                        visualStyleSummary: visual.visualSummary || undefined,
                        promptContext:
                            typeof profile.toPromptContext === 'function'
                                ? String(profile.toPromptContext({ includeVisual: true, includeMissing: false })).slice(0, 1400)
                                : undefined,
                    };
                }
            } catch {
                // Fallback lightweight lookup if workspace packages aren't initialized in unit tests
                const proj = await db.project
                    ?.findFirst?.({ where: { id: scopedProjectId, userId: params.userId }, select: { id: true, name: true } })
                    .catch(() => null);
                if (proj) {
                    return {
                        projectId: scopedProjectId,
                        projectName: String(proj.name || 'Project'),
                        tone: 'Clear & Engaging',
                        targetAudience: '',
                        forbiddenWords: [],
                    };
                }
            }
            return null;
        };

        const [resolvedBrand, memoryRows, memStyle] = await Promise.all([
            loadBrandProfile(),
            db.agentMemory
                ?.findMany?.({
                    where: {
                        userId: params.userId,
                        projectId: scopedProjectId,
                        kind: 'preference',
                        scope: { in: ['video_studio', 'director', 'all'] },
                    },
                    orderBy: [{ weight: 'desc' }, { updatedAt: 'desc' }],
                    take: 12,
                })
                .catch(() => []) ?? [],
            db.videoAgentStyle
                ?.findFirst?.({
                    where: { userId: params.userId, projectId: scopedProjectId, learnedNotesMd: { not: null } },
                    orderBy: [{ isDefault: 'desc' }, { lastUsedAt: 'desc' }],
                    select: { learnedNotesMd: true, preferredVoiceId: true, preferredAspectRatio: true },
                })
                .catch(() => null) ?? null,
        ]);

        brandContext = resolvedBrand;

        for (const row of memoryRows || []) {
            const line = String(row?.text || '').trim();
            if (line && !bullets.includes(line)) bullets.push(line);
            const p = row?.payload && typeof row.payload === 'object' ? (row.payload as Record<string, unknown>) : null;
            if (row?.key === 'video.voice_id' && typeof p?.voiceId === 'string' && !preferredVoiceId) {
                preferredVoiceId = p.voiceId;
            }
            if (row?.key === 'video.aspect_ratio' && typeof p?.aspectRatio === 'string' && !preferredAspectRatio) {
                preferredAspectRatio = p.aspectRatio;
            }
            if (row?.key === 'video.style_preset' && typeof p?.style === 'string' && !preferredStyleName) {
                preferredStyleName = p.style;
            }
        }

        if (memStyle?.preferredVoiceId && !preferredVoiceId && memStyle.preferredVoiceId !== 'auto') {
            preferredVoiceId = String(memStyle.preferredVoiceId);
        }
        if (memStyle?.preferredAspectRatio && !preferredAspectRatio) {
            preferredAspectRatio = String(memStyle.preferredAspectRatio);
        }

        const combinedMdParts: string[] = [];
        if (bullets.length > 0) {
            combinedMdParts.push(bullets.map((b) => `- ${b}`).join('\n'));
        }
        if (memStyle?.learnedNotesMd && String(memStyle.learnedNotesMd).trim()) {
            combinedMdParts.push(String(memStyle.learnedNotesMd).trim());
        }

        return {
            projectId: scopedProjectId,
            brandContext,
            learnedPreferencesMd: combinedMdParts.length > 0 ? combinedMdParts.join('\n') : null,
            preferredVoiceId,
            preferredAspectRatio,
            preferredStyleName,
            preferenceBullets: bullets,
        };
    }

    // Root workspace fallback (no projectId)
    const memStyle =
        (await db.videoAgentStyle
            ?.findFirst?.({
                where: { userId: params.userId, projectId: scopedProjectId, learnedNotesMd: { not: null } },
                orderBy: [{ isDefault: 'desc' }, { lastUsedAt: 'desc' }],
                select: { learnedNotesMd: true, preferredVoiceId: true, preferredAspectRatio: true },
            })
            .catch(() => null));

    if (memStyle?.preferredVoiceId && !preferredVoiceId && memStyle.preferredVoiceId !== 'auto') {
        preferredVoiceId = String(memStyle.preferredVoiceId);
    }
    if (memStyle?.preferredAspectRatio && !preferredAspectRatio) {
        preferredAspectRatio = String(memStyle.preferredAspectRatio);
    }

    const combinedMdParts: string[] = [];
    if (bullets.length > 0) {
        combinedMdParts.push(bullets.map((b) => `- ${b}`).join('\n'));
    }
    if (memStyle?.learnedNotesMd && String(memStyle.learnedNotesMd).trim()) {
        combinedMdParts.push(String(memStyle.learnedNotesMd).trim());
    }

    return {
        projectId: scopedProjectId,
        brandContext,
        learnedPreferencesMd: combinedMdParts.length > 0 ? combinedMdParts.join('\n') : null,
        preferredVoiceId,
        preferredAspectRatio,
        preferredStyleName,
        preferenceBullets: bullets,
    };
}

/**
 * Records creator revision/render preferences strictly under `(userId, projectId)` into
 * AgentMemory (`video_studio`) and updates the project's learned `VideoAgentStyle.learnedNotesMd`.
 */
export async function recordVideoPreferenceSignal(params: {
    userId: string;
    projectId?: string | null;
    styleId?: string | null;
    prompt?: string;
    revisionPrompt?: string;
    changedFields?: string[];
    instructions?: Record<string, any>;
    learnedStyleNotes?: string | null;
}): Promise<{ recordedCount: number }> {
    const scopedProjectId = normalizeProjId(params.projectId);
    const db = prisma as any;
    const signals = extractVideoPreferenceSignals({
        prompt: params.prompt,
        revisionPrompt: params.revisionPrompt,
        changedFields: params.changedFields,
        instructions: params.instructions,
    });

    let recordedCount = 0;

    if (scopedProjectId && db.agentMemory) {
        for (const sig of signals) {
            try {
                const existing = await db.agentMemory.findFirst?.({
                    where: {
                        userId: params.userId,
                        projectId: scopedProjectId,
                        kind: 'preference',
                        scope: 'video_studio',
                        key: sig.key,
                    },
                });
                if (existing) {
                    const nextWeight = Math.min(5.0, Number(existing.weight || 1) + sig.weightBoost);
                    await db.agentMemory.update?.({
                        where: { id: existing.id },
                        data: {
                            text: sig.text,
                            payload: sig.payload ?? existing.payload ?? undefined,
                            weight: nextWeight,
                        },
                    });
                } else {
                    await db.agentMemory.create?.({
                        data: {
                            userId: params.userId,
                            projectId: scopedProjectId,
                            kind: 'preference',
                            scope: 'video_studio',
                            key: sig.key,
                            text: sig.text,
                            payload: sig.payload ?? undefined,
                            weight: Math.min(3.0, 1.0 + sig.weightBoost),
                        },
                    });
                }
                recordedCount++;
            } catch {
                // Non-fatal memory write error
            }
        }
    }

    // Keep project VideoAgentStyle.learnedNotesMd synchronized cleanly
    const ins = params.instructions && typeof params.instructions === 'object' ? params.instructions : {};
    const distilledLines = [
        ...signals.filter((s) => s.key !== 'video.aspect_ratio').map((s) => `- ${s.text}`),
        ...(params.learnedStyleNotes ? [String(params.learnedStyleNotes).trim()] : []),
    ].filter(Boolean);

    if (distilledLines.length > 0 && db.videoAgentStyle) {
        const mergedBlock = Array.from(new Set(distilledLines)).slice(0, 10).join('\n');
        try {
            if (params.styleId) {
                const targetStyle = await db.videoAgentStyle.findFirst?.({
                    where: { id: params.styleId, userId: params.userId, projectId: scopedProjectId },
                    select: { id: true, learnedNotesMd: true },
                });
                if (targetStyle) {
                    const prevLines = String(targetStyle.learnedNotesMd || '')
                        .split('\n')
                        .map((l) => l.trim())
                        .filter(Boolean);
                    const nextMd = Array.from(new Set([...distilledLines, ...prevLines])).slice(0, 12).join('\n');
                    await db.videoAgentStyle.update?.({
                        where: { id: targetStyle.id },
                        data: { learnedNotesMd: nextMd, lastUsedAt: new Date() },
                    });
                }
            } else {
                const autoName = 'My Personal Style (Auto)';
                const existingAuto = await db.videoAgentStyle.findFirst?.({
                    where: { userId: params.userId, projectId: scopedProjectId, name: autoName },
                    select: { id: true, learnedNotesMd: true },
                });
                if (existingAuto) {
                    const prevLines = String(existingAuto.learnedNotesMd || '')
                        .split('\n')
                        .map((l) => l.trim())
                        .filter(Boolean);
                    const nextMd = Array.from(new Set([...distilledLines, ...prevLines])).slice(0, 12).join('\n');
                    await db.videoAgentStyle.update?.({
                        where: { id: existingAuto.id },
                        data: {
                            learnedNotesMd: nextMd,
                            lastUsedAt: new Date(),
                            ...(typeof ins.aspectRatio === 'string' ? { preferredAspectRatio: ins.aspectRatio } : {}),
                            ...(typeof ins.voiceMode === 'string' ? { preferredVoiceMode: ins.voiceMode } : {}),
                            ...(typeof ins.voiceId === 'string' ? { preferredVoiceId: ins.voiceId } : {}),
                        },
                    });
                } else if (params.revisionPrompt || params.learnedStyleNotes) {
                    const count = (await db.videoAgentStyle.count?.({
                        where: { userId: params.userId, projectId: scopedProjectId },
                    })) || 0;
                    await db.videoAgentStyle.create?.({
                        data: {
                            userId: params.userId,
                            projectId: scopedProjectId,
                            name: autoName,
                            description: 'Automatically learned from your past 2D renders and preferences.',
                            guidelinesPrompt: 'Maintain consistency with my past successful 2D motion renders and caption/audio pacing.',
                            learnedNotesMd: mergedBlock,
                            usageCount: 1,
                            isDefault: count === 0,
                            lastUsedAt: new Date(),
                            preferredAspectRatio: typeof ins.aspectRatio === 'string' ? ins.aspectRatio : '9:16',
                            preferredVoiceMode: typeof ins.voiceMode === 'string' ? ins.voiceMode : 'ai_voice',
                            preferredVoiceId: typeof ins.voiceId === 'string' ? ins.voiceId : 'auto',
                        },
                    });
                }
            }
        } catch {
            // Non-fatal
        }
    }

    await bumpNamespaceVersion(`va_learning:${params.userId}:${scopedProjectId || '_root'}`);
    return { recordedCount };
}

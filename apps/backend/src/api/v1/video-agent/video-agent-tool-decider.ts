import {
    BUILT_IN_VIDEO_SKILLS,
    SANDBOX_TOOL_CAPABILITIES,
    resolveBuiltInSkillsForJob,
} from './video-agent-skills-catalog';

export type VideoArchetype =
    | 'talking_head_reel'
    | 'saas_bento_explainer'
    | 'viral_short_story'
    | 'documentary_broll_montage'
    | 'cinematic_3d_physics'
    | 'math_proof_explainer';

export type VideoExecutionRoute = 'fast_ffmpeg_ass' | 'capsule_delta' | 'creative_build';

export interface VideoToolDeciderInput {
    prompt: string;
    inputMode?: 'video' | 'script' | 'voice' | string;
    renderMode?: 'normal' | '2d' | '3d' | string;
    stylePreset?: string;
    clipCount?: number;
    useStockImages?: boolean;
    useBackgroundMusic?: boolean;
    useSoundEffects?: boolean;
    useVideoEffects?: boolean;
    enhanceMedia?: boolean;
    voiceMode?: string;
    hasSpeakingCharacter?: boolean;
    allow3D?: boolean;
    hasCapsule?: boolean;
    toolOverrides?: Record<string, unknown> | null;
}

export interface VideoToolPlan {
    archetype: VideoArchetype;
    executionRoute: VideoExecutionRoute;
    renderMode: 'normal' | '2d' | '3d';
    decidedBy: 'deterministic' | 'ai_refined';
    selectedTools: string[];
    skillSlugs: string[];
    commands: string[];
    rationale: string;
    respectOptOuts: {
        keepOriginalAudio: boolean;
        allowEnhanceMedia: boolean;
        allowStockImages: boolean;
        allowMusic: boolean;
        allowSfx: boolean;
        allow3D: boolean;
    };
}

const ARCHETYPE_DEFAULTS: Record<
    VideoArchetype,
    {
        tools: string[];
        skills: string[];
        rationale: string;
    }
> = {
    talking_head_reel: {
        tools: ['ffmpeg', 'auto_editor', 'tts_whisper', 'hyperframes', 'shortcraft', 'motionmaxxing', 'remotion', 'enhance_upscale'],
        skills: ['reel-silence-trim', 'hyperframes-callout-cards', 'reel-talking-head-card', 'reel-kinetic-captions'],
        rationale:
            'Uploaded video/talking-head reel: trim dead air with Auto-Editor, preserve & denoise original speech with Enhance-Media + Whisper, add HyperFrames metric/callout cards, and apply Shortcraft/Motionmaxxing pacing.',
    },
    saas_bento_explainer: {
        tools: ['remotion', 'gsap', 'motionmaxxing', 'lottie_motion', 'shortcraft', 'hyperframes', 'tts_whisper', 'sfx_tonejs', 'ffmpeg'],
        skills: ['bento-ui-saas-explainer', 'gsap-deterministic-timelines', 'motionmaxxing-kinetic-polish', 'hyperframes-callout-cards', 'lottie-and-framer-motion'],
        rationale:
            'SaaS / dashboard explainer: combine crisp Bento UI cards with frame-locked GSAP stagger choreography, Motionmaxxing spring/camera punches, Lottie UI icons, and Piper/Gemini studio narration.',
    },
    viral_short_story: {
        tools: ['shortcraft', 'motionmaxxing', 'hyperframes', 'gsap', 'remotion', 'tts_whisper', 'sfx_tonejs', 'ffmpeg'],
        skills: ['motionmaxxing-kinetic-polish', 'hyperframes-callout-cards', 'script-hooks-and-storytelling', 'kinetic-carousel-reels'],
        rationale:
            'Viral short-form Reel/Short: lead with 0-3s Shortcraft countdown/reframe hooks, HyperFrames hero stat cards, Motionmaxxing camera zoom-punches, and synced word captions.',
    },
    documentary_broll_montage: {
        tools: ['openverse', 'moviepy', 'ffmpeg', 'hyperframes', 'motionmaxxing', 'shortcraft', 'remotion', 'tts_whisper'],
        skills: ['stock-broll-card-compositor', 'moviepy-python-compositor', 'hyperframes-callout-cards', 'motionmaxxing-kinetic-polish'],
        rationale:
            'Documentary / archival story: source CC0/CC-BY Openverse editorial visuals & music, slice/matte B-roll with MoviePy/FFmpeg, and overlay Vox/Quote HyperFrames cards.',
    },
    cinematic_3d_physics: {
        tools: ['threejs_r3f_postprocessing', 'rapier3d', 'blender', 'sfx_tonejs', 'remotion', 'tts_whisper', 'ffmpeg'],
        skills: ['3d-pbr-cinematic-engine', '3d-world-realism-shaders', '3d-cinematic-lookdev', 'r3f-postprocessing-pipeline', 'rapier-physics-simulation', 'blender-headless-cgi', 'tonejs-and-procedural-sfx'],
        rationale:
            '3D / physics world: build PBR shaders, N8AO + Reflector water + displacement terrain in Three.js/R3F, pre-bake Rapier3D physics collisions, bake custom .glb props with Blender if needed, and synthesize ambient WAV beds.',
    },
    math_proof_explainer: {
        tools: ['manim', 'remotion', 'gsap', 'tts_whisper', 'ffmpeg'],
        skills: ['manim-math-and-geometry', 'gsap-deterministic-timelines', 'plain-script'],
        rationale:
            'Math / theorem explainer: render crisp ManimCE vector geometry scenes at 30fps, composite with Remotion + GSAP callouts and Whisper-synced explanations.',
    },
};

const VALID_TOOL_IDS = new Set(SANDBOX_TOOL_CAPABILITIES.map((t) => t.id));
const VALID_SKILL_SLUGS = new Set(BUILT_IN_VIDEO_SKILLS.map((s) => s.slug));

export function classifyVideoArchetype(input: VideoToolDeciderInput): VideoArchetype {
    const prompt = String(input.prompt || '');
    const rawMode = String(input.inputMode || 'script').toLowerCase().trim();
    const mode = rawMode === 'audio' ? 'voice' : rawMode;
    const renderMode = String(input.renderMode || '').toLowerCase().trim();
    const allow3D = input.allow3D !== false && renderMode !== 'normal' && renderMode !== '2d';
    const simplicityOnly = !allow3D || renderMode === 'normal' || /\b(simple 2d|minimalist flat|no 3d|without 3d|avoid 3d|skip 3d|plain text only)\b/i.test(prompt);

    if (!simplicityOnly) {
        if (/\b(equation|calculus|theorem|formula|integral|derivative|matrix|vector proof|coordinate plot|3blue1brown|manim|geometry proof)\b/i.test(prompt)) {
            return 'math_proof_explainer';
        }
        if (
            renderMode === '3d' ||
            input.stylePreset === '3d_studio' ||
            /\b(3d|three\.?js|webgl|rapier|physics|domino|collision|blender|\.glb|gltf|custom 3d model|3d product|jet engine|rocket|drone|smartphone|mechanical watch|robot arm|human heart|anatomy|architecture|jungle|cabin|desert|waterfall|ocean|n8ao|caustics|pbr|hdri|volumetric|ambient occlusion|motion blur|color grad|normal map|roughness|roblox|blocky|rbx|rule world|warning world|cutaway|cross[- ]?section|turbine|sailor\.glb|gl-html|window\.frame|lighthouse|stormy sea|paper boat|dispersion ocean|particle swarm|seamless 3d)\b/i.test(prompt)
        ) {
            return 'cinematic_3d_physics';
        }
    } else if (renderMode !== 'normal' && /\b(equation|calculus|theorem|formula|integral|derivative|matrix|vector proof|coordinate plot|3blue1brown|manim|geometry proof)\b/i.test(prompt)) {
        return 'math_proof_explainer';
    }

    if (renderMode === 'normal' || mode === 'video' || (input.clipCount && input.clipCount > 0) || /\b(talking head|raw clip|auto[- ]?editor|trim silence|podcast clip|screencast)\b/i.test(prompt)) {
        return 'talking_head_reel';
    }

    if (/\b(documentary|history|case study|news|biograph|openverse|archival|b[- ]?roll|essay)\b/i.test(prompt)) {
        return 'documentary_broll_montage';
    }

    if (/\b(saas|dashboard|app|ui|mockup|bento|software|workflow|crm|whatsapp|analytics|startup|product demo|api)\b/i.test(prompt)) {
        return 'saas_bento_explainer';
    }

    return 'viral_short_story';
}

export function buildDeterministicToolPlan(input: VideoToolDeciderInput): VideoToolPlan {
    const prompt = String(input.prompt || '');
    const rawMode = String(input.inputMode || 'script').toLowerCase().trim();
    const mode = rawMode === 'audio' ? 'voice' : rawMode;
    const rawRm = String(input.renderMode || '').toLowerCase().trim();
    const explicitRenderMode =
        rawRm === 'normal' || rawRm === '3d' || rawRm === '2d'
            ? (rawRm as 'normal' | '2d' | '3d')
            : null;
    const archetype = classifyVideoArchetype({
        ...input,
        renderMode: explicitRenderMode ?? undefined,
    });
    const resolvedRenderMode: 'normal' | '2d' | '3d' =
        explicitRenderMode ??
        (input.stylePreset === '3d_studio' || archetype === 'cinematic_3d_physics' ? '3d' : '2d');
    const preset = ARCHETYPE_DEFAULTS[archetype];

    const allow3DPlan =
        input.allow3D !== false &&
        (explicitRenderMode === '3d' || (explicitRenderMode === null && resolvedRenderMode === '3d'));
    const simplicityOnly = !allow3DPlan || /\b(simple 2d|minimalist flat|no 3d|skip 3d|plain text only)\b/i.test(prompt);
    const keepOriginalAudio =
        mode === 'video' ||
        mode === 'voice' ||
        input.voiceMode === 'original_audio' ||
        input.voiceMode === 'custom_audio';
    const allowEnhanceMedia = input.enhanceMedia !== false;
    const allowStockImages = input.useStockImages === true;
    const allowMusic = input.useBackgroundMusic === true;
    const allowSfx = input.useSoundEffects === true;
    const allow3D = allow3DPlan && !simplicityOnly;

    const toolSet = new Set<string>(preset.tools);
    if (resolvedRenderMode === 'normal') {
        // Restrict Normal tier to lightweight FFmpeg / Auto-Editor / Hyperframes / Caption Reels
        for (const heavy of ['threejs_r3f_postprocessing', 'rapier3d', 'blender', 'rbx_story_engine', 'engineering_cutaway_3d', 'gl_html_renderer', 'manim']) {
            toolSet.delete(heavy);
        }
    }
    if (!allow3D) {
        toolSet.delete('threejs_r3f_postprocessing');
        toolSet.delete('rapier3d');
        toolSet.delete('blender');
        toolSet.delete('rbx_story_engine');
        toolSet.delete('engineering_cutaway_3d');
        toolSet.delete('gl_html_renderer');
    } else {
        if (/\b(roblox|blocky|rbx|rule world|warning world|storyworld)\b/i.test(prompt)) {
            toolSet.add('rbx_story_engine');
            toolSet.add('audio_qa_suite');
        }
        if (/\b(cutaway|cross[- ]?section|engineering|mechanism|pipe|pipes|flow arrows?|drop[- ]?in|turbine|valve|sailor\.glb|rigged human)\b/i.test(prompt)) {
            toolSet.add('engineering_cutaway_3d');
        }
        if (/\b(gl-html|window\.frame|standalone three\.?js|static html three|audio[- ]?less(?: three\.?js)? loop|headless three\.?js|three\.?js html)\b/i.test(prompt)) {
            toolSet.add('gl_html_renderer');
        }
        if (/\b(blender|cycles|eevee|\.glb|gltf|custom 3d model|3d product|jet engine|rocket|drone|smartphone|mechanical watch|robot arm|human heart|anatomy|architecture)\b/i.test(prompt)) {
            toolSet.add('blender');
            toolSet.add('threejs_r3f_postprocessing');
        }
    }
    if (allowSfx || /\b(tighten pauses|align[- ]?words|mix[- ]?audio|qa[- ]?score|verify[- ]?final|urdu)\b/i.test(prompt)) {
        toolSet.add('audio_qa_suite');
    }
    if (!allowEnhanceMedia) {
        toolSet.delete('enhance_upscale');
    } else if (mode === 'video' || mode === 'voice') {
        toolSet.add('enhance_upscale');
    }
    if (allowStockImages || /\bopenverse\b/i.test(prompt)) {
        toolSet.add('openverse');
    } else if (archetype !== 'documentary_broll_montage') {
        toolSet.delete('openverse');
    }
    if (allowSfx || allowMusic) {
        toolSet.add('sfx_tonejs');
    }
    if (resolvedRenderMode !== 'normal') {
        if (/\b(gsap|timeline|stagger|svg draw)\b/i.test(prompt)) toolSet.add('gsap');
        if (/\b(moviepy|numpy|mask)\b/i.test(prompt)) toolSet.add('moviepy');
    }
    if (/\b(hyperframes?|callout|metric card|hormozi|vox)\b/i.test(prompt)) toolSet.add('hyperframes');
    if (/\b(auto[- ]?editor|trim silence|dead air|jump[- ]?cut)\b/i.test(prompt)) toolSet.add('auto_editor');

    // Base delivery toolkit before final user/template overrides (respecting explicit force_off!)
    toolSet.add('ffmpeg');
    toolSet.add('tts_whisper');
    if (resolvedRenderMode !== 'normal') {
        toolSet.add('remotion');
    }

    const requiresRemotionInNormal =
        resolvedRenderMode === 'normal' &&
        (Boolean(input.hasSpeakingCharacter && mode !== 'video') ||
            /\b(bento|remotion|dashboard|chart|timeline|split[- ]?screen|animation)\b/i.test(prompt));
    if (requiresRemotionInNormal) {
        toolSet.add('remotion');
    }

    // Apply power-user / template toolOverrides LAST so force_on and force_off are never overwritten!
    const overrides = input.toolOverrides && typeof input.toolOverrides === 'object' ? input.toolOverrides : null;
    if (overrides) {
        for (const [k, v] of Object.entries(overrides)) {
            if (!VALID_TOOL_IDS.has(k)) continue;
            if (v === false) toolSet.delete(k);
            if (v === true) {
                if (
                    resolvedRenderMode !== '3d' &&
                    ['threejs_r3f_postprocessing', 'rapier3d', 'blender', 'rbx_story_engine', 'engineering_cutaway_3d', 'gl_html_renderer'].includes(k)
                ) {
                    continue;
                }
                toolSet.add(k);
            }
        }
    }

    const forceRemotion = toolSet.has('remotion');
    const executionRoute: VideoExecutionRoute =
        resolvedRenderMode === 'normal' && !requiresRemotionInNormal && !forceRemotion && (mode === 'video' || mode === 'voice')
            ? 'fast_ffmpeg_ass'
            : input.hasCapsule
              ? 'capsule_delta'
              : 'creative_build';

    const skillSet = new Set<string>(preset.skills);
    if (input.hasSpeakingCharacter && mode !== 'video') {
        skillSet.add('split-screen-character-presenter');
        skillSet.add('character-rig-acting');
    }
    if (allowStockImages && toolSet.has('openverse')) {
        skillSet.add('stock-broll-card-compositor');
    }

    const { resolved } = resolveBuiltInSkillsForJob({
        prompt,
        stylePreset: resolvedRenderMode === '3d' ? '3d_studio' : input.stylePreset,
        enhanceMedia: allowEnhanceMedia,
        useStockImages: allowStockImages,
        useSoundEffects: allowSfx,
        useVideoEffects: input.useVideoEffects === true || toolSet.has('motionmaxxing'),
        hasSpeakingCharacter: Boolean(input.hasSpeakingCharacter && mode !== 'video'),
        inputMode: mode,
        extraSkillSlugs: [...skillSet],
    });

    const finalTools = [...toolSet].filter((id) => VALID_TOOL_IDS.has(id));
    const finalSkills = resolved
        .map((s) => s.slug)
        .filter((slug) => VALID_SKILL_SLUGS.has(slug));
    const commands = finalTools
        .map((id) => SANDBOX_TOOL_CAPABILITIES.find((t) => t.id === id)?.commandOrPackage || '')
        .filter(Boolean);

    return {
        archetype,
        executionRoute,
        renderMode: resolvedRenderMode,
        decidedBy: 'deterministic',
        selectedTools: finalTools,
        skillSlugs: finalSkills,
        commands,
        rationale: preset.rationale,
        respectOptOuts: {
            keepOriginalAudio,
            allowEnhanceMedia,
            allowStockImages,
            allowMusic,
            allowSfx,
            allow3D,
        },
    };
}

/**
 * Intelligent AI Tool Decider Agent:
 * Selects optimal tools & skills for the demanded video archetype and refines via fast
 * structured LLM pass when OPENAI_API_KEY is available (falling back cleanly to deterministic rules).
 */
export async function decideToolsForVideoJob(
    input: VideoToolDeciderInput,
    opts?: { fetchImpl?: typeof fetch }
): Promise<VideoToolPlan> {
    const basePlan = buildDeterministicToolPlan(input);
    const openaiKey = (process.env.OPENAI_API_KEY || '').trim();
    if (!openaiKey || !input.prompt?.trim()) {
        return basePlan;
    }

    const fetchFn = opts?.fetchImpl || fetch;
    try {
        const toolList = SANDBOX_TOOL_CAPABILITIES.map((t) => `${t.id}: ${t.whenToUse}`).join('\n');
        const res = await fetchFn('https://api.openai.com/v1/chat/completions', {
            method: 'POST',
            headers: {
                'Content-Type': 'application/json',
                Authorization: `Bearer ${openaiKey}`,
            },
            body: JSON.stringify({
                model: 'gpt-4o-mini',
                temperature: 0.1,
                response_format: { type: 'json_object' },
                messages: [
                    {
                        role: 'system',
                        content:
                            'You are Trimqa AI Tool Decider Agent. Given a video job prompt and installed tools, return JSON: ' +
                            '{ "additionalTools": string[], "rationale": string }. Never include 3D tools if simplicity/2D-only is requested.\nInstalled tools:\n' +
                            toolList,
                    },
                    {
                        role: 'user',
                        content: `Archetype: ${basePlan.archetype}\nInputMode: ${input.inputMode || 'script'}\nPrompt: ${input.prompt.slice(0, 1500)}`,
                    },
                ],
            }),
            signal: AbortSignal.timeout(4_000),
        });
        if (!res.ok) return basePlan;
        const data: any = await res.json();
        const parsed = JSON.parse(String(data?.choices?.[0]?.message?.content || '{}'));
        const extra = Array.isArray(parsed.additionalTools)
            ? parsed.additionalTools
                  .map(String)
                  .filter((id: string) => VALID_TOOL_IDS.has(id))
                  .filter((id: string) =>
                      basePlan.respectOptOuts.allow3D
                          ? true
                          : !['threejs_r3f_postprocessing', 'rapier3d', 'blender', 'rbx_story_engine', 'engineering_cutaway_3d', 'gl_html_renderer'].includes(id)
                  )
            : [];
        const mergedTools = [...new Set([...basePlan.selectedTools, ...extra])];
        const skillByTool = new Map<string, string[]>();
        for (const t of SANDBOX_TOOL_CAPABILITIES) {
            skillByTool.set(
                t.id,
                t.recommendedSkills.filter((s) => VALID_SKILL_SLUGS.has(s))
            );
        }
        const mergedSkills = [
            ...new Set([
                ...basePlan.skillSlugs,
                ...mergedTools.flatMap((id) => skillByTool.get(id) || []),
            ]),
        ];
        return {
            ...basePlan,
            decidedBy: 'ai_refined',
            selectedTools: mergedTools,
            skillSlugs: mergedSkills,
            commands: mergedTools
                .map((id) => SANDBOX_TOOL_CAPABILITIES.find((t) => t.id === id)?.commandOrPackage || '')
                .filter(Boolean),
            rationale:
                typeof parsed.rationale === 'string' && parsed.rationale.trim()
                    ? parsed.rationale.trim()
                    : basePlan.rationale,
        };
    } catch {
        return basePlan;
    }
}

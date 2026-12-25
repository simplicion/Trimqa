export interface BuiltInVideoSkill {
    slug: string;
    name: string;
    category: 'base' | '2d_animation' | '3d_cgi' | 'reel_engine' | 'scripting' | 'audio_voice' | 'visuals_seo';
    source: 'core_base' | 'video_editing' | 'rahul_vidat';
    isBase: boolean;
    description: string;
    tags: string[];
    instructionsMd: string;
}

export const BUILT_IN_VIDEO_SKILLS: BuiltInVideoSkill[] = [
    // ── BASE BUILDING BLOCKS (always available to CLI agents) ────────────────
    {
        slug: 'base-deterministic-frames',
        name: 'Deterministic Frame Purity',
        category: 'base',
        source: 'core_base',
        isBase: true,
        description: 'Pure frame(t) rendering with seeded randomness so every frame matches identically.',
        tags: ['base', 'determinism', 'rendering'],
        instructionsMd: [
            '# Deterministic Frame Purity (BASE)',
            '- Every visual element MUST be a pure function of time `t` (`window.renderAt(t)` or Remotion `useCurrentFrame()`).',
            '- Never use CSS transitions/animations, `setTimeout`, carried mutable counters, or unseeded `Math.random()`.',
            '- Reseed pseudo-random values per element ID so static parts never jitter across frames.',
        ].join('\n'),
    },
    {
        slug: 'base-beat-sheet',
        name: 'Beat Sheet & Storyboard',
        category: 'base',
        source: 'core_base',
        isBase: true,
        description: 'Structure any prompt into logline, timed beats, and one clear visual read per shot.',
        tags: ['base', 'storyboard', 'pacing'],
        instructionsMd: [
            '# Beat Sheet & Storyboard (BASE)',
            '- Write a crisp logline before coding scenes.',
            '- Split a 30s video into 5-7 beats; split a 60s video into 10-14 beats (max 4-6s per visual beat).',
            '- Every shot has ONE claim/read with explicit start/end time and one visual proof (chart, diagram, kinetic card, icon, or character action).',
        ].join('\n'),
    },
    {
        slug: 'base-safe-zones-type',
        name: 'Typography, Safe Zones & Restrained Palette',
        category: 'base',
        source: 'core_base',
        isBase: true,
        description: 'Lock 9:16/16:9/1:1 canvas, 30fps, clean whitespace, and a strict 2-3 color anti-AI-slop design system.',
        tags: ['base', 'typography', 'layout', 'safe-zone', 'palette', 'minimalism'],
        instructionsMd: [
            '# Typography, Safe Zones & Restrained Color Discipline (BASE)',
            '- Lock canvas strictly: `1080x1920` (9:16 Reels/Shorts), `1920x1080` (16:9 YouTube), or `1080x1080` (1:1), 30fps.',
            '- On 9:16 keep headlines and key visuals away from top 140px and bottom 280px (platform overlays).',
            '- **Anti-AI-Slop Palette Discipline (Strict Max 2-3 Colors):** Pick ONE neutral backdrop (obsidian `#0B0F17` or architectural off-white `#F5F6F8`), ONE quiet secondary surface, and strictly ONE deliberate accent color. NEVER clutter scenes with rainbow gradients, multiple competing neons, or purple-cyan-pink AI clichés.',
            '- Keep `>= 35%` clean open space around hero focal elements and keep on-screen text short (3-8 words per card).',
        ].join('\n'),
    },
    {
        slug: 'base-audio-mastering',
        name: 'Audio-First & EBU R128 Mastering',
        category: 'base',
        source: 'core_base',
        isBase: true,
        description: 'Voice-first timing, EBU R128 loudness normalization, and ducked background music.',
        tags: ['base', 'audio', 'loudness', 'ffmpeg'],
        instructionsMd: [
            '# Audio-First & EBU R128 Mastering (BASE)',
            '- Generate or align voiceover BEFORE locking final scene durations.',
            '- Normalize final mix to EBU R128 (`-14 LUFS`, true peak `-1 dBTP`).',
            '- Keep background music ducked cleanly (-18dB to -24dB relative to voice).',
        ].join('\n'),
    },
    {
        slug: 'base-render-qa-loop',
        name: 'Render QA & Contact-Sheet Loop',
        category: 'base',
        source: 'core_base',
        isBase: true,
        description: 'Verify preview stills, layout bounds, duration, and H.264/AAC MP4 before completing.',
        tags: ['base', 'qa', 'ffprobe', 'mp4'],
        instructionsMd: [
            '# Render QA & Contact-Sheet Loop (BASE)',
            '- Generate preview stills across key beats to catch clipped text, overlap, or empty frames.',
            '- Output `/workspace/out/final.mp4` as H.264 (`yuv420p`), 30fps, AAC audio if present, `-movflags +faststart`.',
            '- Run `ffprobe` to verify valid streams and expected duration; self-heal and retry up to 2 times on failure.',
        ].join('\n'),
    },

    // ── 3D OBJECTS, PBR & SHADERS (Three.js headless WebGL) ──────────────────
    {
        slug: '3d-pbr-cinematic-engine',
        name: '3D Objects, PBR, Shaders & Bloom',
        category: '3d_cgi',
        source: 'video_editing',
        isBase: false,
        description: 'Detailed Three.js 3D pipeline: procedural geometry, PBR materials, instancing, shadows, water shader, emissive lights, particles & restrained bloom.',
        tags: ['3d', 'threejs', 'pbr', 'shaders', 'bloom', 'particles', 'shadows', 'instancing'],
        instructionsMd: [
            '# 3D Studio Engine (Three.js + PBR + Shaders)',
            'Whenever creating any 3D object or 3D scene in `/workspace/project/src`, use `three` + `/workspace/project/src/lib/threeStage.ts` driven deterministically by Remotion `useCurrentFrame() / fps` (with `Config.setChromiumOpenGlRenderer("swangle")` in `remotion.config.ts`).',
            '**CRITICAL REACT LIFECYCLE RULE FOR WEBGL:** Initialize `createStudioStage(canvas, width, height, ...)` INSIDE `React.useLayoutEffect` (NOT `useEffect`) BEFORE your frame-update `useLayoutEffect`, OR draw the initial frame immediately inside the init `useLayoutEffect`. If init sits in `useEffect` and draw sits in `useLayoutEffect`, `remotion still` captures an empty black canvas on single-frame renders!',
            '',
            '## Default 8-Layer 3D Craft Stack (Apply Automatically Unless User Overrides)',
            '1. **Procedural Modeling:** Compose multi-part `LatheGeometry`, beveled `ExtrudeGeometry`, `TubeGeometry`, and custom `BufferGeometry` assemblies — never bare single-primitive spheres or boxes.',
            '2. **PBR Materials:** Use `MeshStandardMaterial` / `MeshPhysicalMaterial` (`metalness`, `roughness`, `clearcoat`, procedural micro-detail textures) lit with `PMREMGenerator` + `RoomEnvironment` IBL so surfaces feel physical.',
            '3. **Instancing:** Use `THREE.InstancedMesh` with deterministic seeded transforms for repeating ribs, architectural pillars, slats, or geometric arrays.',
            '4. **Shadow Mapping:** Enable `PCFSoftShadowMap` (`castShadow = true`, `receiveShadow = true`) with tightly fitted directional shadow camera frustums so objects sit grounded with soft contact shadows.',
            '5. **Water / Liquid / Surface Shader:** Use custom GLSL `ShaderMaterial` (`createWaterPlane` or Fresnel ripple shader) when scenes feature reflective bases, water planes, glass horizons, or fluid waves.',
            '6. **Emissive Lighting:** Place focused, subtle `emissive` accents + bounded `PointLight` bounce to carve rim light across nearby PBR bevels without over-brightening.',
            '7. **Particle System:** Drive deterministic GPU `THREE.Points` motes smoothly by `timeSec` (`frame / fps`) at low opacity (`0.25-0.45`) for atmospheric depth.',
            '8. **Restrained Bloom Post-Processing:** Use `EffectComposer` + `RenderPass` + `UnrealBloomPass` (`threshold: 0.88`, `strength: 0.28`, `radius: 0.35`) + `OutputPass` (`ACESFilmicToneMapping`) so ONLY genuine emissive highlights glow cleanly.',
            '',
            '## Color Discipline & Clarity (Never AI-Cluttered)',
            '- Restrict 3D materials to a calm studio palette of **2-3 tones maximum** (e.g., matte basalt `#141820`, brushed titanium/ceramic `#DCE3EE`, plus ONE single key accent). Avoid gaudy rainbow lighting or visual clutter.',
            '',
            '## Explicit User Simplicity Override',
            '- If the user prompt or editing style explicitly requests **simple / flat / minimal 3D** or excludes specific passes (e.g. "keep 3D simple", "no water shader", "skip particles", "no bloom", "clay matte look"), obey that instruction and toggle off those passes (e.g. `enableBloom: false`, skip water/particles) while keeping clean geometry, shadows, and lighting.',
        ].join('\n'),
    },

    // ── 2D ANIMATION & MOTION GRAPHICS (from video editing) ──────────────────
    {
        slug: '2d-animation',
        name: '2D Animation Master Workflow',
        category: '2d_animation',
        source: 'video_editing',
        isBase: false,
        description: 'Full 2D pipeline for motion graphics, silent stories, lip-sync explainers, and hand-drawn looks.',
        tags: ['2d', 'animation', 'remotion', 'easing'],
        instructionsMd: [
            '# 2D Animation Master Workflow',
            '- Pick ONE clean visual route per video: explainer/motion graphics (Remotion/HTML), silent story (Canvas+FFmpeg), or talking character (lip-sync).',
            '- Apply anticipation, ease-out starts, ease-in stops, arcs, and overlapping action.',
            '- Maintain studio restraint: 2-3 coherent colors max, crisp typography hierarchy, generous open breathing room, zero AI slop gradients or visual clutter.',
        ].join('\n'),
    },
    {
        slug: 'mma-animation',
        name: 'MMA HTML Explainer System',
        category: '2d_animation',
        source: 'video_editing',
        isBase: false,
        description: 'Seekable HTML/CSS/JS explainers with 7 themes: classic, dark, blueprint, pop, luxe, minimal, industrial.',
        tags: ['html', 'themes', 'explainer', 'b-roll'],
        instructionsMd: [
            '# MMA HTML Explainer System',
            '- Choose one locked theme token set (`classic`, `dark`, `blueprint`, `pop`, `luxe`, `minimal`, or `industrial`).',
            '- One beat = one `<section class="scene">` with 0.35s fade-through transitions and staggered entrance cues.',
            '- Annotate scenes with `data-script` narration summary for easy revision & clipping.',
        ].join('\n'),
    },
    {
        slug: 'arch-diagram',
        name: 'White-BG Architecture Diagram',
        category: '2d_animation',
        source: 'video_editing',
        isBase: false,
        description: 'Crisp SVG technical diagrams with locked node taxonomy and numbered ①②③ flow arrows.',
        tags: ['svg', 'diagram', 'architecture', 'workflow'],
        instructionsMd: [
            '# White-BG Architecture Diagram',
            '- Clean `#FFFFFF` background, clear left->right or top->bottom flow, dashed process-boundary containers.',
            '- Locked taxonomy: purple gradient for AI/LLM nodes, green border for deterministic logic, amber for decisions/artifacts.',
            '- Number the main walk ① ② ③ ... and label every arrow with what flows across it.',
        ].join('\n'),
    },
    {
        slug: 'detail-craft',
        name: 'Surface Detail & Texture Craft',
        category: '2d_animation',
        source: 'video_editing',
        isBase: false,
        description: 'Base + texture + edge layering, subtle paper grain, hatching, and depth line weights.',
        tags: ['texture', 'grain', 'illustration', 'craft'],
        instructionsMd: [
            '# Surface Detail & Texture Craft',
            '- Never leave flat lifeless boxes: layer base fill + subtle gradient/grain/grid texture + crisp edge highlight.',
            '- Use line weight hierarchy: foreground elements thicker, background elements lighter.',
        ].join('\n'),
    },
    {
        slug: 'character-rig-acting',
        name: 'Character Consistency & Acting',
        category: '2d_animation',
        source: 'video_editing',
        isBase: false,
        description: 'Reusable model sheets, offset limb timing, blinks, and expressive poses across scenes.',
        tags: ['character', 'acting', 'rig', 'consistency'],
        instructionsMd: [
            '# Character Consistency & Acting',
            '- Fix face, hair, clothes, proportions, and identity color before Scene 1 and reuse across all scenes.',
            '- Avoid twinning left/right limbs; add subtle blinks, head nods, and eye-line direction.',
        ].join('\n'),
    },

    // ── REEL ENGINE (extracted from rahul vidat) ─────────────────────────────
    {
        slug: 'reel-image2pipe-renderer',
        name: 'Playwright → FFmpeg image2pipe',
        category: 'reel_engine',
        source: 'rahul_vidat',
        isBase: false,
        description: 'Stream deterministic Chromium frames directly into FFmpeg pipe with zero temp PNG bloat.',
        tags: ['playwright', 'ffmpeg', 'image2pipe', 'performance'],
        instructionsMd: [
            '# Playwright -> FFmpeg image2pipe Renderer',
            '- Render frames sequentially via `window.renderAt(t)` and pipe PNG/JPEG buffers directly into FFmpeg stdin.',
            '- Encode H.264 `yuv420p` with `-movflags +faststart` and mux `master_audio.wav` cleanly.',
        ].join('\n'),
    },
    {
        slug: 'reel-style-matcher',
        name: 'Style Reference Profile Matcher',
        category: 'reel_engine',
        source: 'rahul_vidat',
        isBase: false,
        description: 'Match palette, contrast/saturation grade, transition duration, and pacing from a style profile.',
        tags: ['style', 'color-grade', 'pacing', 'reference'],
        instructionsMd: [
            '# Style Reference Profile Matcher',
            '- Respect target preset (`reels_9x16`, `youtube_16x9`, `square_1x1`), transition duration (0.2s-0.35s), and color grade tokens.',
            '- Keep consistent brightness, contrast, and saturation rhythm across all scenes.',
        ].join('\n'),
    },
    {
        slug: 'reel-silence-trim',
        name: 'Silence Trim & Jump-Cut Manifest',
        category: 'reel_engine',
        source: 'rahul_vidat',
        isBase: false,
        description: 'Tighten pauses (-35dB, >0.45s) into a crisp cut manifest for high-retention Reels.',
        tags: ['silence', 'jump-cut', 'retention'],
        instructionsMd: [
            '# Silence Trim & Jump-Cut Manifest',
            '- Remove dead air pauses longer than 0.45s (below -35dB) while keeping natural 80-120ms breathing edges.',
            '- Align visual beat transitions tightly with each new spoken phrase.',
        ].join('\n'),
    },
    {
        slug: 'reel-kinetic-captions',
        name: 'Whisper Word-Level Kinetic Captions',
        category: 'reel_engine',
        source: 'rahul_vidat',
        isBase: false,
        description: 'Sample-accurate word timestamps via faster-whisper synced to clean, uncluttered mobile-safe captions.',
        tags: ['whisper', 'captions', 'subtitles', 'ass', 'kinetic'],
        instructionsMd: [
            '# Whisper Word-Level Kinetic Captions',
            '- Always run `/usr/local/bin/whisper-transcribe --audio <vo_wav_or_source_mp4> --out /workspace/project/captions.json` to get millisecond `words: [{ word, start, end }]` timestamps.',
            '- Render crisp, uncluttered captions (3-4 words per chunk) highlighting only the active spoken word using the scene single accent color.',
            '- Keep bottom margin cleanly above mobile chrome (`bottom >= 200px` on 1080x1920).',
        ].join('\n'),
    },
    {
        slug: 'reel-talking-head-card',
        name: 'Talking-Head Card Compositing',
        category: 'reel_engine',
        source: 'rahul_vidat',
        isBase: false,
        description: 'Pair speaker talking-head cards seamlessly with full-screen 2D animated proof scenes.',
        tags: ['talking-head', 'card', 'composite', 'reels'],
        instructionsMd: [
            '# Talking-Head Card Compositing',
            '- Alternate between speaker focus cards (rounded border + subtle glow) and full-screen 2D explainer beats.',
            '- Keep speaker avatar/frame synced tightly with audio timestamps.',
        ].join('\n'),
    },
    {
        slug: 'reel-ig-pacing-125x',
        name: 'IG 1.25x High-Energy Pacing',
        category: 'reel_engine',
        source: 'rahul_vidat',
        isBase: false,
        description: 'Energetic 1.15x-1.25x voice tempo via pitch-preserving FFmpeg atempo for Reels/Shorts.',
        tags: ['instagram', 'tempo', 'atempo', 'shorts'],
        instructionsMd: [
            '# IG 1.25x High-Energy Pacing',
            '- Apply pitch-preserving `atempo=1.15` to `1.25` when the user asks for fast, high-retention Reels pacing.',
            '- Tighten visual transitions proportionally so audio and visuals stay locked.',
        ].join('\n'),
    },
    {
        slug: 'reel-campaign-creatives',
        name: 'Multi-Format Campaign Pack',
        category: 'reel_engine',
        source: 'rahul_vidat',
        isBase: false,
        description: 'Export matching dark/light banners (1920x1080) and carousel slide frames (1080x1350).',
        tags: ['carousel', 'banner', 'campaign', 'ads'],
        instructionsMd: [
            '# Multi-Format Campaign Pack',
            '- Reuse exact video palette, headlines, and brand logo for cohesive banner/thumbnail/carousel slide layouts.',
            '- Follow Slide 1 Problem -> Slide 2 Context -> Slide 3 Solution -> Slide 4 Proof -> Slide 5 CTA.',
        ].join('\n'),
    },

    // ── SCRIPTING, HOOKS & STORYTELLING (from video editing) ─────────────────
    {
        slug: 'script-hooks-and-storytelling',
        name: 'Hooks & 7-Rule Storytelling',
        category: 'scripting',
        source: 'video_editing',
        isBase: false,
        description: 'High-CTR opening hooks, Video Framing, tension-to-proof arcs, and chain Shorts.',
        tags: ['hooks', 'storytelling', 'script', 'retention'],
        instructionsMd: [
            '# Hooks & 7-Rule Storytelling',
            '- Open in the first 2-3 seconds with a bold pattern interrupt, curiosity gap, or concrete number.',
            '- Follow Hook -> Stakes/Problem -> Visual Proof -> Actionable Insight -> Single Clear CTA.',
        ].join('\n'),
    },
    {
        slug: 'script-doctor',
        name: 'Script Doctor & Fireship Pacing',
        category: 'scripting',
        source: 'video_editing',
        isBase: false,
        description: 'Eliminate fluff, add punchy pattern interrupts, and sharpen technical explainer pacing.',
        tags: ['pacing', 'fireship', 'retention', 'editing'],
        instructionsMd: [
            '# Script Doctor & Fireship Pacing',
            '- Cut every filler intro ("Hey guys, welcome back..."). Start right on the tension.',
            '- Change visual state every 2-4 seconds to keep retention curves flat.',
        ].join('\n'),
    },
    {
        slug: 'plain-script',
        name: 'Plain-Language Explainer',
        category: 'scripting',
        source: 'video_editing',
        isBase: false,
        description: 'Break complex topics down to crisp 16-year-old-friendly language with clear analogies.',
        tags: ['explainer', 'simple', 'clarity'],
        instructionsMd: [
            '# Plain-Language Explainer',
            '- Replace jargon with concrete everyday analogies and simple visual comparisons.',
            '- One idea per beat; never cram two concepts onto one card.',
        ].join('\n'),
    },
    {
        slug: 'teleprompter-polish',
        name: 'Teleprompter Line Polish',
        category: 'scripting',
        source: 'video_editing',
        isBase: false,
        description: 'Natural read-aloud lines under 12 words per sentence for smooth narration cadence.',
        tags: ['voiceover', 'lines', 'cadence'],
        instructionsMd: [
            '# Teleprompter Line Polish',
            '- Keep spoken lines short (<12 words in English, <10 words in Hindi/Hinglish/regional languages).',
            '- Write for the ear, not the eye: contractions, crisp verbs, intentional pauses.',
        ].join('\n'),
    },
    {
        slug: 'design-storytelling',
        name: 'UX & Product Case Study',
        category: 'scripting',
        source: 'video_editing',
        isBase: false,
        description: 'Frame product demos and UI reveals around before/after user friction and clarity.',
        tags: ['ux', 'saas', 'product', 'demo'],
        instructionsMd: [
            '# UX & Product Case Study',
            '- Contrast "The Old Painful Way" vs "The Clean Automated Way" using split-screen or morph transitions.',
            '- Highlight one measurable outcome per screen reveal.',
        ].join('\n'),
    },
    {
        slug: 'pitch',
        name: 'Startup & Demo Pitch',
        category: 'scripting',
        source: 'video_editing',
        isBase: false,
        description: 'Tight investor/customer pitch arc: pain, unfair insight, live proof, traction, ask.',
        tags: ['pitch', 'startup', 'demo', 'cta'],
        instructionsMd: [
            '# Startup & Demo Pitch',
            '- Lead with the painful market truth, introduce the product in one sentence, prove it visually, end with a direct CTA.',
        ].join('\n'),
    },

    // ── AUDIO & VOICE (from video editing + rahul vidat) ─────────────────────
    {
        slug: 'ai-voice-audio-mastery',
        name: 'AI Voice & Audio Cleanup',
        category: 'audio_voice',
        source: 'video_editing',
        isBase: false,
        description: 'Voice selection, pronunciation-safe TTS text prep, EQ/de-noise, and voice QA.',
        tags: ['voice', 'tts', 'audio', 'cleanup'],
        instructionsMd: [
            '# AI Voice & Audio Cleanup',
            '- Match voice language strictly to script language.',
            '- Spell numbers, acronyms, and brand names phonetically when feeding TTS.',
        ].join('\n'),
    },
    {
        slug: 'sound-sfx-choreography',
        name: 'SFX Cue & Ducking Sync',
        category: 'audio_voice',
        source: 'rahul_vidat',
        isBase: false,
        description: 'Sync whoosh, pop, click, ding, and alert SFX onto kinetic visual entrances.',
        tags: ['sfx', 'whoosh', 'pop', 'sync'],
        instructionsMd: [
            '# SFX Cue & Ducking Sync',
            '- Fire subtle `whoosh` on scene cuts, `pop`/`click` on card/metric reveals, and `chime`/`ding` on success/CTA beats.',
            '- Keep SFX crisp and subtle (-10dB to -16dB under voice peak).',
        ].join('\n'),
    },

    // ── VISUALS, PROMPTING & SEO (from video editing) ────────────────────────
    {
        slug: 'ai-image-generation-systems',
        name: '7-Part Visual Style Lock',
        category: 'visuals_seo',
        source: 'video_editing',
        isBase: false,
        description: 'Consistent subject, composition, lighting, palette, texture, and negative rules.',
        tags: ['style-lock', 'visuals', 'palette'],
        instructionsMd: [
            '# 7-Part Visual Style Lock',
            '- Lock subject, framing, lighting, color palette (primary + accent + surface), texture, mood, and exclusions once and reuse across all scenes.',
        ].join('\n'),
    },
    {
        slug: 'ai-video-and-stock-pipeline',
        name: 'Hybrid Shot-Sheet Assembly',
        category: 'visuals_seo',
        source: 'video_editing',
        isBase: false,
        description: 'Combine 2D vector motion, stock visuals, and kinetic data cards into a cohesive shot sheet.',
        tags: ['shot-sheet', 'b-roll', 'assembly'],
        instructionsMd: [
            '# Hybrid Shot-Sheet Assembly',
            '- Mix hero 2D kinetic scenes with clean stat callouts and visual proof overlays so pacing never stagnates.',
        ].join('\n'),
    },
    {
        slug: 'youtube-seo-discovery',
        name: 'Title, Hook & CTR Alignment',
        category: 'visuals_seo',
        source: 'video_editing',
        isBase: false,
        description: 'Ensure thumbnail poster frame, headline, and first 10 seconds deliver the exact promised payoff.',
        tags: ['seo', 'thumbnail', 'ctr', 'youtube'],
        instructionsMd: [
            '# Title, Hook & CTR Alignment',
            '- Extract a thumb-stopping poster frame (`thumb.jpg`) with bold 2-4 word contrast hook.',
            '- Ensure the first 5 seconds immediately validate the viewer expectation.',
        ].join('\n'),
    },
];

const AUTO_3D_HINT_RE = /\b(3d|three\.?js|webgl|monolith|pbr|water shader|instancing|shadow map|bloom|voxel|isometric 3d|3d object)\b/i;

export interface ResolvedSkillPayload {
    slug: string;
    name: string;
    category: string;
    isBase: boolean;
    instructionsMd: string;
}

/**
 * Pure built-in skill resolver: always includes all 5 Base Building-Block skills,
 * automatically attaches `3d-pbr-cinematic-engine` when the prompt/style mentions 3D,
 * and returns unresolved custom skill IDs for DB lookup.
 */
export function resolveBuiltInSkillsForJob(params: {
    skillIds?: string[];
    prompt?: string;
    stylePreset?: string;
}): { resolved: ResolvedSkillPayload[]; customIds: string[] } {
    const resolved: ResolvedSkillPayload[] = BUILT_IN_VIDEO_SKILLS.filter((s) => s.isBase).map((s) => ({
        slug: s.slug,
        name: s.name,
        category: s.category,
        isBase: true,
        instructionsMd: s.instructionsMd,
    }));

    const seen = new Set(resolved.map((s) => s.slug));
    const ids = Array.isArray(params.skillIds) ? params.skillIds.map(String).filter(Boolean) : [];
    if (
        (params.stylePreset === '3d_studio' || AUTO_3D_HINT_RE.test(String(params.prompt || ''))) &&
        !ids.includes('builtin:3d-pbr-cinematic-engine') &&
        !ids.includes('3d-pbr-cinematic-engine')
    ) {
        ids.push('builtin:3d-pbr-cinematic-engine');
    }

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

    return { resolved, customIds };
}

export interface BuiltInVideoSkill {
    slug: string;
    name: string;
    category: 'base' | '2d_animation' | '3d_cgi' | 'reel_engine' | 'scripting' | 'audio_voice' | 'visuals_seo' | 'carousel';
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
            '- **Default Clean Light Studio Aesthetics (Strict Max 2-3 Colors):** By default, use a bright, crisp **Studio White (`#FFFFFF` / `#F8FAFC`)** background with sharp charcoal ink (`#18181B`) and warm **Studio Orange (`#EA580C` / `#F97316`)** accent highlights + soft neutral card surfaces (`#F4F4F5`). NEVER default to dark cyan/blue-neon themes unless the user prompt explicitly asks for dark/night scenes.',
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
    {
        slug: 'base-autonomous-skill-router',
        name: 'Autonomous Skill & Tool Explorer',
        category: 'base',
        source: 'core_base',
        isBase: true,
        description: 'Always explore /opt/video-skills/INDEX.md and /opt/video-tools/CAPABILITIES.json and auto-load every matching tool & realism skill.',
        tags: ['base', 'router', 'auto-skills', 'tools', 'discovery'],
        instructionsMd: [
            '# Autonomous Skill & Tool Discovery (BASE)',
            '- Before planning scenes, inspect `/opt/video-tools/CAPABILITIES.json`, `/opt/video-skills/INDEX.md`, and `REQUEST.json.toolPlan` so you know every binary and library installed on this server.',
            '- Never rely ONLY on the user having checked UI skill boxes: match the user prompt against `/opt/video-skills/*.md` and `cat` EVERY matching skill before writing code:',
            '  - Photoreal 3D world / cabin / desert / vehicle / water / fire / trees -> read `3d-pbr-cinematic-engine.md`, `3d-world-realism-shaders.md`, `r3f-postprocessing-pipeline.md`.',
            '  - Engineering explainers / cutaways / pipes / rigged humanoid -> read `3d-engineering-cutaway-kit.md` (`./lib/realStage.ts`, `/opt/3d-assets/sailor.glb`).',
            '  - Blocky stylized 3D story shorts / Roblox-style casts -> read `3d-blocky-story-engine.md` (`/usr/local/bin/rbx-render`).',
            '  - Standalone HTML Three.js `window.frame(t)` rendering -> read `webgl-html-frame-renderer.md` (`/usr/local/bin/gl-html-render`).',
            '  - Word alignment, pause tightening, 28-sound SFX mix & QA checks -> read `audio-pacing-sfx-mastering.md` & `visual-qa-and-contact-sheet.md`.',
            '  - Rigid-body drops, collisions, gravity, dominoes, vehicles -> read `rapier-physics-simulation.md`.',
            '  - Mathematical proofs, equations, vectors, 3Blue1Brown diagrams -> read `manim-math-and-geometry.md`.',
            '  - Dead-air / silence rough cuts on uploaded talking-head clips -> use `/usr/local/bin/auto-editor` (`reel-silence-trim.md`).',
            '  - Frame-locked SVG stagger & timeline easing -> read `gsap-deterministic-timelines.md` and use `./lib/gsapTimeline.ts`.',
            '  - Instant metric/vox/comparison vector callout cards -> read `hyperframes-callout-cards.md` and `/usr/local/bin/hyperframe-render`.',
            '  - High-energy camera punch-ins, whip-pans & spring slates -> read `motionmaxxing-kinetic-polish.md` and `./lib/motionPrimitives.tsx`.',
            '  - CC0/CC-BY Openverse B-roll photos & music -> read `stock-broll-card-compositor.md` (`/workspace/assets/stock/STOCK_MANIFEST.json` or `/usr/local/bin/openverse-fetch`).',
            '  - Crisp vector micro-animations / UI badges -> read `lottie-and-framer-motion.md`.',
            '  - Procedural SFX, risers, booms, fire crackle, desert drone, wind/water ambience -> read `tonejs-and-procedural-sfx.md`.',
            '  - Python multi-clip FX / masks / B-roll assembly -> read `moviepy-python-compositor.md`.',
            '  - Custom procedural `.glb` meshes or Cycles hero stills -> read `blender-headless-cgi.md`.',
            '- Honor any explicit user simplicity override ("keep it simple", "no bloom", "flat 2D", "minimal") without forcing clutter.',
        ].join('\n'),
    },
    {
        slug: 'base-shortcraft-retention',
        name: 'Shortcraft Viral Retention & Zero-Blank Hooks',
        category: 'base',
        source: 'core_base',
        isBase: true,
        description: 'Zero-blank opening frame (t=0.00s visual hook), 2.5s visual pattern interrupts, countdown rings, and strike-through reframes using ./lib/shortcraftPrimitives.tsx.',
        tags: ['base', 'shortcraft', 'retention', 'hooks', 'countdown', 'reframe', 'frame0'],
        instructionsMd: [
            '# Shortcraft Viral Retention & Zero-Blank Opening Frame (BASE)',
            '- **ZERO-BLANK FRAME 0 MANDATE (`t = 0.00s`):** At `frame === 0` (`0.00s`), the full visual scene MUST ALREADY BE VISIBLE (`opacity >= 0.90` on background, focal visual card/subject/character/diagram, and bold curiosity headline). NEVER start on an empty background, solid black/white canvas, or `<Sequence from={15}>` fade-in where the voice speaks over an empty screen for 1-3 seconds!',
            '- **First 2.5s Pattern & Hook Motion:** Animate micro-scale (`0.95 -> 1.0`), punch-in zoom, or highlight sweep over ALREADY visible elements instead of fading from `opacity: 0`.',
            '- Never leave a static frame untouched for more than ~75 frames (2.5s): alternate layout beats, kinetic callouts, or `<StrikeReframeCard />` transitions.',
            '- Reusable primitives live in `/workspace/project/src/lib/shortcraftPrimitives.tsx` (`SlidePillHeader`, `CountdownRing`, `StrikeReframeCard`).',
        ].join('\n'),
    },
    {
        slug: 'base-voice-language-intelligence',
        name: 'Voice & Script Language Auto-Intelligence',
        category: 'base',
        source: 'core_base',
        isBase: true,
        description: 'Detects Hindi/Hinglish/regional Indian/English script languages and automatically overrides incompatible TTS voice models so pronunciation always sounds native.',
        tags: ['base', 'voice', 'tts', 'hinglish', 'hindi', 'indian', 'language', 'whisper'],
        instructionsMd: [
            '# Voice & Script Language Auto-Intelligence (BASE — ALL CLI AGENTS)',
            '- Inspect the prompt, script text, and project language settings BEFORE invoking `tts-generate`.',
            '- Detect whether narration is Pure English, Indian English, **Hinglish (Romanized Hindi + English)**, Devanagari Hindi, or another regional Indian language (Tamil, Telugu, Bengali, Marathi, Gujarati, Kannada, Malayalam, Punjabi).',
            '- **Incompatible Voice Override Rule:** NEVER feed Hindi, Hinglish, or Indian regional scripts into monolingual US-English Piper voices (`ryan`, `amy`, `lessac`) — even if `REQUEST.json.instructions.voiceId` defaults to a non-compatible ID — and NEVER feed Romanized Hinglish into Devanagari-only Piper `rohan`. Always select `auto` OR an Indian/multilingual voice (`gemini_in_kabir`, `gemini_in_ananya`, `gemini_in_aarav`, `gemini_in_meera`, `edge_in_prabhat`, `edge_in_neerja`, `edge_in_madhur`, `edge_in_swara`) and pass an explicit `--style` direction matching the dialect.',
            '- **Hinglish Natural Pronunciation:** Keep Hinglish conversational; pass `--style "Speak in crisp natural conversational Indian Hinglish tone with authentic Hindi pronunciation and clear English technical words"`. Spell rupees/symbols cleanly if needed.',
            '- **English On-Screen Text Rule:** If the prompt requests Hinglish/Hindi audio with English on-screen text (e.g. `"use Hinglish language keep text in english"`), generate spoken script in natural Hinglish while rendering all Remotion headlines, cards, and UI labels in crisp English.',
        ].join('\n'),
    },

    // ── 3D OBJECTS, PBR, PHYSICS & REALISM SHADERS ──────────────────────────
    {
        slug: '3d-pbr-cinematic-engine',
        name: '3D Objects, PBR, Shaders & Bloom',
        category: '3d_cgi',
        source: 'video_editing',
        isBase: false,
        description: 'Detailed Three.js 3D pipeline: procedural geometry, PBR materials, instancing, shadows, water shader, emissive lights, particles, N8AO & ACESFilmic bloom.',
        tags: ['3d', 'threejs', 'pbr', 'shaders', 'bloom', 'particles', 'shadows', 'instancing', 'aces'],
        instructionsMd: [
            '# 3D Studio Engine (Three.js + PBR + Shaders)',
            'Whenever creating any 3D object or 3D scene in `/workspace/project/src`, use `three` + `/workspace/project/src/lib/threeStage.ts` (or `@react-three/fiber` + `@react-three/drei` + `@react-three/postprocessing`) driven deterministically by Remotion `useCurrentFrame() / fps` (with `Config.setChromiumOpenGlRenderer("swangle")` in `remotion.config.ts`).',
            '**CRITICAL REACT LIFECYCLE RULE FOR WEBGL:** Initialize `createStudioStage(canvas, width, height, ...)` INSIDE `React.useLayoutEffect` (NOT `useEffect`) BEFORE your frame-update `useLayoutEffect`, OR draw the initial frame immediately inside the init `useLayoutEffect`. If init sits in `useEffect` and draw sits in `useLayoutEffect`, `remotion still` captures an empty black canvas on single-frame renders!',
            '',
            '## Mandatory 5-Line Pre-Code 3D Director Brief & Preview Gate',
            'Before writing 3D Three.js code for a hero/scenic shot, lock these 5 concise creative decisions internally (or in your beat plan):',
            '1. **Place & Weather:** concrete setting, atmosphere/haze density, precipitation/mist (`createAtmosphericSkyAndHaze`, `createLoopingParticleSwarm`).',
            '2. **Scale-Contrasted Hero:** one primary hero next to huge surrounding geometry (cliffs, swells, towers) so scale reads immediately.',
            '3. **Warm vs. Cool Light Split:** low directional key behind/beside the hero in warm gold/amber contrasted against cool blue/slate fill and sky bounce.',
            '4. **Single Continuous Camera Spline:** one smooth camera curve via `createSplineCurve()` with ease-in/ease-out (never jittery multi-cuts mid-glide).',
            '5. **Mid-Clip Beat / Surprise:** a purposeful motion, lightning flash (`setFlash()`), cresting wave, or reveal between 35%–65% of the shot.',
            '- **CPU SwiftShader Fast Preview Gate:** Always call `recommendRenderQuality(renderer)` (keep `recommendedSubSamples = 1` on `swiftshader`/`swangle`; never run 16x sub-frame accumulation on CPU workers). Inspect a 6-still preview sheet (`remotion still` grid or `gl-html-render --preview auto`) BEFORE full 1080p render.',
            '',
            '## Default Cinematic 3D Craft Stack (Apply Automatically Unless User Overrides)',
            '1. **Procedural Modeling & Fractal Geometry:** Compose multi-part `LatheGeometry`, beveled `ExtrudeGeometry`, `TubeGeometry`, `weatherMaterial()` triplanar wear, and recursive fractal tree branches (`createFractalTreeGroup`) — never bare flat primitives.',
            '2. **PBR Materials, Procedural Textures, Normal & Roughness Maps:** Never use flat uniform materials. Use `weatherMaterial()` or `createProceduralTexturePack()` (`map`, `normalMap`, `roughnessMap`, `displacementMap`, `alphaMap`) with `PMREMGenerator` + `RoomEnvironment` IBL so exposed chrome stays sharp (`0.14` roughness) while rust, wood grain, moss, bark, boulders, and desert sand read matte (`0.78-0.92`).',
            '3. **Displacement Mapping & Instancing:** Carve real cliffs, rocky outcrops, and sand dunes via `createDisplacementTerrainMesh()` (`displacementMap` + recomputed normals) and repeat slats, boulders, or vegetation cleanly via `THREE.InstancedMesh` (`createSeededInstancedMesh`).',
            '4. **Shadow Mapping & Ambient Occlusion (Anti-Float Grounding):** Enable `PCFSoftShadowMap` with tight directional shadow frustums (`castShadow = true`, `receiveShadow = true`) AND contact `N8AO` (`halfRes`, `aoSamples=8`) / crevice darkening so every vehicle wheel, boulder, and railing casts grounded shadows.',
            '5. **Dispersion Ocean, Synced Wave Heave & Planar Mirror Water:** For open ocean/seas/lakes with floating props, use `createProceduralOcean()` (`ω² = gk` loop-locked Gerstner swells, Beer-Lambert absorption, Schlick Fresnel, GGX sparkles, cellular crest foam + CPU `sampleWaveSurface(x, z, t)` heave). For pools or riverbeds, use `createReflectiveWaterWithCaustics()` (`THREE.Reflector` planar mirror + flow-map UV advection + `createCausticFloorMaterial()`).',
            '6. **Subsurface Scattering & Fresnel Rim Light:** Use `createSubsurfaceMaterial()` for backlit flags, canopy leaves, ferns, and fabric, and `createFresnelRimMaterial()` so silhouettes, spikes, and roll cages catch crisp edge rim light.',
            '7. **Emissive Lighting, Procedural Fire, Atmospheric Haze & Looping Particle Swarms:** Render fire with `createProceduralFireMesh()` (domain-warped FBM blackbody HDR core -> Bloom), layer atmospheric sky + height-falloff haze + lightning flash via `createAtmosphericSkyAndHaze()` + `createVolumetricShaftCone()`, and drive seamless rain/sparks/snow/embers via `createLoopingParticleSwarm()`.',
            '8. **Restrained Bloom & Filmic S-Curve Finish:** Configure `ACESFilmicToneMapping` + selective HDR `Bloom` (`threshold >= 0.88`) + `createFilmicFinishPass()` (S-curve shoulder rolloff, highlight saturation retention, subtle chroma fringe, vignette, deterministic hash grain).',
            '',
            '## Color Discipline & Clarity (Never AI-Cluttered)',
            '- Restrict 3D materials to a disciplined palette of **2-3 cohesive tones** (e.g., matte basalt `#141820`, brushed titanium `#DCE3EE`, plus ONE key accent; or desert ochre + burnt rust + slate steel). Never spray random rainbow lights.',
            '',
            '## Explicit User Simplicity Override',
            '- If the user prompt or editing style explicitly requests **simple / flat / minimal 3D** or excludes specific passes (e.g. "keep 3D simple", "no water shader", "skip particles", "no bloom", "clay matte look"), obey that instruction and toggle off those passes (`enableBloom: false`, skip water/particles/fog) while keeping clean geometry, shadows, and lighting.',
        ].join('\n'),
    },
    {
        slug: '3d-world-realism-shaders',
        name: 'Photoreal 3D Environments & Shaders (Jungle / Desert / Water / Fire)',
        category: '3d_cgi',
        source: 'core_base',
        isBase: false,
        description: 'All 19 anti-plastic realism pillars: displacement cliffs, fractal trees, alpha-masked foliage, FBM sand/rust/wood/moss maps, N8AO, Reflector water, flow maps, caustics, SSS, Fresnel, god-rays & blackbody fire.',
        tags: ['3d', 'realism', 'displacement', 'caustics', 'subsurface', 'volumetric', 'fire', 'fractal-trees', 'alpha-mask', 'flow-map', 'planar-reflection', 'fresnel', 'roughness-map', 'normal-map', 'aces'],
        instructionsMd: [
            '# Photoreal 3D World & Shader Checklist (Anti-Plastic Realism)',
            'Never prompt yourself with vague words like "make it realistic" — directly compose these concrete mechanisms from `/workspace/project/src/lib/threeStage.ts`:',
            '1. **Displacement Mapping:** Call `createDisplacementTerrainMesh({ kind: "rock" | "sand" | "moss", heightScale, segments: 72 })` to carve real cliffs, ridges, and dunes.',
            '2. **Fractal Trees, Triplanar Weathering & Alpha Masking Foliage:** Call `createFractalTreeGroup()` for recursive branching trunks + `alphaTest: 0.45` serrated leaves and `weatherMaterial(mat)` for UV-free 3D object-space dents, crevice darkening, roughness variation, and low-elevation dampness/moss.',
            '3. **Procedural Texture Triplets & 3D Turbulence Volume:** Use `createProceduralTexturePack({ kind: "wood" | "moss" | "sand" | "rust_metal" | "rock" | "bark" })` or `createTileableNoise3DTexture(32)` for seamless FBM/Worley 3D volume shaders.',
            '4. **Dispersion Ocean, Synced Wave Heave & Planar Reflection Water:** Use `createProceduralOcean()` + `sampleWaveSurface(x, z, t)` for deep swells, cellular foam & floating props, or `createReflectiveWaterWithCaustics()` (`THREE.Reflector` planar mirror + flow map) paired with `createCausticFloorMaterial()` on pools/riverbeds.',
            '5. **Subsurface Scattering (SSS) & Fresnel Rim Light:** Use `createSubsurfaceMaterial()` on sunlit flags, awnings, and leaves, and `createFresnelRimMaterial()` on armor spikes, vehicles, and hero silhouettes.',
            '6. **Atmospheric Sky, Height Haze, Looping Swarms & Filmic Finish:** Combine `createAtmosphericSkyAndHaze()` (`createHeightFogPass()`, lightning `setFlash()`), `createVolumetricShaftCone()`, `createLoopingParticleSwarm()`, `createProceduralFireMesh()`, HDR Bloom, and `createFilmicFinishPass()`.',
            '7. **Grounded Soft Shadows & AO:** Fit directional `PCFSoftShadowMap` frustum tightly (`+-12`), calibrate `normalBias: 0.03`, and enable `N8AO` (`halfRes`, `aoSamples=8`) so vehicles/cabins never float.',
        ].join('\n'),
    },
    {
        slug: '3d-cinematic-lookdev',
        name: '3D Cinematic Lookdev, HDRI Sky, AO, Motion Blur & Color Grading',
        category: '3d_cgi',
        source: 'core_base',
        isBase: false,
        description: 'Procedural noise, tangent normal maps, roughness grading, ambient occlusion, natural shading, HDRI sky IBL, soft shadows, particle simulation, volumetric god-rays, motion blur & cinematic color grading.',
        tags: [
            'lookdev',
            'procedural-noise',
            'normal-maps',
            'roughness-grading',
            'ambient-occlusion',
            'natural-shading',
            'hdri-sky',
            'soft-shadows',
            'particles',
            'volumetric-lighting',
            'motion-blur',
            'color-grading',
        ],
        instructionsMd: [
            '# 3D Cinematic Lookdev & Filmic Finishing Stack (`/workspace/project/src/lib/threeStage.ts`)',
            'Apply all 11 lookdev & compositing pillars automatically on every 3D scene unless the user explicitly asks for flat/clay minimalism:',
            '1. **Procedural Noise & Tangent Normal Maps:** Use `createStudioSurfaceTextures({ kind, baseHex })` or `createProceduralTexturePack()` (`fbm2DTileable` + Sobel tangent `normalMap`) so every metal, PCB, wood, rubber, stucco, and asphalt surface shows crisp micro-relief.',
            '2. **Roughness Grading:** Never assign uniform specular roughness across disparate materials — split brushed/anodized metal (`0.16-0.38`) from PCB (`0.34-0.54`), wood (`0.56-0.84`), rubber (`0.78-0.94`), and asphalt (`0.82-0.96`).',
            '3. **Ambient Occlusion & Natural Shading:** Ground every wheel, block, phone, and barrier with `createContactAoShadow()` + `N8AO` (`halfRes`, `aoSamples=8`) and balance warm key + cool sky hemisphere bounce + rim light.',
            '4. **Atmospheric Sky, PMREM Reflections & Height Haze:** Call `createAtmosphericSkyAndHaze(renderer, scene, ...)` (with Henyey-Greenstein sun scatter, clouds, stars, lightning `setFlash()`, and `createHeightFogPass()`) or `createProceduralHdriSky(renderer, scene, ...)` for rich equirectangular IBL.',
            '5. **Soft Shadows:** Enable `PCFSoftShadowMap` (calibrated via `recommendRenderQuality(renderer)` + `normalBias: 0.025`) with tight directional shadow frustums tracking hero subjects.',
            '6. **GPU Looping Particle Swarms & Velocity Streaks:** Layer `createLoopingParticleSwarm({ kind: "rain" | "sparks" | "snow" | "embers", loopDurationSec })` for single-draw-call seamless precipitation/sparks, plus `createParticleSystem()` for localized bursts.',
            '7. **Volumetric Lighting & 3D Turbulence:** Add `createVolumetricShaftCone()` light rays + `createTileableNoise3DTexture()` + `THREE.FogExp2` depth haze.',
            '8. **Motion Blur, Hermite Camera Splines & Velocity Feedback:** Drive smooth closed-loop camera paths with `createSplineCurve()` + `hash32()`/`fbm3D()`, plus `createMotionBlurStreakGroup()` and radial spin blur discs (keep `recommendedSubSamples = 1` on CPU `swiftshader`).',
            '9. **Filmic S-Curve Color Grading & Bloom:** Attach `createFilmicFinishPass()` (`ACESFilmicToneMapping`, highlight-preserving S-curve, warm/cool split, subtle chroma fringe, vignette, deterministic grain) + restrained HDR `Bloom` (`threshold >= 0.88`).',
        ].join('\n'),
    },
    {
        slug: 'rapier-physics-simulation',
        name: 'Rapier 3D Deterministic Physics',
        category: '3d_cgi',
        source: 'core_base',
        isBase: false,
        description: 'Deterministic fixed-timestep WASM rigid-body collisions, gravity, domino cascades, boulders, and vehicle bounces via @dimforge/rapier3d-compat & @react-three/rapier.',
        tags: ['rapier', 'physics', '3d', 'collision', 'gravity', 'rigid-body', 'simulation'],
        instructionsMd: [
            '# Deterministic Rapier 3D Physics (`/workspace/project/src/lib/rapierRig.ts`)',
            '- Always use `bakeRapierTrajectory({ bodies, totalFrames, fps: 30, floorY })` from `./lib/rapierRig` (backed by `@dimforge/rapier3d-compat`) OR step fixed `1/60s` substeps deterministically keyed by Remotion `frame`.',
            '- NEVER advance Rapier inside unseeded `useFrame(delta)` wall-clock loops — Remotion renders frames in parallel and scrubs timelines, so wall-clock delta breaks determinism.',
            '- Pair rigid-body poses directly onto Three.js meshes (`position.set(...)`, `quaternion.set(...)`) inside `useLayoutEffect`.',
        ].join('\n'),
    },
    {
        slug: 'r3f-postprocessing-pipeline',
        name: 'React Three Fiber, Drei & Postprocessing (N8AO / Bloom)',
        category: '3d_cgi',
        source: 'core_base',
        isBase: false,
        description: 'Declarative @react-three/fiber v8, @react-three/drei v9, @remotion/three <ThreeCanvas>, N8AO ambient occlusion, Bloom & ToneMapping tuned for headless swangle CPU rendering.',
        tags: ['r3f', 'drei', 'postprocessing', 'n8ao', 'ambient-occlusion', 'bloom', 'three-canvas'],
        instructionsMd: [
            '# React Three Fiber + Drei + Headless N8AO / Postprocessing',
            '- You may either use `<ThreeCanvas>` from `@remotion/three` + `@react-three/fiber` + `@react-three/drei` + `@react-three/postprocessing`, OR direct `createStudioStage` in `threeStage.ts`.',
            '- **Headless Chromium `swangle` Rule:** Keep `<N8AO quality="performance" aoSamples={8} denoiseSamples={2} halfRes aoRadius={0.6} intensity={1.6} />` and `<Bloom mipmapBlur luminanceThreshold={1.0} intensity={0.65} />` so SwiftShader CPU rasterization never stalls or drops depth.',
            '- Ensure opaque world meshes keep `depthWrite={true}` so `N8AO` reads accurate corners and wheel wells.',
        ].join('\n'),
    },
    {
        slug: 'blender-headless-cgi',
        name: 'Blender 4.2 LTS Headless CGI & GLB Asset Baker',
        category: '3d_cgi',
        source: 'core_base',
        isBase: false,
        description: 'Use headless /usr/local/bin/blender --background --python to bake custom complex .glb meshes for Three.js or render Cycles hero stills under CPU limits.',
        tags: ['blender', 'cycles', 'eevee', 'glb', 'gltf', '3d-asset', 'cgi'],
        instructionsMd: [
            '# Blender 4.2 LTS Headless CGI (`/usr/local/bin/blender`)',
            '- Run headless Python modeling scripts via `blender --background --python /tmp/build_asset.py`.',
            '- **CPU NODE GUARDRAIL (NO GPU):** This container runs on CPU (no CUDA/OptiX). NEVER Cycles-render 1,800 frames for a 60s video (that takes hours!).',
            '- **Recommended Fast Hybrid Pattern:** Use Blender Python (`bpy`) for complex Boolean architecture, beveled mechanical chassis, sculptures, or terrain `.glb` export (`bpy.ops.export_scene.gltf(...)`) -> load the resulting `.glb` straight into Three.js / `@react-three/drei` `useGLTF` for 30fps animated lighting, camera flythroughs, water, fire, and Bloom in ~2 minutes; OR render 1–3 high-resolution Cycles hero stills (`samples=32`, OpenImageDenoise ON) and animate parallax/2D callouts in Remotion.',
        ].join('\n'),
    },
    {
        slug: '3d-blocky-story-engine',
        name: 'Blocky 3D Story Engine (/opt/rbx-studio)',
        category: '3d_cgi',
        source: 'core_base',
        isBase: false,
        description: 'Parametric blocky 3D character engine with rigged avatars, expressions, crowds, 16+ clips, 7 parametric sets, day/dusk/night looks & rbx-render CLI.',
        tags: ['rbx', 'roblox', 'blocky', '3d-story', 'avatars', 'sets', 'storyboard', 'remotion'],
        instructionsMd: [
            '# Blocky 3D Story Engine (`/opt/rbx-studio` & `/usr/local/bin/rbx-render`)',
            '- Use `/opt/rbx-studio` via `/usr/local/bin/rbx-render --project-dir /workspace/rbx-project --project-name story` whenever creating stylized blocky 3D story shorts or multi-character narrative worlds.',
            '- **Zero Interactive Gates:** Generate narration script (`script.txt`), synthesize speech via `/usr/local/bin/tts-generate`, align words via `/usr/local/bin/align-words`, tighten dead pauses via `/usr/local/bin/tighten-pauses` (which shifts `words.json` timestamps and `speech_end` in sync with the tightened WAV), write `cast.json` + `story.json` using the post-tightened `words.json`, and mix SFX via `/usr/local/bin/mix-audio --sfx-dir /opt/sfx-library` autonomously in one pass.',
            '- Built-in 9 registered 3D set IDs (`sets/*.ts`): `aerialKingdoms`, `fireCourtyard`, `waterCourtyard`, `kitchen`, `nightField`, `tabletPlaza`, `fireStreet`, `waterStreet`, `volcano` plus procedural `relief` textures, VFX, dynamic camera keyframes, and bold `Poppins-Bold` word captions.',
            '- Before final MP4 encode, optionally run `rbx-render --storyboard` (creates `/workspace/out/storyboard.jpg` via `/usr/local/bin/board-sheet`) or `--gl=swangle` directly.',
        ].join('\n'),
    },
    {
        slug: '3d-engineering-cutaway-kit',
        name: 'Engineering 3D Cutaways, Flow Pipes & Rigged GLB Kit',
        category: '3d_cgi',
        source: 'core_base',
        isBase: false,
        description: 'Semi-realistic 30-60m engineering stages (createRealStage, createRealWater, createRealPost), animated pipes, FlowArrows, DropIn rigs & CC0 sailor.glb character.',
        tags: ['engineering', 'cutaway', 'pipe', 'flow-arrows', 'drop-in', 'glb', 'sailor', 'realstage', 'pbr'],
        instructionsMd: [
            '# Engineering 3D Cutaways, Flow Diagrams & Rigged GLB (`/workspace/project/src/lib/realStage.ts`)',
            '- Import `createRealStage`, `createRealWater`, `createRealPost`, `createAnimatedPipe`, `createFlowArrows`, `computeDropInTransform`, and `loadGltfAsset` from `./lib/realStage` for build-it-up mechanical explainers, fluid/electrical cutaways, and infrastructure breakdowns.',
            '- **Camera-to-Sun Azimuth Rule:** Call `stage.updateSunBehindCamera(target)` whenever the camera moves so the sunlit face of structures and machines always greets the viewer cleanly.',
            '- **CC0 Assets (`/opt/3d-assets/`):** Bundled CC0 rigged humanoid `/opt/3d-assets/sailor.glb`, Poly Haven equirectangular sky & PBR maps (`/opt/3d-assets/textures/sky.jpg`, `bark_brown_02.jpg`, `wood_table_001.jpg`, `aerial_beach_01.jpg`), and MIT Three.js static loaders (`/opt/3d-assets/lib/`). Copy needed assets into `/workspace/project/public/` so `staticFile(...)` serves them cleanly.',
        ].join('\n'),
    },
    {
        slug: 'webgl-html-frame-renderer',
        name: 'Standalone Three.js HTML Frame-Step Renderer',
        category: '3d_cgi',
        source: 'core_base',
        isBase: false,
        description: 'Deterministic Chromium WebGL renderer (/usr/local/bin/gl-html-render) for pure static Three.js index.html scenes exposing window.frame(t), with SRT burn-in.',
        tags: ['gl-html-render', 'webgl', 'html', 'window-frame', 'playwright', 'srt', 'threejs'],
        instructionsMd: [
            '# Standalone Three.js HTML Renderer (`/usr/local/bin/gl-html-render`)',
            '- Use `/usr/local/bin/gl-html-render <scene_dir> <audio_file_or_none> <output_dir> [--duration 8] [--srt captions.srt] [--preview auto|0,1.5,3,4.5,6,7.5] [--check-loop]` whenever you build a pure standalone HTML/ES-module Three.js scene (`index.html` setting `window.ready = true` and `window.frame = (t) => canvas.toDataURL("image/jpeg", 0.92).split(",")[1]`).',
            '- **5-Line Director Brief + Preview-First Rule:** Write a 5-line shot plan first (Place/Weather, Scale Hero, Warm/Cool Key, Continuous Spline, Mid-Clip Surprise), then ALWAYS run `--preview auto` first to inspect `frames/sheet.jpg` for hero readability, exposure, and WebGL/GLSL errors before rendering all frames.',
            '- Supports **audio-less seamless loops** (`<audio_file>` = `none` or `-` with `--duration <sec>`), **`--check-loop` / `--strict-loop`** start-to-end visual seam parity checking, pinpoint **GLSL shader error diagnostics**, periodic `gl.finish()` flushing + automatic `isContextLost()` recovery, and UTF-8 `.srt` burn-in via FFmpeg `libass`.',
            '- Copy offline Three.js modules cleanly from `/opt/3d-assets/lib/` into `<scene_dir>/lib/` and include `<script type="importmap">{"imports":{"three":"./lib/three.js"}}</script>` in `index.html` so loaders resolve 100% offline with zero external CDN requests.',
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
        slug: 'manim-math-and-geometry',
        name: 'ManimCE Equations, Vectors & Geometric Proofs',
        category: '2d_animation',
        source: 'core_base',
        isBase: false,
        description: 'Render 3Blue1Brown-grade vector animations, coordinate axes, smooth morphing graphs, and mathematical scenes via headless /usr/local/bin/manim.',
        tags: ['manim', 'math', 'geometry', 'vectors', 'graphs', '3blue1brown', 'python'],
        instructionsMd: [
            '# Manim Community Edition (`/usr/local/bin/manim`)',
            '- Use `manim` (with Cairo + Pango via `/usr/local/bin/manim`) for coordinate axes, calculus curves, network transformations, matrices, vector fields, and step-by-step proofs.',
            '- Render segments headlessly (`manim -qh --fps 30 scene.py MainScene -o /workspace/project/public/manim_beat1.mp4`), using `Text()` / `MarkupText()` + Unicode math (`∫, ∑, ∂, θ, λ, →`) or plotting curves (`Axes.plot(...)`).',
            '- Composite rendered Manim MP4 beats into Remotion `<OffthreadVideo>` synchronized with voiceover timestamps (`captions.json`) and kinetic captions.',
        ].join('\n'),
    },
    {
        slug: 'lottie-and-framer-motion',
        name: 'Lottie Vector Micro-Motion & Framer Curves',
        category: '2d_animation',
        source: 'core_base',
        isBase: false,
        description: 'Generate parametric Lottie JSON animations rendered via @remotion/lottie + lottie-web synced frame-by-frame alongside deterministic Framer Motion / spring choreography.',
        tags: ['lottie', 'framer-motion', 'micro-interaction', 'vector', 'icons', 'motion'],
        instructionsMd: [
            '# Lottie (`@remotion/lottie`) & Deterministic Motion',
            '- Use `<Lottie animationData={...} />` from `@remotion/lottie` for crisp parametric vector checkmarks, pulse rings, loaders, and kinetic UI icons — `@remotion/lottie` locks playback to `useCurrentFrame()`.',
            '- When using `framer-motion` or `spring()`, derive all motion values strictly from `frame = useCurrentFrame()` / `interpolate()` so zero CSS `@keyframes` or live timers ever break multi-worker Chromium frames.',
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
        slug: 'reel-caption-sync-engine',
        name: 'Reel Caption Sync Engine',
        category: 'reel_engine',
        source: 'video_editing',
        isBase: false,
        description: 'Sample-accurate Whisper-to-Remotion word-by-word caption highlighter synced to audio beats & safe zones.',
        tags: ['captions', 'whisper', 'sync', 'reels', 'typography'],
        instructionsMd: [
            '# Reel Caption Sync Engine',
            '- Always align screen text & highlighted word captions directly to `/workspace/project/captions.json` (`words: [{ word, start, end }]`) using `frame / fps` so spoken emphasis hits cleanly on frame.',
            '- Display concise 2-to-4 word chunks inside safe zones (`bottom >= 200px` on 9:16), max 2 lines, high-contrast shadow/scrim, and honor spoken-vs-screen language split when requested.',
            '- Never overlap captions on top of charts, speaker faces, or lower-third CTA pills.',
        ].join('\n'),
    },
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
        name: 'Auto-Editor Silence Trim & Jump-Cut Manifest',
        category: 'reel_engine',
        source: 'rahul_vidat',
        isBase: false,
        description: 'Tighten pauses cleanly using /usr/local/bin/auto-editor (plus FFmpeg fallback) for high-retention Reels.',
        tags: ['auto-editor', 'silence', 'jump-cut', 'retention', 'ffmpeg'],
        instructionsMd: [
            '# Auto-Editor Silence Trim & Jump-Cut Manifest',
            '- On uploaded talking-head clips or screen recordings with pauses, run `/usr/local/bin/auto-editor <input.mp4> --margin 0.1s --edit audio:threshold=4% -o /workspace/project/public/trimmed_cut.mp4` before transcription/rendering.',
            '- Fallback cleanly to FFmpeg `silencedetect` (`-35dB, >0.45s`) with 80-120ms breathing edges if a stream has custom multi-track constraints.',
            '- Align visual beat transitions tightly with each cut point.',
        ].join('\n'),
    },
    {
        slug: 'reel-kinetic-captions',
        name: 'Whisper Word-Level Kinetic Captions',
        category: 'reel_engine',
        source: 'rahul_vidat',
        isBase: false,
        description: 'Sample-accurate word timestamps via faster-whisper synced to 52 curated Caption V2 templates (./lib/CaptionOverlay.tsx) & 40 fonts.',
        tags: ['whisper', 'captions', 'subtitles', 'ass', 'kinetic', 'caption-templates'],
        instructionsMd: [
            '# Whisper Word-Level Kinetic Captions & 52 Curated Caption V2 Templates',
            '- Always run `/usr/local/bin/whisper-transcribe --audio <vo_wav_or_source_mp4> --out /workspace/project/captions.json` to get millisecond `words: [{ word, start, end }]` timestamps.',
            '- Import `{ CaptionOverlay, resolveCaptionTemplate, CAPTION_TEMPLATES_52 }` from `./lib/CaptionOverlay` / `./lib/captionTemplates` for any of Trimqa’s 52 curated Caption V2 styles (IMPACT_BOLD, SPOTLIGHT_WORD, KEYWORD_POP, FOUNDER_PUNCH, MUMBAI_STUDIO, DECCAN_GLOW, BOLD_DESI, DESI_DEVANAGARI, SOUTHERN_BOLD, etc.) with semantic keyword emphasis and safe zones.',
            '- Keep bottom margin cleanly above mobile chrome (`bottom >= 200px` on 1080x1920).',
        ].join('\n'),
    },
    {
        slug: 'pro-2d-themes',
        name: '20 Pro 2D Aesthetic Themes',
        category: '2d_animation',
        source: 'core_base',
        isBase: false,
        description: 'Access all 20 curated Pro 2D Aesthetic Themes (./lib/proTemplatesCatalog.ts) with locked palettes, typography, and motion directives.',
        tags: ['themes', 'palette', 'editorial', 'minimal', 'saas', 'pro-templates'],
        instructionsMd: [
            '# 20 Pro 2D Aesthetic Themes (`./lib/proTemplatesCatalog.ts`)',
            '- Import `{ PRO_TEMPLATES_2D, getProTemplate2D }` from `./lib/proTemplatesCatalog` whenever creating 2D explainers, SaaS reels, or editorial videos.',
            '- Themes include: `obsidian_minimal`, `warm_cream_editorial`, `swiss_mono_print`, `notion_linen`, `apple_keynote_clean`, `stripe_slate_precision`, `ivory_explainer_pro`, `nordic_frosted_glass`, `midnight_monograph`, `bold_contrast_pro`, `architect_blueprint`, `financier_wsj_serif`, `saas_demo_split`, `podcast_waveform_mono`, `docu_chapter_noir`, `clean_clinical_lab`, `luxury_champagne_edit`, `founder_memo_notes`, `split_comparison_pro`, `kinetic_diagram_flow`.',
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
    {
        slug: 'moviepy-python-compositor',
        name: 'MoviePy v2 Python NLE & Mask Compositor',
        category: 'reel_engine',
        source: 'core_base',
        isBase: false,
        description: 'Programmatic Python v2 clip slicing, NumPy pixel/luma masks, Ken Burns pans, and audio layering via /usr/local/bin/motion-python.',
        tags: ['moviepy', 'python', 'numpy', 'mask', 'compositing', 'b-roll'],
        instructionsMd: [
            '# MoviePy v2 (`/usr/local/bin/motion-python`)',
            '- Runs inside `/opt/motion-venv` (`moviepy>=2.0`, `numpy`, `Pillow`).',
            '- **MoviePy v2 API Note:** Always use v2 methods: `.subclipped(t0, t1)`, `.with_audio(...)`, `.with_volume_scaled(...)`, `.with_position(...)`, `CompositeVideoClip([...])`, `CompositeAudioClip([...])` (legacy `v1` `.subclip` / `.set_audio` methods were removed in MoviePy 2).',
            '- Ideal for fast pre-cutting multi-clip B-roll, NumPy alpha matte passes, or combining Manim/Blender layers before final Remotion/FFmpeg assembly.',
        ].join('\n'),
    },
    {
        slug: 'media-upscale-voice-beauty',
        name: 'Auto Upscale, Beauty, Volume Stabilization & Voice Clean',
        category: 'reel_engine',
        source: 'core_base',
        isBase: false,
        description: 'Inspects source quality, removes voice background noise via DeepFilterNet3, stabilizes low/loud volume to -14 LUFS human level, balances lighting/beauty, and upscales up to 1080p/2K QHD.',
        tags: ['upscale', 'enhance', 'beauty', 'denoise', 'deepfilter', 'voice-clarity', 'loudnorm', 'volume-stabilizer', 'cas'],
        instructionsMd: [
            '# Studio Upscale, Volume Stabilization, Beauty Grade & DeepFilterNet3 Voice Clarity',
            '- Automatically runs `/usr/local/bin/enhance-media` when `instructions.enhanceMedia` (default `true`) or `instructions.stabilizeVolume` (default `true`) is enabled.',
            '- Volume Stabilization inspects input LUFS loudness (`tooQuiet` < -17.5 LUFS, `tooLoud` > -11.5 LUFS, dynamic swings > 9 LRA) and normalizes speech cleanly to comfortable human listening level (**-14 LUFS / -1.5 dBTP**) using multi-pass linear `loudnorm`, `acompressor`, `dynaudnorm`, and `alimiter`.',
            '- Before editing user clips or running Whisper transcription:',
            '  - Inspect `/workspace/assets/ENHANCEMENT_REPORT.json` and `/workspace/assets/MANIFEST.json`.',
            '  - Use **`enhancedPath`** (`public/enhanced_*.mp4` / `.wav` / `.png`) for Remotion `<OffthreadVideo>` and `/usr/local/bin/whisper-transcribe`, which already contain **DeepFilterNet3 48kHz voice noise cancellation**, human-level volume stabilization (-14 LUFS), compression cleanup (`hqdn3d`), gradient debanding (`deband`), adaptive exposure beauty (`eq`), and crisp `zscale` Lanczos + AMD `cas` upscaling.',
            '- Avoid double-filtering enhanced tracks manually inside Remotion; `/usr/local/bin/render-final` applies final studio CAS polish, optional 2K upscale, and final volume stabilization cleanly.',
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
    {
        slug: 'tonejs-and-procedural-sfx',
        name: 'Tone.js & Procedural Foley / Risers / Ambient Beds',
        category: 'audio_voice',
        source: 'core_base',
        isBase: false,
        description: 'Synthesize broadcast-clean SFX, risers, sub-bass booms, arps, fire crackle, desert drones, and flowing water WAV beds deterministically with /usr/local/bin/sfx-synth & tone.',
        tags: ['tonejs', 'sfx-synth', 'audio', 'riser', 'boom', 'foley', 'ambience', 'synth'],
        instructionsMd: [
            '# Procedural Audio Synthesis (`/usr/local/bin/sfx-synth` + `tone`)',
            '- Never fail audio design due to missing stock SFX files! Generate deterministic 48kHz stereo WAVs instantaneously using `/usr/local/bin/sfx-synth --preset <name> --out /workspace/project/public/<name>.wav --duration <sec>`:',
            '  - Transition/UI presets: `whoosh`, `riser`, `boom`, `chime`, `click`, `arp`',
            '  - Atmospheric beds: `wind_bed`, `desert_drone`, `fire_crackle`, `water_stream`',
            '- Trigger them accurately in Remotion using `<Audio src={staticFile("...")} volume={0.35} />` inside `<Sequence from={beatFrame}>`, ducking background beds `-18dB` to `-22dB` below narration.',
            '- If synthesizing custom Web Audio sequences via `tone` (`Tone.Offline`), prefer `sfx-synth` for zero-latency deterministic WAV output.',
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

    // ── VIRAL REFERENCE MOTION TEMPLATES ─────────────────────────────────────
    {
        slug: 'bento-ui-saas-explainer',
        name: 'Bento UI & Mockup SaaS Explainer',
        category: '2d_animation',
        source: 'core_base',
        isBase: false,
        description: 'Crisp white grid-paper bento cards, iPhone/browser mockups, live typing search, cursor clicks, notifications, rubber stamps & rising SVG charts.',
        tags: ['bento', 'ui-mockup', 'saas', 'white-studio', 'charts', 'rubber-stamp', 'notifications'],
        instructionsMd: [
            '# Bento UI & Mockup SaaS Explainer',
            '- Canvas: bright `#F8FAFC` / `#FFFFFF` with subtle SVG graph-paper grid, sharp `#0F172A` typography, one brand accent (`#2563EB` or `#EA580C`), and crisp `1px solid #E2E8F0` bento cards.',
            '- Mockup Devices: pair floating rounded phone/browser frames with animated cursor arrow taps (`<svg>` pointer), live typing bars (`sharmahomes.in`), slide-down WhatsApp/iOS notification cards, and CRM status badges (`NEW`, `VISITED`, `SOLD ✔`).',
            '- Data & Punctuation: animate rising SVG line/bar charts with spring overshoot, rotated rubber stamp seals (`PEHLE DIN SE`, `PENALTY`, `100% AUTOMATED`), and top/bottom pill-highlighted active word captions.',
        ].join('\n'),
    },
    {
        slug: 'split-screen-character-presenter',
        name: 'Split-Screen UI + Talking Character',
        category: '2d_animation',
        source: 'core_base',
        isBase: false,
        description: 'Top 58% animated workflow/screencast UI mockup + bottom 42% blinking & lip-synced 2D presenter character card.',
        tags: ['split-screen', 'character', 'avatar', 'lip-sync', 'explainer', 'mascot'],
        instructionsMd: [
            '# Split-Screen UI + Talking Character Presenter',
            '- Layout (9:16): allocate Top ~58% to clean interactive UI cards / step checklists / simulated connector flows, and Bottom ~40% to a rounded presenter stage housing `<SpeakingCharacter />` or character artwork.',
            '- Character Acting: sync mouth open/closed phoneme shapes strictly to `captions.json` word intervals, add natural blinks every ~90 frames, idle head bob via `Math.sin(frame * 0.1)`, and star-eye/bounce reactions on hook beats.',
            '- Only use speaking character presenters for `script` or `voice` mode (never obscure uploaded camera `video` clips).',
        ].join('\n'),
    },
    {
        slug: 'stock-broll-card-compositor',
        name: 'Editorial Stock Photo & Openverse B-Roll Cards',
        category: 'visuals_seo',
        source: 'core_base',
        isBase: false,
        description: 'Use Openverse CC0/CC-BY, Pexels & Pixabay photography + audio cleanly inside structured rounded UI proof cards.',
        tags: ['stock', 'openverse', 'pixabay', 'pexels', 'b-roll', 'cards', 'editorial'],
        instructionsMd: [
            '# Editorial Stock Photo & Openverse B-Roll Cards',
            '- First inspect `/workspace/assets/stock/STOCK_MANIFEST.json` and `/workspace/assets/stock/images/` pre-curated from Openverse, Pexels, and Pixabay.',
            '- If more CC0/CC-BY imagery or ambient audio is needed mid-edit, run `/usr/local/bin/openverse-fetch --query "<topic>" --kind image --limit 3 --out-dir /workspace/project/public/stock`.',
            '- NEVER dump full-screen raw stock slides without design structure: frame selected stock images inside crisp rounded `20px` cards (`objectFit: "cover"`), tinted top label pills (`STEP 01`), or subtle Ken Burns `scale(1.0 -> 1.07)` motion.',
            '- Respect attribution metadata in `openverse_manifest.json` / `STOCK_MANIFEST.json` when `creditRequired: true`.',
        ].join('\n'),
    },
    {
        slug: 'gsap-deterministic-timelines',
        name: 'GSAP Deterministic Frame-Locked Timelines',
        category: '2d_animation',
        source: 'core_base',
        isBase: false,
        description: 'Drive GSAP stagger, power3/back/expo easing and SVG morph motion deterministically per Remotion frame via ./lib/gsapTimeline.ts.',
        tags: ['gsap', 'timeline', 'stagger', 'svg', 'easing', '2d'],
        instructionsMd: [
            '# GSAP Deterministic Frame-Locked Timelines',
            '- `gsap` is pre-installed in `/workspace/project/node_modules`. NEVER run wall-clock `gsap.to(el, ...)` inside `useEffect` (stills and headless Chromium frames will desync or stay blank).',
            '- Always use `evalGsapState` or `evalGsapTrack` from `./lib/gsapTimeline` targeting numeric transform/opacity/dashOffset objects synced to `useCurrentFrame()` and `fps` (`tl.pause(0); tl.totalTime(frame / fps)`).',
            '- Ideal for crisp staggered UI dashboards, kinetic SVG line draws (`strokeDashoffset`), and asymmetric multi-step ease choreography.',
        ].join('\n'),
    },
    {
        slug: 'motionmaxxing-kinetic-polish',
        name: 'Motionmaxxing Camera & Kinetic Spring Polish',
        category: '2d_animation',
        source: 'core_base',
        isBase: false,
        description: 'High-impact overshoot springs, punch-in camera rigs, whip-pan transitions, and rubber stamp slams via ./lib/motionPrimitives.tsx.',
        tags: ['motionmaxxing', 'camera', 'spring', 'zoom', 'whip-pan', 'stamp', 'kinetic'],
        instructionsMd: [
            '# Motionmaxxing Camera & Kinetic Spring Polish',
            '- Elevate static flat layouts using `/workspace/project/src/lib/motionPrimitives.tsx` (`MotionCameraRig`, `SpringReveal`, `RubberStampSlam`).',
            '- Pair key reveals with `MotionCameraRig` punch-in scales (`1.0 -> 1.045`), staggered `SpringReveal` offsets (`10–15` frames apart), and `RubberStampSlam` emphasis seals on proof numbers.',
            '- Keep all motion pure `transform: translate3d/scale/rotate` and `opacity` — zero CSS `filter: blur(...)` or `backdropFilter`.',
        ].join('\n'),
    },
    {
        slug: 'hyperframes-callout-cards',
        name: 'HyperFrames Kinetic SVG Callout Cards',
        category: '2d_animation',
        source: 'core_base',
        isBase: false,
        description: 'Instant metric counters, Vox explainers, SaaS checkmarks & split-comparison SVG cards via /usr/local/bin/hyperframe-render.',
        tags: ['hyperframes', 'callout', 'svg', 'hormozi', 'vox', 'cards'],
        instructionsMd: [
            '# HyperFrames Kinetic SVG Callout Cards',
            '- Run `/usr/local/bin/hyperframe-render --template <hormozi-counter|vox-explainer|saas-callout|quote-reveal|split-comparison|explainer-card> --title "..." --metric-value "10X" --out-dir /workspace/project/public/cards --start 2.0 --duration 3.5`.',
            '- Renders BOTH `<id>.svg` (for Remotion `<Img src={staticFile("cards/...")} />`) AND transparent `<id>.png` (`pngPath` wired automatically into `filterComplexString` so direct FFmpeg `-filter_complex` overlays work reliably without `--enable-librsvg`).',
        ].join('\n'),
    },
    {
        slug: 'kinetic-carousel-reels',
        name: 'Kinetic Carousel & Countdown Reels',
        category: 'reel_engine',
        source: 'core_base',
        isBase: false,
        description: 'Swipeable horizontal slide cards, 3-2-1 circular countdown rings, strike-through reframes & interactive Comment CTA boxes.',
        tags: ['carousel', 'slides', 'countdown', 'swipe', 'cta', 'instagram', 'linkedin'],
        instructionsMd: [
            '# Kinetic Carousel & Countdown Reels',
            '- Treat each key beat like a high-CTR carousel slide (`1080x1350` aesthetic ported cleanly onto `9:16` with bold Slide `01/05` pill headers).',
            '- Use circular SVG countdown rings (`strokeDashoffset` interpolated 3→2→1), crisp strike-through red old-way vs emerald new-way reframes, and a realistic end-card Follow + Comment box typing CTA.',
        ].join('\n'),
    },
    {
        slug: 'audio-pacing-sfx-mastering',
        name: 'Audio Pause-Tightening, Word Alignment & 28-Sound SFX Mix',
        category: 'audio_voice',
        source: 'core_base',
        isBase: false,
        description: 'Deterministic word timing (align-words), silence compression (tighten-pauses), voice checks (voice-check), and riser/whoosh/ambience mixing (mix-audio) over /opt/sfx-library.',
        tags: ['audio', 'align-words', 'tighten-pauses', 'mix-audio', 'sfx', 'voice-check', 'urdu'],
        instructionsMd: [
            '# Audio Pause-Tightening, Alignment & SFX Mix (`/usr/local/bin/` + `/opt/sfx-library`)',
            '- `/usr/local/bin/align-words <wav> <script.txt> <words.json>`: Generates exact script-aligned word timestamps using offline Whisper `base` (`/opt/whisper-models`) after `tts-generate` pacing.',
            '- `/usr/local/bin/tighten-pauses <in.wav> <words.json> <out.wav> --target 0.36`: Shortens long silent gaps without slicing syllables so Shorts maintain punchy `~180+ WPM` pacing, and shifts `words.json` (or `--out-words`) + `speech_end` to stay sample-accurate with `<out.wav>`.',
            '- `/usr/local/bin/voice-check` & `/usr/local/bin/voice-profile`: Inspects WPM, median pause, RMS, clipping, and pitch spread.',
            '- `/usr/local/bin/mix-audio <vo.wav> <words.json> <mix.wav> --sounds sounds.json --sfx-dir /opt/sfx-library`: Combines narration, bed music/chords, ducked CC0 loops (`rain_light`, `rain_heavy`, `fire`, `crowd_*`), risers timed by `lead` seconds, and 18 punctuation WAVs (`whoosh_*`, `pop_*`, `riser*`, `click`, `transition`, `money`, `camera_shutter`, `clock_tick`).',
            '- `/usr/local/bin/tts-generate` natively supports **Urdu** (`[\u0600-\u06FF]`, `edge_ur_asad`/`edge_ur_uzma`/`urdu`) and **Roman Urdu/Hinglish** alongside Hindi, English, and regional Indian voices.',
        ].join('\n'),
    },
    {
        slug: 'visual-qa-and-contact-sheet',
        name: 'Visual QA Scoring, Cut Verification & Contact Sheets',
        category: 'visuals_seo',
        source: 'core_base',
        isBase: false,
        description: 'Automated post-render frame/cut/audio verification (verify-final), style/motion QA scoring (qa-score), storyboard labeling (board-sheet) & script pacing check (script-check).',
        tags: ['qa', 'verify-final', 'qa-score', 'contact-sheet', 'board-sheet', 'script-check'],
        instructionsMd: [
            '# Visual QA, Cut Verification & Contact Sheets (`/usr/local/bin/`)',
            '- `/usr/local/bin/qa-score score <video.mp4> <profile.json> <out_dir>`: Measures color/detail histograms, shot lengths, cuts/min, motion median, brightness arc, caption coverage, and silent audio hold.',
            '- `/usr/local/bin/verify-final <video.mp4> <project_dir> <sheet.jpg>`: Verifies frame transitions match shot boundaries, checks caption switches and trailing audio silence, and outputs a labeled JPEG contact sheet.',
            '- `/usr/local/bin/board-sheet` & `/usr/local/bin/script-check`: Generates labeled storyboard grids and verifies viral Shorts script word count & sentence rhythm.',
        ].join('\n'),
    },
    {
        slug: 'ffmpeg-visual-fx',
        name: 'FFmpeg & Remotion Visual FX, Beat Zoom & Censor Recipes',
        category: 'visuals_seo',
        source: 'video_editing',
        isBase: false,
        description: 'Audio beat-pulse zoom (BeatZoomEffect), privacy region censor boxblur, film grain, vignette, chromatic glitch, handheld camera shake & speed ramps.',
        tags: ['ffmpeg', 'vfx', 'glitch', 'grain', 'vignette', 'speed-ramp', 'beat-zoom', 'censor-blur'],
        instructionsMd: [
            '# FFmpeg & Remotion Visual FX Recipes (Migrated from Pro Video FX Engine)',
            '- **Audio Beat-Pulse Zoom (`BeatZoomEffect`)**: Import `<BeatZoomEffect beatTimestampsSec={peaks} />` from `/workspace/project/src/lib/HyperFrameCards.tsx` to punch scale (`1.0 -> 1.055`) over vocal/music peaks deterministically using `useCurrentFrame()`.',
            '- **Region Censor / Privacy Blur (`delogo` / `boxblur`)**: Mask sensitive text/faces on `B-roll` with `-filter_complex "[0:v]crop=W:H:X:Y,boxblur=16[b];[0:v][b]overlay=X:Y"`.',
            '- **Cinematography FX Filter Library**:',
            '  - Film grain: `-vf "noise=alls=8:allf=t+u"`',
            '  - Warm vignette + halation: `-vf "vignette=angle=PI/3.2,eq=contrast=1.06"`',
            '  - Chromatic VHS glitch pulse: `-vf "rgbashift=rh=-3:bh=3:enable=\'between(t,2.0,2.25)\'"`',
            '  - Handheld camera micro-shake: `-vf "crop=iw*0.95:ih*0.95:(iw*0.025)+sin(t*18)*4:(ih*0.025)+cos(t*14)*4,scale=1080:1920"`',
            '  - Speed ramp highlight: `-vf "setpts=\'if(between(T,1.0,2.5),0.5*PTS,PTS)\'"`',
        ].join('\n'),
    },
    // ── CAROUSEL STUDIO SKILLS (/opt/carousel-skills) ────────────────────────
    {
        slug: 'carousel-hook-psychology',
        name: 'Carousel Hook & Cover Psychology',
        category: 'carousel',
        source: 'core_base',
        isBase: false,
        description: 'Scroll-stopping Slide 1 cover framing, <=10-word bold hooks, highlighted tension phrase, and immediate Slide 2 payoff.',
        tags: ['carousel', 'hook', 'cover', 'copy'],
        instructionsMd: [
            '# Carousel Hook & Cover Psychology',
            '- Keep Slide 1 headline <=10 words with a crisp visual/contrast highlight on 1-2 anchor words.',
            '- Slide 2 must immediately validate the Slide 1 promise without fluff or throat-clearing.',
            '- Pair a clear swipe cue with consistent top/bottom identity markers.',
        ].join('\n'),
    },
    {
        slug: 'carousel-layout-grammar',
        name: 'Carousel Editorial Layout & Type Grammar',
        category: 'carousel',
        source: 'core_base',
        isBase: false,
        description: 'Safe 64px perimeter padding, >=58px H1 / >=26px body typography, <=45 words/slide, and alternating slide rhythms.',
        tags: ['carousel', 'layout', 'typography', 'contrast'],
        instructionsMd: [
            '# Carousel Editorial Layout & Type Grammar',
            '- Enforce >=64px outer padding on 1080x1350 (4:5) or 1080x1080 (1:1) slides and <=45 words per card.',
            '- Use high-contrast >=4.5:1 text over clean surfaces and alternate slide rhythm (cover -> bullets -> split -> proof -> CTA).',
        ].join('\n'),
    },
    {
        slug: 'carousel-stock-cutouts',
        name: 'Zero-AI Stock Sourcing & Subject Cutouts',
        category: 'carousel',
        source: 'core_base',
        isBase: false,
        description: 'Deduplicated Pexels/Pixabay/Openverse/Library visual selection, smart portrait cropping, and rembg MIT sticker cutouts.',
        tags: ['carousel', 'stock', 'cutouts', 'rembg', 'panoramic'],
        instructionsMd: [
            '# Zero-AI Stock Sourcing & Subject Cutouts',
            '- Never invoke image generators. Use verified local /workspace/assets/* stock photos, Library media, and cutout PNGs.',
            '- Place transparent cutouts cleanly with zero overlap against headline/body containers.',
        ].join('\n'),
    },
    {
        slug: 'carousel-qa-critique',
        name: 'Carousel Playwright DOM & Contrast QA',
        category: 'carousel',
        source: 'core_base',
        isBase: false,
        description: 'Inspect scrollHeight/scrollWidth overflow, WCAG contrast >=4.5:1, edge clipping, broken images, and cutout overlap.',
        tags: ['carousel', 'qa', 'accessibility', 'pdf'],
        instructionsMd: [
            '# Carousel Playwright DOM & Contrast QA',
            '- Zero overflowX / overflowY, zero broken <img> tags, zero edge clipping inside 16px safe box, and >=4.5:1 contrast.',
            '- Ensure single-slide revisions preserve all unaffected slides and rebuild vector carousel.pdf cleanly.',
        ].join('\n'),
    },
    {
        slug: 'carousel-cta-conversion',
        name: 'Carousel Closing CTA & Save Conversion',
        category: 'carousel',
        source: 'core_base',
        isBase: false,
        description: 'Final slide single-focus save/bookmark/DM ask aligned with audience intent and brand CTAs.',
        tags: ['carousel', 'cta', 'conversion', 'growth'],
        instructionsMd: [
            '# Carousel Closing CTA & Save Conversion',
            '- End with 1 clear recap question + 1 high-contrast action pill (`Save`, `Share`, or brand CTA).',
            '- Keep bottom 100px clutter-free so mobile platform overlays never cover the primary CTA.',
        ].join('\n'),
    },
];

const AUTO_BLOCKY_HINT_RE = /\b(roblox|blocky|rbx|rule world|warning world|storyworld|blocky 3d)\b/i;
const AUTO_ENGINEERING_HINT_RE = /\b(cutaway|cross[- ]?section|engineering|mechanism|pipe|pipes|flow arrows?|drop[- ]?in|turbine|valve|generator|hydraulics?|pump|sailor\.glb|rigged human)\b/i;
const AUTO_GL_HTML_HINT_RE = /\b(gl-html|window\.frame|standalone three\.?js|static html three|audio[- ]?less(?: three\.?js)? loop|headless three\.?js|three\.?js html)\b/i;
const AUTO_AUDIO_QA_HINT_RE = /\b(tighten pauses|align[- ]?words|mix[- ]?audio|sfx[- ]?library|qa[- ]?score|verify[- ]?final|urdu|roman urdu|word[- ]?synced)\b/i;


const AUTO_3D_HINT_RE = /\b(3d|three\.?js|webgl|monolith|pbr|water shader|instancing|shadow map|bloom|voxel|isometric 3d|3d object|jungle|cabin|desert|mad max|boulder|cliff|fractal tree|displacement|caustics|subsurface|fresnel|volumetric|ambient occlusion|n8ao|roughness|normal map|planar reflection|flow map|r3f|react three fiber|drei|realistic world|hdri|motion blur|color grad|procedural noise|lookdev|dispersion ocean|weathering|particle swarm|filmic|lighthouse|stormy sea|ocean wave|paper boat|seamless 3d)\b/i;
const AUTO_RAPIER_HINT_RE = /\b(physics|rapier|gravity|collision|rigid ?body|domino|bounce|ragdoll|suspension|simulate|falling objects?)\b/i;
const AUTO_MANIM_HINT_RE = /\b(manim|equation|calculus|theorem|formula|integral|derivative|matrix|vector proof|coordinate plot|3blue1brown|math animation|geometry proof)\b/i;
const AUTO_LOTTIE_HINT_RE = /\b(lottie|framer motion|micro[- ]?animation|animated icon|lottie json)\b/i;
const AUTO_AUDIO_HINT_RE = /\b(tone\.?js|sfx|sound effects?|riser|sub[- ]?bass|foley|ambience|fire crackle|wind sound|water sound|synth)\b/i;
const AUTO_MOVIEPY_HINT_RE = /\b(moviepy|python compositor|numpy mask)\b/i;
const AUTO_BLENDER_HINT_RE = /\b(blender|cycles|eevee|\.glb|gltf|custom 3d model|3d product|jet engine|rocket|drone|smartphone|mechanical watch|robot arm|human heart|anatomy|architecture)\b/i;
const AUTO_GSAP_HINT_RE = /\b(gsap|timeline stagger|svg draw|svg morph|kinetic dashboard|bento|saas|ui mockup)\b/i;
const AUTO_MOTIONMAXXING_HINT_RE = /\b(motionmaxxing|whip[- ]?pan|zoom punch|dynamic camera|rubber stamp|kinetic polish|high[- ]energy motion|viral motion)\b/i;
const AUTO_HYPERFRAMES_HINT_RE = /\b(hyperframes?|callout card|metric card|hormozi|vox explainer|stat card|comparison card|quote card)\b/i;
const AUTO_AUTO_EDITOR_HINT_RE = /\b(auto[- ]?editor|trim silence|dead air|jump[- ]?cut|talking head|podcast clip|screencast)\b/i;
const AUTO_OPENVERSE_HINT_RE = /\b(openverse|b[- ]?roll|editorial photo|stock photo|documentary|archival|history|creative commons)\b/i;
const SIMPLICITY_OVERRIDE_RE = /\b(simple 2d|minimalist flat|no 3d|skip 3d|plain text only)\b/i;

export interface ToolCapabilityEntry {
    id: string;
    name: string;
    commandOrPackage: string;
    whenToUse: string;
    guardrail: string;
    recommendedSkills: string[];
}

export const SANDBOX_TOOL_CAPABILITIES: ToolCapabilityEntry[] = [
    {
        id: 'remotion',
        name: 'Remotion 4.0 Master Compositor',
        commandOrPackage: 'remotion + @remotion/cli + @remotion/three + @remotion/lottie',
        whenToUse: 'Master 30fps deterministic H.264/AAC timeline assembly, captions, SVG diagrams, and multi-layer scenes.',
        guardrail: 'All animations MUST derive from useCurrentFrame()/fps. Always use <OffthreadVideo> for video clips.',
        recommendedSkills: ['2d-animation', 'base-deterministic-frames', 'reel-caption-sync-engine'],
    },
    {
        id: 'ffmpeg',
        name: 'FFmpeg + FFprobe Media Pipeline',
        commandOrPackage: '/usr/bin/ffmpeg + /usr/bin/ffprobe + /usr/local/bin/render-final',
        whenToUse: 'Transcoding, pitch-preserving atempo pacing, EBU R128 loudness mastering, filtergraphs, and faststart H.264/AAC encoding.',
        guardrail: 'Always finalize via /usr/local/bin/render-final or -pix_fmt yuv420p -movflags +faststart.',
        recommendedSkills: ['base-audio-mastering', 'base-render-qa-loop', 'reel-ig-pacing-125x'],
    },
    {
        id: 'auto_editor',
        name: 'Auto-Editor Smart Silence & Motion Cutter',
        commandOrPackage: '/usr/local/bin/auto-editor (/opt/motion-venv)',
        whenToUse: 'Automatic dead-air removal and tight jump-cuts on talking-head videos, podcasts, or screen recordings.',
        guardrail: 'Keep 0.08s-0.12s breathing margin (--margin 0.1s) so speech consonants are never clipped.',
        recommendedSkills: ['reel-silence-trim'],
    },
    {
        id: 'gsap',
        name: 'GSAP Deterministic Frame-Locked Choreography',
        commandOrPackage: 'gsap + /workspace/project/src/lib/gsapTimeline.ts',
        whenToUse: 'Staggered UI bento reveals, SVG stroke draws, number tickers, and custom easing timelines inside Remotion.',
        guardrail: 'NEVER use wall-clock gsap.to() in effects; always evaluate via evalGsapState/evalGsapTrack synced to useCurrentFrame().',
        recommendedSkills: ['gsap-deterministic-timelines', 'bento-ui-saas-explainer'],
    },
    {
        id: 'hyperframes',
        name: 'HyperFrames Kinetic Vector Callout Generator',
        commandOrPackage: '/usr/local/bin/hyperframe-render',
        whenToUse: 'Instant high-contrast metric counters, Vox explainers, SaaS checkmarks, quote cards & comparison SVGs with FFmpeg overlay filters.',
        guardrail: 'Output SVG assets into public/cards/ for staticFile() or combine returned filterComplexString cleanly in FFmpeg cuts.',
        recommendedSkills: ['hyperframes-callout-cards'],
    },
    {
        id: 'openverse',
        name: 'Openverse CC0/CC-BY Stock & Audio Finder',
        commandOrPackage: '/usr/local/bin/openverse-fetch + /workspace/assets/stock/STOCK_MANIFEST.json',
        whenToUse: 'Zero-key Creative Commons photography, archival illustrations, and ambient music/SFX framed inside editorial B-roll cards.',
        guardrail: 'Strictly CC0/CC-BY commercial-safe licenses only; respect creditRequired attribution metadata and minimal/no-stock overrides.',
        recommendedSkills: ['stock-broll-card-compositor'],
    },
    {
        id: 'shortcraft',
        name: 'Shortcraft Viral Retention Engine',
        commandOrPackage: '/workspace/project/src/lib/shortcraftPrimitives.tsx + /opt/video-skills/base-shortcraft-retention.md',
        whenToUse: 'High-retention Reels/Shorts: 0-3s hook pills, 3-2-1 countdown rings, strike-through reframes, and 2.5s visual pattern interrupts.',
        guardrail: 'Respect 9:16 mobile safe zones (top 140px, bottom 280px); never overcrowd frames with paragraphs.',
        recommendedSkills: ['base-shortcraft-retention', 'kinetic-carousel-reels'],
    },
    {
        id: 'motionmaxxing',
        name: 'Motionmaxxing Camera & Kinetic Spring Rig',
        commandOrPackage: '/workspace/project/src/lib/motionPrimitives.tsx + /opt/video-skills/motionmaxxing-kinetic-polish.md',
        whenToUse: 'Zoom punch-ins, overshoot springs, kinetic staggers, and rubber stamp emphasis slams on SaaS, story, and explainer videos.',
        guardrail: 'Pure transform/opacity compositing only (zero CSS filter: blur or backdropFilter) for 20-40x headless CPU speed.',
        recommendedSkills: ['motionmaxxing-kinetic-polish', 'base-deterministic-frames'],
    },
    {
        id: 'threejs_r3f_postprocessing',
        name: 'Three.js + R3F v8 + Drei v9 + N8AO/Postprocessing',
        commandOrPackage: 'three + @react-three/fiber + @react-three/drei + @react-three/postprocessing + n8ao + /workspace/project/src/lib/threeStage.ts',
        whenToUse: 'Photoreal 3D worlds, dispersion ocean + wave heave, 3D noise/clouds/lightning sky, height haze, triplanar weathering, GPU particle swarms, displacement cliffs, fractal trees, SSS/Fresnel, filmic S-curve grading & studio bloom.',
        guardrail: 'Init WebGL inside React useLayoutEffect; call recommendRenderQuality() and keep subSamples=1 + N8AO halfRes on CPU swangle.',
        recommendedSkills: ['3d-pbr-cinematic-engine', '3d-world-realism-shaders', '3d-cinematic-lookdev', 'r3f-postprocessing-pipeline'],
    },
    {
        id: 'rapier3d',
        name: 'Rapier 3D Physics Engine (WASM)',
        commandOrPackage: '@dimforge/rapier3d-compat + @react-three/rapier + /workspace/project/src/lib/rapierRig.ts',
        whenToUse: 'Rigid-body physics, gravity, collisions, domino cascades, falling debris, and bouncing props.',
        guardrail: 'Pre-bake fixed 1/60s substeps with bakeRapierTrajectory() per Remotion frame; never step with live wall-clock dt.',
        recommendedSkills: ['rapier-physics-simulation'],
    },
    {
        id: 'manim',
        name: 'Manim Community Edition',
        commandOrPackage: '/usr/local/bin/manim (Python /opt/motion-venv)',
        whenToUse: 'Mathematical proofs, calculus graphs, coordinate transformations, geometry, and 3Blue1Brown diagrams.',
        guardrail: 'Render individual scenes at 30fps (-qh --fps 30) and composite into Remotion via <OffthreadVideo>.',
        recommendedSkills: ['manim-math-and-geometry'],
    },
    {
        id: 'lottie_motion',
        name: 'Lottie + Framer Motion',
        commandOrPackage: '@remotion/lottie + lottie-web + framer-motion',
        whenToUse: 'Crisp scalable vector micro-animations, kinetic icons, badge reveals, and spring choreography.',
        guardrail: 'Drive <Lottie> via @remotion/lottie frame binding; derive Framer curves from Remotion spring()/interpolate().',
        recommendedSkills: ['lottie-and-framer-motion'],
    },
    {
        id: 'sfx_tonejs',
        name: 'Tone.js + Deterministic Procedural WAV Synth',
        commandOrPackage: '/usr/local/bin/sfx-synth + tone',
        whenToUse: 'Custom risers, whooshes, sub-bass impacts, chimes, fire crackle, desert drones, wind and water ambience.',
        guardrail: 'Prefer /usr/local/bin/sfx-synth for instant offline 48kHz stereo WAV generation into public/. Duck SFX cleanly below speech.',
        recommendedSkills: ['tonejs-and-procedural-sfx', 'sound-sfx-choreography'],
    },
    {
        id: 'moviepy',
        name: 'MoviePy v2 + NumPy Python Compositor',
        commandOrPackage: '/usr/local/bin/motion-python (moviepy>=2.0)',
        whenToUse: 'Python B-roll slicing, NumPy pixel/matte masks, or multi-layer clip preprocessing.',
        guardrail: 'Use MoviePy v2 API (.subclipped, .with_audio, CompositeVideoClip).',
        recommendedSkills: ['moviepy-python-compositor'],
    },
    {
        id: 'blender',
        name: 'Blender 4.2 LTS Headless',
        commandOrPackage: '/usr/local/bin/blender --background --python',
        whenToUse: 'Custom Boolean/procedural .glb 3D mesh modeling exported to Three.js, or 1-frame high-res Cycles hero stills.',
        guardrail: 'NO GPU on worker node: never Cycles-render multi-minute 1080p frame sequences; export .glb into Three.js/R3F instead.',
        recommendedSkills: ['blender-headless-cgi'],
    },
    {
        id: 'tts_whisper',
        name: 'Piper Local TTS, Gemini Studio Voices, Urdu/Hindi Edge & Whisper Alignment',
        commandOrPackage: '/usr/local/bin/tts-generate + /usr/local/bin/whisper-transcribe + /usr/local/bin/align-words',
        whenToUse: 'Voiceover synthesis (English, Hindi, Hinglish, Urdu/Roman Urdu, regional Indian) and millisecond word captions.',
        guardrail: 'Respect voiceMode=original_audio / custom_audio (never overwrite user speech).',
        recommendedSkills: ['reel-caption-sync-engine', 'ai-voice-audio-mastery', 'audio-pacing-sfx-mastering'],
    },
    {
        id: 'rbx_story_engine',
        name: 'Blocky 3D Story Engine (/opt/rbx-studio)',
        commandOrPackage: '/usr/local/bin/rbx-render + /opt/rbx-studio',
        whenToUse: 'Stylized blocky 3D stories, multi-character dialogue scenes, crowds, and 7 built-in 3D sets.',
        guardrail: 'Always generate audio & JSON autonomously via tts-generate/align-words; render with --gl=swangle.',
        recommendedSkills: ['3d-blocky-story-engine'],
    },
    {
        id: 'engineering_cutaway_3d',
        name: 'Engineering 3D Cutaway, Flow Pipe & Rigged GLB Kit',
        commandOrPackage: '/workspace/project/src/lib/realStage.ts + /opt/3d-assets/sailor.glb',
        whenToUse: '30-60m mechanical/infrastructure cutaways, animated pipes, directional FlowArrows, DropIn rigs, and CC0 sailor.glb character.',
        guardrail: 'Keep camera-to-sun azimuth lighting active and copy needed /opt/3d-assets files into public/.',
        recommendedSkills: ['3d-engineering-cutaway-kit'],
    },
    {
        id: 'gl_html_renderer',
        name: 'Standalone Three.js HTML Frame Renderer',
        commandOrPackage: '/usr/local/bin/gl-html-render',
        whenToUse: 'Pure static index.html Three.js scenes exposing window.frame(t), audio-less seamless loops (--duration), --preview auto contact sheets, --check-loop parity, GLSL diagnostics, and optional libass SRT captions.',
        guardrail: 'Keep /opt/3d-assets/lib local inside scene folder with zero external network requests.',
        recommendedSkills: ['webgl-html-frame-renderer'],
    },
    {
        id: 'audio_qa_suite',
        name: 'Audio Pause-Tightening, 28-SFX Mix & Visual QA Suite',
        commandOrPackage: '/usr/local/bin/align-words + tighten-pauses + mix-audio + /opt/sfx-library + qa-score + verify-final',
        whenToUse: 'Dead-pause tightening, riser-lead audio mixing over 28 CC0 SFX WAVs, voice health checks, and post-render QA contact sheets.',
        guardrail: 'Run pause tightening before caption/shot alignment so cuts track tightened word timestamps.',
        recommendedSkills: ['audio-pacing-sfx-mastering', 'visual-qa-and-contact-sheet'],
    },
    {
        id: 'enhance_upscale',
        name: 'Auto Video Upscale, Beauty Grade & DeepFilterNet3 Voice Denoise',
        commandOrPackage: '/usr/local/bin/enhance-media + /usr/local/bin/deep-filter + ffmpeg (zscale lanczos + cas + hqdn3d + deband + eq)',
        whenToUse: 'Automatic source quality inspection, 48kHz DeepFilterNet3 background noise removal, adaptive beauty contrast/lighting, and 1080p/2K upscaling (when enhanceMedia !== false).',
        guardrail: 'Prefer enhancedPath from MANIFEST.json. Respect enhanceMedia=false when user disables auto-enhance.',
        recommendedSkills: ['media-upscale-voice-beauty'],
    },
    {
        id: 'cut_retakes',
        name: 'Filler Word & Stutter Retake Remover',
        commandOrPackage: '/usr/local/bin/cut-retakes',
        whenToUse: "Remove spoken hesitation fillers ('um', 'uh', 'erm') and duplicate false-start retakes using Whisper word timestamps.",
        guardrail: 'Always preserve 180ms speech boundaries so words are never clipped mid-syllable.',
        recommendedSkills: ['reel-silence-trim'],
    },
    {
        id: 'ffmpeg_visual_fx',
        name: 'FFmpeg & Remotion Visual FX, Beat Zoom & Censor Recipes',
        commandOrPackage: './lib/HyperFrameCards.tsx (BeatZoomEffect + 6 SVG cards) + /opt/video-skills/ffmpeg-visual-fx.md',
        whenToUse: 'Film grain, vignette, VHS/chromatic glitch, handheld camera shake, speed ramps, privacy blur masks, and vocal-beat punch zooms.',
        guardrail: 'Keep BeatZoomEffect tied to useCurrentFrame() and apply censor masks cleanly with boxblur coordinates inside bounds.',
        recommendedSkills: ['ffmpeg-visual-fx', 'hyperframes-callout-cards'],
    },
];

export interface ResolvedSkillPayload {
    slug: string;
    name: string;
    category: string;
    isBase: boolean;
    instructionsMd: string;
}

/**
 * Pure built-in skill resolver: always includes all 8 Base Building-Block skills
 * (including autonomous-skill-and-tool-router), automatically attaches matching tool &
 * 3D realism skills from prompt/style intent even if not manually checked, and
 * returns unresolved custom skill IDs for DB lookup.
 */
export function resolveBuiltInSkillsForJob(params: {
    skillIds?: string[];
    prompt?: string;
    stylePreset?: string;
    enhanceMedia?: boolean;
    useStockImages?: boolean;
    useSoundEffects?: boolean;
    useVideoEffects?: boolean;
    hasSpeakingCharacter?: boolean;
    inputMode?: string;
    extraSkillSlugs?: string[];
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
    const promptText = String(params.prompt || '');
    const simplicityOnly = SIMPLICITY_OVERRIDE_RE.test(promptText);

    const ensureSkill = (slug: string) => {
        if (!ids.includes(`builtin:${slug}`) && !ids.includes(slug)) {
            ids.push(`builtin:${slug}`);
        }
    };

    if (!simplicityOnly && (params.stylePreset === '3d_studio' || AUTO_3D_HINT_RE.test(promptText))) {
        ensureSkill('3d-pbr-cinematic-engine');
        ensureSkill('3d-world-realism-shaders');
        ensureSkill('3d-cinematic-lookdev');
        ensureSkill('r3f-postprocessing-pipeline');
    }
    if (!simplicityOnly && AUTO_BLOCKY_HINT_RE.test(promptText)) {
        ensureSkill('3d-blocky-story-engine');
    }
    if (!simplicityOnly && AUTO_ENGINEERING_HINT_RE.test(promptText)) {
        ensureSkill('3d-engineering-cutaway-kit');
    }
    if (!simplicityOnly && AUTO_GL_HTML_HINT_RE.test(promptText)) {
        ensureSkill('webgl-html-frame-renderer');
    }
    if (AUTO_AUDIO_QA_HINT_RE.test(promptText) || params.useSoundEffects === true) {
        ensureSkill('audio-pacing-sfx-mastering');
    }
    if (/\b(qa|contact sheet|storyboard|verify final)\b/i.test(promptText)) {
        ensureSkill('visual-qa-and-contact-sheet');
    }
    if (AUTO_RAPIER_HINT_RE.test(promptText)) {
        ensureSkill('rapier-physics-simulation');
    }
    if (AUTO_MANIM_HINT_RE.test(promptText)) {
        ensureSkill('manim-math-and-geometry');
    }
    if (AUTO_LOTTIE_HINT_RE.test(promptText)) {
        ensureSkill('lottie-and-framer-motion');
    }
    if (AUTO_AUDIO_HINT_RE.test(promptText) || AUTO_3D_HINT_RE.test(promptText) || params.useSoundEffects === true) {
        ensureSkill('tonejs-and-procedural-sfx');
        if (params.useSoundEffects === true) {
            ensureSkill('sound-sfx-choreography');
        }
    }
    if (params.useStockImages === true || AUTO_OPENVERSE_HINT_RE.test(promptText)) {
        ensureSkill('stock-broll-card-compositor');
    }
    if (params.useVideoEffects === true || AUTO_MOTIONMAXXING_HINT_RE.test(promptText)) {
        ensureSkill('motionmaxxing-kinetic-polish');
    }
    if (AUTO_GSAP_HINT_RE.test(promptText)) {
        ensureSkill('gsap-deterministic-timelines');
    }
    if (AUTO_HYPERFRAMES_HINT_RE.test(promptText)) {
        ensureSkill('hyperframes-callout-cards');
    }
    if (params.inputMode === 'video' || AUTO_AUTO_EDITOR_HINT_RE.test(promptText)) {
        ensureSkill('reel-silence-trim');
    }
    for (const slug of params.extraSkillSlugs || []) {
        if (slug) ensureSkill(slug);
    }
    if (params.hasSpeakingCharacter === true) {
        ensureSkill('split-screen-character-presenter');
        ensureSkill('character-rig-acting');
    }
    if (/\b(bento|saas|dashboard|app mockup|whatsapp|carousel|countdown|real estate|workflow diagram)\b/i.test(promptText)) {
        ensureSkill('bento-ui-saas-explainer');
        ensureSkill('pro-2d-themes');
    }
    if (/\b(minimal|editorial|swiss|monograph|blueprint|keynote|stripe|notion|theme)\b/i.test(promptText)) {
        ensureSkill('pro-2d-themes');
    }
    if (params.inputMode === 'script' || params.inputMode === 'voice' || params.inputMode === 'video') {
        ensureSkill('reel-kinetic-captions');
    }
    if (/\b(carousel|slide|swipe|5 steps|3 seconds)\b/i.test(promptText)) {
        ensureSkill('kinetic-carousel-reels');
    }
    if (AUTO_MOVIEPY_HINT_RE.test(promptText)) {
        ensureSkill('moviepy-python-compositor');
    }
    if (AUTO_BLENDER_HINT_RE.test(promptText)) {
        ensureSkill('blender-headless-cgi');
    }
    if (params.enhanceMedia !== false) {
        ensureSkill('media-upscale-voice-beauty');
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

# Trimqa Sandbox Video Skills Directory (`/opt/video-skills`)

Explore and `cat /opt/video-skills/<slug>.md` whenever the user prompt calls for any domain capability.

| Slug | Category | Base | Description |
| :--- | :--- | :---: | :--- |
| `base-deterministic-frames` | `base` | YES | Pure frame(t) rendering with seeded randomness so every frame matches identically. |
| `base-beat-sheet` | `base` | YES | Structure any prompt into logline, timed beats, and one clear visual read per shot. |
| `base-safe-zones-type` | `base` | YES | Lock 9:16/16:9/1:1 canvas, 30fps, clean whitespace, and a strict 2-3 color anti-AI-slop design system. |
| `base-audio-mastering` | `base` | YES | Voice-first timing, EBU R128 loudness normalization, and ducked background music. |
| `base-render-qa-loop` | `base` | YES | Verify preview stills, layout bounds, duration, and H.264/AAC MP4 before completing. |
| `base-autonomous-skill-router` | `base` | YES | Always explore /opt/video-skills/INDEX.md and /opt/video-tools/CAPABILITIES.json and auto-load every matching tool & realism skill. |
| `base-shortcraft-retention` | `base` | YES | Zero-blank opening frame (t=0.00s visual hook), 2.5s visual pattern interrupts, countdown rings, and strike-through reframes using ./lib/shortcraftPrimitives.tsx. |
| `base-voice-language-intelligence` | `base` | YES | Detects Hindi/Hinglish/regional Indian/English script languages and automatically overrides incompatible TTS voice models so pronunciation always sounds native. |
| `3d-pbr-cinematic-engine` | `3d_cgi` | auto/opt | Detailed Three.js 3D pipeline: procedural geometry, PBR materials, instancing, shadows, water shader, emissive lights, particles, N8AO & ACESFilmic bloom. |
| `3d-world-realism-shaders` | `3d_cgi` | auto/opt | All 19 anti-plastic realism pillars: displacement cliffs, fractal trees, alpha-masked foliage, FBM sand/rust/wood/moss maps, N8AO, Reflector water, flow maps, caustics, SSS, Fresnel, god-rays & blackbody fire. |
| `3d-cinematic-lookdev` | `3d_cgi` | auto/opt | Procedural noise, tangent normal maps, roughness grading, ambient occlusion, natural shading, HDRI sky IBL, soft shadows, particle simulation, volumetric god-rays, motion blur & cinematic color grading. |
| `rapier-physics-simulation` | `3d_cgi` | auto/opt | Deterministic fixed-timestep WASM rigid-body collisions, gravity, domino cascades, boulders, and vehicle bounces via @dimforge/rapier3d-compat & @react-three/rapier. |
| `r3f-postprocessing-pipeline` | `3d_cgi` | auto/opt | Declarative @react-three/fiber v8, @react-three/drei v9, @remotion/three <ThreeCanvas>, N8AO ambient occlusion, Bloom & ToneMapping tuned for headless swangle CPU rendering. |
| `blender-headless-cgi` | `3d_cgi` | auto/opt | Use headless /usr/local/bin/blender --background --python to bake custom complex .glb meshes for Three.js or render Cycles hero stills under CPU limits. |
| `3d-blocky-story-engine` | `3d_cgi` | auto/opt | Parametric blocky 3D character engine with rigged avatars, expressions, crowds, 16+ clips, 7 parametric sets, day/dusk/night looks & rbx-render CLI. |
| `3d-engineering-cutaway-kit` | `3d_cgi` | auto/opt | Semi-realistic 30-60m engineering stages (createRealStage, createRealWater, createRealPost), animated pipes, FlowArrows, DropIn rigs & CC0 sailor.glb character. |
| `webgl-html-frame-renderer` | `3d_cgi` | auto/opt | Deterministic Chromium WebGL renderer (/usr/local/bin/gl-html-render) for pure static Three.js index.html scenes exposing window.frame(t), with SRT burn-in. |
| `2d-animation` | `2d_animation` | auto/opt | Full 2D pipeline for motion graphics, silent stories, lip-sync explainers, and hand-drawn looks. |
| `manim-math-and-geometry` | `2d_animation` | auto/opt | Render 3Blue1Brown-grade vector animations, coordinate axes, smooth morphing graphs, and mathematical scenes via headless /usr/local/bin/manim. |
| `lottie-and-framer-motion` | `2d_animation` | auto/opt | Generate parametric Lottie JSON animations rendered via @remotion/lottie + lottie-web synced frame-by-frame alongside deterministic Framer Motion / spring choreography. |
| `mma-animation` | `2d_animation` | auto/opt | Seekable HTML/CSS/JS explainers with 7 themes: classic, dark, blueprint, pop, luxe, minimal, industrial. |
| `arch-diagram` | `2d_animation` | auto/opt | Crisp SVG technical diagrams with locked node taxonomy and numbered ①②③ flow arrows. |
| `detail-craft` | `2d_animation` | auto/opt | Base + texture + edge layering, subtle paper grain, hatching, and depth line weights. |
| `character-rig-acting` | `2d_animation` | auto/opt | Reusable model sheets, offset limb timing, blinks, and expressive poses across scenes. |
| `reel-caption-sync-engine` | `reel_engine` | auto/opt | Sample-accurate Whisper-to-Remotion word-by-word caption highlighter synced to audio beats & safe zones. |
| `reel-image2pipe-renderer` | `reel_engine` | auto/opt | Stream deterministic Chromium frames directly into FFmpeg pipe with zero temp PNG bloat. |
| `reel-style-matcher` | `reel_engine` | auto/opt | Match palette, contrast/saturation grade, transition duration, and pacing from a style profile. |
| `reel-silence-trim` | `reel_engine` | auto/opt | Tighten pauses cleanly using /usr/local/bin/auto-editor (plus FFmpeg fallback) for high-retention Reels. |
| `reel-kinetic-captions` | `reel_engine` | auto/opt | Sample-accurate word timestamps via faster-whisper synced to 52 curated Caption V2 templates (./lib/CaptionOverlay.tsx) & 40 fonts. |
| `pro-2d-themes` | `2d_animation` | auto/opt | Access all 20 curated Pro 2D Aesthetic Themes (./lib/proTemplatesCatalog.ts) with locked palettes, typography, and motion directives. |
| `reel-talking-head-card` | `reel_engine` | auto/opt | Pair speaker talking-head cards seamlessly with full-screen 2D animated proof scenes. |
| `reel-ig-pacing-125x` | `reel_engine` | auto/opt | Energetic 1.15x-1.25x voice tempo via pitch-preserving FFmpeg atempo for Reels/Shorts. |
| `reel-campaign-creatives` | `reel_engine` | auto/opt | Export matching dark/light banners (1920x1080) and carousel slide frames (1080x1350). |
| `moviepy-python-compositor` | `reel_engine` | auto/opt | Programmatic Python v2 clip slicing, NumPy pixel/luma masks, Ken Burns pans, and audio layering via /usr/local/bin/motion-python. |
| `media-upscale-voice-beauty` | `reel_engine` | auto/opt | Inspects source quality, removes voice background noise via DeepFilterNet3, stabilizes low/loud volume to -14 LUFS human level, balances lighting/beauty, and upscales up to 1080p/2K QHD. |
| `script-hooks-and-storytelling` | `scripting` | auto/opt | High-CTR opening hooks, Video Framing, tension-to-proof arcs, and chain Shorts. |
| `script-doctor` | `scripting` | auto/opt | Eliminate fluff, add punchy pattern interrupts, and sharpen technical explainer pacing. |
| `plain-script` | `scripting` | auto/opt | Break complex topics down to crisp 16-year-old-friendly language with clear analogies. |
| `teleprompter-polish` | `scripting` | auto/opt | Natural read-aloud lines under 12 words per sentence for smooth narration cadence. |
| `design-storytelling` | `scripting` | auto/opt | Frame product demos and UI reveals around before/after user friction and clarity. |
| `pitch` | `scripting` | auto/opt | Tight investor/customer pitch arc: pain, unfair insight, live proof, traction, ask. |
| `ai-voice-audio-mastery` | `audio_voice` | auto/opt | Voice selection, pronunciation-safe TTS text prep, EQ/de-noise, and voice QA. |
| `sound-sfx-choreography` | `audio_voice` | auto/opt | Sync whoosh, pop, click, ding, and alert SFX onto kinetic visual entrances. |
| `tonejs-and-procedural-sfx` | `audio_voice` | auto/opt | Synthesize broadcast-clean SFX, risers, sub-bass booms, arps, fire crackle, desert drones, and flowing water WAV beds deterministically with /usr/local/bin/sfx-synth & tone. |
| `ai-image-generation-systems` | `visuals_seo` | auto/opt | Consistent subject, composition, lighting, palette, texture, and negative rules. |
| `ai-video-and-stock-pipeline` | `visuals_seo` | auto/opt | Combine 2D vector motion, stock visuals, and kinetic data cards into a cohesive shot sheet. |
| `youtube-seo-discovery` | `visuals_seo` | auto/opt | Ensure thumbnail poster frame, headline, and first 10 seconds deliver the exact promised payoff. |
| `bento-ui-saas-explainer` | `2d_animation` | auto/opt | Crisp white grid-paper bento cards, iPhone/browser mockups, live typing search, cursor clicks, notifications, rubber stamps & rising SVG charts. |
| `split-screen-character-presenter` | `2d_animation` | auto/opt | Top 58% animated workflow/screencast UI mockup + bottom 42% blinking & lip-synced 2D presenter character card. |
| `stock-broll-card-compositor` | `visuals_seo` | auto/opt | Use Openverse CC0/CC-BY, Pexels & Pixabay photography + audio cleanly inside structured rounded UI proof cards. |
| `gsap-deterministic-timelines` | `2d_animation` | auto/opt | Drive GSAP stagger, power3/back/expo easing and SVG morph motion deterministically per Remotion frame via ./lib/gsapTimeline.ts. |
| `motionmaxxing-kinetic-polish` | `2d_animation` | auto/opt | High-impact overshoot springs, punch-in camera rigs, whip-pan transitions, and rubber stamp slams via ./lib/motionPrimitives.tsx. |
| `hyperframes-callout-cards` | `2d_animation` | auto/opt | Instant metric counters, Vox explainers, SaaS checkmarks & split-comparison SVG cards via /usr/local/bin/hyperframe-render. |
| `kinetic-carousel-reels` | `reel_engine` | auto/opt | Swipeable horizontal slide cards, 3-2-1 circular countdown rings, strike-through reframes & interactive Comment CTA boxes. |
| `audio-pacing-sfx-mastering` | `audio_voice` | auto/opt | Deterministic word timing (align-words), silence compression (tighten-pauses), voice checks (voice-check), and riser/whoosh/ambience mixing (mix-audio) over /opt/sfx-library. |
| `visual-qa-and-contact-sheet` | `visuals_seo` | auto/opt | Automated post-render frame/cut/audio verification (verify-final), style/motion QA scoring (qa-score), storyboard labeling (board-sheet) & script pacing check (script-check). |
| `ffmpeg-visual-fx` | `visuals_seo` | auto/opt | Audio beat-pulse zoom (BeatZoomEffect), privacy region censor boxblur, film grain, vignette, chromatic glitch, handheld camera shake & speed ramps. |
| `carousel-hook-psychology` | `carousel` | auto/opt | Scroll-stopping Slide 1 cover framing, <=10-word bold hooks, highlighted tension phrase, and immediate Slide 2 payoff. |
| `carousel-layout-grammar` | `carousel` | auto/opt | Safe 64px perimeter padding, >=58px H1 / >=26px body typography, <=45 words/slide, and alternating slide rhythms. |
| `carousel-stock-cutouts` | `carousel` | auto/opt | Deduplicated Pexels/Pixabay/Openverse/Library visual selection, smart portrait cropping, and rembg MIT sticker cutouts. |
| `carousel-qa-critique` | `carousel` | auto/opt | Inspect scrollHeight/scrollWidth overflow, WCAG contrast >=4.5:1, edge clipping, broken images, and cutout overlap. |
| `carousel-cta-conversion` | `carousel` | auto/opt | Final slide single-focus save/bookmark/DM ask aligned with audience intent and brand CTAs. |

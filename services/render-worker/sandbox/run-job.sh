#!/usr/bin/env bash
set -euo pipefail

# Expected environment (passed strictly per-job by host render-worker):
#   AGENT_PROVIDER   = ANTIGRAVITY | CLAUDE_CODE | DEVIN | CODEX_CLI | KIRO_CLI | CLINE_CLI | GOOSE_CLI | KILO_CODE | GITHUB_COPILOT | GEMINI_CLI | OPENCODE | QWEN_CODE | AIDER_CLI | MISTRAL_VIBE | ROVO_DEV
#   JOB_ID           = uuid
#   REQUEST_JSON     = /workspace/REQUEST.json
#   OUT_DIR          = /workspace/out
#
# Expected mounts:
#   /workspace       = ephemeral per-job directory (wiped immediately after exit)
#   /home/renderuser = decrypted per-user CLI credential home (ONLY for this userId)

# Deterministic Shorts Caption & Template Editor mode (zero LLM calls)
if grep -q '"jobType": "caption_editor"' /workspace/REQUEST.json 2>/dev/null; then
  exec /usr/local/bin/caption-editor-job
fi

mkdir -p "${OUT_DIR:-/workspace/out}" /tmp/remotion-webpack-cache /workspace/.cache /workspace/.npm
# Use /workspace/.cache (exec-enabled) instead of noexec /tmp so native CLI prebuilds (e.g. Copilot cli-native.node) load cleanly.
export XDG_CACHE_HOME="/workspace/.cache"
export npm_config_cache="/workspace/.npm"
printf '{"percent":18,"status":"PLANNING","message":"Loading skills & analyzing workspace assets..."}\n' > "${OUT_DIR:-/workspace/out}/progress.json" || true
# Seed starter Remotion + Three.js template if this is a fresh job (do not overwrite revision source)
if [ ! -f /workspace/project/package.json ] && [ -d /opt/template-remotion ]; then
  cp -rn /opt/template-remotion/package.json /opt/template-remotion/tsconfig.json /opt/template-remotion/remotion.config.ts /opt/template-remotion/src /workspace/project/
elif [ -d /opt/template-remotion/src/lib ]; then
  mkdir -p /workspace/project/src/lib
  cp -f /opt/template-remotion/src/lib/threeStage.ts /workspace/project/src/lib/threeStage.ts
  cp -f /opt/template-remotion/src/lib/realStage.ts /workspace/project/src/lib/realStage.ts
  cp -f /opt/template-remotion/src/lib/rapierRig.ts /workspace/project/src/lib/rapierRig.ts
  for helper in threeCinematicFx.ts SpeakingCharacter.tsx gsapTimeline.ts motionPrimitives.tsx shortcraftPrimitives.tsx captionTemplates.ts proTemplatesCatalog.ts CaptionOverlay.tsx; do
    if [ -f "/opt/template-remotion/src/lib/${helper}" ]; then
      cp -f "/opt/template-remotion/src/lib/${helper}" "/workspace/project/src/lib/${helper}"
    fi
  done
fi
# Always refresh remotion.config.ts from template so GL & Webpack cache optimizations apply even on resumed jobs
if [ -f /opt/template-remotion/remotion.config.ts ]; then
  cp -f /opt/template-remotion/remotion.config.ts /workspace/project/remotion.config.ts
fi
# Shallow-link pre-warmed node_modules so Remotion runs offline while routing node_modules/.cache/webpack
# into the writable persistent host cache mount (/tmp/remotion-webpack-cache).
if [ -d /opt/template-remotion/node_modules ]; then
  if [ -L /workspace/project/node_modules ]; then
    rm -f /workspace/project/node_modules
  fi
  mkdir -p /workspace/project/node_modules/.cache
  ln -sfn /tmp/remotion-webpack-cache /workspace/project/node_modules/.cache/webpack
  for pkg in /opt/template-remotion/node_modules/* /opt/template-remotion/node_modules/.[!.]*; do
    [ -e "$pkg" ] || continue
    base=$(basename "$pkg")
    [ "$base" = ".cache" ] && continue
    [ -e "/workspace/project/node_modules/$base" ] || ln -sfn "$pkg" "/workspace/project/node_modules/$base"
  done
fi
# Extract 6-frame contact sheets + ffprobe JSON for any user style reference videos
if [ -d /workspace/style/references ]; then
  ref_idx=1
  for ref_vid in /workspace/style/references/*.mp4 /workspace/style/references/*.mov /workspace/style/references/*.webm /workspace/style/references/*.mkv /workspace/style/references/*.m4v; do
    [ -e "$ref_vid" ] || continue
    ffprobe -v quiet -print_format json -show_format -show_streams "$ref_vid" > "/workspace/style/references/ref_${ref_idx}_probe.json" || true
    dur=$(ffprobe -v error -show_entries format=duration -of default=noprint_wrappers=1:nokey=1 "$ref_vid" 2>/dev/null || echo "10")
    step=$(python3 -c "d=max(1.0, float('${dur:-10}')); print(max(0.1, 6.0/d))" 2>/dev/null || echo "0.5")
    ffmpeg -y -i "$ref_vid" -vf "fps=${step},scale=360:-1,tile=3x2" -frames:v 1 -q:v 3 "/workspace/style/references/ref_${ref_idx}_sheet.jpg" >/dev/null 2>&1 || true
    ref_idx=$((ref_idx + 1))
  done
fi
cd /workspace/project
if [ -d /opt/caption-fonts ]; then
  mkdir -p /workspace/project/public
  [ -e /workspace/project/public/caption-fonts ] || ln -sfn /opt/caption-fonts /workspace/project/public/caption-fonts
fi

# Balance exposure/beauty, cancel background voice noise (DeepFilterNet3), upscale sub-HD sources,
# and run multimodal visual + audio analysis into VIDEO_ANALYSIS.md / ASSET_ANALYSIS.md
# unless sandbox-runner reused the identical pre-enhanced checkpoint cache (`reuseCachedMedia: true`).
if [ -f /workspace/assets/MANIFEST.json ] && ! grep -q '"reuseCachedMedia": true' /workspace/REQUEST.json 2>/dev/null; then
  printf '{"percent":19,"status":"PLANNING","message":"Analyzing attached videos, voice & asset quality..."}\n' > "${OUT_DIR:-/workspace/out}/progress.json" || true
  /usr/local/bin/enhance-media --pre --assets-dir /workspace/assets --public-dir /workspace/project/public --request /workspace/REQUEST.json || true
fi

# Mirror request, project context, styles, and analyzed asset manifests directly inside CWD (/workspace/project/.trimqa)
# so even strictly CWD-sandboxed CLIs always read every context/video analysis file without permission denials.
mkdir -p /workspace/project/.trimqa
for ctx_src in /workspace/REQUEST.json /workspace/PROJECT_CONTEXT.md /workspace/style/STYLE.md /workspace/assets/MANIFEST.json /workspace/assets/ENHANCEMENT_REPORT.json /workspace/assets/CLIPS_ANALYSIS.json /workspace/assets/merged_transcript.json /workspace/assets/VIDEO_ANALYSIS.md /workspace/assets/ASSET_ANALYSIS.md /workspace/assets/stock/STOCK_MANIFEST.json; do
  if [ -f "$ctx_src" ]; then
    cp -f "$ctx_src" "/workspace/project/.trimqa/$(basename "$ctx_src")" || true
  fi
done
if [ -d /workspace/style/references ]; then
  mkdir -p /workspace/project/.trimqa/style_references
  cp -rf /workspace/style/references/* /workspace/project/.trimqa/style_references/ 2>/dev/null || true
fi
chmod -R a+r /workspace/project/.trimqa 2>/dev/null || true

STARTER_COMP_SHA=""
if [ -f /opt/template-remotion/src/Composition.tsx ] && [ -f /workspace/project/src/Composition.tsx ]; then
  STARTER_COMP_SHA=$(sha256sum /opt/template-remotion/src/Composition.tsx | awk '{print $1}' || true)
fi

PROMPT_FILE="/workspace/agent_prompt.txt"
cat <<'EOF' > "$PROMPT_FILE"
You are building a studio-grade 2D/3D motion-graphics video inside /workspace/project.
Read /workspace/REQUEST.json for the user's prompt, aspect ratio, duration target (up to 300s / 5 min), voice settings, brand colors, and instructions.
If /workspace/assets/MANIFEST.json exists, inspect the user-attached videos, images, and audio files in /workspace/assets/ and weave them cleanly into the edit/composition.

Requirements:
1. AUTONOMOUS SKILL, TOOL DECIDER & TOOLKIT DISCOVERY (CRITICAL FIRST STEP):
   - Read `/workspace/REQUEST.json` (`toolPlan` generated by the Decider Agent for this video archetype), `/workspace/skills/INDEX.md`, `/opt/video-tools/CAPABILITIES.json`, AND `/opt/video-skills/INDEX.md`.
   - Use the tools selected in `REQUEST.json.toolPlan` for this video type AND proactively `cat /opt/video-skills/<slug>.md` whenever a scene calls for additional capabilities:
     - `/usr/local/bin/auto-editor`: Smart dead-air / jump-cut rough cuts on uploaded talking-head clips & screencasts.
     - `/usr/local/bin/hyperframe-render`: Instant high-contrast SVG callout cards (`hormozi-counter`, `vox-explainer`, `saas-callout`, `quote-reveal`, `split-comparison`) + FFmpeg overlay filters.
     - `/usr/local/bin/openverse-fetch`: Zero-key CC0/CC-BY Openverse images & audio (plus `/workspace/assets/stock/STOCK_MANIFEST.json`).
     - `gsap` + `./lib/gsapTimeline.ts`: Deterministic GSAP timeline choreography (`evalGsapState` / `evalGsapTrack`) synced strictly to `useCurrentFrame()`.
     - `./lib/shortcraftPrimitives.tsx` & `./lib/motionPrimitives.tsx`: Scroll-stopping Shortcraft countdown/reframe hooks and Motionmaxxing camera zoom-punch, spring & stamp rigs.
     - Three.js/R3F/N8AO, Rapier3D physics, `./lib/threeStage.ts` (`createProceduralOcean`, `sampleWaveSurface`, `createAtmosphericSkyAndHaze`, `createTileableNoise3DTexture`, `weatherMaterial`, `createLoopingParticleSwarm`, `createFilmicFinishPass`, `createSplineCurve`, `recommendRenderQuality`), `./lib/realStage.ts` (`RealStage`, `RealWater`, `RealPost`, `Pipe`, `FlowArrows`, `DropIn`, `loadGltfAsset`), `/opt/3d-assets/sailor.glb`, `/usr/local/bin/rbx-render` (Blocky 3D Story Engine), `/usr/local/bin/gl-html-render` (standalone Three.js `window.frame(t)` HTML renderer supporting `--duration` audio-less loops, `--preview auto`, `--check-loop`), `/usr/local/bin/manim`, `/usr/local/bin/motion-python` (MoviePy v2 + OpenCV + Playwright), `/usr/local/bin/blender` (proactively model custom `.glb` 3D objects/devices/cutaways whenever a prompt benefits from detailed 3D meshes and load them via `loadGltfAsset` / `@react-three/drei`), `/usr/local/bin/sfx-synth`, `/usr/local/bin/align-words`, `/usr/local/bin/tighten-pauses`, `/usr/local/bin/mix-audio` (28 CC0 WAVs in `/opt/sfx-library`), and `/usr/local/bin/qa-score` + `/usr/local/bin/verify-final`.
     - **2D Quality First:** Keep Remotion + React + Chromium (`--gl=swiftshader`) as the primary 2D engine; only use headless FFmpeg standalone assembly when `inputMode` explicitly asks for a pure raw clip trim/export.
2. DESIGN DISCIPLINE, ZERO-BLANK FRAME 0 HOOK & REALISTIC 3D SHADERS:
   - **ZERO-BLANK OPENING FRAME MANDATE (`t = 0.00s` — MANDATORY FOR EVERY VIDEO):** At `frame === 0` (`0.00s`), the full scene MUST ALREADY BE VISIBLY RENDERED (`opacity >= 0.90` on background, hero card/visual subject/character/clip, and bold curiosity headline). NEVER start on a blank canvas, solid black/white screen, or `<Sequence from={15}>` / `opacity: 0 -> 1` delay where voiceover speaks over empty screen for 1-3 seconds! Animate motion-in-place (`scale: 0.95 -> 1.0`, zoom punch, highlight sweep) over already-visible elements.
   - Always make scenes look studio-crafted, clean, clear, and uncluttered (`>= 35%` open whitespace), restricting palettes to 2-3 cohesive tones unless the user asks for vivid colors.
   - **Default Palette (Crisp White & Warm Orange Studio):** ONLY when `instructions.useBrandIdentity === false` OR no Brand Identity colors / custom style / prompt colors exist, default to a bright, crisp **White / Off-White (`#FFFFFF` / `#F8FAFC`)** background with clean **Charcoal (`#18181B`)** text, subtle light cards (`#F4F4F5`), and **Warm Orange (`#EA580C` / `#F97316`)** accent highlights. NEVER default to dark cyan or dark neon templates.
   - **CRITICAL HEADLESS SPEED GUARDRAIL (NO CPU STALLS — MANDATORY EVEN WITH CUSTOM STYLES):**
     - NEVER use CSS `filter: blur(...)`, `backdropFilter: blur(...)`, large multi-pass `boxShadow` blur radius `> 12px`, animated CSS `radial-gradient(...)`, or repeating CSS `radial-gradient(...)` dot-grids anywhere in TSX (software Chromium stalls ~3s/frame).
     - Use solid flat colors, crisp `1px–1.5px` translucent borders, lightweight static `<svg>` dot/grid patterns (`<pattern>`), or static pre-rendered PNG/JPG backdrops generated once via Python/Pillow if you want glows/vignettes.
     - Remotion `remotion.config.ts` automatically selects fast `--gl=swiftshader` for 2D (~100ms/frame) and `--gl=swangle` for Three.js WebGL 3D. NEVER override `--gl=swangle` on pure 2D compositions and NEVER run speculative multi-pass render benchmarks!
   - **LIVE PROGRESS TRACKING:** Update `${OUT_DIR:-/workspace/out}/progress.json` cleanly at early stages ONLY: `{"percent":24,"status":"PLANNING","message":"Generating voiceover & Whisper captions..."}` -> `{"percent":34,"status":"GENERATING_SCENES","message":"Building motion scenes..."}` -> `{"percent":44,"status":"GENERATING_SCENES","message":"Checking type safety & 2 preview stills..."}`. **NEVER write `percent >= 46` manually** — `/usr/local/bin/render-final` automatically streams live Remotion frame % (`46%` -> `84%`) to `progress.json` during rendering!
   - **Photoreal 3D & Physics (`threeStage.ts`, `threeCinematicFx.ts`, `rapierRig.ts`, `@react-three/fiber`, `@react-three/drei`, `@react-three/postprocessing` + `n8ao`):** When creating 3D worlds, environments, terrain, vehicles, oceans, weather, cabins, forests, or objects, call `recommendRenderQuality(renderer)` (keep `recommendedSubSamples = 1` on `swiftshader`/`swangle`; never run 16x full-scene sub-frame accumulation on CPU workers) and inspect preview stills before full render. Compose real procedural FBM textures (`createProceduralTexturePack()`), UV-free triplanar 3D surface wear (`weatherMaterial()`), tangent-space `normalMap` cracks, contrasting chrome-vs-rust `roughnessMap`, displacement-carved cliffs/dunes (`createDisplacementTerrainMesh`), recursive fractal trees with `alphaTest: 0.45` cutout foliage (`createFractalTreeGroup`), `PCFSoftShadowMap` tight shadow frustums + `N8AO` (`halfRes`, `aoSamples=8`) anti-float AO, dispersion ocean swells (`createProceduralOcean()` + CPU `sampleWaveSurface()`), planar `Reflector` water + flow maps + underwater caustics (`createReflectiveWaterWithCaustics`, `createCausticFloorMaterial`), atmospheric sky/clouds/lightning + height haze (`createAtmosphericSkyAndHaze`, `createTileableNoise3DTexture`, `THREE.FogExp2`, `createVolumetricShaftCone`), GPU-instanced `createLoopingParticleSwarm()`, smooth closed-loop Hermite camera splines (`createSplineCurve`), backlit `Subsurface Scattering` (`createSubsurfaceMaterial`), `Fresnel` rim shaders (`createFresnelRimMaterial`), FBM blackbody HDR fire (`createProceduralFireMesh`), `Bloom`, `ACESFilmicToneMapping`, and `createFilmicFinishPass()`. Use `bakeRapierTrajectory()` (`@dimforge/rapier3d-compat`) for deterministic rigid-body physics, `@remotion/lottie` for vector micro-icons, `/usr/local/bin/manim` for math/geometry proofs, `/usr/local/bin/motion-python` (MoviePy v2) for Python B-roll/masks, `/usr/local/bin/blender` for custom `.glb` meshes or hero Cycles stills (never long CPU sequences), and `/usr/local/bin/sfx-synth` (`whoosh`, `riser`, `boom`, `chime`, `click`, `wind_bed`, `desert_drone`, `fire_crackle`, `water_stream`, `arp`) for broadcast-clean procedural audio!
   - ALWAYS initialize WebGL (`createStudioStage`) AND call `renderAt()` inside `React.useLayoutEffect` so single-frame `remotion still` renders never capture blank canvases. If the user explicitly asks for simple/minimalist/flat visuals, honor their simplicity override.
3. PERSONAL EDITING STYLE, BRAND IDENTITY (COLORS + LANGUAGE) & REFERENCE MATCHING:
   - FIRST check `/workspace/PROJECT_CONTEXT.md` and `instructions.useBrandIdentity` in `/workspace/REQUEST.json`:
     - When `instructions.useBrandIdentity !== false` (ENABLED by default): STRICTLY follow the project's **Primary Brand Color**, **Secondary Brand Color**, **Brand Font**, **Spoken Voiceover Language** (e.g. English, Hindi Devanagari, Hinglish Romanized, etc.), **On-Screen Captions & Titles Language**, brand tone, target audience, and forbidden words across ALL scenes, charts, cards, scripts (`script.txt`), AI voiceover (`tts-generate`), and captions — UNLESS the user's own prompt, script, or uploaded audio explicitly specifies different colors or language.
     - When `instructions.useBrandIdentity === false`: Brand Identity is turned OFF by the user — do NOT force workspace brand colors or brand content language; follow ONLY the user's prompt, script, uploaded voice/audio, and chosen style.
   - If /workspace/style/STYLE.md exists, read it FIRST alongside any reference MP4 contact sheets (/workspace/style/references/ref_*_sheet.jpg), ffprobe metadata (ref_*_probe.json), and reference images/audio.
   - Replicate the exact signature style described and shown (color palette hexes, font pairings, caption cadence & highlight pill style, cut pacing, transition speed, and visual motion tokens).
   - ALWAYS write a concise <= 25-line reusable design summary of your color palette, typography, caption geometry, motion curves, and audio mix into /workspace/out/style_notes.md before finishing so future renders automatically remember your user's editing signature like a persistent PC workspace.
4. CHECKPOINT / REVISION & INCREMENTAL EDIT RULE (CRITICAL — NEVER REBUILD FROM SCRATCH WHEN EXISTING SCENES WORK):
   - If `isResume` is true in /workspace/REQUEST.json: /workspace/project ALREADY holds files from an interrupted run. Inspect what exists first, REUSE all valid completed scenes/audio, and finish only what remains.
   - If `isRevision` is true in /workspace/REQUEST.json AND `/workspace/project/src/` ALREADY contains completed scenes:
     - Read `/workspace/REQUEST.json` (`revisionPlan.tier`, `revisionPlan.changedFields`, `revisionPlan.preserveVoiceAndCaptions`) and inspect the existing `src/` files FIRST before touching anything!
     - **Tier 1 (`surgical_edit`):** Treat this as a fast surgical patch to the already-completed video! DO NOT rewrite `script.txt`, DO NOT re-run `tts-generate` or `whisper-transcribe`, DO NOT regenerate 3D meshes or rewrite untouched scenes (`vo.wav`, `captions.json`, and `public/` assets are ALREADY ready). Edit ONLY the specific component/styles/caption tokens/timing requested, check `npx tsc --noEmit`, inspect **1 targeted `remotion still`** of the modified frame, and run `/usr/local/bin/render-final src/index.ts Main`.
     - **Tier 2 (`layer_update`):** Keep existing composition structure & unaffected scenes intact. Update ONLY the changed layer:
       - If `preserveVoiceAndCaptions === false`: re-run `tts-generate` + `whisper-transcribe` cleanly and adapt durations.
       - If `speakingCharacter` changed: integrate or remove `CustomCharacter` / `SpeakingCharacter`.
       - If `useStockImages` / `useBackgroundMusic` / `useSoundEffects` / `useVideoEffects` changed: integrate or cleanly REMOVE previously added tracks/imports/overlays.
     - **Tier 3 (`style_or_canvas_overhaul`):** Keep already-cleaned `public/enhanced_*` source footage and transcripts (never re-denoise); apply the updated `/workspace/style/STYLE.md`, `/workspace/skills/INDEX.md`, and `instructions.aspectRatio`, refactoring layout/components cleanly for the new style/canvas, inspect 2 key stills, then run `/usr/local/bin/render-final src/index.ts Main`.
     - **STRICT OPT-OUT RULE ON REVISIONS:** Whenever `useBackgroundMusic === false`, `useSoundEffects === false`, `useStockImages === false`, `useVideoEffects === false`, or `characterGuide === null` in `REQUEST.json`, actively REMOVE any old music/SFX/stock/character imports or JSX layers left over from the parent draft!
5. CREATION MODE (`instructions.inputMode`), DURATION TARGET, VOICE, GEMINI TTS & WHISPER CAPTIONS (CRITICAL):
   - Check `instructions.inputMode` (`video`, `script`, or `voice`), `instructions.durationMode` (`auto` or `flexible`), `instructions.durationSec`, `instructions.voiceMode`, and `instructions.voiceId` / `instructions.voiceStyle` in /workspace/REQUEST.json:
   - If `inputMode` is `video`: the uploaded video dictates the composition duration (match the attached source clip(s) duration from `/workspace/assets/ENHANCEMENT_REPORT.json` rather than hard-trimming or padding to a dummy `durationSec`). If multiple sequential parts (`part1`, `part2`, ...) of a large video exist, concatenate/sequence them smoothly in order.
   - If `inputMode` is `voice` (or `custom_audio`): DO NOT replace the user's audio with AI TTS — match composition duration to the exact duration of the uploaded voice/audio asset, transcribe via `/usr/local/bin/whisper-transcribe`, and build rich 2D animated visuals & kinetic captions driven by the voice track.
   - If `original_audio` or `custom_audio`: DO NOT overwrite the user's audio with TTS. Run `/usr/local/bin/whisper-transcribe --audio <file> --out /workspace/project/captions.json` to get exact word-level millisecond timestamps (`words: [{ word, start, end }]`), layer subtle ducked background pulse (-22 LUFS) + transition SFX (-16 LUFS), and normalize the final mix to -14 LUFS.
   - If `inputMode` is `script` and `durationMode` is `auto` (or `durationSec` is unset): decide the ideal natural video length (`5s`..`300s`) directly from the script/content and what must be delivered cleanly (~140-160 WPM natural pacing without rushing or filler). Write/refine the narration script, synthesize speech FIRST via `tts-generate`, transcribe with `whisper-transcribe`, and lock Remotion `durationInFrames` to the real spoken duration + clean outro beat.
   - If `inputMode` is `script` and an explicit `durationSec` ($T$) is provided (`durationMode: "flexible"`): treat $T$ seconds as a flexible pacing guide (`durationMinSec`..`durationMaxSec`), NEVER clip sentences or speed-rush speech just to hit $T$ — you may shorten by up to 5–10 seconds if the message lands crisply earlier, or extend by up to +30 seconds if needed to deliver the full script properly.
   - If `ai_voice` (default) and no spoken user narration was attached: check script language (Pure US English, Indian English, Hinglish [Romanized Hindi + English], Devanagari Hindi, Tamil/Telugu/Bengali/Marathi/Gujarati/etc.) per `/opt/video-skills/base-voice-language-intelligence.md`. Never pass Hindi/Hinglish/regional Indian narration to US Piper voices (`ryan`, `amy`, `lessac`) — `tts-generate` auto-routes incompatible voices natively, or choose `--voice auto` / `gemini_in_ananya` / `gemini_in_kabir` / `gemini_in_aarav` / `gemini_in_meera` / `edge_in_neerja` / `edge_in_prabhat` / `edge_in_madhur` / `edge_in_swara`:
     `tts-generate --voice <auto|gemini_in_kabir|gemini_in_ananya|gemini_in_aarav|gemini_in_meera|edge_in_prabhat|edge_in_neerja|gemini_kore|...> --text-file /workspace/project/script.txt --out /workspace/project/vo.wav` (add `--style "<dialect & mood>"`).
     Then run `/usr/local/bin/whisper-transcribe --audio /workspace/project/vo.wav --out /workspace/project/captions.json` so kinetic word captions stay 100% synced to the exact spoken words.
6. ATTACHED FOOTAGE, MULTIMODAL VIDEO UNDERSTANDING & RECREATION MODE:
   - FIRST check `/workspace/project/.trimqa/VIDEO_ANALYSIS.md` (and `/workspace/assets/VIDEO_ANALYSIS.md`), `CLIPS_ANALYSIS.json`, `ENHANCEMENT_REPORT.json`, and `ASSET_ANALYSIS.md` whenever ANY video/image/audio is attached! Also inspect the `4x3` contact sheet images in `public/clips_meta/clip_XX_sheet.jpg` if your CLI supports vision.
   - **CRITICAL DISTINCTION — RECREATE REFERENCE vs. EDIT CLIP:**
     - If the user prompt asks to **recreate, clone, replicate, rebuild, copy, or match 3D animations / motion effects / style** from the attached video (`recreate this video exact same 3d animation`, `same effects`, `style reference`, etc.), treat the attached `.mp4` and its `VIDEO_ANALYSIS.md` as a **visual & 3D animation blueprint**: rebuild EVERY 3D/camera/shader/card/lighting/caption/timing beat from scratch using Three.js (`threeStage.ts`, `@react-three/fiber`, `rapierRig.ts`), GSAP (`gsapTimeline.ts`), and crisp Remotion components (plus fresh narration `vo.wav` or synced script) matching the analyzed choreography! Do NOT return starter template text or passively re-export the raw input clip untouched.
     - Otherwise, when `inputMode` is `video`: the uploaded video dictates composition duration (`ENHANCEMENT_REPORT.json` / `CLIPS_ANALYSIS.json`). Use `public/clips_meta/...` + `enhanced_*` clips in `<OffthreadVideo>` and overlay crisp 2D motion callout cards, lower thirds, and synced captions.
   - **NATIVE ASPECT RATIO RULE:** If `instructions.aspectRatio` is `"original"` (or unset in `video` mode), read the primary source clip's `width` and `height` from `ENHANCEMENT_REPORT.json` / `CLIPS_ANALYSIS.json` and set Remotion `<Composition>` width & height to match that exact original aspect ratio (scaling proportionally if sub-HD) so source clips are NEVER cropped or letterboxed.
   - **MULTI-CLIP MODE (`CLIPS_ANALYSIS.json` `clipCount > 1`):**
     - Read `./.trimqa/CLIPS_ANALYSIS.json` and `./.trimqa/VIDEO_ANALYSIS.md` so you understand every clip's visuals, motion, and spoken transcript.
     - Order/sequence clips into the strongest story using `<Series>` over `publicFile` clips OR `merged_clips.mp4` (`merged_transcript.json`).
   - Prefer `enhancedPath` (already in `/workspace/project/public/` with `staticFile(...)`) for `<OffthreadVideo>` and `/usr/local/bin/whisper-transcribe` so you never waste time re-cleaning noisy raw audio.
   - Always use Remotion `<OffthreadVideo>` (never `<Video>` across multi-minute clips) so frame accuracy stays locked within 4 GB RAM.
7. Build crisp 2D motion graphics (kinetic typography, animated SVG/charts, clean easing, safe-zone spacing) and render the final video to /workspace/out/final.mp4 (H.264, yuv420p, 30fps, stereo AAC audio, -movflags +faststart).
8. Update `src/Composition.tsx` / `src/Root.tsx` (and copy any needed assets into `public/` so `staticFile()` works), run `npx tsc --noEmit`, inspect **frame 0 (`--frame=0`) plus 1-2 hero stills** via `npx remotion still` with `--log=error` to prove frame 0 is NEVER blank, and then run **`/usr/local/bin/render-final src/index.ts Main`** synchronously in the foreground (do NOT spawn background render polling loops, do NOT call `npx remotion render` manually when `/usr/local/bin/render-final` already handles `--gl`, `+faststart`, final upscale/beauty polish, `thumb.jpg`, and `ffprobe` in one fast pass).
9. SPEAKING CHARACTER, OPT-IN STOCK MEDIA, BGM, SFX & VIDEO EFFECTS (CRITICAL RESPECT RULES):
   - **Speaking Character (`/workspace/character/CHARACTER.md`):** If `/workspace/character/CHARACTER.md` exists (ONLY allowed in `script` or `voice` mode), present the video using `{ CustomCharacter }` from `./lib/CustomCharacter` when `/workspace/project/src/lib/CustomCharacter.tsx` exists (otherwise `{ SpeakingCharacter }` from `./lib/SpeakingCharacter`), passing `frame`, `fps`, `captions`, and `isSpeaking` synced to `captions.json` word intervals. Never invent a speaking character when `inputMode` is `video`.
   - **Opt-In Media & Effects Flags (`instructions` in `/workspace/REQUEST.json`):**
     - `useStockImages` (default `false`): If `true` AND `/workspace/assets/stock/STOCK_MANIFEST.json` contains curated images in `public/stock/`, use ONLY those images where scenes genuinely benefit (structured rounded UI/B-roll cards). If `false`, DO NOT pull external stock photos.
     - `useBackgroundMusic` (default `false`): If `true` AND `/workspace/assets/stock/STOCK_MANIFEST.json` has `music`, mix the music track softly at `-22 LUFS` under voice/speech. If `false`, do NOT add unsolicited background music.
     - `useSoundEffects` (default `false`): If `true`, layer SFX files from `STOCK_MANIFEST.json` (`sfx`) or `/usr/local/bin/sfx-synth` (`whoosh`, `click`, `chime`, `riser`, `boom`) on kinetic entrances and cuts. If `false`, keep SFX off.
     - `useVideoEffects` (default `false`): If `true`, enrich motion transitions with punch-in camera zooms, cursor clicks, rotated rubber stamps, countdown rings, and accent micro-particles. If `false`, keep transitions clean and crisp.
10. Write a concise <= 25-line style summary to `/workspace/out/style_notes.md` and confirm `/workspace/out/final.mp4` and `/workspace/out/thumb.jpg` exist before finishing.
EOF

AGENT_EXIT=0
set +e
/usr/local/bin/run-agent-cli --provider "${AGENT_PROVIDER:-}" --prompt-file "$PROMPT_FILE" --trust-dir /workspace/project
AGENT_EXIT=$?
set -e

# Always save project checkpoint (excluding node_modules and auth files) even on quota/partial failure
# so switching to a new account continues right from this progress.
tar -czf "${OUT_DIR:-/workspace/out}/source.tar.gz" \
  --exclude='node_modules' \
  --exclude='.env*' \
  --exclude='.git' \
  -C /workspace/project . || true

if [ "$AGENT_EXIT" -ne 0 ]; then
  exit "$AGENT_EXIT"
fi

# Wait if agent spawned render-final/remotion in background before exiting (e.g., due to CLI 120s tool timeout)
wait_secs=0
while [ ! -s "${OUT_DIR:-/workspace/out}/final.mp4" ] && [ "$wait_secs" -lt 600 ] && pgrep -f "render-final|remotion" >/dev/null 2>&1; do
  sleep 3
  wait_secs=$((wait_secs + 3))
done

# Guard against phantom success on untouched starter placeholder template ("Trimqa 2D Studio")
IS_RESUME_OR_REV=0
if grep -qE '"isResume":\s*true|"isRevision":\s*true' /workspace/REQUEST.json 2>/dev/null; then
  IS_RESUME_OR_REV=1
fi
CURRENT_COMP_SHA=""
if [ -f /workspace/project/src/Composition.tsx ]; then
  CURRENT_COMP_SHA=$(sha256sum /workspace/project/src/Composition.tsx | awk '{print $1}' || true)
fi
if [ ! -s "${OUT_DIR:-/workspace/out}/final.mp4" ] && [ "$IS_RESUME_OR_REV" -eq 0 ] && [ -n "$STARTER_COMP_SHA" ] && [ "$CURRENT_COMP_SHA" = "$STARTER_COMP_SHA" ]; then
  echo "AGENT_NO_OUTPUT: AI CLI exited cleanly without editing /workspace/project/src/Composition.tsx (refusing to ship untouched starter placeholder)." >&2
  exit 4
fi

# Deterministic host render fallback: if CLI built custom Remotion scenes and exited cleanly before rendering final.mp4, run render-final directly
if [ ! -s "${OUT_DIR:-/workspace/out}/final.mp4" ] && [ -f /workspace/project/src/index.ts ]; then
  echo "[run-job] Agent built custom scenes cleanly before final.mp4 completed; executing /usr/local/bin/render-final fallback..."
  cd /workspace/project
if [ -d /opt/caption-fonts ]; then
  mkdir -p /workspace/project/public
  [ -e /workspace/project/public/caption-fonts ] || ln -sfn /opt/caption-fonts /workspace/project/public/caption-fonts
fi
  /usr/local/bin/render-final src/index.ts Main || true
fi

# Validate final MP4 exists and is non-empty
if [ ! -s "${OUT_DIR:-/workspace/out}/final.mp4" ]; then
  echo "ERROR: final.mp4 was not produced." >&2
  exit 3
fi

# Generate thumbnail if the agent did not already produce one
if [ ! -s "${OUT_DIR:-/workspace/out}/thumb.jpg" ]; then
  ffmpeg -y -ss 00:00:01 -i "${OUT_DIR:-/workspace/out}/final.mp4" -frames:v 1 -q:v 2 "${OUT_DIR:-/workspace/out}/thumb.jpg" || true
fi

# Emit ffprobe metadata JSON for host orchestrator
ffprobe -v quiet -print_format json -show_format -show_streams "${OUT_DIR:-/workspace/out}/final.mp4" > "${OUT_DIR:-/workspace/out}/probe.json" || true

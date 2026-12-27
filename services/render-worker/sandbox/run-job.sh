#!/usr/bin/env bash
set -euo pipefail

# Expected environment (passed strictly per-job by host render-worker):
#   AGENT_PROVIDER   = ANTIGRAVITY | CLAUDE_CODE | DEVIN | CODEX_CLI | KILO_CODE | GITHUB_COPILOT | GEMINI_CLI | OPENCODE | MISTRAL_VIBE
#   JOB_ID           = uuid
#   REQUEST_JSON     = /workspace/REQUEST.json
#   OUT_DIR          = /workspace/out
#
# Expected mounts:
#   /workspace       = ephemeral per-job directory (wiped immediately after exit)
#   /home/renderuser = decrypted per-user CLI credential home (ONLY for this userId)

mkdir -p "${OUT_DIR:-/workspace/out}" /tmp/remotion-webpack-cache /tmp/.cache
export XDG_CACHE_HOME="/tmp/.cache"
export npm_config_cache="/tmp/.npm"
printf '{"percent":18,"status":"PLANNING","message":"Loading skills & analyzing workspace assets..."}\n' > "${OUT_DIR:-/workspace/out}/progress.json" || true
# Seed starter Remotion + Three.js template if this is a fresh job (do not overwrite revision source)
if [ ! -f /workspace/project/package.json ] && [ -d /opt/template-remotion ]; then
  cp -rn /opt/template-remotion/package.json /opt/template-remotion/tsconfig.json /opt/template-remotion/remotion.config.ts /opt/template-remotion/src /workspace/project/
elif [ -d /opt/template-remotion/src/lib ]; then
  mkdir -p /workspace/project/src/lib
  cp -f /opt/template-remotion/src/lib/threeStage.ts /workspace/project/src/lib/threeStage.ts
  cp -f /opt/template-remotion/src/lib/rapierRig.ts /workspace/project/src/lib/rapierRig.ts
  if [ -f /opt/template-remotion/src/lib/SpeakingCharacter.tsx ]; then
    cp -f /opt/template-remotion/src/lib/SpeakingCharacter.tsx /workspace/project/src/lib/SpeakingCharacter.tsx
  fi
fi
# Always refresh remotion.config.ts from template so GL & Webpack cache optimizations apply even on resumed jobs
if [ -f /opt/template-remotion/remotion.config.ts ]; then
  cp -f /opt/template-remotion/remotion.config.ts /workspace/project/remotion.config.ts
fi
# Link pre-warmed node_modules so Remotion runs without network install
if [ -d /opt/template-remotion/node_modules ] && [ ! -e /workspace/project/node_modules ]; then
  ln -s /opt/template-remotion/node_modules /workspace/project/node_modules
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

# Automatically inspect user footage/audio, cancel background voice noise (DeepFilterNet3),
# balance exposure/beauty, and upscale sub-HD sources when instructions.enhanceMedia is ON (default).
if [ -f /workspace/assets/MANIFEST.json ]; then
  printf '{"percent":19,"status":"PLANNING","message":"Checking quality, cleaning voice & upscaling assets..."}\n' > "${OUT_DIR:-/workspace/out}/progress.json" || true
  /usr/local/bin/enhance-media --pre --assets-dir /workspace/assets --public-dir /workspace/project/public --request /workspace/REQUEST.json || true
fi

PROMPT_FILE="/workspace/agent_prompt.txt"
cat <<'EOF' > "$PROMPT_FILE"
You are building a studio-grade 2D/3D motion-graphics video inside /workspace/project.
Read /workspace/REQUEST.json for the user's prompt, aspect ratio, duration target (up to 300s / 5 min), voice settings, brand colors, and instructions.
If /workspace/assets/MANIFEST.json exists, inspect the user-attached videos, images, and audio files in /workspace/assets/ and weave them cleanly into the edit/composition.

Requirements:
1. AUTONOMOUS SKILL & TOOL DISCOVERY (CRITICAL FIRST STEP):
   - Read `/workspace/skills/INDEX.md` (base + matched skills for this job), `/opt/video-tools/CAPABILITIES.json`, AND `/opt/video-skills/INDEX.md`.
   - Proactively `cat /opt/video-skills/<slug>.md` for EVERY domain tool or realism technique relevant to the prompt even if the user only wrote plain instructions (e.g., `3d-world-realism-shaders.md`, `rapier-physics-simulation.md`, `r3f-postprocessing-pipeline.md`, `manim-math-and-geometry.md`, `lottie-and-framer-motion.md`, `tonejs-and-procedural-sfx.md`, `moviepy-python-compositor.md`, `blender-headless-cgi.md`).
2. DESIGN DISCIPLINE, REALISTIC 3D SHADERS & FULL TOOLKIT:
   - Always make scenes look studio-crafted, clean, clear, and uncluttered (`>= 35%` open whitespace), restricting palettes to 2-3 cohesive tones unless the user asks for vivid colors.
   - **Default Palette (Crisp White & Warm Orange Studio):** Unless the user prompt or selected custom style explicitly requests a dark/night look or different colors, default to a bright, crisp **White / Off-White (`#FFFFFF` / `#F8FAFC`)** background with clean **Charcoal (`#18181B`)** text, subtle light cards (`#F4F4F5`), and **Warm Orange (`#EA580C` / `#F97316`)** accent highlights. NEVER default to dark cyan or dark neon templates.
   - **CRITICAL HEADLESS SPEED GUARDRAIL (NO CPU STALLS — MANDATORY EVEN WITH CUSTOM STYLES):**
     - NEVER use CSS `filter: blur(...)`, `backdropFilter: blur(...)`, large multi-pass `boxShadow` blur radius `> 12px`, animated CSS `radial-gradient(...)`, or repeating CSS `radial-gradient(...)` dot-grids anywhere in TSX (software Chromium stalls ~3s/frame).
     - Use solid flat colors, crisp `1px–1.5px` translucent borders, lightweight static `<svg>` dot/grid patterns (`<pattern>`), or static pre-rendered PNG/JPG backdrops generated once via Python/Pillow if you want glows/vignettes.
     - Remotion `remotion.config.ts` automatically selects fast `--gl=swiftshader` for 2D (~100ms/frame) and `--gl=swangle` for Three.js WebGL 3D. NEVER override `--gl=swangle` on pure 2D compositions and NEVER run speculative multi-pass render benchmarks!
   - **LIVE PROGRESS TRACKING:** Update `${OUT_DIR:-/workspace/out}/progress.json` cleanly at early stages ONLY: `{"percent":24,"status":"PLANNING","message":"Generating voiceover & Whisper captions..."}` -> `{"percent":34,"status":"GENERATING_SCENES","message":"Building motion scenes..."}` -> `{"percent":44,"status":"GENERATING_SCENES","message":"Checking type safety & 2 preview stills..."}`. **NEVER write `percent >= 46` manually** — `/usr/local/bin/render-final` automatically streams live Remotion frame % (`46%` -> `84%`) to `progress.json` during rendering!
   - **Photoreal 3D & Physics (`threeStage.ts`, `rapierRig.ts`, `@react-three/fiber`, `@react-three/drei`, `@react-three/postprocessing` + `n8ao`):** When creating 3D worlds, environments, terrain, vehicles, water, cabins, forests, or objects, use real procedural FBM textures (`createProceduralTexturePack()`), tangent-space `normalMap` cracks, contrasting chrome-vs-rust `roughnessMap`, displacement-carved cliffs/dunes (`createDisplacementTerrainMesh`), recursive fractal trees with `alphaTest: 0.45` cutout foliage (`createFractalTreeGroup`), `PCFSoftShadowMap` tight shadow frustums + `N8AO` (`halfRes`, `aoSamples=8`) anti-float AO, planar `Reflector` water + flow maps + underwater caustics (`createReflectiveWaterWithCaustics`, `createCausticFloorMaterial`), backlit `Subsurface Scattering` (`createSubsurfaceMaterial`), `Fresnel` rim shaders (`createFresnelRimMaterial`), volumetric `FogExp2` + god-ray light shafts (`createVolumetricShaftCone`), FBM blackbody HDR fire (`createProceduralFireMesh`), `Bloom`, and `ACESFilmicToneMapping`. Use `bakeRapierTrajectory()` (`@dimforge/rapier3d-compat`) for deterministic rigid-body physics, `@remotion/lottie` for vector micro-icons, `/usr/local/bin/manim` for math/geometry proofs, `/usr/local/bin/motion-python` (MoviePy v2) for Python B-roll/masks, `/usr/local/bin/blender` for custom `.glb` meshes or hero Cycles stills (never long CPU sequences), and `/usr/local/bin/sfx-synth` (`whoosh`, `riser`, `boom`, `chime`, `click`, `wind_bed`, `desert_drone`, `fire_crackle`, `water_stream`, `arp`) for broadcast-clean procedural audio!
   - ALWAYS initialize WebGL (`createStudioStage`) AND call `renderAt()` inside `React.useLayoutEffect` so single-frame `remotion still` renders never capture blank canvases. If the user explicitly asks for simple/minimalist/flat visuals, honor their simplicity override.
3. PERSONAL EDITING STYLE & REFERENCE MATCHING:
   - If /workspace/style/STYLE.md exists, read it FIRST alongside any reference MP4 contact sheets (`/workspace/style/references/ref_*_sheet.jpg`), ffprobe metadata (`ref_*_probe.json`), and reference images/audio.
   - Replicate the exact signature style described and shown (color palette hexes, font pairings, caption cadence & highlight pill style, cut pacing, transition speed, and visual motion tokens).
   - ALWAYS write a concise <= 25-line reusable design summary of your color palette, typography, caption geometry, motion curves, and audio mix into /workspace/out/style_notes.md before finishing so future renders automatically remember your user's editing signature like a persistent PC workspace.
4. CHECKPOINT / RESUME RULE:
   - If `isResume` is true in /workspace/REQUEST.json, /workspace/project ALREADY holds files from an earlier interrupted run (scripts, audio/vo.wav, scenes, or renders). Inspect what already exists first, REUSE all valid completed scenes and audio, and only finish what remains so you save tokens and render time.
5. CREATION MODE (`instructions.inputMode`), DURATION TARGET, VOICE, GEMINI TTS & WHISPER CAPTIONS (CRITICAL):
   - Check `instructions.inputMode` (`video`, `script`, or `voice`), `instructions.durationMode` (`auto` or `flexible`), `instructions.durationSec`, `instructions.voiceMode`, and `instructions.voiceId` / `instructions.voiceStyle` in /workspace/REQUEST.json:
   - If `inputMode` is `video`: the uploaded video dictates the composition duration (match the attached source clip(s) duration from `/workspace/assets/ENHANCEMENT_REPORT.json` rather than hard-trimming or padding to a dummy `durationSec`). If multiple sequential parts (`part1`, `part2`, ...) of a large video exist, concatenate/sequence them smoothly in order.
   - If `inputMode` is `voice` (or `custom_audio`): DO NOT replace the user's audio with AI TTS — match composition duration to the exact duration of the uploaded voice/audio asset, transcribe via `/usr/local/bin/whisper-transcribe`, and build rich 2D animated visuals & kinetic captions driven by the voice track.
   - If `original_audio` or `custom_audio`: DO NOT overwrite the user's audio with TTS. Run `/usr/local/bin/whisper-transcribe --audio <file> --out /workspace/project/captions.json` to get exact word-level millisecond timestamps (`words: [{ word, start, end }]`), layer subtle ducked background pulse (-22 LUFS) + transition SFX (-16 LUFS), and normalize the final mix to -14 LUFS.
   - If `inputMode` is `script` and `durationMode` is `auto` (or `durationSec` is unset): decide the ideal natural video length (`5s`..`300s`) directly from the script/content and what must be delivered cleanly (~140-160 WPM natural pacing without rushing or filler). Write/refine the narration script, synthesize speech FIRST via `tts-generate`, transcribe with `whisper-transcribe`, and lock Remotion `durationInFrames` to the real spoken duration + clean outro beat.
   - If `inputMode` is `script` and an explicit `durationSec` ($T$) is provided (`durationMode: "flexible"`): treat $T$ seconds as a flexible pacing guide (`durationMinSec`..`durationMaxSec`), NEVER clip sentences or speed-rush speech just to hit $T$ — you may shorten by up to 5–10 seconds if the message lands crisply earlier, or extend by up to +30 seconds if needed to deliver the full script properly.
   - If `ai_voice` (default) and no spoken user narration was attached: synthesize speech via:
     `tts-generate --voice <gemini_kore|gemini_puck|gemini_charon|gemini_aoede|gemini_fenrir|gemini_sulafat|ryan|amy|lessac|rohan> --text-file /workspace/project/script.txt --out /workspace/project/vo.wav` (add `--style "<mood>"` when Gemini voice is chosen).
     Then run `/usr/local/bin/whisper-transcribe --audio /workspace/project/vo.wav --out /workspace/project/captions.json` so kinetic word captions stay 100% synced to the exact spoken words.
6. ATTACHED FOOTAGE, MULTI-CLIP UNDERSTANDING, ARRANGEMENT & MEMORY SAFETY:
   - Check `/workspace/assets/CLIPS_ANALYSIS.json`, `/workspace/assets/ENHANCEMENT_REPORT.json`, and `/workspace/assets/MANIFEST.json`.
   - **MULTI-CLIP MODE (`CLIPS_ANALYSIS.json` `clipCount > 1`):**
     - Read `/workspace/assets/CLIPS_ANALYSIS.json`, inspect each clip's `contactSheet` (`public/clips_meta/clip_XX_sheet.jpg`) and `transcriptText` so you understand what happens in every clip.
     - **Arrange & Merge Intelligently:** Order/sequence clips into the strongest creator story (Hook -> Context -> Value/Demo -> Proof -> CTA) using `<Series>` over the normalized `publicFile` clips OR using `merged_clips.mp4` (`merged_transcript.json`) when sequential order fits best.
     - Trim dead gaps cleanly, layer crisp 2D motion callout cards, lower thirds, and synced captions across cuts.
   - When `instructions.enhanceMedia` is enabled (default `true`), attached user videos/audio/images have ALREADY been quality-inspected, background voice noise removed via **DeepFilterNet3**, brightness/color beauty balanced, loudness mastered to `-14 LUFS`, and normalized into `public/` (`enhancedPath`).
   - Prefer `enhancedPath` (already in `/workspace/project/public/` with `staticFile(...)`) for `<OffthreadVideo>` and `/usr/local/bin/whisper-transcribe` so you never waste time re-cleaning noisy raw audio.
   - Always use Remotion `<OffthreadVideo>` (never `<Video>` across multi-minute clips) so frame accuracy stays locked within 4 GB RAM.
   - Enhance attached talking-head reels with dynamic framing (punch-in zoom keyframes, floating 2D motion callout cards, animated SVG diagrams/charts, kinetic bilingual captions synced to their actual speech, hook banner, and clean CTA).
7. Build crisp 2D motion graphics (kinetic typography, animated SVG/charts, clean easing, safe-zone spacing) and render the final video to /workspace/out/final.mp4 (H.264, yuv420p, 30fps, stereo AAC audio, -movflags +faststart).
8. Update `src/Composition.tsx` / `src/Root.tsx` (and copy any needed assets into `public/` so `staticFile()` works), run `npx tsc --noEmit`, inspect **at most 2–3 key stills** (e.g., hook + main hero frame via `npx remotion still` with `--log=error`), and then run **`/usr/local/bin/render-final src/index.ts Main`** synchronously in the foreground (do NOT spawn background render polling loops, do NOT call `npx remotion render` manually when `/usr/local/bin/render-final` already handles `--gl`, `+faststart`, final upscale/beauty polish, `thumb.jpg`, and `ffprobe` in one fast pass).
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
export CI=true
export NO_COLOR=1
export TERM=dumb
case "${AGENT_PROVIDER:-}" in
  CLAUDE_CODE)
    if command -v claude >/dev/null 2>&1; then
      claude --dangerously-skip-permissions -p "$(cat "$PROMPT_FILE")" </dev/null
      AGENT_EXIT=$?
    else
      echo "ERROR: claude CLI is not installed in sandbox image." >&2
      AGENT_EXIT=127
    fi
    ;;
  ANTIGRAVITY)
    if command -v agy >/dev/null 2>&1; then
      agy --no-server --dangerously-skip-permissions -p "$(cat "$PROMPT_FILE")" </dev/null
      AGENT_EXIT=$?
    else
      echo "ERROR: agy (Google Antigravity CLI) is not installed in sandbox image." >&2
      AGENT_EXIT=127
    fi
    ;;
  DEVIN)
    if command -v devin >/dev/null 2>&1; then
      devin --permission-mode dangerous --respect-workspace-trust false -p "$(cat "$PROMPT_FILE")" </dev/null
      AGENT_EXIT=$?
    else
      echo "ERROR: devin CLI is not installed in sandbox image." >&2
      AGENT_EXIT=127
    fi
    ;;
  CODEX_CLI)
    if command -v codex >/dev/null 2>&1; then
      codex exec --dangerously-bypass-approvals-and-sandbox --skip-git-repo-check "$(cat "$PROMPT_FILE")" </dev/null
      AGENT_EXIT=$?
    else
      echo "ERROR: codex CLI is not installed in sandbox image." >&2
      AGENT_EXIT=127
    fi
    ;;
  KILO_CODE)
    if command -v kilo >/dev/null 2>&1; then
      kilo run --auto "$(cat "$PROMPT_FILE")" </dev/null
      AGENT_EXIT=$?
    else
      echo "ERROR: kilo CLI is not installed in sandbox image." >&2
      AGENT_EXIT=127
    fi
    ;;
  GITHUB_COPILOT)
    if command -v copilot >/dev/null 2>&1; then
      copilot -p "$(cat "$PROMPT_FILE")" --allow-all-tools </dev/null
      AGENT_EXIT=$?
    else
      echo "ERROR: copilot CLI is not installed in sandbox image." >&2
      AGENT_EXIT=127
    fi
    ;;
  GEMINI_CLI)
    if command -v gemini >/dev/null 2>&1; then
      mkdir -p "${HOME:-/home/renderuser}/.gemini"
      if [ ! -f "${HOME:-/home/renderuser}/.gemini/trustedFolders.json" ]; then
        printf '{"/workspace/project":"TRUST_FOLDER"}\n' > "${HOME:-/home/renderuser}/.gemini/trustedFolders.json"
      fi
      gemini -p "$(cat "$PROMPT_FILE")" --approval-mode=yolo </dev/null
      AGENT_EXIT=$?
    else
      echo "ERROR: gemini CLI is not installed in sandbox image." >&2
      AGENT_EXIT=127
    fi
    ;;
  OPENCODE)
    if command -v opencode >/dev/null 2>&1; then
      opencode run --auto "$(cat "$PROMPT_FILE")" </dev/null
      AGENT_EXIT=$?
    else
      echo "ERROR: opencode CLI is not installed in sandbox image." >&2
      AGENT_EXIT=127
    fi
    ;;
  MISTRAL_VIBE)
    if command -v vibe >/dev/null 2>&1; then
      vibe --prompt "$(cat "$PROMPT_FILE")" --yolo </dev/null
      AGENT_EXIT=$?
    else
      echo "ERROR: vibe CLI is not installed in sandbox image." >&2
      AGENT_EXIT=127
    fi
    ;;
  *)
    echo "ERROR: Unsupported AGENT_PROVIDER=${AGENT_PROVIDER:-unset}" >&2
    AGENT_EXIT=2
    ;;
esac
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

# Deterministic host render fallback: if CLI built the Remotion project and exited cleanly before rendering final.mp4, run render-final directly
if [ ! -s "${OUT_DIR:-/workspace/out}/final.mp4" ] && [ -f /workspace/project/src/index.ts ]; then
  echo "[run-job] Agent exited cleanly before final.mp4 completed; executing /usr/local/bin/render-final fallback..."
  cd /workspace/project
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

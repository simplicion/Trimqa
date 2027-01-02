#!/usr/bin/env bash
set -euo pipefail

# Deterministic Shorts Caption & Template Editor guard (zero LLM calls)
if grep -q '"jobType": "caption_editor"' /workspace/REQUEST.json 2>/dev/null; then
  exec /usr/local/bin/caption-editor-job
fi

mkdir -p "${OUT_DIR:-/workspace/out}" /tmp/remotion-webpack-cache /workspace/.cache /workspace/.npm
export XDG_CACHE_HOME="/workspace/.cache"
export npm_config_cache="/workspace/.npm"
printf '{"percent":18,"status":"PLANNING","message":"Preparing workspace & pre-flight media..."}\n' > "${OUT_DIR:-/workspace/out}/progress.json" || true

# Seed starter Remotion template without overwriting restored revision/capsule files
if [ ! -f /workspace/project/package.json ] && [ -d /opt/template-remotion ]; then
  cp -rn /opt/template-remotion/package.json /opt/template-remotion/tsconfig.json /opt/template-remotion/remotion.config.ts /opt/template-remotion/src /workspace/project/
elif [ -d /opt/template-remotion/src/lib ]; then
  mkdir -p /workspace/project/src/lib
  # Sync compiled 1-line @trimqa/runtime shims cleanly (zero 25k-line bloat inside CWD!)
  for helper in SpeakingCharacter.tsx gsapTimeline.ts motionPrimitives.tsx shortcraftPrimitives.tsx CaptionOverlay.tsx HyperFrameCards.tsx proTemplatesCatalog.ts captionTemplates.ts threeStage.ts threeCinematicFx.ts realStage.ts rapierRig.ts; do
    if [ -f "/opt/template-remotion/src/lib/${helper}" ]; then
      cp -f "/opt/template-remotion/src/lib/${helper}" "/workspace/project/src/lib/${helper}"
    fi
  done
fi

if [ -f /opt/template-remotion/remotion.config.ts ]; then
  cp -f /opt/template-remotion/remotion.config.ts /workspace/project/remotion.config.ts
fi

# Symlink pre-warmed node_modules + @trimqa/runtime + writable host Webpack cache
if [ -d /opt/template-remotion/node_modules ]; then
  if [ -L /workspace/project/node_modules ]; then rm -f /workspace/project/node_modules; fi
  mkdir -p /workspace/project/node_modules/.cache
  ln -sfn /tmp/remotion-webpack-cache /workspace/project/node_modules/.cache/webpack
  for pkg in /opt/template-remotion/node_modules/* /opt/template-remotion/node_modules/.[!.]*; do
    [ -e "$pkg" ] || continue
    base=$(basename "$pkg")
    [ "$base" = ".cache" ] && continue
    [ -e "/workspace/project/node_modules/$base" ] || ln -sfn "$pkg" "/workspace/project/node_modules/$base"
  done
fi

# Extract 6-frame contact sheets + ffprobe JSON for template reference videos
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

# Phase 1 Pre-Flight: Enhance/denoise attached clips/audio + generate contact sheets & transcript BEFORE waking AI CLI
if [ -f /workspace/assets/MANIFEST.json ] && ! grep -q '"reuseCachedMedia": true' /workspace/REQUEST.json 2>/dev/null; then
  printf '{"percent":19,"status":"PLANNING","message":"Running pre-flight audio denoise & clip analysis..."}\n' > "${OUT_DIR:-/workspace/out}/progress.json" || true
  /usr/local/bin/enhance-media --pre --assets-dir /workspace/assets --public-dir /workspace/project/public --request /workspace/REQUEST.json || true
fi

# Pre-Flight Audio Whisper Transcription when Audio/Video mode uploaded speech without existing captions.json
if [ ! -s /workspace/project/captions.json ] && [ -f /workspace/assets/merged_transcript.json ]; then
  cp -f /workspace/assets/merged_transcript.json /workspace/project/captions.json || true
fi
if [ ! -s /workspace/project/captions.json ] && [ -d /workspace/project/public ]; then
  PREFLIGHT_AUDIO=$(find /workspace/project/public -maxdepth 1 -type f \( -name 'enhanced_*' -o -name '*.mp3' -o -name '*.m4a' -o -name '*.wav' -o -name '*.mp4' \) | head -n 1 || true)
  if [ -n "${PREFLIGHT_AUDIO:-}" ]; then
    /usr/local/bin/whisper-transcribe --audio "$PREFLIGHT_AUDIO" --out /workspace/project/captions.json >/dev/null 2>&1 || true
  fi
fi

# Mirror key context manifests into CWD (/workspace/project/.trimqa)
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

# Fast-Path deterministic render for simple 'Normal' tier Video/Audio Reels (zero CLI/Chromium needed!)
if grep -q '"executionRoute": "fast_ffmpeg_ass"' /workspace/REQUEST.json 2>/dev/null; then
  printf '{"percent":38,"status":"RENDERING","message":"Fast-rendering Reel with captions & audio mastering..."}\n' > "${OUT_DIR:-/workspace/out}/progress.json" || true
  if /usr/local/bin/normal-fast-render; then
    exit 0
  fi
  echo "[run-job] Normal fast-path delegated to lean CLI editor..." >&2
fi

STARTER_COMP_SHA=""
if [ -f /opt/template-remotion/src/Composition.tsx ] && [ -f /workspace/project/src/Composition.tsx ]; then
  STARTER_COMP_SHA=$(sha256sum /opt/template-remotion/src/Composition.tsx | awk '{print $1}' || true)
fi

# Phase 2: Build Tiered & Capsule-Aware Slim Prompt (~1.2–3.2 KB instead of 21 KB monolith!)
PROMPT_FILE="/workspace/agent_prompt.txt"
node - <<'NODE' > "$PROMPT_FILE"
const fs = require('node:fs');
const req = JSON.parse(fs.readFileSync('/workspace/REQUEST.json', 'utf8'));
const ins = req.instructions || {};
const toolPlan = ins.toolPlan || {};
const rev = ins.revisionPlan || null;
const cap = ins.capsuleMeta || null;
const renderMode = String(ins.renderMode || toolPlan.renderMode || '2d');
const inputMode = String(ins.inputMode || 'script');
const hasCapsule = Boolean(cap && cap.hasCapsule && fs.existsSync('/workspace/project/TEMPLATE_MEMORY.md'));
const skillSlugs = Array.isArray(toolPlan.skillSlugs) ? toolPlan.skillSlugs.slice(0, 6) : [];
const allowedTools = Array.isArray(toolPlan.selectedTools) ? toolPlan.selectedTools : ['remotion', 'ffmpeg'];

const lines = [];
if (hasCapsule && !req.isRevision && !req.isResume) {
  lines.push(
    `You are inside an established private Template workspace in /workspace/project (used ${cap.renderCount}x).`,
    `Proven reusable scene components already live in src/ and layout preferences in /workspace/project/TEMPLATE_MEMORY.md.`,
    `Keep the template visual grammar & reusable components intact — update ONLY scenes/timeline/script/assets for this new topic in /workspace/REQUEST.json.`
  );
} else {
  lines.push(
    `Build a studio-grade ${renderMode.toUpperCase()} video inside /workspace/project matching /workspace/REQUEST.json.`
  );
}

lines.push(
  '',
  'CRITICAL INPUTS:',
  `- Mode: inputMode="${inputMode}", renderMode="${renderMode}", aspectRatio="${ins.aspectRatio || (inputMode === 'video' ? 'original' : '9:16')}"`,
  `- Config & Director Plan: /workspace/REQUEST.json (check instructions.toolPlan, assetsManifest, styleGuide, projectContext)`,
  req.styleGuide ? `- Active Template Rules & Color Prompt: ${req.styleGuide} (and references in /workspace/style/references/)` : '',
  req.characterGuide ? `- Speaking Character: ${req.characterGuide} (use { CustomCharacter } or { SpeakingCharacter } synced to captions.json)` : '',
  ins.useBrandIdentity !== false
    ? `- Brand Identity: ENABLED — apply Niche, Tone, Audience, Content Language & Restrictions from /workspace/PROJECT_CONTEXT.md; take COLORS strictly from Template/prompt.`
    : `- Brand Identity: DISABLED — follow ONLY Template guidelines/colors and prompt.`,
  fs.existsSync('/workspace/project/captions.json') ? `- Pre-Flight Captions READY: /workspace/project/captions.json (use its exact word timestamps!)` : '',
  '',
  'ACTIVE TOOLKIT & ON-DEMAND SKILLS (read only matching skills you need):',
  `- Allowed Tools: ${allowedTools.join(', ')}`,
  `- Tool Index: /opt/video-tools/CAPABILITIES.json`,
  ...skillSlugs.map((s) => `  - Read /opt/video-skills/${s}.md if unfamiliar`),
  fs.existsSync('/workspace/skills/INDEX.md') ? `- Custom/Active Skill Index: /workspace/skills/INDEX.md` : '',
  '',
  'NON-NEGOTIABLE GUARDRAILS:',
  '1. Zero-Blank Frame 0 (t=0.00s): frame === 0 MUST be fully visible (opacity >= 0.90) with hero visual & headline. Never start on blank screen or <Sequence from={15}> fades.',
  '2. Audio Rules: In "video" mode preserve original speech & match source aspect if aspectRatio="original". In "voice" mode preserve uploaded audio (NO TTS override) & match audio duration. In "script" mode run `/usr/local/bin/tts-generate --voice <auto|...> --text-file /workspace/project/script.txt --out /workspace/project/vo.wav` then `/usr/local/bin/whisper-transcribe --audio /workspace/project/vo.wav --out /workspace/project/captions.json` BEFORE locking Composition duration.',
  '3. Headless Speed: Zero CSS filter/backdropFilter blur, boxShadow >12px blur, or radial dot grids (stalls software Chromium). Use solid fills, crisp hairline borders, static SVG patterns.',
  '4. Opt-Ins: Respect useStockImages/useBackgroundMusic/useSoundEffects/useVideoEffects strictly from REQUEST.json.',
  renderMode === '3d'
    ? '5. 3D Engine: Init createStudioStage/Three.js inside React.useLayoutEffect, use recommendRenderQuality(), --gl=swangle, or Blender/rbx-render per skill docs.'
    : '5. Keep visual layout clean (>=35% whitespace, mobile safe zones: avoid top 140px / bottom 280px on 9:16).',
  rev
    ? `6. Revision Tier="${rev.tier}": Keep existing working assets/scenes intact; patch ONLY requested changes cleanly.`
    : '',
  '',
  'FINALIZE STEPS:',
  '- Update src/Composition.tsx / src/Root.tsx cleanly (reusable components under src/scenes/).',
  '- Run `npx tsc --noEmit` and verify frame 0 via `npx remotion still src/index.ts Main --frame=0 /workspace/out/still_0.png --log=error`.',
  '- Write a concise <=25 line reusable design note into /workspace/project/TEMPLATE_MEMORY.md (and /workspace/out/style_notes.md).',
  '- Run `/usr/local/bin/render-final src/index.ts Main` synchronously so /workspace/out/final.mp4 & thumb.jpg are produced.'
);

process.stdout.write(lines.filter((l) => l !== '').join('\n') + '\n');
NODE

AGENT_EXIT=0
set +e
/usr/local/bin/run-agent-cli --provider "${AGENT_PROVIDER:-}" --prompt-file "$PROMPT_FILE" --trust-dir /workspace/project
AGENT_EXIT=$?
set -e

# Save full job checkpoint excluding node_modules/.env/.git
tar -czf "${OUT_DIR:-/workspace/out}/source.tar.gz" \
  --exclude='node_modules' \
  --exclude='.env*' \
  --exclude='.git' \
  -C /workspace/project . || true

if [ "$AGENT_EXIT" -ne 0 ]; then
  exit "$AGENT_EXIT"
fi

wait_secs=0
while [ ! -s "${OUT_DIR:-/workspace/out}/final.mp4" ] && [ "$wait_secs" -lt 600 ] && pgrep -f "render-final|remotion" >/dev/null 2>&1; do
  sleep 3
  wait_secs=$((wait_secs + 3))
done

IS_RESUME_OR_REV=0
if grep -qE '"isResume":\s*true|"isRevision":\s*true' /workspace/REQUEST.json 2>/dev/null; then
  IS_RESUME_OR_REV=1
fi
CURRENT_COMP_SHA=""
if [ -f /workspace/project/src/Composition.tsx ]; then
  CURRENT_COMP_SHA=$(sha256sum /workspace/project/src/Composition.tsx | awk '{print $1}' || true)
fi
if [ ! -s "${OUT_DIR:-/workspace/out}/final.mp4" ] && [ "$IS_RESUME_OR_REV" -eq 0 ] && [ -n "$STARTER_COMP_SHA" ] && [ "$CURRENT_COMP_SHA" = "$STARTER_COMP_SHA" ]; then
  echo "AGENT_NO_OUTPUT: AI CLI exited without editing /workspace/project/src/Composition.tsx." >&2
  exit 4
fi

if [ ! -s "${OUT_DIR:-/workspace/out}/final.mp4" ] && [ -f /workspace/project/src/index.ts ]; then
  echo "[run-job] Executing /usr/local/bin/render-final fallback..."
  cd /workspace/project
  /usr/local/bin/render-final src/index.ts Main || true
fi

if [ ! -s "${OUT_DIR:-/workspace/out}/final.mp4" ]; then
  echo "ERROR: final.mp4 was not produced." >&2
  exit 3
fi

if [ ! -s "${OUT_DIR:-/workspace/out}/thumb.jpg" ]; then
  ffmpeg -y -ss 00:00:01 -i "${OUT_DIR:-/workspace/out}/final.mp4" -frames:v 1 -q:v 2 "${OUT_DIR:-/workspace/out}/thumb.jpg" || true
fi

ffprobe -v quiet -print_format json -show_format -show_streams "${OUT_DIR:-/workspace/out}/final.mp4" > "${OUT_DIR:-/workspace/out}/probe.json" || true

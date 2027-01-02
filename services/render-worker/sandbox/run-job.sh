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

# Resolve active capability tier ('normal' | '2d' | '3d') & Official Layer-1 slug
RENDER_MODE=$(node -e 'const fs=require("fs"); try{const r=JSON.parse(fs.readFileSync("/workspace/REQUEST.json","utf8")); const m=String(r?.instructions?.renderMode||r?.instructions?.toolPlan?.renderMode||"2d").toLowerCase(); console.log(["normal","2d","3d"].includes(m)?m:"2d");}catch{console.log("2d");}' 2>/dev/null || echo "2d")
TEMPLATE_SLUG=$(node -e 'const fs=require("fs"); try{const r=JSON.parse(fs.readFileSync("/workspace/REQUEST.json","utf8")); console.log(String(r?.instructions?.editingStyle?.officialSlug||r?.instructions?.styleId||""));}catch{console.log("");}' 2>/dev/null || echo "")

# Seed starter Remotion template without overwriting restored revision/capsule files
# NOTE: Capsule tarballs may contain package.json + src/scenes + theme.tokens.ts, so never gate seeding on ! -f package.json!
if [ -d /opt/template-remotion ]; then
  cp -rn /opt/template-remotion/package.json /opt/template-remotion/tsconfig.json /opt/template-remotion/remotion.config.ts /workspace/project/
  mkdir -p /workspace/project/src
  cp -rn /opt/template-remotion/src/* /workspace/project/src/
fi

# Sync compiled 1-line @trimqa/runtime shims cleanly (zero 25k-line bloat & zero 3D leakage on normal/2d!)
if [ -d /opt/template-remotion/src/lib ]; then
  mkdir -p /workspace/project/src/lib
  for helper in SpeakingCharacter.tsx gsapTimeline.ts motionPrimitives.tsx shortcraftPrimitives.tsx CaptionOverlay.tsx HyperFrameCards.tsx proTemplatesCatalog.ts captionTemplates.ts; do
    if [ -f "/opt/template-remotion/src/lib/${helper}" ]; then
      cp -f "/opt/template-remotion/src/lib/${helper}" "/workspace/project/src/lib/${helper}"
    fi
  done
  if [ "$RENDER_MODE" = "3d" ]; then
    for helper3d in threeStage.ts threeCinematicFx.ts realStage.ts rapierRig.ts; do
      if [ -f "/opt/template-remotion/src/lib/${helper3d}" ]; then
        cp -f "/opt/template-remotion/src/lib/${helper3d}" "/workspace/project/src/lib/${helper3d}"
      fi
    done
  else
    rm -f /workspace/project/src/lib/threeStage.ts /workspace/project/src/lib/threeCinematicFx.ts /workspace/project/src/lib/realStage.ts /workspace/project/src/lib/rapierRig.ts
  fi
fi
rm -f /workspace/project/src/CaptionEditorComp.tsx /workspace/project/src/CaptionEditorRoot.tsx /workspace/project/src/caption-editor-index.ts

# Seed Layer 1 Official Base Template (/opt/templates/<slug>/) without overwriting unpacked Layer 2 capsule tokens
if [ -n "${TEMPLATE_SLUG:-}" ] && [ -d "/opt/templates/${TEMPLATE_SLUG}" ]; then
  mkdir -p /workspace/style /workspace/project/src
  if [ -f "/opt/templates/${TEMPLATE_SLUG}/TEMPLATE.md" ]; then
    cp -f "/opt/templates/${TEMPLATE_SLUG}/TEMPLATE.md" /workspace/style/TEMPLATE.md
  fi
  if [ ! -f /workspace/project/src/theme.tokens.ts ] && [ -f "/opt/templates/${TEMPLATE_SLUG}/src/theme.tokens.ts" ]; then
    cp -f "/opt/templates/${TEMPLATE_SLUG}/src/theme.tokens.ts" /workspace/project/src/theme.tokens.ts
  fi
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

# Phase 1 Script Mode Pre-Flight: When explicit/concise narration exists, synthesize vo.wav + captions.json upfront
if [ ! -s /workspace/project/vo.wav ] && [ ! -s /workspace/project/captions.json ] && [ -x /usr/local/bin/director-plan ]; then
  /usr/local/bin/director-plan --prep-script || true
  if [ -s /workspace/project/script.txt ] && [ ! -s /workspace/project/vo.wav ]; then
    VOICE_ARG=$(node -e 'const fs=require("fs"); try{const r=JSON.parse(fs.readFileSync("/workspace/REQUEST.json","utf8")); console.log(String(r?.instructions?.voiceId||"auto"));}catch{console.log("auto");}' 2>/dev/null || echo "auto")
    VOICE_STYLE_ARG=$(node -e 'const fs=require("fs"); try{const r=JSON.parse(fs.readFileSync("/workspace/REQUEST.json","utf8")); console.log(String(r?.instructions?.voiceStyle||""));}catch{console.log("");}' 2>/dev/null || echo "")
    if [ -n "${VOICE_STYLE_ARG:-}" ]; then
      /usr/local/bin/tts-generate --voice "${VOICE_ARG:-auto}" --style "${VOICE_STYLE_ARG}" --text-file /workspace/project/script.txt --out /workspace/project/vo.wav >/dev/null 2>&1 || true
    else
      /usr/local/bin/tts-generate --voice "${VOICE_ARG:-auto}" --text-file /workspace/project/script.txt --out /workspace/project/vo.wav >/dev/null 2>&1 || true
    fi
    if [ -s /workspace/project/vo.wav ]; then
      /usr/local/bin/whisper-transcribe --audio /workspace/project/vo.wav --out /workspace/project/captions.json >/dev/null 2>&1 || true
    fi
  fi
fi

# Pre-Flight Audio Whisper Transcription when Audio/Video mode uploaded speech without existing captions.json
if [ ! -s /workspace/project/captions.json ] && [ -f /workspace/assets/merged_transcript.json ]; then
  cp -f /workspace/assets/merged_transcript.json /workspace/project/captions.json || true
fi
if [ ! -s /workspace/project/captions.json ] && [ -d /workspace/project/public ]; then
  PREFLIGHT_AUDIO=$(find /workspace/project/public -maxdepth 1 -type f \( -name '*.wav' -o -name '*.mp3' -o -name '*.m4a' -o -name '*.aac' -o -name '*.ogg' -o -name '*.mp4' -o -name '*.mov' -o -name '*.webm' \) | head -n 1 || true)
  if [ -n "${PREFLIGHT_AUDIO:-}" ]; then
    /usr/local/bin/whisper-transcribe --audio "$PREFLIGHT_AUDIO" --out /workspace/project/captions.json >/dev/null 2>&1 || true
  fi
fi

# Phase 1.5 Surgical Director Plan (computes executionRoute, tier-filtered capabilities, exact 2-4 skills, and Whisper-aligned beatSheet!)
if [ -x /usr/local/bin/director-plan ]; then
  /usr/local/bin/director-plan --plan || true
fi

# Mirror key context manifests into CWD (/workspace/project/.trimqa)
mkdir -p /workspace/project/.trimqa
for ctx_src in /workspace/REQUEST.json /workspace/director_plan.json /workspace/director_capabilities.json /workspace/PROJECT_CONTEXT.md /workspace/style/STYLE.md /workspace/style/TEMPLATE.md /workspace/assets/MANIFEST.json /workspace/assets/ENHANCEMENT_REPORT.json /workspace/assets/CLIPS_ANALYSIS.json /workspace/assets/merged_transcript.json /workspace/assets/VIDEO_ANALYSIS.md /workspace/assets/ASSET_ANALYSIS.md /workspace/assets/stock/STOCK_MANIFEST.json; do
  if [ -f "$ctx_src" ]; then
    cp -f "$ctx_src" "/workspace/project/.trimqa/$(basename "$ctx_src")" || true
  fi
done
if [ -d /workspace/style/references ]; then
  mkdir -p /workspace/project/.trimqa/style_references
  cp -rf /workspace/style/references/* /workspace/project/.trimqa/style_references/ 2>/dev/null || true
fi
chmod -R a+r /workspace/project/.trimqa 2>/dev/null || true

# Fast-Path deterministic render when Director selects 'fast_ffmpeg_ass' (zero CLI/Chromium!)
EXEC_ROUTE=$(node -e 'const fs=require("fs"); try{if(fs.existsSync("/workspace/director_plan.json")){console.log(JSON.parse(fs.readFileSync("/workspace/director_plan.json","utf8")).executionRoute||"");}else{const r=JSON.parse(fs.readFileSync("/workspace/REQUEST.json","utf8")); console.log(r?.instructions?.toolPlan?.executionRoute||"");}}catch{console.log("");}' 2>/dev/null || echo "")
if [ "$EXEC_ROUTE" = "fast_ffmpeg_ass" ]; then
  printf '{"percent":38,"status":"RENDERING","message":"Fast-rendering Reel with captions & audio mastering..."}\n' > "${OUT_DIR:-/workspace/out}/progress.json" || true
  if /usr/local/bin/normal-fast-render; then
    exit 0
  fi
  echo "[run-job] Normal fast-path delegated to lean CLI editor..." >&2
  if [ -x /usr/local/bin/director-plan ]; then
    /usr/local/bin/director-plan --plan --force-cli || true
    if [ -f /workspace/director_plan.json ]; then
      cp -f /workspace/director_plan.json /workspace/project/.trimqa/director_plan.json || true
    fi
    if [ -f /workspace/director_capabilities.json ]; then
      cp -f /workspace/director_capabilities.json /workspace/project/.trimqa/director_capabilities.json || true
    fi
  fi
fi

STARTER_COMP_SHA=""
if [ -f /opt/template-remotion/src/Composition.tsx ] && [ -f /workspace/project/src/Composition.tsx ]; then
  STARTER_COMP_SHA=$(sha256sum /opt/template-remotion/src/Composition.tsx | awk '{print $1}' || true)
fi

# Phase 2: Build Surgical Tiered & Capsule-Aware Slim Prompt (~1.2–3.2 KB!)
PROMPT_FILE="/workspace/agent_prompt.txt"
/usr/local/bin/director-plan --prompt > "$PROMPT_FILE"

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

#!/usr/bin/env bash
set -euo pipefail

# Expected environment (passed strictly per-job by host render-worker):
#   AGENT_PROVIDER   = CLAUDE_CODE | ANTIGRAVITY
#   JOB_ID           = uuid
#   REQUEST_JSON     = /workspace/REQUEST.json
#   OUT_DIR          = /workspace/out
#
# Expected mounts:
#   /workspace       = ephemeral per-job directory (wiped immediately after exit)
#   /home/renderuser = decrypted per-user CLI credential home (ONLY for this userId)

mkdir -p "${OUT_DIR:-/workspace/out}"
# Seed starter Remotion template if this is a fresh job (do not overwrite revision source)
if [ ! -f /workspace/project/package.json ] && [ -d /opt/template-remotion ]; then
  cp -rn /opt/template-remotion/package.json /opt/template-remotion/tsconfig.json /opt/template-remotion/remotion.config.ts /opt/template-remotion/src /workspace/project/
fi
# Link pre-warmed node_modules so Remotion runs without network install
if [ -d /opt/template-remotion/node_modules ] && [ ! -e /workspace/project/node_modules ]; then
  ln -s /opt/template-remotion/node_modules /workspace/project/node_modules
fi
cd /workspace/project

PROMPT_FILE="/workspace/agent_prompt.txt"
cat <<'EOF' > "$PROMPT_FILE"
You are building a high-craft 2D motion-graphics video inside /workspace/project.
Read /workspace/REQUEST.json for the user's prompt, aspect ratio, duration target, brand colors, and instructions.

Requirements:
1. FIRST read /workspace/skills/INDEX.md and every skill file listed there (base building blocks + user-selected skills), and apply them throughout your video.
2. Build crisp 2D motion graphics (kinetic typography, animated SVG/charts, clean easing, safe-zone spacing).
2. Render the final video to /workspace/out/final.mp4 (H.264, yuv420p, 30fps, AAC audio if present, -movflags +faststart).
3. If the project is a Remotion template (remotion.config.ts is already preconfigured for /usr/bin/chromium, jpeg frames, and no webpack cache), update src/Composition.tsx / src/Root.tsx and run `npx remotion render src/index.ts Main /workspace/out/final.mp4 --codec=h264 --pixel-format=yuv420p` (or render via Chromium + ffmpeg).
   Otherwise, render HTML/CSS/SVG frames using Chromium and encode with ffmpeg.
4. Verify /workspace/out/final.mp4 with ffprobe so duration and streams are valid.
5. Extract a clean poster thumbnail to /workspace/out/thumb.jpg using ffmpeg.
6. If any build/render step fails, read the error, fix the code, and retry (up to 2 attempts).
EOF

case "${AGENT_PROVIDER:-}" in
  CLAUDE_CODE)
    if command -v claude >/dev/null 2>&1; then
      claude --dangerously-skip-permissions -p "$(cat "$PROMPT_FILE")"
    else
      echo "ERROR: claude CLI is not installed in sandbox image." >&2
      exit 127
    fi
    ;;
  ANTIGRAVITY)
    if command -v agy >/dev/null 2>&1; then
      agy --no-server --dangerously-skip-permissions -p "$(cat "$PROMPT_FILE")"
    else
      echo "ERROR: agy (Google Antigravity CLI) is not installed in sandbox image." >&2
      exit 127
    fi
    ;;
  *)
    echo "ERROR: Unsupported AGENT_PROVIDER=${AGENT_PROVIDER:-unset}" >&2
    exit 2
    ;;
esac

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

# Pack generated source (excluding node_modules and auth files) for fast future revisions
tar -czf "${OUT_DIR:-/workspace/out}/source.tar.gz" \
  --exclude='node_modules' \
  --exclude='.env*' \
  --exclude='.git' \
  -C /workspace/project . || true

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
Read /workspace/REQUEST.json for the user's prompt, aspect ratio, duration target (up to 300s / 5 min), voice settings, brand colors, and instructions.
If /workspace/assets/MANIFEST.json exists, inspect the user-attached videos, images, and audio files in /workspace/assets/ and weave them cleanly into the edit/composition.

Requirements:
1. FIRST read /workspace/skills/INDEX.md and every skill file listed there (base building blocks + user-selected skills), and apply them throughout your video.
2. VOICE & AUDIO (CRITICAL):
   - Check `instructions.voiceMode` in /workspace/REQUEST.json (`ai_voice`, `custom_audio`, or `silent`).
   - If `ai_voice` (default) and no user narration audio was attached, write a crisp spoken narration script matching the target duration and synthesize real speech using the preinstalled neural TTS tool:
     `tts-generate --voice <ryan|amy|lessac|rohan> --text-file /workspace/project/script.txt --out /workspace/project/vo.wav`
     (or per-scene WAV clips concatenated/aligned cleanly to exact beat timestamps, plus subtle ducked BGM and whoosh/pop/ding SFX normalized to -14 LUFS via ffmpeg).
   - If the user attached voiceover/audio or video clips in /workspace/assets/, mix/trim/sync them cleanly with ffmpeg.
3. Build crisp 2D motion graphics (kinetic typography, animated SVG/charts, clean easing, safe-zone spacing) synced to the voiceover timestamps and target duration.
4. Render the final video to /workspace/out/final.mp4 (H.264, yuv420p, 30fps, stereo AAC audio, -movflags +faststart).
5. If the project is a Remotion template (remotion.config.ts is already preconfigured for /usr/bin/chromium, jpeg frames, and no webpack cache), update src/Composition.tsx / src/Root.tsx (and copy any needed assets into public/ so staticFile() works) and run `npx remotion render src/index.ts Main /workspace/out/final.mp4 --codec=h264 --pixel-format=yuv420p --concurrency=3` (for long 3-5 min renders, you may also render scene chunks and concat/mux with ffmpeg for speed).
6. Run `npx remotion render` synchronously (do NOT spawn background render polling loops so you preserve user quota) and verify /workspace/out/final.mp4 with ffprobe so both video and audio streams and expected duration are valid.
7. Extract a clean poster thumbnail to /workspace/out/thumb.jpg using ffmpeg.
8. Keep preview QA compact (check 2-3 key frames or 1 contact sheet before final render, max 1 polish pass).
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

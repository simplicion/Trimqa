#!/usr/bin/env bash
set -euo pipefail

# Autonomous Blocky 3D Story Renderer (wraps /opt/rbx-studio cleanly on Linux CPU workers)
# Usage:
#   rbx-render --project-dir /workspace/rbx-project --project-name episode1 [--storyboard] [--out /workspace/out/final.mp4]

PROJECT_DIR="/workspace/rbx-project"
PROJECT_NAME="story"
DO_STORYBOARD=0
OUT_MP4="${OUT_DIR:-/workspace/out}/final.mp4"

while [ "$#" -gt 0 ]; do
  case "$1" in
    --project-dir) PROJECT_DIR="$2"; shift 2 ;;
    --project-name) PROJECT_NAME="$2"; shift 2 ;;
    --storyboard) DO_STORYBOARD=1; shift ;;
    --out) OUT_MP4="$2"; shift 2 ;;
    *) shift ;;
  esac
done

mkdir -p "$PROJECT_DIR" "${OUT_DIR:-/workspace/out}" /tmp/remotion-rbx-cache

if [ ! -f "$PROJECT_DIR/package.json" ]; then
  cp -rn /opt/rbx-studio/package.json /opt/rbx-studio/tsconfig.json /opt/rbx-studio/remotion.config.ts /opt/rbx-studio/src /opt/rbx-studio/scripts /opt/rbx-studio/public /opt/rbx-studio/data /opt/rbx-studio/params /opt/rbx-studio/lab "$PROJECT_DIR/"
fi

if [ -d /opt/rbx-studio/node_modules ] && [ ! -e "$PROJECT_DIR/node_modules" ]; then
  ln -s /opt/rbx-studio/node_modules "$PROJECT_DIR/node_modules"
fi
if [ -d /opt/sfx-library ] && [ ! -e "$PROJECT_DIR/sfx" ]; then
  ln -s /opt/sfx-library "$PROJECT_DIR/sfx"
fi

cd "$PROJECT_DIR"
SUB_PROJ="projects/${PROJECT_NAME}"
if [ ! -d "$SUB_PROJ" ]; then
  echo "ERROR: Expected $PROJECT_DIR/$SUB_PROJ (with story.json, words.json, cast.json)" >&2
  exit 1
fi

if [ -f "${SUB_PROJ}/cast.json" ]; then
  npx tsx scripts/validate.ts "${SUB_PROJ}/cast.json"
fi

export SFX_DIR="/opt/sfx-library"
npx tsx scripts/build-video.ts "$SUB_PROJ"

if [ "$DO_STORYBOARD" -eq 1 ]; then
  npx tsx scripts/storyboard.ts "$SUB_PROJ"
  BOARD_DIR="out/${PROJECT_NAME}_board"
  mkdir -p "$BOARD_DIR"
  npx remotion render src/index.ts Final "$BOARD_DIR" --props="${SUB_PROJ}/storyboard.json" --sequence --image-format=jpeg --gl=swangle --concurrency=1 --timeout=120000 --browser-executable=/usr/bin/chromium
  /usr/local/bin/board-sheet "$SUB_PROJ" "$BOARD_DIR" "${OUT_DIR:-/workspace/out}/storyboard.jpg"
  exit 0
fi

RAW_MP4="${OUT_DIR:-/workspace/out}/rbx_raw.mp4"
npx remotion render src/index.ts Final "$RAW_MP4" --props="${SUB_PROJ}/final.json" --codec=h264 --pixel-format=yuv420p --gl=swangle --concurrency=1 --timeout=120000 --browser-executable=/usr/bin/chromium

if [ -x /usr/local/bin/enhance-media ]; then
  /usr/local/bin/enhance-media --post --input "$RAW_MP4" --output "$OUT_MP4" --request /workspace/REQUEST.json || cp -f "$RAW_MP4" "$OUT_MP4"
else
  ffmpeg -y -i "$RAW_MP4" -c copy -movflags +faststart "$OUT_MP4"
fi
rm -f "$RAW_MP4"

THUMB_JPG="${OUT_DIR:-/workspace/out}/thumb.jpg"
if [ ! -s "$THUMB_JPG" ]; then
  ffmpeg -y -ss 0.05 -i "$OUT_MP4" -vf "thumbnail=24" -frames:v 1 -q:v 2 "$THUMB_JPG" || true
fi
ffprobe -v quiet -print_format json -show_format -show_streams "$OUT_MP4" > "${OUT_DIR:-/workspace/out}/probe.json" || true
echo "[rbx-render] Completed -> $OUT_MP4"

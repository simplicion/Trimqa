#!/usr/bin/env bash
set -euo pipefail

mkdir -p "${OUT_DIR:-/workspace/out}" /tmp/remotion-webpack-cache /workspace/.cache /workspace/.npm
export XDG_CACHE_HOME="/workspace/.cache"
export npm_config_cache="/workspace/.npm"

if [ ! -f /workspace/project/package.json ] && [ -d /opt/template-remotion ]; then
  cp -rn /opt/template-remotion/package.json /opt/template-remotion/tsconfig.json /opt/template-remotion/remotion.config.ts /opt/template-remotion/src /workspace/project/
fi
if [ -d /opt/template-remotion/node_modules ]; then
  mkdir -p /workspace/project/node_modules/.cache
  ln -sfn /tmp/remotion-webpack-cache /workspace/project/node_modules/.cache/webpack
  for pkg in /opt/template-remotion/node_modules/* /opt/template-remotion/node_modules/.[!.]*; do
    [ -e "$pkg" ] || continue
    base=$(basename "$pkg")
    [ "$base" = ".cache" ] && continue
    [ -e "/workspace/project/node_modules/$base" ] || ln -sfn "$pkg" "/workspace/project/node_modules/$base"
  done
fi

if [ -d /opt/caption-fonts ]; then
  mkdir -p /workspace/project/public
  ln -sfn /opt/caption-fonts /workspace/project/public/caption-fonts
fi

exec /opt/motion-venv/bin/python /usr/local/bin/caption_editor_runner.py

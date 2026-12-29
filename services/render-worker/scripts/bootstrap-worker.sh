#!/usr/bin/env bash
# Turnkey Ubuntu 24.04 bootstrap for Trimqa's isolated 2D Render Worker node
# Recommended minimum spec: AWS EC2 c6i.xlarge / c7i-flex.xlarge (4 vCPU, 8 GB RAM, 40 GB gp3)
set -euo pipefail

APP_DIR="${APP_DIR:-/home/ubuntu/180socialstudio}"
BRANCH="${BRANCH:-production}"

echo "=== [1/5] Installing Docker, Host FFmpeg, Node 20, pnpm, pm2, and tsx ==="
sudo apt-get update -y
sudo apt-get install -y ca-certificates curl git tar gzip ffmpeg

if ! command -v docker >/dev/null 2>&1; then
  curl -fsSL https://get.docker.com | sudo sh
  sudo usermod -aG docker "${USER}" || true
fi

if ! command -v node >/dev/null 2>&1; then
  curl -fsSL https://deb.nodesource.com/setup_20.x | sudo -E bash -
  sudo apt-get install -y nodejs
fi

sudo npm install -g pnpm@9 pm2 tsx

echo "=== [2/5] Ensuring Trimqa repository is present ==="
if [ "${SKIP_GIT_SYNC:-0}" != "1" ]; then
  if [ ! -d "${APP_DIR}/.git" ]; then
    git clone --branch "${BRANCH}" https://github.com/simplicion/Trimqa.git "${APP_DIR}"
  fi

  cd "${APP_DIR}"
  git fetch origin "${BRANCH}"
  git checkout "${BRANCH}"
  git reset --hard "origin/${BRANCH}"
else
  cd "${APP_DIR}"
  echo "Skipping git sync (SKIP_GIT_SYNC=1, synced at $(git rev-parse --short HEAD))."
fi

echo "=== [3/5] Installing workspace dependencies & generating Prisma client ==="
pnpm install --frozen-lockfile || pnpm install
pnpm db:generate
(cd services/render-worker && npm install --no-audit --no-fund)

echo "=== [4/5] Preserving Docker layer cache, checking disk & building sandbox image (trimqa/render-sandbox:latest) ==="
sudo apt-get clean || true
sudo journalctl --vacuum-size=50M || true
sudo rm -rf /var/lib/apt/lists/* /tmp/trimqa-render-* /tmp/trimqa-auth-* || true
sudo docker container prune -f || true
AVAIL_GB=$(df -BG --output=avail / | tail -1 | tr -dc '0-9' || echo 20)
if [ "${AVAIL_GB:-20}" -lt 6 ]; then
  echo "Low disk (${AVAIL_GB}G free) — pruning unused Docker images before build..."
  sudo docker image prune -af || true
  sudo docker builder prune -af || true
fi
df -h /

# Use classic builder (DOCKER_BUILDKIT=0) while keeping cached base layers for fast incremental rebuilds.
sudo env DOCKER_BUILDKIT=0 docker build -t trimqa/render-sandbox:latest \
  -f services/render-worker/sandbox/Dockerfile.sandbox \
  services/render-worker/sandbox

sudo docker container prune -f || true
sudo docker image prune -f || true
df -h /

echo "=== [5/5] Starting render-worker via PM2 ==="
if [ ! -f "${APP_DIR}/apps/backend/.env" ]; then
  echo "WARNING: ${APP_DIR}/apps/backend/.env not found. Populate DATABASE_URL, VIDEO_AGENT_VAULT_KEY, RENDER_WORKER_SECRET, and R2_* before starting PM2."
  exit 0
fi

pm2 startOrReload ecosystem.config.cjs --only 180socialstudio-render-worker --update-env || \
  pm2 start ecosystem.config.cjs --only 180socialstudio-render-worker
pm2 save

echo "Render worker bootstrap complete!"

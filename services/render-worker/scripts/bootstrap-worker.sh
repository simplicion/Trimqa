#!/usr/bin/env bash
# Turnkey Ubuntu 24.04 bootstrap for Trimqa's isolated 2D Render Worker node
# Recommended minimum spec: AWS EC2 c6i.xlarge / c7i-flex.xlarge (4 vCPU, 8 GB RAM, 40 GB gp3)
set -euo pipefail

APP_DIR="${APP_DIR:-/home/ubuntu/180socialstudio}"
BRANCH="${BRANCH:-production}"

echo "=== [1/5] Installing Docker, Host FFmpeg, Node 20, pnpm, pm2, and tsx ==="
sudo apt-get update -y
sudo apt-get install -y ca-certificates curl git tar gzip ffmpeg python3 python-is-python3
if ! command -v python >/dev/null 2>&1 && command -v python3 >/dev/null 2>&1; then
  sudo ln -sf "$(command -v python3)" /usr/local/bin/python
fi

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

echo "=== [3/5] Installing workspace dependencies, generating Prisma clients & building contracts/bundles ==="
pnpm install --frozen-lockfile || pnpm install
pnpm db:generate
pnpm --filter @workspace/video-contracts build
pnpm build:prod
(cd services/render-worker && npm install --no-audit --no-fund)

if [ -f "${APP_DIR}/apps/backend/.env" ]; then
  node -e 'const fs=require("fs"),env=fs.readFileSync(process.argv[1],"utf8").split("\n").find(l=>l.startsWith("REDIS_URL="))?.slice(10).trim().replace(/^["\x27]|["\x27]$/g,""); if(!env) process.exit(0); const Redis=require("ioredis"),r=new Redis(env); r.config("SET","maxmemory-policy","noeviction").then(()=>r.config("REWRITE").catch(()=>{})).catch(()=>{}).finally(()=>r.disconnect());' "${APP_DIR}/apps/backend/.env" >/dev/null 2>&1 || true
fi

echo "=== [4/5] Preserving Docker layer cache, checking disk & resolving sandbox image (ECR or local build) ==="
SANDBOX_IMAGE="${RENDER_SANDBOX_IMAGE:-trimqa/render-sandbox:latest}"
SANDBOX_REPO="${SANDBOX_IMAGE%:*}"
STAGING_IMAGE="${SANDBOX_REPO}:staging"
SKIP_SANDBOX_BUILD="${SKIP_SANDBOX_BUILD:-0}"

if [ -z "${RENDER_SANDBOX_ECR_URI:-}" ] && [ -f "${APP_DIR}/apps/backend/.env" ]; then
  RENDER_SANDBOX_ECR_URI=$(grep -E '^RENDER_SANDBOX_ECR_URI=' "${APP_DIR}/apps/backend/.env" | head -n 1 | cut -d= -f2- | tr -d '"' | tr -d "'" || true)
fi
AWS_REGION_EFFECTIVE="${AWS_REGION:-us-east-1}"

sudo apt-get clean || true
sudo journalctl --vacuum-size=50M || true
sudo rm -rf /var/lib/apt/lists/* || true
sudo find /tmp -maxdepth 1 \( -name 'trimqa-render-*' -o -name 'trimqa-auth-*' \) -mmin +240 -exec rm -rf {} + 2>/dev/null || true
sudo docker container prune -f || true

IMAGE_EXISTS=0
if sudo docker image inspect "${SANDBOX_IMAGE}" >/dev/null 2>&1; then
  IMAGE_EXISTS=1
fi

ECR_PULLED=0
if [ -n "${RENDER_SANDBOX_ECR_URI:-}" ] && [ "${SKIP_SANDBOX_BUILD}" != "1" ]; then
  echo "Attempting prebuilt sandbox image pull from AWS ECR: ${RENDER_SANDBOX_ECR_URI}"
  if ! command -v aws >/dev/null 2>&1; then
    sudo apt-get update -y && sudo apt-get install -y unzip curl && \
      curl -fsSL "https://awscli.amazonaws.com/awscli-exe-linux-x86_64.zip" -o "/tmp/awscliv2.zip" && \
      unzip -q -o /tmp/awscliv2.zip -d /tmp/awscli-install && \
      sudo /tmp/awscli-install/aws/install --update && \
      rm -rf /tmp/awscliv2.zip /tmp/awscli-install || true
  fi
  ECR_REGISTRY="${RENDER_SANDBOX_ECR_URI%%/*}"
  if command -v aws >/dev/null 2>&1 && aws ecr get-login-password --region "${AWS_REGION_EFFECTIVE}" | sudo docker login --username AWS --password-stdin "${ECR_REGISTRY}" >/dev/null 2>&1; then
    if sudo docker pull "${RENDER_SANDBOX_ECR_URI}"; then
      sudo docker tag "${RENDER_SANDBOX_ECR_URI}" "${SANDBOX_IMAGE}"
      ECR_PULLED=1
      echo "Successfully pulled base sandbox cache image from ECR."
    fi
  fi
fi

if [ "${SKIP_SANDBOX_BUILD}" = "1" ] && { [ "${IMAGE_EXISTS}" = "1" ] || [ "${ECR_PULLED}" = "1" ]; }; then
  echo "Skipping Docker build (SKIP_SANDBOX_BUILD=1 and ${SANDBOX_IMAGE} already present)."
  sudo docker image prune -f || true
else
  if [ "${SKIP_SANDBOX_BUILD}" = "1" ] && [ "${IMAGE_EXISTS}" = "0" ]; then
    echo "SKIP_SANDBOX_BUILD=1 requested, but ${SANDBOX_IMAGE} is missing — building now."
  fi

  sudo docker image prune -f || true
  sudo docker builder prune -f || true
  AVAIL_GB=$(df -BG --output=avail / | tail -1 | tr -dc '0-9' || echo 20)
  if [ "${AVAIL_GB:-20}" -lt 18 ]; then
    echo "Low disk (${AVAIL_GB}G free < 18G) — pruning unused Docker images before build..."
    sudo docker image prune -af || true
    sudo docker builder prune -af || true
  fi
  df -h /

  # Build into :staging using pulled ECR cache when available (BuildKit), falling back cleanly to classic builder if needed.
  if [ "${ECR_PULLED}" = "1" ] && [ -n "${RENDER_SANDBOX_ECR_URI:-}" ]; then
    sudo env DOCKER_BUILDKIT=1 docker build --cache-from "${RENDER_SANDBOX_ECR_URI}" -t "${STAGING_IMAGE}" \
      -f services/render-worker/sandbox/Dockerfile.sandbox \
      services/render-worker/sandbox || \
    sudo env DOCKER_BUILDKIT=0 docker build -t "${STAGING_IMAGE}" \
      -f services/render-worker/sandbox/Dockerfile.sandbox \
      services/render-worker/sandbox
  else
    sudo env DOCKER_BUILDKIT=0 docker build -t "${STAGING_IMAGE}" \
      -f services/render-worker/sandbox/Dockerfile.sandbox \
      services/render-worker/sandbox
  fi

  sudo docker run --rm --entrypoint /bin/sh "${STAGING_IMAGE}" -c \
    "node --version && ffmpeg -version >/dev/null && test -x /usr/local/bin/run-job.sh && test -x /usr/local/bin/tts-generate && test -x /usr/local/bin/render-final && test -x /usr/local/bin/cut-retakes && test -f /opt/video-tools/CAPABILITIES.json"

  sudo docker tag "${STAGING_IMAGE}" "${SANDBOX_IMAGE}"
  if [ -n "${RENDER_SANDBOX_ECR_URI:-}" ] && command -v aws >/dev/null 2>&1; then
    sudo docker tag "${SANDBOX_IMAGE}" "${RENDER_SANDBOX_ECR_URI}" || true
    sudo docker push "${RENDER_SANDBOX_ECR_URI}" || echo "Warning: ECR push skipped (non-fatal)"
  fi
  sudo docker rmi "${STAGING_IMAGE}" || true
  sudo docker container prune -f || true
  sudo docker image prune -f || true
fi
df -h /

echo "=== [5/5] Preparing Webpack cache dir & starting render-worker (and media-worker if enabled) via PM2 ==="
sudo mkdir -p "${RENDER_WEBPACK_CACHE_DIR:-/var/cache/trimqa-webpack}"
sudo chmod 0777 "${RENDER_WEBPACK_CACHE_DIR:-/var/cache/trimqa-webpack}" 2>/dev/null || true
if [ ! -f "${APP_DIR}/apps/backend/.env" ]; then
  echo "WARNING: ${APP_DIR}/apps/backend/.env not found. Populate DATABASE_URL, VIDEO_AGENT_VAULT_KEY, RENDER_WORKER_SECRET, and R2_* before starting PM2."
  exit 0
fi

pm2 startOrReload ecosystem.config.cjs --only 180socialstudio-render-worker --update-env || \
  { pm2 delete 180socialstudio-render-worker 2>/dev/null || true; pm2 start ecosystem.config.cjs --only 180socialstudio-render-worker; }

if grep -qE '^ENABLE_MEDIA_WORKER="?true"?' "${APP_DIR}/apps/backend/.env" 2>/dev/null; then
  pm2 startOrReload ecosystem.config.cjs --only 180socialstudio-media-worker --update-env || \
    { pm2 delete 180socialstudio-media-worker 2>/dev/null || true; pm2 start ecosystem.config.cjs --only 180socialstudio-media-worker; }
fi
PM2_BIN=$(command -v pm2 || echo /usr/bin/pm2)
sudo env PATH="$PATH:/usr/local/bin:/usr/bin" "${PM2_BIN}" startup systemd -u "${USER}" --hp "${HOME}" >/dev/null 2>&1 || true
pm2 save

echo "Render worker bootstrap complete!"

#!/usr/bin/env bash
# Turnkey Ubuntu 24.04 bootstrap for Trimqa's isolated 2D Render Worker node
# Recommended minimum spec: AWS EC2 c6i.xlarge / c7i-flex.xlarge (4 vCPU, 8 GB RAM, 40 GB gp3)
set -euo pipefail

APP_DIR="${APP_DIR:-/home/ubuntu/180socialstudio}"
BRANCH="${BRANCH:-production}"

echo "=== [0/5] Reclaiming stale apt/journal/docker build cache before package checks ==="
sudo apt-get clean >/dev/null 2>&1 || true
sudo rm -rf /var/lib/apt/lists/* >/dev/null 2>&1 || true
sudo journalctl --vacuum-size=50M >/dev/null 2>&1 || true
sudo find /tmp -maxdepth 1 \( -name 'trimqa-render-*' -o -name 'trimqa-auth-*' -o -name 'awscli*' \) -mmin +240 -exec rm -rf {} + 2>/dev/null || true
if command -v docker >/dev/null 2>&1 && sudo docker info >/dev/null 2>&1; then
  # Only prune exited containers, untagged/dangling images, and stale build cache (never touch running jobs or :latest)
  sudo docker container prune -f >/dev/null 2>&1 || true
  sudo docker image prune -f >/dev/null 2>&1 || true
  sudo docker builder prune -f --filter "until=12h" >/dev/null 2>&1 || true
  AVAIL_PRE_GB=$(df -BG --output=avail / | tail -1 | tr -dc '0-9' || echo 20)
  if [ "${AVAIL_PRE_GB:-20}" -lt 14 ]; then
    echo "Low disk (${AVAIL_PRE_GB}G free < 14G) — pruning Docker builder cache before install..."
    sudo docker builder prune -af >/dev/null 2>&1 || true
    sudo docker rmi "${RENDER_SANDBOX_IMAGE:-trimqa/render-sandbox}:staging" 2>/dev/null || true
  fi
fi
df -h /

if [ "$(swapon --show --noheadings | wc -l)" -eq 0 ] && [ ! -f /swapfile ]; then
  AVAIL_SWAP_GB=$(df -BG --output=avail / | tail -1 | tr -dc '0-9' || echo 0)
  if [ "${AVAIL_SWAP_GB:-0}" -ge 12 ]; then
    echo "=== Provisioning 4 GB safety swapfile (/swapfile) to prevent Linux OOM kills on burst ==="
    sudo fallocate -l 4G /swapfile || sudo dd if=/dev/zero of=/swapfile bs=1M count=4096 status=none
    sudo chmod 600 /swapfile
    sudo mkswap /swapfile >/dev/null
    sudo swapon /swapfile
    grep -q '^/swapfile ' /etc/fstab || echo '/swapfile none swap sw 0 0' | sudo tee -a /etc/fstab >/dev/null
    sudo sysctl -w vm.swappiness=10 >/dev/null || true
  fi
fi

echo "=== [1/5] Ensuring Docker, Host FFmpeg, Node 20, pnpm, pm2, and tsx ==="
MISSING_APT=""
command -v curl >/dev/null 2>&1 || MISSING_APT="${MISSING_APT} curl"
command -v git >/dev/null 2>&1 || MISSING_APT="${MISSING_APT} git"
command -v tar >/dev/null 2>&1 || MISSING_APT="${MISSING_APT} tar"
command -v gzip >/dev/null 2>&1 || MISSING_APT="${MISSING_APT} gzip"
command -v ffmpeg >/dev/null 2>&1 || MISSING_APT="${MISSING_APT} ffmpeg"
command -v python3 >/dev/null 2>&1 || MISSING_APT="${MISSING_APT} python3 python-is-python3"
if [ -n "${MISSING_APT}" ]; then
  sudo apt-get update -y
  sudo apt-get install -y ca-certificates ${MISSING_APT}
  sudo apt-get clean >/dev/null 2>&1 || true
  sudo rm -rf /var/lib/apt/lists/* >/dev/null 2>&1 || true
fi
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
  sudo apt-get clean >/dev/null 2>&1 || true
  sudo rm -rf /var/lib/apt/lists/* >/dev/null 2>&1 || true
fi

if ! command -v pnpm >/dev/null 2>&1 || ! command -v pm2 >/dev/null 2>&1 || ! command -v tsx >/dev/null 2>&1; then
  sudo npm install -g pnpm@9 pm2 tsx
fi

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

  # Build into :staging with BuildKit enabled + nice/ionice so concurrent live render jobs keep priority.
  USE_BUILDKIT=0
  if sudo docker buildx version >/dev/null 2>&1; then
    USE_BUILDKIT=1
  fi
  if [ "${ECR_PULLED}" = "1" ] && [ -n "${RENDER_SANDBOX_ECR_URI:-}" ]; then
    echo "Applying BuildKit incremental sandbox overlay on top of ${RENDER_SANDBOX_ECR_URI} (BUILDKIT=${USE_BUILDKIT})..."
    cat > services/render-worker/sandbox/Dockerfile.overlay << 'OVERLAY_EOF'
ARG BASE_IMAGE=trimqa/render-sandbox:latest
FROM ${BASE_IMAGE}
USER root
ENV PLAYWRIGHT_CHROMIUM_EXECUTABLE_PATH=/usr/bin/chromium

# Cached base-runtime & Google Fonts layers stay BEFORE volatile COPYs so BuildKit skips re-downloading on unchanged deploys.
RUN (command -v fc-cache >/dev/null 2>&1 || (apt-get update && apt-get install -y --no-install-recommends fontconfig && rm -rf /var/lib/apt/lists/*)) \
    && (ldconfig -p 2>/dev/null | grep -q libatomic || (apt-get update && apt-get install -y --no-install-recommends libatomic1 && rm -rf /var/lib/apt/lists/*)) \
    && (/opt/motion-venv/bin/python -c "import cv2, playwright, faster_whisper, imageio_ffmpeg" 2>/dev/null || /opt/motion-venv/bin/pip install --no-cache-dir opencv-python-headless playwright faster-whisper imageio-ffmpeg) \
    && chmod -R a+rX /opt/motion-venv
COPY download-caption-fonts.py /tmp/download-caption-fonts.py
RUN CAPTION_FONTS_DIR=/opt/caption-fonts python3 /tmp/download-caption-fonts.py \
    && rm -f /tmp/download-caption-fonts.py \
    && rm -rf /usr/local/share/fonts/caption-fonts \
    && ln -sfn /opt/caption-fonts /usr/local/share/fonts/caption-fonts \
    && (fc-cache -f || true)

# Batched COPYs followed by ONE unified RUN eliminate per-step container commit bloat.
COPY template-remotion/package.json /opt/template-remotion/package.json
COPY template-remotion/tsconfig.json /opt/template-remotion/tsconfig.json
COPY template-remotion/remotion.config.ts /opt/template-remotion/remotion.config.ts
RUN rm -rf /opt/template-remotion/src/lib
COPY template-remotion/src /opt/template-remotion/src
COPY compile-runtime.mjs /tmp/compile-runtime.mjs
COPY 3d-assets /opt/3d-assets
COPY sfx-library /opt/sfx-library
COPY rbx-studio /opt/rbx-studio
COPY video-skills /opt/video-skills
COPY carousel-skills /opt/carousel-skills
COPY official-templates /opt/templates
COPY audio-qa /opt/audio-qa
COPY tts-generate.sh whisper-transcribe.py enhance-media.py normal-fast-render.py director-plan.mjs carousel-director.mjs carousel-runtime.mjs compile-carousel-runtime.mjs sfx-synth.mjs hyperframes-cli.mjs openverse-fetch.mjs render-final.mjs carousel-cutout.py carousel-crop.py render-carousel-deck.mjs run-agent-cli.sh run-job.sh rbx-render.sh caption-editor-job.sh caption_editor_runner.py /tmp/sandbox-bin/

RUN node /tmp/compile-runtime.mjs \
    && rm -f /tmp/compile-runtime.mjs \
    && cd /opt/template-remotion && npm run typecheck && chown -R renderuser:renderuser /opt/template-remotion /opt/trimqa-runtime-src \
    && if [ ! -d /opt/rbx-studio/node_modules ]; then cd /opt/rbx-studio && npm install --no-audit --no-fund && npm cache clean --force; fi \
    && cd /opt/rbx-studio && npm run typecheck && ln -sfn /opt/sfx-library /opt/rbx-studio/sfx && chown -R renderuser:renderuser /opt/rbx-studio \
    && chmod -R a+rX /opt/3d-assets /opt/sfx-library \
    && mkdir -p /opt/video-tools /opt/carousel-runtime/node_modules/@trimqa \
    && mv /tmp/sandbox-bin/carousel-runtime.mjs /opt/carousel-runtime/carousel-runtime.mjs \
    && mv /tmp/sandbox-bin/compile-carousel-runtime.mjs /tmp/compile-carousel-runtime.mjs \
    && CAROUSEL_RUNTIME_OUT=/opt/carousel-runtime node /tmp/compile-carousel-runtime.mjs \
    && rm -f /tmp/compile-carousel-runtime.mjs \
    && ln -sfn /opt/carousel-runtime /opt/carousel-runtime/node_modules/@trimqa/carousel-runtime \
    && mv /tmp/sandbox-bin/tts-generate.sh /usr/local/bin/tts-generate \
    && mv /tmp/sandbox-bin/whisper-transcribe.py /usr/local/bin/whisper-transcribe \
    && mv /tmp/sandbox-bin/enhance-media.py /usr/local/bin/enhance-media \
    && mv /tmp/sandbox-bin/normal-fast-render.py /usr/local/bin/normal-fast-render \
    && mv /tmp/sandbox-bin/director-plan.mjs /usr/local/bin/director-plan \
    && mv /tmp/sandbox-bin/carousel-director.mjs /usr/local/bin/carousel-director \
    && mv /tmp/sandbox-bin/sfx-synth.mjs /usr/local/bin/sfx-synth \
    && mv /tmp/sandbox-bin/hyperframes-cli.mjs /usr/local/bin/hyperframe-render \
    && mv /tmp/sandbox-bin/openverse-fetch.mjs /usr/local/bin/openverse-fetch \
    && mv /tmp/sandbox-bin/render-final.mjs /usr/local/bin/render-final \
    && mv /tmp/sandbox-bin/carousel-cutout.py /usr/local/bin/carousel-cutout.py \
    && mv /tmp/sandbox-bin/carousel-crop.py /usr/local/bin/carousel-crop.py \
    && mv /tmp/sandbox-bin/render-carousel-deck.mjs /usr/local/bin/render-carousel-deck \
    && mv /tmp/sandbox-bin/run-agent-cli.sh /usr/local/bin/run-agent-cli \
    && mv /tmp/sandbox-bin/run-job.sh /usr/local/bin/run-job.sh \
    && mv /tmp/sandbox-bin/rbx-render.sh /usr/local/bin/rbx-render \
    && mv /tmp/sandbox-bin/caption-editor-job.sh /usr/local/bin/caption-editor-job \
    && mv /tmp/sandbox-bin/caption_editor_runner.py /usr/local/bin/caption_editor_runner.py \
    && rmdir /tmp/sandbox-bin \
    && cp /opt/video-skills/CAPABILITIES.json /opt/video-tools/CAPABILITIES.json \
    && sed -i 's/\r$//' /opt/audio-qa/*.py /usr/local/bin/tts-generate /usr/local/bin/whisper-transcribe /usr/local/bin/enhance-media /usr/local/bin/normal-fast-render /usr/local/bin/director-plan /usr/local/bin/carousel-director /opt/carousel-runtime/carousel-runtime.mjs /usr/local/bin/sfx-synth /usr/local/bin/hyperframe-render /usr/local/bin/openverse-fetch /usr/local/bin/render-final /usr/local/bin/carousel-cutout.py /usr/local/bin/carousel-crop.py /usr/local/bin/render-carousel-deck /usr/local/bin/run-agent-cli /usr/local/bin/run-job.sh /usr/local/bin/rbx-render /usr/local/bin/caption-editor-job /usr/local/bin/caption_editor_runner.py \
    && for pytool in align-words tighten-pauses cut-retakes mix-audio voice-profile voice-check sfx-split sfx-adopt sfx-fetch qa-score verify-final board-sheet script-check gl-html-render; do \
         printf '#!/bin/sh\nexec /opt/motion-venv/bin/python /opt/audio-qa/%s.py "$@"\n' "$pytool" > "/usr/local/bin/$pytool"; \
         chmod +x "/usr/local/bin/$pytool"; \
       done \
    && chmod +x /usr/local/bin/tts-generate /usr/local/bin/whisper-transcribe /usr/local/bin/enhance-media /usr/local/bin/normal-fast-render /usr/local/bin/director-plan /usr/local/bin/carousel-director /usr/local/bin/sfx-synth /usr/local/bin/hyperframe-render /usr/local/bin/openverse-fetch /usr/local/bin/render-final /usr/local/bin/carousel-cutout /usr/local/bin/carousel-crop /usr/local/bin/carousel-cutout.py /usr/local/bin/carousel-crop.py /usr/local/bin/render-carousel-deck /usr/local/bin/run-agent-cli /usr/local/bin/run-job.sh /usr/local/bin/rbx-render /usr/local/bin/caption-editor-job /usr/local/bin/caption_editor_runner.py /usr/local/bin/manim /usr/local/bin/auto-editor /usr/local/bin/motion-python \
    && chmod -R a+rX /opt/video-skills /opt/carousel-skills /opt/carousel-runtime /opt/templates /opt/video-tools /opt/audio-qa

USER renderuser
WORKDIR /workspace/project
ENTRYPOINT ["/usr/local/bin/run-job.sh"]
OVERLAY_EOF
    sudo nice -n 10 ionice -c2 -n7 env DOCKER_BUILDKIT="${USE_BUILDKIT}" docker build \
      --build-arg "BASE_IMAGE=${RENDER_SANDBOX_ECR_URI}" \
      -t "${STAGING_IMAGE}" \
      -f services/render-worker/sandbox/Dockerfile.overlay \
      services/render-worker/sandbox
    rm -f services/render-worker/sandbox/Dockerfile.overlay
  else
    sudo nice -n 10 ionice -c2 -n7 env DOCKER_BUILDKIT="${USE_BUILDKIT}" docker build -t "${STAGING_IMAGE}" \
      -f services/render-worker/sandbox/Dockerfile.sandbox \
      services/render-worker/sandbox
  fi

  sudo docker run --rm --entrypoint /bin/sh "${STAGING_IMAGE}" -c \
    'node --version && ffmpeg -version >/dev/null && test -x /usr/local/bin/run-job.sh && test -x /usr/local/bin/tts-generate && test -x /usr/local/bin/normal-fast-render && test -x /usr/local/bin/director-plan && test -x /usr/local/bin/carousel-director && test -f /opt/carousel-runtime/carousel-runtime.mjs && test -d /opt/templates/official_2d_editorial_white_orange && test -x /usr/local/bin/render-final && test -x /usr/local/bin/cut-retakes && /usr/local/bin/cut-retakes --help >/dev/null && tail -n 1 /usr/local/bin/cut-retakes | grep -Fq "@" && test -f /opt/template-remotion/src/lib/threeCinematicFx.ts && test -f /opt/template-remotion/node_modules/@trimqa/runtime/package.json && test -f /opt/trimqa-runtime-src/captionTemplates.ts && test "$(wc -l < /opt/template-remotion/src/lib/captionTemplates.ts)" -le 5 && test -f /opt/video-tools/CAPABILITIES.json'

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

echo "=== [5/5] Preparing Webpack & Capsule caches & starting render-worker (and media-worker if enabled) via PM2 ==="
sudo mkdir -p "${RENDER_WEBPACK_CACHE_DIR:-/var/cache/trimqa-webpack}" "${RENDER_CAPSULE_CACHE_DIR:-/var/cache/trimqa-capsules}"
sudo chmod 0777 "${RENDER_WEBPACK_CACHE_DIR:-/var/cache/trimqa-webpack}" "${RENDER_CAPSULE_CACHE_DIR:-/var/cache/trimqa-capsules}" 2>/dev/null || true
if [ ! -f "${APP_DIR}/apps/backend/.env" ]; then
  echo "WARNING: ${APP_DIR}/apps/backend/.env not found. Populate DATABASE_URL, VIDEO_AGENT_VAULT_KEY, RENDER_WORKER_SECRET, and R2_* before starting PM2."
  exit 0
fi

# Clear any stale Redis draining flags for this live host (only if EC2 IMDS reports no active termination)
if [ -f "${APP_DIR}/apps/backend/.env" ]; then
  NODE_PATH="${APP_DIR}/services/render-worker/node_modules:${APP_DIR}/apps/backend/node_modules:${APP_DIR}/node_modules" node -e '
    const fs = require("fs"), os = require("os"), Redis = require("ioredis");
    const envLine = fs.readFileSync(process.argv[1], "utf8").split("\n").find((l) => l.startsWith("REDIS_URL="));
    const url = envLine ? envLine.slice(10).trim().replace(/^["\x27]|["\x27]$/g, "") : "";
    if (!url) process.exit(0);
    (async () => {
      let imdsHost = null;
      try {
        const t = await fetch("http://169.254.169.254/latest/api/token", { method: "PUT", headers: { "X-aws-ec2-metadata-token-ttl-seconds": "15" } });
        if (t.ok) {
          const tok = await t.text();
          const iid = await fetch("http://169.254.169.254/latest/meta-data/instance-id", { headers: { "X-aws-ec2-metadata-token": tok } });
          if (iid.ok) imdsHost = (await iid.text()).trim();
          const spot = await fetch("http://169.254.169.254/latest/meta-data/spot/instance-action", { headers: { "X-aws-ec2-metadata-token": tok } });
          if (spot.ok) return;
        }
      } catch {}
      const r = new Redis(url);
      const keys = ["trimqa:worker:draining:" + os.hostname()];
      if (imdsHost) keys.push("trimqa:worker:draining:" + imdsHost);
      await r.del(...keys).catch(() => {});
      await r.quit().catch(() => {});
    })();
  ' "${APP_DIR}/apps/backend/.env" >/dev/null 2>&1 || true
fi

# pm2 startOrReload preserves old pm_exec_path (e.g. src/*.ts) even after ecosystem.config.cjs switches to dist/*.cjs.
# Recreate any PM2 app whose live script path differs from its built dist entrypoint or whose status is errored.
sync_pm2_worker_app() {
  local APP_NAME="$1"
  local EXPECTED_SUFFIX="$2"
  local ACTION="reload"
  ACTION=$(pm2 jlist 2>/dev/null | node -e '
    const s = require("fs").readFileSync(0, "utf8");
    const name = process.argv[1], suffix = process.argv[2];
    try {
      const proc = JSON.parse(s).find((p) => p.name === name);
      if (!proc) { console.log("start"); process.exit(0); }
      const exec = String(proc.pm2_env?.pm_exec_path || "");
      const status = String(proc.pm2_env?.status || "");
      if (status === "errored" || (suffix && !exec.endsWith(suffix))) {
        console.log("recreate");
      } else {
        console.log("reload");
      }
    } catch { console.log("start"); }
  ' "${APP_NAME}" "${EXPECTED_SUFFIX}" || echo "start")
  if [ "${ACTION}" = "recreate" ]; then
    pm2 delete "${APP_NAME}" 2>/dev/null || true
    pm2 start ecosystem.config.cjs --only "${APP_NAME}"
  elif [ "${ACTION}" = "start" ]; then
    pm2 start ecosystem.config.cjs --only "${APP_NAME}"
  else
    pm2 startOrReload ecosystem.config.cjs --only "${APP_NAME}" --update-env || \
      { pm2 delete "${APP_NAME}" 2>/dev/null || true; pm2 start ecosystem.config.cjs --only "${APP_NAME}"; }
  fi
}

EXPECTED_RENDER_ENTRY="services/render-worker/src/index.ts"
[ -f "${APP_DIR}/services/render-worker/dist/index.cjs" ] && EXPECTED_RENDER_ENTRY="services/render-worker/dist/index.cjs"
sync_pm2_worker_app "180socialstudio-render-worker" "${EXPECTED_RENDER_ENTRY}"
pm2 delete 180socialstudio-media-worker 2>/dev/null || true
PM2_BIN=$(command -v pm2 || echo /usr/bin/pm2)
sudo env PATH="$PATH:/usr/local/bin:/usr/bin" "${PM2_BIN}" startup systemd -u "${USER}" --hp "${HOME}" >/dev/null 2>&1 || true
pm2 save

echo "Render worker bootstrap complete!"

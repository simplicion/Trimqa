const fs = require('fs');
const path = require('path');

/**
 * The backend reads its secrets from apps/backend/.env itself (dotenv in server.ts). The trend
 * worker is a Python process, so pm2 hands it the few values it needs from that SAME file: one place to set them.
 */
function backendEnv() {
  const file = path.join(__dirname, 'apps/backend/.env');
  try {
    return require('dotenv').parse(fs.readFileSync(file));
  } catch {
    return {};
  }
}
const be = backendEnv();
const pick = (...keys) => Object.fromEntries(keys.filter((k) => be[k]).map((k) => [k, be[k]]));

const apiInstances = Math.max(1, Math.min(4, Number(be.API_INSTANCES || process.env.API_INSTANCES || 1) || 1));
const tsxImport = `--import ${path.join(__dirname, 'node_modules/tsx/dist/loader.mjs')}`;

const backendDist = path.join(__dirname, 'apps/backend/dist/server.cjs');
const useBackendDist = fs.existsSync(backendDist);

const mediaDist = path.join(__dirname, 'apps/backend/dist/media-worker.cjs');
const useMediaDist = fs.existsSync(mediaDist);

const renderDist = path.join(__dirname, 'services/render-worker/dist/index.cjs');
const useRenderDist = fs.existsSync(renderDist);

module.exports = {
  apps: [
    {
      name: '180socialstudio-backend',
      script: useBackendDist ? 'apps/backend/dist/server.cjs' : 'apps/backend/src/server.ts',
      interpreter: 'node',
      node_args: useBackendDist ? '--max-old-space-size=448' : `--max-old-space-size=512 ${tsxImport}`,
      cwd: __dirname,
      exec_mode: apiInstances > 1 ? 'cluster' : 'fork',
      instances: apiInstances,
      autorestart: true,
      watch: false,
      max_memory_restart: '580M',
      env: {
        NODE_ENV: 'production',
        PORT: 4005,
        PRISMA_CONNECTION_LIMIT: be.API_PRISMA_CONNECTION_LIMIT || '5',
        TREND_WORKER_URL: 'http://127.0.0.1:4010',
        ...pick('URL_IMPORT_OFFLOAD_TO_WORKER'),
      },
    },
    {
      // Trend research sidecar (last30days + free web search + Scrapling/Chromium fetch). One-time setup: services/trend-worker/setup.sh.
      name: '180socialstudio-trend-worker',
      script: '.venv/bin/uvicorn', // relative to cwd
      args: 'app.main:app --host 127.0.0.1 --port 4010',
      cwd: `${__dirname}/services/trend-worker`,
      interpreter: 'none',
      exec_mode: 'fork',
      instances: 1,
      autorestart: true,
      watch: false,
      max_memory_restart: '350M',
      env: {
        LAST30DAYS_SCRIPT: `${__dirname}/services/trend-worker/vendor/last30days/skills/last30days/scripts/last30days.py`,
        LAST30DAYS_PYTHON: `${__dirname}/services/trend-worker/.venv/bin/python`,
        ...pick('TREND_WORKER_SECRET', 'TREND_WORKER_GITHUB_TOKEN', 'TREND_WORKER_X_BEARER_TOKEN', 'REDDIT_CLIENT_ID', 'REDDIT_CLIENT_SECRET',
          'SEARXNG_URL', 'TREND_WORKER_SEARCH', 'TREND_WORKER_BROWSER', 'PLAYWRIGHT_BROWSERS_PATH'),
      },
    },
    // Dedicated always-on media processor & dual-tier HLS + URL-import worker.
    ...(be.ENABLE_MEDIA_WORKER !== 'false' && fs.existsSync(path.join(__dirname, 'apps/backend/src/workers/media-worker.ts'))
      ? [{
          name: '180socialstudio-media-worker',
          script: useMediaDist ? 'apps/backend/dist/media-worker.cjs' : 'apps/backend/src/workers/media-worker.ts',
          interpreter: 'node',
          node_args: useMediaDist ? '--max-old-space-size=512' : `--max-old-space-size=512 ${tsxImport}`,
          cwd: __dirname,
          exec_mode: 'fork',
          instances: 1,
          autorestart: true,
          watch: false,
          max_memory_restart: '750M',
          env: {
            NODE_ENV: 'production',
            PRISMA_CONNECTION_LIMIT: be.MEDIA_PRISMA_CONNECTION_LIMIT || '3',
            MEDIA_WORKER_CONCURRENCY: be.MEDIA_WORKER_CONCURRENCY || '1',
            MEDIA_CHUNK_CONCURRENCY: be.MEDIA_CHUNK_CONCURRENCY || '2',
            ...pick(
              'DATABASE_URL',
              'REDIS_URL',
              'STORAGE_PROVIDER',
              'FFMPEG_PATH',
              'BACKEND_INTERNAL_URL',
              'FIREBASE_PROJECT_ID',
              'FIREBASE_CLIENT_EMAIL',
              'FIREBASE_PRIVATE_KEY',
              'FIREBASE_SERVICE_ACCOUNT_JSON',
              'R2_ENDPOINT',
              'R2_BUCKET_NAME',
              'R2_ACCESS_KEY',
              'R2_SECRET_KEY',
              'R2_PUBLIC_URL',
              'REELS_CDN_URL',
              'CLOUDFLARE_R2_ENDPOINT',
              'CLOUDFLARE_R2_BUCKET_NAME',
              'CLOUDFLARE_R2_ACCESS_KEY_ID',
              'CLOUDFLARE_R2_SECRET_ACCESS_KEY',
              'CLOUDFLARE_R2_PUBLIC_URL',
            ),
          },
        }]
      : []),
    // Isolated 2D/3D video render worker (enabled when VIDEO_AGENT_VAULT_KEY is set on the host).
    ...(be.VIDEO_AGENT_VAULT_KEY && fs.existsSync(path.join(__dirname, 'services/render-worker/src/index.ts'))
      ? [{
          name: '180socialstudio-render-worker',
          script: useRenderDist ? 'services/render-worker/dist/index.cjs' : 'services/render-worker/src/index.ts',
          interpreter: 'node',
          node_args: useRenderDist ? '--max-old-space-size=384' : `--max-old-space-size=448 ${tsxImport}`,
          cwd: __dirname,
          exec_mode: 'fork',
          instances: 1,
          autorestart: true,
          watch: false,
          max_memory_restart: '600M',
          env: {
            NODE_ENV: 'production',
            PRISMA_CONNECTION_LIMIT: '3',
            BACKEND_INTERNAL_URL: be.BACKEND_INTERNAL_URL || 'http://127.0.0.1:4005',
            ...pick(
              'DATABASE_URL',
              'REDIS_URL',
              'BACKEND_INTERNAL_URL',
              'VIDEO_AGENT_VAULT_KEY',
              'VIDEO_AGENT_VAULT_KEY_ID',
              'RENDER_WORKER_SECRET',
              'RENDER_SANDBOX_IMAGE',
              'RENDER_SANDBOX_ECR_URI',
              'MAX_CONCURRENT_RENDERS',
              'HOST_MAX_CONTAINERS',
              'RENDER_SANDBOX_MEMORY',
              'RENDER_SANDBOX_CPUS',
              'RENDER_WEBPACK_CACHE_DIR',
              'R2_ENDPOINT',
              'R2_BUCKET_NAME',
              'R2_ACCESS_KEY',
              'R2_SECRET_KEY',
              'REELS_CDN_URL',
              'CLOUDFLARE_R2_ENDPOINT',
              'CLOUDFLARE_R2_BUCKET_NAME',
              'CLOUDFLARE_R2_ACCESS_KEY_ID',
              'CLOUDFLARE_R2_SECRET_ACCESS_KEY',
              'CLOUDFLARE_R2_PUBLIC_URL',
            ),
          },
        }]
      : []),
  ],
};

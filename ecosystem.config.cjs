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

module.exports = {
  apps: [
    {
      name: '180socialstudio-backend',
      script: 'apps/backend/src/server.ts',
      interpreter: 'node',
      node_args: `--max-old-space-size=768 --import ${path.join(__dirname, 'node_modules/tsx/dist/loader.mjs')}`,
      cwd: __dirname,
      exec_mode: 'cluster',
      instances: 'max',
      autorestart: true,
      watch: false,
      max_memory_restart: '950M',
      env: {
        NODE_ENV: 'production',
        PORT: 4005,
        PRISMA_CONNECTION_LIMIT: '10',
        TREND_WORKER_URL: 'http://127.0.0.1:4010',
        ...pick('URL_IMPORT_OFFLOAD_TO_WORKER'),
      },
    },
    {
      // Trend research sidecar (last30days + free web search + Scrapling/Chromium fetch). One-time setup: services/trend-worker/setup.sh.
      // TREND_WORKER_SECRET (and the optional official-API credentials) come from the backend .env above.
      name: '180socialstudio-trend-worker',
      script: '.venv/bin/uvicorn', // relative to cwd
      args: 'app.main:app --host 127.0.0.1 --port 4010',
      cwd: `${__dirname}/services/trend-worker`,
      interpreter: 'none',
      exec_mode: 'fork',
      instances: 1,
      autorestart: true,
      watch: false,
      max_memory_restart: '500M',
      env: {
        LAST30DAYS_SCRIPT: `${__dirname}/services/trend-worker/vendor/last30days/skills/last30days/scripts/last30days.py`,
        LAST30DAYS_PYTHON: `${__dirname}/services/trend-worker/.venv/bin/python`,
        ...pick('TREND_WORKER_SECRET', 'TREND_WORKER_GITHUB_TOKEN', 'TREND_WORKER_X_BEARER_TOKEN', 'REDDIT_CLIENT_ID', 'REDDIT_CLIENT_SECRET',
          // Free search + Chromium render fallback (see services/trend-worker/README in setup.sh).
          'SEARXNG_URL', 'TREND_WORKER_SEARCH', 'TREND_WORKER_BROWSER', 'PLAYWRIGHT_BROWSERS_PATH'),
      },
    },
    // Speaker diarization sidecar (pyannote speaker-diarization-community-1): who speaks when, for the Director.
    // One-time setup: services/diarize-worker/setup.sh. Listed only once its venv exists, so a server without it
    // keeps starting cleanly (the backend then returns transcripts without speakers, diarization: "off").
    ...(fs.existsSync(path.join(__dirname, 'services/diarize-worker/.venv/bin/uvicorn'))
      ? [{
          name: '180socialstudio-diarize-worker',
          script: '.venv/bin/uvicorn',
          args: 'app.main:app --host 127.0.0.1 --port 4020',
          cwd: `${__dirname}/services/diarize-worker`,
          interpreter: 'none',
          exec_mode: 'fork',
          instances: 1,
          autorestart: true,
          watch: false,
          max_memory_restart: '1100M',
          env: {
            ...pick('DIARIZE_WORKER_SECRET', 'TREND_WORKER_SECRET', 'HF_TOKEN', 'DIARIZE_MODEL', 'DIARIZE_THREADS', 'DIARIZE_MAX_AUDIO_SEC'),
          },
        }]
      : []),
    // Forced-alignment sidecar (wav2vec2 CTC, Apache-2.0 models): refines the STT word times for caption sync.
    // One-time setup: services/align-worker/setup.sh. Listed only once its venv exists; without it the backend keeps the
    // provider's word times (alignment: "off").
    ...(fs.existsSync(path.join(__dirname, 'services/align-worker/.venv/bin/uvicorn'))
      ? [{
          name: '180socialstudio-align-worker',
          script: '.venv/bin/uvicorn',
          args: 'app.main:app --host 127.0.0.1 --port 4030',
          cwd: `${__dirname}/services/align-worker`,
          interpreter: 'none',
          exec_mode: 'fork',
          instances: 1,
          autorestart: true,
          watch: false,
          max_memory_restart: '1100M',
          env: {
            ...pick('ALIGN_WORKER_SECRET', 'TREND_WORKER_SECRET', 'ALIGN_PRELOAD', 'ALIGN_THREADS', 'ALIGN_MAX_MODELS', 'ALIGN_MAX_AUDIO_SEC'),
          },
        }]
      : []),
    // Dedicated always-on media processor & dual-tier HLS + URL-import worker (runs on dedicated worker nodes when ENABLE_MEDIA_WORKER !== 'false').
    ...(be.ENABLE_MEDIA_WORKER !== 'false' && fs.existsSync(path.join(__dirname, 'apps/backend/src/workers/media-worker.ts'))
      ? [{
          name: '180socialstudio-media-worker',
          script: 'apps/backend/src/workers/media-worker.ts',
          interpreter: 'node',
          node_args: `--max-old-space-size=768 --import ${path.join(__dirname, 'node_modules/tsx/dist/loader.mjs')}`,
          cwd: __dirname,
          exec_mode: 'fork',
          instances: 1,
          autorestart: true,
          watch: false,
          max_memory_restart: '1200M',
          env: {
            NODE_ENV: 'production',
            PRISMA_CONNECTION_LIMIT: be.MEDIA_PRISMA_CONNECTION_LIMIT || '4',
            MEDIA_WORKER_CONCURRENCY: be.MEDIA_WORKER_CONCURRENCY || '2',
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
    // Isolated 2D animation video render worker (enabled when VIDEO_AGENT_VAULT_KEY is set on the host).
    ...(be.VIDEO_AGENT_VAULT_KEY && fs.existsSync(path.join(__dirname, 'services/render-worker/src/index.ts'))
      ? [{
          name: '180socialstudio-render-worker',
          script: 'services/render-worker/src/index.ts',
          interpreter: 'node',
          node_args: `--max-old-space-size=512 --import ${path.join(__dirname, 'node_modules/tsx/dist/loader.mjs')}`,
          cwd: __dirname,
          exec_mode: 'fork',
          instances: 1,
          autorestart: true,
          watch: false,
          max_memory_restart: '900M',
          env: {
            NODE_ENV: 'production',
            PRISMA_CONNECTION_LIMIT: '6',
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

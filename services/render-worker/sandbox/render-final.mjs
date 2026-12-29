#!/usr/bin/env node
/**
 * Smart Remotion + FFmpeg render runner for Trimqa sandbox containers.
 * - Auto-selects `--gl=swiftshader` for 2D DOM/SVG/Canvas (20-40x faster on CPU)
 *   or `--gl=swangle` when Three.js / WebGL 3D modules are imported.
 * - Streams Bundling / Rendered X/Y frame progress atomically to /workspace/out/progress.json
 *   so the mobile UI never stalls at 42% or 82% even when agent stdout is buffered.
 * - Applies +faststart moov relocation, poster thumb.jpg extraction, and ffprobe verification.
 */
import { spawn } from 'child_process';
import fs from 'fs';
import path from 'path';

const PROJECT_DIR = '/workspace/project';
const OUT_DIR = process.env.OUT_DIR || '/workspace/out';
const PROGRESS_FILE = path.join(OUT_DIR, 'progress.json');
const RAW_MP4 = path.join(OUT_DIR, 'final_raw.mp4');
const FINAL_MP4 = path.join(OUT_DIR, 'final.mp4');
const THUMB_JPG = path.join(OUT_DIR, 'thumb.jpg');
const PROBE_JSON = path.join(OUT_DIR, 'probe.json');

function writeProgress(percent, status, message) {
  const tmp = `${PROGRESS_FILE}.tmp`;
  const payload = JSON.stringify({
    percent: Math.min(84, Math.max(45, Math.round(percent))),
    status,
    message,
  });
  try {
    fs.writeFileSync(tmp, payload + '\n', 'utf8');
    fs.renameSync(tmp, PROGRESS_FILE);
  } catch {
    // Non-fatal
  }
}

function detectUsesVideoLayers(projectDir) {
  const pubDir = path.join(projectDir, 'public');
  try {
    const stack = [pubDir];
    while (stack.length > 0) {
      const d = stack.pop();
      for (const e of fs.readdirSync(d, { withFileTypes: true })) {
        if (e.isDirectory()) stack.push(path.join(d, e.name));
        else if (/\.(mp4|mov|webm|mkv)$/i.test(e.name)) return true;
      }
    }
  } catch {
    // Ignore missing public dir
  }
  const srcDir = path.join(projectDir, 'src');
  try {
    const videoRe = /<(?:OffthreadVideo|Video)\b|OffthreadVideo|Html5Video/;
    const stack = [srcDir];
    while (stack.length > 0) {
      const d = stack.pop();
      for (const e of fs.readdirSync(d, { withFileTypes: true })) {
        if (e.name === 'node_modules' || e.name === '.git') continue;
        const full = path.join(d, e.name);
        if (e.isDirectory()) stack.push(full);
        else if (/\.(tsx?|jsx?)$/i.test(e.name)) {
          try {
            if (videoRe.test(fs.readFileSync(full, 'utf8'))) return true;
          } catch {}
        }
      }
    }
  } catch {}
  return false;
}

function detectUsesWebGL(srcDir) {
  const stack = [srcDir];
  const webglRe = /from\s+['"](?:three|@react-three\/|@remotion\/three)|createStudioStage|threeStage|THREE\.WebGLRenderer/;
  while (stack.length > 0) {
    const dir = stack.pop();
    let entries;
    try {
      entries = fs.readdirSync(dir, { withFileTypes: true });
    } catch {
      continue;
    }
    for (const entry of entries) {
      if (entry.name === 'node_modules' || entry.name === '.git' || entry.name === 'lib') continue;
      const full = path.join(dir, entry.name);
      if (entry.isDirectory()) {
        stack.push(full);
      } else if (/\.(tsx?|jsx?)$/i.test(entry.name)) {
        try {
          const text = fs.readFileSync(full, 'utf8');
          if (webglRe.test(text)) return true;
        } catch {
          // Ignore unreadable file
        }
      }
    }
  }
  return false;
}

function runCommand(cmd, args, cwd, onChunk) {
  return new Promise((resolve) => {
    const proc = spawn(cmd, args, { cwd, stdio: ['ignore', 'pipe', 'pipe'] });
    if (onChunk) {
      proc.stdout.on('data', (d) => onChunk(d.toString('utf8')));
      proc.stderr.on('data', (d) => onChunk(d.toString('utf8')));
    }
    proc.on('close', (code) => resolve(code ?? 1));
    proc.on('error', () => resolve(1));
  });
}

async function main() {
  const cliArgs = process.argv.slice(2);
  const entry = cliArgs[0] && !cliArgs[0].startsWith('-') ? cliArgs[0] : 'src/index.ts';
  const comp = cliArgs[1] && !cliArgs[1].startsWith('-') ? cliArgs[1] : 'Main';
  const extraFlags = cliArgs.filter((a) => a.startsWith('-'));

  fs.mkdirSync(OUT_DIR, { recursive: true });
  const uses3d = detectUsesWebGL(path.join(PROJECT_DIR, 'src'));
  const usesVideo = detectUsesVideoLayers(PROJECT_DIR);
  const hasExplicitGl = extraFlags.some((f) => f.startsWith('--gl'));
  const hasExplicitConcurrency = extraFlags.some((f) => f.startsWith('--concurrency'));
  const hasCacheSize = extraFlags.some((f) => f.startsWith('--offthreadvideo-cache-size-in-bytes'));
  const glFlag = uses3d ? 'swangle' : 'swiftshader';
  // Inside 3.5 GB containers, concurrent Chromium tabs decoding 1080p MP4 layers easily trigger cgroup OOM ("Page crashed!").
  // Default to concurrency=1 whenever video clips or WebGL are used, and concurrency=2 for pure 2D DOM scenes.
  const initialConcurrency = (uses3d || usesVideo) ? 1 : 2;

  writeProgress(45, 'RENDERING', `Bundling ${uses3d ? '3D WebGL' : '2D motion'} video...`);

  const runRemotionAttempt = async (concNum, cacheBytes) => {
    const remotionArgs = [
      'remotion',
      'render',
      entry,
      comp,
      RAW_MP4,
      '--codec=h264',
      '--pixel-format=yuv420p',
      ...(hasExplicitGl ? [] : [`--gl=${glFlag}`]),
      ...(hasExplicitConcurrency ? [] : [`--concurrency=${concNum}`]),
      ...(hasCacheSize ? [] : [`--offthreadvideo-cache-size-in-bytes=${cacheBytes}`]),
      ...extraFlags,
    ];

    let lastPct = 45;
    let lastReportAt = 0;
    const code = await runCommand('npx', remotionArgs, PROJECT_DIR, (chunk) => {
      process.stdout.write(chunk);
      const now = Date.now();
      const bundleMatch = chunk.match(/Bundling\s+(\d+)%/i);
      if (bundleMatch) {
        const bPct = Math.min(48, 45 + Math.round((Number(bundleMatch[1]) / 100) * 3));
        if (bPct > lastPct || now - lastReportAt > 2500) {
          lastPct = Math.max(lastPct, bPct);
          lastReportAt = now;
          writeProgress(lastPct, 'RENDERING', `Bundling composition (${bundleMatch[1]}%)...`);
        }
        return;
      }
      const frameMatch = chunk.match(/Rendered\s+(\d+)\s*(?:\/|of)\s*(\d+)/i);
      if (frameMatch) {
        const done = Number(frameMatch[1]);
        const total = Number(frameMatch[2]);
        if (total > 0 && done >= 0 && done <= total) {
          const pct = Math.min(83, Math.max(49, 49 + Math.round((done / total) * 34)));
          if (pct > lastPct || now - lastReportAt > 2500) {
            lastPct = Math.max(lastPct, pct);
            lastReportAt = now;
            const ratio = Math.round((done / total) * 100);
            writeProgress(lastPct, 'RENDERING', `Rendering video frames: ${done}/${total} (${ratio}%)`);
          }
        }
      }
    });
    return code;
  };

  let renderCode = await runRemotionAttempt(initialConcurrency, 536870912);
  if ((renderCode !== 0 || !fs.existsSync(RAW_MP4)) && !hasExplicitConcurrency && initialConcurrency > 1) {
    console.warn('[render-final] Render attempt failed; retrying safely with --concurrency=1 and compact cache...');
    writeProgress(49, 'RENDERING', 'Retrying render in memory-safe mode...');
    renderCode = await runRemotionAttempt(1, 268435456);
  }

  if (renderCode !== 0 || !fs.existsSync(RAW_MP4)) {
    console.error(`[render-final] remotion render failed with exit code ${renderCode}`);
    process.exit(renderCode || 1);
  }

  let shouldEnhancePost = true;
  let shouldStabilizeVolume = true;
  try {
    const reqJson = JSON.parse(fs.readFileSync('/workspace/REQUEST.json', 'utf8'));
    if (reqJson?.instructions?.enhanceMedia === false) {
      shouldEnhancePost = false;
    }
    if (reqJson?.instructions?.stabilizeVolume === false) {
      shouldStabilizeVolume = false;
    }
  } catch {
    // Default ON
  }

  writeProgress(
    84,
    'RENDERING',
    shouldEnhancePost
      ? 'Upscaling video, stabilizing volume & mastering clarity...'
      : (shouldStabilizeVolume ? 'Stabilizing audio volume (-14 LUFS)...' : 'Exporting faststart MP4 & thumbnail...')
  );

  let fastCode = 1;
  if ((shouldEnhancePost || shouldStabilizeVolume) && fs.existsSync('/usr/local/bin/enhance-media')) {
    fastCode = await runCommand(
      '/usr/local/bin/enhance-media',
      ['--post', '--input', RAW_MP4, '--output', FINAL_MP4, '--request', '/workspace/REQUEST.json'],
      PROJECT_DIR,
      (chunk) => process.stdout.write(chunk)
    );
  } else {
    fastCode = await runCommand(
      'ffmpeg',
      ['-y', '-i', RAW_MP4, '-c', 'copy', '-movflags', '+faststart', FINAL_MP4],
      PROJECT_DIR
    );
  }
  if (fastCode !== 0 || !fs.existsSync(FINAL_MP4)) {
    fs.renameSync(RAW_MP4, FINAL_MP4);
  } else {
    fs.rmSync(RAW_MP4, { force: true });
  }

  writeProgress(84, 'RENDERING', 'Exporting MP4 & verifying opening frames...');

  // Verify opening frame at 0.05s has visible visual contrast (diagnostic guard against blank 0-3s starts)
  let frame0Range = -1;
  await runCommand(
    'ffmpeg',
    ['-hide_banner', '-ss', '0.05', '-i', FINAL_MP4, '-frames:v', '1', '-vf', 'signalstats,metadata=mode=print', '-f', 'null', '-'],
    PROJECT_DIR,
    (chunk) => {
      const minM = chunk.match(/lavfi\.signalstats\.YMIN=(\d+(?:\.\d+)?)/);
      const maxM = chunk.match(/lavfi\.signalstats\.YMAX=(\d+(?:\.\d+)?)/);
      if (minM && maxM) {
        frame0Range = Number(maxM[1]) - Number(minM[1]);
      }
    }
  );
  if (frame0Range >= 0 && frame0Range < 8) {
    console.warn(`[render-final] WARNING: Opening frame (t=0.05s) has low visual variance (luma spread=${frame0Range}).`);
  }

  if (!fs.existsSync(THUMB_JPG) || fs.statSync(THUMB_JPG).size < 256) {
    await runCommand(
      'ffmpeg',
      ['-y', '-ss', '0.05', '-i', FINAL_MP4, '-vf', 'thumbnail=24', '-frames:v', '1', '-q:v', '2', THUMB_JPG],
      PROJECT_DIR
    );
    if (!fs.existsSync(THUMB_JPG) || fs.statSync(THUMB_JPG).size < 256) {
      await runCommand(
        'ffmpeg',
        ['-y', '-ss', '00:00:01', '-i', FINAL_MP4, '-frames:v', '1', '-q:v', '2', THUMB_JPG],
        PROJECT_DIR
      );
    }
  }

  await runCommand(
    'ffprobe',
    ['-v', 'quiet', '-print_format', 'json', '-show_format', '-show_streams', FINAL_MP4],
    PROJECT_DIR,
    (chunk) => {
      try {
        fs.appendFileSync(PROBE_JSON, chunk);
      } catch {
        // Non-fatal
      }
    }
  );

  console.log(`[render-final] Completed ${FINAL_MP4}`);
}

main().catch((err) => {
  console.error('[render-final] Fatal error:', err?.message || err);
  process.exit(1);
});

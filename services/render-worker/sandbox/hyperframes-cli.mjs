#!/usr/bin/env node
/**
 * Standalone HyperFrames CLI for Trimqa sandbox CLI agents.
 * Generates high-contrast vector SVG motion graphic cards and FFmpeg kinetic overlay filter strings.
 *
 * Usage:
 *   hyperframe-render --template hormozi-counter --title "Revenue" --metric-value "10X" --out-dir /workspace/project/public/cards --start 2.0 --duration 3.5
 */
import { execFileSync } from 'node:child_process';
import crypto from 'node:crypto';
import fs from 'node:fs';
import { createRequire } from 'node:module';
import path from 'node:path';

const require = createRequire(import.meta.url);

export const HYPERFRAMES_TEMPLATES = [
  'explainer-card',
  'metric-counter',
  'vox-explainer',
  'hormozi-counter',
  'saas-callout',
  'quote-reveal',
  'split-comparison',
];

function escapeXml(str) {
  return String(str || '')
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&apos;');
}

export function buildHyperFramesSvg(templateId, props = {}) {
  const accent = props.accentColor || '#EA580C';
  const title = escapeXml(props.title || 'Key Takeaway');
  const subtitle = escapeXml(props.subtitle || '');
  const metricValue = escapeXml(props.metricValue || '10X');
  const metricLabel = escapeXml(props.metricLabel || 'Performance Increase');
  const tag = escapeXml(props.tag || 'INSIGHT');

  switch (templateId) {
    case 'metric-counter':
    case 'hormozi-counter': {
      const width = 720;
      const height = 300;
      const svg = `<svg width="${width}" height="${height}" viewBox="0 0 ${width} ${height}" fill="none" xmlns="http://www.w3.org/2000/svg">
  <defs>
    <linearGradient id="metricGrad" x1="0" y1="0" x2="1" y2="0">
      <stop offset="0%" stop-color="#FACC15"/>
      <stop offset="100%" stop-color="#F59E0B"/>
    </linearGradient>
  </defs>
  <rect x="16" y="16" width="${width - 32}" height="${height - 32}" rx="28" fill="#090D16" fill-opacity="0.95" stroke="#FACC15" stroke-width="4"/>
  <rect x="44" y="44" width="160" height="34" rx="17" fill="#FACC15" fill-opacity="0.2"/>
  <text x="124" y="66" fill="#FACC15" font-family="Inter, sans-serif" font-size="16" font-weight="900" text-anchor="middle" letter-spacing="2">${tag.toUpperCase()}</text>
  <text x="44" y="180" fill="url(#metricGrad)" font-family="Inter, sans-serif" font-size="92" font-weight="900">${metricValue}</text>
  <text x="44" y="235" fill="#FFFFFF" font-family="Inter, sans-serif" font-size="26" font-weight="800">${title}</text>
  <text x="44" y="265" fill="#94A3B8" font-family="Inter, sans-serif" font-size="18" font-weight="600">${metricLabel}</text>
</svg>`;
      return { svg, width, height, defaultYOffset: 160 };
    }

    case 'explainer-card':
    case 'vox-explainer': {
      const width = 860;
      const height = 260;
      const svg = `<svg width="${width}" height="${height}" viewBox="0 0 ${width} ${height}" fill="none" xmlns="http://www.w3.org/2000/svg">
  <rect x="20" y="20" width="${width - 40}" height="${height - 40}" rx="24" fill="#0B0F17" fill-opacity="0.96" stroke="${accent}" stroke-width="2.5"/>
  <rect x="20" y="20" width="12" height="${height - 40}" rx="6" fill="${accent}"/>
  <rect x="56" y="48" width="150" height="30" rx="6" fill="${accent}" fill-opacity="0.24"/>
  <text x="131" y="68" fill="${accent}" font-family="Inter, sans-serif" font-size="14" font-weight="800" text-anchor="middle">${tag.toUpperCase()}</text>
  <text x="56" y="128" fill="#F8FAFC" font-family="Inter, sans-serif" font-size="34" font-weight="800">${title}</text>
  ${subtitle ? `<text x="56" y="172" fill="#94A3B8" font-family="Inter, sans-serif" font-size="20" font-weight="500">${subtitle}</text>` : ''}
  <circle cx="68" cy="${height - 56}" r="6" fill="${accent}"/>
  <text x="84" y="${height - 51}" fill="#64748B" font-family="Inter, sans-serif" font-size="14" font-weight="600">TRIMQA VERIFIED</text>
</svg>`;
      return { svg, width, height, defaultYOffset: 140 };
    }

    case 'saas-callout': {
      const width = 680;
      const height = 190;
      const svg = `<svg width="${width}" height="${height}" viewBox="0 0 ${width} ${height}" fill="none" xmlns="http://www.w3.org/2000/svg">
  <rect x="12" y="12" width="${width - 24}" height="${height - 24}" rx="22" fill="#FFFFFF" stroke="${accent}" stroke-width="2.5"/>
  <circle cx="56" cy="${height / 2}" r="24" fill="${accent}" fill-opacity="0.16"/>
  <path d="M46 ${height / 2}L53 ${height / 2 + 7}L66 ${height / 2 - 6}" stroke="${accent}" stroke-width="3.5" stroke-linecap="round" stroke-linejoin="round"/>
  <text x="96" y="${height / 2 - 4}" fill="#18181B" font-family="Inter, sans-serif" font-size="26" font-weight="800">${title}</text>
  <text x="96" y="${height / 2 + 26}" fill="#52525B" font-family="Inter, sans-serif" font-size="17" font-weight="500">${subtitle || 'Automated Workflow Step'}</text>
</svg>`;
      return { svg, width, height, defaultYOffset: 120 };
    }

    case 'quote-reveal': {
      const width = 800;
      const height = 220;
      const svg = `<svg width="${width}" height="${height}" viewBox="0 0 ${width} ${height}" fill="none" xmlns="http://www.w3.org/2000/svg">
  <rect x="16" y="16" width="${width - 32}" height="${height - 32}" rx="24" fill="#0A0F1D" fill-opacity="0.95" stroke="#475569" stroke-width="2"/>
  <text x="48" y="80" fill="${accent}" font-family="Georgia, serif" font-size="68" font-weight="900" fill-opacity="0.55">“</text>
  <text x="96" y="78" fill="#F1F5F9" font-family="Inter, sans-serif" font-size="28" font-weight="700">${title}</text>
  ${subtitle ? `<text x="96" y="120" fill="#CBD5E1" font-family="Inter, sans-serif" font-size="20" font-weight="500">${subtitle}</text>` : ''}
  <text x="96" y="165" fill="${accent}" font-family="Inter, sans-serif" font-size="16" font-weight="700">— ${tag}</text>
</svg>`;
      return { svg, width, height, defaultYOffset: 150 };
    }

    case 'split-comparison':
    default: {
      const width = 820;
      const height = 240;
      const svg = `<svg width="${width}" height="${height}" viewBox="0 0 ${width} ${height}" fill="none" xmlns="http://www.w3.org/2000/svg">
  <rect x="16" y="16" width="${width - 32}" height="${height - 32}" rx="24" fill="#0B1120" fill-opacity="0.96" stroke="#334155" stroke-width="2"/>
  <rect x="36" y="36" width="350" height="${height - 72}" rx="16" fill="#1E293B" fill-opacity="0.7"/>
  <text x="56" y="76" fill="#EF4444" font-family="Inter, sans-serif" font-size="16" font-weight="800">THE OLD WAY</text>
  <text x="56" y="116" fill="#94A3B8" font-family="Inter, sans-serif" font-size="20" font-weight="600">${subtitle || 'Slow manual workflow'}</text>
  <rect x="424" y="36" width="360" height="${height - 72}" rx="16" fill="#059669" fill-opacity="0.2" stroke="#10B981" stroke-width="2"/>
  <text x="444" y="76" fill="#10B981" font-family="Inter, sans-serif" font-size="16" font-weight="800">THE NEW WAY</text>
  <text x="444" y="116" fill="#ECFDF5" font-family="Inter, sans-serif" font-size="20" font-weight="700">${title}</text>
</svg>`;
      return { svg, width, height, defaultYOffset: 140 };
    }
  }
}

function buildOverlayFilter(mediaPath, cardId, xExpr, yExpr, timelineStartSec, endSec) {
  const normalizedPath = mediaPath.replace(/\\/g, '/').replace(/:/g, '\\:');
  return `movie='${normalizedPath}'[card_${cardId}];[in][card_${cardId}]overlay=x='${xExpr}':y='${yExpr}':enable='between(t,${timelineStartSec},${endSec})'[out]`;
}

function tryRsvgConvertSync(svgPath, pngPath) {
  try {
    execFileSync('rsvg-convert', ['-o', pngPath, svgPath], { stdio: 'ignore', timeout: 10000 });
    return fs.existsSync(pngPath) && fs.statSync(pngPath).size > 0;
  } catch {
    return false;
  }
}

async function rasterizeSvgToPngAsync(svgText, width, height, svgPath, pngPath) {
  if (fs.existsSync(pngPath) && fs.statSync(pngPath).size > 0) return true;
  if (tryRsvgConvertSync(svgPath, pngPath)) return true;

  // Fallback 1: Headless Chromium via Playwright (preinstalled in sandbox /opt/carousel-tools)
  try {
    let chromium;
    try {
      ({ chromium } = require('playwright-core'));
    } catch {
      ({ chromium } = require('/opt/carousel-tools/node_modules/playwright-core'));
    }
    const browser = await chromium.launch({
      executablePath: process.env.CHROME_PATH || '/usr/bin/chromium',
      headless: true,
      args: ['--no-sandbox', '--disable-setuid-sandbox', '--disable-dev-shm-usage'],
    });
    try {
      const page = await browser.newPage({ viewport: { width, height } });
      await page.setContent(
        `<!doctype html><html><body style="margin:0;background:transparent;">${svgText}</body></html>`,
        { waitUntil: 'load' }
      );
      await page.screenshot({ path: pngPath, omitBackground: true });
      if (fs.existsSync(pngPath) && fs.statSync(pngPath).size > 0) return true;
    } finally {
      await browser.close();
    }
  } catch {
    // Ignore when playwright-core/chromium isn't installed locally
  }

  // Fallback 2: @napi-rs/canvas (available in monorepo root / backend)
  for (const modPath of ['@napi-rs/canvas', path.resolve(process.cwd(), 'node_modules/@napi-rs/canvas')]) {
    try {
      const { createCanvas, loadImage } = await import(modPath.startsWith('@') ? modPath : `file://${modPath.replace(/\\/g, '/')}/index.js`);
      const img = await loadImage(Buffer.from(svgText, 'utf8'));
      const canvas = createCanvas(width, height);
      canvas.getContext('2d').drawImage(img, 0, 0, width, height);
      fs.writeFileSync(pngPath, canvas.toBuffer('image/png'));
      if (fs.existsSync(pngPath) && fs.statSync(pngPath).size > 0) return true;
    } catch {
      // Try next resolver path
    }
  }
  return false;
}

export function generateHyperFrameCard(opts) {
  const outDir = path.resolve(opts.outDir || '/workspace/project/public/cards');
  fs.mkdirSync(outDir, { recursive: true });
  const templateId = HYPERFRAMES_TEMPLATES.includes(opts.template)
    ? opts.template
    : 'explainer-card';
  const canvasWidth = Number(opts.canvasWidth || 1080);
  const canvasHeight = Number(opts.canvasHeight || 1920);
  const timelineStartSec = Number(opts.start || 0);
  const durationSec = Math.max(0.4, Number(opts.duration || 3));
  const position = opts.position || 'bottom';

  const built = buildHyperFramesSvg(templateId, {
    title: opts.title,
    subtitle: opts.subtitle,
    metricValue: opts.metricValue,
    metricLabel: opts.metricLabel,
    tag: opts.tag,
    accentColor: opts.accentColor,
    canvasWidth,
    canvasHeight,
  });

  const cardId = crypto.randomUUID().slice(0, 8);
  const fileName = `hyperframe_${templateId}_${cardId}.svg`;
  const svgPath = path.join(outDir, fileName);
  const pngFileName = `hyperframe_${templateId}_${cardId}.png`;
  const pngPath = path.join(outDir, pngFileName);
  fs.writeFileSync(svgPath, built.svg, 'utf8');
  const hasPng = tryRsvgConvertSync(svgPath, pngPath);

  const endSec = timelineStartSec + durationSec;
  let xExpr = '(W-w)/2';
  let targetY = canvasHeight - built.height - built.defaultYOffset;
  if (position === 'center') {
    targetY = Math.round((canvasHeight - built.height) / 2);
  } else if (position === 'top_right') {
    xExpr = 'W-w-40';
    targetY = 120;
  } else if (position === 'bottom_left') {
    xExpr = '40';
    targetY = canvasHeight - built.height - 140;
  }
  const yExpr = `if(lte(t,${timelineStartSec}+0.25), ${targetY}+60*(1-(t-${timelineStartSec})/0.25), ${targetY})`;
  const filterComplexString = buildOverlayFilter(
    hasPng ? pngPath : svgPath,
    cardId,
    xExpr,
    yExpr,
    timelineStartSec,
    endSec
  );

  return {
    templateId,
    svgPath,
    pngPath: hasPng ? pngPath : null,
    fileName,
    width: built.width,
    height: built.height,
    timelineStartSec,
    durationSec,
    filterComplexString,
    _meta: { cardId, xExpr, yExpr, endSec, svgText: built.svg, candidatePngPath: pngPath },
  };
}

export async function generateHyperFrameCardWithPng(opts) {
  const card = generateHyperFrameCard(opts);
  const meta = card._meta;
  delete card._meta;
  if (!card.pngPath && meta) {
    const ok = await rasterizeSvgToPngAsync(
      meta.svgText,
      card.width,
      card.height,
      card.svgPath,
      meta.candidatePngPath
    );
    if (ok) {
      card.pngPath = meta.candidatePngPath;
      card.filterComplexString = buildOverlayFilter(
        meta.candidatePngPath,
        meta.cardId,
        meta.xExpr,
        meta.yExpr,
        card.timelineStartSec,
        meta.endSec
      );
    }
  }
  return card;
}

function argVal(args, name, fallback = '') {
  const idx = args.indexOf(`--${name}`);
  return idx !== -1 && args[idx + 1] ? args[idx + 1] : fallback;
}

if (import.meta.url === `file://${process.argv[1]}` || process.argv[1]?.endsWith('hyperframes-cli.mjs')) {
  const args = process.argv.slice(2);
  if (args.includes('--help')) {
    console.log('Usage: hyperframe-render --template <id> --title <text> [--subtitle <text>] [--metric-value <val>] [--tag <tag>] [--accent <#hex>] [--out-dir <dir>] [--start <sec>] [--duration <sec>] [--position bottom|center|top_right|bottom_left]');
    process.exit(0);
  }
  const result = await generateHyperFrameCardWithPng({
    template: argVal(args, 'template', 'explainer-card'),
    title: argVal(args, 'title', 'Key Takeaway'),
    subtitle: argVal(args, 'subtitle', ''),
    metricValue: argVal(args, 'metric-value', '10X'),
    metricLabel: argVal(args, 'metric-label', 'Impact'),
    tag: argVal(args, 'tag', 'INSIGHT'),
    accentColor: argVal(args, 'accent', '#EA580C'),
    outDir: argVal(args, 'out-dir', '/workspace/project/public/cards'),
    start: Number(argVal(args, 'start', '0')),
    duration: Number(argVal(args, 'duration', '3')),
    position: argVal(args, 'position', 'bottom'),
    canvasWidth: Number(argVal(args, 'canvas-width', '1080')),
    canvasHeight: Number(argVal(args, 'canvas-height', '1920')),
  });
  console.log(JSON.stringify(result, null, 2));
}

/**
 * Renders 20 genuine 1080x1920 H.264/AAC MP4 videos (one per Pro 2D Template)
 * + 4x4 visual contact sheets using @workspace/video-contracts schemas & math,
 * @napi-rs/canvas Skia 2D rendering, procedural 48kHz WAV music+SFX synthesis,
 * and FFmpeg encoding.
 *
 * Usage:
 *   npx tsx scripts/render-20-template-videos.mjs
 *   npx tsx scripts/render-20-template-videos.mjs --filter=obsidian_minimal,warm_cream_editorial
 */

import fs from "node:fs";
import path from "node:path";
import { spawn, execFileSync } from "node:child_process";
import assert from "node:assert/strict";
import { createRequire } from "node:module";
import { fileURLToPath } from "node:url";

import {
  PRO_2D_TEMPLATES,
  buildTemplateShowcaseScenes,
} from "../packages/video-contracts/src/pro-templates.ts";
import {
  evalEasing2D,
  evalNodePose2D,
  Scene2DSchema,
} from "../packages/video-contracts/src/scene2d.schema.ts";

const require = createRequire(import.meta.url);
const { createCanvas, GlobalFonts, Path2D } = require("@napi-rs/canvas");
const sharp = require("sharp");

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const ROOT = path.resolve(__dirname, "..");
const OUT_DIR = path.join(ROOT, "apps/frontend/build/rendered-20-templates");

const FFMPEG_BIN =
  process.env.FFMPEG_PATH ||
  (fs.existsSync("C:\\Users\\saavi\\AppData\\Local\\Microsoft\\WinGet\\Links\\ffmpeg.exe")
    ? "C:\\Users\\saavi\\AppData\\Local\\Microsoft\\WinGet\\Links\\ffmpeg.exe"
    : "ffmpeg");

const FFPROBE_BIN =
  process.env.FFPROBE_PATH ||
  (fs.existsSync("C:\\Users\\saavi\\AppData\\Local\\Microsoft\\WinGet\\Links\\ffprobe.exe")
    ? "C:\\Users\\saavi\\AppData\\Local\\Microsoft\\WinGet\\Links\\ffprobe.exe"
    : "ffprobe");

const W = 1080;
const H = 1920;
const FPS = 24;
const DURATION_MS = 12000;
const TOTAL_FRAMES = Math.round((DURATION_MS / 1000) * FPS); // 288 frames per video

// Register crisp Windows system fonts mapped to our template typography names
function registerFonts() {
  const candidates = [
    ["C:\\Windows\\Fonts\\segoeuib.ttf", "Inter"],
    ["C:\\Windows\\Fonts\\segoeui.ttf", "Inter"],
    ["C:\\Windows\\Fonts\\segoeuib.ttf", "Plus Jakarta Sans"],
    ["C:\\Windows\\Fonts\\segoeuib.ttf", "DM Sans"],
    ["C:\\Windows\\Fonts\\segoeuib.ttf", "Manrope"],
    ["C:\\Windows\\Fonts\\segoeuib.ttf", "Sora"],
    ["C:\\Windows\\Fonts\\segoeuib.ttf", "Newsreader"],
    ["C:\\Windows\\Fonts\\georgia.ttf", "Playfair Display"],
    ["C:\\Windows\\Fonts\\georgiab.ttf", "Playfair Display"],
    ["C:\\Windows\\Fonts\\georgia.ttf", "Georgia"],
    ["C:\\Windows\\Fonts\\consolab.ttf", "JetBrains Mono"],
    ["C:\\Windows\\Fonts\\ariblk.ttf", "Archivo Black"],
  ];
  for (const [fontPath, family] of candidates) {
    if (fs.existsSync(fontPath)) {
      try {
        GlobalFonts.registerFromPath(fontPath, family);
      } catch {
        // Ignore duplicate registrations
      }
    }
  }
}

// 20 distinct, compelling real creator scripts tailored to each template's personality
const TEMPLATE_SCRIPTS = {
  obsidian_minimal: {
    title: "Latency Killers",
    hook: "Why 90% of AI apps feel slow before token #1",
    metricValue: "42ms",
    metricLabel: "Cold-Start P95 After Local Cache",
    bullets: [
      "Pre-warm model weights off the UI thread",
      "Stream partial tokens into deterministic state",
      "Zero blocking spinners on main render loop",
    ],
    ctaText: "obsidian-perf-audit.dev",
    captions: [
      "Why ninety percent of AI apps feel slow",
      "Cold start drops to forty two milliseconds",
      "Pre warm weights and stream tokens cleanly",
      "Ship Linear speed interactions everywhere",
    ],
  },
  warm_cream_editorial: {
    title: "Retention Loops",
    hook: "The 3-second visual reset top essays use",
    metricValue: "3.4x",
    metricLabel: "Avg Completion Lift Across 180 Reels",
    bullets: [
      "Open on a high-contrast thesis card",
      "Reveal one metric per rhythm change",
      "Lock pacing with soft Rhodes transients",
    ],
    ctaText: "editorial-playbook.studio",
    captions: [
      "The three second reset behind top video essays",
      "Completion jumps three point four x immediately",
      "Match card reveals to every vocal breath",
      "Draft yours today inside 180 Social Studio",
    ],
  },
  swiss_mono_print: {
    title: "Grid Discipline",
    hook: "Swiss typography rules that sell high-ticket offers",
    metricValue: "98%",
    metricLabel: "Visual Hierarchy Clarity Index",
    bullets: [
      "Restrict every frame to two neutral tones",
      "Anchor one razor accent on the key datum",
      "Align margins rigidly to an eight-unit grid",
    ],
    ctaText: "swiss-grid-index.org",
    captions: [
      "Why Swiss print grids command instant authority",
      "Ninety eight percent clarity without clutter",
      "Two neutrals plus one aviation red focal point",
      "Design fewer elements with sharper intent",
    ],
  },
  notion_linen: {
    title: "Operating Docs",
    hook: "Turn weekly team notes into daily distribution",
    metricValue: "14h",
    metricLabel: "Weekly Editing Time Reclaimed",
    bullets: [
      "Convert structured bullet docs into scenes",
      "Auto-time voiceover sentences cleanly",
      "Publish native cuts straight from notes",
    ],
    ctaText: "workspace.notion.site/ops",
    captions: [
      "Turn quiet founder docs into viral explainer reels",
      "Reclaim fourteen editing hours every single week",
      "Structured checklists convert straight into motion",
      "Calm typography keeps senior buyers reading",
    ],
  },
  apple_keynote_clean: {
    title: "Hardware Launch",
    hook: "One hero stat beats ten feature slides",
    metricValue: "2.8x",
    metricLabel: "Recall Score On Single-Metric Slides",
    bullets: [
      "Lead with pure space around one claim",
      "Animate curved arcs strictly on spring physics",
      "End on an unmistakable wordmark lockup",
    ],
    ctaText: "keynote.studio/spec",
    captions: [
      "One hero number beats ten crowded feature slides",
      "Recall scores nearly triple with pure whitespace",
      "Spring easing gives UI weight without noise",
      "Let the product breathe inside every frame",
    ],
  },
  stripe_slate_precision: {
    title: "Checkout Lift",
    hook: "How sub-second billing flows cut drop-off in half",
    metricValue: "$4.2M",
    metricLabel: "Recovered ARR Across Mobile Funnels",
    bullets: [
      "Eliminate redundant form friction before pay",
      "Show prorated daily sliders above the fold",
      "Confirm cryptographic webhooks under 300ms",
    ],
    ctaText: "docs.stripe-precision.io",
    captions: [
      "Sub second mobile billing cuts checkout drop off",
      "Four point two million in recovered revenue",
      "Clear daily sliders remove pricing ambiguity",
      "Built for precision developer storytelling",
    ],
  },
  ivory_explainer_pro: {
    title: "Media Economics",
    hook: "Why short documentaries win algorithmic reach now",
    metricValue: "74%",
    metricLabel: "Viewer Share Rate On Data Explainers",
    bullets: [
      "Frame complex policy as human stakes",
      "Animate source citations live on screen",
      "Pair highlight markers with spoken emphasis",
    ],
    ctaText: "ivory-explainers.tv",
    captions: [
      "Why crisp data documentaries outperform hype clips",
      "Seventy four percent higher organic shares",
      "Highlight exact proof lines as you speak them",
      "Story clarity always compounds over noise",
    ],
  },
  nordic_frosted_glass: {
    title: "Deep Focus OS",
    hook: "Designing interfaces that never exhaust attention",
    metricValue: "62m",
    metricLabel: "Continuous Flow Session Median",
    bullets: [
      "Replace jagged alerts with calm tonal cards",
      "Use teal progress arcs for gentle feedback",
      "Protect generous vertical breathing margins",
    ],
    ctaText: "nordic-calm-ui.design",
    captions: [
      "Software should calm the nervous system first",
      "Median flow climbs past sixty two minutes",
      "Frosted tiles and teal rings guide focus gently",
      "Zero visual shouting inside your studio workflow",
    ],
  },
  midnight_monograph: {
    title: "Infra Telemetry",
    hook: "Reading real latency percentiles beats averages",
    metricValue: "99.98%",
    metricLabel: "Spot Cluster Uptime Verified Live",
    bullets: [
      "Track P99 tail spikes instead of mean CPU",
      "Isolate vector rendering off main UI thread",
      "Verify live health before promoting releases",
    ],
    ctaText: "monograph.cloud/status",
    captions: [
      "Average latency hides what your real users feel",
      "Ninety nine point nine eight verified uptime",
      "Inspect P99 tail traces frame by frame",
      "Precision telemetry belongs in your reels too",
    ],
  },
  bold_contrast_pro: {
    title: "Offer Math",
    hook: "Nobody buys features when risk feels high",
    metricValue: "5.1x",
    metricLabel: "Landing Conversion After Guarantee",
    bullets: [
      "Name the exact bottleneck in 6 crisp words",
      "Quantify the downside reversal visibly",
      "Deliver proof inside the first ten seconds",
    ],
    ctaText: "offer-leverage-100m.co",
    captions: [
      "Nobody pays for features when risk feels blurry",
      "Five point one x conversion with clear proof",
      "Contrast amber key numbers against matte black",
      "Simple direct promises close fast on mobile",
    ],
  },
  architect_blueprint: {
    title: "Edge Pipeline",
    hook: "How local NPU video graphs compose in 4GB RAM",
    metricValue: "60fps",
    metricLabel: "Deterministic Canvas Overlay Throughput",
    bullets: [
      "Unload LLM context before Media3 starts",
      "Pre-allocate native paint & vector caches",
      "Compile JSON scene graphs directly on GPU",
    ],
    ctaText: "arch-blueprint.eng",
    captions: [
      "How edge video engines stay smooth at sixty fps",
      "Unload heavy LLM buffers before export starts",
      "Pre allocated GPU overlays eliminate frame drops",
      "Full free hand 2D synthesis directly on phone",
    ],
  },
  financier_wsj_serif: {
    title: "Capital Cycles",
    hook: "Why cash-flow efficiency returned to center stage",
    metricValue: "28%",
    metricLabel: "EBITDA Margin Lead In Lean Teams",
    bullets: [
      "Replace paid acquisition burn with organic IP",
      "Measure payback window inside ninety days",
      "Compound proprietary studio media assets",
    ],
    ctaText: "capital-digest.press",
    captions: [
      "Cash flow discipline now leads private valuations",
      "Lean creative teams run twenty eight percent margins",
      "Serif restraint signals enduring market judgment",
      "Brief executive audiences without clickbait clutter",
    ],
  },
  saas_demo_split: {
    title: "Live Product Tour",
    hook: "Show the live workflow click within 2 seconds",
    metricValue: "4.6x",
    metricLabel: "Trial Signup Lift With UI Walkthroughs",
    bullets: [
      "Keep UI demo sharp in upper 45% panel",
      "Animate cursor & KPI bars in lockstep",
      "Pair voiceover pacing with crisp click SFX",
    ],
    ctaText: "app.180workspace.com",
    captions: [
      "Show your real product flow inside two seconds",
      "Demo reels boost trial signups four point six x",
      "Clean split panels pair live clicks with context",
      "Ship polished product launches from one prompt",
    ],
  },
  podcast_waveform_mono: {
    title: "Studio Audio",
    hook: "Great clips sound expensive before eyes engage",
    metricValue: "-14dB",
    metricLabel: "Broadcast Loudness With Clean Ducking",
    bullets: [
      "High-pass mud below eighty hertz cleanly",
      "Duck music bed nine dB under vocal syllables",
      "Animate waveform bars tightly to amplitude",
    ],
    ctaText: "podcast-mono.fm",
    captions: [
      "Great video clips sound expensive before eyes lock",
      "Broadcast minus fourteen loudness with auto ducking",
      "Clean waveforms anchor long audio insights cleanly",
      "Built in tactile chimes seal every episode clip",
    ],
  },
  docu_chapter_noir: {
    title: "Chapter Marks",
    hook: "Long stories need clean visual breathing beats",
    metricValue: "4 Acts",
    metricLabel: "Ideal Short-Film Narrative Pacing",
    bullets: [
      "Open Act I with cold tension & single number",
      "Bridge Act II insights using monochrome rules",
      "Resolve Act III cleanly over warm grain cards",
    ],
    ctaText: "noir-chapters.film",
    captions: [
      "Even short reels gain weight from chapter acts",
      "Four clean acts build genuine cinematic tension",
      "Sparse serif subtitles preserve dark studio mood",
      "Every pause becomes deliberate storytelling craft",
    ],
  },
  clean_clinical_lab: {
    title: "Protocol Proof",
    hook: "Present trial numbers with zero exaggeration",
    metricValue: "+37%",
    metricLabel: "Double-Blind Biomarker Adherence",
    bullets: [
      "Cite dosage and window beside every claim",
      "Plot longitudinal deltas on clean gridlines",
      "Maintain cool clinical contrast everywhere",
    ],
    ctaText: "lab-protocol.med",
    captions: [
      "Present scientific proof with zero noisy hype",
      "Thirty seven percent higher protocol adherence",
      "Crisp blue gridlines build instant clinical trust",
      "Educate audiences using clean verifiable charts",
    ],
  },
  luxury_champagne_edit: {
    title: "Quiet Craft",
    hook: "Luxury whispers through generous margins",
    metricValue: "1.9s",
    metricLabel: "Slower Dwell Time Per Minimal Title",
    bullets: [
      "Double line spacing on timeless serif heads",
      "Limit gold highlights to delicate borders",
      "Fade typography softly on eased curves",
    ],
    ctaText: "maison-atelier.co",
    captions: [
      "Quiet craft communicates more than loud banners",
      "Minimal serif titles lengthen viewer dwell time",
      "Muted gold rules frame every frame with poise",
      "Refined storytelling for modern luxury brands",
    ],
  },
  founder_memo_notes: {
    title: "Day Zero Notes",
    hook: "Raw founder lessons travel furthest unscripted",
    metricValue: "100%",
    metricLabel: "Authentic First-Person Retention Fit",
    bullets: [
      "Share one concrete mistake from this week",
      "Draw simple handwritten-feel action checks",
      "Close with what changes tomorrow morning",
    ],
    ctaText: "founders-memo.note",
    captions: [
      "Real founder notes travel further than ad polish",
      "Concrete weekly lessons keep builders subscribed",
      "Warm paper ruled cards mirror honest notebooks",
      "Turn raw thoughts into clean reels in seconds",
    ],
  },
  split_comparison_pro: {
    title: "Before vs After",
    hook: "Side-by-side deltas make value self-evident",
    metricValue: "-68%",
    metricLabel: "Render Cycle Drop With Local Graph",
    bullets: [
      "Anchor neutral legacy state on muted gray",
      "Pop winning path clearly in clean emerald",
      "Animate percentage delta badge last",
    ],
    ctaText: "delta-benchmark.pro",
    captions: [
      "Side by side comparisons remove buyer doubt fast",
      "Render cycle time drops sixty eight percent live",
      "Neutral legacy contrast makes green wins obvious",
      "Every claim backed by crisp visual math",
    ],
  },
  kinetic_diagram_flow: {
    title: "System Flow",
    hook: "Complex pipelines click when nodes light up",
    metricValue: "4 Steps",
    metricLabel: "Prompt To 1080p MP4 Local Graph",
    bullets: [
      "Prompt enters deterministic schema router",
      "Voice and SFX synthesize simultaneously",
      "GPU Scene2DOverlay paints at frame sync",
    ],
    ctaText: "kinetic-flow.systems",
    captions: [
      "Complex architectures click when nodes animate",
      "Four clean steps from user prompt to MP4",
      "Voiceover curves and vectors fire in lockstep",
      "Direct any 2D explainer scene with full freedom",
    ],
  },
};

function parseCssColor(raw) {
  if (!raw || typeof raw !== "string") return null;
  const s = raw.trim();
  if (s.startsWith("#")) {
    const h = s.slice(1);
    if (h.length === 6) {
      const n = Number.parseInt(h, 16);
      return { r: (n >> 16) & 255, g: (n >> 8) & 255, b: n & 255, a: 1 };
    }
    if (h.length === 8) {
      const r = Number.parseInt(h.slice(0, 2), 16);
      const g = Number.parseInt(h.slice(2, 4), 16);
      const b = Number.parseInt(h.slice(4, 6), 16);
      const a = Number.parseInt(h.slice(6, 8), 16) / 255;
      return { r, g, b, a };
    }
  }
  const m = s.match(/^rgba?\(([^)]+)\)$/i);
  if (m) {
    const p = m[1].split(",").map((v) => Number.parseFloat(v.trim()));
    if (p.length >= 3) {
      return {
        r: Math.max(0, Math.min(255, Math.round(p[0]))),
        g: Math.max(0, Math.min(255, Math.round(p[1]))),
        b: Math.max(0, Math.min(255, Math.round(p[2]))),
        a: p.length >= 4 && !Number.isNaN(p[3]) ? Math.max(0, Math.min(1, p[3])) : 1,
      };
    }
  }
  return null;
}

function rgbaStr(raw, mulAlpha = 1) {
  const c = parseCssColor(raw);
  if (!c) return `rgba(255,255,255,${mulAlpha})`;
  return `rgba(${c.r},${c.g},${c.b},${(c.a * mulAlpha).toFixed(4)})`;
}

function relativeLuminance({ r, g, b }) {
  const conv = (v) => {
    const s = v / 255;
    return s <= 0.03928 ? s / 12.92 : Math.pow((s + 0.055) / 1.055, 2.4);
  };
  return 0.2126 * conv(r) + 0.7152 * conv(g) + 0.0722 * conv(b);
}

function contrastRatio(hexA, hexB) {
  const a = parseCssColor(hexA);
  const b = parseCssColor(hexB);
  if (!a || !b) return 21;
  const la = relativeLuminance(a);
  const lb = relativeLuminance(b);
  return (Math.max(la, lb) + 0.05) / (Math.min(la, lb) + 0.05);
}

function fontSpec(weight, px, family) {
  const cleanFam = family && family.length > 0 ? `"${family}", sans-serif` : `"Inter", sans-serif`;
  return `${weight} ${Math.round(px)}px ${cleanFam}`;
}

function wrapTextLines(ctx, text, maxW) {
  const words = text.split(/\s+/).filter(Boolean);
  const lines = [];
  let cur = "";
  for (const w of words) {
    const probe = cur ? `${cur} ${w}` : w;
    if (ctx.measureText(probe).width > maxW && cur) {
      lines.push(cur);
      cur = w;
    } else {
      cur = probe;
    }
  }
  if (cur) lines.push(cur);
  return lines;
}

function drawBackdrop(ctx, scene, tpl) {
  const bd = scene.backdrop;
  const splitBottom = scene.videoSlot?.layout === "split_bottom";
  const splitTop = scene.videoSlot?.layout === "split_top";
  const splitRatio = scene.videoSlot?.splitRatio ?? 0.43;

  ctx.save();
  if (splitBottom) {
    ctx.beginPath();
    ctx.rect(0, 0, W, H * splitRatio);
    ctx.clip();
  } else if (splitTop) {
    ctx.beginPath();
    ctx.rect(0, H * splitRatio, W, H * (1 - splitRatio));
    ctx.clip();
  }

  ctx.fillStyle = bd.primaryColor;
  ctx.fillRect(0, 0, W, H);

  if (bd.mode === "linearGradient") {
    const g = ctx.createLinearGradient(0, 0, 0, H);
    g.addColorStop(0, bd.primaryColor);
    g.addColorStop(1, bd.secondaryColor || tpl.surface);
    ctx.fillStyle = g;
    ctx.fillRect(0, 0, W, H);
  } else if (bd.mode === "radialGlow") {
    const gx = (bd.glowX ?? 0.5) * W;
    const gy = (bd.glowY ?? 0.3) * H;
    const rad = Math.max(120, (bd.glowRadius ?? 0.65) * W);
    const acc = bd.accentColor || tpl.accent;
    const g = ctx.createRadialGradient(gx, gy, 0, gx, gy, rad);
    g.addColorStop(0, rgbaStr(acc, 0.16));
    g.addColorStop(0.55, rgbaStr(acc, 0.05));
    g.addColorStop(1, rgbaStr(acc, 0));
    ctx.fillStyle = g;
    ctx.fillRect(0, 0, W, H);
  } else if (bd.mode === "dotGrid") {
    const step = Math.max(24, bd.gridSpacingPx ?? 48);
    ctx.fillStyle = rgbaStr(bd.accentColor || tpl.inkMuted, Math.min(0.24, bd.gridOpacity ?? 0.14));
    for (let x = step * 0.5; x < W; x += step) {
      for (let y = step * 0.5; y < H; y += step) {
        ctx.beginPath();
        ctx.arc(x, y, 2.2, 0, Math.PI * 2);
        ctx.fill();
      }
    }
  } else if (bd.mode === "lineGrid") {
    const step = Math.max(24, bd.gridSpacingPx ?? 56);
    ctx.strokeStyle = rgbaStr(bd.accentColor || tpl.inkMuted, Math.min(0.16, bd.gridOpacity ?? 0.12));
    ctx.lineWidth = 1.2;
    ctx.beginPath();
    for (let x = step; x < W; x += step) {
      ctx.moveTo(x, 0);
      ctx.lineTo(x, H);
    }
    for (let y = step; y < H; y += step) {
      ctx.moveTo(0, y);
      ctx.lineTo(W, y);
    }
    ctx.stroke();
  }

  // Subtle ambient template watermark index top-left / top-right (non-intrusive editorial rule)
  ctx.restore();
}

function drawSplitViewportPanel(ctx, scene, tpl, tMs) {
  const layout = scene.videoSlot?.layout;
  if (!layout || layout === "none") return;

  if (layout === "fullscreen") {
    // Rich dark presenter studio stage behind floating 2D motion cards
    ctx.save();
    const g = ctx.createLinearGradient(0, 0, 0, H);
    g.addColorStop(0, "#141822");
    g.addColorStop(0.55, "#0D1018");
    g.addColorStop(1, "#07090D");
    ctx.fillStyle = g;
    ctx.fillRect(0, 0, W, H);

    // Soft studio key-light vignette & presenter frame
    const phase = (tMs % 3600) / 3600;
    const glow = ctx.createRadialGradient(W * 0.5, H * 0.26, 40, W * 0.5, H * 0.26, 460);
    glow.addColorStop(0, rgbaStr(tpl.accent, 0.22));
    glow.addColorStop(1, rgbaStr(tpl.accent, 0));
    ctx.fillStyle = glow;
    ctx.fillRect(0, 0, W, H * 0.65);

    ctx.strokeStyle = "rgba(255,255,255,0.12)";
    ctx.lineWidth = 2;
    ctx.beginPath();
    ctx.roundRect(72, 160, W - 144, 520, 32);
    ctx.stroke();

    ctx.fillStyle = rgbaStr(tpl.accent, 0.16);
    ctx.beginPath();
    ctx.arc(W / 2, 390, 96, 0, Math.PI * 2);
    ctx.fill();

    ctx.strokeStyle = tpl.accent;
    ctx.lineWidth = 4.5;
    ctx.beginPath();
    ctx.arc(W / 2, 390, 96 + Math.sin(phase * Math.PI * 2) * 6, 0, Math.PI * 2);
    ctx.stroke();

    ctx.fillStyle = "rgba(255,255,255,0.82)";
    ctx.font = fontSpec(600, 24, tpl.fontMono);
    ctx.textAlign = "center";
    ctx.textBaseline = "middle";
    ctx.fillText("STUDIO VIDEO TRACK · AUTO-FRAMED", W / 2, 560);
    ctx.restore();
    return;
  }

  if (layout !== "split_bottom") return;
  const splitY = H * (scene.videoSlot.splitRatio ?? 0.43);

  ctx.save();
  ctx.fillStyle = "#090C12";
  ctx.fillRect(0, splitY, W, H - splitY);

  const padX = 56;
  const boxTop = splitY + 42;
  const boxH = H - boxTop - 220;
  const grad = ctx.createLinearGradient(0, boxTop, W, boxTop + boxH);
  grad.addColorStop(0, "#151A25");
  grad.addColorStop(1, "#0B0E14");
  ctx.fillStyle = grad;
  ctx.beginPath();
  ctx.roundRect(padX, boxTop, W - padX * 2, boxH, 28);
  ctx.fill();
  ctx.strokeStyle = "rgba(255,255,255,0.12)";
  ctx.lineWidth = 2;
  ctx.stroke();

  const phase = (tMs % 3000) / 3000;
  ctx.fillStyle = rgbaStr(tpl.accent, 0.18);
  ctx.beginPath();
  ctx.arc(W / 2, boxTop + boxH * 0.42, 110, 0, Math.PI * 2);
  ctx.fill();

  ctx.strokeStyle = tpl.accent;
  ctx.lineWidth = 5;
  ctx.beginPath();
  ctx.arc(W / 2, boxTop + boxH * 0.42, 110 + Math.sin(phase * Math.PI * 2) * 8, 0, Math.PI * 2);
  ctx.stroke();

  ctx.fillStyle = "#FAFAFA";
  ctx.font = fontSpec(700, 30, tpl.fontDisplay);
  ctx.textAlign = "center";
  ctx.textBaseline = "middle";
  ctx.fillText("LIVE WORKFLOW CAPTURE", W / 2, boxTop + boxH * 0.72);

  ctx.fillStyle = "rgba(255,255,255,0.62)";
  ctx.font = fontSpec(500, 22, tpl.fontMono);
  ctx.fillText(`00:${String(Math.floor(tMs / 1000)).padStart(2, "0")} · 1080×1920`, W / 2, boxTop + boxH * 0.8);

  ctx.strokeStyle = scene.videoSlot.dividerColor || tpl.accent;
  ctx.lineWidth = 5;
  ctx.beginPath();
  if (scene.videoSlot.dividerWave) {
    ctx.moveTo(0, splitY);
    ctx.bezierCurveTo(W * 0.25, splitY - 18, W * 0.75, splitY + 18, W, splitY);
  } else {
    ctx.moveTo(0, splitY);
    ctx.lineTo(W, splitY);
  }
  ctx.stroke();
  ctx.restore();
}

function drawNode(ctx, node, sceneRelMs, sceneDurMs, tpl) {
  const pose = evalNodePose2D(node, sceneRelMs, sceneDurMs);
  if (!pose.visible || pose.opacity <= 0.005) return;

  const bw = node.width * W;
  const bh = node.height * H;
  const localMs = sceneRelMs - node.startMs;

  ctx.save();
  ctx.translate(pose.x * W, pose.y * H);
  ctx.rotate((pose.rotationDeg * Math.PI) / 180);
  ctx.scale(pose.scaleX, pose.scaleY);
  ctx.globalAlpha *= pose.opacity;

  switch (node.type) {
    case "card":
    case "rect": {
      const r = node.radiusPx ?? 0;
      if ((node.shadowBlurPx ?? 0) > 0 && node.shadowColor) {
        ctx.shadowBlur = node.shadowBlurPx;
        ctx.shadowColor = rgbaStr(node.shadowColor, pose.opacity);
        ctx.shadowOffsetY = 10;
      }
      if (node.fill) {
        ctx.fillStyle = rgbaStr(node.fill, 1);
        ctx.beginPath();
        ctx.roundRect(-bw / 2, -bh / 2, bw, bh, r);
        ctx.fill();
      }
      ctx.shadowBlur = 0;
      ctx.shadowOffsetY = 0;
      if (node.stroke && (node.strokeWidthPx ?? 0) > 0) {
        ctx.strokeStyle = rgbaStr(node.stroke, 1);
        ctx.lineWidth = node.strokeWidthPx;
        ctx.beginPath();
        ctx.roundRect(-bw / 2, -bh / 2, bw, bh, r);
        ctx.stroke();
      }
      break;
    }

    case "pillBadge": {
      const r = node.radiusPx ?? bh / 2;
      if (node.fill) {
        ctx.fillStyle = rgbaStr(node.fill, 1);
        ctx.beginPath();
        ctx.roundRect(-bw / 2, -bh / 2, bw, bh, r);
        ctx.fill();
      }
      if (node.stroke && (node.strokeWidthPx ?? 0) > 0) {
        ctx.strokeStyle = rgbaStr(node.stroke, 1);
        ctx.lineWidth = node.strokeWidthPx;
        ctx.beginPath();
        ctx.roundRect(-bw / 2, -bh / 2, bw, bh, r);
        ctx.stroke();
      }
      if (node.text) {
        ctx.fillStyle = rgbaStr(node.textColor || "#FFFFFF", 1);
        ctx.font = fontSpec(700, node.fontSizePx ?? 26, node.fontFamily || tpl.fontMono);
        ctx.textAlign = "center";
        ctx.textBaseline = "middle";
        ctx.fillText(node.text, 0, 1);
      }
      break;
    }

    case "circle":
    case "ring": {
      const rad = Math.min(bw, bh) / 2;
      if (node.type === "circle" && node.fill) {
        ctx.fillStyle = rgbaStr(node.fill, 1);
        ctx.beginPath();
        ctx.arc(0, 0, rad, 0, Math.PI * 2);
        ctx.fill();
      }
      if (node.stroke || node.type === "ring") {
        ctx.strokeStyle = rgbaStr(node.stroke || tpl.accent, 1);
        ctx.lineWidth = Math.max(3, node.strokeWidthPx ?? 6);
        ctx.beginPath();
        ctx.arc(0, 0, rad, 0, Math.PI * 2);
        ctx.stroke();
      }
      break;
    }

    case "arc": {
      const rad = Math.min(bw, bh) / 2;
      const sweep = ((node.sweepAngleDeg ?? 270) * pose.progress * Math.PI) / 180;
      ctx.strokeStyle = rgbaStr(node.stroke || tpl.accent, 0.16);
      ctx.lineWidth = Math.max(5, node.strokeWidthPx ?? 10);
      ctx.beginPath();
      ctx.arc(0, 0, rad, 0, Math.PI * 2);
      ctx.stroke();

      ctx.strokeStyle = rgbaStr(node.stroke || tpl.accent, 1);
      ctx.lineCap = "round";
      ctx.beginPath();
      ctx.arc(0, 0, rad, -Math.PI / 2, -Math.PI / 2 + sweep);
      ctx.stroke();
      break;
    }

    case "svgPath": {
      if (node.pathData) {
        const vbW = Math.max(1, node.viewBoxWidth ?? 100);
        const vbH = Math.max(1, node.viewBoxHeight ?? 100);
        ctx.save();
        ctx.translate(-bw / 2, -bh / 2);
        ctx.scale(bw / vbW, bh / vbH);
        const p2d = new Path2D(node.pathData);
        if (node.fill) {
          ctx.fillStyle = rgbaStr(node.fill, 1);
          ctx.fill(p2d);
        }
        if (node.stroke || (node.strokeWidthPx ?? 0) > 0) {
          const totalLen = 320;
          ctx.setLineDash([totalLen * Math.max(0.02, pose.progress), totalLen * 2]);
          ctx.strokeStyle = rgbaStr(node.stroke || tpl.accent, 1);
          ctx.lineWidth = Math.max(2, node.strokeWidthPx ?? 5);
          ctx.lineCap = "round";
          ctx.lineJoin = "round";
          ctx.stroke(p2d);
          ctx.setLineDash([]);
        }
        ctx.restore();
      }
      break;
    }

    case "text": {
      if (node.text) {
        const fs = node.fontSizePx ?? 52;
        const fw = node.fontWeight ?? 800;
        ctx.fillStyle = rgbaStr(node.textColor || tpl.ink, 1);
        ctx.font = fontSpec(fw, fs, node.fontFamily || tpl.fontDisplay);
        ctx.textAlign = node.align === "left" ? "left" : node.align === "right" ? "right" : "center";
        ctx.textBaseline = "middle";
        const lines = wrapTextLines(ctx, node.text, bw);
        const lineH = fs * 1.24;
        const totalH = lines.length * lineH;
        const startY = -totalH / 2 + lineH / 2;
        const xOff = node.align === "left" ? -bw / 2 : node.align === "right" ? bw / 2 : 0;
        for (let i = 0; i < lines.length; i++) {
          ctx.fillText(lines[i], xOff, startY + i * lineH);
        }
      }
      break;
    }

    case "typewriter": {
      const r = node.radiusPx ?? 14;
      if (node.fill) {
        ctx.fillStyle = rgbaStr(node.fill, 1);
        ctx.beginPath();
        ctx.roundRect(-bw / 2, -bh / 2, bw, bh, r);
        ctx.fill();
      }
      if (node.stroke && (node.strokeWidthPx ?? 0) > 0) {
        ctx.strokeStyle = rgbaStr(node.stroke, 1);
        ctx.lineWidth = node.strokeWidthPx;
        ctx.beginPath();
        ctx.roundRect(-bw / 2, -bh / 2, bw, bh, r);
        ctx.stroke();
      }
      const full = node.text || "";
      const typed = Math.min(full.length, Math.max(0, Math.round(full.length * pose.progress)));
      const cursor = typed < full.length && Math.floor(localMs / 260) % 2 === 0 ? "|" : "";
      ctx.fillStyle = rgbaStr(node.textColor || tpl.accent, 1);
      ctx.font = fontSpec(node.fontWeight ?? 700, node.fontSizePx ?? 30, node.fontFamily || tpl.fontMono);
      ctx.textAlign = "center";
      ctx.textBaseline = "middle";
      ctx.fillText(`${full.slice(0, typed)}${cursor}`, 0, 1);
      break;
    }

    case "counter": {
      const from = node.fromValue ?? 0;
      const to = node.toValue ?? 100;
      const cur = from + (to - from) * pose.progress;
      const dec = node.decimals ?? 0;
      const txt = `${node.prefix ?? ""}${dec > 0 ? cur.toFixed(dec) : Math.round(cur)}${node.suffix ?? ""}`;
      ctx.fillStyle = rgbaStr(node.textColor || tpl.ink, 1);
      ctx.font = fontSpec(node.fontWeight ?? 800, node.fontSizePx ?? 94, node.fontFamily || tpl.fontDisplay);
      ctx.textAlign = "center";
      ctx.textBaseline = "middle";
      ctx.fillText(txt, 0, node.subtext ? -26 : 0);
      if (node.subtext) {
        ctx.fillStyle = rgbaStr(node.accentColor || tpl.inkMuted, 1);
        ctx.font = fontSpec(600, 26, tpl.fontBody);
        ctx.fillText(node.subtext, 0, 44);
      }
      break;
    }

    case "barChart": {
      const items = node.items ?? [];
      if (items.length > 0) {
        const r = node.radiusPx ?? 20;
        if (node.fill) {
          ctx.fillStyle = rgbaStr(node.fill, 1);
          ctx.beginPath();
          ctx.roundRect(-bw / 2, -bh / 2, bw, bh, r);
          ctx.fill();
        }
        if (node.stroke && (node.strokeWidthPx ?? 0) > 0) {
          ctx.strokeStyle = rgbaStr(node.stroke, 1);
          ctx.lineWidth = node.strokeWidthPx;
          ctx.beginPath();
          ctx.roundRect(-bw / 2, -bh / 2, bw, bh, r);
          ctx.stroke();
        }
        const padX = 52;
        const topPad = 48;
        const bottomPad = 64;
        const chartW = bw - padX * 2;
        const chartH = bh - topPad - bottomPad;
        const baseY = bh / 2 - bottomPad;
        const maxVal = Math.max(1e-6, ...items.map((it) => it.value));

        // Clean horizontal guide rules
        ctx.strokeStyle = rgbaStr(node.textColor || tpl.ink, 0.08);
        ctx.lineWidth = 1.5;
        for (let g = 1; g <= 3; g++) {
          const gy = baseY - (chartH * g) / 3;
          ctx.beginPath();
          ctx.moveTo(-bw / 2 + padX, gy);
          ctx.lineTo(bw / 2 - padX, gy);
          ctx.stroke();
        }

        const slotW = chartW / items.length;
        const barW = Math.min(72, slotW * 0.56);
        for (let i = 0; i < items.length; i++) {
          const it = items[i];
          const delay = i * 95;
          const tLocal = Math.max(0, Math.min(1, (localMs - delay) / 520));
          const growth = evalEasing2D(tLocal, "spring");
          const hPx = Math.max(4, (it.value / maxVal) * chartH * growth);
          const cx = -bw / 2 + padX + slotW * (i + 0.5);
          ctx.fillStyle = it.highlight
            ? rgbaStr(node.accentColor || tpl.accent, 1)
            : rgbaStr(node.textColor || tpl.inkMuted, 0.25);
          ctx.beginPath();
          ctx.roundRect(cx - barW / 2, baseY - hPx, barW, hPx, [12, 12, 4, 4]);
          ctx.fill();

          if (it.highlight && tLocal > 0.6) {
            ctx.fillStyle = rgbaStr(node.accentColor || tpl.accent, 1);
            ctx.font = fontSpec(700, 22, tpl.fontMono);
            ctx.textAlign = "center";
            ctx.textBaseline = "bottom";
            ctx.fillText(it.displayValue || String(it.value), cx, baseY - hPx - 8);
          }

          ctx.fillStyle = rgbaStr(node.textColor || tpl.inkMuted, it.highlight ? 1 : 0.72);
          ctx.font = fontSpec(it.highlight ? 700 : 500, 24, tpl.fontMono);
          ctx.textAlign = "center";
          ctx.textBaseline = "top";
          ctx.fillText(it.label, cx, baseY + 16);
        }
      }
      break;
    }

    case "lineChart": {
      const pts = node.points ?? [];
      if (pts.length >= 2) {
        const minV = Math.min(...pts);
        const span = Math.max(1e-5, Math.max(...pts) - minV);
        const step = bw / (pts.length - 1);
        const count = pts.length * pose.progress;
        ctx.beginPath();
        for (let i = 0; i < pts.length; i++) {
          if (i > count + 1) break;
          const x = -bw / 2 + i * step;
          const y = bh / 2 - ((pts[i] - minV) / span) * bh;
          if (i === 0) ctx.moveTo(x, y);
          else ctx.lineTo(x, y);
        }
        ctx.strokeStyle = rgbaStr(node.stroke || tpl.accent, 1);
        ctx.lineWidth = Math.max(5, node.strokeWidthPx ?? 6);
        ctx.lineCap = "round";
        ctx.lineJoin = "round";
        ctx.stroke();
      }
      break;
    }

    case "checklist": {
      const rows = node.rows ?? [];
      const r = node.radiusPx ?? 20;
      if (node.fill) {
        ctx.fillStyle = rgbaStr(node.fill, 1);
        ctx.beginPath();
        ctx.roundRect(-bw / 2, -bh / 2, bw, bh, r);
        ctx.fill();
      }
      if (node.stroke && (node.strokeWidthPx ?? 0) > 0) {
        ctx.strokeStyle = rgbaStr(node.stroke, 1);
        ctx.lineWidth = node.strokeWidthPx;
        ctx.beginPath();
        ctx.roundRect(-bw / 2, -bh / 2, bw, bh, r);
        ctx.stroke();
      }
      const padX = 52;
      let yCursor = -bh / 2 + 52;
      if (node.kicker) {
        ctx.fillStyle = rgbaStr(node.accentColor || tpl.accent, 1);
        ctx.font = fontSpec(700, 26, tpl.fontMono);
        ctx.textAlign = "left";
        ctx.textBaseline = "top";
        ctx.fillText(node.kicker.toUpperCase(), -bw / 2 + padX, yCursor);
        yCursor += 56;
      }
      const availH = bh / 2 - 40 - yCursor;
      const rowStep = Math.max(78, availH / Math.max(1, rows.length));
      for (let i = 0; i < rows.length; i++) {
        const row = rows[i];
        const appear = evalEasing2D(Math.max(0, Math.min(1, (localMs - (row.atMs ?? i * 420)) / 360)), "easeOutCubic");
        if (appear <= 0.01) continue;
        const ry = yCursor + i * rowStep + rowStep * 0.36;
        const slideX = (1 - appear) * 28;
        ctx.save();
        ctx.globalAlpha *= appear;

        const boxR = 16;
        const bx = -bw / 2 + padX + boxR + slideX;
        ctx.fillStyle = row.highlight
          ? rgbaStr(node.accentColor || tpl.accent, 1)
          : rgbaStr(node.accentColor || tpl.accent, 0.14);
        ctx.beginPath();
        ctx.arc(bx, ry, boxR + 4, 0, Math.PI * 2);
        ctx.fill();
        if (!row.highlight) {
          ctx.strokeStyle = rgbaStr(node.accentColor || tpl.accent, 0.75);
          ctx.lineWidth = 2;
          ctx.stroke();
        }

        ctx.strokeStyle = row.highlight ? rgbaStr(tpl.accentContrast, 1) : rgbaStr(node.accentColor || tpl.accent, 1);
        ctx.lineWidth = 3.5;
        ctx.lineCap = "round";
        ctx.lineJoin = "round";
        ctx.beginPath();
        ctx.moveTo(bx - 8, ry);
        ctx.lineTo(bx - 2, ry + 7);
        ctx.lineTo(bx + 10, ry - 7);
        ctx.stroke();

        ctx.fillStyle = rgbaStr(node.textColor || tpl.ink, 1);
        ctx.font = fontSpec(row.highlight ? 700 : 500, node.fontSizePx ?? 30, node.fontFamily || tpl.fontBody);
        ctx.textAlign = "left";
        ctx.textBaseline = "middle";
        const lines = wrapTextLines(ctx, row.label, bw - padX * 2 - 64);
        const startTextY = ry - ((lines.length - 1) * 34) / 2;
        for (let li = 0; li < lines.length; li++) {
          ctx.fillText(lines[li], bx + 42, startTextY + li * 34);
        }
        ctx.restore();
      }
      break;
    }

    case "waveform": {
      const bars = Math.max(8, node.barsCount ?? 24);
      const step = bw / bars;
      for (let i = 0; i < bars; i++) {
        const amp = 0.28 + 0.72 * Math.abs(Math.sin(localMs / 170 + i * 0.65));
        const hPx = Math.max(8, bh * amp);
        ctx.fillStyle = rgbaStr(node.accentColor || tpl.accent, 0.88);
        ctx.beginPath();
        ctx.roundRect(-bw / 2 + i * step + step * 0.2, -hPx / 2, step * 0.6, hPx, step * 0.3);
        ctx.fill();
      }
      break;
    }

    case "cubicWave": {
      const cycles = 3;
      const segW = bw / cycles;
      const amp = Math.max(4, bh * 0.45);
      ctx.beginPath();
      ctx.moveTo(-bw / 2, 0);
      for (let c = 0; c < cycles; c++) {
        const x0 = -bw / 2 + c * segW;
        ctx.bezierCurveTo(x0 + segW * 0.25, -amp, x0 + segW * 0.75, amp, x0 + segW, 0);
      }
      ctx.setLineDash([bw * 1.6 * Math.max(0.02, pose.progress), bw * 3]);
      ctx.strokeStyle = rgbaStr(node.stroke || node.accentColor || tpl.accent, 1);
      ctx.lineWidth = Math.max(3, node.strokeWidthPx ?? 5);
      ctx.lineCap = "round";
      ctx.stroke();
      ctx.setLineDash([]);
      break;
    }

    case "flowchart": {
      const rows = node.rows ?? [];
      if (rows.length > 0) {
        const gapY = 34;
        const pad = 20;
        const boxH = Math.max(54, (bh - pad * 2 - gapY * Math.max(0, rows.length - 1)) / rows.length);
        const boxW = Math.max(160, bw - pad * 2);
        const rad = Math.max(12, node.radiusPx ?? 16);
        for (let i = 0; i < rows.length; i++) {
          const row = rows[i];
          const appear = evalEasing2D(Math.max(0, Math.min(1, (localMs - (row.atMs ?? i * 320)) / 320)), "easeOutBack");
          if (appear <= 0.01) continue;
          const cy = -bh / 2 + pad + i * (boxH + gapY) + boxH / 2;
          ctx.save();
          ctx.globalAlpha *= Math.min(1, appear * 1.35);
          ctx.fillStyle = rgbaStr(node.fill || tpl.surface, 1);
          ctx.beginPath();
          ctx.roundRect(-boxW / 2, cy - boxH / 2, boxW, boxH, rad);
          ctx.fill();
          ctx.strokeStyle = rgbaStr(row.highlight ? node.accentColor || tpl.accent : node.stroke || tpl.surfaceBorder, 1);
          ctx.lineWidth = row.highlight ? 3 : 2;
          ctx.stroke();

          ctx.fillStyle = rgbaStr(row.highlight ? node.accentColor || tpl.accent : node.textColor || tpl.ink, 1);
          ctx.font = fontSpec(row.highlight ? 700 : 600, Math.min(30, node.fontSizePx ?? 28), node.fontFamily || tpl.fontBody);
          ctx.textAlign = "center";
          ctx.textBaseline = "middle";
          ctx.fillText(row.label, 0, cy);

          if (i < rows.length - 1) {
            const ay0 = cy + boxH / 2 + 4;
            const ay1 = ay0 + gapY - 8;
            ctx.strokeStyle = rgbaStr(node.accentColor || tpl.accent, 1);
            ctx.lineWidth = 3.5;
            ctx.lineCap = "round";
            ctx.beginPath();
            ctx.moveTo(0, ay0);
            ctx.lineTo(0, ay1);
            ctx.lineTo(-8, ay1 - 8);
            ctx.moveTo(0, ay1);
            ctx.lineTo(8, ay1 - 8);
            ctx.stroke();
          }
          ctx.restore();
        }
      }
      break;
    }

    case "group": {
      for (const kid of node.children ?? []) {
        drawNode(ctx, kid, sceneRelMs, sceneDurMs, tpl);
      }
      break;
    }
  }

  ctx.restore();
}

function drawCaptionPill(ctx, captionLines, tpl, tMs, activeScene) {
  const sliceMs = DURATION_MS / captionLines.length;
  const idx = Math.min(captionLines.length - 1, Math.max(0, Math.floor(tMs / sliceMs)));
  const line = captionLines[idx];
  const segT = tMs - idx * sliceMs;
  const words = line.split(/\s+/).filter(Boolean);
  if (words.length === 0) return;

  const activeWordIdx = Math.min(words.length - 1, Math.floor((segT / sliceMs) * words.length));
  const overDarkVideo =
    activeScene?.videoSlot?.layout === "split_bottom" ||
    activeScene?.videoSlot?.layout === "fullscreen";
  const darkBg = overDarkVideo || (parseCssColor(tpl.bg)?.r ?? 0) < 120;

  ctx.save();
  const fs = 40;
  ctx.font = fontSpec(700, fs, tpl.fontBody);
  const spaceW = ctx.measureText(" ").width * 1.65;

  // Wrap words into up to 2 centered lines within 840px
  const lines = [];
  let cur = [];
  let curW = 0;
  for (let i = 0; i < words.length; i++) {
    const ww = ctx.measureText(words[i]).width;
    if (cur.length > 0 && curW + spaceW + ww > 840) {
      lines.push(cur);
      cur = [{ text: words[i], width: ww, idx: i }];
      curW = ww;
    } else {
      if (cur.length > 0) curW += spaceW;
      cur.push({ text: words[i], width: ww, idx: i });
      curW += ww;
    }
  }
  if (cur.length > 0) lines.push(cur);

  const baseY = H * 0.855;
  const lineH = 62;
  const startY = baseY - ((lines.length - 1) * lineH) / 2;

  for (let li = 0; li < lines.length; li++) {
    const row = lines[li];
    const rowTotalW = row.reduce((s, w) => s + w.width, 0) + spaceW * Math.max(0, row.length - 1);
    let x = W / 2 - rowTotalW / 2;
    const y = startY + li * lineH;

    for (const w of row) {
      const isActive = w.idx === activeWordIdx;
      if (isActive) {
        ctx.fillStyle = tpl.captionPillBg;
        ctx.beginPath();
        ctx.roundRect(x - 8, y - 24, w.width + 16, 48, tpl.cardRadiusPx > 0 ? 11 : 2);
        ctx.fill();
        ctx.fillStyle = tpl.captionText;
      } else {
        ctx.fillStyle = darkBg ? "#F4F4F5" : "#18181B";
      }
      ctx.textAlign = "left";
      ctx.textBaseline = "middle";
      ctx.fillText(w.text, x, y);
      x += w.width + spaceW;
    }
  }
  ctx.restore();
}

// ---------------------------------------------------------------------------
// Procedural 48kHz Stereo WAV Audio Synthesizer (Warm Rhodes / Minimal Pulse + SFX)
// ---------------------------------------------------------------------------

function generateTemplateWav(wavPath, tpl) {
  const sampleRate = 48000;
  const channels = 2;
  const numSamples = Math.round((DURATION_MS / 1000) * sampleRate);
  const pcmL = new Float32Array(numSamples);
  const pcmR = new Float32Array(numSamples);

  const beatSec = 60 / Math.max(76, tpl.bgmBpm);
  const chordRoots =
    tpl.bgmMood === "lofi_rhodes"
      ? [220.0, 174.61, 261.63, 196.0] // Am7 - Fmaj7 - Cmaj7 - G6
      : tpl.bgmMood === "ambient_pulse"
        ? [196.0, 220.0, 293.66, 246.94]
        : [146.83, 174.61, 220.0, 196.0];

  const sfxTimesSec = [0.12, DURATION_MS * 0.00024, DURATION_MS * 0.00056, DURATION_MS * 0.00084];

  for (let i = 0; i < numSamples; i++) {
    const t = i / sampleRate;
    const chordIdx = Math.floor((t / beatSec) / 2) % chordRoots.length;
    const f0 = chordRoots[chordIdx];
    const barLocal = (t % (beatSec * 2)) / (beatSec * 2);
    const beatLocal = (t % beatSec) / beatSec;

    // Warm Rhodes pad triad (octave + perfect fifth + minor/major 7th)
    const padEnv = 0.72 + 0.28 * Math.sin(barLocal * Math.PI);
    const tone =
      0.45 * Math.sin(2 * Math.PI * f0 * t) +
      0.28 * Math.sin(2 * Math.PI * (f0 * 1.498) * t) +
      0.18 * Math.sin(2 * Math.PI * (f0 * 1.782) * t + 0.6);

    // Subtle brushed kick/pulse
    const kickEnv = Math.exp(-beatLocal * 22);
    const kick = 0.18 * Math.sin(2 * Math.PI * (52 + 80 * kickEnv) * t) * kickEnv;

    // Duck gently under caption narration cadence (-6dB), fade in/out cleanly
    const globalFade = Math.min(1, t / 0.35) * Math.min(1, Math.max(0, (DURATION_MS / 1000 - t) / 0.6));
    let l = (0.14 * tone * padEnv + kick) * globalFade;
    let r = (0.14 * tone * padEnv * (0.96 + 0.04 * Math.cos(t * 2)) + kick) * globalFade;

    // Tactile SFX hits at scene cuts
    for (let s = 0; s < sfxTimesSec.length; s++) {
      const dt = t - sfxTimesSec[s];
      if (dt >= 0 && dt < 0.28) {
        if (s === 0) {
          // Crisp snap/pop
          const env = Math.exp(-dt * 42);
          const sfx = 0.32 * Math.sin(2 * Math.PI * (680 - dt * 1600) * dt) * env;
          l += sfx;
          r += sfx;
        } else if (s === sfxTimesSec.length - 1) {
          // Studio chime
          const env = Math.exp(-dt * 9);
          const sfx = 0.22 * (Math.sin(2 * Math.PI * 880 * dt) + 0.5 * Math.sin(2 * Math.PI * 1318.5 * dt)) * env;
          l += sfx;
          r += sfx * 0.92;
        } else {
          // Soft filtered whoosh
          const env = Math.sin((dt / 0.22) * Math.PI);
          const noise = Math.sin(dt * 4321.7) * Math.cos(dt * 1987.3);
          const sfx = dt < 0.22 ? 0.14 * noise * env : 0;
          l += sfx;
          r -= sfx * 0.6;
        }
      }
    }

    pcmL[i] = Math.max(-0.92, Math.min(0.92, l));
    pcmR[i] = Math.max(-0.92, Math.min(0.92, r));
  }

  const dataBytes = numSamples * channels * 2;
  const buf = Buffer.alloc(44 + dataBytes);
  buf.write("RIFF", 0);
  buf.writeUInt32LE(36 + dataBytes, 4);
  buf.write("WAVE", 8);
  buf.write("fmt ", 12);
  buf.writeUInt32LE(16, 16);
  buf.writeUInt16LE(1, 20); // PCM
  buf.writeUInt16LE(channels, 22);
  buf.writeUInt32LE(sampleRate, 24);
  buf.writeUInt32LE(sampleRate * channels * 2, 28);
  buf.writeUInt16LE(channels * 2, 32);
  buf.writeUInt16LE(16, 34);
  buf.write("data", 36);
  buf.writeUInt32LE(dataBytes, 40);

  let off = 44;
  for (let i = 0; i < numSamples; i++) {
    buf.writeInt16LE(Math.round(pcmL[i] * 32767), off);
    buf.writeInt16LE(Math.round(pcmR[i] * 32767), off + 2);
    off += 4;
  }
  fs.writeFileSync(wavPath, buf);
}

function runFfmpegEncode({ mp4Path, wavPath, canvas, renderFrame }) {
  return new Promise((resolve, reject) => {
    const args = [
      "-y",
      "-f",
      "rawvideo",
      "-pix_fmt",
      "rgba",
      "-s",
      `${W}x${H}`,
      "-r",
      String(FPS),
      "-i",
      "pipe:0",
      "-i",
      wavPath,
      "-c:v",
      "libx264",
      "-preset",
      "fast",
      "-crf",
      "21",
      "-pix_fmt",
      "yuv420p",
      "-c:a",
      "aac",
      "-b:a",
      "192k",
      "-shortest",
      "-movflags",
      "+faststart",
      mp4Path,
    ];
    const proc = spawn(FFMPEG_BIN, args, { stdio: ["pipe", "ignore", "pipe"] });
    let errLog = "";
    proc.stderr.on("data", (d) => {
      errLog += d.toString();
    });
    proc.on("error", reject);
    proc.on("close", (code) => {
      if (code === 0) resolve();
      else reject(new Error(`ffmpeg exited ${code}: ${errLog.slice(-600)}`));
    });

    (async () => {
      for (let f = 0; f < TOTAL_FRAMES; f++) {
        renderFrame(f);
        const frameBuf = Buffer.from(canvas.data());
        if (!proc.stdin.write(frameBuf)) {
          await new Promise((r) => proc.stdin.once("drain", r));
        }
      }
      proc.stdin.end();
    })().catch(reject);
  });
}

async function buildContactSheet(sampleBuffers, sheetPath) {
  const thumbW = 270;
  const thumbH = 480;
  const cols = 4;
  const rows = 4;
  const composites = await Promise.all(
    sampleBuffers.slice(0, 16).map(async (buf, i) => {
      const resized = await sharp(buf, { raw: { width: W, height: H, channels: 4 } })
        .resize(thumbW, thumbH)
        .png()
        .toBuffer();
      return {
        input: resized,
        left: (i % cols) * thumbW,
        top: Math.floor(i / cols) * thumbH,
      };
    })
  );
  await sharp({
    create: {
      width: thumbW * cols,
      height: thumbH * rows,
      channels: 4,
      background: { r: 10, g: 10, b: 12, alpha: 1 },
    },
  })
    .composite(composites)
    .jpeg({ quality: 88 })
    .toFile(sheetPath);
}

function assertSceneLayoutQA(scenes, tpl, ctx, captions) {
  assert.ok(contrastRatio(tpl.bg, tpl.ink) >= 4.5, `Low text contrast on ${tpl.id}`);
  assert.ok(contrastRatio(tpl.surface, tpl.ink) >= 4.5, `Low surface contrast on ${tpl.id}`);
  assert.ok(contrastRatio(tpl.captionPillBg, tpl.captionText) >= 3.5, `Low caption pill contrast on ${tpl.id}`);

  for (const sc of scenes) {
    assert.ok(sc.endMs > sc.startMs, `Scene ${sc.id} has non-positive duration`);
    for (const node of sc.nodes) {
      const bw = node.width * W;
      assert.ok(node.x - node.width / 2 >= -0.02 && node.x + node.width / 2 <= 1.02, `Horizontal out-of-bounds ${node.id} in ${tpl.id}`);
      assert.ok(node.y - node.height / 2 >= 0.02 && node.y + node.height / 2 <= 0.88, `Safe-zone violation ${node.id} in ${tpl.id}`);
      if (node.type === "text" && node.text) {
        ctx.font = fontSpec(node.fontWeight ?? 800, node.fontSizePx ?? 52, node.fontFamily || tpl.fontDisplay);
        const lines = wrapTextLines(ctx, node.text, bw);
        assert.ok(lines.length <= 4, `Text node ${node.id} wraps to ${lines.length} lines in ${tpl.id}`);
      }
    }
  }
  ctx.font = fontSpec(700, 40, tpl.fontBody);
  for (const c of captions) {
    const wrapped = wrapTextLines(ctx, c, 840);
    assert.ok(wrapped.length <= 3, `Caption line too long (${wrapped.length} lines) in ${tpl.id}: ${c}`);
  }
}

function verifyMp4Streams(mp4Path) {
  const raw = execFileSync(FFPROBE_BIN, [
    "-v",
    "error",
    "-show_entries",
    "stream=codec_type,codec_name,width,height,sample_rate,channels:format=duration",
    "-of",
    "json",
    mp4Path,
  ]);
  const info = JSON.parse(raw.toString("utf8"));
  const v = (info.streams || []).find((s) => s.codec_type === "video");
  const a = (info.streams || []).find((s) => s.codec_type === "audio");
  assert.ok(v && v.codec_name === "h264" && v.width === W && v.height === H, `Invalid video stream in ${mp4Path}`);
  assert.ok(a && a.codec_name === "aac" && Number(a.sample_rate) === 48000 && Number(a.channels) === 2, `Invalid audio stream in ${mp4Path}`);
  const dur = Number.parseFloat(info.format?.duration || "0");
  assert.ok(dur >= 11.5, `Unexpected short duration ${dur}s in ${mp4Path}`);
}

async function main() {
  registerFonts();
  fs.mkdirSync(OUT_DIR, { recursive: true });

  const verifyOnly = process.argv.includes("--verify-only");
  const filterArg = process.argv.find((a) => a.startsWith("--filter="));
  const filterSet = filterArg
    ? new Set(
        filterArg
          .slice("--filter=".length)
          .split(",")
          .map((s) => s.trim())
          .filter(Boolean)
      )
    : null;

  const canvas = createCanvas(W, H);
  const ctx = canvas.getContext("2d");

  const selected = PRO_2D_TEMPLATES.map((tpl, idx) => ({ tpl, index: idx + 1 })).filter(
    ({ tpl }) => !filterSet || filterSet.has(tpl.id)
  );

  const manifestPath = path.join(OUT_DIR, "manifest.json");
  const existingManifest = fs.existsSync(manifestPath)
    ? new Map(JSON.parse(fs.readFileSync(manifestPath, "utf8")).map((e) => [e.id, e]))
    : new Map();
  const summaryMap = new Map(existingManifest);

  for (const { tpl, index } of selected) {
    const script = TEMPLATE_SCRIPTS[tpl.id];
    assert.ok(script, `Missing script config for ${tpl.id}`);
    assert.ok(contrastRatio(tpl.bg, tpl.ink) >= 4.5, `Low text contrast on ${tpl.id}`);

    const hasSpeakerSplit = tpl.id === "saas_demo_split";
    const scenes = buildTemplateShowcaseScenes({
      templateId: tpl.id,
      title: script.title,
      hook: script.hook,
      metricValue: script.metricValue,
      metricLabel: script.metricLabel,
      bullets: script.bullets,
      ctaText: script.ctaText,
      hasSpeakerVideo: hasSpeakerSplit,
      totalDurationMs: DURATION_MS,
    });
    for (const sc of scenes) {
      Scene2DSchema.parse(sc);
    }
    assertSceneLayoutQA(scenes, tpl, ctx, script.captions);

    const numStr = String(index).padStart(2, "0");
    const mp4Name = `${numStr}_${tpl.id}.mp4`;
    const sheetName = `sheet_${numStr}_${tpl.id}.jpg`;
    const mp4Path = path.join(OUT_DIR, mp4Name);
    const wavPath = path.join(OUT_DIR, `tmp_${tpl.id}.wav`);
    const sheetPath = path.join(OUT_DIR, sheetName);

    if (!verifyOnly || !fs.existsSync(mp4Path) || !fs.existsSync(sheetPath)) {
      generateTemplateWav(wavPath, tpl);

      // Pick 16 evenly spaced frames across scenes for the 4x4 contact sheet
      const sheetFrameIndices = new Set(
        Array.from({ length: 16 }, (_, k) => Math.min(TOTAL_FRAMES - 1, Math.round((k + 0.35) * (TOTAL_FRAMES / 16))))
      );
      const capturedSamples = [];

      await runFfmpegEncode({
        mp4Path,
        wavPath,
        canvas,
        renderFrame: (f) => {
          const tMs = (f / FPS) * 1000;
          const active = scenes.find((s) => tMs >= s.startMs && tMs < s.endMs) || scenes[scenes.length - 1];
          const sceneRelMs = tMs - active.startMs;
          const sceneDurMs = Math.max(1, active.endMs - active.startMs);

          ctx.clearRect(0, 0, W, H);
          drawBackdrop(ctx, active, tpl);
          if (hasSpeakerSplit) {
            drawSplitViewportPanel(ctx, active, tpl, tMs);
          }

          // Smooth scene transition envelope
          const fadeDur = Math.min(160, active.enter?.durationMs ?? 160);
          const fadeAlpha = fadeDur > 0 ? Math.min(1, sceneRelMs / fadeDur) : 1;
          ctx.save();
          ctx.globalAlpha = fadeAlpha;
          for (const node of active.nodes) {
            drawNode(ctx, node, sceneRelMs, sceneDurMs, tpl);
          }
          ctx.restore();

          drawCaptionPill(ctx, script.captions, tpl, tMs, active);

          if (sheetFrameIndices.has(f)) {
            capturedSamples.push(Buffer.from(canvas.data()));
          }
        },
      });

      await buildContactSheet(capturedSamples, sheetPath);
      if (fs.existsSync(wavPath)) fs.unlinkSync(wavPath);
    }
    verifyMp4Streams(mp4Path);

    const bytes = fs.statSync(mp4Path).size;
    console.log(`[${numStr}/20] Verified ${mp4Name} (${(bytes / 1024).toFixed(0)} KB) + ${sheetName}`);
    summaryMap.set(tpl.id, {
      index,
      id: tpl.id,
      name: tpl.name,
      category: tpl.category,
      mp4: mp4Name,
      sheet: sheetName,
      bytes,
      durationSec: DURATION_MS / 1000,
    });
  }

  const orderedSummary = PRO_2D_TEMPLATES.map((t) => summaryMap.get(t.id)).filter(Boolean);
  fs.writeFileSync(manifestPath, JSON.stringify(orderedSummary, null, 2));
  console.log(`\nCompleted/verified ${orderedSummary.length} Pro 2D Template videos -> ${OUT_DIR}`);
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});

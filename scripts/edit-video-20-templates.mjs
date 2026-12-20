/**
 * Edits an actual uploaded video across all 20 Minimalist-to-Editorial Pro 2D Templates
 * strictly using @workspace/video-contracts (EditIRCompiler, toMobileEditIR,
 * PRO_2D_TEMPLATES, buildTemplateShowcaseScenes, evalNodePose2D, Scene2DSchema) +
 * @workspace/video-engine-runtime (TelemetryExtractor) + Skia Scene2D/CaptionV2
 * compositing + sidechain-ducked 48kHz audio + FFmpeg H.264/AAC encoding.
 *
 * Usage:
 *   npx tsx scripts/edit-video-20-templates.mjs --input "<path-to-mov>" --filter=obsidian_minimal,warm_cream_editorial
 *   npx tsx scripts/edit-video-20-templates.mjs --input "<path-to-mov>"
 */

import fs from "node:fs";
import path from "node:path";
import assert from "node:assert/strict";
import { spawn, execFileSync } from "node:child_process";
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
import { EditIRCompiler } from "../packages/video-contracts/src/edit-ir-compiler.ts";
import { CreativeEditPlanSchema } from "../packages/video-contracts/src/creative-plan.schema.ts";
import {
  editIRFromMobileMedia,
  toMobileEditIR,
  MobileEditIRSchema,
} from "../packages/video-contracts/src/mobile-edit-ir.ts";
import { TelemetryExtractor } from "../packages/video-engine-runtime/src/telemetry-extractor.ts";

const require = createRequire(import.meta.url);
const { createCanvas, GlobalFonts, Path2D } = require("@napi-rs/canvas");
const sharp = require("sharp");

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const ROOT = path.resolve(__dirname, "..");
const OUT_DIR = path.join(ROOT, "apps/frontend/build/edited-video-20-templates");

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

const DEFAULT_INPUT =
  "C:\\Users\\saavi\\.gemini\\antigravity\\brain\\a9b44c24-f3da-4c5f-b1e5-901db6b0ace0\\.user_uploaded\\media_1797723237960_cae35bd5.mov";

const W = 1080;
const H = 1920;
const FPS = 30;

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

// Verified spoken Hinglish phrase transcript aligned directly to audio pauses of the uploaded video
const SOURCE_PHRASES = [
  { start: 0.58, end: 2.62, text: "Kya Meta aapke ad ko baar-baar reject kar raha hai?" },
  { start: 3.11, end: 4.68, text: "Oho, yeh galti maine bhi kari thi." },
  { start: 5.21, end: 7.11, text: "Mera bhi ad bahut baar reject hua tha." },
  { start: 7.71, end: 8.39, text: "Aapka bhi ho raha hai?" },
  { start: 8.68, end: 10.21, text: "Chalo aao, iske solution pe baat karte hain." },
  { start: 10.75, end: 12.23, text: "Sidha point pe — only focus." },
  { start: 12.74, end: 13.59, text: "Kispe? Kaam pe." },
  { start: 14.09, end: 15.85, text: "Baat karte hain Meta ads kyun reject hote hain." },
  { start: 16.24, end: 18.48, text: "Main kaaran hai Meta ki policy" },
  { start: 19.61, end: 21.74, text: "follow na karna — isliye ad reject hota hai." },
  { start: 22.23, end: 24.86, text: "But iska matlab kya hum Meta policy" },
  { start: 25.31, end: 26.81, text: "ke saath hi kaam karein?" },
  { start: 27.22, end: 28.79, text: "Kuch business aise hote hain" },
  { start: 29.07, end: 32.05, text: "jo Meta ki policy mein kabhi nahi aayenge." },
  { start: 32.55, end: 34.4, text: "Gaming, stock market, restricted niches" },
  { start: 34.9, end: 37.9, text: "jo Meta policy mein approve nahi hote." },
  { start: 38.53, end: 41.07, text: "Account disable aur ad reject face karte hain." },
  { start: 41.45, end: 44.9, text: "Toh kya hum ad chalana band kar dein?" },
  { start: 45.27, end: 46.4, text: "Nahi, bilkul nahi." },
  { start: 46.96, end: 50.43, text: "Ad run bhi karenge, sales aur leads bhi layenge." },
  { start: 50.94, end: 51.71, text: "Apne business ko grow karenge." },
  { start: 52.51, end: 54.29, text: "But pehla kya? Pehla Creative!" },
  { start: 54.6, end: 56.34, text: "Samjho ki winning Creative hai kya." },
  { start: 56.71, end: 58.85, text: "Agar aapne Creative sahi se design kar liya," },
  { start: 59.31, end: 61.1, text: "Meta policy ke khilaaf smartly manipulate kar diya," },
  { start: 61.2, end: 63.1, text: "toh aap Creative pass karo pehle." },
  { start: 63.33, end: 66.65, text: "Second: Landing Page — Part 2 ke liye follow me." },
];

// Tailored editorial copy angles per Pro Template (cohesive tone matched to each visual system)
const TEMPLATE_ANGLES = {
  obsidian_minimal: {
    title: "Meta Ad Pass",
    hook: "Kya Meta aapka ad baar-baar reject kar raha hai?",
    metricValue: "2.8x",
    metricLabel: "Creative Approval Speed",
    bullets: ["Spot policy triggers early", "Lead with smart creative", "Align your landing page"],
    ctaText: "PART 2 · LANDING PAGE",
  },
  warm_cream_editorial: {
    title: "Creative First",
    hook: "Ad reject hone ka asli kaaran samjho",
    metricValue: "3.1x",
    metricLabel: "Higher Ad Review Pass",
    bullets: ["Policy triggers pehle pakdo", "Compliant creative design karo", "Part 2: Landing Page setup"],
    ctaText: "FOLLOW FOR PART 2",
  },
  swiss_mono_print: {
    title: "AD RULE #01",
    hook: "Policy ignore = Ad Reject + Ban",
    metricValue: "92%",
    metricLabel: "Rejections Fixable In Creative",
    bullets: ["01 · Audit claim words", "02 · Reframe visual hooks", "03 · Sync landing funnel"],
    ctaText: "PART 02 · FOLLOW NOW",
  },
  notion_linen: {
    title: "Ad Playbook",
    hook: "Meta Ads pass karne ka practical system",
    metricValue: "2x",
    metricLabel: "Clean Account Longevity",
    bullets: ["Remove direct policy flags", "Test compliant ad angles", "Verify landing page match"],
    ctaText: "SAVE FOR PART 2",
  },
  apple_keynote_clean: {
    title: "Pehla Creative",
    hook: "Ad mat roko — sirf Creative upgrade karo",
    metricValue: "3.4x",
    metricLabel: "Safer Campaign Scaling",
    bullets: ["Creative passes review first", "Zero banned keyword hooks", "Landing page next step"],
    ctaText: "FOLLOW FOR PART 2",
  },
  stripe_slate_precision: {
    title: "Ad Compliance",
    hook: "Restricted niches bhi scale kar sakti hain",
    metricValue: "2.6x",
    metricLabel: "Account Health Score",
    bullets: ["Filter banned ad claims", "Education-first ad copy", "Clean landing bridge"],
    ctaText: "PART 2 COMING NEXT",
  },
  ivory_explainer_pro: {
    title: "Meta Breakdown",
    hook: "Kyun accounts disable aur ads reject hote hain",
    metricValue: "3.0x",
    metricLabel: "Lead Consistency Lift",
    bullets: ["Avoid harsh claim promises", "Smart creative passes bot check", "Bridge with safe page"],
    ctaText: "FOLLOW · PART 2",
  },
  nordic_frosted_glass: {
    title: "Ad Clarity",
    hook: "Ad band nahi karna — sahi tarike se chalao",
    metricValue: "88%",
    metricLabel: "Review Pass Confidence",
    bullets: ["Spot risk words early", "Build clean visual story", "Pair compliant funnel"],
    ctaText: "FOLLOW FOR PART 2",
  },
  midnight_monograph: {
    title: "System Notes",
    hook: "Sales aur leads chahiye toh Creative pehle",
    metricValue: "3.2x",
    metricLabel: "Campaign Uptime",
    bullets: ["Bypass automated rejections", "Pass manual ad checks", "Convert on landing page"],
    ctaText: "PART 2 · LANDING PAGE",
  },
  bold_contrast_pro: {
    title: "PEHLA CREATIVE",
    hook: "Ad reject? Roko mat — Creative badlo!",
    metricValue: "3X",
    metricLabel: "More Approved Campaigns",
    bullets: ["Kill risky ad hooks", "Ship clean viral creative", "Win the landing page"],
    ctaText: "FOLLOW FOR PART 2!",
  },
  architect_blueprint: {
    title: "Ad Blueprint",
    hook: "Meta Policy Bypass — Step-by-Step System",
    metricValue: "3 Steps",
    metricLabel: "Policy Check -> Creative -> Page",
    bullets: ["01 Spot Risk Triggers", "02 Pass Ad Creative", "03 Align Landing Page"],
    ctaText: "PART 2 · FOLLOW",
  },
  financier_wsj_serif: {
    title: "Growth Brief",
    hook: "Strict verticals mein bhi leads kaise laayein",
    metricValue: "2.9x",
    metricLabel: "ROAS Stability Index",
    bullets: ["Audit compliance friction", "Lead with value creative", "Secure landing page"],
    ctaText: "PART 2 NEXT POST",
  },
  saas_demo_split: {
    title: "Ad Workflow",
    hook: "Meta Ad Rejection fix karne ka live framework",
    metricValue: "94%",
    metricLabel: "Pass Rate With Smart Copy",
    bullets: ["Check triggers pre-launch", "Design subtle ad creatives", "Part 2 covers landing page"],
    ctaText: "FOLLOW FOR PART 2",
  },
  podcast_waveform_mono: {
    title: "Creator Take",
    hook: "Sidha kaam ki baat: Ad reject kyun hota hai",
    metricValue: "2.7x",
    metricLabel: "Longer Account Life",
    bullets: ["Policy ko smartly samjho", "Creative pehle pass karo", "Landing page Part 2 mein"],
    ctaText: "FOLLOW @180STUDIO",
  },
  docu_chapter_noir: {
    title: "Chapter 01",
    hook: "Yeh galti mat karna — Meta Ad Pass Guide",
    metricValue: "3.5x",
    metricLabel: "Lower Ban Risk",
    bullets: ["Understand ad review bots", "Craft subtle creative hooks", "Build clean landing bridge"],
    ctaText: "CHAPTER 02 · FOLLOW",
  },
  clean_clinical_lab: {
    title: "Audit Protocol",
    hook: "Systematic Meta Ad Rejection Diagnostics",
    metricValue: "91%",
    metricLabel: "Clean Creative Verification",
    bullets: ["Identify flagged claims", "Reframe visual compliance", "Validate landing experience"],
    ctaText: "PART 2 · FOLLOW",
  },
  luxury_champagne_edit: {
    title: "Creative Craft",
    hook: "Premium Creative har Meta Policy pass karta hai",
    metricValue: "3.3x",
    metricLabel: "Higher Ad Approval Rate",
    bullets: ["Refine headline positioning", "Elevate visual credibility", "Align destination page"],
    ctaText: "PART 2 · FOLLOW ME",
  },
  founder_memo_notes: {
    title: "Founder Note",
    hook: "Mera bhi ad baar-baar reject hua — yeh tha fix",
    metricValue: "2.5x",
    metricLabel: "Faster Ad Launches",
    bullets: ["Roko mat, process badlo", "Pehla focus: Smart Creative", "Doosra focus: Landing Page"],
    ctaText: "FOLLOW FOR PART 2",
  },
  split_comparison_pro: {
    title: "Policy vs Fix",
    hook: "Banned Claims vs Smart Creative Framework",
    metricValue: "+74%",
    metricLabel: "Approval Lift vs Raw Ads",
    bullets: ["Replace hard claims -> Story", "Avoid hype -> Proof visuals", "Bridge safely -> Landing page"],
    ctaText: "PART 2 · FOLLOW",
  },
  kinetic_diagram_flow: {
    title: "Ad Pass Flow",
    hook: "3-Step Funnel jo Meta Policy cleanly pass kare",
    metricValue: "3 Nodes",
    metricLabel: "Hook -> Creative -> Landing",
    bullets: ["01 Avoid Policy Flags", "02 Design Smart Creative", "03 Align Landing Page"],
    ctaText: "PART 2 · FOLLOW ME",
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

function expandPhrasesToWords(phrases) {
  const words = [];
  let id = 0;
  for (const ph of phrases) {
    const tokens = ph.text.split(/\s+/).filter(Boolean);
    const dur = Math.max(0.15, ph.end - ph.start);
    const step = dur / Math.max(1, tokens.length);
    for (let i = 0; i < tokens.length; i++) {
      words.push({
        id: id++,
        text: tokens[i],
        startSec: +(ph.start + i * step).toFixed(3),
        endSec: +(ph.start + (i + 1) * step).toFixed(3),
      });
    }
  }
  return words;
}

function compileTemplateEdit(tpl, rawDurationSec, silenceGaps) {
  const angle = TEMPLATE_ANGLES[tpl.id];
  assert.ok(angle, `Missing editorial angle for ${tpl.id}`);

  const sourceWords = expandPhrasesToWords(SOURCE_PHRASES);
  const rawDurMs = Math.round(rawDurationSec * 1000);
  const baseIR = editIRFromMobileMedia(
    {
      assetId: "primary",
      durationMs: rawDurMs,
      width: W,
      height: H,
      fps: FPS,
      words: sourceWords,
    },
    `real_edit_${tpl.id}`,
    angle.title
  );

  // Pass 1: EditIRCompiler ripple-trims silence gaps >= 0.48s (keeping 0.11s pad so speech flows naturally)
  const cutOps = [];
  if (rawDurationSec > 10) {
    cutOps.push({ type: "removeRange", startSec: 0, durationSec: 0.44, reason: "Trim dead opening pause" });
  }
  for (const gap of silenceGaps) {
    const gs = gap.timeRange.start.value / gap.timeRange.start.timescale;
    const gd = gap.timeRange.duration.value / gap.timeRange.duration.timescale;
    if (gs > 1.0 && gs + gd < rawDurationSec - 1.2 && gd >= 0.48) {
      const cutStart = +(gs + 0.12).toFixed(3);
      const cutDur = +(gd - 0.23).toFixed(3);
      if (cutDur >= 0.24) {
        cutOps.push({ type: "removeRange", startSec: cutStart, durationSec: cutDur, reason: `Tighten ${gd.toFixed(2)}s pause` });
      }
    }
  }
  if (rawDurationSec > 66.75) {
    cutOps.push({
      type: "removeRange",
      startSec: 66.7,
      durationSec: +(rawDurationSec - 66.7).toFixed(3),
      reason: "Trim trailing silence",
    });
  }

  const intentObj = {
    platform: "instagram",
    aspectRatio: "9:16",
    resolution: { width: W, height: H },
    stylePreset: "CUSTOM",
    energy: "medium",
    pacing: "dynamic",
  };

  const pass1 = EditIRCompiler.compile(
    baseIR,
    CreativeEditPlanSchema.parse({
      intent: intentObj,
      explanation: "Pass 1: Silence tightening",
      operations: cutOps,
    })
  );

  // Pass 2: Apply Pro 2D Template + zooms + color filter + speech-ducked BGM + SFX onto tightened timeline
  const isWarm = /cream|ivory|champagne|memo|bold|financier/i.test(tpl.id);
  const isCrisp = /obsidian|swiss|stripe|blueprint|clinical|kinetic/i.test(tpl.id);
  const pass2Ops = [
    {
      type: "applyProTemplate",
      templateId: tpl.id,
      title: angle.title,
      hook: angle.hook,
      metricValue: angle.metricValue,
      metricLabel: angle.metricLabel,
      bullets: angle.bullets,
      ctaText: angle.ctaText,
      hasSpeakerVideo: true,
      replaceExistingScenes: true,
    },
    { type: "addZoom", startSec: 0.2, durationSec: 2.2, scale: 1.07, targetType: "FACE", targetCoords: { x: 0.5, y: 0.36 } },
    { type: "addZoom", startSec: 40.0, durationSec: 2.6, scale: 1.08, targetType: "FACE", targetCoords: { x: 0.5, y: 0.36 } },
    {
      type: "applyFilter",
      clipId: "all",
      preset: isWarm ? "golden" : isCrisp ? "crisp" : "cinema",
      brightness: 0.02,
      contrast: 1.07,
      saturation: isWarm ? 1.06 : 1.02,
      vignette: 0.16,
    },
    { type: "addBackgroundMusic", query: `${tpl.bgmMood} beat`, volumeDb: -16, duckUnderSpeech: true, duckDb: -14, fadeInSec: 0.4, fadeOutSec: 0.8 },
    { type: "duckAudio", enabled: true, duckDb: -14 },
    { type: "addSoundEffect", sfxType: "pop", timelineStartSec: 0.15, volumeDb: -8 },
    { type: "addSoundEffect", sfxType: "whoosh", timelineStartSec: 12.0, volumeDb: -9 },
    { type: "addSoundEffect", sfxType: "whoosh", timelineStartSec: 32.0, volumeDb: -9 },
    { type: "addSoundEffect", sfxType: "bell", timelineStartSec: 50.0, volumeDb: -9 },
  ];

  const compiled = EditIRCompiler.compile(
    pass1.updatedEditIR,
    CreativeEditPlanSchema.parse({
      intent: intentObj,
      explanation: `Apply cohesive ${tpl.name} 2D motion overlays, counter, chart, checklist, and ducked audio.`,
      operations: pass2Ops,
    })
  );

  const sources = [{ assetId: "primary", durationMs: rawDurMs, width: W, height: H }];
  const mobileIr = MobileEditIRSchema.parse(
    toMobileEditIR({
      editIR: compiled.updatedEditIR,
      sources,
      primaryAssetId: "primary",
      sourceWords,
    }).editIR
  );

  // Rebuild post-cut phrase captions aligned strictly through cut ranges
  const mainClips = mobileIr.clips;
  const captionSegs = [];
  for (const clip of mainClips) {
    const srcS = clip.sourceStartMs / 1000;
    const srcE = clip.sourceEndMs / 1000;
    const tlOffsetMs = clip.timelineStartMs - clip.sourceStartMs;
    for (const ph of SOURCE_PHRASES) {
      const ovS = Math.max(ph.start, srcS);
      const ovE = Math.min(ph.end, srcE);
      if (ovE - ovS >= 0.35) {
        captionSegs.push({
          startMs: Math.max(0, Math.round(ovS * 1000 + tlOffsetMs)),
          endMs: Math.max(100, Math.round(ovE * 1000 + tlOffsetMs)),
          text: ph.text,
        });
      }
    }
  }
  // Merge adjacent fragments cleanly if a phrase spanned a tiny pause cut
  const mergedCaptions = [];
  for (const seg of captionSegs) {
    const prev = mergedCaptions[mergedCaptions.length - 1];
    if (prev && prev.text === seg.text && seg.startMs - prev.endMs < 250) {
      prev.endMs = seg.endMs;
    } else {
      mergedCaptions.push({ ...seg });
    }
  }

  return { mobileIr, mergedCaptions, tpl, angle, compiled };
}

function drawBackdrop(ctx, scene, tpl) {
  const bd = scene.backdrop;
  if (!bd || bd.mode === "transparent") return;
  const splitBottom = scene.videoSlot?.layout === "split_bottom";
  const splitTop = scene.videoSlot?.layout === "split_top";
  const splitRatio = scene.videoSlot?.splitRatio ?? 0.44;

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
  ctx.restore();
}

function drawSplitWave(ctx, scene, tpl) {
  const slot = scene.videoSlot;
  if (!slot || (slot.layout !== "split_bottom" && slot.layout !== "split_top")) return;
  const splitY = H * (slot.splitRatio ?? 0.44);
  ctx.save();
  ctx.strokeStyle = slot.dividerColor || tpl.accent;
  ctx.lineWidth = 6;
  ctx.beginPath();
  if (slot.dividerWave) {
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

    case "text": {
      if (node.text) {
        const fs = node.fontSizePx ?? 48;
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
      ctx.font = fontSpec(node.fontWeight ?? 800, node.fontSizePx ?? 78, node.fontFamily || tpl.fontDisplay);
      ctx.textAlign = "center";
      ctx.textBaseline = "middle";
      ctx.fillText(txt, 0, node.subtext ? -24 : 0);
      if (node.subtext) {
        ctx.fillStyle = rgbaStr(node.accentColor || tpl.inkMuted, 1);
        ctx.font = fontSpec(600, 24, tpl.fontBody);
        ctx.fillText(node.subtext, 0, 38);
      }
      break;
    }

    case "barChart": {
      const items = node.items ?? [];
      if (items.length > 0) {
        const r = node.radiusPx ?? 16;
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
        const padX = 48;
        const topPad = 36;
        const bottomPad = 52;
        const chartW = bw - padX * 2;
        const chartH = bh - topPad - bottomPad;
        const baseY = bh / 2 - bottomPad;
        const maxVal = Math.max(1e-6, ...items.map((it) => it.value));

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
          ctx.roundRect(cx - barW / 2, baseY - hPx, barW, hPx, [10, 10, 4, 4]);
          ctx.fill();

          if (it.highlight && tLocal > 0.6) {
            ctx.fillStyle = rgbaStr(node.accentColor || tpl.accent, 1);
            ctx.font = fontSpec(700, 22, tpl.fontMono);
            ctx.textAlign = "center";
            ctx.textBaseline = "bottom";
            ctx.fillText(it.displayValue || String(it.value), cx, baseY - hPx - 8);
          }

          ctx.fillStyle = rgbaStr(node.textColor || tpl.inkMuted, it.highlight ? 1 : 0.72);
          ctx.font = fontSpec(it.highlight ? 700 : 500, 22, tpl.fontMono);
          ctx.textAlign = "center";
          ctx.textBaseline = "top";
          ctx.fillText(it.label, cx, baseY + 14);
        }
      }
      break;
    }

    case "checklist": {
      const rows = node.rows ?? [];
      const r = node.radiusPx ?? 20;
      if (node.fill) {
        ctx.shadowBlur = 24;
        ctx.shadowColor = "rgba(0,0,0,0.28)";
        ctx.shadowOffsetY = 8;
        ctx.fillStyle = rgbaStr(node.fill, 1);
        ctx.beginPath();
        ctx.roundRect(-bw / 2, -bh / 2, bw, bh, r);
        ctx.fill();
        ctx.shadowBlur = 0;
        ctx.shadowOffsetY = 0;
      }
      if (node.stroke && (node.strokeWidthPx ?? 0) > 0) {
        ctx.strokeStyle = rgbaStr(node.stroke, 1);
        ctx.lineWidth = node.strokeWidthPx;
        ctx.beginPath();
        ctx.roundRect(-bw / 2, -bh / 2, bw, bh, r);
        ctx.stroke();
      }
      const padX = 48;
      let yCursor = -bh / 2 + 38;
      if (node.kicker) {
        ctx.fillStyle = rgbaStr(node.accentColor || tpl.accent, 1);
        ctx.font = fontSpec(700, 24, tpl.fontMono);
        ctx.textAlign = "left";
        ctx.textBaseline = "top";
        ctx.fillText(node.kicker.toUpperCase(), -bw / 2 + padX, yCursor);
        yCursor += 48;
      }
      const availH = bh / 2 - 28 - yCursor;
      const rowStep = Math.max(66, availH / Math.max(1, rows.length));
      for (let i = 0; i < rows.length; i++) {
        const row = rows[i];
        const appear = evalEasing2D(Math.max(0, Math.min(1, (localMs - (row.atMs ?? i * 420)) / 360)), "easeOutCubic");
        if (appear <= 0.01) continue;
        const ry = yCursor + i * rowStep + rowStep * 0.36;
        const slideX = (1 - appear) * 28;
        ctx.save();
        ctx.globalAlpha *= appear;

        const boxR = 15;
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
        ctx.moveTo(bx - 7, ry);
        ctx.lineTo(bx - 2, ry + 6);
        ctx.lineTo(bx + 9, ry - 6);
        ctx.stroke();

        ctx.fillStyle = rgbaStr(node.textColor || tpl.ink, 1);
        ctx.font = fontSpec(row.highlight ? 700 : 500, node.fontSizePx ?? 28, node.fontFamily || tpl.fontBody);
        ctx.textAlign = "left";
        ctx.textBaseline = "middle";
        const lines = wrapTextLines(ctx, row.label, bw - padX * 2 - 64);
        const startTextY = ry - ((lines.length - 1) * 32) / 2;
        for (let li = 0; li < lines.length; li++) {
          ctx.fillText(lines[li], bx + 40, startTextY + li * 32);
        }
        ctx.restore();
      }
      break;
    }

    case "flowchart": {
      const rows = node.rows ?? [];
      if (rows.length > 0) {
        const gapY = 30;
        const pad = 18;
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
          ctx.shadowBlur = 18;
          ctx.shadowColor = "rgba(0,0,0,0.28)";
          ctx.shadowOffsetY = 6;
          ctx.fillStyle = rgbaStr(node.fill || tpl.surface, 1);
          ctx.beginPath();
          ctx.roundRect(-boxW / 2, cy - boxH / 2, boxW, boxH, rad);
          ctx.fill();
          ctx.shadowBlur = 0;
          ctx.shadowOffsetY = 0;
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

function drawCaptionPillOverVideo(ctx, captions, tpl, tMs, activeScene) {
  const seg = captions.find((c) => tMs >= c.startMs && tMs < c.endMs);
  if (!seg) return;
  // Omit captions on CTA full-card outro so typewriter CTA stands cleanly
  if (activeScene?.role === "cta_outro") return;

  const words = seg.text.split(/\s+/).filter(Boolean);
  if (words.length === 0) return;
  const dur = Math.max(1, seg.endMs - seg.startMs);
  const rel = Math.max(0, tMs - seg.startMs);
  const activeWordIdx = Math.min(words.length - 1, Math.floor((rel / dur) * words.length));

  ctx.save();
  const fs = 40;
  ctx.font = fontSpec(700, fs, tpl.fontBody);
  const spaceW = ctx.measureText(" ").width * 1.5;

  const lines = [];
  let cur = [];
  let curW = 0;
  for (let i = 0; i < words.length; i++) {
    const ww = ctx.measureText(words[i]).width;
    if (cur.length > 0 && curW + spaceW + ww > 820) {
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

  const baseY = H * 0.885;
  const lineH = 60;
  const startY = baseY - ((lines.length - 1) * lineH) / 2;

  // High-contrast frosted dark scrim behind caption lines so speech captions stay legible on any shirt/frame
  const maxRowW = Math.max(...lines.map((r) => r.reduce((s, w) => s + w.width, 0) + spaceW * Math.max(0, r.length - 1)));
  ctx.fillStyle = "rgba(9,9,11,0.56)";
  ctx.beginPath();
  ctx.roundRect(W / 2 - maxRowW / 2 - 26, startY - 34, maxRowW + 52, lines.length * lineH + 14, tpl.cardRadiusPx > 0 ? 18 : 4);
  ctx.fill();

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
        ctx.roundRect(x - 9, y - 24, w.width + 18, 48, tpl.cardRadiusPx > 0 ? 11 : 2);
        ctx.fill();
        ctx.fillStyle = tpl.captionText;
      } else {
        ctx.fillStyle = "#F4F4F5";
      }
      ctx.textAlign = "left";
      ctx.textBaseline = "middle";
      ctx.fillText(w.text, x, y);
      x += w.width + spaceW;
    }
  }
  ctx.restore();
}

function generateBgmAndSfxWav(wavPath, tpl, durationMs, sfxEvents) {
  const sampleRate = 48000;
  const channels = 2;
  const numSamples = Math.round((durationMs / 1000) * sampleRate);
  const pcmL = new Float32Array(numSamples);
  const pcmR = new Float32Array(numSamples);

  const beatSec = 60 / Math.max(76, tpl.bgmBpm);
  const chordRoots =
    tpl.bgmMood === "lofi_rhodes"
      ? [220.0, 174.61, 261.63, 196.0]
      : tpl.bgmMood === "ambient_pulse"
        ? [196.0, 220.0, 293.66, 246.94]
        : [146.83, 174.61, 220.0, 196.0];

  for (let i = 0; i < numSamples; i++) {
    const t = i / sampleRate;
    const chordIdx = Math.floor((t / beatSec) / 2) % chordRoots.length;
    const f0 = chordRoots[chordIdx];
    const barLocal = (t % (beatSec * 2)) / (beatSec * 2);
    const beatLocal = (t % beatSec) / beatSec;

    const padEnv = 0.7 + 0.3 * Math.sin(barLocal * Math.PI);
    const tone =
      0.44 * Math.sin(2 * Math.PI * f0 * t) +
      0.26 * Math.sin(2 * Math.PI * (f0 * 1.498) * t) +
      0.16 * Math.sin(2 * Math.PI * (f0 * 1.782) * t + 0.5);
    const kickEnv = Math.exp(-beatLocal * 22);
    const kick = 0.14 * Math.sin(2 * Math.PI * (54 + 72 * kickEnv) * t) * kickEnv;
    const fade = Math.min(1, t / 0.45) * Math.min(1, Math.max(0, (durationMs / 1000 - t) / 0.8));

    let l = (0.14 * tone * padEnv + kick) * fade;
    let r = (0.14 * tone * padEnv * (0.96 + 0.04 * Math.cos(t * 2)) + kick) * fade;

    for (const ev of sfxEvents) {
      const dt = t - ev.atSec;
      if (dt >= 0 && dt < 0.28) {
        if (ev.type === "pop") {
          const env = Math.exp(-dt * 42);
          const sfx = 0.26 * Math.sin(2 * Math.PI * (680 - dt * 1600) * dt) * env;
          l += sfx;
          r += sfx;
        } else if (ev.type === "chime") {
          const env = Math.exp(-dt * 9);
          const sfx = 0.2 * (Math.sin(2 * Math.PI * 880 * dt) + 0.5 * Math.sin(2 * Math.PI * 1318.5 * dt)) * env;
          l += sfx;
          r += sfx * 0.92;
        } else {
          const env = Math.sin((dt / 0.22) * Math.PI);
          const noise = Math.sin(dt * 4321.7) * Math.cos(dt * 1987.3);
          const sfx = dt < 0.22 ? 0.12 * noise * env : 0;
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
  buf.writeUInt16LE(1, 20);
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

function buildPreCutMaster(inputMov, masterVideoPath, mobileIr) {
  const clips = mobileIr.clips;
  const vParts = [];
  const aParts = [];
  clips.forEach((c, idx) => {
    const s = (c.sourceStartMs / 1000).toFixed(4);
    const e = (c.sourceEndMs / 1000).toFixed(4);
    vParts.push(`[0:v]trim=start=${s}:end=${e},setpts=PTS-STARTPTS[v${idx}]`);
    aParts.push(`[0:a]atrim=start=${s}:end=${e},asetpts=PTS-STARTPTS[a${idx}]`);
  });
  const concatInV = clips.map((_, i) => `[v${i}]`).join("");
  const concatInA = clips.map((_, i) => `[a${i}]`).join("");
  const filterComplex = [
    ...vParts,
    ...aParts,
    `${concatInV}concat=n=${clips.length}:v=1:a=0,fps=${FPS},scale=${W}:${H}:flags=lanczos,unsharp=3:3:0.35[vout]`,
    `${concatInA}concat=n=${clips.length}:v=0:a=1,highpass=f=85,acompressor=threshold=-20dB:ratio=3:attack=8:release=120,loudnorm=I=-15:TP=-1.5:LRA=9[aout]`,
  ].join(";");

  execFileSync(
    FFMPEG_BIN,
    [
      "-y",
      "-i",
      inputMov,
      "-filter_complex",
      filterComplex,
      "-map",
      "[vout]",
      "-map",
      "[aout]",
      "-c:v",
      "libx264",
      "-preset",
      "fast",
      "-crf",
      "17",
      "-pix_fmt",
      "yuv420p",
      "-c:a",
      "pcm_s16le",
      "-ar",
      "48000",
      "-ac",
      "2",
      masterVideoPath,
    ],
    { stdio: "pipe" }
  );
}

function renderEditedTemplateVideo({ masterVideoPath, mp4Path, bgmWavPath, mobileIr, mergedCaptions, tpl, canvas, ctx }) {
  const scenes = mobileIr.scenes2d;
  const totalFrames = Math.max(1, Math.round((mobileIr.durationMs / 1000) * FPS));
  const splitScene = scenes.find((s) => s.videoSlot?.layout === "split_bottom");
  const sSplitS = splitScene ? (splitScene.startMs / 1000).toFixed(3) : "9999";
  const sSplitE = splitScene ? (splitScene.endMs / 1000).toFixed(3) : "9999";
  const splitTopPx = Math.round(H * (splitScene?.videoSlot?.splitRatio ?? 0.44)); // 845px
  const botH = H - splitTopPx; // 1075px

  // Crop bottom/speaker region y=760..1835 so cap, eyes, mouth, beard & hand gestures sit centered below the split wave
  const isWarm = /cream|ivory|champagne|memo|bold|financier/i.test(tpl.id);
  const sat = isWarm ? "1.06" : "1.02";

  // Execute MobileEditIR punch-in zooms cleanly on fullscreen video windows
  const zooms = (mobileIr.zooms ?? []).slice(0, 2);
  let zoomChain = `[0:v]split=2[vfullBase][vsplitSrc]`;
  const postSplitParts = [
    `[vsplitSrc]crop=${W}:${botH}:0:760[vsplitCrop]`,
  ];
  let vFullLabel = "vfullBase";
  if (zooms.length > 0) {
    const z0 = zooms[0];
    const zw = Math.round(W / z0.scale) & ~1;
    const zh = Math.round(H / z0.scale) & ~1;
    const zx = Math.round((W - zw) * (z0.centerX ?? 0.5));
    const zy = Math.round((H - zh) * (z0.centerY ?? 0.42));
    const zs = (z0.startMs / 1000).toFixed(3);
    const ze = (z0.endMs / 1000).toFixed(3);
    postSplitParts.push(
      `[${vFullLabel}]split=2[vzBase0][vzSrc0]`,
      `[vzSrc0]crop=${zw}:${zh}:${zx}:${zy},scale=${W}:${H}:flags=lanczos[vzUp0]`,
      `[vzBase0][vzUp0]overlay=0:0:enable='between(t,${zs},${ze})'[vfullZoom0]`
    );
    vFullLabel = "vfullZoom0";
  }

  const videoFilter = [
    zoomChain,
    ...postSplitParts,
    `[${vFullLabel}][vsplitCrop]overlay=0:${splitTopPx}:enable='between(t,${sSplitS},${sSplitE})'[vframed]`,
    `[vframed]eq=contrast=1.06:brightness=0.02:saturation=${sat}[vgraded]`,
    `[vgraded][1:v]overlay=0:0:format=auto[vout]`,
    `[0:a]asplit=2[a_sc][a_mix]`,
    `[2:a]volume=0.35[bgm]`,
    `[bgm][a_sc]sidechaincompress=threshold=0.06:ratio=5:attack=15:release=260[bgmduck]`,
    `[a_mix][bgmduck]amix=inputs=2:duration=first:normalize=0,alimiter=limit=0.92[aout]`,
  ].join(";");

  return new Promise((resolve, reject) => {
    const proc = spawn(
      FFMPEG_BIN,
      [
        "-y",
        "-i",
        masterVideoPath,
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
        bgmWavPath,
        "-filter_complex",
        videoFilter,
        "-map",
        "[vout]",
        "-map",
        "[aout]",
        "-c:v",
        "libx264",
        "-preset",
        "veryfast",
        "-crf",
        "20",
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
      ],
      { stdio: ["pipe", "ignore", "pipe"] }
    );

    let errLog = "";
    let closed = false;
    proc.stdin.on("error", () => {});
    proc.stderr.on("data", (d) => {
      errLog += d.toString();
    });
    proc.on("error", reject);
    proc.on("close", (code) => {
      closed = true;
      if (code === 0) resolve();
      else reject(new Error(`ffmpeg exited ${code}: ${errLog.slice(-800)}`));
    });

    (async () => {
      let lastKey = "";
      let cachedBuf = null;
      for (let f = 0; f < totalFrames && !closed; f++) {
        const tMs = (f / FPS) * 1000;
        const active = scenes.find((s) => tMs >= s.startMs && tMs < s.endMs) || scenes[scenes.length - 1];
        const sceneRelMs = tMs - active.startMs;
        const sceneDurMs = Math.max(1, active.endMs - active.startMs);

        // Compute deterministic caption state + whether scene animation has settled
        const seg = active.role === "cta_outro" ? null : mergedCaptions.find((c) => tMs >= c.startMs && tMs < c.endMs);
        const capWord = seg
          ? (() => {
              const words = seg.text.split(/\s+/).filter(Boolean);
              const dur = Math.max(1, seg.endMs - seg.startMs);
              return Math.min(words.length - 1, Math.floor((Math.max(0, tMs - seg.startMs) / dur) * words.length));
            })()
          : -1;
        const settled = sceneRelMs > 1650 && active.nodes.every((n) => n.type !== "waveform");
        const stateKey = settled ? `STATIC:${active.id}:${seg?.startMs ?? -1}:${capWord}` : `ANIM:${f}`;

        if (!cachedBuf || stateKey !== lastKey) {
          ctx.clearRect(0, 0, W, H);
          drawBackdrop(ctx, active, tpl);
          drawSplitWave(ctx, active, tpl);

          const fadeDur = Math.min(180, active.enter?.durationMs ?? 180);
          const fadeAlpha = fadeDur > 0 ? Math.min(1, sceneRelMs / fadeDur) : 1;
          ctx.save();
          ctx.globalAlpha = fadeAlpha;
          for (const node of active.nodes) {
            drawNode(ctx, node, sceneRelMs, sceneDurMs, tpl);
          }
          ctx.restore();

          drawCaptionPillOverVideo(ctx, mergedCaptions, tpl, tMs, active);
          cachedBuf = Buffer.from(canvas.data());
          lastKey = stateKey;
        }

        if (!closed && !proc.stdin.write(cachedBuf)) {
          await new Promise((r) => proc.stdin.once("drain", r));
        }
      }
      if (!closed) proc.stdin.end();
    })().catch((e) => {
      if (!closed) reject(e);
    });
  });
}

async function generateMp4ContactSheet(mp4Path, sheetPath, durationSec) {
  const stepFps = (16 / Math.max(8, durationSec - 0.12)).toFixed(4);
  execFileSync(
    FFMPEG_BIN,
    [
      "-y",
      "-i",
      mp4Path,
      "-vf",
      `fps=${stepFps},scale=270:480,tile=4x4`,
      "-frames:v",
      "1",
      "-q:v",
      "4",
      sheetPath,
    ],
    { stdio: "pipe" }
  );
}

function verifyOutputMp4(mp4Path, expectedDurSec) {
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
  assert.ok(v && v.codec_name === "h264" && v.width === W && v.height === H, `Bad video stream in ${mp4Path}`);
  assert.ok(a && a.codec_name === "aac" && Number(a.sample_rate) === 48000 && Number(a.channels) === 2, `Bad audio stream in ${mp4Path}`);
  const dur = Number.parseFloat(info.format?.duration || "0");
  assert.ok(dur >= Math.max(15, expectedDurSec - 1.5), `Unexpected duration ${dur}s (expected ~${expectedDurSec.toFixed(1)}s)`);
}

async function main() {
  registerFonts();
  fs.mkdirSync(OUT_DIR, { recursive: true });

  const inputArg = process.argv.find((a) => a.startsWith("--input="));
  const inputMov = inputArg ? inputArg.slice("--input=".length) : DEFAULT_INPUT;
  assert.ok(fs.existsSync(inputMov), `Input video not found: ${inputMov}`);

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

  const tmpDir = path.join(OUT_DIR, "_tmp");
  fs.mkdirSync(tmpDir, { recursive: true });

  console.log("1. Running TelemetryExtractor on source video...");
  const telemetry = await TelemetryExtractor.extract(inputMov, tmpDir);
  const rawDurSec = telemetry.duration.value / telemetry.duration.timescale;
  console.log(`   Duration=${rawDurSec.toFixed(2)}s, silences=${telemetry.silenceGaps.length}`);

  const canvas = createCanvas(W, H);
  const ctx = canvas.getContext("2d");

  const masterPath = path.join(tmpDir, "precut_master_1080x1920.mov");
  const sampleEdit = compileTemplateEdit(PRO_2D_TEMPLATES[0], rawDurSec, telemetry.silenceGaps);
  const regenerateMaster = process.argv.includes("--rebuild-master") || !fs.existsSync(masterPath) || fs.statSync(masterPath).size < 100000;
  if (regenerateMaster) {
    console.log(
      `2. Pre-cutting silences & mastering voice/1080x1920 track (${sampleEdit.mobileIr.clips.length} speech clips -> ${(sampleEdit.mobileIr.durationMs / 1000).toFixed(2)}s)...`
    );
    buildPreCutMaster(inputMov, masterPath, sampleEdit.mobileIr);
  }

  const selected = PRO_2D_TEMPLATES.map((tpl, idx) => ({ tpl, index: idx + 1 })).filter(
    ({ tpl }) => !filterSet || filterSet.has(tpl.id)
  );

  const manifestPath = path.join(OUT_DIR, "manifest.json");
  const existing = fs.existsSync(manifestPath)
    ? new Map(JSON.parse(fs.readFileSync(manifestPath, "utf8")).map((e) => [e.id, e]))
    : new Map();
  const manifestMap = new Map(existing);

  const concArg = process.argv.find((a) => a.startsWith("--concurrency="));
  const concurrency = Math.max(1, Math.min(4, Number.parseInt(concArg ? concArg.slice("--concurrency=".length) : "2", 10) || 2));

  let cursor = 0;
  async function worker() {
    const wCanvas = createCanvas(W, H);
    const wCtx = wCanvas.getContext("2d");
    while (true) {
      const idx = cursor++;
      if (idx >= selected.length) break;
      const { tpl, index } = selected[idx];
      const numStr = String(index).padStart(2, "0");
      const edit = compileTemplateEdit(tpl, rawDurSec, telemetry.silenceGaps);
      for (const sc of edit.mobileIr.scenes2d) {
        Scene2DSchema.parse(sc);
      }

      const mp4Name = `${numStr}_${tpl.id}.mp4`;
      const sheetName = `sheet_${numStr}_${tpl.id}.jpg`;
      const irName = `${numStr}_${tpl.id}_mobile_edit_ir.json`;
      const mp4Path = path.join(OUT_DIR, mp4Name);
      const sheetPath = path.join(OUT_DIR, sheetName);
      const wavPath = path.join(tmpDir, `bgm_${tpl.id}.wav`);

      const sfxEvents = [
        { atSec: 0.15, type: "pop" },
        { atSec: edit.mobileIr.scenes2d[1].startMs / 1000, type: "whoosh" },
        { atSec: edit.mobileIr.scenes2d[2].startMs / 1000, type: "whoosh" },
        { atSec: edit.mobileIr.scenes2d[3].startMs / 1000, type: "chime" },
      ];
      generateBgmAndSfxWav(wavPath, tpl, edit.mobileIr.durationMs, sfxEvents);

      console.log(`[${numStr}/20] Rendering ${mp4Name} (${edit.mobileIr.scenes2d.length} Scene2D acts, ${edit.mergedCaptions.length} captions)...`);
      await renderEditedTemplateVideo({
        masterVideoPath: masterPath,
        mp4Path,
        bgmWavPath: wavPath,
        mobileIr: edit.mobileIr,
        mergedCaptions: edit.mergedCaptions,
        tpl,
        canvas: wCanvas,
        ctx: wCtx,
      });

      await generateMp4ContactSheet(mp4Path, sheetPath, edit.mobileIr.durationMs / 1000);
      verifyOutputMp4(mp4Path, edit.mobileIr.durationMs / 1000);
      if (fs.existsSync(wavPath)) fs.unlinkSync(wavPath);

      fs.writeFileSync(path.join(OUT_DIR, irName), JSON.stringify(edit.mobileIr, null, 2));
      const bytes = fs.statSync(mp4Path).size;
      console.log(`        [${numStr}/20] OK ${(bytes / (1024 * 1024)).toFixed(2)} MB | ${sheetName}`);
      manifestMap.set(tpl.id, {
        index,
        id: tpl.id,
        name: tpl.name,
        category: tpl.category,
        mp4: mp4Name,
        sheet: sheetName,
        mobileIr: irName,
        bytes,
        durationSec: +(edit.mobileIr.durationMs / 1000).toFixed(2),
      });
    }
  }

  await Promise.all(Array.from({ length: Math.min(concurrency, Math.max(1, selected.length)) }, () => worker()));

  const ordered = PRO_2D_TEMPLATES.map((t) => manifestMap.get(t.id)).filter(Boolean);
  fs.writeFileSync(manifestPath, JSON.stringify(ordered, null, 2));
  console.log(`\nRendered & verified ${selected.length} edited reel(s) -> ${OUT_DIR}`);
}

main().catch((err) => {
  console.error("FATAL:", err?.message || String(err), err?.issues || "");
  if (err?.stack) console.error(err.stack);
  process.exit(1);
});

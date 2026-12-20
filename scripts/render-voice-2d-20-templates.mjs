/**
 * Renders full 2D motion graphic videos across all 20 Pro Templates (plus 16:9 & 1:1 formats)
 * using ONLY the speaker voice audio from the input video (zero speaker camera frames),
 * Local Gemma 4 E2B (LiteRT-LM) generated storyBeats, @workspace/video-contracts,
 * @workspace/video-engine-runtime (TelemetryExtractor), Skia Scene2D/CaptionV2 compositing,
 * and sidechain-ducked 48kHz BGM + beat-locked SFX.
 *
 * Usage:
 *   npx tsx scripts/render-voice-2d-20-templates.mjs --filter=obsidian_minimal,warm_cream_editorial --with-formats
 *   npx tsx scripts/render-voice-2d-20-templates.mjs --with-formats
 */

import fs from "node:fs";
import path from "node:path";
import assert from "node:assert/strict";
import { spawn, execFileSync } from "node:child_process";
import { createRequire } from "node:module";
import { fileURLToPath } from "node:url";

import {
  PRO_2D_TEMPLATES,
  buildBeatDrivenFull2dScenes,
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
const OUT_DIR = path.join(ROOT, "apps/frontend/build/voice-full-2d-20-templates");
const DEFAULT_PLANS =
  "C:\\Users\\saavi\\.gemini\\antigravity\\brain\\a9b44c24-f3da-4c5f-b1e5-901db6b0ace0\\scratch\\gemma4_plans.json";
const DEFAULT_INPUT =
  "C:\\Users\\saavi\\.gemini\\antigravity\\brain\\a9b44c24-f3da-4c5f-b1e5-901db6b0ace0\\.user_uploaded\\media_1797723237960_cae35bd5.mov";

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

const FPS = 30;

function aspectDimensions(aspect) {
  switch (aspect) {
    case "16:9":
      return { w: 1920, h: 1080 };
    case "1:1":
      return { w: 1080, h: 1080 };
    case "4:5":
      return { w: 1080, h: 1350 };
    default:
      return { w: 1080, h: 1920 };
  }
}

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

function isDarkHex(raw) {
  const c = parseCssColor(raw);
  if (!c) return true;
  const lum = (0.299 * c.r + 0.587 * c.g + 0.114 * c.b) / 255;
  return lum < 0.5;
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

function probeMedia(inputPath) {
  const raw = execFileSync(
    FFPROBE_BIN,
    ["-v", "error", "-show_entries", "format=duration:stream=codec_type,codec_name,width,height,sample_rate,channels", "-of", "json", inputPath],
    { encoding: "utf-8" }
  );
  const parsed = JSON.parse(raw);
  const durSec = Number.parseFloat(parsed.format?.duration ?? "67");
  return { durationSec: durSec, streams: parsed.streams ?? [] };
}

function selectGemma4PlanForTemplate(allPlans, tpl, aspect) {
  if (aspect === "16:9" && allPlans.Minimal_16x9) {
    return allPlans.Minimal_16x9;
  }
  return (
    allPlans[tpl.id] ||
    allPlans[tpl.category] ||
    allPlans.Minimal ||
    Object.values(allPlans)[0]
  );
}

function normalizeAndAlignBeats(rawPlan, durationMs, tpl) {
  const rawBeats = Array.isArray(rawPlan?.storyBeats) ? rawPlan.storyBeats : [];
  const targetCount = Math.max(6, Math.min(12, rawBeats.length || 9));
  const cleaned = [];
  const altTypes = ["concept", "counter", "barChart", "lineChart", "flowchart", "checklist", "comparison", "waveform", "callout"];

  const seenMiddleTypes = new Set();
  const preferredUnused = ["counter", "waveform", "lineChart", "barChart", "flowchart", "checklist", "comparison", "concept"];

  for (let i = 0; i < targetCount; i++) {
    const rb = rawBeats[i] ?? {};
    const startMs = Math.round((durationMs * i) / targetCount);
    const endMs = Math.round((durationMs * (i + 1)) / targetCount);
    let vt = rb.visualType || altTypes[i % altTypes.length];
    if (i === 0) vt = "hook";
    else if (i === targetCount - 1) vt = "cta";
    else {
      if (seenMiddleTypes.has(vt) || (cleaned.length > 0 && vt === cleaned[cleaned.length - 1].visualType)) {
        const fresh = preferredUnused.find((cand) => !seenMiddleTypes.has(cand) && cand !== cleaned[cleaned.length - 1]?.visualType);
        vt = fresh || altTypes[(altTypes.indexOf(vt) + 1) % altTypes.length];
      }
      seenMiddleTypes.add(vt);
    }

    let val = typeof rb.value === "string" ? rb.value.trim() : "";
    if (vt === "counter") {
      if (!val || !/\d/.test(val) || val.length > 9 || /^0%$/i.test(val)) {
        val = rawPlan?.metricValue && /\d/.test(rawPlan.metricValue) && rawPlan.metricValue.length <= 8
          ? rawPlan.metricValue
          : "3.2x";
      }
    } else if (vt === "cta" && (!val || val.length < 12 || /^next/i.test(val))) {
      val = (rawPlan?.ctaText && rawPlan.ctaText.trim().length >= 8 ? rawPlan.ctaText.trim() : rb.subline) || "FOLLOW FOR PART 2";
    }

    const items = Array.isArray(rb.items)
      ? rb.items.map((x) => String(x).trim()).filter(Boolean)
      : [];
    const points = Array.isArray(rb.points)
      ? rb.points.map((x) => Number(x)).filter((n) => Number.isFinite(n))
      : [];

    cleaned.push({
      startMs,
      endMs: i === targetCount - 1 ? durationMs : endMs,
      visualType: vt,
      kicker: (rb.kicker || (i === 0 ? tpl.name : `ACT ${String(i + 1).padStart(2, "0")}`)).trim(),
      headline: (rb.headline || rawPlan?.title || "Creative First").trim(),
      subline: (rb.subline || "").trim(),
      value: val,
      items: items.length > 0 ? items : ["Spot policy triggers", "Smart creative design", "Align landing page"],
      points: points.length >= 2 ? points : [22, 41, 58, 76, 94],
      iconConcept: rb.iconConcept || "spark",
      leftLabel: (rb.leftLabel || "Banned Claims").trim(),
      rightLabel: (rb.rightLabel || "Smart Creative").trim(),
      sfx: rb.sfx || (i === 0 ? "whoosh" : i === targetCount - 1 ? "chime" : "pop"),
    });
  }
  return cleaned;
}

function buildVoiceOnlyFull2dProject(rawDurSec, silenceGaps, tpl, gemmaPlan, aspect) {
  const { w: W, h: H } = aspectDimensions(aspect);
  const sourceWords = expandPhrasesToWords(SOURCE_PHRASES);
  const rawDurMs = Math.round(rawDurSec * 1000);
  const baseIR = editIRFromMobileMedia(
    {
      assetId: "primary",
      durationMs: rawDurMs,
      width: W,
      height: H,
      fps: FPS,
      words: sourceWords,
    },
    `voice_full2d_${tpl.id}_${aspect.replace(":", "x")}`,
    gemmaPlan.title || tpl.name
  );

  // Pass 1: EditIRCompiler ripple-trims dead silences >= 0.48s
  const cutOps = [];
  if (rawDurSec > 10) {
    cutOps.push({ type: "removeRange", startSec: 0, durationSec: 0.44, reason: "Trim dead opening pause" });
  }
  for (const gap of silenceGaps) {
    const gs = gap.timeRange.start.value / gap.timeRange.start.timescale;
    const gd = gap.timeRange.duration.value / gap.timeRange.duration.timescale;
    if (gs > 1.0 && gs + gd < rawDurSec - 1.2 && gd >= 0.48) {
      const cutStart = +(gs + 0.12).toFixed(3);
      const cutDur = +(gd - 0.23).toFixed(3);
      if (cutDur >= 0.24) {
        cutOps.push({ type: "removeRange", startSec: cutStart, durationSec: cutDur, reason: `Tighten ${gd.toFixed(2)}s pause` });
      }
    }
  }
  if (rawDurSec > 66.75) {
    cutOps.push({
      type: "removeRange",
      startSec: 66.7,
      durationSec: +(rawDurSec - 66.7).toFixed(3),
      reason: "Trim trailing silence",
    });
  }

  const intentObj = {
    platform: aspect === "16:9" ? "youtube" : "instagram",
    aspectRatio: aspect,
    resolution: { width: W, height: H },
    stylePreset: "CUSTOM",
    energy: "medium",
    pacing: "dynamic",
  };

  const pass1 = EditIRCompiler.compile(
    baseIR,
    CreativeEditPlanSchema.parse({
      intent: intentObj,
      explanation: "Pass 1: Voice silence tightening",
      operations: cutOps,
    })
  );

  const pass2Ops = [
    { type: "addBackgroundMusic", query: `${tpl.bgmMood} beat`, volumeDb: -16, duckUnderSpeech: true, duckDb: -14, fadeInSec: 0.4, fadeOutSec: 0.8 },
    { type: "duckAudio", enabled: true, duckDb: -14 },
  ];
  const compiled = EditIRCompiler.compile(
    pass1.updatedEditIR,
    CreativeEditPlanSchema.parse({
      intent: intentObj,
      explanation: `Apply voice-only full-2D ${tpl.name} (${aspect}) motion graphics`,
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
  assert(mobileIr.clips.length >= 1, "Must keep voice speech clips after silence trim");

  // Zero camera footage mode: pure 2D canvas background + local voiceover track
  mobileIr.canvas = { ...mobileIr.canvas, width: W, height: H, aspect, fps: FPS, background: tpl.bg };

  // Remap spoken captions across kept voice clips
  const captionSegs = [];
  for (const clip of mobileIr.clips) {
    const srcS = clip.sourceStartMs / 1000;
    const srcE = clip.sourceEndMs / 1000;
    const tlOffsetMs = clip.timelineStartMs - clip.sourceStartMs;
    for (const ph of SOURCE_PHRASES) {
      const ovS = Math.max(ph.start, srcS);
      const ovE = Math.min(ph.end, srcE);
      if (ovE - ovS >= 0.32) {
        captionSegs.push({
          startMs: Math.max(0, Math.round(ovS * 1000 + tlOffsetMs)),
          endMs: Math.max(100, Math.round(ovE * 1000 + tlOffsetMs)),
          text: ph.text,
        });
      }
    }
  }
  const mergedCaptions = [];
  for (const seg of captionSegs) {
    const prev = mergedCaptions[mergedCaptions.length - 1];
    if (prev && prev.text === seg.text && seg.startMs - prev.endMs < 250) {
      prev.endMs = seg.endMs;
    } else {
      mergedCaptions.push({ ...seg });
    }
  }

  const beats = normalizeAndAlignBeats(gemmaPlan, mobileIr.durationMs, tpl);
  const scenes2d = buildBeatDrivenFull2dScenes({
    templateId: tpl.id,
    aspect,
    beats,
  }).map((sc) => ({ ...sc, role: undefined }));
  for (const sc of scenes2d) {
    Scene2DSchema.parse(sc);
  }
  mobileIr.scenes2d = scenes2d;
  MobileEditIRSchema.parse(mobileIr);

  const sfxEvents = beats.map((b, i) => ({
    atSec: +(b.startMs / 1000).toFixed(2),
    type: b.sfx || (i === 0 ? "whoosh" : i === beats.length - 1 ? "chime" : "pop"),
  }));

  return { mobileIr, mergedCaptions, beats, sfxEvents };
}

function buildPreCutVoiceAudio(inputMov, masterAudioPath, mobileIr) {
  const clips = mobileIr.clips;
  const aParts = [];
  clips.forEach((c, idx) => {
    const s = (c.sourceStartMs / 1000).toFixed(4);
    const e = (c.sourceEndMs / 1000).toFixed(4);
    aParts.push(`[0:a]atrim=start=${s}:end=${e},asetpts=PTS-STARTPTS[a${idx}]`);
  });
  const concatInA = clips.map((_, i) => `[a${i}]`).join("");
  const filterComplex = [
    ...aParts,
    `${concatInA}concat=n=${clips.length}:v=0:a=1,highpass=f=85,acompressor=threshold=-20dB:ratio=3:attack=8:release=120,loudnorm=I=-15:TP=-1.5:LRA=9[aout]`,
  ].join(";");

  execFileSync(
    FFMPEG_BIN,
    ["-y", "-i", inputMov, "-filter_complex", filterComplex, "-map", "[aout]", "-c:a", "pcm_s16le", "-ar", "48000", "-ac", "2", masterAudioPath],
    { stdio: "pipe" }
  );
}

function drawBackdrop(ctx, scene, tpl, W, H) {
  const bd = scene.backdrop;
  if (!bd || bd.mode === "transparent") {
    ctx.fillStyle = tpl.bg;
    ctx.fillRect(0, 0, W, H);
    return;
  }
  ctx.save();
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
    const rad = Math.max(160, (bd.glowRadius ?? 0.65) * Math.max(W, H));
    const acc = bd.accentColor || tpl.accent;
    const g = ctx.createRadialGradient(gx, gy, 0, gx, gy, rad);
    g.addColorStop(0, rgbaStr(acc, 0.17));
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

function drawNode(ctx, node, sceneRelMs, sceneDurMs, tpl, W, H) {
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

    case "circle": {
      const r = Math.min(bw, bh) / 2;
      if (node.fill) {
        ctx.fillStyle = rgbaStr(node.fill, 1);
        ctx.beginPath();
        ctx.arc(0, 0, r, 0, Math.PI * 2);
        ctx.fill();
      }
      if (node.stroke && (node.strokeWidthPx ?? 0) > 0) {
        ctx.strokeStyle = rgbaStr(node.stroke, 1);
        ctx.lineWidth = node.strokeWidthPx;
        ctx.beginPath();
        ctx.arc(0, 0, r, 0, Math.PI * 2);
        ctx.stroke();
      }
      break;
    }

    case "arc":
    case "ring": {
      const r = Math.min(bw, bh) / 2;
      const sweepDeg = (node.sweepAngleDeg ?? 300) * pose.progress;
      ctx.strokeStyle = rgbaStr(node.stroke || tpl.accent, 1);
      ctx.lineWidth = node.strokeWidthPx ?? 8;
      ctx.lineCap = "round";
      ctx.beginPath();
      ctx.arc(0, 0, r, -Math.PI / 2, -Math.PI / 2 + (sweepDeg * Math.PI) / 180);
      ctx.stroke();
      break;
    }

    case "line":
    case "arrow": {
      const drawP = pose.progress;
      const x0 = -bw / 2;
      const x1 = -bw / 2 + bw * drawP;
      ctx.strokeStyle = rgbaStr(node.stroke || tpl.accent, 1);
      ctx.lineWidth = node.strokeWidthPx ?? 5;
      ctx.lineCap = "round";
      ctx.beginPath();
      ctx.moveTo(x0, 0);
      ctx.lineTo(x1, 0);
      if (node.type === "arrow" && drawP > 0.7) {
        ctx.moveTo(x1 - 14, -10);
        ctx.lineTo(x1, 0);
        ctx.lineTo(x1 - 14, 10);
      }
      ctx.stroke();
      break;
    }

    case "svgPath": {
      if (node.pathData) {
        const vw = Math.max(1, node.viewBoxWidth ?? 100);
        const vh = Math.max(1, node.viewBoxHeight ?? 100);
        ctx.save();
        ctx.translate(-bw / 2, -bh / 2);
        ctx.scale(bw / vw, bh / vh);
        const p2d = new Path2D(node.pathData);
        if (node.fill) {
          ctx.fillStyle = rgbaStr(node.fill, 1);
          ctx.fill(p2d);
        }
        ctx.strokeStyle = rgbaStr(node.stroke || tpl.ink, 1);
        ctx.lineWidth = (node.strokeWidthPx ?? 6) * (vw / Math.max(1, bw));
        ctx.lineCap = "round";
        ctx.lineJoin = "round";
        ctx.stroke(p2d);
        ctx.restore();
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
        ctx.font = fontSpec(700, node.fontSizePx ?? 24, node.fontFamily || tpl.fontMono);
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
      ctx.font = fontSpec(node.fontWeight ?? 700, node.fontSizePx ?? 28, node.fontFamily || tpl.fontMono);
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
        ctx.font = fontSpec(600, 23, tpl.fontBody);
        const subLines = wrapTextLines(ctx, node.subtext, bw);
        ctx.fillText(subLines[0] || node.subtext, 0, 42);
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
        const topPad = 56;
        const bottomPad = 58;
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

          ctx.fillStyle = rgbaStr(node.textColor || tpl.inkMuted, it.highlight ? 1 : 0.78);
          ctx.font = fontSpec(it.highlight ? 700 : 500, 21, tpl.fontMono);
          ctx.textAlign = "center";
          ctx.textBaseline = "top";
          ctx.fillText(it.label, cx, baseY + 14);
        }
      }
      break;
    }

    case "lineChart": {
      const pts = node.points ?? [];
      if (pts.length >= 2) {
        const r = node.radiusPx ?? 16;
        if (node.fill) {
          ctx.fillStyle = rgbaStr(node.fill, 1);
          ctx.beginPath();
          ctx.roundRect(-bw / 2, -bh / 2, bw, bh, r);
          ctx.fill();
        }
        if (node.stroke && (node.strokeWidthPx ?? 0) > 0) {
          ctx.strokeStyle = rgbaStr(node.stroke, 1);
          ctx.lineWidth = Math.min(2, node.strokeWidthPx);
          ctx.beginPath();
          ctx.roundRect(-bw / 2, -bh / 2, bw, bh, r);
          ctx.stroke();
        }
        const padX = 48;
        const padY = 44;
        const cw = bw - padX * 2;
        const ch = bh - padY * 2;
        const minV = Math.min(...pts);
        const maxV = Math.max(...pts);
        const span = Math.max(1e-5, maxV - minV);

        // Baseline horizontal guides
        ctx.strokeStyle = rgbaStr(node.textColor || tpl.ink, 0.08);
        ctx.lineWidth = 1.5;
        for (let g = 1; g <= 3; g++) {
          const gy = bh / 2 - padY - (ch * g) / 3.5;
          ctx.beginPath();
          ctx.moveTo(-bw / 2 + padX, gy);
          ctx.lineTo(bw / 2 - padX, gy);
          ctx.stroke();
        }

        const coords = pts.map((v, idx) => ({
          px: -bw / 2 + padX + (cw * idx) / (pts.length - 1),
          py: bh / 2 - padY - ((v - minV) / span) * ch,
        }));

        const maxIdxFloat = pose.progress * (coords.length - 1);
        const fullCount = Math.floor(maxIdxFloat);
        const frac = maxIdxFloat - fullCount;

        const partialPts = coords.slice(0, fullCount + 1);
        if (fullCount < coords.length - 1 && frac > 0) {
          const a = coords[fullCount];
          const b = coords[fullCount + 1];
          partialPts.push({ px: a.px + (b.px - a.px) * frac, py: a.py + (b.py - a.py) * frac });
        }

        if (partialPts.length >= 2) {
          const acc = node.accentColor || tpl.accent;
          const areaGrad = ctx.createLinearGradient(0, -bh / 2 + padY, 0, bh / 2 - padY);
          areaGrad.addColorStop(0, rgbaStr(acc, 0.28));
          areaGrad.addColorStop(1, rgbaStr(acc, 0.01));
          ctx.fillStyle = areaGrad;
          ctx.beginPath();
          ctx.moveTo(partialPts[0].px, bh / 2 - padY);
          for (const pt of partialPts) ctx.lineTo(pt.px, pt.py);
          ctx.lineTo(partialPts[partialPts.length - 1].px, bh / 2 - padY);
          ctx.closePath();
          ctx.fill();

          ctx.strokeStyle = rgbaStr(acc, 1);
          ctx.lineWidth = node.strokeWidthPx ?? 5;
          ctx.lineCap = "round";
          ctx.lineJoin = "round";
          ctx.beginPath();
          ctx.moveTo(partialPts[0].px, partialPts[0].py);
          for (let i = 1; i < partialPts.length; i++) {
            ctx.lineTo(partialPts[i].px, partialPts[i].py);
          }
          ctx.stroke();

          const tail = partialPts[partialPts.length - 1];
          ctx.fillStyle = rgbaStr(acc, 0.26);
          ctx.beginPath();
          ctx.arc(tail.px, tail.py, 15, 0, Math.PI * 2);
          ctx.fill();
          ctx.fillStyle = rgbaStr(acc, 1);
          ctx.beginPath();
          ctx.arc(tail.px, tail.py, 7, 0, Math.PI * 2);
          ctx.fill();
        }
      }
      break;
    }

    case "waveform": {
      const n = Math.max(8, node.barsCount ?? 24);
      const slot = bw / n;
      const barW = Math.max(6, slot * 0.56);
      const rad = barW / 2;
      ctx.fillStyle = rgbaStr(node.accentColor || tpl.accent, 0.92);
      for (let i = 0; i < n; i++) {
        const phase = localMs * 0.006 + i * 0.55;
        const amp = 0.28 + 0.72 * Math.abs(Math.sin(phase) * Math.cos(phase * 0.43 + i * 0.2));
        const hBar = Math.max(10, bh * amp);
        const bx = -bw / 2 + slot * (i + 0.5) - barW / 2;
        ctx.beginPath();
        ctx.roundRect(bx, -hBar / 2, barW, hBar, rad);
        ctx.fill();
      }
      break;
    }

    case "checklist": {
      const rows = node.rows ?? [];
      const r = node.radiusPx ?? 20;
      if (node.fill) {
        ctx.shadowBlur = 24;
        ctx.shadowColor = "rgba(0,0,0,0.22)";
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
        ctx.font = fontSpec(700, 23, tpl.fontMono);
        ctx.textAlign = "left";
        ctx.textBaseline = "top";
        ctx.fillText(node.kicker.toUpperCase(), -bw / 2 + padX, yCursor);
        yCursor += 46;
      }
      const availH = bh / 2 - 24 - yCursor;
      const rowStep = Math.min(115, Math.max(66, availH / Math.max(1, rows.length)));
      for (let i = 0; i < rows.length; i++) {
        const row = rows[i];
        const appear = evalEasing2D(Math.max(0, Math.min(1, (localMs - (row.atMs ?? i * 360)) / 360)), "easeOutCubic");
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
        const cleanLbl = String(row.label || "").replace(/^(?:stage|step|concept|item|rule|point|phase)\s*\d*\s*[:\-]\s*/i, "").trim();
        const lines = wrapTextLines(ctx, cleanLbl, bw - padX * 2 - 64).slice(0, 2);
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
          ctx.shadowColor = "rgba(0,0,0,0.22)";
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
          ctx.font = fontSpec(row.highlight ? 700 : 600, Math.min(28, node.fontSizePx ?? 28), node.fontFamily || tpl.fontBody);
          ctx.textAlign = "center";
          ctx.textBaseline = "middle";
          const cleanLbl = String(row.label || "").replace(/^(?:stage|step|concept|item|rule|point|phase)\s*\d*\s*[:\-]\s*/i, "").trim();
          const lines = wrapTextLines(ctx, cleanLbl, boxW - 44).slice(0, 2);
          const startTextY = cy - ((lines.length - 1) * 30) / 2;
          for (let li = 0; li < lines.length; li++) {
            ctx.fillText(lines[li], 0, startTextY + li * 30);
          }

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
        drawNode(ctx, kid, sceneRelMs, sceneDurMs, tpl, W, H);
      }
      break;
    }
  }
  ctx.restore();
}

function drawCaptionBand(ctx, captions, tpl, tMs, activeBeatIdx, totalBeats, W, H) {
  const seg = captions.find((c) => tMs >= c.startMs && tMs < c.endMs);
  if (!seg) return;

  const words = seg.text.split(/\s+/).filter(Boolean);
  if (words.length === 0) return;
  const dur = Math.max(1, seg.endMs - seg.startMs);
  const rel = Math.max(0, tMs - seg.startMs);
  const activeWordIdx = Math.min(words.length - 1, Math.floor((rel / dur) * words.length));

  const isWide = W > H;
  const fs = isWide ? 34 : 38;
  const maxCaptionW = isWide ? W * 0.78 : W * 0.80;

  ctx.save();
  ctx.font = fontSpec(700, fs, tpl.fontBody);
  const spaceW = ctx.measureText(" ").width * 1.45;

  const lines = [];
  let cur = [];
  let curW = 0;
  for (let i = 0; i < words.length; i++) {
    const ww = ctx.measureText(words[i]).width;
    if (cur.length > 0 && curW + spaceW + ww > maxCaptionW) {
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

  const baseY = isWide ? H * 0.855 : H * 0.855;
  const lineH = fs * 1.46;
  const startY = baseY - ((lines.length - 1) * lineH) / 2;

  const maxRowW = Math.max(...lines.map((r) => r.reduce((s, w) => s + w.width, 0) + spaceW * Math.max(0, r.length - 1)));
  const darkBg = isDarkHex(tpl.bg);
  ctx.fillStyle = darkBg ? rgbaStr(tpl.surface, 0.88) : rgbaStr(tpl.ink, 0.88);
  ctx.strokeStyle = rgbaStr(tpl.surfaceBorder, 0.9);
  ctx.lineWidth = 1.5;
  const boxX = W / 2 - maxRowW / 2 - 28;
  const boxY = startY - fs * 0.85;
  const boxW = maxRowW + 56;
  const boxH = lines.length * lineH + fs * 0.35;
  const rad = tpl.cardRadiusPx > 0 ? 16 : 2;
  ctx.beginPath();
  ctx.roundRect(boxX, boxY, boxW, boxH, rad);
  ctx.fill();
  ctx.stroke();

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
        ctx.roundRect(x - 9, y - fs * 0.58, w.width + 18, fs * 1.16, tpl.cardRadiusPx > 0 ? 10 : 2);
        ctx.fill();
        ctx.fillStyle = tpl.captionText;
      } else {
        ctx.fillStyle = darkBg ? tpl.ink : "#F8FAFC";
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
    const chordIdx = Math.floor(t / beatSec / 2) % chordRoots.length;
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
        } else if (ev.type === "snap" || ev.type === "click") {
          const env = Math.exp(-dt * 55);
          const sfx = 0.22 * Math.sin(2 * Math.PI * 1180 * dt) * env;
          l += sfx;
          r += sfx;
        } else {
          // whoosh
          const env = Math.sin((dt / 0.28) * Math.PI) * 0.2;
          const sfx = env * Math.sin(2 * Math.PI * (240 + 480 * dt) * dt);
          l += sfx;
          r += sfx;
        }
      }
    }

    pcmL[i] = Math.max(-0.98, Math.min(0.98, l));
    pcmR[i] = Math.max(-0.98, Math.min(0.98, r));
  }

  const headerSize = 44;
  const dataSize = numSamples * channels * 2;
  const buf = Buffer.allocUnsafe(headerSize + dataSize);
  buf.write("RIFF", 0);
  buf.writeUInt32LE(36 + dataSize, 4);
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
  buf.writeUInt32LE(dataSize, 40);

  let off = 44;
  for (let i = 0; i < numSamples; i++) {
    buf.writeInt16LE(Math.round(pcmL[i] * 32767), off);
    buf.writeInt16LE(Math.round(pcmR[i] * 32767), off + 2);
    off += 4;
  }
  fs.writeFileSync(wavPath, buf);
}

function renderVoiceFull2dVideo({ masterAudioPath, mp4Path, bgmWavPath, mobileIr, mergedCaptions, tpl, aspect }) {
  const { w: W, h: H } = aspectDimensions(aspect);
  const canvas = createCanvas(W, H);
  const ctx = canvas.getContext("2d");

  const scenes = mobileIr.scenes2d;
  const totalFrames = Math.max(1, Math.round((mobileIr.durationMs / 1000) * FPS));

  const filterComplex = [
    `[0:v]format=yuv420p[vout]`,
    `[1:a]asplit=2[a_sc][a_mix]`,
    `[2:a]volume=0.38[bgm]`,
    `[bgm][a_sc]sidechaincompress=threshold=0.06:ratio=5:attack=15:release=260[bgmduck]`,
    `[a_mix][bgmduck]amix=inputs=2:duration=first:normalize=0,alimiter=limit=0.92[aout]`,
  ].join(";");

  return new Promise((resolve, reject) => {
    const proc = spawn(
      FFMPEG_BIN,
      [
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
        masterAudioPath,
        "-i",
        bgmWavPath,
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
        "18",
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
    proc.stderr.on("data", (d) => {
      errLog += d.toString();
    });

    let frameIdx = 0;
    function pump() {
      let ok = true;
      while (frameIdx < totalFrames && ok) {
        const tMs = Math.round((frameIdx / FPS) * 1000);
        const sIdx = Math.max(0, scenes.findIndex((s) => tMs >= s.startMs && tMs < s.endMs));
        const activeScene = scenes[sIdx] ?? scenes[scenes.length - 1];

        ctx.clearRect(0, 0, W, H);
        drawBackdrop(ctx, activeScene, tpl, W, H);

        // Subtle animated top timeline hairline progress indicator
        const pct = Math.min(1, Math.max(0, tMs / Math.max(1, mobileIr.durationMs)));
        ctx.fillStyle = rgbaStr(tpl.surfaceBorder, 0.55);
        ctx.fillRect(W * 0.08, H * 0.045, W * 0.84, 5);
        ctx.fillStyle = rgbaStr(tpl.accent, 0.92);
        ctx.fillRect(W * 0.08, H * 0.045, W * 0.84 * pct, 5);

        const relMs = tMs - activeScene.startMs;
        const durMs = Math.max(1, activeScene.endMs - activeScene.startMs);
        for (const node of activeScene.nodes) {
          drawNode(ctx, node, relMs, durMs, tpl, W, H);
        }
        drawCaptionBand(ctx, mergedCaptions, tpl, tMs, sIdx, scenes.length, W, H);

        const rawRgba = Buffer.from(canvas.data());
        ok = proc.stdin.write(rawRgba);
        frameIdx++;
      }
      if (frameIdx < totalFrames) {
        proc.stdin.once("drain", pump);
      } else {
        proc.stdin.end();
      }
    }

    proc.on("error", reject);
    proc.on("close", (code) => {
      if (code === 0) resolve();
      else reject(new Error(`ffmpeg exited ${code}: ${errLog.slice(-600)}`));
    });
    pump();
  });
}

async function generateContactSheet(mp4Path, sheetPath) {
  const meta = probeMedia(mp4Path);
  const stamps = Array.from({ length: 16 }, (_, i) => ((meta.durationSec - 0.8) * (i + 0.5)) / 16);
  const tileW = 270;
  const vStream = meta.streams.find((s) => s.codec_type === "video");
  const aspectRatio = vStream?.width && vStream?.height ? vStream.height / vStream.width : 16 / 9;
  const tileH = Math.round(tileW * aspectRatio);

  const tiles = await Promise.all(
    stamps.map((sec) => {
      const png = execFileSync(
        FFMPEG_BIN,
        ["-ss", sec.toFixed(2), "-i", mp4Path, "-vframes", "1", "-vf", `scale=${tileW}:${tileH}`, "-f", "image2pipe", "-vcodec", "png", "pipe:1"],
        { maxBuffer: 8 * 1024 * 1024 }
      );
      return sharp(png).toBuffer();
    })
  );

  const composite = await sharp({
    create: {
      width: tileW * 4,
      height: tileH * 4,
      channels: 4,
      background: { r: 9, g: 9, b: 11, alpha: 1 },
    },
  })
    .composite(
      tiles.map((buf, idx) => ({
        input: buf,
        left: (idx % 4) * tileW,
        top: Math.floor(idx / 4) * tileH,
      }))
    )
    .jpeg({ quality: 88 })
    .toFile(sheetPath);
  return composite;
}

async function main() {
  registerFonts();
  fs.mkdirSync(OUT_DIR, { recursive: true });
  const tmpDir = path.join(OUT_DIR, "_tmp");
  fs.mkdirSync(tmpDir, { recursive: true });

  const args = process.argv.slice(2);
  const verifyOnly = args.includes("--verify-only");
  const inputArg = args.find((a) => a.startsWith("--input="))?.slice(8) ?? DEFAULT_INPUT;
  const plansArg = args.find((a) => a.startsWith("--plans="))?.slice(8) ?? DEFAULT_PLANS;
  const filterArg = args.find((a) => a.startsWith("--filter="))?.slice(9);
  const filterSet = filterArg ? new Set(filterArg.split(",").map((s) => s.trim())) : null;
  const withFormats = args.includes("--with-formats");

  const targets = PRO_2D_TEMPLATES.map((t, i) => ({ tpl: t, idx: i + 1, aspect: "9:16", slug: `${String(i + 1).padStart(2, "0")}_${t.id}` }))
    .filter((item) => !filterSet || filterSet.has(item.tpl.id));

  if (withFormats) {
    targets.push(
      { tpl: PRO_2D_TEMPLATES[4], idx: 21, aspect: "16:9", slug: "21_apple_keynote_clean_16x9" },
      { tpl: PRO_2D_TEMPLATES[0], idx: 22, aspect: "1:1", slug: "22_obsidian_minimal_1x1" }
    );
  }

  if (verifyOnly) {
    for (const job of targets) {
      const mp4Path = path.join(OUT_DIR, `${job.slug}.mp4`);
      const irPath = path.join(OUT_DIR, `${job.slug}.edit-ir.json`);
      assert(fs.existsSync(mp4Path), `Missing rendered voice-2D MP4: ${mp4Path}`);
      assert(fs.existsSync(irPath), `Missing voice-2D EditIR JSON: ${irPath}`);
      const parsedIr = MobileEditIRSchema.parse(JSON.parse(fs.readFileSync(irPath, "utf-8")));
      assert((parsedIr.scenes2d || []).length >= 6, `Expected >=6 Scene2D beats in ${job.slug}`);
      for (const sc of parsedIr.scenes2d || []) {
        Scene2DSchema.parse(sc);
      }
      const dims = aspectDimensions(job.aspect);
      const info = probeMedia(mp4Path);
      const v = (info.streams || []).find((s) => s.codec_type === "video");
      const a = (info.streams || []).find((s) => s.codec_type === "audio");
      assert(v && v.codec_name === "h264" && v.width === dims.w && v.height === dims.h, `Invalid video stream in ${mp4Path}`);
      assert(a && a.codec_name === "aac" && Number(a.sample_rate) === 48000 && Number(a.channels) === 2, `Invalid audio stream in ${mp4Path}`);
      assert(info.durationSec >= 55, `Unexpected short voice-2D duration ${info.durationSec}s in ${mp4Path}`);
    }
    console.log(`Verified ${targets.length} voice-only full-2D MP4 + EditIR outputs in ${OUT_DIR}`);
    return;
  }

  assert(fs.existsSync(inputArg), `Input video missing: ${inputArg}`);
  assert(fs.existsSync(plansArg), `Local Gemma 4 plans missing: ${plansArg}`);

  const allPlans = JSON.parse(fs.readFileSync(plansArg, "utf-8"));
  console.log("1. Extracting real voice telemetry via TelemetryExtractor...");
  const telemetry = await TelemetryExtractor.extract(inputArg, tmpDir);
  const rawDurSec = telemetry.duration.value / telemetry.duration.timescale;
  console.log(`   Duration=${rawDurSec.toFixed(2)}s, silences=${telemetry.silenceGaps.length}`);

  // Build master voice-only audio track once
  const firstBuilt = buildVoiceOnlyFull2dProject(
    rawDurSec,
    telemetry.silenceGaps,
    targets[0].tpl,
    selectGemma4PlanForTemplate(allPlans, targets[0].tpl, "9:16"),
    "9:16"
  );
  const masterVoiceWav = path.join(tmpDir, "_master_voice_cut.wav");
  buildPreCutVoiceAudio(inputArg, masterVoiceWav, firstBuilt.mobileIr);

  const summary = [];
  let cursor = 0;
  const concurrency = Math.max(1, Math.min(3, Number.parseInt(args.find((a) => a.startsWith("--concurrency="))?.slice(14) || "2", 10) || 2));

  async function worker() {
    while (true) {
      const idx = cursor++;
      if (idx >= targets.length) break;
      const job = targets[idx];
      const plan = selectGemma4PlanForTemplate(allPlans, job.tpl, job.aspect);
      const { mobileIr, sfxEvents, mergedCaptions } = buildVoiceOnlyFull2dProject(
        rawDurSec,
        telemetry.silenceGaps,
        job.tpl,
        plan,
        job.aspect
      );
      const bgmWav = path.join(tmpDir, `_${job.slug}_bgm.wav`);
      const mp4Path = path.join(OUT_DIR, `${job.slug}.mp4`);
      const irPath = path.join(OUT_DIR, `${job.slug}.edit-ir.json`);

      generateBgmAndSfxWav(bgmWav, job.tpl, mobileIr.durationMs, sfxEvents);
      fs.writeFileSync(irPath, JSON.stringify(mobileIr, null, 2));

      const t0 = Date.now();
      await renderVoiceFull2dVideo({
        masterAudioPath: masterVoiceWav,
        mp4Path,
        bgmWavPath: bgmWav,
        mobileIr,
        mergedCaptions,
        tpl: job.tpl,
        aspect: job.aspect,
      });
      fs.rmSync(bgmWav, { force: true });

      const sheetPath = path.join(OUT_DIR, `${job.slug}_sheet.jpg`);
      await generateContactSheet(mp4Path, sheetPath);
      const st = fs.statSync(mp4Path);
      const info = probeMedia(mp4Path);
      const dtSec = ((Date.now() - t0) / 1000).toFixed(1);
      console.log(`[${job.slug}] ${job.aspect} rendered in ${dtSec}s -> ${(st.size / (1024 * 1024)).toFixed(2)} MB (${info.durationSec.toFixed(2)}s, ${info.streams.length} streams)`);
      summary.push({ slug: job.slug, templateId: job.tpl.id, aspect: job.aspect, bytes: st.size, durationSec: info.durationSec, mp4Path, sheetPath });
    }
  }

  await Promise.all(Array.from({ length: concurrency }, () => worker()));
  summary.sort((a, b) => a.slug.localeCompare(b.slug));
  fs.writeFileSync(path.join(OUT_DIR, "manifest.json"), JSON.stringify(summary, null, 2));
  console.log(`Done! Rendered ${summary.length} voice-only full-2D videos into ${OUT_DIR}`);
}

export {
  PRO_2D_TEMPLATES,
  registerFonts,
  generateBgmAndSfxWav,
  renderVoiceFull2dVideo,
  generateContactSheet,
  probeMedia,
  aspectDimensions,
};

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  main().catch((err) => {
    console.error("ERROR:", err?.message || String(err));
    if (err?.issues) console.error("ISSUES:", JSON.stringify(err.issues, null, 2));
    if (err?.stack) console.error(err.stack.split("\n").slice(0, 8).join("\n"));
    process.exit(1);
  });
}

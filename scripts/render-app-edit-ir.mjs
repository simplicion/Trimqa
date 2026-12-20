/**
 * App-driven 2-Minute Local AI Video Pipeline Helper.
 *
 * Bridges the two non-Dart platform services cleanly on Windows (mirrors Kotlin
 * `SpeechSynth.kt` + `Scene2DOverlay.kt` + `AudioSynth.kt` + `CompositionFactory.kt`):
 *   --stage=synth-voice   : Synthesizes offline per-sentence TTS audio from the app's
 *                           `script.json` (`SpeechSynth.kt` parity: inter-line breathing gap,
 *                           exact `{text, startMs, endMs}` timings written to `voice_segments.json`).
 *   --stage=render-video  : Renders the Flutter app's exact `mobile_edit_ir.json`
 *                           (`Ai2dDirectorService` output) through our Skia Scene2D + CaptionV2 +
 *                           48kHz procedural BGM/SFX pipeline to an H.264/AAC MP4 + contact sheet.
 */

import fs from "node:fs";
import path from "node:path";
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { fileURLToPath } from "node:url";

import {
  PRO_2D_TEMPLATES,
  registerFonts,
  generateBgmAndSfxWav,
  renderVoiceFull2dVideo,
  generateContactSheet,
  probeMedia,
} from "./render-voice-2d-20-templates.mjs";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const ROOT = path.resolve(__dirname, "..");
const DEMO_DIR = path.join(ROOT, "apps/frontend/build/app-2min-demo");

const FFMPEG_BIN =
  process.env.FFMPEG_PATH ||
  (fs.existsSync("C:\\Users\\saavi\\AppData\\Local\\Microsoft\\WinGet\\Links\\ffmpeg.exe")
    ? "C:\\Users\\saavi\\AppData\\Local\\Microsoft\\WinGet\\Links\\ffmpeg.exe"
    : "ffmpeg");

function synthVoiceFromScript() {
  const scriptPath = path.join(DEMO_DIR, "script.json");
  assert(fs.existsSync(scriptPath), `Missing script.json: ${scriptPath}`);
  const scriptData = JSON.parse(fs.readFileSync(scriptPath, "utf-8"));
  const lines = (scriptData.lines || []).map((l) => String(l).trim()).filter(Boolean);
  assert(lines.length > 0, "script.json has no spoken lines");

  const tmpDir = path.join(DEMO_DIR, "_voice_chunks");
  fs.mkdirSync(tmpDir, { recursive: true });

  // Use offline Windows SAPI speech synthesis (100% local, zero cloud calls — mirrors SpeechSynth.kt)
  const chunkInfos = [];
  for (let i = 0; i < lines.length; i++) {
    const rawWav = path.join(tmpDir, `chunk_${i}_raw.wav`);
    const normWav = path.join(tmpDir, `chunk_${i}.wav`);
    const psScript = path.join(tmpDir, `chunk_${i}.ps1`);
    const escapedText = lines[i].replace(/'/g, "''");
    const escapedOut = rawWav.replace(/'/g, "''");
    fs.writeFileSync(
      psScript,
      [
        "Add-Type -AssemblyName System.Speech",
        "$s = New-Object System.Speech.Synthesis.SpeechSynthesizer",
        "$voices = $s.GetInstalledVoices() | ForEach-Object { $_.VoiceInfo.Name }",
        "if ($voices -contains 'Microsoft Zira Desktop') { $s.SelectVoice('Microsoft Zira Desktop') }",
        "$s.Rate = 0",
        `$s.SetOutputToWaveFile('${escapedOut}')`,
        `$s.Speak('${escapedText}')`,
        "$s.Dispose()",
      ].join("\n"),
      "utf-8"
    );
    execFileSync("powershell", ["-NoProfile", "-ExecutionPolicy", "Bypass", "-File", psScript], {
      stdio: "pipe",
    });
    // Normalize each chunk to 48kHz stereo PCM + trim trailing silence cleans
    execFileSync(
      FFMPEG_BIN,
      [
        "-y",
        "-i",
        rawWav,
        "-af",
        "areverse,silenceremove=start_periods=1:start_duration=0.05:start_threshold=-45dB,areverse",
        "-ar",
        "48000",
        "-ac",
        "2",
        "-c:a",
        "pcm_s16le",
        normWav,
      ],
      { stdio: "pipe" }
    );
    const meta = probeMedia(normWav);
    const durMs = Math.max(400, Math.round(meta.durationSec * 1000));
    chunkInfos.push({ idx: i, text: lines[i], path: normWav, durMs });
  }

  // Stitch into single gapless 48kHz stereo WAV with 180ms breathing gap between sentences
  const pauseMs = 180;
  const pauseWav = path.join(tmpDir, "_pause.wav");
  execFileSync(
    FFMPEG_BIN,
    [
      "-y",
      "-f",
      "lavfi",
      "-i",
      `anullsrc=r=48000:cl=stereo:d=${(pauseMs / 1000).toFixed(3)}`,
      "-c:a",
      "pcm_s16le",
      pauseWav,
    ],
    { stdio: "pipe" }
  );

  const concatLines = [];
  const segments = [];
  let cursorMs = 0;
  for (let i = 0; i < chunkInfos.length; i++) {
    const c = chunkInfos[i];
    const startMs = cursorMs;
    const endMs = cursorMs + c.durMs;
    segments.push({ text: c.text, startMs, endMs });
    concatLines.push(`file '${c.path.replace(/'/g, "'\\''")}'`);
    cursorMs = endMs;
    if (i < chunkInfos.length - 1) {
      concatLines.push(`file '${pauseWav.replace(/'/g, "'\\''")}'`);
      cursorMs += pauseMs;
    }
  }

  const concatTxt = path.join(tmpDir, "concat.txt");
  fs.writeFileSync(concatTxt, concatLines.join("\n"), "utf-8");
  const finalWav = path.join(DEMO_DIR, "app_generated_voice.wav");
  execFileSync(
    FFMPEG_BIN,
    ["-y", "-f", "concat", "-safe", "0", "-i", concatTxt, "-c:a", "pcm_s16le", finalWav],
    { stdio: "pipe" }
  );

  const finalMeta = probeMedia(finalWav);
  const finalDurMs = Math.round(finalMeta.durationSec * 1000);
  const outMetaPath = path.join(DEMO_DIR, "voice_segments.json");
  fs.writeFileSync(
    outMetaPath,
    JSON.stringify({ wavPath: finalWav, durationMs: finalDurMs, segments }, null, 2),
    "utf-8"
  );
  fs.rmSync(tmpDir, { recursive: true, force: true });
  console.log(
    `[AppStage2] Offline TTS synthesized ${segments.length} segments -> ${finalDurMs}ms (${(finalDurMs / 1000).toFixed(1)}s) @ ${finalWav}`
  );
}

async function renderVideoFromEditIr() {
  registerFonts();
  const irPath = path.join(DEMO_DIR, "mobile_edit_ir.json");
  const segPath = path.join(DEMO_DIR, "voice_segments.json");
  assert(fs.existsSync(irPath), `Missing mobile_edit_ir.json: ${irPath}`);
  assert(fs.existsSync(segPath), `Missing voice_segments.json: ${segPath}`);

  const mobileIr = JSON.parse(fs.readFileSync(irPath, "utf-8"));
  const segData = JSON.parse(fs.readFileSync(segPath, "utf-8"));
  const tplId = mobileIr.scenes2d?.[0]?.templateId || "warm_cream_editorial";
  const tpl = PRO_2D_TEMPLATES.find((t) => t.id === tplId) || PRO_2D_TEMPLATES[1];
  const aspect = mobileIr.canvas?.aspect || "9:16";

  // Build dense 5-word karaoke phrase-captions from mobileIr.captions (sync'd to SpeechSynth segments)
  const compactCaptions = [];
  for (const cap of mobileIr.captions || []) {
    const words = (cap.words || []).map((w) => ({
      text: w.text,
      startSec: (w.startMs || 0) / 1000,
      endSec: (w.endMs || 0) / 1000,
    }));
    const chunkSize = 5;
    for (let i = 0; i < words.length; i += chunkSize) {
      const slice = words.slice(i, i + chunkSize);
      compactCaptions.push({
        startMs: Math.round(slice[0].startSec * 1000),
        endMs: Math.max(Math.round(slice[0].startSec * 1000) + 250, Math.round(slice[slice.length - 1].endSec * 1000)),
        text: slice.map((w) => w.text).join(" "),
        words: slice,
      });
    }
  }

  const sfxEvents = (mobileIr.audio?.sfx || []).map((s) => ({
    atSec: (s.timelineStartMs || 0) / 1000,
    type: String(s.source?.assetId || "pop").replace(/^sfx_/, ""),
  }));

  const bgmWav = path.join(DEMO_DIR, "_bgm_sfx.wav");
  generateBgmAndSfxWav(bgmWav, tpl, mobileIr.durationMs, sfxEvents);

  const mp4Path = path.join(DEMO_DIR, "app_generated_2min_2d.mp4");
  const t0 = Date.now();
  await renderVoiceFull2dVideo({
    masterAudioPath: segData.wavPath,
    mp4Path,
    bgmWavPath: bgmWav,
    mobileIr,
    mergedCaptions: compactCaptions,
    tpl,
    aspect,
  });
  fs.rmSync(bgmWav, { force: true });

  const sheetPath = path.join(DEMO_DIR, "app_generated_2min_2d_sheet.jpg");
  await generateContactSheet(mp4Path, sheetPath);
  const info = probeMedia(mp4Path);
  const st = fs.statSync(mp4Path);
  const dtSec = ((Date.now() - t0) / 1000).toFixed(1);
  console.log(
    `[AppStage4] Rendered MP4 in ${dtSec}s -> ${(st.size / (1024 * 1024)).toFixed(2)} MB, ${info.durationSec.toFixed(2)}s (${info.streams.length} streams) @ ${mp4Path}`
  );
}

const stageArg = process.argv.find((a) => a.startsWith("--stage="))?.slice(8) || "synth-voice";
if (stageArg === "synth-voice") {
  synthVoiceFromScript();
} else if (stageArg === "render-video") {
  renderVideoFromEditIr().catch((e) => {
    console.error(e);
    process.exit(1);
  });
} else {
  console.error(`Unknown --stage=${stageArg}`);
  process.exit(1);
}

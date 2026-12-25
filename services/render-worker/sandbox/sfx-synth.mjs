#!/usr/bin/env node
/**
 * Deterministic 48kHz Stereo WAV Procedural SFX & Ambience Synthesizer for headless video renders.
 * Usage: sfx-synth --preset <whoosh|riser|boom|chime|click|wind_bed|desert_drone|fire_crackle|water_stream|arp> --out <file.wav> [--duration 1.5]
 */
import fs from 'node:fs';
import path from 'node:path';

const args = process.argv.slice(2);
function argVal(name, fallback) {
  const idx = args.indexOf(`--${name}`);
  return idx !== -1 && args[idx + 1] ? args[idx + 1] : fallback;
}

const preset = String(argVal('preset', 'whoosh')).toLowerCase();
const outPath = argVal('out', '');
const defaultDurs = {
  click: 0.14,
  chime: 1.4,
  whoosh: 0.85,
  boom: 2.2,
  riser: 2.5,
  arp: 2.4,
  wind_bed: 8.0,
  desert_drone: 8.0,
  fire_crackle: 8.0,
  water_stream: 8.0,
};
const duration = Math.max(0.1, Math.min(60, Number(argVal('duration', String(defaultDurs[preset] ?? 1.5)))));

if (!outPath) {
  console.error('Usage: sfx-synth --preset <name> --out <output.wav> [--duration seconds]');
  process.exit(2);
}

const sr = 48000;
const total = Math.floor(sr * duration);
const left = new Float32Array(total);
const right = new Float32Array(total);

// Deterministic PRNG
let seed = 1337;
const rand = () => {
  seed = (seed * 1664525 + 1013904223) >>> 0;
  return (seed / 4294967296) * 2 - 1;
};

let lpL = 0;
let lpR = 0;
let bpL = 0;
let bpR = 0;
let phase1 = 0;
let phase2 = 0;
let phase3 = 0;

for (let i = 0; i < total; i++) {
  const t = i / sr;
  const u = t / duration;
  let l = 0;
  let r = 0;
  const nL = rand();
  const nR = rand();

  if (preset === 'click') {
    const env = Math.exp(-t * 68);
    phase1 += (2 * Math.PI * (1450 - 950 * u)) / sr;
    l = (Math.sin(phase1) * 0.7 + nL * 0.3) * env * 0.75;
    r = l;
  } else if (preset === 'chime') {
    const env = Math.min(1, t / 0.008) * Math.exp(-t * 3.1);
    const notes = [523.25, 659.25, 783.99, 1046.5];
    let sumL = 0;
    let sumR = 0;
    notes.forEach((f, idx) => {
      const onset = idx * 0.055;
      if (t >= onset) {
        const nt = t - onset;
        const ne = Math.min(1, nt / 0.006) * Math.exp(-nt * 3.4);
        const s = Math.sin(2 * Math.PI * f * nt) + 0.25 * Math.sin(2 * Math.PI * f * 2 * nt);
        sumL += s * ne * (idx % 2 === 0 ? 0.35 : 0.22);
        sumR += s * ne * (idx % 2 === 1 ? 0.35 : 0.22);
      }
    });
    l = sumL * 0.75 + Math.sin(2 * Math.PI * 523.25 * t) * env * 0.15;
    r = sumR * 0.75 + Math.sin(2 * Math.PI * 659.25 * t) * env * 0.15;
  } else if (preset === 'boom') {
    const env = Math.min(1, t / 0.012) * Math.exp(-t * 2.2);
    const freq = 135 * Math.exp(-t * 5.2) + 34;
    phase1 += (2 * Math.PI * freq) / sr;
    lpL = lpL * 0.92 + nL * 0.08;
    const hit = Math.sin(phase1) * 0.85 + Math.tanh(lpL * 3.0) * 0.28 * Math.exp(-t * 7);
    l = hit * env * 0.9;
    r = hit * env * 0.9;
  } else if (preset === 'whoosh') {
    const env = Math.sin(Math.PI * u) ** 1.3;
    const cutoff = 0.02 + 0.28 * (Math.sin(Math.PI * u) ** 2);
    lpL = lpL + cutoff * (nL - lpL);
    lpR = lpR + cutoff * (nR - lpR);
    phase1 += (2 * Math.PI * (90 + 220 * Math.sin(Math.PI * u))) / sr;
    l = (lpL * 0.8 + Math.sin(phase1) * 0.15) * env * 1.15;
    r = (lpR * 0.8 + Math.sin(phase1) * 0.15) * env * 1.15;
  } else if (preset === 'riser') {
    const env = (u ** 1.8) * (t < duration - 0.04 ? 1 : (duration - t) / 0.04);
    const freq = 75 * Math.pow(8, u);
    phase1 += (2 * Math.PI * freq) / sr;
    phase2 += (2 * Math.PI * freq * 1.5) / sr;
    lpL = lpL + (0.01 + 0.32 * u) * (nL - lpL);
    l = (Math.sin(phase1) * 0.38 + Math.sin(phase2) * 0.22 + lpL * 0.45) * env * 0.75;
    r = (Math.sin(phase1 + 0.4) * 0.38 + Math.sin(phase2 - 0.3) * 0.22 + lpL * 0.45) * env * 0.75;
  } else if (preset === 'arp') {
    const seq = [261.63, 329.63, 392.0, 523.25, 392.0, 329.63, 293.66, 440.0];
    const stepLen = 0.15;
    const stepIdx = Math.floor(t / stepLen);
    const st = t - stepIdx * stepLen;
    const freq = seq[stepIdx % seq.length];
    const noteEnv = Math.min(1, st / 0.005) * Math.exp(-st * 9.5) * Math.min(1, (duration - t) * 4);
    const body = Math.sin(2 * Math.PI * freq * st) + 0.3 * Math.sin(4 * Math.PI * freq * st);
    const pan = (stepIdx % 2 === 0) ? 0.85 : 0.55;
    l = body * noteEnv * pan * 0.55;
    r = body * noteEnv * (1.4 - pan) * 0.55;
  } else if (preset === 'wind_bed' || preset === 'water_stream') {
    const edge = Math.min(1, t / 0.4) * Math.min(1, (duration - t) / 0.4);
    const sw = 0.018 + 0.025 * (0.5 + 0.5 * Math.sin(2 * Math.PI * (preset === 'water_stream' ? 1.4 : 0.22) * t));
    lpL = lpL + sw * (nL - lpL);
    lpR = lpR + sw * (nR - lpR);
    if (preset === 'water_stream') {
      bpL = lpL - (bpL * 0.85 + lpL * 0.15);
      bpR = lpR - (bpR * 0.85 + lpR * 0.15);
      l = (lpL * 0.5 + bpL * 0.4) * edge * 0.7;
      r = (lpR * 0.5 + bpR * 0.4) * edge * 0.7;
    } else {
      l = lpL * edge * 0.85;
      r = lpR * edge * 0.85;
    }
  } else if (preset === 'fire_crackle') {
    const edge = Math.min(1, t / 0.3) * Math.min(1, (duration - t) / 0.3);
    lpL = lpL * 0.96 + nL * 0.04;
    lpR = lpR * 0.96 + nR * 0.04;
    const popL = Math.abs(nL) > 0.9965 ? nL * 0.85 : 0;
    const popR = Math.abs(nR) > 0.9965 ? nR * 0.85 : 0;
    l = (lpL * 0.9 + popL) * edge * 0.65;
    r = (lpR * 0.9 + popR) * edge * 0.65;
  } else {
    // desert_drone
    const edge = Math.min(1, t / 0.6) * Math.min(1, (duration - t) / 0.6);
    phase1 += (2 * Math.PI * 55) / sr;
    phase2 += (2 * Math.PI * 82.41) / sr;
    phase3 += (2 * Math.PI * 110.2) / sr;
    lpL = lpL * 0.985 + nL * 0.015;
    const mod = 0.7 + 0.3 * Math.sin(2 * Math.PI * 0.18 * t);
    l = (Math.sin(phase1) * 0.4 + Math.sin(phase2) * 0.25 + Math.sin(phase3) * 0.15 + lpL * 0.5) * mod * edge * 0.5;
    r = (Math.sin(phase1 + 0.2) * 0.4 + Math.sin(phase2 - 0.15) * 0.25 + Math.sin(phase3 + 0.5) * 0.15 + lpL * 0.5) * mod * edge * 0.5;
  }

  left[i] = Math.max(-0.98, Math.min(0.98, l));
  right[i] = Math.max(-0.98, Math.min(0.98, r));
}

// Write 16-bit PCM WAV header + interleaved stereo samples
const dataBytes = total * 4;
const buf = Buffer.alloc(44 + dataBytes);
buf.write('RIFF', 0);
buf.writeUInt32LE(36 + dataBytes, 4);
buf.write('WAVE', 8);
buf.write('fmt ', 12);
buf.writeUInt32LE(16, 16);
buf.writeUInt16LE(1, 20);
buf.writeUInt16LE(2, 22);
buf.writeUInt32LE(sr, 24);
buf.writeUInt32LE(sr * 4, 28);
buf.writeUInt16LE(4, 32);
buf.writeUInt16LE(16, 34);
buf.write('data', 36);
buf.writeUInt32LE(dataBytes, 40);

for (let i = 0; i < total; i++) {
  buf.writeInt16LE(Math.round(left[i] * 32767), 44 + i * 4);
  buf.writeInt16LE(Math.round(right[i] * 32767), 44 + i * 4 + 2);
}

fs.mkdirSync(path.dirname(path.resolve(outPath)), { recursive: true });
fs.writeFileSync(outPath, buf);
console.log(`[sfx-synth] preset=${preset} duration=${duration}s -> ${outPath}`);

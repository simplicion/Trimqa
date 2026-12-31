"""Voice + music bed + sound effects mixed cleanly to a hard stop at speech_end.
usage: mix-audio <narration.wav> <words.json> <out.wav> [--music music.wav] [--sounds sounds.json] [--bed-db 7] [--sfx-dir /opt/sfx-library]
"""
import argparse
import json
import os
import subprocess
import wave
import numpy as np
import imageio_ffmpeg

SR = 48000
ap = argparse.ArgumentParser()
ap.add_argument("narration")
ap.add_argument("words")
ap.add_argument("out")
ap.add_argument("--music")
ap.add_argument("--sounds")
ap.add_argument("--auto-sfx-cues", help="Optional JSON list of beat/scene timestamps (seconds or {t}) to auto-layer subtle transitions")
ap.add_argument("--jl-cut-ms", type=float, default=0.0, help="Pre-lap audio J/L cut offset in milliseconds")
ap.add_argument("--bed-db", type=float, default=7.0)
ap.add_argument("--sfx-dir", default="/opt/sfx-library")
a = ap.parse_args()


def load(path):
    raw = subprocess.run(
        [imageio_ffmpeg.get_ffmpeg_exe(), "-v", "error", "-i", path, "-ac", "1", "-ar", str(SR), "-f", "s16le", "-"],
        capture_output=True,
        check=True,
    ).stdout
    return np.frombuffer(raw, np.int16).astype(np.float32) / 32768.0


end = json.load(open(a.words, encoding="utf-8"))["speech_end"]
n = max(1, int(end * SR))
voice = load(a.narration)[:n]
voice = np.pad(voice, (0, n - len(voice)))

if a.music:
    bed = np.resize(load(a.music), n)
else:
    t = np.arange(n, dtype=np.float32) / SR
    bed = np.zeros(n, np.float32)
    chords = [
        (146.83, 220.0, 293.66, 349.23),
        (130.81, 196.0, 261.63, 329.63),
        (116.54, 174.61, 233.08, 293.66),
        (130.81, 196.0, 246.94, 329.63),
    ]
    for ci, ch in enumerate(chords):
        env = np.clip(1 - np.abs(((t / 5.0 - ci + 0.5) % len(chords)) - 0.5), 0, 1) ** 1.5
        for f in ch:
            bed += env * (np.sin(2 * np.pi * f * t) + 0.35 * np.sin(2 * np.pi * 2 * f * t + 0.3) + 0.15 * np.sin(2 * np.pi * 3 * f * t))
    bed *= 1 + 0.05 * np.sin(2 * np.pi * 0.2 * t)

rms = lambda x: float(np.sqrt((x[np.abs(x) > 1e-4] ** 2).mean() + 1e-12)) if np.any(np.abs(x) > 1e-4) else 1e-6
voice *= 0.25 / rms(voice)
bed *= (0.25 / rms(bed)) * 10 ** (-a.bed_db / 20)
fade_len = min(n // 4, int(0.05 * SR))
bed[:fade_len] *= np.linspace(0, 1, fade_len, dtype=np.float32)


def hit():
    d = int(0.45 * SR)
    t = np.arange(d, dtype=np.float32) / SR
    f = 46 + 60 * np.exp(-t / 0.05)
    body = np.sin(2 * np.pi * np.cumsum(f) / SR) * np.exp(-t / 0.13)
    click = np.random.default_rng(1).standard_normal(d).astype(np.float32) * np.exp(-t / 0.006) * 0.25
    click = np.convolve(click, np.ones(24, dtype=np.float32) / 24, mode="same")
    return (body + click) * 0.28


def whoosh():
    d = int(0.8 * SR)
    t = np.arange(d, dtype=np.float32) / SR
    noise = np.random.default_rng(2).standard_normal(d).astype(np.float32)
    dark = np.convolve(noise, np.ones(90, dtype=np.float32) / 90, mode="same") * 6
    bright = np.convolve(noise, np.ones(10, dtype=np.float32) / 10, mode="same") * 2
    sweep = np.sin(np.pi * t / 0.8) ** 2
    return (dark * (1 - sweep) + bright * sweep) * (np.sin(np.pi * t / 0.8) ** 1.5) * 0.30


fx = np.zeros(n, np.float32)
count = 0
cue_items = []
if a.sounds:
    cue_items.extend(json.load(open(a.sounds, encoding="utf-8")))
if a.auto_sfx_cues and os.path.exists(a.auto_sfx_cues):
    raw_cues = json.load(open(a.auto_sfx_cues, encoding="utf-8"))
    for idx, c in enumerate(raw_cues):
        ts = float(c["t"] if isinstance(c, dict) else c)
        if ts > 0.4:
            cue_items.append({"t": max(0.0, ts - 0.12), "type": "whoosh" if idx % 2 == 0 else "hit", "gain": -8.0})

if cue_items:
    make = {"hit": hit, "whoosh": whoosh}
    files = {}

    def clip(kind):
        if kind not in files:
            p_local = os.path.join(a.sfx_dir, kind + ".wav")
            p_fallback = os.path.join("/opt/sfx-library", kind + ".wav")
            path = p_local if os.path.exists(p_local) else p_fallback
            if not os.path.exists(path):
                raise SystemExit(f"sound '{kind}' not found in {a.sfx_dir} or /opt/sfx-library")
            files[kind] = load(path)
        return files[kind]

    ONE_SHOT_PEAK, LAYER_RMS = 0.30, 0.25 * 10 ** (-16 / 20)
    for s in cue_items:
        i0 = int(s["t"] * SR)
        g = 10 ** (s.get("gain", 0) / 20)
        if i0 >= n:
            continue
        if s["type"] in make:
            w = make[s["type"]]() * g
        elif s.get("dur"):
            c = clip(s["type"])
            d = int(s["dur"] * SR)
            idx = (i0 + np.arange(d)) % len(c)
            w = c[idx] * (LAYER_RMS / rms(c)) * g
            fl = min(d // 2, int(0.04 * SR))
            if fl > 0:
                w[:fl] *= np.linspace(0, 1, fl, dtype=np.float32)
                w[-fl:] *= np.linspace(1, 0, fl, dtype=np.float32)
        else:
            c = clip(s["type"])
            w = c * (ONE_SHOT_PEAK / max(1e-6, float(np.abs(c).max()))) * g
        w = w[: n - i0]
        fx[i0 : i0 + len(w)] += w
        count += 1

fx = np.tanh(fx / 0.45) * 0.45
if a.jl_cut_ms > 10.0:
    shift = min(n // 8, int((a.jl_cut_ms / 1000.0) * SR))
    if shift > 0:
        bed = np.roll(bed, -shift)
mix = voice + bed + fx
over = np.abs(mix) > 0.7
mix[over] = np.sign(mix[over]) * (0.7 + 0.27 * np.tanh((np.abs(mix[over]) - 0.7) / 0.27))

with wave.open(a.out, "wb") as w:
    w.setnchannels(1)
    w.setsampwidth(2)
    w.setframerate(SR)
    w.writeframes((np.clip(mix, -1.0, 1.0) * 32767).astype(np.int16).tobytes())
print(f"[mix-audio] wrote {a.out}: {n/SR:.2f}s, bed={a.bed_db}dB, {count} SFX")

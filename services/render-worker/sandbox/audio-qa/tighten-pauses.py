"""Shortens silent pauses in a voice-over without touching spoken syllables.
usage: tighten-pauses <in.wav> <words.json> <out.wav> [--target 0.36]
"""
import argparse
import json
import subprocess
import wave
import numpy as np
import imageio_ffmpeg

ap = argparse.ArgumentParser()
ap.add_argument("src")
ap.add_argument("wj")
ap.add_argument("out")
ap.add_argument("--target", type=float, default=0.36)
args = ap.parse_args()

sr = 48000
raw = subprocess.run(
    [imageio_ffmpeg.get_ffmpeg_exe(), "-v", "error", "-i", args.src, "-ac", "1", "-ar", str(sr), "-f", "s16le", "-"],
    capture_output=True,
    check=True,
).stdout
a = np.frombuffer(raw, np.int16).astype(np.float32) / 32768.0
words = json.load(open(args.wj, encoding="utf-8"))["words"]
gaps = [(words[i]["end"], words[i + 1]["t"]) for i in range(len(words) - 1)]
long_gaps = [b - c for c, b in gaps if b - c >= 0.15]

if not long_gaps:
    o = a
    print("[tighten-pauses] No pauses >= 0.15s found; copied audio unchanged.")
else:
    med = float(np.median(long_gaps))
    scale = min(1.0, args.target / max(med, 1e-4))
    hop = sr // 200
    n = len(a) // hop
    db = 20 * np.log10(np.sqrt((a[: n * hop].reshape(n, hop) ** 2).mean(axis=1)) + 1e-9)
    quiet = db < -50
    cuts, margin, fade = [], int(0.07 * sr), int(0.008 * sr)
    for end, start in gaps:
        if start - end < 0.15:
            continue
        lo, hi = max(0, int((end - 0.15) * 200)), min(n, int((start + 0.15) * 200))
        best, run = (0, 0), None
        for k in range(lo, hi + 1):
            q = k < hi and quiet[k]
            if q and run is None:
                run = k
            if not q and run is not None:
                if k - run > best[1] - best[0]:
                    best = (run, k)
                run = None
        s0, s1 = best[0] * hop, best[1] * hop
        sil = (s1 - s0) / sr
        remove = min(sil * (1 - scale), sil - 2 * margin / sr)
        if remove < 0.03:
            continue
        mid = (s0 + s1) // 2
        r = int(remove * sr)
        cuts.append((mid - r // 2, mid - r // 2 + r))

    if not cuts:
        o = a
        print(f"[tighten-pauses] median pause={med:.2f}s already <= target; audio unchanged.")
    else:
        pieces, pos = [], 0
        for c0, c1 in cuts:
            seg = a[pos:c0].copy()
            if len(seg) >= fade:
                seg[-fade:] *= np.linspace(1, 0, fade, dtype=np.float32)
            pieces.append(seg)
            pos = c1
            if pos + fade <= len(a):
                a[pos : pos + fade] *= np.linspace(0, 1, fade, dtype=np.float32)
        pieces.append(a[pos:])
        o = np.concatenate(pieces)
        print(f"[tighten-pauses] median {med:.2f}s -> {len(cuts)} pauses tightened ({sum(c1 - c0 for c0, c1 in cuts) / sr:.1f}s removed): {len(a)/sr:.1f}s -> {len(o)/sr:.1f}s")

with wave.open(args.out, "wb") as w:
    w.setnchannels(1)
    w.setsampwidth(2)
    w.setframerate(sr)
    w.writeframes((np.clip(o, -1, 1) * 32767).astype(np.int16).tobytes())

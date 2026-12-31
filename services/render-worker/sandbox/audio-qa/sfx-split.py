"""Splits a multi-sound audio recording at silent gaps into normalized numbered 48kHz mono WAV clips.
usage: sfx-split <recording> <out_dir> [--gap 0.25] [--floor -48] [--min 0.04]
"""
import html
import json
import os
import subprocess
import sys
import wave
import imageio_ffmpeg
import numpy as np

args = sys.argv[1:]
def opt(name, default):
    if name in args:
        i = args.index(name)
        v = float(args[i + 1])
        del args[i : i + 2]
        return v
    return default

gap, floor, minlen = opt("--gap", 0.25), opt("--floor", -48.0), opt("--min", 0.04)
src, out = args
os.makedirs(out, exist_ok=True)
SR = 48000
raw = subprocess.run([imageio_ffmpeg.get_ffmpeg_exe(), "-v", "error", "-i", src, "-ac", "1", "-ar", str(SR), "-f", "s16le", "-"], capture_output=True, check=True).stdout
a = np.frombuffer(raw, np.int16).astype(np.float32) / 32768
hop = SR // 200
n = len(a) // hop
env = np.sqrt((a[: n * hop].reshape(n, hop) ** 2).mean(axis=1) + 1e-12)
db = 20 * np.log10(env)
loud = db > floor
segs, start, quiet = [], None, 0
for i, l in enumerate(loud):
    if l:
        if start is None:
            start = i
        quiet = 0
    elif start is not None:
        quiet += 1
        if quiet * 0.005 >= gap:
            segs.append((start, i - quiet + 1))
            start = None
if start is not None:
    segs.append((start, n))
segs = [(s, e) for s, e in segs if (e - s) * 0.005 >= minlen]

clips, pad = [], int(0.02 * SR)
for k, (s, e) in enumerate(segs, 1):
    c = a[max(0, s * hop - pad) : min(len(a), e * hop + pad)].copy()
    f = min(len(c) // 2, int(0.004 * SR))
    if f > 0:
        c[:f] *= np.linspace(0, 1, f)
        c[-f:] *= np.linspace(1, 0, f)
    name = f"{k:03d}.wav"
    with wave.open(os.path.join(out, name), "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(SR)
        w.writeframes((np.clip(c, -1, 1) * 32767).astype(np.int16).tobytes())
    clips.append({"n": k, "file": name, "at": round(s * 0.005, 2), "seconds": round(len(c) / SR, 2)})

json.dump({"source": os.path.basename(src), "clips": clips}, open(os.path.join(out, "clips.json"), "w"), indent=1)
print(f"[sfx-split] extracted {len(clips)} clips -> {out}")

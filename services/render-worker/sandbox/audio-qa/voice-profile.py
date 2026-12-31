"""Measures narrator pitch, WPM, and pause distribution from audio + aligned words.json.
usage: voice-profile <audio_or_video> <words.json>
"""
import json
import subprocess
import sys
import imageio_ffmpeg
import numpy as np

src, wj = sys.argv[1:3]
d = json.load(open(wj, encoding="utf-8"))
words = d["words"] if isinstance(d, dict) else d
key = lambda w, a, b: w.get(a, w.get(b))
sr = 16000
raw = subprocess.run([imageio_ffmpeg.get_ffmpeg_exe(), "-v", "error", "-i", src, "-ac", "1", "-ar", str(sr), "-f", "s16le", "-"], capture_output=True, check=True).stdout
a = np.frombuffer(raw, np.int16).astype(np.float32) / 32768
win, hop = 640, 160
f0s, per_word = [], []

for w in words:
    t0, t1 = key(w, "t", "start"), key(w, "end", "e")
    if t0 is None or t1 is None:
        continue
    vals = []
    for s in range(int(t0 * sr), max(int(t0 * sr), int(t1 * sr) - win), hop):
        x = a[s : s + win] * np.hanning(win)
        x = x - x.mean()
        if np.sqrt((x ** 2).mean()) < 0.02:
            continue
        ac = np.correlate(x, x, "full")[win - 1 :]
        ac /= ac[0] + 1e-9
        lo, hi = sr // 450, sr // 70
        k = lo + int(np.argmax(ac[lo:hi]))
        if ac[k] > 0.55:
            vals.append(sr / k)
    if vals:
        per_word.append((w.get("w", w.get("word", "")), float(np.median(vals))))
        f0s += vals

if not f0s:
    print("[voice-profile] No voiced pitch frames detected.")
    sys.exit(0)

f = np.array(f0s)
print(f"[voice-profile] median={np.median(f):.0f}Hz range80={np.percentile(f, 10):.0f}-{np.percentile(f, 90):.0f}Hz")
durs = [key(w, "end", "e") - key(w, "t", "start") for w in words if key(w, "end", "e")]
t0, t1 = key(words[0], "t", "start"), key(words[-1], "end", "e")
gaps = [key(words[i + 1], "t", "start") - key(words[i], "end", "e") for i in range(len(words) - 1)]
long_p = [g for g in gaps if g > 0.15]
print(f"[voice-profile] overall={len(words)/max(0.2, t1-t0)*60:.0f}wpm active={len(words)/max(0.2, sum(durs))*60:.0f}wpm pauses(>0.15s)={len(long_p)} med={np.median(long_p) if long_p else 0:.2f}s")

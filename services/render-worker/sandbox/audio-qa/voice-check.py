"""Validates narration quality (WPM, pause median, RMS level, clipping, SNR) against aligned words.json.
usage: voice-check <narration.wav> <words.json>
"""
import json
import subprocess
import sys
import imageio_ffmpeg
import numpy as np

wav, wj = sys.argv[1:3]
d = json.load(open(wj, encoding="utf-8"))
words = d["words"]
if not words:
    raise SystemExit("[voice-check] No words found in words.json")
end = d.get("speech_end") or words[-1]["end"]

raw = subprocess.run([imageio_ffmpeg.get_ffmpeg_exe(), "-v", "error", "-i", wav, "-ac", "1", "-ar", "16000", "-f", "s16le", "-"], capture_output=True, check=True).stdout
a = np.frombuffer(raw, np.int16).astype(np.float32) / 32768
start = words[0]["t"]
dur = max(0.2, end - start)
wpm = len(words) / dur * 60
gaps = [(words[i + 1]["t"] - words[i]["end"], i) for i in range(len(words) - 1)]
pauses = [g for g in gaps if g[0] >= 0.15]
med = float(np.median([g[0] for g in pauses])) if pauses else 0.0
long_gaps = [(round(g, 2), words[i]["w"], words[i + 1]["w"]) for g, i in gaps if g > 0.9]

win = 1600
n = max(1, len(a) // win)
rms = np.sqrt((a[: n * win].reshape(n, win) ** 2).mean(axis=1) + 1e-12)
db = 20 * np.log10(rms)
speech = db[db > -40]
speech_med = float(np.median(speech)) if len(speech) else -60.0
noise = float(np.percentile(db, 5))
peak = float(np.abs(a).max()) if len(a) else 0.0
clipped = float((np.abs(a) > 0.985).mean() * 100) if len(a) else 0.0

issues = []
def line(name, value, ok, note=""):
    print(f"  {'OK  ' if ok else 'WARN'} {name:24s} {value}{('  <- ' + note) if note and not ok else ''}")
    if not ok:
        issues.append(name)

print(f"[voice-check] {len(words)} words, speech {start:.2f}s..{end:.2f}s ({dur:.1f}s)")
line("pace", f"{wpm:.0f} wpm (target 160-215)", 155 <= wpm <= 220, "tighten-pauses or re-generate")
line("pauses median", f"{med:.2f}s over {len(pauses)} pauses", 0.12 <= med <= 0.6 or not pauses)
line("long gaps (>0.9s)", f"{len(long_gaps)}: {long_gaps[:4]}", len(long_gaps) == 0)
line("leading silence", f"{start:.2f}s", start < 0.6)
line("speech level", f"{speech_med:.1f} dBFS median", speech_med > -35)
line("clipping", f"peak {20*np.log10(max(peak,1e-6)):.1f} dBFS, {clipped:.3f}% clipped", clipped < 0.05)
line("SNR", f"{speech_med - noise:.0f} dB above noise floor", speech_med - noise > 25)
print("[voice-check] RESULT:", "PASS" if not issues else "WARN (" + ", ".join(issues) + ")")

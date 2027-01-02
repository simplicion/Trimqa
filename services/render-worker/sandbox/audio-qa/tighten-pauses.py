"""Shortens silent pauses in a voice-over without touching spoken syllables and keeps word timestamps in sync.
usage: tighten-pauses <in.wav> <words.json> <out.wav> [--target 0.36] [--out-words words_tight.json] [--keep-words]
"""
import argparse
import json
import shutil
import subprocess
import wave
import numpy as np

try:
    import imageio_ffmpeg
    _FFMPEG_BIN = imageio_ffmpeg.get_ffmpeg_exe()
except ImportError:
    _FFMPEG_BIN = shutil.which("ffmpeg") or "ffmpeg"

ap = argparse.ArgumentParser()
ap.add_argument("src")
ap.add_argument("wj")
ap.add_argument("out")
ap.add_argument("--target", type=float, default=0.36)
ap.add_argument("--out-words", default="", help="Write shifted word timestamps JSON here (defaults to updating input words.json in place)")
ap.add_argument("--keep-words", action="store_true", help="Do not modify input words.json when --out-words is omitted")
args = ap.parse_args()

sr = 48000
raw = subprocess.run(
    [_FFMPEG_BIN, "-v", "error", "-i", args.src, "-ac", "1", "-ar", str(sr), "-f", "s16le", "-"],
    capture_output=True,
    check=True,
).stdout
a = np.frombuffer(raw, np.int16).astype(np.float32) / 32768.0
words_payload = json.load(open(args.wj, encoding="utf-8"))
words = words_payload.get("words") or []


def _word_start(item: dict) -> float:
    return float(item["t"] if "t" in item else item.get("start", 0.0))


def _word_end(item: dict) -> float:
    return float(item.get("end", _word_start(item)))


def _shift_sec(t_sec: float, cut_ranges: list[tuple[int, int]]) -> float:
    sample_idx = float(t_sec) * sr
    removed = 0.0
    for c0, c1 in cut_ranges:
        if sample_idx >= c1:
            removed += c1 - c0
        elif sample_idx > c0:
            removed += sample_idx - c0
            break
        else:
            break
    return round(max(0.0, (sample_idx - removed) / sr), 3)


gaps = [(_word_end(words[i]), _word_start(words[i + 1])) for i in range(len(words) - 1)]
long_gaps = [b - c for c, b in gaps if b - c >= 0.15]
cuts: list[tuple[int, int]] = []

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
    margin, fade = int(0.07 * sr), int(0.008 * sr)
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

out_words_path = args.out_words.strip() or ("" if args.keep_words else args.wj)
if out_words_path:
    updated_words = []
    for item in words:
        entry = dict(item)
        new_t = _shift_sec(_word_start(item), cuts)
        new_end = max(new_t, _shift_sec(_word_end(item), cuts))
        if "t" in entry or "start" not in entry:
            entry["t"] = new_t
        if "start" in entry:
            entry["start"] = new_t
        entry["end"] = new_end
        updated_words.append(entry)

    win = sr // 50  # 20ms RMS window matching align-words.py
    n_win = len(o) // win
    if n_win > 0:
        rms = np.sqrt((o[: n_win * win].reshape(n_win, win) ** 2).mean(axis=1) + 1e-12)
        loud = np.nonzero(20 * np.log10(rms) > -40)[0]
        new_speech_end = float((loud[-1] + 1) * win / sr) if len(loud) else len(o) / sr
    else:
        new_speech_end = len(o) / sr

    updated_payload = dict(words_payload)
    updated_payload["words"] = updated_words
    updated_payload["speech_end"] = round(new_speech_end, 3)
    if "durationSec" in updated_payload:
        updated_payload["durationSec"] = round(len(o) / sr, 3)
    with open(out_words_path, "w", encoding="utf-8") as fh:
        json.dump(updated_payload, fh, indent=1, ensure_ascii=False)
    print(f"[tighten-pauses] synced {len(updated_words)} words (speech_end={new_speech_end:.2f}s) -> {out_words_path}")

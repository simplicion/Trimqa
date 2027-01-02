"""Verifies rendered video frames, cuts, audio end/silence hold, and builds contact sheet.
usage: verify-final <video.mp4> [project_dir] [contact_sheet_out.jpg]
"""
import json
import os
import subprocess
import sys
import cv2
import imageio_ffmpeg
import numpy as np

if len(sys.argv) < 2:
    raise SystemExit("usage: verify-final <video.mp4> [project_dir] [contact_sheet_out.jpg]")

video = sys.argv[1]
proj = sys.argv[2] if len(sys.argv) > 2 else "/workspace/project"
sheet = sys.argv[3] if len(sys.argv) > 3 else "/workspace/out/verify_sheet.jpg"

fin_path = os.path.join(proj, "final.json")
words_path = os.path.join(proj, "words.json")
fin = json.load(open(fin_path, encoding="utf-8")) if os.path.exists(fin_path) else {}
words = json.load(open(words_path, encoding="utf-8")) if os.path.exists(words_path) else {}

cap = cv2.VideoCapture(video)
fps = cap.get(cv2.CAP_PROP_FPS) or 30.0
frames = []
while True:
    ok, f = cap.read()
    if not ok:
        break
    frames.append(f)
if not frames:
    raise SystemExit(f"ERROR: Could not read video frames from {video}")

n = len(frames)
H, W = frames[0].shape[:2]
print(f"[verify-final] {W}x{H} @ {fps:.0f}fps, {n} frames ({n/fps:.2f}s)")

captions = fin.get("captions", [])
band = lambda f: (f[int(H * 0.655) : int(H * 0.735), int(W * 0.1) : int(W * 0.9)].min(axis=2) > 236)
masks = [band(f) for f in frames]
if captions:
    blank = [i for i, m in enumerate(masks) if m.sum() < 150 and i >= captions[0]["f"]]
    change = [i for i in range(1, n) if (masks[i] ^ masks[i - 1]).sum() > 0.25 * max(masks[i].sum(), masks[i - 1].sum(), 1)]
    exp = [c["f"] for c in captions if c["f"] > 0]
    if exp and change:
        off = [min(change, key=lambda x: abs(x - e)) - e for e in exp]
        print(f"[verify-final] captions={len(exp)} detected={len(change)} offsets=[{min(off)}, {max(off)}] blank_after_first={len(blank)}")

shots_list = (fin.get("shots") or {}).get("shots") or []
starts = np.cumsum([0] + [s["frames"] for s in shots_list])[1:-1] if shots_list else np.array([], dtype=int)
diff = [float(np.abs(frames[i].astype(int) - frames[i - 1].astype(int)).mean()) for i in range(1, n)]
for s in starts:
    if 1 <= s < n:
        k = max(range(max(1, s - 3), min(n, s + 4)), key=lambda i: diff[i - 1])
        print(f"  cut frame {s}: peak pixel diff @ {k} (offset {k - s})")

# Visual Critique rubric checks (migrated from visual-critic): black frames & safe-zone / face check
black_frames = [i for i in range(n) if float(frames[i].mean()) < 4.5]
luma_p50 = float(np.median([frames[i].mean() for i in range(0, n, max(1, n // 12))]))
print(f"[verify-final] qa_luma_median={luma_p50:.1f} black_frames={len(black_frames)}")
if len(black_frames) > max(2, int(n * 0.08)):
    print(f"[verify-final] WARN: Excessive dark/blank frames detected ({len(black_frames)}/{n})")

raw = subprocess.run([imageio_ffmpeg.get_ffmpeg_exe(), "-v", "error", "-i", video, "-ac", "1", "-ar", "16000", "-f", "s16le", "-"], capture_output=True).stdout
a = np.frombuffer(raw, np.int16).astype(np.float32) / 32768
if len(a) >= 1600:
    win = 160
    m = len(a) // win
    rms = np.sqrt((a[: m * win].reshape(m, win) ** 2).mean(axis=1) + 1e-12)
    loud = np.nonzero(20 * np.log10(rms) > -50)[0]
    end = (loud[-1] + 1) * win / 16000 if len(loud) else 0
    speech_end = float(words.get("speech_end") or 0.0)
    print(f"[verify-final] audio={len(a)/16000:.2f}s last_sound={end:.2f}s speech_end={speech_end:.2f}s hold={n/fps - end:.2f}s")
    if speech_end > 0 and end > 0 and abs(end - speech_end) > 0.35:
        print(f"[verify-final] WARN: Audio/caption speech_end drift detected ({abs(end - speech_end):.2f}s); ensure captions & mix-audio use post-tighten words.json")

tiles = []
for s in [0] + list(starts):
    for k in (s, min(n - 1, s + 8)):
        t = cv2.resize(frames[min(n - 1, k)], (180, 240))
        cv2.putText(t, str(k), (4, 16), cv2.FONT_HERSHEY_SIMPLEX, 0.45, (0, 255, 255), 1)
        tiles.append(t)
tiles.append(cv2.resize(frames[n - 1], (180, 240)))
while len(tiles) % 9:
    tiles.append(np.zeros_like(tiles[0]))
cv2.imwrite(sheet, np.vstack([np.hstack(tiles[i : i + 9]) for i in range(0, len(tiles), 9)]))
print(f"[verify-final] wrote contact sheet -> {sheet}")

"""Visual & pacing QA scoring against a target profile.json.
usage: qa-score score <video.mp4> <profile.json> <out_dir> [--no-transcribe]
       qa-score frames <frames_dir> <profile.json>
       qa-score profile <target_video.mp4> <out_dir>
"""
import csv
import datetime
import glob
import json
import os
import subprocess
import sys
import cv2
import imageio_ffmpeg
import numpy as np

W, H = 360, 480
BAND = (int(H * 0.62), int(H * 0.76))
WEIGHTS = {"colour": 25, "detail": 10, "pacing": 15, "camera": 15, "captions": 10, "sound": 5, "narration": 10, "arc": 10}


def norm(h):
    h = np.asarray(h, np.float64)
    s = h.sum()
    return (h / s if s else h).tolist()


def hist_sim(p, q):
    return float(1 - 0.5 * np.abs(np.asarray(p) - np.asarray(q)).sum())


def close(x, target, tol):
    return float(max(0.0, 1 - abs(x - target) / tol)) if tol else 0.0


def picture_stats(small):
    m = np.ones((H, W), bool)
    m[BAND[0] : BAND[1]] = False
    hsv = cv2.cvtColor(small, cv2.COLOR_BGR2HSV)
    g = cv2.cvtColor(small, cv2.COLOR_BGR2GRAY)
    luma = np.histogram(g[m], 32, (0, 256))[0]
    sat = np.histogram(hsv[..., 1][m], 16, (0, 256))[0]
    hue = np.histogram(hsv[..., 0][m], 18, (0, 180), weights=hsv[..., 1][m].astype(np.float64))[0]
    edges = cv2.Canny(g, 40, 100)
    density = float(edges[m].mean() / 255)
    b, _, r = [float(small[..., i][m].mean()) for i in range(3)]
    return luma, sat, hue, density, float(g[m].mean()), r / max(b, 1)


def caption_box(frame):
    h, w = frame.shape[:2]
    y0, y1 = int(h * 0.60), int(h * 0.80)
    white = (frame[y0:y1].min(axis=2) > 235).astype(np.uint8)
    n, _, st, _ = cv2.connectedComponentsWithStats(white)
    keep = [i for i in range(1, n) if st[i, 4] > 40 and 12 < st[i, 3] < h * 0.09 and st[i, 2] < w * 0.25]
    if not keep:
        return None
    x0 = min(st[i, 0] for i in keep)
    x1 = max(st[i, 0] + st[i, 2] for i in keep)
    ya = min(st[i, 1] for i in keep) + y0
    yb = max(st[i, 1] + st[i, 3] for i in keep) + y0
    return (x0 + x1) / 2 / w, yb / h, (yb - ya) / h, (len(keep), int(round((x1 - x0) / 8)))


def read_frames(src):
    if os.path.isdir(src):
        for f in sorted(glob.glob(os.path.join(src, "*.jp*g")) + glob.glob(os.path.join(src, "*.png"))):
            yield cv2.imread(f)
    else:
        cap = cv2.VideoCapture(src)
        while True:
            ok, f = cap.read()
            if not ok:
                break
            yield f


def analyse(src, with_audio=True, transcribe=True):
    fps = cv2.VideoCapture(src).get(cv2.CAP_PROP_FPS) if not os.path.isdir(src) else 30.0
    if not fps or fps <= 0:
        fps = 30.0
    L, S, Hh = np.zeros(32), np.zeros(16), np.zeros(18)
    dens, lum, warm, motion, cuts, caps, sig = [], [], [], [], [0], [], []
    prev = prev_h = None
    tiles = []
    for i, f in enumerate(read_frames(src)):
        if f is None:
            continue
        small = cv2.resize(f, (W, H), interpolation=cv2.INTER_AREA)
        l, s, hh, d, mean_l, rb = picture_stats(small)
        L += l
        S += s
        Hh += hh
        dens.append(d)
        lum.append(mean_l)
        warm.append(rb)
        hsv = cv2.cvtColor(cv2.resize(small, (90, 120)), cv2.COLOR_BGR2HSV)
        hd = cv2.normalize(cv2.calcHist([hsv], [0, 1, 2], None, [16, 8, 8], [0, 180, 0, 256, 0, 256]), None).flatten()
        g = cv2.cvtColor(small, cv2.COLOR_BGR2GRAY).astype(np.float32)
        g[BAND[0] : BAND[1]] = 0
        if prev is not None:
            dh = cv2.compareHist(prev_h, hd, cv2.HISTCMP_BHATTACHARYYA)
            dp = float(np.abs(g - prev).mean())
            if (dh > 0.38 or (dh > 0.25 and dp > 28)) and i - cuts[-1] >= 6:
                cuts.append(i)
            else:
                motion.append(dp)
        prev, prev_h = g, hd
        c = caption_box(f)
        caps.append(c)
        sig.append(c[3] if c else None)
        if i % max(1, int(fps // 2)) == 0:
            tiles.append(cv2.resize(f, (150, 200)))
    n = max(1, len(lum))
    out = {
        "frames": n, "fps": fps, "duration": n / fps,
        "luma_hist": norm(L), "sat_hist": norm(S), "hue_hist": norm(Hh),
        "edge_hist": norm(np.histogram(dens or [0.0], 10, (0, 0.3))[0]),
        "edge_mean": float(np.mean(dens or [0.0])), "luma_mean": float(np.mean(lum or [0.0])),
        "warmth_mean": float(np.mean(warm or [1.0])),
    }
    if os.path.isdir(src):
        return out, tiles

    lens = np.diff(cuts + [n]) / fps
    out.update({
        "shots": len(lens), "shot_mean": float(lens.mean()), "shot_median": float(np.median(lens)),
        "cuts_per_min": float((len(lens) - 1) / (n / fps) * 60),
        "shot_hist": norm(np.histogram(lens, [0, 0.5, 1, 1.5, 2, 3, 99])[0]),
        "motion_hist": norm(np.histogram(motion or [0.0], [0, 0.3, 0.6, 1, 1.5, 2.5, 4, 7, 12, 999])[0]),
        "static_fraction": float(np.mean(np.asarray(motion or [0.0]) < 0.6)),
        "motion_median": float(np.median(motion or [0.0])),
    })
    have = [c for c in caps if c]
    first = next((i for i, c in enumerate(caps) if c), 0)
    changes = sum(1 for i in range(1, len(sig)) if sig[i] is not None and sig[i] != sig[i - 1])
    out.update({
        "caption_x": float(np.median([c[0] for c in have])) if have else 0,
        "caption_bottom": float(np.percentile([c[1] for c in have], 20)) if have else 0,
        "caption_height": float(np.percentile([c[2] for c in have], 90)) if have else 0,
        "caption_coverage": float(np.mean([c is not None for c in caps[first:]])) if have else 0,
        "caption_changes_per_s": changes / (n / fps),
    })
    third = max(1, n // 3)
    out.update({
        "arc_luma": float(np.mean(lum[-third:]) / max(np.mean(lum[:third]), 1)),
        "arc_warmth": float(np.mean(warm[-third:]) / max(np.mean(warm[:third]), 0.01)),
    })
    if with_audio:
        raw = subprocess.run([imageio_ffmpeg.get_ffmpeg_exe(), "-v", "error", "-i", src, "-ac", "1", "-ar", "16000", "-f", "s16le", "-"], capture_output=True).stdout
        a = np.frombuffer(raw, np.int16).astype(np.float32) / 32768
        if len(a) > 1600:
            win = 160
            m = len(a) // win
            rms = np.sqrt((a[: m * win].reshape(m, win) ** 2).mean(axis=1) + 1e-12)
            db = 20 * np.log10(rms)
            loud = np.nonzero(db > -50)[0]
            end = (loud[-1] + 1) * win / 16000 if len(loud) else 0
            out.update({
                "sound_end": float(end),
                "silent_hold": float(n / fps - end),
                "level_before_stop": float(db[max(0, loud[-1] - 9) : loud[-1] + 1].mean()) if len(loud) else -99,
            })
            if transcribe:
                try:
                    from faster_whisper import WhisperModel
                    models_dir = os.environ.get("WHISPER_MODELS_DIR", "/opt/whisper-models")
                    model_name = os.environ.get("WHISPER_MODEL", "auto")
                    if model_name == "auto":
                        model_name = "small" if os.path.isdir(os.path.join(models_dir, "models--Systran--faster-whisper-small")) else "base"
                    mkw = {"device": "cpu", "compute_type": "int8"}
                    if os.path.isdir(models_dir):
                        mkw["download_root"] = models_dir
                    segs, _ = WhisperModel(model_name, **mkw).transcribe(a, word_timestamps=True)
                    ws = [w for s in segs for w in (s.words or [])]
                    if len(ws) > 3:
                        gaps = [ws[i + 1].start - ws[i].end for i in range(len(ws) - 1)]
                        p = [g for g in gaps if g >= 0.15]
                        out.update({"words": len(ws), "wpm": float(len(ws) / max(0.2, ws[-1].end - ws[0].start) * 60), "pause_median": float(np.median(p)) if p else 0.0})
                except Exception as e:
                    out["narration_note"] = f"not measured: {e}"
    return out, tiles


def sheet(tiles, path, cols=12):
    if not tiles:
        return
    while len(tiles) % cols:
        tiles.append(np.zeros_like(tiles[0]))
    cv2.imwrite(path, np.vstack([np.hstack(tiles[i : i + cols]) for i in range(0, len(tiles), cols)]), [cv2.IMWRITE_JPEG_QUALITY, 88])


def compare(m, t):
    r = {}
    r["colour"] = (
        np.mean([hist_sim(m["luma_hist"], t["luma_hist"]), hist_sim(m["sat_hist"], t["sat_hist"]), hist_sim(m["hue_hist"], t["hue_hist"])]),
        f"brightness {hist_sim(m['luma_hist'], t['luma_hist']):.2f}, saturation {hist_sim(m['sat_hist'], t['sat_hist']):.2f}, hue {hist_sim(m['hue_hist'], t['hue_hist']):.2f}",
    )
    r["detail"] = (hist_sim(m["edge_hist"], t["edge_hist"]), f"edge density {m['edge_mean'] * 100:.1f}% vs {t['edge_mean'] * 100:.1f}%")
    if "shot_mean" not in m:
        return r
    r["pacing"] = (
        0.5 * hist_sim(m["shot_hist"], t["shot_hist"]) + 0.25 * close(m["shot_mean"], t["shot_mean"], t["shot_mean"]) + 0.25 * close(m["cuts_per_min"], t["cuts_per_min"], t["cuts_per_min"]),
        f"shot length mean {m['shot_mean']:.2f}s vs {t['shot_mean']:.2f}s; {m['cuts_per_min']:.0f} cuts/min",
    )
    r["camera"] = (
        0.6 * hist_sim(m["motion_hist"], t["motion_hist"]) + 0.4 * close(m["static_fraction"], t["static_fraction"], 0.3),
        f"motion median {m['motion_median']:.2f}; static frames {m['static_fraction']*100:.0f}%",
    )
    r["captions"] = (
        np.mean([close(m["caption_x"], t["caption_x"], 0.03), close(m["caption_bottom"], t["caption_bottom"], 0.015), close(m["caption_height"], t["caption_height"], 0.012), close(m["caption_coverage"], t["caption_coverage"], 0.2), close(m["caption_changes_per_s"], t["caption_changes_per_s"], t["caption_changes_per_s"])]),
        f"coverage {m['caption_coverage']*100:.0f}%, changes/s {m['caption_changes_per_s']:.1f}",
    )
    if "silent_hold" in m and "silent_hold" in t:
        r["sound"] = (0.5 * close(m["silent_hold"], t["silent_hold"], 0.6) + 0.5 * (1.0 if m["level_before_stop"] > -40 else 0.0), f"silent hold {m['silent_hold']:.2f}s")
    if "wpm" in m and "wpm" in t:
        r["narration"] = (0.6 * close(m["wpm"], t["wpm"], 60) + 0.4 * close(m["pause_median"], t["pause_median"], 0.3), f"{m['wpm']:.0f} wpm")
    r["arc"] = (0.5 * close(m["arc_luma"], t["arc_luma"], 0.5) + 0.5 * close(m["arc_warmth"], t["arc_warmth"], max(t["arc_warmth"], 0.5)), f"arc luma x{m['arc_luma']:.2f}")
    return r


def main():
    cmd = sys.argv[1]
    if cmd == "profile":
        video, out = sys.argv[2:4]
        os.makedirs(out, exist_ok=True)
        m, tiles = analyse(video)
        json.dump(m, open(os.path.join(out, "profile.json"), "w"), indent=1)
        sheet(tiles, os.path.join(out, "target_sheet.jpg"))
        print(f"[qa-score] target profile: {m['shots']} shots, mean {m['shot_mean']:.2f}s -> {out}")
    elif cmd == "frames":
        m, _ = analyse(sys.argv[2])
        t = json.load(open(sys.argv[3]))
        for k, (s, why) in compare(m, t).items():
            print(f"  {k:10s} {s*100:5.1f}/100  {why}")
    elif cmd == "score":
        no_tx = "--no-transcribe" in sys.argv
        args = [x for x in sys.argv[2:] if x != "--no-transcribe"]
        video, prof, out = args[:3]
        os.makedirs(out, exist_ok=True)
        m, tiles = analyse(video, transcribe=not no_tx)
        t = json.load(open(prof))
        r = compare(m, t)
        used = {k: WEIGHTS[k] for k in r}
        total = sum(r[k][0] * used[k] for k in r) / max(1, sum(used.values())) * 100
        rep = {"video": video, "measured_score": round(total, 1), "categories": {k: {"score": round(r[k][0] * 100, 1), "weight": WEIGHTS[k], "numbers": r[k][1]} for k in r}, "metrics": m}
        json.dump(rep, open(os.path.join(out, "report.json"), "w"), indent=1)
        sheet(tiles, os.path.join(out, "video_sheet.jpg"))
        print(f"[qa-score] measured score: {total:.1f}/100 -> {out}")


if __name__ == "__main__":
    main()

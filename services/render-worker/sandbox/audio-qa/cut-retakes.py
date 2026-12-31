#!/usr/bin/env python3
"""Detects hesitation filler words ('um', 'uh', 'erm', 'ah') and immediate repeated
false-start stutters from Whisper word timestamps and emits a tightly stitched clip.
usage: cut-retakes <input.mp4> <words.json> <output.mp4> [--min-cut-sec 0.14]
"""
import argparse
import json
import re
import subprocess
import tempfile
from pathlib import Path
from typing import Any, Dict, List, Tuple

FILLER_WORDS = {"um", "uh", "erm", "er", "ah", "uhh", "umm", "hmm", "hm"}


def compute_keep_intervals(words: List[Dict[str, Any]], total_dur: float, min_cut_sec: float = 0.14) -> List[Tuple[float, float]]:
    if total_dur <= 0.3 or not words:
        return [(0.0, max(0.3, total_dur))]
    drop_ranges: List[Tuple[float, float]] = []
    norm = [re.sub(r"[^a-z0-9]", "", str(w.get("word") or w.get("text") or "").lower()) for w in words]
    for i, w in enumerate(words):
        token = norm[i]
        st = float(w.get("start") if w.get("start") is not None else float(w.get("startMs") or 0) / 1000.0)
        en = float(w.get("end") if w.get("end") is not None else float(w.get("endMs") or 0) / 1000.0)
        if en - st < min_cut_sec or en <= st:
            continue
        is_filler = token in FILLER_WORDS
        next_st = (
            float(words[i + 1].get("start") if words[i + 1].get("start") is not None else float(words[i + 1].get("startMs") or 0) / 1000.0)
            if i + 1 < len(words)
            else 0.0
        )
        is_stutter = i + 1 < len(words) and len(token) >= 2 and token == norm[i + 1] and (next_st - en) < 0.7
        if is_filler or is_stutter:
            p_st = max(0.0, st - 0.02)
            p_en = min(total_dur, en + 0.02)
            if not drop_ranges or p_st > drop_ranges[-1][1] + 0.04:
                drop_ranges.append((p_st, p_en))
            else:
                drop_ranges[-1] = (drop_ranges[-1][0], max(drop_ranges[-1][1], p_en))
    if not drop_ranges:
        return [(0.0, total_dur)]
    keeps: List[Tuple[float, float]] = []
    cur = 0.0
    for d_st, d_en in drop_ranges:
        if d_st - cur >= 0.18:
            keeps.append((round(cur, 3), round(d_st, 3)))
        cur = max(cur, d_en)
    if total_dur - cur >= 0.18:
        keeps.append((round(cur, 3), round(total_dur, 3)))
    return keeps if keeps else [(0.0, total_dur)]


def probe_duration(path: str) -> float:
    p = subprocess.run(
        ["ffprobe", "-v", "quiet", "-show_entries", "format=duration", "-of", "default=nk=1:nw=1", path],
        capture_output=True,
        text=True,
        check=True,
    )
    return float(p.stdout.strip() or 0.0)


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("input")
    ap.add_argument("words_json")
    ap.add_argument("output")
    ap.add_argument("--min-cut-sec", type=float, default=0.14)
    args = ap.parse_args()

    total_dur = probe_duration(args.input)
    payload = json.loads(Path(args.words_json).read_text(encoding="utf-8"))
    words = payload.get("words") if isinstance(payload, dict) else payload
    keeps = compute_keep_intervals(words or [], total_dur, args.min_cut_sec)
    if len(keeps) == 1 and (keeps[0][1] - keeps[0][0]) >= total_dur - 0.12:
        subprocess.run(["ffmpeg", "-y", "-i", args.input, "-c", "copy", args.output], check=True)
        print(f"[cut-retakes] No fillers/retakes removed ({total_dur:.2f}s).")
        return

    with tempfile.TemporaryDirectory(prefix="cut-retakes-") as td:
        tdir = Path(td)
        segs: List[Path] = []
        for idx, (st, en) in enumerate(keeps):
            sp = tdir / f"s_{idx:03d}.mp4"
            subprocess.run(
                [
                    "ffmpeg", "-y", "-ss", f"{st:.3f}", "-to", f"{en:.3f}", "-i", args.input,
                    "-c:v", "libx264", "-preset", "veryfast", "-crf", "18",
                    "-c:a", "aac", "-ar", "48000", "-ac", "2", str(sp),
                ],
                check=True,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
            )
            segs.append(sp)
        cat = tdir / "concat.txt"
        cat.write_text("\n".join(f"file '{s.as_posix()}'" for s in segs), encoding="utf-8")
        subprocess.run(
            [
                "ffmpeg", "-y", "-f", "concat", "-safe", "0", "-i", str(cat),
                "-c:v", "libx264", "-preset", "veryfast", "-crf", "18",
                "-c:a", "aac", "-ar", "48000", "-ac", "2", args.output,
            ],
            check=True,
        )
    print(f"[cut-retakes] Trimmed to {sum(b - a for a, b in keeps):.2f}s from {total_dur:.2f}s.")


if __name__ == "__main__":
    main()

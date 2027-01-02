#!/usr/bin/env python3
"""Deterministic Zero-LLM Sandbox Runner for Trimqa's Shorts Caption & Template Editor.

Consumes /workspace/REQUEST.json (instructions.captionEditorSpec), runs FFmpeg +
DeepFilterNet3 + Auto-Editor + Vidstab/Deshake + faster-whisper + Remotion CaptionEditorComp
without invoking any paid LLM CLI agent, and writes final.mp4 + thumb.jpg + subtitles.{srt,vtt,ass}.
"""
import json
import math
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path
from typing import Any, Dict, List, Optional, Tuple

PROJECT_DIR = Path("/workspace/project")
PUBLIC_DIR = PROJECT_DIR / "public"
OUT_DIR = Path(os.environ.get("OUT_DIR", "/workspace/out"))
ASSETS_DIR = Path("/workspace/assets")
REQUEST_PATH = Path(os.environ.get("REQUEST_JSON", "/workspace/REQUEST.json"))


def write_progress(percent: int, status: str, message: str) -> None:
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    tmp = OUT_DIR / "progress.json.tmp"
    final = OUT_DIR / "progress.json"
    try:
        tmp.write_text(
            json.dumps({"percent": max(10, min(84, int(percent))), "status": status, "message": message}) + "\n",
            encoding="utf-8",
        )
        tmp.replace(final)
    except Exception:
        pass


def run_cmd(cmd: List[str], cwd: Optional[Path] = None, timeout: int = 1800) -> Tuple[int, str, str]:
    p = subprocess.run(
        cmd,
        cwd=str(cwd) if cwd else None,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
        timeout=timeout,
    )
    return p.returncode, p.stdout, p.stderr


def ffprobe_info(path: Path) -> Dict[str, Any]:
    rc, out, _ = run_cmd(
        ["ffprobe", "-v", "quiet", "-print_format", "json", "-show_format", "-show_streams", str(path)],
        timeout=60,
    )
    if rc != 0 or not out.strip():
        return {"width": 1080, "height": 1920, "durationSec": 0.0, "hasVideo": False, "hasAudio": False}
    try:
        d = json.loads(out)
        streams = d.get("streams") or []
        fmt = d.get("format") or {}
        v = next((s for s in streams if s.get("codec_type") == "video"), None)
        a = next((s for s in streams if s.get("codec_type") == "audio"), None)
        return {
            "width": int((v or {}).get("width") or 1080),
            "height": int((v or {}).get("height") or 1920),
            "durationSec": round(float(fmt.get("duration") or (v or a or {}).get("duration") or 0.0), 3),
            "hasVideo": v is not None,
            "hasAudio": a is not None,
        }
    except Exception:
        return {"width": 1080, "height": 1920, "durationSec": 0.0, "hasVideo": False, "hasAudio": False}


def has_ffmpeg_filter(filter_name: str) -> bool:
    rc, out, err = run_cmd(["ffmpeg", "-hide_banner", "-filters"], timeout=20)
    return rc == 0 and (filter_name in (out + err))


def eq_preset_filters(preset: str) -> List[str]:
    p = (preset or "flat").strip().lower()
    if p == "voice_clarity":
        return [
            "highpass=f=85",
            "equalizer=f=260:t=q:w=1.3:g=-2.5",
            "equalizer=f=3200:t=q:w=1.4:g=3.2",
            "equalizer=f=8200:t=q:w=1.2:g=1.8",
        ]
    if p == "bass_boost":
        return ["equalizer=f=110:t=q:w=1.1:g=4.5", "equalizer=f=3000:t=q:w=1.4:g=1.2"]
    if p == "warm_podcast":
        return [
            "highpass=f=70",
            "equalizer=f=180:t=q:w=1.2:g=2.4",
            "equalizer=f=2400:t=q:w=1.4:g=2.0",
            "equalizer=f=9000:t=q:w=1.2:g=-1.2",
        ]
    if p == "bright_crisp":
        return ["highpass=f=90", "equalizer=f=5500:t=q:w=1.3:g=3.5", "equalizer=f=10000:t=q:w=1.2:g=2.5"]
    return []


def atempo_chain(speed: float) -> str:
    s = max(0.25, min(4.0, float(speed or 1.0)))
    if abs(s - 1.0) < 0.01:
        return ""
    parts: List[str] = []
    cur = s
    while cur > 2.0:
        parts.append("atempo=2.0")
        cur /= 2.0
    while cur < 0.5:
        parts.append("atempo=0.5")
        cur /= 0.5
    parts.append(f"atempo={cur:.4f}")
    return ",".join(parts)


def _f(d: Dict[str, Any], key: str, default: float) -> float:
    v = d.get(key)
    if v is None:
        return default
    try:
        return float(v)
    except Exception:
        return default


def build_17_color_filters(flt: Optional[Dict[str, Any]], enhance_video: bool) -> List[str]:
    out: List[str] = []
    if enhance_video:
        out.append("hqdn3d=1.2:0.9:3.2:2.4")
        out.append("deband=1thr=0.018:2thr=0.018:3thr=0.018:blur=1")
    if not flt or not isinstance(flt, dict):
        if enhance_video:
            out.append("eq=contrast=1.03:saturation=1.05:gamma=1.02")
            out.append("cas=strength=0.34")
        return out

    noise_red = max(0.0, min(1.0, _f(flt, "noiseReduction", 0.0)))
    if noise_red > 0.02 and not enhance_video:
        s_l = round(1.5 + noise_red * 5.0, 2)
        out.append(f"hqdn3d={s_l}:{round(s_l*0.75, 2)}:{round(s_l*1.8, 2)}:{round(s_l*1.4, 2)}")

    # Frontend & backend colorGrade sends 0-centered deltas (-1.0..1.0); support both 0-centered and 1-centered gracefully.
    brightness_delta = _f(flt, "brightness", 0.0)
    contrast = 1.0 + _f(flt, "contrast", 0.0)
    saturation = 1.0 + _f(flt, "saturation", 0.0)
    exposure = _f(flt, "exposure", 0.0)
    highlights = _f(flt, "highlights", 0.0)
    shadows = _f(flt, "shadows", 0.0)
    whites = _f(flt, "whites", 0.0)
    blacks = _f(flt, "blacks", 0.0)
    clarity = _f(flt, "clarity", 0.0)
    vibrance = _f(flt, "vibrance", 0.0)
    temperature = _f(flt, "temperature", 0.0)
    tint = _f(flt, "tint", 0.0)
    raw_sharp = flt.get("sharpness") if flt.get("sharpness") is not None else flt.get("sharpen")
    sharpen = float(raw_sharp) if raw_sharp is not None else 0.0
    vignette = max(0.0, min(1.0, _f(flt, "vignette", 0.0)))
    fade = max(0.0, min(1.0, _f(flt, "fade", 0.0)))

    preset = str(flt.get("preset") or "none").strip().lower()
    if preset in {"moody_noir", "noir_bw"}:
        saturation = 0.0
    elif preset in {"punchy_pop", "vivid"}:
        saturation = max(saturation, 1.25)
    elif preset in {"crisp_tech", "cinematic_teal_orange"}:
        temperature += 0.14
        contrast *= 1.06
    elif preset in {"warm_film", "vintage_warm"}:
        temperature += 0.18
        fade = max(fade, 0.12)
    elif preset in {"clean_creator", "glow"}:
        brightness_delta += 0.04
        contrast *= 1.03

    eff_contrast = max(0.25, min(2.4, contrast * (1.0 + clarity * 0.2)))
    eff_sat = max(0.0, min(2.5, saturation * (1.0 + vibrance * 0.28)))
    tonal_off = brightness_delta * 0.45 + exposure * 0.22 + (shadows + whites - blacks) * 0.07 + highlights * 0.05
    eff_gamma = max(0.4, min(2.5, 1.0 - shadows * 0.18 + blacks * 0.12 + highlights * 0.08 + (0.02 if enhance_video else 0.0)))
    if (
        abs(tonal_off) > 0.005
        or abs(eff_contrast - 1.0) > 0.005
        or abs(eff_sat - 1.0) > 0.005
        or abs(eff_gamma - 1.0) > 0.005
        or enhance_video
    ):
        c_val = eff_contrast * (1.03 if enhance_video else 1.0)
        s_val = eff_sat * (1.04 if enhance_video else 1.0)
        b_val = max(-0.8, min(0.8, tonal_off))
        out.append(f"eq=brightness={b_val:.3f}:contrast={c_val:.3f}:saturation={s_val:.3f}:gamma={eff_gamma:.3f}")

    if abs(temperature) > 0.01 or abs(tint) > 0.01:
        rs = max(-0.6, min(0.6, temperature * 0.25 + tint * 0.08))
        gs = max(-0.6, min(0.6, -tint * 0.22))
        bs = max(-0.6, min(0.6, -temperature * 0.25 + tint * 0.08))
        out.append(f"colorbalance=rs={rs:.3f}:gs={gs:.3f}:bs={bs:.3f}:rm={rs*0.7:.3f}:gm={gs*0.7:.3f}:bm={bs*0.7:.3f}")

    if fade > 0.02:
        lift = round(fade * 0.16, 3)
        out.append(f"curves=all='0/{lift} 1/1'")

    if sharpen > 0.02 or clarity > 0.02 or enhance_video:
        amount = min(2.0, 0.35 + sharpen * 1.15 + max(0.0, clarity) * 0.45)
        out.append(f"unsharp=5:5:{amount:.2f}:5:5:0.0")

    if vignette > 0.02:
        angle = round(math.pi / (2.0 + vignette * 1.8), 3)
        out.append(f"vignette=angle={angle}")

    return out


def stabilize_video_file(src: Path, dst: Path) -> Path:
    if has_ffmpeg_filter("vidstabtransform"):
        trf = src.with_suffix(".trf")
        rc1, _, _ = run_cmd(
            ["ffmpeg", "-y", "-i", str(src), "-vf", f"vidstabdetect=shakiness=6:accuracy=12:result={trf}", "-f", "null", "-"],
            timeout=900,
        )
        if rc1 == 0 and trf.exists():
            rc2, _, _ = run_cmd(
                [
                    "ffmpeg", "-y", "-i", str(src),
                    "-vf", f"vidstabtransform=input={trf}:smoothing=10:zoom=0:optzoom=1:interpol=bicubic,unsharp=5:5:0.45:3:3:0.15",
                    "-c:v", "libx264", "-preset", "veryfast", "-crf", "19", "-c:a", "copy",
                    str(dst),
                ],
                timeout=900,
            )
            trf.unlink(missing_ok=True)
            if rc2 == 0 and dst.exists() and dst.stat().st_size > 2048:
                print("[caption-editor] Applied vidstab optical flow stabilization.", flush=True)
                return dst
    rc_d, _, _ = run_cmd(
        ["ffmpeg", "-y", "-i", str(src), "-vf", "deshake", "-c:v", "libx264", "-preset", "veryfast", "-crf", "19", "-c:a", "copy", str(dst)],
        timeout=900,
    )
    if rc_d == 0 and dst.exists() and dst.stat().st_size > 2048:
        print("[caption-editor] Applied FFmpeg deshake stabilization.", flush=True)
        return dst
    return src


FILLER_WORDS = {
    "um", "uh", "erm", "er", "ah", "uhh", "umm", "hmm", "hm",
}


def compute_keep_intervals_without_fillers(
    words: List[Dict[str, Any]],
    total_dur: float,
    min_cut_sec: float = 0.14,
) -> List[Tuple[float, float]]:
    """Identify spoken intervals to keep after dropping hesitation fillers ('um', 'uh', 'erm')
    and immediate repeated false-start words (e.g. 'so so we' -> keep second 'so')."""
    if total_dur <= 0.3 or not words:
        return [(0.0, max(0.3, total_dur))]

    drop_ranges: List[Tuple[float, float]] = []
    norm = [re.sub(r"[^a-z0-9]", "", str(w.get("word") or "").lower()) for w in words]
    for i, w in enumerate(words):
        token = norm[i]
        st = float(w.get("start") or 0.0)
        en = float(w.get("end") or (st + 0.2))
        if en - st < min_cut_sec or en <= st:
            continue
        is_filler = token in FILLER_WORDS
        # Immediate duplicate false-start word separated by a brief hesitation or back-to-back
        is_stutter = (
            i + 1 < len(words)
            and len(token) >= 2
            and token == norm[i + 1]
            and (float(words[i + 1].get("start") or en) - en) < 0.7
        )
        if is_filler or is_stutter:
            pad_st = max(0.0, st - 0.02)
            pad_en = min(total_dur, en + 0.02)
            if not drop_ranges or pad_st > drop_ranges[-1][1] + 0.04:
                drop_ranges.append((pad_st, pad_en))
            else:
                drop_ranges[-1] = (drop_ranges[-1][0], max(drop_ranges[-1][1], pad_en))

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


def remove_fillers_and_retakes(src_mp4: Path, out_mp4: Path, voice_wav: Path, cap_lang: str) -> Tuple[Path, bool]:
    info = ffprobe_info(src_mp4)
    total_dur = float(info.get("durationSec") or 0.0)
    if total_dur < 1.2:
        return src_mp4, False
    with tempfile.TemporaryDirectory(prefix="ce-fill-") as td:
        tdir = Path(td)
        w_json = tdir / "words.json"
        cmd = ["/usr/local/bin/whisper-transcribe", "--audio", str(voice_wav), "--out", str(w_json)]
        if cap_lang and cap_lang != "auto":
            cmd.extend(["--language", cap_lang])
        run_cmd(cmd, timeout=600)
        if not w_json.exists():
            return src_mp4, False
        data = json.loads(w_json.read_text(encoding="utf-8"))
        words = normalize_caption_words(data.get("words") or [])
        keeps = compute_keep_intervals_without_fillers(words, total_dur)
        if len(keeps) == 1 and (keeps[0][1] - keeps[0][0]) >= total_dur - 0.12:
            return src_mp4, False
        kept_dur = sum(b - a for a, b in keeps)
        if kept_dur < max(0.8, total_dur * 0.35):
            # Safety guard against over-trimming short clips
            return src_mp4, False

        segs: List[Path] = []
        for idx, (st, en) in enumerate(keeps):
            seg_p = tdir / f"k_{idx:03d}.mp4"
            rc, _, _ = run_cmd(
                [
                    "ffmpeg", "-y", "-ss", f"{st:.3f}", "-to", f"{en:.3f}", "-i", str(src_mp4),
                    "-c:v", "libx264", "-preset", "veryfast", "-crf", "18",
                    "-c:a", "aac", "-ar", "48000", "-ac", "2", str(seg_p),
                ],
                timeout=300,
            )
            if rc == 0 and seg_p.exists() and seg_p.stat().st_size > 1024:
                segs.append(seg_p)
        if not segs:
            return src_mp4, False
        concat_txt = tdir / "concat.txt"
        concat_txt.write_text("\n".join(f"file '{s.as_posix()}'" for s in segs), encoding="utf-8")
        rc_c, _, _ = run_cmd(
            [
                "ffmpeg", "-y", "-f", "concat", "-safe", "0", "-i", str(concat_txt),
                "-c:v", "libx264", "-preset", "veryfast", "-crf", "18",
                "-c:a", "aac", "-ar", "48000", "-ac", "2", str(out_mp4),
            ],
            timeout=600,
        )
        if rc_c == 0 and out_mp4.exists() and out_mp4.stat().st_size > 2048:
            print(f"[caption-editor] Trimmed fillers/retakes ({total_dur:.2f}s -> {kept_dur:.2f}s).", flush=True)
            return out_mp4, True
    return src_mp4, False


def detect_face_crop_center_x(src_mp4: Path) -> Optional[float]:
    """Sample frames with OpenCV Haar cascade (if available) to locate speaker horizontal center (0..1)."""
    try:
        import cv2  # type: ignore
    except Exception:
        return None
    cap = cv2.VideoCapture(str(src_mp4))
    if not cap.isOpened():
        return None
    try:
        cascade_path = Path(cv2.data.haarcascades) / "haarcascade_frontalface_default.xml"
        if not cascade_path.exists():
            return None
        face_cc = cv2.CascadeClassifier(str(cascade_path))
        total_frames = int(cap.get(cv2.CAP_PROP_FRAME_COUNT) or 0)
        fps = max(1.0, float(cap.get(cv2.CAP_PROP_FPS) or 30.0))
        step = max(1, int(fps))
        samples: List[float] = []
        idx = 0
        while idx < max(1, total_frames) and len(samples) < 20:
            cap.set(cv2.CAP_PROP_POS_FRAMES, idx)
            ok, frame = cap.read()
            if not ok or frame is None:
                break
            h, w = frame.shape[:2]
            if w > 0 and h > 0:
                gray = cv2.cvtColor(frame, cv2.COLOR_BGR2GRAY)
                faces = face_cc.detectMultiScale(gray, scaleFactor=1.15, minNeighbors=4, minSize=(48, 48))
                if len(faces) > 0:
                    x, _y, fw, _fh = max(faces, key=lambda r: int(r[2]) * int(r[3]))
                    samples.append(max(0.15, min(0.85, (x + fw / 2.0) / float(w))))
            idx += step
        if not samples:
            return None
        samples.sort()
        return round(samples[len(samples) // 2], 4)
    finally:
        cap.release()


def clean_and_master_audio(
    src_media: Path,
    out_wav: Path,
    clean_noise: bool,
    level_volume: bool,
    eq_preset: str,
    volume_db: float,
) -> Path:
    info = ffprobe_info(src_media)
    if not info.get("hasAudio"):
        run_cmd(["ffmpeg", "-y", "-f", "lavfi", "-i", "anullsrc=r=48000:cl=stereo", "-t", str(max(1.0, info.get("durationSec") or 1.0)), str(out_wav)])
        return out_wav

    with tempfile.TemporaryDirectory(prefix="ce-aud-") as td:
        tdir = Path(td)
        raw = tdir / "raw.wav"
        df_dir = tdir / "df"
        df_dir.mkdir(exist_ok=True)
        run_cmd(["ffmpeg", "-y", "-i", str(src_media), "-vn", "-ar", "48000", "-ac", "1", "-c:a", "pcm_s16le", str(raw)], timeout=300)
        cur = raw
        df_bin = shutil.which("deep-filter") or "/usr/local/bin/deep-filter"
        if clean_noise and Path(df_bin).exists() and cur.exists():
            rc_df, _, _ = run_cmd([df_bin, "--compensate-delay", "--pf", "--pf-beta", "0.02", str(cur), "-o", str(df_dir)], timeout=600)
            cand = df_dir / cur.name
            if rc_df == 0 and cand.exists() and cand.stat().st_size > 1024:
                cur = cand

        filters: List[str] = []
        filters.extend(eq_preset_filters(eq_preset))
        if abs(volume_db) > 0.25 and volume_db > -59.0:
            filters.append(f"volume={volume_db:.1f}dB")
        elif volume_db <= -59.0:
            filters.append("volume=0")
        if level_volume and volume_db > -59.0:
            filters.append("acompressor=threshold=-20dB:ratio=2.4:attack=10:release=140:knee=4:makeup=1.5")
            filters.append("loudnorm=I=-14:TP=-1.5:LRA=7")
        filters.append("alimiter=limit=-1.2dB")

        run_cmd(["ffmpeg", "-y", "-i", str(cur), "-af", ",".join(filters), "-ar", "48000", "-ac", "2", str(out_wav)], timeout=300)
    return out_wav


def format_srt_ts(sec: float) -> str:
    ms = max(0, int(round(sec * 1000)))
    return f"{ms // 3600000:02d}:{(ms % 3600000) // 60000:02d}:{(ms % 60000) // 1000:02d},{ms % 1000:03d}"


def format_vtt_ts(sec: float) -> str:
    ms = max(0, int(round(sec * 1000)))
    return f"{ms // 3600000:02d}:{(ms % 3600000) // 60000:02d}:{(ms % 60000) // 1000:02d}.{ms % 1000:03d}"


def format_ass_ts(sec: float) -> str:
    ms = max(0, int(round(sec * 1000)))
    return f"{ms // 3600000}:{(ms % 3600000) // 60000:02d}:{(ms % 60000) // 1000:02d}.{(ms % 1000) // 10:02d}"


def write_subtitle_files(segments: List[Dict[str, Any]], font_family: str = "Inter") -> None:
    if not segments:
        return
    srt_lines, vtt_lines = [], ["WEBVTT", ""]
    ass_lines = [
        "[Script Info]",
        "Title: Trimqa Captions",
        "ScriptType: v4.00+",
        "PlayResX: 1080",
        "PlayResY: 1920",
        "",
        "[V4+ Styles]",
        "Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding",
        f"Style: Default,{font_family},62,&H0000E6FF,&H00FFFFFF,&H00000000,&H80000000,-1,0,0,0,100,100,0,0,1,3.5,2,2,60,60,260,1",
        "",
        "[Events]",
        "Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text",
    ]
    for idx, seg in enumerate(segments, 1):
        st = float(seg.get("start") or 0.0)
        en = float(seg.get("end") or (st + 1.0))
        txt = str(seg.get("text") or "").strip()
        if not txt:
            continue
        srt_lines.extend([str(idx), f"{format_srt_ts(st)} --> {format_srt_ts(en)}", txt, ""])
        vtt_lines.extend([f"{format_vtt_ts(st)} --> {format_vtt_ts(en)}", txt, ""])
        words = seg.get("words") or []
        if words:
            k_parts = []
            for w in words:
                wdur = max(1, min(3000, int(round((float(w.get("end", st)) - float(w.get("start", st))) * 100))))
                wt = str(w.get("word") or "").replace("{", "(").replace("}", ")")
                k_parts.append(f"{{\\kf{wdur}}}{wt}")
            ass_txt = " ".join(k_parts)
        else:
            ass_txt = txt.replace("{", "(").replace("}", ")")
        ass_lines.append(f"Dialogue: 0,{format_ass_ts(st)},{format_ass_ts(en)},Default,,0,0,0,,{ass_txt}")

    (OUT_DIR / "subtitles.srt").write_text("\n".join(srt_lines), encoding="utf-8")
    (OUT_DIR / "subtitles.vtt").write_text("\n".join(vtt_lines), encoding="utf-8")
    (OUT_DIR / "subtitles.ass").write_text("\n".join(ass_lines), encoding="utf-8")


def normalize_caption_words(raw_words: List[Dict[str, Any]]) -> List[Dict[str, Any]]:
    out: List[Dict[str, Any]] = []
    for idx, w in enumerate(raw_words or []):
        if not isinstance(w, dict):
            continue
        text = str(w.get("word") or w.get("text") or "").strip()
        if not text:
            continue
        if w.get("start") is not None:
            st = float(w["start"])
        elif w.get("startMs") is not None:
            st = float(w["startMs"]) / 1000.0
        else:
            st = idx * 0.25
        if w.get("end") is not None:
            en = float(w["end"])
        elif w.get("endMs") is not None:
            en = float(w["endMs"]) / 1000.0
        else:
            en = st + 0.25
        out.append({**w, "word": text, "start": round(max(0.0, st), 3), "end": round(max(st + 0.06, en), 3)})
    return out


def normalize_caption_segments(raw_segments: List[Dict[str, Any]]) -> List[Dict[str, Any]]:
    out: List[Dict[str, Any]] = []
    for idx, s in enumerate(raw_segments or []):
        if not isinstance(s, dict):
            continue
        text = str(s.get("text") or "").strip()
        if not text:
            continue
        if s.get("start") is not None:
            st = float(s["start"])
        elif s.get("startMs") is not None:
            st = float(s["startMs"]) / 1000.0
        else:
            st = idx * 1.0
        if s.get("end") is not None:
            en = float(s["end"])
        elif s.get("endMs") is not None:
            en = float(s["endMs"]) / 1000.0
        else:
            en = st + 1.0
        out.append({
            **s,
            "text": text,
            "start": round(max(0.0, st), 3),
            "end": round(max(st + 0.12, en), 3),
            "words": normalize_caption_words(s.get("words") or []),
        })
    return out


def resolve_template_latin_font(template_id: str) -> str:
    for ts_path in (Path("/opt/trimqa-runtime-src/captionTemplates.ts"), PROJECT_DIR / "src" / "lib" / "captionTemplates.ts"):
        if ts_path.exists():
            try:
                src = ts_path.read_text(encoding="utf-8", errors="ignore")
                block_m = re.search(rf'"id"\s*:\s*"{re.escape(template_id)}".*?"latin"\s*:\s*"([^"]+)"', src, re.S)
                if block_m:
                    return block_m.group(1)
            except Exception:
                pass
    return "Inter"


def main() -> None:
    req = json.loads(REQUEST_PATH.read_text(encoding="utf-8"))
    ins = req.get("instructions") or {}
    spec = ins.get("captionEditorSpec") or {}
    manifest_path = ASSETS_DIR / "MANIFEST.json"
    manifest = json.loads(manifest_path.read_text(encoding="utf-8")) if manifest_path.exists() else []

    auto_opts = spec.get("autoOptions") or {}
    auto_cut_silences = bool(spec.get("autoCutSilences", auto_opts.get("cutSilences", False)))
    auto_cut_fillers = bool(spec.get("autoCutFillers", auto_opts.get("cutFillers", False)))
    auto_reframe = bool(spec.get("autoReframe", auto_opts.get("autoReframe", False)))
    clean_voice_noise = bool(spec.get("cleanVoiceNoise", auto_opts.get("cleanVoiceNoise", True)))
    level_volume = bool(spec.get("levelVolume", auto_opts.get("levelVolume", True)))
    enhance_video = bool(spec.get("enhanceVideoQuality", auto_opts.get("enhanceVideoQuality", False)))
    stabilize_video = bool(spec.get("stabilizeVideo", auto_opts.get("stabilizeVideo", False)))
    auto_captions = bool(spec.get("autoCaptions", auto_opts.get("autoCaptions", True)))

    audio_cfg = spec.get("audio") or {}
    eq_preset = str(spec.get("audioEqPreset") or audio_cfg.get("eqPreset") or "voice_clarity")
    master_vol_db = float(
        spec.get("masterVolumeDb")
        if spec.get("masterVolumeDb") is not None
        else (audio_cfg.get("masterVolumeDb") or 0.0)
    )
    bgm_asset_idx = spec.get("bgmAssetIndex") if spec.get("bgmAssetIndex") is not None else audio_cfg.get("bgmAssetIndex")
    bgm_volume_db = float(
        spec.get("bgmVolumeDb")
        if spec.get("bgmVolumeDb") is not None
        else (audio_cfg.get("bgmVolumeDb") or -16.0)
    )
    auto_duck = bool(spec.get("autoDuck", audio_cfg.get("autoDuck", True)))
    extract_format = str(spec.get("extractAudioFormat") or "").strip().lower()
    upscale_quality = str(spec.get("upscaleQuality") or "hd_1080").strip()
    is_2k = upscale_quality == "uhd_2k"

    export_mode = str(spec.get("exportMode") or "video")
    if export_mode not in {"video", "green_screen", "blue_screen"}:
        export_mode = "video"

    width, height = (1440, 2560) if is_2k else (1080, 1920)
    work_tmp = Path(tempfile.mkdtemp(prefix="trimqa-ce-"))
    PUBLIC_DIR.mkdir(parents=True, exist_ok=True)
    OUT_DIR.mkdir(parents=True, exist_ok=True)

    try:
        video_assets = [m for m in manifest if m.get("category") == "video"]
        if not video_assets:
            video_assets = [m for m in manifest if str(m.get("path", "")).lower().endswith((".mp4", ".mov", ".webm", ".mkv", ".m4v"))]
        if not video_assets:
            raise RuntimeError("NO_VIDEO_ASSET: Caption Editor requires at least one attached video.")

        clips = spec.get("clips") or [
            {"assetIndex": i} for i in range(len(video_assets))
        ]
        write_progress(22, "PLANNING", f"Processing {len(clips)} clip(s) with FFmpeg...")

        processed_clips: List[Path] = []
        transitions: List[str] = []
        crop_mode_first = str((clips[0].get("cropMode") if clips else None) or "fit")
        for idx, clip in enumerate(clips):
            a_idx = int(clip.get("assetIndex") or 0)
            src_info = (
                manifest[a_idx]
                if 0 <= a_idx < len(manifest) and str(manifest[a_idx].get("category") or "") == "video"
                else (video_assets[a_idx] if 0 <= a_idx < len(video_assets) else video_assets[0])
            )
            src_path = Path(src_info["path"])
            probe = ffprobe_info(src_path)
            raw_dur = max(0.2, float(probe.get("durationSec") or 5.0))

            slip_s = float(clip.get("slipMs") or 0) / 1000.0
            base_start = max(0.0, float(clip.get("trimStartMs") or 0) / 1000.0)
            trim_end_ms = clip.get("trimEndMs")
            base_end = min(raw_dur, float(trim_end_ms) / 1000.0) if trim_end_ms else raw_dur
            clip_span = max(0.25, base_end - base_start)
            trim_start = max(0.0, min(raw_dur - 0.25, base_start + slip_s))
            trim_end = min(raw_dur, trim_start + clip_span)
            if trim_end <= trim_start + 0.15:
                trim_end = min(raw_dur, trim_start + 0.5)

            speed = max(0.25, min(4.0, float(clip.get("speed") or 1.0)))
            flip_h = bool(clip.get("flipH", False))
            clip_vol = float(clip.get("volumeDb") if clip.get("volumeDb") is not None else 0.0)
            color_filter = (
                clip.get("filter")
                if isinstance(clip.get("filter"), dict)
                else (spec.get("colorGrade") if isinstance(spec.get("colorGrade"), dict) else spec.get("globalFilter"))
            )

            vf: List[str] = []
            crop = clip.get("crop")
            crop_mode = str(clip.get("cropMode") or "fit").strip().lower()
            if isinstance(crop, dict) and float(crop.get("w") or 0) > 0.05 and float(crop.get("h") or 0) > 0.05:
                cw = min(1.0, float(crop["w"]))
                ch = min(1.0, float(crop["h"]))
                cx = max(0.0, min(1.0 - cw, float(crop.get("x") or 0.0)))
                cy = max(0.0, min(1.0 - ch, float(crop.get("y") or 0.0)))
                vf.append(f"crop=iw*{cw:.4f}:ih*{ch:.4f}:iw*{cx:.4f}:ih*{cy:.4f}")

            if crop_mode == "fill":
                vf.append(f"scale={width}:{height}:force_original_aspect_ratio=increase:flags=lanczos")
                if auto_reframe:
                    face_cx = detect_face_crop_center_x(src_path)
                    if face_cx is not None:
                        vf.append(f"crop={width}:{height}:max(0\\,min(iw-{width}\\,iw*{face_cx:.4f}-{width}/2)):(ih-{height})*0.24")
                    else:
                        vf.append(f"crop={width}:{height}:(iw-{width})/2:(ih-{height})*0.24")
                else:
                    vf.append(f"crop={width}:{height}")
            elif crop_mode == "focus" or auto_reframe:
                face_cx = detect_face_crop_center_x(src_path) if auto_reframe else None
                vf.append(f"scale={width}:{height}:force_original_aspect_ratio=increase:flags=lanczos")
                if face_cx is not None:
                    vf.append(f"crop={width}:{height}:max(0\\,min(iw-{width}\\,iw*{face_cx:.4f}-{width}/2)):(ih-{height})*0.24")
                else:
                    vf.append(f"crop={width}:{height}:(iw-{width})/2:(ih-{height})*0.28")
            else:
                vf.append(f"scale={width}:{height}:force_original_aspect_ratio=decrease:flags=lanczos")
                vf.append(f"pad={width}:{height}:(ow-iw)/2:(oh-ih)/2:color=#09090B")
            if flip_h:
                vf.append("hflip")
            if abs(speed - 1.0) >= 0.01:
                vf.append(f"setpts=PTS/{speed:.4f}")
            vf.extend(build_17_color_filters(color_filter, enhance_video))
            vf.append("fps=30")
            vf.append("format=yuv420p")

            out_clip = work_tmp / f"clip_{idx:02d}.mp4"
            cmd = [
                "ffmpeg", "-y",
                "-ss", f"{trim_start:.3f}",
                "-to", f"{trim_end:.3f}",
                "-i", str(src_path),
                "-vf", ",".join(vf),
                "-c:v", "libx264", "-preset", "veryfast", "-crf", "18",
            ]
            if probe.get("hasAudio"):
                af = []
                tc = atempo_chain(speed)
                if tc:
                    af.append(tc)
                if clip_vol <= -59.0:
                    af.append("volume=0")
                elif abs(clip_vol) > 0.2:
                    af.append(f"volume={clip_vol:.1f}dB")
                if af:
                    cmd.extend(["-af", ",".join(af)])
                cmd.extend(["-c:a", "aac", "-ar", "48000", "-ac", "2", "-b:a", "192k"])
            else:
                cmd.extend(["-f", "lavfi", "-i", "anullsrc=r=48000:cl=stereo", "-shortest", "-c:a", "aac", "-b:a", "192k"])
            cmd.append(str(out_clip))
            rc, _, err = run_cmd(cmd, timeout=900)
            if rc != 0 or not out_clip.exists():
                raise RuntimeError(f"FFmpeg clip {idx} failed: {err[-400:]}")

            if stabilize_video:
                write_progress(28, "PLANNING", "Stabilizing camera motion...")
                stab_clip = work_tmp / f"clip_{idx:02d}_stab.mp4"
                out_clip = stabilize_video_file(out_clip, stab_clip)

            processed_clips.append(out_clip)
            transitions.append(str(clip.get("transition") or "none"))

        merged_mp4 = work_tmp / "merged.mp4"
        if len(processed_clips) == 1:
            shutil.copyfile(processed_clips[0], merged_mp4)
        else:
            has_xfade = any(tr and tr != "none" for tr in transitions[:-1])
            xfade_ok = False
            if has_xfade:
                xfade_map = {
                    "dissolve": "fade",
                    "fadeToBlack": "fadeblack",
                    "fadeToWhite": "fadewhite",
                    "slide": "slideleft",
                    "push": "smoothleft",
                    "wipe": "wipeleft",
                    "zoomIn": "zoomin",
                    "whipPan": "slideleft",
                    "iris": "circleopen",
                    "diagonalWipe": "diagtl",
                    "clockWipe": "radial",
                }
                durs = [max(0.4, float(ffprobe_info(p).get("durationSec") or 1.0)) for p in processed_clips]
                inputs: List[str] = []
                for p in processed_clips:
                    inputs.extend(["-i", str(p)])
                fc_parts: List[str] = []
                cur_v, cur_a = "[0:v]", "[0:a]"
                offset = durs[0]
                for i in range(1, len(processed_clips)):
                    tr_raw = transitions[i - 1] if i - 1 < len(transitions) else "dissolve"
                    tr_name = xfade_map.get(tr_raw, "fade")
                    tdur = 0.0 if tr_raw == "none" else min(0.4, max(0.15, min(offset, durs[i]) * 0.35))
                    if tdur <= 0.05:
                        next_v, next_a = f"[xv{i}]", f"[xa{i}]"
                        fc_parts.append(f"{cur_v}[{i}:v]concat=n=2:v=1:a=0{next_v}")
                        fc_parts.append(f"{cur_a}[{i}:a]concat=n=2:v=0:a=1{next_a}")
                        offset += durs[i]
                    else:
                        tr_start = max(0.05, offset - tdur)
                        next_v, next_a = f"[xv{i}]", f"[xa{i}]"
                        fc_parts.append(f"{cur_v}[{i}:v]xfade=transition={tr_name}:duration={tdur:.3f}:offset={tr_start:.3f}{next_v}")
                        fc_parts.append(f"{cur_a}[{i}:a]acrossfade=d={tdur:.3f}{next_a}")
                        offset = tr_start + durs[i]
                    cur_v, cur_a = next_v, next_a
                rc_xf, _, _ = run_cmd(
                    [
                        "ffmpeg", "-y", *inputs,
                        "-filter_complex", ";".join(fc_parts),
                        "-map", cur_v, "-map", cur_a,
                        "-c:v", "libx264", "-preset", "veryfast", "-crf", "18",
                        "-c:a", "aac", "-ar", "48000", "-ac", "2",
                        str(merged_mp4),
                    ],
                    timeout=900,
                )
                xfade_ok = rc_xf == 0 and merged_mp4.exists() and merged_mp4.stat().st_size > 2048

            if not xfade_ok:
                list_txt = work_tmp / "concat.txt"
                list_txt.write_text("\n".join(f"file '{p.as_posix()}'" for p in processed_clips), encoding="utf-8")
                rc_c, _, err_c = run_cmd(
                    ["ffmpeg", "-y", "-f", "concat", "-safe", "0", "-i", str(list_txt), "-c:v", "libx264", "-preset", "veryfast", "-crf", "18", "-c:a", "aac", "-ar", "48000", "-ac", "2", str(merged_mp4)],
                    timeout=900,
                )
                if rc_c != 0 or not merged_mp4.exists():
                    raise RuntimeError(f"Clip merge failed: {err_c[-300:]}")

        silences_cut_applied = False
        if auto_cut_silences and shutil.which("auto-editor"):
            write_progress(32, "GENERATING_SCENES", "Auto-cutting dead-air silences (auto-editor)...")
            cut_mp4 = work_tmp / "autocut.mp4"
            pre_dur = float(ffprobe_info(merged_mp4).get("durationSec") or 0.0)
            rc_ae, _, _ = run_cmd(
                ["auto-editor", str(merged_mp4), "--margin", "0.10s", "--no-open", "-o", str(cut_mp4)],
                timeout=900,
            )
            if rc_ae == 0 and cut_mp4.exists() and cut_mp4.stat().st_size > 2048:
                post_dur = float(ffprobe_info(cut_mp4).get("durationSec") or 0.0)
                if post_dur + 0.15 < pre_dur:
                    silences_cut_applied = True
                merged_mp4 = cut_mp4

        if auto_cut_fillers:
            write_progress(34, "GENERATING_SCENES", "Removing filler words ('um/uh') & retakes...")
            pre_fill_wav = work_tmp / "pre_fill.wav"
            clean_and_master_audio(merged_mp4, pre_fill_wav, False, True, eq_preset, 0.0)
            fill_out = work_tmp / "autofill_cut.mp4"
            merged_mp4, fillers_cut = remove_fillers_and_retakes(
                merged_mp4, fill_out, pre_fill_wav, str(spec.get("language") or "")
            )
            if fillers_cut:
                silences_cut_applied = True

        write_progress(36, "GENERATING_SCENES", "Cleaning voice noise & mastering audio (-14 LUFS)...")
        voice_wav = work_tmp / "voice_master.wav"
        clean_and_master_audio(merged_mp4, voice_wav, clean_voice_noise, level_volume, eq_preset, master_vol_db)

        mixed_wav = work_tmp / "audio_final.wav"
        bgm_source: Optional[Path] = None
        if isinstance(bgm_asset_idx, int) and 0 <= bgm_asset_idx < len(manifest):
            bgm_source = Path(manifest[bgm_asset_idx]["path"])
        elif isinstance(spec.get("bgmStockPath"), str) and Path(spec["bgmStockPath"]).exists():
            bgm_source = Path(spec["bgmStockPath"])
        elif (ASSETS_DIR / "stock" / "music").exists():
            cands = list((ASSETS_DIR / "stock" / "music").glob("*"))
            if cands:
                bgm_source = cands[0]

        if bgm_source and bgm_source.exists():
            bgm_gain = max(-40.0, min(6.0, bgm_volume_db))
            if auto_duck:
                filter_c = (
                    f"[1:a]aloop=loop=-1:size=2e+09,aresample=48000,volume={bgm_gain:.1f}dB[bgm];"
                    "[bgm][0:a]sidechaincompress=threshold=0.02:ratio=6:attack=25:release=260[ducked];"
                    "[0:a][ducked]amix=inputs=2:duration=first:normalize=0,alimiter=limit=-1.2dB[aout]"
                )
            else:
                filter_c = (
                    f"[1:a]aloop=loop=-1:size=2e+09,aresample=48000,volume={bgm_gain:.1f}dB[bgm];"
                    "[0:a][bgm]amix=inputs=2:duration=first:normalize=0,alimiter=limit=-1.2dB[aout]"
                )
            rc_m, _, _ = run_cmd(
                ["ffmpeg", "-y", "-i", str(voice_wav), "-i", str(bgm_source), "-filter_complex", filter_c, "-map", "[aout]", "-ar", "48000", "-ac", "2", str(mixed_wav)],
                timeout=300,
            )
            if rc_m != 0 or not mixed_wav.exists():
                shutil.copyfile(voice_wav, mixed_wav)
        else:
            shutil.copyfile(voice_wav, mixed_wav)

        # Optional Sound Effects (SFX) placed at exact millisecond timestamps
        raw_sfx = [s for s in (spec.get("sfx") or []) if isinstance(s, dict) and s.get("localPath") and Path(str(s["localPath"])).exists()]
        if raw_sfx:
            sfx_inputs = ["-i", str(mixed_wav)]
            sfx_fc: List[str] = ["[0:a]anull[a0]"]
            mix_labels = ["[a0]"]
            for s_idx, s_item in enumerate(raw_sfx[:10], 1):
                sfx_inputs.extend(["-i", str(s_item["localPath"])])
                delay_ms = max(0, int(s_item.get("atMs") or 0))
                s_vol = max(-35.0, min(6.0, float(s_item.get("volumeDb") or -6.0)))
                lbl = f"[sx{s_idx}]"
                sfx_fc.append(f"[{s_idx}:a]aresample=48000,volume={s_vol:.1f}dB,adelay={delay_ms}|{delay_ms}{lbl}")
                mix_labels.append(lbl)
            sfx_fc.append(f"{''.join(mix_labels)}amix=inputs={len(mix_labels)}:duration=first:normalize=0,alimiter=limit=-1.2dB[afinal]")
            sfx_wav = work_tmp / "audio_with_sfx.wav"
            rc_s, _, _ = run_cmd(
                ["ffmpeg", "-y", *sfx_inputs, "-filter_complex", ";".join(sfx_fc), "-map", "[afinal]", "-ar", "48000", "-ac", "2", str(sfx_wav)],
                timeout=300,
            )
            if rc_s == 0 and sfx_wav.exists() and sfx_wav.stat().st_size > 1024:
                shutil.copyfile(sfx_wav, mixed_wav)

        # Optional audio-only extraction path
        if extract_format in {"mp3", "wav", "m4a"}:
            out_audio = OUT_DIR / f"extracted_audio.{extract_format}"
            if extract_format == "wav":
                shutil.copyfile(mixed_wav, out_audio)
            else:
                codec = "libmp3lame" if extract_format == "mp3" else "aac"
                run_cmd(["ffmpeg", "-y", "-i", str(mixed_wav), "-c:a", codec, "-b:a", "192k", str(out_audio)], timeout=180)

        # Remux clean video + mastered audio into public/caption_base.mp4
        base_mp4 = PUBLIC_DIR / "caption_base.mp4"
        rc_b, _, err_b = run_cmd(
            ["ffmpeg", "-y", "-i", str(merged_mp4), "-i", str(mixed_wav), "-map", "0:v:0", "-map", "1:a:0", "-c:v", "copy", "-c:a", "aac", "-ar", "48000", "-ac", "2", "-b:a", "192k", "-shortest", "-movflags", "+faststart", str(base_mp4)],
            timeout=600,
        )
        if rc_b != 0 or not base_mp4.exists():
            shutil.copyfile(merged_mp4, base_mp4)

        base_info = ffprobe_info(base_mp4)
        duration_ms = max(1000, int(round(float(base_info.get("durationSec") or 5.0) * 1000)))

        # Prepare captions: normalize ms -> seconds OR re-run faster-whisper when auto-cut silences shifted timeline!
        provided_segments = normalize_caption_segments(spec.get("captionSegments") or [])
        provided_words = normalize_caption_words(spec.get("captionWords") or [])
        secondary_segments = normalize_caption_segments(spec.get("secondaryCaptionSegments") or [])

        if auto_captions and (silences_cut_applied or (not provided_segments and not provided_words)):
            write_progress(40, "GENERATING_SCENES", "Generating word-synced captions (faster-whisper)...")
            cap_json = PROJECT_DIR / "captions.json"
            cap_lang = str(spec.get("language") or "").strip()
            w_cmd = ["/usr/local/bin/whisper-transcribe", "--audio", str(voice_wav), "--out", str(cap_json)]
            if cap_lang and cap_lang != "auto":
                w_cmd.extend(["--language", cap_lang])
            run_cmd(w_cmd, timeout=600)
            if cap_json.exists():
                w_data = json.loads(cap_json.read_text(encoding="utf-8"))
                provided_words = normalize_caption_words(w_data.get("words") or [])
                provided_segments = normalize_caption_segments(w_data.get("segments") or [])
                (OUT_DIR / "captions.json").write_text(cap_json.read_text(encoding="utf-8"), encoding="utf-8")

        # Write SRT/VTT/ASS subtitle bundle into OUT_DIR (using template font if no override set)
        tpl_id = str(spec.get("captionTemplateId") or "FOUNDER_PUNCH")
        font_family = str((spec.get("captionOverrides") or {}).get("fontFamily") or resolve_template_latin_font(tpl_id))
        if provided_segments:
            write_subtitle_files(provided_segments, font_family=font_family)
            if not (OUT_DIR / "captions.json").exists():
                (OUT_DIR / "captions.json").write_text(
                    json.dumps({"text": " ".join(str(s.get("text") or "") for s in provided_segments), "segments": provided_segments, "words": provided_words}, ensure_ascii=False),
                    encoding="utf-8",
                )

        # Copy overlay assets into public/overlays/ (with optional FFmpeg colorkey alpha WebM preprocessing)
        public_overlays: List[Dict[str, Any]] = []
        raw_overlays = spec.get("mediaOverlays") or []
        if raw_overlays:
            ov_pub = PUBLIC_DIR / "overlays"
            ov_pub.mkdir(parents=True, exist_ok=True)
            for idx, ov in enumerate(raw_overlays):
                a_idx = ov.get("assetIndex")
                src_p: Optional[Path] = None
                if isinstance(a_idx, int) and 0 <= a_idx < len(manifest):
                    src_p = Path(manifest[a_idx]["path"])
                if not src_p or not src_p.exists():
                    continue
                if bool(ov.get("chromaKey")):
                    ck_col = str(ov.get("chromaColor") or "#00FF00").replace("#", "0x")
                    if str(ov.get("kind") or "") == "image":
                        dest_name = f"ov_{idx}.png"
                        run_cmd(["ffmpeg", "-y", "-i", str(src_p), "-vf", f"colorkey={ck_col}:0.18:0.12,format=rgba", str(ov_pub / dest_name)], timeout=60)
                    else:
                        dest_name = f"ov_{idx}.webm"
                        run_cmd(["ffmpeg", "-y", "-i", str(src_p), "-vf", f"colorkey={ck_col}:0.18:0.12,format=yuva420p", "-c:v", "libvpx-vp9", "-auto-alt-ref", "0", str(ov_pub / dest_name)], timeout=300)
                else:
                    dest_name = f"ov_{idx}{src_p.suffix or '.mp4'}"
                    shutil.copyfile(src_p, ov_pub / dest_name)
                if (ov_pub / dest_name).exists():
                    public_overlays.append({**ov, "id": str(ov.get("id") or f"ov_{idx}"), "publicFile": f"overlays/{dest_name}"})

        remotion_props = {
            "baseVideoFile": "caption_base.mp4",
            "durationMs": duration_ms,
            "cropMode": crop_mode_first,
            "upscaleQuality": upscale_quality,
            "exportMode": export_mode,
            "captionTemplateId": tpl_id,
            "captionOverrides": spec.get("captionOverrides") or {},
            "words": provided_words,
            "segments": provided_segments,
            "secondarySegments": secondary_segments,
            "textOverlays": spec.get("textOverlays") or [],
            "mediaOverlays": public_overlays,
        }
        props_file = PROJECT_DIR / "caption_props.json"
        props_file.write_text(json.dumps(remotion_props, ensure_ascii=False), encoding="utf-8")

        write_progress(46, "RENDERING", "Rendering 52-Template Captions & Overlays...")
        raw_out = OUT_DIR / "final_raw.mp4"
        final_out = OUT_DIR / "final.mp4"
        rc_rem, _, err_rem = run_cmd(
            [
                "npx", "remotion", "render", "src/caption-editor-index.ts", "CaptionEditor", str(raw_out),
                "--codec=h264", "--pixel-format=yuv420p", "--gl=swiftshader", "--concurrency=1",
                f"--props={props_file}",
            ],
            cwd=PROJECT_DIR,
            timeout=1800,
        )
        if rc_rem != 0 or not raw_out.exists():
            raise RuntimeError(f"Remotion CaptionEditor render failed: {err_rem[-600:]}")

        run_cmd(["ffmpeg", "-y", "-i", str(raw_out), "-c", "copy", "-movflags", "+faststart", str(final_out)], timeout=300)
        if final_out.exists():
            raw_out.unlink(missing_ok=True)
        else:
            raw_out.replace(final_out)

        thumb_jpg = OUT_DIR / "thumb.jpg"
        run_cmd(["ffmpeg", "-y", "-ss", "00:00:01", "-i", str(final_out), "-frames:v", "1", "-q:v", "2", str(thumb_jpg)], timeout=60)
        _, p_out, _ = run_cmd(["ffprobe", "-v", "quiet", "-print_format", "json", "-show_format", "-show_streams", str(final_out)], timeout=30)
        if p_out:
            (OUT_DIR / "probe.json").write_text(p_out, encoding="utf-8")

        print(f"[caption-editor] Finished render cleanly -> {final_out}", flush=True)
    finally:
        shutil.rmtree(work_tmp, ignore_errors=True)


if __name__ == "__main__":
    main()

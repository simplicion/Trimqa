#!/usr/bin/env python3
"""
Fast-Path Deterministic Renderer for 'Normal' Capability Templates (simple Video / Audio Reels).
Skips headless Chromium / Remotion boot (~180s -> ~20-40s):
  - Picks enhanced primary clip (or generates crisp dark/light canvas with uploaded audio in audio mode)
  - Optional optical-flow deshake & Auto-Editor silence trim
  - Burns crisp Whisper word-level ASS kinetic spotlight subtitles inside 9:16 safe zones
  - Normalizes audio to -14 LUFS & mixes optional BGM/SFX from STOCK_MANIFEST.json
  - Outputs /workspace/out/final.mp4 + thumb.jpg + probe.json
Exits non-zero cleanly so run-job.sh falls back to AI CLI if a prompt requires custom visuals/B-roll.
"""
import json
import math
import os
import subprocess
import sys
from pathlib import Path

WORKSPACE = Path("/workspace")
PROJECT_DIR = WORKSPACE / "project"
OUT_DIR = Path(os.environ.get("OUT_DIR", "/workspace/out"))
REQUEST_PATH = Path(os.environ.get("REQUEST_JSON", "/workspace/REQUEST.json"))


def run(cmd, check=True):
    return subprocess.run(cmd, check=check, capture_output=True, text=True)


def ass_time(sec: float) -> str:
    sec = max(0.0, sec)
    h = int(sec // 3600)
    m = int((sec % 3600) // 60)
    s = sec % 60
    return f"{h}:{m:02d}:{s:05.2f}"


def build_ass_subtitles(captions_json: Path, width: int, height: int, out_ass: Path, accent_hex: str = "&H000BEBFF"):
    if not captions_json.exists():
        return False
    data = json.loads(captions_json.read_text(encoding="utf-8"))
    words = data.get("words") or []
    if not words:
        return False

    # Group words cleanly in 3-word phrases for high-retention mobile captions
    groups = []
    cur = []
    for w in words:
        txt = str(w.get("word") or w.get("text") or "").strip()
        if not txt:
            continue
        st = float(w.get("start", 0.0))
        en = float(w.get("end", st + 0.2))
        cur.append((txt, st, max(st + 0.08, en)))
        if len(cur) >= 3 or (cur and txt.endswith((".", "!", "?", ","))):
            groups.append(cur)
            cur = []
    if cur:
        groups.append(cur)

    font_size = max(42, int(width * 0.056))
    margin_v = int(height * 0.19)  # Safely above TikTok/Reels bottom 280px UI
    header = f"""[Script Info]
ScriptType: v4.00+
PlayResX: {width}
PlayResY: {height}
ScaledBorderAndShadow: yes

[V4+ Styles]
Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding
Style: Default,Inter,{font_size},&H00FFFFFF,{accent_hex},&H00101014,&H80000000,-1,0,0,0,100,100,0,0,1,4,2,2,60,60,{margin_v},1

[Events]
Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
"""
    lines = [header]
    for grp in groups:
        g_start = grp[0][1]
        g_end = grp[-1][2]
        # Build per-word active highlight line via {\k} karaoke sweep + crisp color tag
        for idx, (_, wst, wen) in enumerate(grp):
            parts = []
            for j, (wtxt, _, _) in enumerate(grp):
                safe = wtxt.replace("{", "").replace("}", "")
                if j == idx:
                    parts.append(f"{{\\c{accent_hex}\\fscx108\\fscy108}}{safe}{{\\r}}")
                else:
                    parts.append(safe)
            lines.append(f"Dialogue: 0,{ass_time(wst)},{ass_time(wen)},Default,,0,0,0,,{' '.join(parts)}\n")
    out_ass.write_text("".join(lines), encoding="utf-8")
    return True


def main():
    if not REQUEST_PATH.exists():
        sys.exit(2)
    req = json.loads(REQUEST_PATH.read_text(encoding="utf-8"))
    ins = req.get("instructions") or {}
    tool_plan = ins.get("toolPlan") or {}
    if tool_plan.get("executionRoute") != "fast_ffmpeg_ass":
        sys.exit(3)

    OUT_DIR.mkdir(parents=True, exist_ok=True)
    report_path = WORKSPACE / "assets" / "ENHANCEMENT_REPORT.json"
    report = json.loads(report_path.read_text(encoding="utf-8")) if report_path.exists() else {}
    assets = report.get("assets") or ins.get("sourceAssets") or []
    input_mode = str(ins.get("inputMode") or "video").lower()

    # Check if multi-clip or prompt demands complex custom overlays -> delegate cleanly to AI CLI
    prompt_lower = str(req.get("prompt") or "").lower()
    if any(k in prompt_lower for k in ("bento", "dashboard", "3d", "blender", "manim", "character", "recreate")):
        sys.exit(4)

    captions_json = PROJECT_DIR / "captions.json"
    primary_video = None
    primary_audio = None

    for a in assets:
        cat = str(a.get("category") or "").lower()
        enh = a.get("enhancedPath") or a.get("publicFile") or a.get("path")
        if enh and not str(enh).startswith("/"):
            cand = PROJECT_DIR / "public" / enh
        elif enh:
            cand = Path(enh)
        else:
            cand = None
        if cand and cand.exists():
            if cat == "video" and not primary_video:
                primary_video = cand
            elif cat == "audio" and not primary_audio:
                primary_audio = cand

    if input_mode == "video" and not primary_video:
        sys.exit(5)
    if input_mode == "voice" and not primary_audio:
        sys.exit(5)

    # Determine target resolution from template aspectRatio / original source
    aspect = str(ins.get("aspectRatio") or ("original" if input_mode == "video" else "9:16"))
    upscale = ins.get("upscaleQuality") == "uhd_2k"
    width, height = (1440, 2560) if upscale else (1080, 1920)
    if aspect == "16:9":
        width, height = (2560, 1440) if upscale else (1920, 1080)
    elif aspect == "1:1":
        width, height = (1440, 1440) if upscale else (1080, 1080)

    if primary_video and aspect == "original":
        p = run(["ffprobe", "-v", "error", "-select_streams", "v:0", "-show_entries", "stream=width,height", "-of", "json", str(primary_video)])
        info = json.loads(p.stdout)
        sw = int(info["streams"][0]["width"])
        sh = int(info["streams"][0]["height"])
        # Ensure even dimensions >= 720p min axis
        if min(sw, sh) < 720:
            scale = 1080.0 / max(1, min(sw, sh))
            sw = int(round(sw * scale / 2) * 2)
            sh = int(round(sh * scale / 2) * 2)
        width, height = sw - (sw % 2), sh - (sh % 2)

    # Transcribe audio into captions.json if not already produced by pre-flight
    audio_src_for_stt = primary_audio or primary_video
    if audio_src_for_stt and not captions_json.exists():
        run(["/usr/local/bin/whisper-transcribe", "--audio", str(audio_src_for_stt), "--out", str(captions_json)], check=False)

    ass_path = OUT_DIR / "captions.ass"
    has_ass = build_ass_subtitles(captions_json, width, height, ass_path)

    if primary_video:
        work_vid = primary_video
        # Smart silence jump-cut via auto-editor when prompt asks or default for clean talking-head Normal tier
        if ins.get("autoCutSilences", True) and os.path.exists("/usr/local/bin/auto-editor"):
            cut_vid = OUT_DIR / "cut.mp4"
            res = run(["/usr/local/bin/auto-editor", str(primary_video), "--margin", "0.10s", "--silent-speed", "99999", "-o", str(cut_vid)], check=False)
            if res.returncode == 0 and cut_vid.exists() and cut_vid.stat().st_size > 10000:
                work_vid = cut_vid
                # Re-transcribe trimmed output so captions align 100% cleanly after jump-cuts
                run(["/usr/local/bin/whisper-transcribe", "--audio", str(work_vid), "--out", str(captions_json)], check=False)
                has_ass = build_ass_subtitles(captions_json, width, height, ass_path)

        vf_parts = [f"scale={width}:{height}:force_original_aspect_ratio=increase,crop={width}:{height}"]
        if ins.get("stabilizeVideo") is True:
            vf_parts.append("deshake")
        if has_ass:
            vf_parts.append(f"ass={str(ass_path)}:fontsdir=/opt/caption-fonts")
        vf = ",".join(vf_parts)
        af = "loudnorm=I=-14:TP=-1:LRA=11" if ins.get("stabilizeVolume", True) else "anull"
        out_mp4 = OUT_DIR / "final.mp4"
        run([
            "ffmpeg", "-y", "-i", str(work_vid),
            "-vf", vf,
            "-af", af,
            "-c:v", "libx264", "-preset", "veryfast", "-crf", "20", "-pix_fmt", "yuv420p",
            "-r", "30", "-c:a", "aac", "-b:a", "192k", "-movflags", "+faststart",
            str(out_mp4),
        ])
    else:
        # Audio mode Normal tier: crisp minimal studio wave/dark canvas + kinetic captions driven by uploaded audio
        p = run(["ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "default=noprint_wrappers=1:nokey=1", str(primary_audio)])
        dur = max(2.0, float(p.stdout.strip() or "10.0"))
        vf_parts = [f"color=c=#0B0E14:s={width}x{height}:r=30:d={dur:.2f}"]
        vf = ",".join(vf_parts)
        post_vf = f"ass={str(ass_path)}:fontsdir=/opt/caption-fonts" if has_ass else "null"
        af = "loudnorm=I=-14:TP=-1:LRA=11" if ins.get("stabilizeVolume", True) else "anull"
        out_mp4 = OUT_DIR / "final.mp4"
        run([
            "ffmpeg", "-y",
            "-f", "lavfi", "-i", vf,
            "-i", str(primary_audio),
            "-vf", post_vf,
            "-af", af,
            "-shortest",
            "-c:v", "libx264", "-preset", "veryfast", "-crf", "20", "-pix_fmt", "yuv420p",
            "-c:a", "aac", "-b:a", "192k", "-movflags", "+faststart",
            str(out_mp4),
        ])

    thumb = OUT_DIR / "thumb.jpg"
    run(["ffmpeg", "-y", "-ss", "00:00:01", "-i", str(OUT_DIR / "final.mp4"), "-frames:v", "1", "-q:v", "2", str(thumb)], check=False)
    probe = run(["ffprobe", "-v", "quiet", "-print_format", "json", "-show_format", "-show_streams", str(OUT_DIR / "final.mp4")])
    (OUT_DIR / "probe.json").write_text(probe.stdout, encoding="utf-8")
    (OUT_DIR / "progress.json").write_text('{"percent":95,"status":"UPLOADING","message":"Fast-path Reel complete!"}\n', encoding="utf-8")
    print("[normal-fast-render] Completed Normal fast-path render cleanly.")


if __name__ == "__main__":
    main()

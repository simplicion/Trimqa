#!/usr/bin/env python3
"""
Fast-Path Deterministic Renderer for 'Normal' Capability Templates across Video, Audio, and Script modes.
Skips headless Chromium / Remotion boot (~180s -> ~15-40s):
  - Handles multi-clip video concatenation, image Ken Burns slides, and pre-flight Script vo.wav narration
  - Optional optical-flow deshake & Auto-Editor silence trim
  - Optional HyperFrames vector SVG callout card PNG overlays driven by director_plan.json beats
  - Burns Whisper word-level ASS spotlight subtitles inside mobile safe zones
  - Mixes STOCK_MANIFEST.json ducked BGM (-22dB) + SFX pops & normalizes to -14 LUFS
  - Outputs /workspace/out/final.mp4 + thumb.jpg + probe.json + TEMPLATE_MEMORY.md
Exits non-zero cleanly so run-job.sh falls back to AI CLI if a prompt requires custom Remotion/3D.
"""
import json
import os
import re
import subprocess
import sys
from pathlib import Path

WORKSPACE = Path(os.environ.get("TRIMQA_WORKSPACE", "/workspace"))
PROJECT_DIR = WORKSPACE / "project"
OUT_DIR = Path(os.environ.get("OUT_DIR", str(WORKSPACE / "out")))
REQUEST_PATH = Path(os.environ.get("REQUEST_JSON", str(WORKSPACE / "REQUEST.json")))
DIRECTOR_PLAN_PATH = WORKSPACE / "director_plan.json"
CAPTION_FONTS_DIR = os.environ.get("CAPTION_FONTS_DIR", "/opt/caption-fonts")
WHISPER_BIN = os.environ.get("WHISPER_BIN", "/usr/local/bin/whisper-transcribe")
AUTO_EDITOR_BIN = os.environ.get("AUTO_EDITOR_BIN", "/usr/local/bin/auto-editor")
HYPERFRAME_BIN = os.environ.get("HYPERFRAME_BIN", "/usr/local/bin/hyperframe-render")


def run(cmd, check=True):
    return subprocess.run(cmd, check=check, capture_output=True, text=True)


def ass_time(sec: float) -> str:
    total_cs = max(0, int(round(max(0.0, sec) * 100)))
    h = total_cs // 360000
    rem = total_cs % 360000
    m = rem // 6000
    rem = rem % 6000
    s = rem // 100
    cs = rem % 100
    return f"{h}:{m:02d}:{s:02d}.{cs:02d}"


def media_duration(media_path: Path | None, fallback: float = 8.0) -> float:
    if not media_path or not media_path.exists():
        return fallback
    p = run(
        ["ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "default=noprint_wrappers=1:nokey=1", str(media_path)],
        check=False,
    )
    try:
        val = float((p.stdout or "").strip())
        return max(1.0, val) if val > 0 else fallback
    except Exception:
        return fallback


def resolve_dimensions(aspect: str, upscale: bool, first_media: Path | None) -> tuple[int, int]:
    ratios = {
        "9:16": (1440, 2560) if upscale else (1080, 1920),
        "16:9": (2560, 1440) if upscale else (1920, 1080),
        "1:1": (1440, 1440) if upscale else (1080, 1080),
        "4:3": (1920, 1440) if upscale else (1440, 1080),
        "3:4": (1440, 1920) if upscale else (1080, 1440),
        "4:5": (1440, 1800) if upscale else (1080, 1350),
    }
    if aspect in ratios:
        return ratios[aspect]
    if first_media and aspect == "original":
        p = run(
            [
                "ffprobe",
                "-v",
                "error",
                "-select_streams",
                "v:0",
                "-show_entries",
                "stream=width,height:stream_tags=rotate:stream_side_data=rotation",
                "-of",
                "json",
                str(first_media),
            ],
            check=False,
        )
        try:
            info = json.loads(p.stdout or "{}")
            st = (info.get("streams") or [{}])[0]
            sw = int(st["width"])
            sh = int(st["height"])
            rot_raw = (st.get("tags") or {}).get("rotate")
            if rot_raw is None:
                for sd in st.get("side_data_list") or []:
                    if "rotation" in sd:
                        rot_raw = sd.get("rotation")
                        break
            try:
                rot = abs(int(round(float(rot_raw)))) % 360 if rot_raw is not None else 0
            except Exception:
                rot = 0
            if rot in (90, 270):
                sw, sh = sh, sw
            target_short = 1440.0 if upscale else 1080.0
            if min(sw, sh) < target_short:
                scale = target_short / max(1, min(sw, sh))
                sw = int(round(sw * scale / 2) * 2)
                sh = int(round(sh * scale / 2) * 2)
            return max(2, sw - (sw % 2)), max(2, sh - (sh % 2))
        except Exception:
            pass
    return ratios["9:16"]


def has_audio_stream(media_path: Path) -> bool:
    res = run(["ffprobe", "-v", "error", "-select_streams", "a:0", "-show_entries", "stream=codec_type", "-of", "default=noprint_wrappers=1:nokey=1", str(media_path)], check=False)
    return bool((res.stdout or "").strip())


def build_ass_subtitles(captions_json: Path, width: int, height: int, out_ass: Path, accent_hex: str = "&H000BEBFF") -> bool:
    if not captions_json.exists():
        return False
    data = json.loads(captions_json.read_text(encoding="utf-8"))
    words = data.get("words") or []
    if not words:
        return False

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
    margin_v = int(height * 0.19)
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
        for idx, (_, wst, wen) in enumerate(grp):
            parts = []
            for j, (wtxt, _, _) in enumerate(grp):
                safe = wtxt.replace("\\", "").replace("{", "").replace("}", "").replace("\r", " ").replace("\n", " ").strip()
                if j == idx:
                    parts.append(f"{{\\c{accent_hex}\\fscx108\\fscy108}}{safe}{{\\r}}")
                else:
                    parts.append(safe)
            lines.append(f"Dialogue: 0,{ass_time(wst)},{ass_time(wen)},Default,,0,0,0,,{' '.join(parts)}\n")
    out_ass.write_text("".join(lines), encoding="utf-8")
    return True


def concat_video_clips(clips: list[Path], width: int, height: int, out_path: Path) -> Path:
    if len(clips) == 1:
        return clips[0]
    norm_paths = []
    for idx, clip in enumerate(clips):
        norm_p = OUT_DIR / f"_norm_clip_{idx}.mp4"
        cmd = [
            "ffmpeg", "-y", "-i", str(clip),
        ]
        if not has_audio_stream(clip):
            cmd += ["-f", "lavfi", "-i", "anullsrc=channel_layout=stereo:sample_rate=44100", "-shortest"]
        cmd += [
            "-vf", f"scale={width}:{height}:force_original_aspect_ratio=increase,crop={width}:{height},fps=30,format=yuv420p",
            "-c:v", "libx264", "-preset", "veryfast", "-crf", "21",
            "-c:a", "aac", "-ar", "44100", "-ac", "2", "-b:a", "160k",
            str(norm_p),
        ]
        run(cmd)
        norm_paths.append(norm_p)

    concat_list = OUT_DIR / "_concat.txt"
    concat_list.write_text("".join(f"file '{p.as_posix()}'\n" for p in norm_paths), encoding="utf-8")
    run(["ffmpeg", "-y", "-f", "concat", "-safe", "0", "-i", str(concat_list), "-c", "copy", str(out_path)])
    return out_path


def maybe_generate_hyperframe_card(director_plan: dict, prompt: str, width: int, height: int) -> tuple[Path, float, float] | None:
    tools = set(director_plan.get("toolsAllowedForThisJob") or [])
    if "hyperframes" not in tools:
        return None
    if not (os.path.exists(HYPERFRAME_BIN) or os.environ.get("HYPERFRAME_NODE_SCRIPT")):
        return None
    beats = director_plan.get("beatSheet") or []
    target_beat = next((b for b in beats if b.get("toolHint") == "hyperframes"), beats[0] if beats else None)
    title = (target_beat.get("headline") if isinstance(target_beat, dict) else None) or prompt[:44] or "Key Insight"
    start_s = float(target_beat.get("startSec", 0.5)) if isinstance(target_beat, dict) else 0.5
    dur_s = max(1.5, min(4.0, float(target_beat.get("endSec", start_s + 2.8)) - start_s)) if isinstance(target_beat, dict) else 2.8
    cards_dir = PROJECT_DIR / "public" / "cards"
    cards_dir.mkdir(parents=True, exist_ok=True)
    cmd = (
        ["node", os.environ["HYPERFRAME_NODE_SCRIPT"]]
        if os.environ.get("HYPERFRAME_NODE_SCRIPT")
        else [HYPERFRAME_BIN]
    ) + [
        "--template", "explainer-card",
        "--title", str(title)[:48],
        "--out-dir", str(cards_dir),
        "--canvas-width", str(width),
        "--canvas-height", str(height),
        "--start", str(start_s),
        "--duration", str(dur_s),
    ]
    res = run(cmd, check=False)
    if res.returncode != 0:
        return None
    try:
        meta = json.loads(res.stdout or "{}")
        raw_png = meta.get("pngPath")
        if not isinstance(raw_png, str) or not raw_png.strip():
            return None
        png_p = Path(raw_png.strip())
        if png_p.is_file() and png_p.stat().st_size > 0:
            return png_p, start_s, start_s + dur_s
    except Exception:
        pass
    return None


def main():
    if not REQUEST_PATH.exists():
        sys.exit(2)
    req = json.loads(REQUEST_PATH.read_text(encoding="utf-8"))
    ins = req.get("instructions") or {}
    director_plan = json.loads(DIRECTOR_PLAN_PATH.read_text(encoding="utf-8")) if DIRECTOR_PLAN_PATH.exists() else {}
    route = director_plan.get("executionRoute") or (ins.get("toolPlan") or {}).get("executionRoute")
    if route != "fast_ffmpeg_ass":
        sys.exit(3)

    OUT_DIR.mkdir(parents=True, exist_ok=True)
    report_path = WORKSPACE / "assets" / "ENHANCEMENT_REPORT.json"
    report = json.loads(report_path.read_text(encoding="utf-8")) if report_path.exists() else {}
    assets = report.get("assets") or ins.get("sourceAssets") or []
    raw_mode = str(ins.get("inputMode") or "video").lower().strip()
    input_mode = "voice" if raw_mode == "audio" else raw_mode

    prompt_lower = str(req.get("prompt") or "").lower()
    positive_3d = bool(re.search(r"\b3d\b", prompt_lower) and not re.search(r"\b(?:no|without|avoid|skip|not)\s+3d\b", prompt_lower))
    if positive_3d or re.search(r"\b(bento|dashboard|blender|manim|recreate)\b", prompt_lower):
        sys.exit(4)

    captions_json = PROJECT_DIR / "captions.json"
    video_clips: list[Path] = []
    image_files: list[Path] = []
    primary_audio: Path | None = None

    merged_cand = PROJECT_DIR / "public" / "merged_clips.mp4"
    if merged_cand.exists():
        video_clips.append(merged_cand)

    for a in assets:
        cat = str(a.get("category") or "").lower()
        enh = a.get("enhancedPath") or a.get("publicFile") or a.get("path")
        cand = (PROJECT_DIR / "public" / enh) if (enh and not str(enh).startswith("/")) else (Path(enh) if enh else None)
        if cand and cand.exists():
            if cat == "video" and not merged_cand.exists():
                video_clips.append(cand)
            elif cat == "audio" and not primary_audio:
                primary_audio = cand
            elif cat == "image":
                image_files.append(cand)

    if not primary_audio and (PROJECT_DIR / "vo.wav").exists():
        primary_audio = PROJECT_DIR / "vo.wav"

    stock_manifest_path = WORKSPACE / "assets" / "stock" / "STOCK_MANIFEST.json"
    stock_manifest = json.loads(stock_manifest_path.read_text(encoding="utf-8")) if stock_manifest_path.exists() else {}
    if not image_files and ins.get("useStockImages") is True:
        for img_entry in stock_manifest.get("images") or []:
            lp = img_entry.get("localPath")
            if lp and Path(lp).exists():
                image_files.append(Path(lp))

    bgm_file: Path | None = None
    if ins.get("useBackgroundMusic") is True:
        for m in stock_manifest.get("music") or []:
            lp = m.get("localPath")
            if lp and Path(lp).exists():
                bgm_file = Path(lp)
                break

    sfx_file: Path | None = None
    if ins.get("useSoundEffects") is True:
        for s in stock_manifest.get("sfx") or []:
            lp = s.get("localPath")
            if lp and Path(lp).exists():
                sfx_file = Path(lp)
                break

    voice_mode = str(ins.get("voiceMode") or "ai_voice").lower().strip()
    if input_mode == "video" and not video_clips:
        sys.exit(5)
    if input_mode == "voice" and not primary_audio:
        sys.exit(5)
    if input_mode == "script" and not primary_audio and not (voice_mode == "silent" and image_files):
        sys.exit(5)

    aspect = str(ins.get("aspectRatio") or ("original" if input_mode == "video" else "9:16"))
    upscale = ins.get("upscaleQuality") == "uhd_2k"
    first_media = video_clips[0] if video_clips else (image_files[0] if image_files else None)
    width, height = resolve_dimensions(aspect, upscale, first_media)

    audio_src_for_stt = primary_audio or (video_clips[0] if video_clips else None)
    if audio_src_for_stt and not captions_json.exists() and os.path.exists(WHISPER_BIN):
        run([WHISPER_BIN, "--audio", str(audio_src_for_stt), "--out", str(captions_json)], check=False)

    ass_path = OUT_DIR / "captions.ass"
    has_ass = build_ass_subtitles(captions_json, width, height, ass_path)
    hf_card = maybe_generate_hyperframe_card(director_plan, str(req.get("prompt") or ""), width, height)

    # Assemble base visual track
    base_video: Path
    has_main_audio = False
    raw_tools = director_plan.get("toolsAllowedForThisJob")
    tool_overrides = ins.get("toolOverrides") or (ins.get("editingStyle") or {}).get("toolOverridesJson") or {}
    allow_auto_editor = (
        ins.get("autoCutSilences", True)
        and tool_overrides.get("auto_editor") is not False
        and (raw_tools is None or "auto_editor" in raw_tools or tool_overrides.get("auto_editor") is True)
    )

    if video_clips:
        joined = concat_video_clips(video_clips, width, height, OUT_DIR / "_concat.mp4")
        work_vid = joined
        if allow_auto_editor and os.path.exists(AUTO_EDITOR_BIN):
            cut_vid = OUT_DIR / "cut.mp4"
            res = run([AUTO_EDITOR_BIN, str(joined), "--margin", "0.10s", "--silent-speed", "99999", "-o", str(cut_vid)], check=False)
            if res.returncode == 0 and cut_vid.exists() and cut_vid.stat().st_size > 10000:
                work_vid = cut_vid
                if os.path.exists(WHISPER_BIN):
                    run([WHISPER_BIN, "--audio", str(work_vid), "--out", str(captions_json)], check=False)
                    has_ass = build_ass_subtitles(captions_json, width, height, ass_path)
        base_video = work_vid
        has_main_audio = has_audio_stream(base_video)
    else:
        dur = media_duration(primary_audio, float(ins.get("durationSec") or 8.0))
        canvas_mp4 = OUT_DIR / "_canvas.mp4"
        if image_files:
            slide_clips: list[Path] = []
            per_slide_dur = max(1.0, dur / len(image_files))
            for idx, img in enumerate(image_files):
                frames = max(30, int(round(per_slide_dur * 30)))
                slide_p = OUT_DIR / f"_slide_{idx}.mp4"
                # Feed single image frame into zoompan (no -loop 1 multiplier!) for exact duration
                run([
                    "ffmpeg", "-y", "-i", str(img),
                    "-vf", f"scale={width}:{height}:force_original_aspect_ratio=increase,crop={width}:{height},zoompan=z='min(zoom+0.0008,1.08)':d={frames}:s={width}x{height}:fps=30,eq=brightness=-0.06:contrast=1.05,format=yuv420p",
                    "-t", f"{per_slide_dur:.2f}",
                    "-c:v", "libx264", "-preset", "veryfast", "-crf", "20", str(slide_p),
                ])
                slide_clips.append(slide_p)
            if len(slide_clips) == 1:
                slide_clips[0].replace(canvas_mp4)
            else:
                slide_list = OUT_DIR / "_slides.txt"
                slide_list.write_text("".join(f"file '{p.as_posix()}'\n" for p in slide_clips), encoding="utf-8")
                run(["ffmpeg", "-y", "-f", "concat", "-safe", "0", "-i", str(slide_list), "-c", "copy", str(canvas_mp4)])
        else:
            run([
                "ffmpeg", "-y", "-f", "lavfi", "-i", f"color=c=#0B0E14:s={width}x{height}:r=30:d={dur:.2f}",
                "-vf", "format=yuv420p", "-c:v", "libx264", "-preset", "veryfast", "-crf", "20", str(canvas_mp4),
            ])
        base_video = canvas_mp4

    target_dur = media_duration(primary_audio if (primary_audio and not video_clips) else base_video, 8.0)

    # Compose final FFmpeg graph: Visual + Optional HyperFrame Overlay + Captions + Audio + Ducked BGM/SFX
    cmd = ["ffmpeg", "-y", "-i", str(base_video)]
    extra_inputs = 1
    speech_idx = 0
    if primary_audio and not video_clips:
        cmd += ["-i", str(primary_audio)]
        speech_idx = extra_inputs
        extra_inputs += 1
        has_main_audio = True
    elif not has_main_audio:
        cmd += ["-f", "lavfi", "-i", f"anullsrc=channel_layout=stereo:sample_rate=44100:d={target_dur:.2f}"]
        speech_idx = extra_inputs
        extra_inputs += 1

    hf_idx = None
    if hf_card:
        cmd += ["-i", str(hf_card[0])]
        hf_idx = extra_inputs
        extra_inputs += 1

    bgm_idx = None
    if bgm_file:
        cmd += ["-stream_loop", "-1", "-i", str(bgm_file)]
        bgm_idx = extra_inputs
        extra_inputs += 1

    sfx_idx = None
    if sfx_file:
        cmd += ["-i", str(sfx_file)]
        sfx_idx = extra_inputs
        extra_inputs += 1

    v_filters = [f"[0:v]scale={width}:{height}:force_original_aspect_ratio=increase,crop={width}:{height}"]
    if video_clips and ins.get("stabilizeVideo") is True:
        v_filters.append("deshake")
    v_chain = ",".join(v_filters)
    if hf_idx is not None:
        _, s_t, e_t = hf_card  # type: ignore[misc]
        y_top = 170
        v_chain += f"[vbase];[{hf_idx}:v]format=rgba[card];[vbase][card]overlay=(W-w)/2:{y_top}:enable='between(t,{s_t:.2f},{e_t:.2f})'"
    if has_ass:
        escaped_ass = str(ass_path).replace("\\", "/").replace(":", "\\:")
        escaped_fonts = CAPTION_FONTS_DIR.replace("\\", "/").replace(":", "\\:")
        v_chain += f",ass='{escaped_ass}':fontsdir='{escaped_fonts}'"
    v_chain += "[vout]"

    norm_cmd = "loudnorm=I=-14:TP=-1:LRA=11" if (ins.get("stabilizeVolume", True) and has_main_audio) else "anull"
    a_chains = [f"[{speech_idx}:a]aformat=sample_fmts=fltp:sample_rates=44100:channel_layouts=stereo,{norm_cmd}[speech]"]
    mix_labels = ["[speech]"]
    if bgm_idx is not None:
        a_chains.append(f"[{bgm_idx}:a]aformat=sample_fmts=fltp:sample_rates=44100:channel_layouts=stereo,volume=0.09[bgm]")
        mix_labels.append("[bgm]")
    if sfx_idx is not None:
        a_chains.append(f"[{sfx_idx}:a]aformat=sample_fmts=fltp:sample_rates=44100:channel_layouts=stereo,adelay=500|500,volume=0.35[sfx]")
        mix_labels.append("[sfx]")

    if len(mix_labels) > 1:
        a_chains.append(f"{''.join(mix_labels)}amix=inputs={len(mix_labels)}:duration=first:dropout_transition=2[aout]")
    else:
        a_chains = [a_chains[0].replace("[speech]", "[aout]")]

    filter_complex = ";".join([v_chain, *a_chains])
    out_mp4 = OUT_DIR / "final.mp4"
    cmd += [
        "-filter_complex", filter_complex,
        "-map", "[vout]", "-map", "[aout]",
        "-c:v", "libx264", "-preset", "veryfast", "-crf", "20", "-pix_fmt", "yuv420p",
        "-r", "30", "-c:a", "aac", "-b:a", "192k", "-shortest", "-movflags", "+faststart",
        str(out_mp4),
    ]
    run(cmd)

    thumb = OUT_DIR / "thumb.jpg"
    run(["ffmpeg", "-y", "-ss", "00:00:01", "-i", str(out_mp4), "-frames:v", "1", "-q:v", "2", str(thumb)], check=False)
    if not thumb.exists():
        run(["ffmpeg", "-y", "-ss", "00:00:00", "-i", str(out_mp4), "-frames:v", "1", "-q:v", "2", str(thumb)], check=False)
    probe = run(["ffprobe", "-v", "quiet", "-print_format", "json", "-show_format", "-show_streams", str(out_mp4)])
    (OUT_DIR / "probe.json").write_text(probe.stdout, encoding="utf-8")

    # Record & update capsule memory cleanly across Run #1 and Run #2+ for fast-path Normal Reels
    mem_path = PROJECT_DIR / "TEMPLATE_MEMORY.md"
    prior_notes = ""
    if mem_path.exists():
        raw_mem = mem_path.read_text(encoding="utf-8")
        kept = [line for line in raw_mem.splitlines() if not line.startswith(("- Aspect Ratio:", "- Mode:", "- Last Render:", "# Normal Fast-Path Template Memory"))]
        prior_notes = "\n".join(kept).strip()
    updated_mem = (
        f"# Normal Fast-Path Template Memory\n"
        f"- Aspect Ratio: {aspect}\n"
        f"- Mode: {input_mode}\n"
        f"- Last Render: Fast FFmpeg + ASS Spotlight Captions (bgm={bool(bgm_file)}, sfx={bool(sfx_file)}, hf={bool(hf_card)})\n"
    )
    if prior_notes:
        updated_mem += f"{prior_notes}\n"
    mem_path.write_text(updated_mem, encoding="utf-8")
    (OUT_DIR / "progress.json").write_text('{"percent":95,"status":"UPLOADING","message":"Fast-path Reel complete!"}\n', encoding="utf-8")
    print("[normal-fast-render] Completed Normal fast-path render cleanly.")


if __name__ == "__main__":
    main()

#!/usr/bin/env python3
"""Studio-grade media inspection, DeepFilterNet3 precision voice denoise,
adaptive video beauty grading, and Lanczos+CAS upscaling for Trimqa sandboxes.

Modes:
  --pre   Inspects and enhances user-attached assets in --assets-dir into --public-dir
          and enriches MANIFEST.json + ENHANCEMENT_REPORT.json BEFORE AI agent runs.
  --post  Polishes/upscales final_raw.mp4 -> final.mp4 + loudnorm after Remotion renders.
"""
import argparse
import json
import os
import re
import shutil
import subprocess
import tempfile
from pathlib import Path
from typing import Any, Dict, List, Optional, Tuple


VIDEO_EXTS = {".mp4", ".mov", ".webm", ".mkv", ".m4v"}
AUDIO_EXTS = {".mp3", ".wav", ".m4a", ".aac", ".ogg", ".flac", ".opus"}
IMAGE_EXTS = {".png", ".jpg", ".jpeg", ".webp"}


def run_cmd(cmd: List[str], timeout: int = 1800) -> Tuple[int, str, str]:
    proc = subprocess.run(
        cmd,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
        timeout=timeout,
    )
    return proc.returncode, proc.stdout, proc.stderr


def load_request_flags(request_path: Optional[str]) -> Dict[str, Any]:
    defaults = {
        "enhanceMedia": True,
        "denoiseVoice": True,
        "enhanceBeauty": True,
        "stabilizeVolume": True,
        "upscaleQuality": "hd_1080",
        "aspectRatio": "9:16",
        "reuseCachedMedia": False,
    }
    if not request_path or not Path(request_path).exists():
        return defaults
    try:
        req = json.loads(Path(request_path).read_text(encoding="utf-8"))
        ins = req.get("instructions") if isinstance(req.get("instructions"), dict) else {}
        enhance = ins.get("enhanceMedia", True) is not False
        denoise = enhance and (ins.get("denoiseVoice", True) is not False)
        beauty = enhance and (ins.get("enhanceBeauty", True) is not False)
        stabilize_volume = ins.get("stabilizeVolume", True) is not False
        upscale_raw = str(ins.get("upscaleQuality") or "hd_1080").lower().strip()
        upscale_quality = "uhd_2k" if upscale_raw in {"uhd_2k", "2k", "1440p", "4k"} else "hd_1080"
        aspect = str(ins.get("aspectRatio") or "9:16").strip()
        return {
            "enhanceMedia": enhance,
            "denoiseVoice": denoise,
            "enhanceBeauty": beauty,
            "stabilizeVolume": stabilize_volume,
            "upscaleQuality": upscale_quality,
            "aspectRatio": aspect,
            "reuseCachedMedia": bool(req.get("reuseCachedMedia")),
        }
    except Exception:
        return defaults


def ffprobe_media(path: Path) -> Dict[str, Any]:
    rc, out, _ = run_cmd(
        [
            "ffprobe",
            "-v",
            "quiet",
            "-print_format",
            "json",
            "-show_format",
            "-show_streams",
            str(path),
        ],
        timeout=60,
    )
    if rc != 0 or not out.strip():
        return {}
    try:
        data = json.loads(out)
    except Exception:
        return {}

    streams = data.get("streams") or []
    fmt = data.get("format") or {}
    v_stream = next((s for s in streams if s.get("codec_type") == "video"), None)
    a_stream = next((s for s in streams if s.get("codec_type") == "audio"), None)
    width = int(v_stream.get("width") or 0) if v_stream else 0
    height = int(v_stream.get("height") or 0) if v_stream else 0
    duration = float(fmt.get("duration") or (v_stream or a_stream or {}).get("duration") or 0.0)
    bitrate = int(fmt.get("bit_rate") or (v_stream or {}).get("bit_rate") or 0)
    return {
        "width": width,
        "height": height,
        "durationSec": round(duration, 2),
        "bitrate": bitrate,
        "hasVideo": v_stream is not None and width > 0 and height > 0,
        "hasAudio": a_stream is not None,
    }


def analyze_video_signal(path: Path) -> Dict[str, float]:
    """Samples luminance statistics across early frames to calibrate beauty exposure."""
    rc, _, err = run_cmd(
        [
            "ffmpeg",
            "-hide_banner",
            "-t",
            "6",
            "-i",
            str(path),
            "-vf",
            "fps=1,signalstats,metadata=mode=print:file=-",
            "-f",
            "null",
            "-",
        ],
        timeout=60,
    )
    _, out, _ = (
        run_cmd(
            [
                "ffmpeg",
                "-hide_banner",
                "-t",
                "6",
                "-i",
                str(path),
                "-vf",
                "fps=1,signalstats,metadata=mode=print",
                "-f",
                "null",
                "-",
            ],
            timeout=60,
        )
        if rc != 0
        else (0, "", err)
    )
    text = out + "\n" + err
    yvals = [float(m.group(1)) for m in re.finditer(r"lavfi\.signalstats\.YAVG=([\d.]+)", text)]
    avg_y = round(sum(yvals) / len(yvals), 1) if yvals else 118.0
    return {"avgLuma": avg_y}


def analyze_audio_noise(path: Path) -> Dict[str, Any]:
    """Measures RMS loudness and noise floor heuristics via FFmpeg astats."""
    rc, _, err = run_cmd(
        [
            "ffmpeg",
            "-hide_banner",
            "-t",
            "20",
            "-i",
            str(path),
            "-vn",
            "-af",
            "astats=metadata=0:reset=0",
            "-f",
            "null",
            "-",
        ],
        timeout=60,
    )
    rms_matches = [float(m.group(1)) for m in re.finditer(r"RMS level dB:\s*(-?[\d.]+)", err)]
    peak_matches = [float(m.group(1)) for m in re.finditer(r"Peak level dB:\s*(-?[\d.]+)", err)]
    trough_matches = [float(m.group(1)) for m in re.finditer(r"RMS trough dB:\s*(-?[\d.]+)", err)]
    avg_rms = round(sum(rms_matches) / len(rms_matches), 1) if rms_matches else -24.0
    peak_db = round(max(peak_matches), 1) if peak_matches else -3.0
    trough_db = round(min(trough_matches), 1) if trough_matches else -55.0
    return {
        "rmsDb": avg_rms,
        "peakDb": peak_db,
        "noiseFloorDb": trough_db,
        "silent": rc != 0 or avg_rms < -68.0,
    }


def measure_loudness_lufs(src_media: Path) -> Dict[str, Any]:
    """Measures EBU R128 integrated loudness (LUFS), true peak, and LRA for human-level stabilization."""
    rc, _, err = run_cmd(
        [
            "ffmpeg",
            "-hide_banner",
            "-i",
            str(src_media),
            "-vn",
            "-af",
            "loudnorm=I=-14:TP=-1.5:LRA=7:print_format=json",
            "-f",
            "null",
            "-",
        ],
        timeout=120,
    )
    m = re.search(r"\{[\s\S]*?\"input_i\"[\s\S]*?\}", err)
    if rc != 0 or not m:
        return {"valid": False}
    try:
        stats = json.loads(m.group(0))
        def fnum(k: str, fallback: float) -> float:
            raw = stats.get(k)
            val = float(raw) if raw is not None else fallback
            return fallback if (val != val or abs(val) > 120.0) else val

        input_i = fnum("input_i", -24.0)
        input_tp = fnum("input_tp", -3.0)
        input_lra = fnum("input_lra", 7.0)
        input_thresh = fnum("input_thresh", -34.0)
        offset = fnum("target_offset", 0.0)
        return {
            "valid": True,
            "input_i": round(input_i, 2),
            "input_tp": round(input_tp, 2),
            "input_lra": round(input_lra, 2),
            "input_thresh": round(input_thresh, 2),
            "target_offset": round(offset, 2),
            "tooQuiet": input_i < -17.5,
            "tooLoud": input_i > -11.5 or input_tp > -1.0,
            "wideDynamicRange": input_lra > 9.0,
        }
    except Exception:
        return {"valid": False}


def build_stabilize_audio_chain(loudness: Dict[str, Any], stabilize: bool = True) -> str:
    """Builds transparent EBU R128 volume stabilization filter chain (-14 LUFS comfortable human level)."""
    if not stabilize:
        return "alimiter=limit=-1.0dB"
    parts: List[str] = []
    if loudness.get("wideDynamicRange") or loudness.get("tooQuiet") or loudness.get("tooLoud"):
        parts.append("acompressor=threshold=-20dB:ratio=2.6:attack=10:release=140:knee=4:makeup=1.5")
    if loudness.get("wideDynamicRange"):
        parts.append("dynaudnorm=f=180:g=11:p=0.90:m=6.0")
    if loudness.get("valid"):
        parts.append(
            f"loudnorm=I=-14:TP=-1.5:LRA=7"
            f":measured_I={loudness['input_i']}"
            f":measured_LRA={loudness['input_lra']}"
            f":measured_TP={loudness['input_tp']}"
            f":measured_thresh={loudness['input_thresh']}"
            f":offset={loudness['target_offset']}"
            f":linear=true"
        )
    else:
        parts.append("loudnorm=I=-14:TP=-1.5:LRA=7")
    parts.append("alimiter=limit=-1.2dB")
    return ",".join(parts)


def denoise_and_master_wav(
    src_media: Path,
    out_wav: Path,
    precision: bool = True,
    denoise: bool = True,
    stabilize: bool = True,
) -> Dict[str, Any]:
    """Extracts 48kHz audio, optionally runs DeepFilterNet3 precision voice denoise, and stabilizes volume to -14 LUFS."""
    info = analyze_audio_noise(src_media)
    if info["silent"]:
        shutil.copyfile(src_media, out_wav) if src_media.suffix.lower() == ".wav" else run_cmd(
            ["ffmpeg", "-y", "-i", str(src_media), "-vn", "-ar", "48000", "-ac", "2", str(out_wav)]
        )
        return {"applied": False, "reason": "silent_track", **info}

    with tempfile.TemporaryDirectory(prefix="df3-") as tmp:
        tmp_dir = Path(tmp)
        raw_48k = tmp_dir / "input.wav"
        cleaned_dir = tmp_dir / "df_out"
        cleaned_dir.mkdir(parents=True, exist_ok=True)

        rc_ext, _, _ = run_cmd(
            ["ffmpeg", "-y", "-i", str(src_media), "-vn", "-ar", "48000", "-ac", "1", "-c:a", "pcm_s16le", str(raw_48k)],
            timeout=300,
        )
        if rc_ext != 0 or not raw_48k.exists():
            return {"applied": False, "reason": "extract_failed", **info}

        denoised_wav = raw_48k
        engine_used = "ffmpeg_stabilize_only"
        df_bin = shutil.which("deep-filter") or "/usr/local/bin/deep-filter"
        if denoise and precision and Path(df_bin).exists():
            rc_df, _, _ = run_cmd(
                [df_bin, "--compensate-delay", "--pf", "--pf-beta", "0.02", str(raw_48k), "-o", str(cleaned_dir)],
                timeout=600,
            )
            df_candidate = cleaned_dir / raw_48k.name
            if rc_df == 0 and df_candidate.exists() and df_candidate.stat().st_size > 1024:
                denoised_wav = df_candidate
                engine_used = "deepfilternet3"
        elif denoise:
            engine_used = "ffmpeg_afftdn"

        loudness = measure_loudness_lufs(denoised_wav) if stabilize else {"valid": False}
        stabilize_chain = build_stabilize_audio_chain(loudness, stabilize=stabilize)

        if denoise:
            pre_eq = "" if engine_used == "deepfilternet3" else "afftdn=nr=12:nf=-25:tn=1,"
            af_chain = (
                f"{pre_eq}"
                "highpass=f=75,"
                "equalizer=f=280:t=q:w=1.4:g=-2.0,"
                "equalizer=f=3200:t=q:w=1.5:g=2.5,"
                "equalizer=f=8500:t=q:w=1.2:g=1.5,"
                f"{stabilize_chain}"
            )
        else:
            af_chain = stabilize_chain

        rc_m, _, err_m = run_cmd(
            ["ffmpeg", "-y", "-i", str(denoised_wav), "-af", af_chain, "-ar", "48000", "-ac", "2", str(out_wav)],
            timeout=300,
        )
        if rc_m != 0 or not out_wav.exists():
            shutil.copyfile(denoised_wav, out_wav)
            return {"applied": engine_used == "deepfilternet3", "engine": engine_used, "masterError": err_m[-200:], **info}

        return {
            "applied": True,
            "engine": engine_used,
            "stabilized": stabilize,
            "targetLufs": -14.0 if stabilize else None,
            "measuredLufsBefore": loudness.get("input_i"),
            **info,
        }


def compute_upscale_dims(w: int, h: int, target_short_side: int) -> Tuple[int, int, bool]:
    if w <= 0 or h <= 0:
        return (1080, 1920, False)
    short_side = min(w, h)
    if short_side >= target_short_side:
        even_w = w - (w % 2)
        even_h = h - (h % 2)
        return (even_w, even_h, False)
    scale = target_short_side / float(short_side)
    tw = int(round((w * scale) / 2.0)) * 2
    th = int(round((h * scale) / 2.0)) * 2
    return (max(2, tw), max(2, th), True)


def build_video_filter_chain(
    w: int,
    h: int,
    target_short_side: int,
    avg_luma: float,
    bitrate: int,
    beauty: bool,
) -> Tuple[str, int, int, bool]:
    tw, th, did_upscale = compute_upscale_dims(w, h, target_short_side)
    filters: List[str] = []

    # 1. Temporal/spatial denoise (stronger on compressed/sub-1080p clips, lighter on HD studio sources)
    if did_upscale or (bitrate > 0 and bitrate < 8_000_000):
        filters.append("hqdn3d=1.5:1.2:4.5:3.5")
    else:
        filters.append("hqdn3d=0.9:0.7:2.5:2.0")

    # 2. High-precision Lanczos zscale upscale when source is below target resolution
    if did_upscale or tw != w or th != h:
        filters.append(f"zscale=w={tw}:h={th}:filter=lanczos:dither=error_diffusion")

    # 3. 8-bit gradient banding cleanup
    filters.append("deband=1thr=0.02:2thr=0.02:3thr=0.02:blur=1")

    # 4. Adaptive exposure, skin-safe contrast & vibrancy ("beauty" balance)
    if beauty:
        if avg_luma < 95.0:
            filters.append("eq=brightness=0.03:contrast=1.06:saturation=1.08:gamma=1.08")
        elif avg_luma > 175.0:
            filters.append("eq=contrast=1.03:saturation=1.04:gamma=0.98")
        else:
            filters.append("eq=brightness=0.01:contrast=1.04:saturation=1.06:gamma=1.02")

    # 5. AMD Contrast Adaptive Sharpening + crisp micro-contrast
    cas_strength = "0.42" if did_upscale else "0.32"
    filters.append(f"cas=strength={cas_strength}")
    filters.append("format=yuv420p")
    return (",".join(filters), tw, th, did_upscale)


def sync_pre_cache_to_project(assets_dir: Path, project_dir: Path) -> None:
    cache_dir = project_dir / ".trimqa_cache"
    cache_dir.mkdir(parents=True, exist_ok=True)
    for name in ("MANIFEST.json", "ENHANCEMENT_REPORT.json", "CLIPS_ANALYSIS.json", "merged_transcript.json", "VIDEO_ANALYSIS.md", "ASSET_ANALYSIS.md"):
        src = assets_dir / name
        if src.exists():
            shutil.copyfile(src, cache_dir / name)


def call_host_vision_analyzer(prompt_text: str, image_paths: List[Path]) -> Optional[str]:
    """Calls the host Unix socket /analyze-media proxy (Gemini/OpenAI Vision, zero API keys in sandbox)."""
    import base64
    import http.client
    import socket

    sock_path = "/workspace/.tts.sock"
    if not os.path.exists(sock_path) or not image_paths:
        return None
    images_payload = []
    for p in image_paths[:8]:
        if not p.exists():
            continue
        try:
            raw = p.read_bytes()
            if len(raw) > 2_500_000:
                continue
            ext = p.suffix.lower().lstrip(".")
            mime = "image/png" if ext == "png" else ("image/webp" if ext == "webp" else "image/jpeg")
            images_payload.append({"mimeType": mime, "dataBase64": base64.b64encode(raw).decode("ascii")})
        except Exception:
            continue
    if not images_payload:
        return None

    try:
        class UnixHTTPConn(http.client.HTTPConnection):
            def __init__(self, path_s: str):
                super().__init__("localhost", timeout=90)
                self.unix_path = path_s
            def connect(self):
                s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
                s.settimeout(90)
                s.connect(self.unix_path)
                self.sock = s

        conn = UnixHTTPConn(sock_path)
        body = json.dumps({"prompt": prompt_text, "images": images_payload})
        conn.request("POST", "/analyze-media", body=body, headers={"Content-Type": "application/json"})
        resp = conn.getresponse()
        raw = resp.read().decode("utf-8", errors="ignore")
        if resp.status == 200:
            parsed = json.loads(raw)
            ans = str(parsed.get("analysis") or "").strip()
            if ans:
                return ans
    except Exception as exc:
        print(f"[enhance-media] Host vision breakdown skipped: {exc}", flush=True)
    return None


def detect_scene_cuts(clip_path: Path) -> List[float]:
    """Detects major scene cut timestamps in seconds via FFmpeg scene threshold."""
    rc, _, err = run_cmd(
        ["ffmpeg", "-hide_banner", "-i", str(clip_path), "-vf", "select='gt(scene,0.28)',showinfo", "-f", "null", "-"],
        timeout=90,
    )
    cuts: List[float] = []
    for m in re.finditer(r"pts_time:([\d.]+)", err or ""):
        t = round(float(m.group(1)), 2)
        if not cuts or (t - cuts[-1]) >= 0.35:
            cuts.append(t)
    return cuts[:30]


def detect_recreate_intent(request_path: str = "/workspace/REQUEST.json") -> Tuple[bool, str]:
    try:
        req = json.loads(Path(request_path).read_text(encoding="utf-8"))
        prompt = str(req.get("prompt") or "")
        recreate_re = re.compile(
            r"\b(recreate|replicate|exact\s*same|clone|copy\s*(?:this|the)|mimic|rebuild|match\s*(?:animation|3d|effect|style)|same\s*3d|same\s*animation|like\s*this\s*video)\b",
            re.I,
        )
        return (bool(recreate_re.search(prompt)), prompt)
    except Exception:
        return (False, "")


def enhance_pre_assets(assets_dir: Path, public_dir: Path, flags: Dict[str, Any]) -> Dict[str, Any]:
    manifest_path = assets_dir / "MANIFEST.json"
    report_path = assets_dir / "ENHANCEMENT_REPORT.json"
    if flags.get("reuseCachedMedia") and manifest_path.exists() and report_path.exists():
        try:
            cached = json.loads(report_path.read_text(encoding="utf-8"))
            print("[enhance-media] Reused pre-enhanced checkpoint media & transcripts (0s CPU).", flush=True)
            return cached
        except Exception:
            pass

    report: Dict[str, Any] = {
        "enabled": flags["enhanceMedia"],
        "upscaleQuality": flags["upscaleQuality"],
        "denoiseVoice": flags["denoiseVoice"],
        "enhanceBeauty": flags["enhanceBeauty"],
        "stabilizeVolume": flags["stabilizeVolume"],
        "assets": [],
    }

    if not manifest_path.exists():
        report_path.write_text(json.dumps(report, indent=2), encoding="utf-8")
        return report

    public_dir.mkdir(parents=True, exist_ok=True)
    target_short = 1440 if flags["upscaleQuality"] == "uhd_2k" else 1080
    manifest: List[Dict[str, Any]] = json.loads(manifest_path.read_text(encoding="utf-8"))

    if not flags["enhanceMedia"] and not flags["stabilizeVolume"]:
        report["skipped"] = True
        report["reason"] = "enhanceMedia and stabilizeVolume toggles are disabled by user"
        # Ensure video clips still copy into public/ and build multi-clip intelligence
        for idx, entry in enumerate(manifest, start=1):
            src = Path(str(entry.get("path") or ""))
            cat = str(entry.get("category") or "").lower()
            if src.exists() and (cat == "video" or src.suffix.lower() in VIDEO_EXTS):
                stem = re.sub(r"[^a-zA-Z0-9._-]+", "_", src.stem)[:48] or f"asset_{idx}"
                out_name = f"clip_{idx:02d}_{stem}{src.suffix.lower()}"
                out_video = public_dir / out_name
                shutil.copyfile(src, out_video)
                entry["enhancedPath"] = str(out_video)
                entry["publicFile"] = out_name
        manifest_path.write_text(json.dumps(manifest, indent=2), encoding="utf-8")
        prepare_multiclip_intelligence(manifest, assets_dir, public_dir, flags)
        report_path.write_text(json.dumps(report, indent=2), encoding="utf-8")
        print("[enhance-media] Auto-enhance disabled; prepared multi-clip metadata only.", flush=True)
        return report

    for idx, entry in enumerate(manifest, start=1):
        src = Path(str(entry.get("path") or ""))
        if not src.exists():
            continue

        cat = str(entry.get("category") or "").lower()
        ext = src.suffix.lower()
        stem = re.sub(r"[^a-zA-Z0-9._-]+", "_", src.stem)[:48] or f"asset_{idx}"

        if cat == "video" or ext in VIDEO_EXTS:
            probe = ffprobe_media(src)
            if not flags["enhanceMedia"] and flags["stabilizeVolume"] and probe.get("hasAudio"):
                # Volume-only stabilization path: inspect loudness and stabilize to -14 LUFS while keeping video untouched
                loud = measure_loudness_lufs(src)
                if loud.get("tooQuiet") or loud.get("tooLoud") or loud.get("wideDynamicRange") or loud.get("valid"):
                    out_name = f"stabilized_{idx:02d}_{stem}.mp4"
                    out_video = public_dir / out_name
                    with tempfile.TemporaryDirectory(prefix="stab-vid-") as tmp:
                        clean_wav = Path(tmp) / "stabilized.wav"
                        audio_report = denoise_and_master_wav(src, clean_wav, precision=False, denoise=False, stabilize=True)
                        if clean_wav.exists() and clean_wav.stat().st_size > 1024:
                            rc, _, _ = run_cmd(
                                [
                                    "ffmpeg", "-y", "-i", str(src), "-i", str(clean_wav),
                                    "-map", "0:v:0", "-map", "1:a:0",
                                    "-c:v", "copy", "-c:a", "aac", "-b:a", "256k", "-ar", "48000", "-ac", "2",
                                    "-movflags", "+faststart", str(out_video),
                                ],
                                timeout=600,
                            )
                            if rc == 0 and out_video.exists() and out_video.stat().st_size > 2048:
                                entry["enhancedPath"] = str(out_video)
                                entry["publicFile"] = out_name
                                entry["enhancement"] = {"upscaled": False, "beautyApplied": False, "audio": audio_report}
                                report["assets"].append({"filename": src.name, "category": "video", **entry["enhancement"]})
                continue
            if not flags["enhanceMedia"]:
                continue

            sig = analyze_video_signal(src) if probe.get("hasVideo") else {"avgLuma": 118.0}
            vf, tw, th, upscaled = build_video_filter_chain(
                w=probe.get("width", 1080),
                h=probe.get("height", 1920),
                target_short_side=target_short,
                avg_luma=sig["avgLuma"],
                bitrate=probe.get("bitrate", 0),
                beauty=flags["enhanceBeauty"],
            )

            out_name = f"enhanced_{idx:02d}_{stem}.mp4"
            out_video = public_dir / out_name
            audio_report: Dict[str, Any] = {"applied": False}

            with tempfile.TemporaryDirectory(prefix="enc-vid-") as tmp:
                clean_wav = Path(tmp) / "voice_clean.wav"
                cmd = ["ffmpeg", "-y", "-i", str(src)]
                if probe.get("hasAudio") and (flags["denoiseVoice"] or flags["stabilizeVolume"]):
                    audio_report = denoise_and_master_wav(
                        src,
                        clean_wav,
                        precision=True,
                        denoise=flags["denoiseVoice"],
                        stabilize=flags["stabilizeVolume"],
                    )
                    if clean_wav.exists() and clean_wav.stat().st_size > 1024:
                        cmd.extend(["-i", str(clean_wav), "-map", "0:v:0", "-map", "1:a:0"])
                cmd.extend([
                    "-r",
                    "30",
                    "-vf",
                    vf,
                    "-c:v",
                    "libx264",
                    "-preset",
                    "fast",
                    "-profile:v",
                    "high",
                    "-crf",
                    "20",
                    "-x264-params",
                    "aq-mode=3",
                    "-pix_fmt",
                    "yuv420p",
                    "-movflags",
                    "+faststart",
                ])
                if probe.get("hasAudio"):
                    cmd.extend(["-c:a", "aac", "-b:a", "256k", "-ar", "48000", "-ac", "2"])
                cmd.append(str(out_video))

                print(
                    f"[enhance-media] Video {src.name}: {probe.get('width')}x{probe.get('height')} -> {tw}x{th} (upscaled={upscaled}, luma={sig['avgLuma']}, audio={audio_report.get('engine', 'copy')})",
                    flush=True,
                )
                rc, _, err = run_cmd(cmd, timeout=1800)
                if rc == 0 and out_video.exists() and out_video.stat().st_size > 2048:
                    entry["enhancedPath"] = str(out_video)
                    entry["publicFile"] = out_name
                    entry["enhancement"] = {
                        "originalWidth": probe.get("width"),
                        "originalHeight": probe.get("height"),
                        "enhancedWidth": tw,
                        "enhancedHeight": th,
                        "upscaled": upscaled,
                        "avgLuma": sig["avgLuma"],
                        "beautyApplied": flags["enhanceBeauty"],
                        "audio": audio_report,
                    }
                    report["assets"].append({"filename": src.name, "category": "video", **entry["enhancement"]})
                else:
                    report["assets"].append({"filename": src.name, "category": "video", "error": err[-240:]})

        elif cat == "audio" or ext in AUDIO_EXTS:
            if not flags["denoiseVoice"] and not flags["stabilizeVolume"]:
                continue
            out_name = f"enhanced_{idx:02d}_{stem}.wav"
            out_wav = public_dir / out_name
            audio_report = denoise_and_master_wav(
                src,
                out_wav,
                precision=True,
                denoise=flags["denoiseVoice"],
                stabilize=flags["stabilizeVolume"],
            )
            if out_wav.exists() and out_wav.stat().st_size > 1024:
                entry["enhancedPath"] = str(out_wav)
                entry["publicFile"] = out_name
                entry["enhancement"] = {"audio": audio_report}
                report["assets"].append({"filename": src.name, "category": "audio", "audio": audio_report})

        elif (cat == "image" or ext in IMAGE_EXTS) and flags["enhanceMedia"]:
            probe = ffprobe_media(src)
            w, h = probe.get("width", 1080), probe.get("height", 1080)
            tw, th, upscaled = compute_upscale_dims(w, h, target_short)
            out_name = f"enhanced_{idx:02d}_{stem}.png"
            out_img = public_dir / out_name
            vf_parts = ["hqdn3d=1.1:0.9:2.0:2.0"]
            if upscaled:
                vf_parts.append(f"zscale=w={tw}:h={th}:filter=lanczos")
            if flags["enhanceBeauty"]:
                vf_parts.append("eq=contrast=1.03:saturation=1.04")
            vf_parts.append("cas=strength=0.35")
            rc, _, _ = run_cmd(["ffmpeg", "-y", "-i", str(src), "-vf", ",".join(vf_parts), str(out_img)], timeout=120)
            if rc == 0 and out_img.exists() and out_img.stat().st_size > 512:
                entry["enhancedPath"] = str(out_img)
                entry["publicFile"] = out_name
                entry["enhancement"] = {
                    "originalWidth": w,
                    "originalHeight": h,
                    "enhancedWidth": tw,
                    "enhancedHeight": th,
                    "upscaled": upscaled,
                }
                report["assets"].append({"filename": src.name, "category": "image", **entry["enhancement"]})

    img_entries = [
        e for e in manifest
        if (str(e.get("category") or "").lower() == "image" or Path(str(e.get("path") or "")).suffix.lower() in IMAGE_EXTS)
        and Path(str(e.get("enhancedPath") or e.get("path") or "")).exists()
    ]
    if img_entries:
        img_paths = [Path(str(e.get("enhancedPath") or e.get("path"))) for e in img_entries[:6]]
        _, u_prompt = detect_recreate_intent()
        img_analysis = call_host_vision_analyzer(
            f"Analyze these user-attached image assets for a Remotion 2D/3D video creator.\nPrompt: {u_prompt[:800]}\n"
            f"Filenames: {[p.name for p in img_paths]}\n"
            f"For each image summarize: subject/UI layout, colors (hex), readable text/OCR, and how to feature or recreate it cleanly in motion scenes.",
            img_paths,
        )
        asset_md = ["# Attached Image Asset Breakdown", ""]
        for idx_i, e in enumerate(img_entries, start=1):
            asset_md.append(f"- Image {idx_i}: `{e.get('filename')}` -> `public/{e.get('publicFile') or ''}`")
        if img_analysis:
            asset_md.extend(["", "## Vision Description", "", img_analysis])
        (assets_dir / "ASSET_ANALYSIS.md").write_text("\n".join(asset_md) + "\n", encoding="utf-8")

    manifest_path.write_text(json.dumps(manifest, indent=2), encoding="utf-8")
    multi_report = prepare_multiclip_intelligence(manifest, assets_dir, public_dir, flags)
    if multi_report:
        report["multiClip"] = multi_report
    report_path.write_text(json.dumps(report, indent=2), encoding="utf-8")
    sync_pre_cache_to_project(assets_dir, public_dir.parent)
    return report


def resolve_canvas_dims(aspect_ratio: str, ref_width: int = 0, ref_height: int = 0) -> Tuple[int, int]:
    ar = str(aspect_ratio or "9:16").strip().lower()
    if ar == "original" and ref_width > 0 and ref_height > 0:
        tw, th, _ = compute_upscale_dims(ref_width, ref_height, 1080)
        return (tw, th)
    if ar == "16:9":
        return (1920, 1080)
    if ar == "1:1":
        return (1080, 1080)
    if ar == "4:3":
        return (1440, 1080)
    if ar == "3:4" or ar == "4:5":
        return (1080, 1350)
    return (1080, 1920)


def prepare_multiclip_intelligence(
    manifest: List[Dict[str, Any]],
    assets_dir: Path,
    public_dir: Path,
    flags: Dict[str, Any],
) -> Optional[Dict[str, Any]]:
    """Generates per-clip contact sheets & Whisper transcripts and, when >=2 clips exist,
    creates a uniformly encoded merged assembly (`public/merged_clips.mp4`) plus
    `/workspace/assets/CLIPS_ANALYSIS.json` so AI can understand & re-arrange clips."""
    video_entries = [
        (i, e) for i, e in enumerate(manifest, start=1)
        if str(e.get("category") or "").lower() == "video"
        or Path(str(e.get("path") or "")).suffix.lower() in VIDEO_EXTS
    ]
    if not video_entries:
        return None

    meta_dir = public_dir / "clips_meta"
    meta_dir.mkdir(parents=True, exist_ok=True)
    has_whisper = shutil.which("whisper-transcribe") is not None or Path("/usr/local/bin/whisper-transcribe").exists()
    whisper_bin = "/usr/local/bin/whisper-transcribe" if Path("/usr/local/bin/whisper-transcribe").exists() else "whisper-transcribe"

    clips_meta: List[Dict[str, Any]] = []
    offset_sec = 0.0
    combined_words: List[Dict[str, Any]] = []

    for clip_num, (_, entry) in enumerate(video_entries, start=1):
        clip_path = Path(str(entry.get("enhancedPath") or entry.get("path") or ""))
        if not clip_path.exists():
            continue
        probe = ffprobe_media(clip_path)
        dur = max(0.1, float(probe.get("durationSec") or 0.0))

        sheet_rel = f"clips_meta/clip_{clip_num:02d}_sheet.jpg"
        sheet_abs = public_dir / sheet_rel
        step = max(0.08, 12.0 / max(1.0, dur))
        run_cmd(
            ["ffmpeg", "-y", "-i", str(clip_path), "-vf", f"fps={step:.4f},scale=420:-2,tile=4x3", "-frames:v", "1", "-q:v", "3", str(sheet_abs)],
            timeout=90,
        )
        scene_cuts = detect_scene_cuts(clip_path)

        transcript_text = ""
        transcript_rel: Optional[str] = None
        if probe.get("hasAudio") and has_whisper:
            tr_abs = assets_dir / f"clip_{clip_num:02d}_transcript.json"
            rc_w, _, _ = run_cmd([whisper_bin, "--audio", str(clip_path), "--out", str(tr_abs)], timeout=240)
            if rc_w == 0 and tr_abs.exists():
                try:
                    tr_json = json.loads(tr_abs.read_text(encoding="utf-8"))
                    transcript_text = str(tr_json.get("text") or "").strip()
                    transcript_rel = f"/workspace/assets/{tr_abs.name}"
                    for w in tr_json.get("words") or []:
                        if isinstance(w, dict):
                            combined_words.append({
                                "clipIndex": clip_num,
                                "word": w.get("word", ""),
                                "start": round(float(w.get("start", 0)) + offset_sec, 3),
                                "end": round(float(w.get("end", 0)) + offset_sec, 3),
                            })
                except Exception:
                    pass

        clips_meta.append({
            "clipIndex": clip_num,
            "filename": str(entry.get("filename") or clip_path.name),
            "publicFile": entry.get("publicFile"),
            "path": str(clip_path),
            "durationSec": round(dur, 2),
            "startOffsetSec": round(offset_sec, 2),
            "endOffsetSec": round(offset_sec + dur, 2),
            "width": probe.get("width"),
            "height": probe.get("height"),
            "hasAudio": bool(probe.get("hasAudio")),
            "contactSheet": f"public/{sheet_rel}" if sheet_abs.exists() else None,
            "sceneCutsSec": scene_cuts,
            "transcriptFile": transcript_rel,
            "transcriptText": transcript_text,
        })
        offset_sec += dur

    # Generate multimodal visual/3D/motion analysis breakdown for all CLIs inside VIDEO_ANALYSIS.md
    is_recreate, user_prompt = detect_recreate_intent()
    sheet_images = [public_dir / str(c["contactSheet"]).replace("public/", "", 1) for c in clips_meta if c.get("contactSheet")]
    vision_prompt = (
        f"You are analyzing user-attached reference/source video contact sheets (4x3 grid of sequential chronological keyframes) for a 2D/3D Remotion + Three.js engineering CLI.\n"
        f"User prompt: {user_prompt[:1200]}\n"
        f"Intent hint: {'RECREATE_3D_OR_MOTION_FROM_SCRATCH (user asked to recreate the exact visual/3D animations & effects!)' if is_recreate else 'VIDEO_EDIT_OR_BROLL'}\n"
        f"Clip metadata: {json.dumps([{k: c.get(k) for k in ('filename','durationSec','width','height','sceneCutsSec','transcriptText')} for c in clips_meta], ensure_ascii=False)}\n\n"
        f"Produce concise, structured markdown giving ANY code agent complete blueprint fidelity:\n"
        f"1. **Visual Aesthetic, Color Palette (exact hex guesses) & Typography** (background, accents, card fills, fonts, shadows/borders).\n"
        f"2. **3D/2D Animation, Camera & Effects Choreography** (exact camera moves: dolly, orbit, 3D perspective/rotateY/rotateX, floating cards, particles/glows, PBR materials, spring easing, transitions).\n"
        f"3. **Scene-by-Scene Frame Breakdown** (start-end timestamps, what enters, text/headlines shown, caption styling, pacing).\n"
        f"4. **Implementation Strategy for Remotion + Three.js**: Specify which modules (`threeStage.ts`, `@react-three/fiber`, `gsapTimeline.ts`, `shortcraftPrimitives.tsx`) to use and what `Composition.tsx` must render."
    )
    vision_md = call_host_vision_analyzer(vision_prompt, sheet_images) if sheet_images else None
    video_md_parts = [
        "# Attached Video Multimodal Frame & Audio Breakdown",
        f"- **Detected Intent:** `{'recreate_reference' if is_recreate else 'edit_or_overlay_clip'}`",
        f"- **Clip Count:** {len(clips_meta)} · Total Duration: {round(offset_sec, 2)}s",
        "",
    ]
    for c in clips_meta:
        video_md_parts.append(
            f"### Clip {c['clipIndex']}: `{c['filename']}` ({c['width']}x{c['height']}, {c['durationSec']}s, cuts={c.get('sceneCutsSec')})"
        )
        if c.get("contactSheet"):
            video_md_parts.append(f"- 12-frame Contact Sheet: `{c['contactSheet']}`")
        if c.get("transcriptText"):
            video_md_parts.append(f"- Spoken Transcript: {c['transcriptText']}")
        video_md_parts.append("")
    if vision_md:
        video_md_parts.extend(["## Vision Frame-by-Frame & 3D Effect Analysis", "", vision_md, ""])
    (assets_dir / "VIDEO_ANALYSIS.md").write_text("\n".join(video_md_parts), encoding="utf-8")

    merged_public: Optional[str] = None
    if len(clips_meta) >= 2:
        first_w = int(clips_meta[0].get("width") or 0)
        first_h = int(clips_meta[0].get("height") or 0)
        tw, th = resolve_canvas_dims(flags.get("aspectRatio", "9:16"), first_w, first_h)
        merged_name = "merged_clips.mp4"
        merged_abs = public_dir / merged_name
        cmd = ["ffmpeg", "-y"]
        filter_parts: List[str] = []
        concat_inputs: List[str] = []

        for idx, c in enumerate(clips_meta):
            cmd.extend(["-i", str(c["path"])])
            filter_parts.append(
                f"[{idx}:v]scale={tw}:{th}:force_original_aspect_ratio=decrease,"
                f"pad={tw}:{th}:(ow-iw)/2:(oh-ih)/2:black,setsar=1,fps=30,format=yuv420p[v{idx}]"
            )
            if c["hasAudio"]:
                filter_parts.append(f"[{idx}:a]aresample=48000,aformat=channel_layouts=stereo[a{idx}]")
            else:
                filter_parts.append(f"anullsrc=r=48000:cl=stereo:d={max(0.1, float(c['durationSec'])):.2f}[a{idx}]")
            concat_inputs.append(f"[v{idx}][a{idx}]")

        n_clips = len(clips_meta)
        filter_parts.append(f"{''.join(concat_inputs)}concat=n={n_clips}:v=1:a=1[vout][aout]")
        cmd.extend([
            "-filter_complex",
            ";".join(filter_parts),
            "-map", "[vout]",
            "-map", "[aout]",
            "-c:v", "libx264",
            "-preset", "fast",
            "-profile:v", "high",
            "-crf", "20",
            "-x264-params", "aq-mode=3",
            "-pix_fmt", "yuv420p",
            "-c:a", "aac",
            "-b:a", "160k",
            "-movflags", "+faststart",
            str(merged_abs),
        ])
        rc_m, _, _ = run_cmd(cmd, timeout=1800)
        if rc_m == 0 and merged_abs.exists() and merged_abs.stat().st_size > 2048:
            merged_public = merged_name
            if combined_words:
                (assets_dir / "merged_transcript.json").write_text(
                    json.dumps({
                        "text": " ".join(c["transcriptText"] for c in clips_meta if c["transcriptText"]).strip(),
                        "durationSec": round(offset_sec, 2),
                        "words": combined_words,
                    }, indent=2),
                    encoding="utf-8",
                )

    analysis = {
        "clipCount": len(clips_meta),
        "totalDurationSec": round(offset_sec, 2),
        "mergedPublicFile": merged_public,
        "clips": clips_meta,
    }
    (assets_dir / "CLIPS_ANALYSIS.json").write_text(json.dumps(analysis, indent=2), encoding="utf-8")
    return analysis


def enhance_post_render(input_mp4: Path, output_mp4: Path, flags: Dict[str, Any]) -> None:
    if not flags["enhanceMedia"] and not flags["stabilizeVolume"]:
        rc, _, _ = run_cmd(["ffmpeg", "-y", "-i", str(input_mp4), "-c", "copy", "-movflags", "+faststart", str(output_mp4)])
        if rc != 0 or not output_mp4.exists():
            shutil.copyfile(input_mp4, output_mp4)
        return

    probe = ffprobe_media(input_mp4)
    if not flags["enhanceMedia"] and flags["stabilizeVolume"]:
        if probe.get("hasAudio"):
            loud = measure_loudness_lufs(input_mp4)
            af_stab = build_stabilize_audio_chain(loud, stabilize=True)
            rc, _, _ = run_cmd(
                [
                    "ffmpeg", "-y", "-i", str(input_mp4),
                    "-c:v", "copy", "-af", af_stab,
                    "-c:a", "aac", "-b:a", "256k", "-ar", "48000", "-ac", "2",
                    "-movflags", "+faststart", str(output_mp4),
                ],
                timeout=900,
            )
            if rc == 0 and output_mp4.exists() and output_mp4.stat().st_size > 2048:
                print(f"[enhance-media] Post-render audio volume stabilized (LUFS {loud.get('input_i')} -> -14.0).", flush=True)
                return
        run_cmd(["ffmpeg", "-y", "-i", str(input_mp4), "-c", "copy", "-movflags", "+faststart", str(output_mp4)])
        if not output_mp4.exists():
            shutil.copyfile(input_mp4, output_mp4)
        return

    w, h = probe.get("width", 1080), probe.get("height", 1920)
    target_short = 1440 if flags["upscaleQuality"] == "uhd_2k" else 1080
    tw, th, did_upscale = compute_upscale_dims(w, h, target_short)

    vf_parts: List[str] = []
    if did_upscale:
        vf_parts.append(f"zscale=w={tw}:h={th}:filter=lanczos:dither=error_diffusion")
    vf_parts.append("deband=1thr=0.015:2thr=0.015:3thr=0.015:blur=1")
    if flags["enhanceBeauty"]:
        vf_parts.append("eq=contrast=1.02:saturation=1.03")
    vf_parts.append(f"cas=strength={'0.38' if did_upscale else '0.30'}")
    vf_parts.append("format=yuv420p")

    cmd = [
        "ffmpeg",
        "-y",
        "-i",
        str(input_mp4),
        "-vf",
        ",".join(vf_parts),
        "-c:v",
        "libx264",
        "-preset",
        "medium",
        "-profile:v",
        "high",
        "-level",
        "4.2",
        "-crf",
        "21",
        "-x264-params",
        "aq-mode=3:psy-rd=1.0,0.15",
        "-maxrate",
        "6500k",
        "-bufsize",
        "13000k",
        "-pix_fmt",
        "yuv420p",
        "-movflags",
        "+faststart",
    ]
    if probe.get("hasAudio"):
        if flags["stabilizeVolume"]:
            loud = measure_loudness_lufs(input_mp4)
            cmd.extend(["-af", build_stabilize_audio_chain(loud, stabilize=True)])
        cmd.extend(["-c:a", "aac", "-b:a", "160k", "-ar", "48000", "-ac", "2"])
    cmd.append(str(output_mp4))

    print(
        f"[enhance-media] Post-render polish: {w}x{h} -> {tw}x{th} (upscaled={did_upscale}, beauty={flags['enhanceBeauty']})",
        flush=True,
    )
    rc, _, err = run_cmd(cmd, timeout=1800)
    if rc != 0 or not output_mp4.exists() or output_mp4.stat().st_size < 2048:
        print(f"[enhance-media] Post-render fallback copy ({err[-200:]})", flush=True)
        run_cmd(["ffmpeg", "-y", "-i", str(input_mp4), "-c", "copy", "-movflags", "+faststart", str(output_mp4)])


def main() -> None:
    ap = argparse.ArgumentParser(description="Trimqa Studio Auto-Enhance, Upscale & DeepFilterNet3 Voice Pipeline")
    ap.add_argument("--pre", action="store_true", help="Pre-enhance assets in /workspace/assets before agent runs")
    ap.add_argument("--post", action="store_true", help="Post-upscale & master final_raw.mp4 -> final.mp4")
    ap.add_argument("--assets-dir", default="/workspace/assets")
    ap.add_argument("--public-dir", default="/workspace/project/public")
    ap.add_argument("--request", default="/workspace/REQUEST.json")
    ap.add_argument("--input", default="")
    ap.add_argument("--output", default="")
    args = ap.parse_args()

    flags = load_request_flags(args.request)
    if args.pre:
        enhance_pre_assets(Path(args.assets_dir), Path(args.public_dir), flags)
    elif args.post:
        if not args.input or not args.output:
            raise SystemExit("--input and --output are required with --post")
        enhance_post_render(Path(args.input), Path(args.output), flags)
    else:
        ap.print_help()


if __name__ == "__main__":
    main()

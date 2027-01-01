"""Render a standalone static Three.js/WebGL index.html exposing window.frame(t) with optional narration/audio.
Adapted for headless Linux Chromium (--gl=swangle / SwiftShader) and GPU hosts in Trimqa sandboxes.
usage:
  gl-html-render <scene_dir> <audio_file_or_none> <output_dir> [--duration 8] [--srt captions.srt] [--preview 0,1.5,3,4.5,6,7.5] [--check-loop]
  gl-html-render <scene_dir> <output_dir> --duration 8 [--preview ...] [--check-loop]
"""
from pathlib import Path
import argparse
import base64
import functools
import http.server
import io
import json
import math
import os
import re
import shutil
import subprocess
import threading


def probe(path: Path):
    return json.loads(
        subprocess.check_output(
            ["ffprobe", "-v", "error", "-show_format", "-show_streams", "-of", "json", str(path)]
        )
    )


def extract_shader_errors(messages):
    """Extract concise GLSL compile errors and offending numbered source lines from WebGL console logs."""
    extracted = []
    for msg in messages:
        if "Shader Error" in msg or re.search(r"ERROR:\s*\d+:\d+:", msg):
            lines = [line.strip() for line in msg.splitlines()]
            err_lines = [line for line in lines if re.match(r"^(THREE\.WebGLProgram:|ERROR:\s*\d+:\d+:)", line)][:6]
            line_nums = set()
            for e in err_lines:
                m = re.search(r"0:(\d+)", e)
                if m:
                    ln = int(m.group(1))
                    line_nums.update(range(max(1, ln - 2), ln + 3))
            src_ctx = [
                line
                for line in lines
                if (m := re.match(r"^>?\s*(\d+):", line)) and int(m.group(1)) in line_nums
            ][:12]
            extracted.append("\n".join(err_lines + src_ctx) if err_lines else msg[:600])
        elif msg:
            extracted.append(msg[:500])
    return "\n---\n".join(extracted[:3])


def compute_jpeg_delta(jpeg_a: bytes, jpeg_b: bytes) -> float:
    """Normalized mean L1 pixel difference [0..1] between two JPEG frames using Pillow if installed."""
    try:
        from PIL import Image
        import numpy as np  # type: ignore

        im_a = np.asarray(Image.open(io.BytesIO(jpeg_a)).convert("RGB").resize((160, 90)), dtype=np.float32)
        im_b = np.asarray(Image.open(io.BytesIO(jpeg_b)).convert("RGB").resize((160, 90)), dtype=np.float32)
        return float(np.mean(np.abs(im_a - im_b)) / 255.0)
    except Exception:
        # Lightweight deterministic fallback when Pillow/numpy aren't available in test environments
        n = min(len(jpeg_a), len(jpeg_b))
        if n == 0:
            return 1.0
        step = max(1, n // 512)
        diff = sum(abs(jpeg_a[i] - jpeg_b[i]) for i in range(0, n, step))
        return min(1.0, diff / (255.0 * max(1, len(range(0, n, step)))))


def parse_cli_args(argv=None):
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("target_a", type=Path, help="Static scene folder containing index.html")
    p.add_argument("target_b", type=str, help="Audio file (WAV/MP3/M4A), 'none'/'-', or output folder when using --duration")
    p.add_argument("target_c", nargs="?", type=str, help="Output folder (when audio_file is passed as 2nd positional)")
    p.add_argument("--duration", type=float, default=None, help="Duration in seconds when rendering audio-less loops")
    p.add_argument("--srt", type=Path, help="Optional UTF-8 SRT captions file")
    p.add_argument("--preview", help="Comma-separated timestamps in seconds (saves preview JPEGs + sheet.jpg)")
    p.add_argument("--preview-count", type=int, default=6, help="Number of evenly spaced stills if --preview=auto")
    p.add_argument("--check-loop", action="store_true", help="Verify visual continuity between start frame and loop end")
    p.add_argument("--strict-loop", action="store_true", help="Fail if loop parity delta exceeds --loop-threshold")
    p.add_argument("--loop-threshold", type=float, default=0.045, help="Max normalized delta for --strict-loop")
    p.add_argument("--fps", type=int, default=30)
    p.add_argument("--font", default="Inter", help="Font family name for libass caption burn-in")
    a = p.parse_args(argv)

    scene = a.target_a
    if a.target_c is not None:
        audio_arg = a.target_b
        out = Path(a.target_c)
        audio = None if audio_arg.lower() in ("none", "-") else Path(audio_arg)
    else:
        audio = None
        out = Path(a.target_b)
    return argparse.Namespace(
        scene=scene,
        audio=audio,
        out=out,
        duration=a.duration,
        srt=a.srt,
        preview=a.preview,
        preview_count=a.preview_count,
        check_loop=a.check_loop or a.strict_loop,
        strict_loop=a.strict_loop,
        loop_threshold=a.loop_threshold,
        fps=a.fps,
        font=a.font,
        _parser=p,
    )


class Local(http.server.SimpleHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def list_directory(self, path):
        self.send_error(403)

    def guess_type(self, path):
        if path.endswith((".js", ".mjs")):
            return "text/javascript"
        return super().guess_type(path)


def build_preview_sheet(frame_paths, out_sheet: Path):
    if len(frame_paths) < 2:
        return
    cols = max(1, math.ceil(math.sqrt(len(frame_paths) * 1.4)))
    rows = math.ceil(len(frame_paths) / cols)
    tile_w = 480
    tile_h = 270
    try:
        meta0 = probe(frame_paths[0])
        v0 = next(s for s in meta0["streams"] if s["codec_type"] == "video")
        iw, ih = max(1, int(v0["width"])), max(1, int(v0["height"]))
        tile_h = max(2, int(round((tile_w * ih / iw) / 2.0) * 2))
    except Exception:
        pass
    inputs = []
    filters = []
    layouts = []
    for i, fp in enumerate(frame_paths):
        inputs.extend(["-i", str(fp)])
        filters.append(
            f"[{i}:v]scale={tile_w}:{tile_h}:force_original_aspect_ratio=decrease,"
            f"pad={tile_w}:{tile_h}:(ow-iw)/2:(oh-ih)/2:color=black[s{i}]"
        )
        layouts.append(f"{(i % cols) * tile_w}_{(i // cols) * tile_h}")
    filter_complex = ";".join(filters) + ";" + "".join(f"[s{i}]" for i in range(len(frame_paths))) + f"xstack=inputs={len(frame_paths)}:fill=black:layout={'|'.join(layouts)}"
    res = subprocess.run(
        ["ffmpeg", "-y", "-nostdin", "-v", "error", *inputs, "-filter_complex", filter_complex, "-frames:v", "1", "-q:v", "2", str(out_sheet)],
        check=False,
    )
    if res.returncode == 0:
        print(f"[gl-html-render] contact_sheet={out_sheet} ({cols}x{rows}, {tile_w}x{tile_h})", flush=True)


def run():
    a = parse_cli_args()
    p = a._parser

    if not all(shutil.which(n) for n in ("ffmpeg", "ffprobe")):
        p.error("ffmpeg and ffprobe are required")

    scene = a.scene.resolve()
    out = a.out.resolve()
    audio = a.audio.resolve() if a.audio is not None else None

    if not (scene / "index.html").is_file():
        p.error(f"Missing scene index.html at {scene}")
    if audio is not None and not audio.is_file():
        p.error(f"Missing audio file at {audio}")
    if audio is None and (a.duration is None or a.duration <= 0):
        p.error("Pass either an <audio_file> or --duration <seconds> for audio-less scenes")
    if out.is_relative_to(scene) or (audio is not None and audio.is_relative_to(scene)):
        p.error("Keep output and audio outside the served scene directory")
    if not 1 <= a.fps <= 120:
        p.error("Invalid FPS")
    if any(c in a.font for c in "',;:[]"):
        p.error("Use a plain font name")

    if audio is not None:
        info = probe(audio)
        if not any(s.get("codec_type") == "audio" for s in info.get("streams", [])):
            p.error("No audio stream found")
        duration = float(info["format"]["duration"])
    else:
        duration = float(a.duration)

    count = max(1, math.ceil(duration * a.fps - 1e-7))
    print(f"[gl-html-render] {duration:.3f}s / {count} frames (audio={'yes' if audio else 'none'})", flush=True)

    if a.preview:
        if a.preview.strip().lower() == "auto":
            n_prev = max(2, min(12, a.preview_count))
            times = [i * (duration / n_prev) for i in range(n_prev)]
        else:
            times = [float(t) for t in a.preview.split(",") if t.strip()]
            if not times or not all(0 <= t <= duration for t in times):
                p.error("Preview time outside duration")
    else:
        times = [i / a.fps for i in range(count)]

    frames = out / "frames"
    frames.mkdir(parents=True, exist_ok=True)
    if not a.preview and a.srt and a.srt.is_file():
        shutil.copyfile(a.srt, out / "captions.srt")

    chromium_path = os.environ.get("CHROME_PATH", "/usr/bin/chromium")
    handler = functools.partial(Local, directory=str(scene))
    preview_paths = []
    first_frame_bytes = None
    last_frame_bytes = None

    with http.server.ThreadingHTTPServer(("127.0.0.1", 0), handler) as server:
        from playwright.sync_api import sync_playwright, Error

        threading.Thread(target=server.serve_forever, daemon=True).start()
        try:
            with sync_playwright() as pw:
                launch_args = [
                    "--no-sandbox",
                    "--disable-dev-shm-usage",
                    "--use-gl=angle",
                    "--use-angle=swiftshader",
                    "--enable-webgl",
                    "--ignore-gpu-blocklist",
                ]
                if os.path.exists(chromium_path):
                    browser = pw.chromium.launch(executable_path=chromium_path, headless=True, args=launch_args)
                else:
                    browser = pw.chromium.launch(headless=True, args=launch_args)
                page = browser.new_page()
                errors = []
                page.on("pageerror", lambda e: errors.append(str(e)))
                page.on("console", lambda m: errors.append(m.text) if m.type == "error" else None)
                origin = f"http://127.0.0.1:{server.server_port}"
                page.route("**/*", lambda r: r.continue_() if r.request.url.startswith(origin + "/") else r.abort())

                def open_scene():
                    errors.clear()
                    page.goto(origin + "/")
                    try:
                        page.wait_for_function("window.ready===true && typeof window.frame==='function'", timeout=60000)
                    except Error as exc:
                        detail = extract_shader_errors(errors) or "Scene did not set window.ready=true and window.frame(t)"
                        raise RuntimeError(detail) from exc

                open_scene()
                gl_renderer = page.evaluate(
                    """() => {
                      const c = document.querySelector('canvas') || document.createElement('canvas');
                      const gl = c.getContext('webgl2') || c.getContext('webgl');
                      const ext = gl && gl.getExtension('WEBGL_debug_renderer_info');
                      return ext ? gl.getParameter(ext.UNMASKED_RENDERER_WEBGL) : 'unknown';
                    }"""
                )
                print(f"[gl-html-render] webgl_renderer={gl_renderer}", flush=True)

                def render_frame_safe(t_sec: float, flush_gl: bool) -> bytes:
                    for attempt in range(3):
                        res = page.evaluate(
                            """({t, flush}) => {
                              const data = window.frame(t);
                              const c = document.querySelector('canvas');
                              const gl = c && (c.getContext('webgl2') || c.getContext('webgl'));
                              if (gl && gl.isContextLost()) return { lost: true, data: null };
                              if (flush && gl) gl.finish();
                              return { lost: false, data };
                            }""",
                            {"t": t_sec, "flush": flush_gl},
                        )
                        if errors:
                            raise RuntimeError(extract_shader_errors(errors))
                        if res.get("lost"):
                            print(f"[gl-html-render] WebGL context lost at t={t_sec:.3f}s; reloading ({attempt + 1}/3)", flush=True)
                            open_scene()
                            continue
                        raw = base64.b64decode(res["data"], validate=True)
                        if not raw.startswith(b"\xff\xd8"):
                            raise ValueError("window.frame(t) must return JPEG base64")
                        return raw
                    raise RuntimeError(f"WebGL context lost repeatedly at t={t_sec:.3f}s")

                for i, t in enumerate(times):
                    data = render_frame_safe(t, (i % 4) == 3)
                    if i == 0:
                        first_frame_bytes = data
                    last_frame_bytes = data
                    name = f"{i:06d}.jpg" if not a.preview else f"{i:03d}-{t:.3f}s.jpg"
                    fp = frames / name
                    fp.write_bytes(data)
                    if a.preview:
                        preview_paths.append(fp)
                    if i % 120 == 0:
                        print(f"[gl-html-render] frame {name}", flush=True)

                if a.check_loop and first_frame_bytes is not None:
                    seam_t = max(0.0, duration - (1.0 / a.fps)) if a.preview else duration
                    seam_bytes = render_frame_safe(seam_t, True) if not a.preview else last_frame_bytes
                    delta = compute_jpeg_delta(first_frame_bytes, seam_bytes)
                    verdict = "PASS" if delta <= a.loop_threshold else "WARN"
                    print(f"[gl-html-render] loop_parity seam_t={seam_t:.3f}s delta={delta:.4f} threshold={a.loop_threshold:.4f} [{verdict}]", flush=True)
                    if a.strict_loop and delta > a.loop_threshold:
                        raise RuntimeError(f"Strict loop parity check failed: delta={delta:.4f} > {a.loop_threshold:.4f}")

                browser.close()
        finally:
            server.shutdown()

    if a.preview:
        build_preview_sheet(preview_paths, frames / "sheet.jpg")
        return

    vf = "scale=out_range=tv,format=yuv420p"
    outputs = [("clean.mp4", vf)]
    if (out / "captions.srt").is_file():
        sub = f",subtitles=captions.srt:force_style='Fontname={a.font},Bold=1,Fontsize=9.6,Outline=0.57,Shadow=0.38,MarginV=59'"
        outputs.append(("captioned.mp4", vf + sub))

    for file, fx in outputs:
        cmd = [
            "ffmpeg", "-y", "-nostdin", "-v", "error",
            "-framerate", str(a.fps), "-i", "frames/%06d.jpg",
        ]
        if audio is not None:
            cmd.extend(["-i", str(audio), "-map", "0:v:0", "-map", "1:a:0"])
        else:
            cmd.extend(["-map", "0:v:0"])
        cmd.extend(["-vf", fx, "-c:v", "libx264", "-crf", "16", "-preset", "veryfast"])
        if audio is not None:
            cmd.extend(["-c:a", "aac", "-b:a", "192k"])
        cmd.extend(["-movflags", "+faststart", file])

        subprocess.run(cmd, cwd=out, check=True)
        meta = probe(out / file)
        v = next(s for s in meta["streams"] if s["codec_type"] == "video")
        if int(v["nb_frames"]) != count:
            raise RuntimeError(f"Frame count mismatch in {file}: {v['nb_frames']} != {count}")
        if audio is not None:
            sound = next(s for s in meta["streams"] if s["codec_type"] == "audio")
            if abs(float(sound["duration"]) - float(v["duration"])) > 0.15:
                raise RuntimeError(f"A/V sync mismatch in {file}")
            print(f"[gl-html-render] {file}: {v['width']}x{v['height']} frames={v['nb_frames']} dur={sound['duration']}s", flush=True)
        else:
            print(f"[gl-html-render] {file}: {v['width']}x{v['height']} frames={v['nb_frames']} dur={v.get('duration', duration)}s", flush=True)


if __name__ == "__main__":
    run()

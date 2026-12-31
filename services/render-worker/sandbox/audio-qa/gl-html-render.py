"""Render a standalone static Three.js/WebGL index.html exposing window.frame(t) with narration/audio.
Adapted for headless Linux Chromium (--gl=swangle / SwiftShader) in Trimqa sandboxes.
usage: gl-html-render <scene_dir> <audio_file> <output_dir> [--srt captions.srt] [--preview 0,5,10] [--fps 30] [--font Inter] [--width 1080] [--height 1920]
"""
from pathlib import Path
import argparse
import base64
import functools
import http.server
import json
import math
import os
import shutil
import subprocess
import threading
from playwright.sync_api import sync_playwright, Error


def probe(path: Path):
    return json.loads(
        subprocess.check_output(
            ["ffprobe", "-v", "error", "-show_format", "-show_streams", "-of", "json", str(path)]
        )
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


def run():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("scene", type=Path, help="Static scene folder containing index.html")
    p.add_argument("audio", type=Path, help="Audio file (WAV/MP3/M4A)")
    p.add_argument("output", type=Path, help="Output folder")
    p.add_argument("--srt", type=Path, help="Optional UTF-8 SRT captions file")
    p.add_argument("--preview", help="Comma-separated timestamps in seconds (saves preview JPEGs only)")
    p.add_argument("--fps", type=int, default=30)
    p.add_argument("--font", default="Inter", help="Font family name for libass caption burn-in")
    a = p.parse_args()

    if not all(shutil.which(n) for n in ("ffmpeg", "ffprobe")):
        p.error("ffmpeg and ffprobe are required")

    scene = a.scene.resolve()
    audio = a.audio.resolve()
    out = a.output.resolve()
    if not (scene / "index.html").is_file() or not audio.is_file():
        p.error("Missing scene index.html or audio file")
    if out.is_relative_to(scene) or audio.is_relative_to(scene):
        p.error("Keep output and audio outside the served scene directory")
    if not 1 <= a.fps <= 120:
        p.error("Invalid FPS")
    if any(c in a.font for c in "',;:[]"):
        p.error("Use a plain font name")

    info = probe(audio)
    if not any(s.get("codec_type") == "audio" for s in info.get("streams", [])):
        p.error("No audio stream found")
    duration = float(info["format"]["duration"])
    count = math.ceil(duration * a.fps - 1e-7)
    print(f"[gl-html-render] {duration:.3f}s / {count} frames", flush=True)

    if a.preview:
        times = [float(t) for t in a.preview.split(",") if t.strip()]
        if not times or not all(0 <= t < duration for t in times):
            p.error("Preview time outside audio duration")
    else:
        times = [i / a.fps for i in range(count)]

    frames = out / "frames"
    frames.mkdir(parents=True, exist_ok=True)
    if not a.preview and a.srt and a.srt.is_file():
        shutil.copyfile(a.srt, out / "captions.srt")

    chromium_path = os.environ.get("CHROME_PATH", "/usr/bin/chromium")
    handler = functools.partial(Local, directory=str(scene))
    with http.server.ThreadingHTTPServer(("127.0.0.1", 0), handler) as server, sync_playwright() as pw:
        threading.Thread(target=server.serve_forever, daemon=True).start()
        try:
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
            page.goto(origin + "/")
            try:
                page.wait_for_function("window.ready===true && typeof window.frame==='function'", timeout=60000)
            except Error as exc:
                raise RuntimeError(errors or "Scene did not set window.ready=true and window.frame(t)") from exc

            for i, t in enumerate(times):
                blob = page.evaluate("t=>window.frame(t)", t)
                if errors:
                    raise RuntimeError(errors[:3])
                data = base64.b64decode(blob, validate=True)
                if not data.startswith(b"\xff\xd8"):
                    raise ValueError("window.frame(t) must return JPEG base64")
                name = f"{i:06d}.jpg" if not a.preview else f"{i:03d}-{t:.3f}s.jpg"
                (frames / name).write_bytes(data)
                if i % 120 == 0:
                    print(f"[gl-html-render] frame {name}", flush=True)
            browser.close()
        finally:
            server.shutdown()

    if a.preview:
        return

    vf = "scale=out_range=tv,format=yuv420p"
    outputs = [("clean.mp4", vf)]
    if (out / "captions.srt").is_file():
        sub = f",subtitles=captions.srt:force_style='Fontname={a.font},Bold=1,Fontsize=9.6,Outline=0.57,Shadow=0.38,MarginV=59'"
        outputs.append(("captioned.mp4", vf + sub))

    for file, fx in outputs:
        subprocess.run(
            [
                "ffmpeg", "-y", "-nostdin", "-v", "error",
                "-framerate", str(a.fps), "-i", "frames/%06d.jpg",
                "-i", str(audio), "-map", "0:v:0", "-map", "1:a:0",
                "-vf", fx, "-c:v", "libx264", "-crf", "16", "-preset", "veryfast",
                "-c:a", "aac", "-b:a", "192k", "-movflags", "+faststart", file,
            ],
            cwd=out,
            check=True,
        )
        meta = probe(out / file)
        v = next(s for s in meta["streams"] if s["codec_type"] == "video")
        sound = next(s for s in meta["streams"] if s["codec_type"] == "audio")
        if int(v["nb_frames"]) != count or abs(float(sound["duration"]) - float(v["duration"])) > 0.15:
            raise RuntimeError(f"Frame count or A/V sync mismatch in {file}")
        print(f"[gl-html-render] {file}: {v['width']}x{v['height']} frames={v['nb_frames']} dur={sound['duration']}s", flush=True)


if __name__ == "__main__":
    run()

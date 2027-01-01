---
slug: webgl-html-frame-renderer
name: Standalone Three.js HTML Frame-Step Renderer
category: 3d_cgi
isBase: false
tags: gl-html-render, webgl, html, window-frame, playwright, srt, threejs
---

# Standalone Three.js HTML Renderer (`/usr/local/bin/gl-html-render`)
- Use `/usr/local/bin/gl-html-render <scene_dir> <audio_file_or_none> <output_dir> [--duration 8] [--srt captions.srt] [--preview auto|0,1.5,3,4.5,6,7.5] [--check-loop]` whenever you build a pure standalone HTML/ES-module Three.js scene (`index.html` setting `window.ready = true` and `window.frame = (t) => canvas.toDataURL("image/jpeg", 0.92).split(",")[1]`).
- **5-Line Director Brief + Preview-First Rule:** Write a 5-line shot plan first (Place/Weather, Scale Hero, Warm/Cool Key, Continuous Spline, Mid-Clip Surprise), then ALWAYS run `--preview auto` first to inspect `frames/sheet.jpg` for hero readability, exposure, and WebGL/GLSL errors before rendering all frames.
- Supports **audio-less seamless loops** (`<audio_file>` = `none` or `-` with `--duration <sec>`), **`--check-loop` / `--strict-loop`** start-to-end visual seam parity checking, pinpoint **GLSL shader error diagnostics**, periodic `gl.finish()` flushing + automatic `isContextLost()` recovery, and UTF-8 `.srt` burn-in via FFmpeg `libass`.
- Copy offline Three.js modules cleanly from `/opt/3d-assets/lib/` into `<scene_dir>/lib/` and include `<script type="importmap">{"imports":{"three":"./lib/three.js"}}</script>` in `index.html` so loaders resolve 100% offline with zero external CDN requests.

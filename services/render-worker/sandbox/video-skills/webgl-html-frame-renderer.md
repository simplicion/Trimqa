---
slug: webgl-html-frame-renderer
name: Standalone Three.js HTML Frame-Step Renderer
category: 3d_cgi
isBase: false
tags: gl-html-render, webgl, html, window-frame, playwright, srt, threejs
---

# Standalone Three.js HTML Renderer (`/usr/local/bin/gl-html-render`)
- Use `/usr/local/bin/gl-html-render <scene_dir> <audio_file> <output_dir> [--srt captions.srt] [--preview 0,5,10]` whenever you build a pure standalone HTML/ES-module Three.js scene (`index.html` setting `window.ready = true` and `window.frame = (t) => canvas.toDataURL("image/jpeg", 0.92).split(",")[1]`).
- Runs headless Chromium under Linux SwiftShader/Angle automatically, verifies frame count and audio sync via `ffprobe`, and optionally burns UTF-8 `.srt` captions via FFmpeg `libass`.
- Copy offline Three.js r170 modules cleanly from `/opt/3d-assets/lib/` into `<scene_dir>/lib/` and include `<script type="importmap">{"imports":{"three":"./lib/three.js"}}</script>` in `index.html` so `GLTFLoader` resolves 100% offline with zero external CDN requests.

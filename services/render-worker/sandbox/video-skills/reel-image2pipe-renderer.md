---
slug: reel-image2pipe-renderer
name: Playwright → FFmpeg image2pipe
category: reel_engine
isBase: false
tags: playwright, ffmpeg, image2pipe, performance
---

# Playwright -> FFmpeg image2pipe Renderer
- Render frames sequentially via `window.renderAt(t)` and pipe PNG/JPEG buffers directly into FFmpeg stdin.
- Encode H.264 `yuv420p` with `-movflags +faststart` and mux `master_audio.wav` cleanly.

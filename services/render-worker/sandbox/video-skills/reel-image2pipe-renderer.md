# Playwright → FFmpeg image2pipe

Stream deterministic Chromium frames directly into FFmpeg pipe with zero temp PNG bloat.

# Playwright -> FFmpeg image2pipe Renderer
- Render frames sequentially via `window.renderAt(t)` and pipe PNG/JPEG buffers directly into FFmpeg stdin.
- Encode H.264 `yuv420p` with `-movflags +faststart` and mux `master_audio.wav` cleanly.

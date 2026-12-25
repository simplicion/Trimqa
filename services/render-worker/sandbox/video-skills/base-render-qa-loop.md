---
slug: base-render-qa-loop
name: Render QA & Contact-Sheet Loop
category: base
isBase: true
tags: base, qa, ffprobe, mp4
---

# Render QA & Contact-Sheet Loop (BASE)
- Generate preview stills across key beats to catch clipped text, overlap, or empty frames.
- Output `/workspace/out/final.mp4` as H.264 (`yuv420p`), 30fps, AAC audio if present, `-movflags +faststart`.
- Run `ffprobe` to verify valid streams and expected duration; self-heal and retry up to 2 times on failure.

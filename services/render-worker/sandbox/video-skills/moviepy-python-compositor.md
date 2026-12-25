---
slug: moviepy-python-compositor
name: MoviePy v2 Python NLE & Mask Compositor
category: reel_engine
isBase: false
tags: moviepy, python, numpy, mask, compositing, b-roll
---

# MoviePy v2 (`/usr/local/bin/motion-python`)
- Runs inside `/opt/motion-venv` (`moviepy>=2.0`, `numpy`, `Pillow`).
- **MoviePy v2 API Note:** Always use v2 methods: `.subclipped(t0, t1)`, `.with_audio(...)`, `.with_volume_scaled(...)`, `.with_position(...)`, `CompositeVideoClip([...])`, `CompositeAudioClip([...])` (legacy `v1` `.subclip` / `.set_audio` methods were removed in MoviePy 2).
- Ideal for fast pre-cutting multi-clip B-roll, NumPy alpha matte passes, or combining Manim/Blender layers before final Remotion/FFmpeg assembly.

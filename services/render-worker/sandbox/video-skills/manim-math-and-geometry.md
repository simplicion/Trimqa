---
slug: manim-math-and-geometry
name: ManimCE Equations, Vectors & Geometric Proofs
category: 2d_animation
isBase: false
tags: manim, math, geometry, vectors, graphs, 3blue1brown, python
---

# Manim Community Edition (`/usr/local/bin/manim`)
- Use `manim` (with Cairo + Pango via `/usr/local/bin/manim`) for coordinate axes, calculus curves, network transformations, matrices, vector fields, and step-by-step proofs.
- Render segments headlessly (`manim -qh --fps 30 scene.py MainScene -o /workspace/project/public/manim_beat1.mp4`), using `Text()` / `MarkupText()` + Unicode math (`∫, ∑, ∂, θ, λ, →`) or plotting curves (`Axes.plot(...)`).
- Composite rendered Manim MP4 beats into Remotion `<OffthreadVideo>` synchronized with voiceover timestamps (`captions.json`) and kinetic captions.

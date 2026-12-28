# ManimCE Equations, Vectors & Geometric Proofs

Render 3Blue1Brown-grade vector animations, coordinate axes, smooth morphing graphs, and mathematical scenes via headless /usr/local/bin/manim.

# Manim Community Edition (`/usr/local/bin/manim`)
- Use `manim` (with Cairo + Pango via `/usr/local/bin/manim`) for coordinate axes, calculus curves, network transformations, matrices, vector fields, and step-by-step proofs.
- Render segments headlessly (`manim -qh --fps 30 scene.py MainScene -o /workspace/project/public/manim_beat1.mp4`), using `Text()` / `MarkupText()` + Unicode math (`∫, ∑, ∂, θ, λ, →`) or plotting curves (`Axes.plot(...)`).
- Composite rendered Manim MP4 beats into Remotion `<OffthreadVideo>` synchronized with voiceover timestamps (`captions.json`) and kinetic captions.

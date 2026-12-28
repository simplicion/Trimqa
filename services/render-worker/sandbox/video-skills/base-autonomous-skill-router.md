# Autonomous Skill & Tool Explorer

Always explore /opt/video-skills/INDEX.md and /opt/video-tools/CAPABILITIES.json and auto-load every matching tool & realism skill.

# Autonomous Skill & Tool Discovery (BASE)
- Before planning scenes, inspect `/opt/video-tools/CAPABILITIES.json`, `/opt/video-skills/INDEX.md`, and `REQUEST.json.toolPlan` so you know every binary and library installed on this server.
- Never rely ONLY on the user having checked UI skill boxes: match the user prompt against `/opt/video-skills/*.md` and `cat` EVERY matching skill before writing code:
  - Photoreal 3D world / cabin / desert / vehicle / water / fire / trees -> read `3d-pbr-cinematic-engine.md`, `3d-world-realism-shaders.md`, `r3f-postprocessing-pipeline.md`.
  - Rigid-body drops, collisions, gravity, dominoes, vehicles -> read `rapier-physics-simulation.md`.
  - Mathematical proofs, equations, vectors, 3Blue1Brown diagrams -> read `manim-math-and-geometry.md`.
  - Dead-air / silence rough cuts on uploaded talking-head clips -> use `/usr/local/bin/auto-editor` (`reel-silence-trim.md`).
  - Frame-locked SVG stagger & timeline easing -> read `gsap-deterministic-timelines.md` and use `./lib/gsapTimeline.ts`.
  - Instant metric/vox/comparison vector callout cards -> read `hyperframes-callout-cards.md` and `/usr/local/bin/hyperframe-render`.
  - High-energy camera punch-ins, whip-pans & spring slates -> read `motionmaxxing-kinetic-polish.md` and `./lib/motionPrimitives.tsx`.
  - CC0/CC-BY Openverse B-roll photos & music -> read `stock-broll-card-compositor.md` (`/workspace/assets/stock/STOCK_MANIFEST.json` or `/usr/local/bin/openverse-fetch`).
  - Crisp vector micro-animations / UI badges -> read `lottie-and-framer-motion.md`.
  - Procedural SFX, risers, booms, fire crackle, desert drone, wind/water ambience -> read `tonejs-and-procedural-sfx.md`.
  - Python multi-clip FX / masks / B-roll assembly -> read `moviepy-python-compositor.md`.
  - Custom procedural `.glb` meshes or Cycles hero stills -> read `blender-headless-cgi.md`.
- Honor any explicit user simplicity override ("keep it simple", "no bloom", "flat 2D", "minimal") without forcing clutter.

---
slug: base-autonomous-skill-router
name: Autonomous Skill & Tool Explorer
category: base
isBase: true
tags: base, router, auto-skills, tools, discovery
---

# Autonomous Skill & Tool Discovery (BASE)
- Before planning scenes, inspect `/opt/video-tools/CAPABILITIES.json`, `/opt/video-skills/INDEX.md`, and `REQUEST.json.toolPlan` so you know every binary and library installed on this server.
- Never rely ONLY on the user having checked UI skill boxes: match the user prompt against `/opt/video-skills/*.md` and `cat` EVERY matching skill before writing code:
  - Photoreal 3D world / cabin / desert / vehicle / water / fire / trees -> read `3d-pbr-cinematic-engine.md`, `3d-world-realism-shaders.md`, `r3f-postprocessing-pipeline.md`.
  - Engineering explainers / cutaways / pipes / rigged humanoid -> read `3d-engineering-cutaway-kit.md` (`./lib/realStage.ts`, `/opt/3d-assets/sailor.glb`).
  - Blocky stylized 3D story shorts / Roblox-style casts -> read `3d-blocky-story-engine.md` (`/usr/local/bin/rbx-render`).
  - Standalone HTML Three.js `window.frame(t)` rendering -> read `webgl-html-frame-renderer.md` (`/usr/local/bin/gl-html-render`).
  - Word alignment, pause tightening, 28-sound SFX mix & QA checks -> read `audio-pacing-sfx-mastering.md` & `visual-qa-and-contact-sheet.md`.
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

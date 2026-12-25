---
slug: lottie-and-framer-motion
name: Lottie Vector Micro-Motion & Framer Curves
category: 2d_animation
isBase: false
tags: lottie, framer-motion, micro-interaction, vector, icons, motion
---

# Lottie (`@remotion/lottie`) & Deterministic Motion
- Use `<Lottie animationData={...} />` from `@remotion/lottie` for crisp parametric vector checkmarks, pulse rings, loaders, and kinetic UI icons — `@remotion/lottie` locks playback to `useCurrentFrame()`.
- When using `framer-motion` or `spring()`, derive all motion values strictly from `frame = useCurrentFrame()` / `interpolate()` so zero CSS `@keyframes` or live timers ever break multi-worker Chromium frames.

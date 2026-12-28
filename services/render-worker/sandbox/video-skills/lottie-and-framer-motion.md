# Lottie Vector Micro-Motion & Framer Curves

Generate parametric Lottie JSON animations rendered via @remotion/lottie + lottie-web synced frame-by-frame alongside deterministic Framer Motion / spring choreography.

# Lottie (`@remotion/lottie`) & Deterministic Motion
- Use `<Lottie animationData={...} />` from `@remotion/lottie` for crisp parametric vector checkmarks, pulse rings, loaders, and kinetic UI icons — `@remotion/lottie` locks playback to `useCurrentFrame()`.
- When using `framer-motion` or `spring()`, derive all motion values strictly from `frame = useCurrentFrame()` / `interpolate()` so zero CSS `@keyframes` or live timers ever break multi-worker Chromium frames.

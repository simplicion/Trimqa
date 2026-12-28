# Deterministic Frame Purity

Pure frame(t) rendering with seeded randomness so every frame matches identically.

# Deterministic Frame Purity (BASE)
- Every visual element MUST be a pure function of time `t` (`window.renderAt(t)` or Remotion `useCurrentFrame()`).
- Never use CSS transitions/animations, `setTimeout`, carried mutable counters, or unseeded `Math.random()`.
- Reseed pseudo-random values per element ID so static parts never jitter across frames.

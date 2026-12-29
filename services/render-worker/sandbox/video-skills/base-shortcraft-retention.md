# Shortcraft Viral Retention & Zero-Blank Opening Frame

Scroll-stopping 0-3s hooks, zero-blank frame-0 opening, 2.5s visual pattern interrupts, countdown rings, and strike-through reframes using ./lib/shortcraftPrimitives.tsx.

# Shortcraft Viral Retention & Visual Packaging (BASE)
- **ZERO-BLANK FRAME 0 MANDATE (`t = 0.00s`):** Frame 0 MUST already show the populated scene background, primary visual card/subject/character, and bold curiosity hook (`opacity >= 0.90`). Never start on a blank canvas or fade up from `opacity: 0` over the first 1-3 seconds while speech is running.
- Animate motion-in-place (`scale: 0.95 -> 1.0`, `translateY: 12px -> 0`, zoom punch) on already-visible hero elements during the first 2.5s (`SlidePillHeader`, `<CountdownRing />`).
- Never leave a static frame untouched for more than ~75 frames (2.5s): alternate layout beats, kinetic callouts, or `<StrikeReframeCard />` transitions.
- Reusable primitives live in `/workspace/project/src/lib/shortcraftPrimitives.tsx` (`SlidePillHeader`, `CountdownRing`, `StrikeReframeCard`).

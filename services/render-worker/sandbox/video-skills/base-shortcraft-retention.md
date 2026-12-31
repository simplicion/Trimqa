---
slug: base-shortcraft-retention
name: Shortcraft Viral Retention & Zero-Blank Hooks
category: base
isBase: true
tags: base, shortcraft, retention, hooks, countdown, reframe, frame0
---

# Shortcraft Viral Retention & Zero-Blank Opening Frame (BASE)
- **ZERO-BLANK FRAME 0 MANDATE (`t = 0.00s`):** At `frame === 0` (`0.00s`), the full visual scene MUST ALREADY BE VISIBLE (`opacity >= 0.90` on background, focal visual card/subject/character/diagram, and bold curiosity headline). NEVER start on an empty background, solid black/white canvas, or `<Sequence from={15}>` fade-in where the voice speaks over an empty screen for 1-3 seconds!
- **Narrative Arc Pacing Curve:** Structure every Short/Reel across **Hook (0–3s open curiosity gap)** -> **Escalation beats every 4–7s (pattern interrupt + metric/card)** -> **Climax proof (70% mark)** -> **Crisp Payoff + CTA**.
- **First 2.5s Pattern & Hook Motion:** Animate micro-scale (`0.95 -> 1.0`), punch-in zoom, or highlight sweep over ALREADY visible elements instead of fading from `opacity: 0`.
- Never leave a static frame untouched for more than ~75 frames (2.5s): alternate layout beats, kinetic callouts, or `<StrikeReframeCard />` transitions.
- Reusable primitives live in `/workspace/project/src/lib/shortcraftPrimitives.tsx` (`SlidePillHeader`, `CountdownRing`, `StrikeReframeCard`) and `./lib/HyperFrameCards.tsx`.

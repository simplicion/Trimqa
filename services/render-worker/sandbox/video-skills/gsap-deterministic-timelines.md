# GSAP Deterministic Frame-Locked Timelines

Drive GSAP stagger, power3/back/expo easing and SVG morph motion deterministically per Remotion frame via ./lib/gsapTimeline.ts.

# GSAP Deterministic Frame-Locked Timelines
- `gsap` is pre-installed in `/workspace/project/node_modules`. NEVER run wall-clock `gsap.to(el, ...)` inside `useEffect` (stills and headless Chromium frames will desync or stay blank).
- Always use `evalGsapState` or `evalGsapTrack` from `./lib/gsapTimeline` targeting numeric transform/opacity/dashOffset objects synced to `useCurrentFrame()` and `fps` (`tl.pause(0); tl.totalTime(frame / fps)`).
- Ideal for crisp staggered UI dashboards, kinetic SVG line draws (`strokeDashoffset`), and asymmetric multi-step ease choreography.

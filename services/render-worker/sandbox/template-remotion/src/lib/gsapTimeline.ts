import gsap from 'gsap';

/**
 * Evaluates a GSAP timeline strictly at the deterministic Remotion time `frame / fps`.
 *
 * Headless Chromium renders frames out-of-order and asynchronously. Never let GSAP
 * run its wall-clock ticker (`requestAnimationFrame`); always construct a paused timeline
 * targeting plain numeric state and seek `totalTime(sec)` synchronously on every frame.
 */
export function evalGsapState<T extends Record<string, number>>(
  initialState: T,
  frame: number,
  fps: number,
  build: (tl: gsap.core.Timeline, state: T) => void
): T {
  const state = { ...initialState };
  const tl = gsap.timeline({ paused: true });
  build(tl, state);
  const safeFps = fps > 0 ? fps : 30;
  const timeSec = Math.max(0, frame / safeFps);
  tl.totalTime(timeSec, false);
  tl.kill();
  const clean = { ...initialState };
  for (const key of Object.keys(initialState) as Array<keyof T>) {
    clean[key] = state[key];
  }
  return clean;
}

/**
 * Helper to drive multiple staggered card/word tracks cleanly with GSAP eases
 * (`power3.out`, `back.out(1.7)`, `expo.out`) locked to Remotion frames.
 */
export function evalGsapTrack<T extends Record<string, number>>(
  count: number,
  initialPerItem: T,
  frame: number,
  fps: number,
  staggerSec: number,
  toVars: gsap.TweenVars & Partial<T>,
  startSec = 0
): T[] {
  const states: T[] = Array.from({ length: Math.max(0, count) }, () => ({
    ...initialPerItem,
  }));
  if (states.length === 0) return states;

  const tl = gsap.timeline({ paused: true });
  tl.to(
    states,
    {
      duration: 0.45,
      ease: 'back.out(1.5)',
      ...toVars,
      stagger: staggerSec,
    },
    startSec
  );
  const safeFps = fps > 0 ? fps : 30;
  tl.totalTime(Math.max(0, frame / safeFps), false);
  tl.kill();
  return states.map((s) => {
    const clean = { ...initialPerItem };
    for (const key of Object.keys(initialPerItem) as Array<keyof T>) {
      clean[key] = s[key];
    }
    return clean;
  });
}

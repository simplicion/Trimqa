---
name: 2d-director-choreography
description: Dedicated Trimqa 2D Animation Director Agent choreography rules distilled from modern code-driven motion design practices (remotion-dev/skills, remotion-motion-graphics, claude-motion, motion-graphics-skills, ai-video-storyboard-skill). Compiles script beats and optional reference pacing into native SceneGraph2D JSON for Trimqa's 30 FPS Media3 engine with zero Chromium/Remotion runtime bloat.
---

# 2D Director Choreography Skill (Trimqa Native SceneGraph2D)

Every frame is a pure function of time `t` rendered inside Trimqa's native `SceneGraph2D` canvas (`1080x1920`, `1920x1080`, or `1080x1080`, 30 FPS).

## 1. Non-Negotiable Motion Laws
- **No linear position or scale moves:** Never use `linear` easing for entering, exiting, or scaling UI/cards/typography. Reserve `linear` strictly for continuous ambient drift, grain, rotation, or waveform playback.
- **Asymmetric entrance vs exit timing:**
  - Entrances: **550–750ms** (`~16–22 frames`) using `easeOutCubic`, `easeOutBack`, or `spring`.
  - Exits: **250–350ms** (`~8–10 frames`) using `easeInQuad` so elements leave crisply without lingering.
- **Compound multi-property entrances:** Animate at least two properties together (`opacity: 0->1` + `translateY: +0.04->0` + `scale: 0.94->1.0`). Never drop flat opacity-only fades.
- **Systematic staggering:** Offset sequential cards, checklist rows, bars, or kinetic text beats by **100–200ms** (`3–6 frames`). Never drop all elements simultaneously.
- **Idle breathing micro-motion:** Any hero card or focal shape held longer than `2000ms` should include gentle sinusoidal micro-motion (`scale` `1.00 <-> 1.018` or `y` `±0.004`) so the frame never feels frozen.
- **One primary camera move per scene:** Keep focus calm and intentional.

## 2. Beat Sheet & Visual Direction First
Before emitting `scenes[]`, define:
1. **Logline & Read:** one single thing the viewer must understand per beat.
2. **Card Anatomy:** visual metaphor (`hook`, `concept`, `counter`, `barChart`, `lineChart`, `flowchart`, `checklist`, `comparison`, `waveform`, `callout`, `cta`), hero element, supporting proof, and background mood.
3. **Color Restraint:** inherit the selected Pro Template + max 2 brand accent colors; maintain foreground/background contrast >= **4.5:1**. Zero garish multicolor clutter.
4. **Safe Margins:** place all text and primary cards inside `x in [0.10, 0.90]` and `y in [0.10, 0.84]` so Reels/Shorts/LinkedIn UI chrome never covers content.
5. **Typography Discipline:** short scannable headlines (<= 10–12 words), clear hierarchy (kicker -> headline -> stat/visual -> subline), zero cramped paragraphs.

## 3. Audio-Locked Beats & SFX
- Pace narration at **~145 WPM** (~2.4 words/sec) with crisp breath pauses between scenes.
- Anchor one restrained SFX cue per major beat transition or stat reveal: `whoosh` (scene cut), `pop` (card/chip entrance), `snap` (comparison switch), `click` (typewriter/checklist tick), `chime` (stat/CTA landing).

## 4. Reference-to-Motion Rule
When adapting a shared LinkedIn/Instagram/YouTube/Facebook post:
- Extract **structural pacing, hook mechanics, layout rhythm, and energy** only.
- **Never copy** the source creator's exact words, claims, brand names, or copyrighted visuals. Re-author original visuals and script strictly in the user's Brand Voice.

---
slug: 3d-cinematic-lookdev
name: 3D Cinematic Lookdev, HDRI Sky, AO, Motion Blur & Color Grading
category: 3d_cgi
isBase: false
tags: lookdev, procedural-noise, normal-maps, roughness-grading, ambient-occlusion, natural-shading, hdri-sky, soft-shadows, particles, volumetric-lighting, motion-blur, color-grading
---

# 3D Cinematic Lookdev & Filmic Finishing Stack (`/workspace/project/src/lib/threeStage.ts`)
Apply all 11 lookdev & compositing pillars automatically on every 3D scene unless the user explicitly asks for flat/clay minimalism:
1. **Procedural Noise & Tangent Normal Maps:** Use `createStudioSurfaceTextures({ kind, baseHex })` or `createProceduralTexturePack()` (`fbm2DTileable` + Sobel tangent `normalMap`) so every metal, PCB, wood, rubber, stucco, and asphalt surface shows crisp micro-relief.
2. **Roughness Grading:** Never assign uniform specular roughness across disparate materials — split brushed/anodized metal (`0.16-0.38`) from PCB (`0.34-0.54`), wood (`0.56-0.84`), rubber (`0.78-0.94`), and asphalt (`0.82-0.96`).
3. **Ambient Occlusion & Natural Shading:** Ground every wheel, block, phone, and barrier with `createContactAoShadow()` + `N8AO` (`halfRes`, `aoSamples=8`) and balance warm key + cool sky hemisphere bounce + rim light.
4. **Atmospheric Sky, PMREM Reflections & Height Haze:** Call `createAtmosphericSkyAndHaze(renderer, scene, ...)` (with Henyey-Greenstein sun scatter, clouds, stars, lightning `setFlash()`, and `createHeightFogPass()`) or `createProceduralHdriSky(renderer, scene, ...)` for rich equirectangular IBL.
5. **Soft Shadows:** Enable `PCFSoftShadowMap` (calibrated via `recommendRenderQuality(renderer)` + `normalBias: 0.025`) with tight directional shadow frustums tracking hero subjects.
6. **GPU Looping Particle Swarms & Velocity Streaks:** Layer `createLoopingParticleSwarm({ kind: "rain" | "sparks" | "snow" | "embers", loopDurationSec })` for single-draw-call seamless precipitation/sparks, plus `createParticleSystem()` for localized bursts.
7. **Volumetric Lighting & 3D Turbulence:** Add `createVolumetricShaftCone()` light rays + `createTileableNoise3DTexture()` + `THREE.FogExp2` depth haze.
8. **Motion Blur, Hermite Camera Splines & Velocity Feedback:** Drive smooth closed-loop camera paths with `createSplineCurve()` + `hash32()`/`fbm3D()`, plus `createMotionBlurStreakGroup()` and radial spin blur discs (keep `recommendedSubSamples = 1` on CPU `swiftshader`).
9. **Filmic S-Curve Color Grading & Bloom:** Attach `createFilmicFinishPass()` (`ACESFilmicToneMapping`, highlight-preserving S-curve, warm/cool split, subtle chroma fringe, vignette, deterministic grain) + restrained HDR `Bloom` (`threshold >= 0.88`).

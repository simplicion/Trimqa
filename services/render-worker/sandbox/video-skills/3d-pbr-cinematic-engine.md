---
slug: 3d-pbr-cinematic-engine
name: 3D Objects, PBR, Shaders & Bloom
category: 3d_cgi
isBase: false
tags: 3d, threejs, pbr, shaders, bloom, particles, shadows, instancing, aces
---

# 3D Studio Engine (Three.js + PBR + Shaders)
Whenever creating any 3D object or 3D scene in `/workspace/project/src`, use `three` + `/workspace/project/src/lib/threeStage.ts` (or `@react-three/fiber` + `@react-three/drei` + `@react-three/postprocessing`) driven deterministically by Remotion `useCurrentFrame() / fps` (with `Config.setChromiumOpenGlRenderer("swangle")` in `remotion.config.ts`).
**CRITICAL REACT LIFECYCLE RULE FOR WEBGL:** Initialize `createStudioStage(canvas, width, height, ...)` INSIDE `React.useLayoutEffect` (NOT `useEffect`) BEFORE your frame-update `useLayoutEffect`, OR draw the initial frame immediately inside the init `useLayoutEffect`. If init sits in `useEffect` and draw sits in `useLayoutEffect`, `remotion still` captures an empty black canvas on single-frame renders!

## Mandatory 5-Line Pre-Code 3D Director Brief & Preview Gate
Before writing 3D Three.js code for a hero/scenic shot, lock these 5 concise creative decisions internally (or in your beat plan):
1. **Place & Weather:** concrete setting, atmosphere/haze density, precipitation/mist (`createAtmosphericSkyAndHaze`, `createLoopingParticleSwarm`).
2. **Scale-Contrasted Hero:** one primary hero next to huge surrounding geometry (cliffs, swells, towers) so scale reads immediately.
3. **Warm vs. Cool Light Split:** low directional key behind/beside the hero in warm gold/amber contrasted against cool blue/slate fill and sky bounce.
4. **Single Continuous Camera Spline:** one smooth camera curve via `createSplineCurve()` with ease-in/ease-out (never jittery multi-cuts mid-glide).
5. **Mid-Clip Beat / Surprise:** a purposeful motion, lightning flash (`setFlash()`), cresting wave, or reveal between 35%–65% of the shot.
- **CPU SwiftShader Fast Preview Gate:** Always call `recommendRenderQuality(renderer)` (keep `recommendedSubSamples = 1` on `swiftshader`/`swangle`; never run 16x sub-frame accumulation on CPU workers). Inspect a 6-still preview sheet (`remotion still` grid or `gl-html-render --preview auto`) BEFORE full 1080p render.

## Default Cinematic 3D Craft Stack (Apply Automatically Unless User Overrides)
1. **Procedural Modeling & Fractal Geometry:** Compose multi-part `LatheGeometry`, beveled `ExtrudeGeometry`, `TubeGeometry`, `weatherMaterial()` triplanar wear, and recursive fractal tree branches (`createFractalTreeGroup`) — never bare flat primitives.
2. **PBR Materials, Procedural Textures, Normal & Roughness Maps:** Never use flat uniform materials. Use `weatherMaterial()` or `createProceduralTexturePack()` (`map`, `normalMap`, `roughnessMap`, `displacementMap`, `alphaMap`) with `PMREMGenerator` + `RoomEnvironment` IBL so exposed chrome stays sharp (`0.14` roughness) while rust, wood grain, moss, bark, boulders, and desert sand read matte (`0.78-0.92`).
3. **Displacement Mapping & Instancing:** Carve real cliffs, rocky outcrops, and sand dunes via `createDisplacementTerrainMesh()` (`displacementMap` + recomputed normals) and repeat slats, boulders, or vegetation cleanly via `THREE.InstancedMesh` (`createSeededInstancedMesh`).
4. **Shadow Mapping & Ambient Occlusion (Anti-Float Grounding):** Enable `PCFSoftShadowMap` with tight directional shadow frustums (`castShadow = true`, `receiveShadow = true`) AND contact `N8AO` (`halfRes`, `aoSamples=8`) / crevice darkening so every vehicle wheel, boulder, and railing casts grounded shadows.
5. **Dispersion Ocean, Synced Wave Heave & Planar Mirror Water:** For open ocean/seas/lakes with floating props, use `createProceduralOcean()` (`ω² = gk` loop-locked Gerstner swells, Beer-Lambert absorption, Schlick Fresnel, GGX sparkles, cellular crest foam + CPU `sampleWaveSurface(x, z, t)` heave). For pools or riverbeds, use `createReflectiveWaterWithCaustics()` (`THREE.Reflector` planar mirror + flow-map UV advection + `createCausticFloorMaterial()`).
6. **Subsurface Scattering & Fresnel Rim Light:** Use `createSubsurfaceMaterial()` for backlit flags, canopy leaves, ferns, and fabric, and `createFresnelRimMaterial()` so silhouettes, spikes, and roll cages catch crisp edge rim light.
7. **Emissive Lighting, Procedural Fire, Atmospheric Haze & Looping Particle Swarms:** Render fire with `createProceduralFireMesh()` (domain-warped FBM blackbody HDR core -> Bloom), layer atmospheric sky + height-falloff haze + lightning flash via `createAtmosphericSkyAndHaze()` + `createVolumetricShaftCone()`, and drive seamless rain/sparks/snow/embers via `createLoopingParticleSwarm()`.
8. **Restrained Bloom & Filmic S-Curve Finish:** Configure `ACESFilmicToneMapping` + selective HDR `Bloom` (`threshold >= 0.88`) + `createFilmicFinishPass()` (S-curve shoulder rolloff, highlight saturation retention, subtle chroma fringe, vignette, deterministic hash grain).

## Color Discipline & Clarity (Never AI-Cluttered)
- Restrict 3D materials to a disciplined palette of **2-3 cohesive tones** (e.g., matte basalt `#141820`, brushed titanium `#DCE3EE`, plus ONE key accent; or desert ochre + burnt rust + slate steel). Never spray random rainbow lights.

## Explicit User Simplicity Override
- If the user prompt or editing style explicitly requests **simple / flat / minimal 3D** or excludes specific passes (e.g. "keep 3D simple", "no water shader", "skip particles", "no bloom", "clay matte look"), obey that instruction and toggle off those passes (`enableBloom: false`, skip water/particles/fog) while keeping clean geometry, shadows, and lighting.

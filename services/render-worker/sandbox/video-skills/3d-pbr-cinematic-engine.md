# 3D Objects, PBR, Shaders & Bloom

Detailed Three.js 3D pipeline: procedural geometry, PBR materials, instancing, shadows, water shader, emissive lights, particles, N8AO & ACESFilmic bloom.

# 3D Studio Engine (Three.js + PBR + Shaders)
Whenever creating any 3D object or 3D scene in `/workspace/project/src`, use `three` + `/workspace/project/src/lib/threeStage.ts` (or `@react-three/fiber` + `@react-three/drei` + `@react-three/postprocessing`) driven deterministically by Remotion `useCurrentFrame() / fps` (with `Config.setChromiumOpenGlRenderer("swangle")` in `remotion.config.ts`).
**CRITICAL REACT LIFECYCLE RULE FOR WEBGL:** Initialize `createStudioStage(canvas, width, height, ...)` INSIDE `React.useLayoutEffect` (NOT `useEffect`) BEFORE your frame-update `useLayoutEffect`, OR draw the initial frame immediately inside the init `useLayoutEffect`. If init sits in `useEffect` and draw sits in `useLayoutEffect`, `remotion still` captures an empty black canvas on single-frame renders!

## Default Cinematic 3D Craft Stack (Apply Automatically Unless User Overrides)
1. **Procedural Modeling & Fractal Geometry:** Compose multi-part `LatheGeometry`, beveled `ExtrudeGeometry`, `TubeGeometry`, and recursive fractal tree branches (`createFractalTreeGroup`) — never bare single-primitive spheres or boxes.
2. **PBR Materials, Procedural Textures, Normal & Roughness Maps:** Never use flat uniform materials. Use `createProceduralTexturePack()` (`map`, `normalMap`, `roughnessMap`, `displacementMap`, `alphaMap`) with `PMREMGenerator` + `RoomEnvironment` IBL so exposed chrome stays sharp (`0.14` roughness) while rust, wood grain, moss, bark, boulders, and desert sand read matte (`0.78-0.92`).
3. **Displacement Mapping & Instancing:** Carve real cliffs, rocky outcrops, and sand dunes via `createDisplacementTerrainMesh()` (`displacementMap` + recomputed normals) and repeat slats, boulders, or vegetation cleanly via `THREE.InstancedMesh` (`createSeededInstancedMesh`).
4. **Shadow Mapping & Ambient Occlusion (Anti-Float Grounding):** Enable `PCFSoftShadowMap` with tight directional shadow frustums (`castShadow = true`, `receiveShadow = true`) AND contact `N8AO` (`halfRes`, `aoSamples=8`) / crevice darkening so every vehicle wheel, boulder, and railing casts grounded shadows.
5. **Planar Reflection, Flow Maps & Water Caustics:** For pools, rivers, wet salt flats, or mirrors, use `createReflectiveWaterWithCaustics()` (`THREE.Reflector` planar mirror + flow-map UV advection + `createCausticFloorMaterial` animated underwater Voronoi caustics).
6. **Subsurface Scattering & Fresnel Rim Light:** Use `createSubsurfaceMaterial()` for backlit flags, canopy leaves, ferns, and fabric, and `createFresnelRimMaterial()` so silhouettes, spikes, and roll cages catch crisp edge rim light.
7. **Emissive Lighting, Procedural Fire, Volumetric Fog & Particles:** Render fire with `createProceduralFireMesh()` (domain-warped FBM blackbody HDR core -> Bloom, never flat orange cones), layer morning mist/valley haze via `THREE.FogExp2` + `createVolumetricShaftCone()` god-rays + `createParticleSystem()` sparks/dust/spray.
8. **Restrained Bloom & ACES Filmic Tone Mapping:** Configure `ACESFilmicToneMapping` + selective HDR `Bloom` / `UnrealBloomPass` (`threshold >= 0.88`) so ONLY emissive cores (lanterns, fire, sparks, neon) glow cleanly without washing out the frame.

## Color Discipline & Clarity (Never AI-Cluttered)
- Restrict 3D materials to a disciplined palette of **2-3 cohesive tones** (e.g., matte basalt `#141820`, brushed titanium `#DCE3EE`, plus ONE key accent; or desert ochre + burnt rust + slate steel). Never spray random rainbow lights.

## Explicit User Simplicity Override
- If the user prompt or editing style explicitly requests **simple / flat / minimal 3D** or excludes specific passes (e.g. "keep 3D simple", "no water shader", "skip particles", "no bloom", "clay matte look"), obey that instruction and toggle off those passes (`enableBloom: false`, skip water/particles/fog) while keeping clean geometry, shadows, and lighting.

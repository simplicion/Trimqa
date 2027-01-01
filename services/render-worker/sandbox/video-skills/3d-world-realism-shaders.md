---
slug: 3d-world-realism-shaders
name: Photoreal 3D Environments & Shaders (Jungle / Desert / Water / Fire)
category: 3d_cgi
isBase: false
tags: 3d, realism, displacement, caustics, subsurface, volumetric, fire, fractal-trees, alpha-mask, flow-map, planar-reflection, fresnel, roughness-map, normal-map, aces
---

# Photoreal 3D World & Shader Checklist (Anti-Plastic Realism)
Never prompt yourself with vague words like "make it realistic" — directly compose these concrete mechanisms from `/workspace/project/src/lib/threeStage.ts`:
1. **Displacement Mapping:** Call `createDisplacementTerrainMesh({ kind: "rock" | "sand" | "moss", heightScale, segments: 72 })` to carve real cliffs, ridges, and dunes.
2. **Fractal Trees, Triplanar Weathering & Alpha Masking Foliage:** Call `createFractalTreeGroup()` for recursive branching trunks + `alphaTest: 0.45` serrated leaves and `weatherMaterial(mat)` for UV-free 3D object-space dents, crevice darkening, roughness variation, and low-elevation dampness/moss.
3. **Procedural Texture Triplets & 3D Turbulence Volume:** Use `createProceduralTexturePack({ kind: "wood" | "moss" | "sand" | "rust_metal" | "rock" | "bark" })` or `createTileableNoise3DTexture(32)` for seamless FBM/Worley 3D volume shaders.
4. **Dispersion Ocean, Synced Wave Heave & Planar Reflection Water:** Use `createProceduralOcean()` + `sampleWaveSurface(x, z, t)` for deep swells, cellular foam & floating props, or `createReflectiveWaterWithCaustics()` (`THREE.Reflector` planar mirror + flow map) paired with `createCausticFloorMaterial()` on pools/riverbeds.
5. **Subsurface Scattering (SSS) & Fresnel Rim Light:** Use `createSubsurfaceMaterial()` on sunlit flags, awnings, and leaves, and `createFresnelRimMaterial()` on armor spikes, vehicles, and hero silhouettes.
6. **Atmospheric Sky, Height Haze, Looping Swarms & Filmic Finish:** Combine `createAtmosphericSkyAndHaze()` (`createHeightFogPass()`, lightning `setFlash()`), `createVolumetricShaftCone()`, `createLoopingParticleSwarm()`, `createProceduralFireMesh()`, HDR Bloom, and `createFilmicFinishPass()`.
7. **Grounded Soft Shadows & AO:** Fit directional `PCFSoftShadowMap` frustum tightly (`+-12`), calibrate `normalBias: 0.03`, and enable `N8AO` (`halfRes`, `aoSamples=8`) so vehicles/cabins never float.

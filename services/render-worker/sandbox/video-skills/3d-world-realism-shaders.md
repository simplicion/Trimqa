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
2. **Fractal Trees & Alpha Masking Foliage:** Call `createFractalTreeGroup()` for recursive branching trunks + `alphaTest: 0.45` serrated leaf/fern cutout cards that cast crisp canopy shadows.
3. **Procedural Texture Triplets (`map` + `normalMap` + `roughnessMap`):** Use `createProceduralTexturePack({ kind: "wood" | "moss" | "sand" | "rust_metal" | "rock" | "bark" })` so cracks read via Sobel tangent normals and chrome splits cleanly from oxidized rust.
4. **Planar Reflection + Flow Map Water + Underwater Caustics:** Use `createReflectiveWaterWithCaustics()` paired with `createCausticFloorMaterial()` on submerged rocks/riverbeds.
5. **Subsurface Scattering (SSS) & Fresnel Rim Light:** Use `createSubsurfaceMaterial()` on sunlit flags, awnings, and leaves, and `createFresnelRimMaterial()` on armor spikes, vehicles, and hero silhouettes.
6. **Volumetric Fog, God-Rays, Mist Particles & Blackbody Fire + Bloom:** Combine `THREE.FogExp2`, `createVolumetricShaftCone()`, `createParticleSystem()` (dust/mist/embers), `createProceduralFireMesh()` (HDR > 2.0 core), HDR Bloom, and `ACESFilmicToneMapping`.
7. **Grounded Soft Shadows & AO:** Fit directional `PCFSoftShadowMap` frustum tightly (`+-12`), calibrate `normalBias: 0.03`, and enable `N8AO` (`halfRes`, `aoSamples=8`) so vehicles/cabins never float.

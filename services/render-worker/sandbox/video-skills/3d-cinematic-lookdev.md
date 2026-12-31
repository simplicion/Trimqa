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
4. **HDRI Sky & PMREM Reflections:** Call `createProceduralHdriSky(renderer, scene, ...)` for an atmospheric equirectangular sky dome, golden sun corona, and real `PMREMGenerator` environment reflections.
5. **Soft Shadows:** Enable `PCFSoftShadowMap` (`2048x2048`, calibrated `normalBias: 0.025`) with tight directional shadow frustums tracking hero subjects.
6. **Particle Simulation:** Layer `createParticleSystem()` for rotor downwash air dust, tire dust motes, assembly sparkle glints, and ambient workshop sunbeams.
7. **Volumetric Lighting:** Add `createVolumetricShaftCone()` light rays angled from the key sun/window light across hero subjects plus subtle `THREE.FogExp2` depth haze.
8. **Motion Blur & Velocity Feedback:** Drive `createMotionBlurStreakGroup()` velocity streaks + translucent multi-layer radial wheel/propeller spin blur discs during high-RPM motion.
9. **Cinematic Color Grading & Bloom:** Enable `enableColorGrading: true` (`ACESFilmicToneMapping`, subtle warm/cool film split, filmic S-curve contrast, soft vignette) + restrained HDR `Bloom` (`threshold >= 0.88`).

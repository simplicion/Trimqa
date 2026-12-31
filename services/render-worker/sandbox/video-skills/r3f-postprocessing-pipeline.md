---
slug: r3f-postprocessing-pipeline
name: React Three Fiber, Drei & Postprocessing (N8AO / Bloom)
category: 3d_cgi
isBase: false
tags: r3f, drei, postprocessing, n8ao, ambient-occlusion, bloom, three-canvas
---

# React Three Fiber + Drei + Headless N8AO / Postprocessing
- You may either use `<ThreeCanvas>` from `@remotion/three` + `@react-three/fiber` + `@react-three/drei` + `@react-three/postprocessing`, OR direct `createStudioStage` in `threeStage.ts`.
- **Headless Chromium `swangle` Rule:** Keep `<N8AO quality="performance" aoSamples={8} denoiseSamples={2} halfRes aoRadius={0.6} intensity={1.6} />` and `<Bloom mipmapBlur luminanceThreshold={1.0} intensity={0.65} />` so SwiftShader CPU rasterization never stalls or drops depth.
- Ensure opaque world meshes keep `depthWrite={true}` so `N8AO` reads accurate corners and wheel wells.

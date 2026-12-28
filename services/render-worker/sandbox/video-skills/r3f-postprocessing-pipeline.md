# React Three Fiber, Drei & Postprocessing (N8AO / Bloom)

Declarative @react-three/fiber v8, @react-three/drei v9, @remotion/three <ThreeCanvas>, N8AO ambient occlusion, Bloom & ToneMapping tuned for headless swangle CPU rendering.

# React Three Fiber + Drei + Headless N8AO / Postprocessing
- You may either use `<ThreeCanvas>` from `@remotion/three` + `@react-three/fiber` + `@react-three/drei` + `@react-three/postprocessing`, OR direct `createStudioStage` in `threeStage.ts`.
- **Headless Chromium `swangle` Rule:** Keep `<N8AO quality="performance" aoSamples={8} denoiseSamples={2} halfRes aoRadius={0.6} intensity={1.6} />` and `<Bloom mipmapBlur luminanceThreshold={1.0} intensity={0.65} />` so SwiftShader CPU rasterization never stalls or drops depth.
- Ensure opaque world meshes keep `depthWrite={true}` so `N8AO` reads accurate corners and wheel wells.

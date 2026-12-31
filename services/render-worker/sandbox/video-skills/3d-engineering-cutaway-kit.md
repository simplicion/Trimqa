---
slug: 3d-engineering-cutaway-kit
name: Engineering 3D Cutaways, Flow Pipes & Rigged GLB Kit
category: 3d_cgi
isBase: false
tags: engineering, cutaway, pipe, flow-arrows, drop-in, glb, sailor, realstage, pbr
---

# Engineering 3D Cutaways, Flow Diagrams & Rigged GLB (`/workspace/project/src/lib/realStage.ts`)
- Import `createRealStage`, `createRealWater`, `createRealPost`, `createAnimatedPipe`, `createFlowArrows`, `computeDropInTransform`, and `loadGltfAsset` from `./lib/realStage` for build-it-up mechanical explainers, fluid/electrical cutaways, and infrastructure breakdowns.
- **Camera-to-Sun Azimuth Rule:** Call `stage.updateSunBehindCamera(target)` whenever the camera moves so the sunlit face of structures and machines always greets the viewer cleanly.
- **CC0 Assets (`/opt/3d-assets/`):** Bundled CC0 rigged humanoid `/opt/3d-assets/sailor.glb`, Poly Haven equirectangular sky & PBR maps (`/opt/3d-assets/textures/sky.jpg`, `bark_brown_02.jpg`, `wood_table_001.jpg`, `aerial_beach_01.jpg`), and MIT Three.js static loaders (`/opt/3d-assets/lib/`). Copy needed assets into `/workspace/project/public/` so `staticFile(...)` serves them cleanly.

# Blender 4.2 LTS Headless CGI & GLB Asset Baker

Use headless /usr/local/bin/blender --background --python to bake custom complex .glb meshes for Three.js or render Cycles hero stills under CPU limits.

# Blender 4.2 LTS Headless CGI (`/usr/local/bin/blender`)
- Run headless Python modeling scripts via `blender --background --python /tmp/build_asset.py`.
- **CPU NODE GUARDRAIL (NO GPU):** This container runs on CPU (no CUDA/OptiX). NEVER Cycles-render 1,800 frames for a 60s video (that takes hours!).
- **Recommended Fast Hybrid Pattern:** Use Blender Python (`bpy`) for complex Boolean architecture, beveled mechanical chassis, sculptures, or terrain `.glb` export (`bpy.ops.export_scene.gltf(...)`) -> load the resulting `.glb` straight into Three.js / `@react-three/drei` `useGLTF` for 30fps animated lighting, camera flythroughs, water, fire, and Bloom in ~2 minutes; OR render 1–3 high-resolution Cycles hero stills (`samples=32`, OpenImageDenoise ON) and animate parallax/2D callouts in Remotion.

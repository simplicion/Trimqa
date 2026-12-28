# Rapier 3D Deterministic Physics

Deterministic fixed-timestep WASM rigid-body collisions, gravity, domino cascades, boulders, and vehicle bounces via @dimforge/rapier3d-compat & @react-three/rapier.

# Deterministic Rapier 3D Physics (`/workspace/project/src/lib/rapierRig.ts`)
- Always use `bakeRapierTrajectory({ bodies, totalFrames, fps: 30, floorY })` from `./lib/rapierRig` (backed by `@dimforge/rapier3d-compat`) OR step fixed `1/60s` substeps deterministically keyed by Remotion `frame`.
- NEVER advance Rapier inside unseeded `useFrame(delta)` wall-clock loops — Remotion renders frames in parallel and scrubs timelines, so wall-clock delta breaks determinism.
- Pair rigid-body poses directly onto Three.js meshes (`position.set(...)`, `quaternion.set(...)`) inside `useLayoutEffect`.

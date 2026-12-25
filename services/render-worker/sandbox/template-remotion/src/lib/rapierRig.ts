import RAPIER from '@dimforge/rapier3d-compat';

export interface RigidBodySpec {
  id: string;
  shape: 'box' | 'sphere' | 'cylinder';
  /** Half-extents for box [hx, hy, hz], radius for sphere [r], [halfHeight, radius] for cylinder */
  size: number[];
  position: [number, number, number];
  rotation?: [number, number, number];
  dynamic?: boolean;
  mass?: number;
  restitution?: number;
  friction?: number;
  linearVelocity?: [number, number, number];
  angularVelocity?: [number, number, number];
}

export interface BakedBodyPose {
  position: [number, number, number];
  quaternion: [number, number, number, number];
}

export type BakedTrajectory = Array<Record<string, BakedBodyPose>>;

/**
 * Deterministically simulates a fixed-timestep Rapier 3D world and returns
 * per-frame poses indexed by Remotion `frame` (`0 .. totalFrames - 1`).
 * Guarantees identical visuals regardless of multi-worker Chromium frame seeking.
 */
export async function bakeRapierTrajectory(opts: {
  bodies: RigidBodySpec[];
  totalFrames: number;
  fps?: number;
  gravity?: [number, number, number];
  floorY?: number;
}): Promise<BakedTrajectory> {
  await RAPIER.init();
  const fps = opts.fps ?? 30;
  const substeps = Math.max(1, Math.round(60 / fps));
  const gx = opts.gravity?.[0] ?? 0;
  const gy = opts.gravity?.[1] ?? -9.81;
  const gz = opts.gravity?.[2] ?? 0;

  const world = new RAPIER.World({ x: gx, y: gy, z: gz });
  world.timestep = 1 / (fps * substeps);

  if (opts.floorY !== undefined) {
    const floorBody = world.createRigidBody(RAPIER.RigidBodyDesc.fixed().setTranslation(0, opts.floorY - 0.5, 0));
    world.createCollider(RAPIER.ColliderDesc.cuboid(250, 0.5, 250).setFriction(0.8).setRestitution(0.2), floorBody);
  }

  const handleMap = new Map<string, RAPIER.RigidBody>();

  for (const spec of opts.bodies) {
    const desc = (spec.dynamic !== false ? RAPIER.RigidBodyDesc.dynamic() : RAPIER.RigidBodyDesc.fixed())
      .setTranslation(spec.position[0], spec.position[1], spec.position[2]);

    if (spec.linearVelocity) {
      desc.setLinvel(spec.linearVelocity[0], spec.linearVelocity[1], spec.linearVelocity[2]);
    }
    if (spec.angularVelocity) {
      desc.setAngvel({ x: spec.angularVelocity[0], y: spec.angularVelocity[1], z: spec.angularVelocity[2] });
    }

    const rb = world.createRigidBody(desc);

    let colDesc: RAPIER.ColliderDesc;
    if (spec.shape === 'sphere') {
      colDesc = RAPIER.ColliderDesc.ball(spec.size[0] ?? 0.5);
    } else if (spec.shape === 'cylinder') {
      colDesc = RAPIER.ColliderDesc.cylinder(spec.size[0] ?? 0.5, spec.size[1] ?? 0.35);
    } else {
      colDesc = RAPIER.ColliderDesc.cuboid(spec.size[0] ?? 0.5, spec.size[1] ?? 0.5, spec.size[2] ?? 0.5);
    }
    if (spec.mass !== undefined) colDesc.setMass(spec.mass);
    if (spec.restitution !== undefined) colDesc.setRestitution(spec.restitution);
    if (spec.friction !== undefined) colDesc.setFriction(spec.friction);
    world.createCollider(colDesc, rb);
    handleMap.set(spec.id, rb);
  }

  const frames: BakedTrajectory = [];
  for (let f = 0; f < opts.totalFrames; f++) {
    const snapshot: Record<string, BakedBodyPose> = {};
    for (const [id, rb] of handleMap.entries()) {
      const t = rb.translation();
      const r = rb.rotation();
      snapshot[id] = {
        position: [t.x, t.y, t.z],
        quaternion: [r.x, r.y, r.z, r.w],
      };
    }
    frames.push(snapshot);
    for (let s = 0; s < substeps; s++) {
      world.step();
    }
  }

  world.free();
  return frames;
}

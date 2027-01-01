import test from 'node:test';
import assert from 'node:assert/strict';
import * as THREE from '../sandbox/template-remotion/node_modules/three';
import {
  hash32,
  fbm3D,
  createSplineCurve,
  createTileableNoise3DTexture,
  buildDispersionWaveSpectrum,
  createProceduralOcean,
  weatherMaterial,
  createLoopingParticleSwarm,
  createFilmicFinishPass,
} from '../sandbox/template-remotion/src/lib/threeCinematicFx';

test('hash32 and fbm3D are purely deterministic across invocations', () => {
  assert.equal(hash32(42, 7), hash32(42, 7));
  assert.notEqual(hash32(42, 7), hash32(43, 7));
  assert.ok(hash32(999, 1) >= 0 && hash32(999, 1) < 1);

  const n1 = fbm3D(1.25, -0.4, 3.1, 17);
  const n2 = fbm3D(1.25, -0.4, 3.1, 17);
  assert.equal(n1, n2);
  assert.ok(n1 >= -1 && n1 <= 1);
});

test('createSplineCurve supports scalar & Vec3 paths and seamless closed loops', () => {
  const scalarLoop = createSplineCurve<number>(
    [
      { time: 0, value: 0 },
      { time: 2, value: 10 },
      { time: 4, value: 0 },
    ],
    4
  );
  assert.ok(Math.abs(scalarLoop(0) - scalarLoop(4)) < 1e-6);
  assert.ok(Math.abs(scalarLoop(0.5) - scalarLoop(4.5)) < 1e-6);
  assert.ok(scalarLoop(2) > 9.9);

  const camLoop = createSplineCurve<[number, number, number]>(
    [
      { time: 0, value: [0, 1, 5] },
      { time: 4, value: [5, 2, 0] },
      { time: 8, value: [0, 1, 5] },
    ],
    8
  );
  const pStart = camLoop(0);
  const pEnd = camLoop(8);
  assert.ok(pStart instanceof THREE.Vector3);
  assert.ok(pStart.distanceTo(pEnd) < 1e-6);
});

test('createTileableNoise3DTexture builds valid RGBA Data3DTexture', () => {
  const tex = createTileableNoise3DTexture(16, 5);
  assert.ok(tex instanceof THREE.Data3DTexture);
  assert.equal(tex.image.width, 16);
  assert.equal(tex.image.height, 16);
  assert.equal(tex.image.depth, 16);
  assert.equal((tex.image.data as Uint8Array).length, 16 * 16 * 16 * 4);
  assert.equal(tex.wrapS, THREE.RepeatWrapping);
  assert.equal(tex.wrapR, THREE.RepeatWrapping);
  tex.dispose();
});

test('createProceduralOcean locks dispersion harmonics strictly to loopDurationSec and syncs CPU wave sampling', () => {
  const loopSec = 8;
  const terms = buildDispersionWaveSpectrum({ loopDurationSec: loopSec, waveCount: 16 });
  assert.equal(terms.length, 16);
  for (const w of terms) {
    const cycles = (w.omega * loopSec) / (Math.PI * 2);
    assert.ok(Math.abs(cycles - Math.round(cycles)) < 1e-6, `wave cycles=${cycles} not integer-locked`);
  }

  const ocean = createProceduralOcean({ loopDurationSec: loopSec, waveCount: 12, segmentsX: 16, segmentsZ: 16 });
  const s0 = ocean.sampleWaveSurface(2.5, -1.75, 0);
  const sEnd = ocean.sampleWaveSurface(2.5, -1.75, loopSec);
  assert.ok(s0.position.distanceTo(sEnd.position) < 1e-5);
  assert.ok(s0.normal.distanceTo(sEnd.normal) < 1e-5);
  assert.ok(Math.abs(s0.normal.length() - 1) < 1e-5);
  ocean.update(3.2);
  ocean.mesh.geometry.dispose();
  ocean.material.dispose();
});

test('weatherMaterial, createLoopingParticleSwarm & createFilmicFinishPass construct cleanly', () => {
  const mat = weatherMaterial(new THREE.MeshStandardMaterial({ color: 0x808080 }), {
    scale: 1.5,
    bumpStrength: 0.3,
    wetHeightY: 0.2,
  });
  assert.ok(mat.customProgramCacheKey().includes('trimqa_weather_1.500'));
  assert.equal(typeof mat.onBeforeCompile, 'function');
  mat.dispose();

  const swarm = createLoopingParticleSwarm({ count: 64, kind: 'rain', loopDurationSec: 6 });
  swarm.update(2.5);
  assert.ok(swarm.mesh instanceof THREE.Mesh);
  swarm.mesh.geometry.dispose();
  (swarm.mesh.material as THREE.Material).dispose();

  const filmic = createFilmicFinishPass({ contrast: 1.2, grainStrength: 0.02 });
  filmic.setFrame(45);
  assert.equal(filmic.pass.uniforms.uFrameSeed.value, 45);
  filmic.pass.dispose();
});

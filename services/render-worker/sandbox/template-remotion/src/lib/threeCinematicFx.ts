import * as THREE from 'three';
import { RoomEnvironment } from 'three/examples/jsm/environments/RoomEnvironment.js';
import { ShaderPass } from 'three/examples/jsm/postprocessing/ShaderPass.js';

/**
 * Deterministic 32-bit integer hash returning [0, 1). Identical across runs and frames.
 */
export function hash32(n: number, salt = 0): number {
  let h = (Math.imul(n | 0, 0x27d4eb2d) ^ Math.imul((salt | 0) + 1, 0x85ebca6b)) | 0;
  h = Math.imul(h ^ (h >>> 15), 0xc2b2ae35);
  h = Math.imul(h ^ (h >>> 13), 0x165667b1);
  return ((h ^ (h >>> 16)) >>> 0) / 4294967296;
}

function latticeHash(ix: number, iy: number, iz: number, salt: number): number {
  const n = Math.imul(ix, 374761393) ^ Math.imul(iy, 668265263) ^ Math.imul(iz, 2147483647);
  return hash32(n, salt);
}

/**
 * Deterministic 3D smooth gradient noise in approximately [-1, 1] for terrain, rocks, and procedural motion.
 */
export function fbm3D(x: number, y: number, z: number, seed = 0, octaves = 3): number {
  let total = 0;
  let amp = 0.58;
  let freq = 1;
  for (let oct = 0; oct < octaves; oct++) {
    const px = x * freq;
    const py = y * freq;
    const pz = z * freq;
    const ix = Math.floor(px);
    const iy = Math.floor(py);
    const iz = Math.floor(pz);
    const fx = px - ix;
    const fy = py - iy;
    const fz = pz - iz;
    const ux = fx * fx * fx * (fx * (fx * 6 - 15) + 10);
    const uy = fy * fy * fy * (fy * (fy * 6 - 15) + 10);
    const uz = fz * fz * fz * (fz * (fz * 6 - 15) + 10);

    let octSum = 0;
    for (let i = 0; i < 8; i++) {
      const dx = i & 1;
      const dy = (i >> 1) & 1;
      const dz = (i >> 2) & 1;
      const wx = dx ? ux : 1 - ux;
      const wy = dy ? uy : 1 - uy;
      const wz = dz ? uz : 1 - uz;
      const gTheta = latticeHash(ix + dx, iy + dy, iz + dz, seed + oct * 31 + 1) * Math.PI * 2;
      const gZ = latticeHash(ix + dx, iy + dy, iz + dz, seed + oct * 31 + 7) * 2 - 1;
      const gR = Math.sqrt(Math.max(0, 1 - gZ * gZ));
      const dot = Math.cos(gTheta) * gR * (fx - dx) + gZ * (fy - dy) + Math.sin(gTheta) * gR * (fz - dz);
      octSum += wx * wy * wz * dot;
    }
    total += amp * octSum * 1.45;
    amp *= 0.5;
    freq *= 2.03;
  }
  return Math.max(-1, Math.min(1, total));
}

export interface SplineKeyframe<T extends number | [number, number, number] | number[]> {
  time: number;
  value: T;
}

/**
 * Smooth cubic Hermite spline evaluator across arbitrary keyframes.
 * Pass `loopDuration > 0` for C1-continuous closed loops where end velocity matches t = 0 cleanly.
 */
export function createSplineCurve<T extends number | [number, number, number] | number[]>(
  keyframes: SplineKeyframe<T>[],
  loopDuration = 0
): (timeSec: number) => T extends number ? number : T extends [number, number, number] ? THREE.Vector3 : number[] {
  if (keyframes.length === 0) {
    throw new Error('createSplineCurve requires at least 1 keyframe');
  }
  const sorted = [...keyframes].sort((a, b) => a.time - b.time);
  const n = sorted.length;
  const firstVal = sorted[0].value;
  const isScalar = typeof firstVal === 'number';
  const isVec3 = !isScalar && Array.isArray(firstVal) && firstVal.length === 3;
  const rawList: Array<[number, number[]]> = sorted.map((k) => [
    k.time,
    typeof k.value === 'number' ? [k.value] : [...(k.value as number[])],
  ]);
  const dims = rawList[0][1].length;

  const getKey = (idx: number): [number, number[]] => {
    if (loopDuration <= 0) {
      return rawList[Math.max(0, Math.min(n - 1, idx))];
    }
    const wraps = Math.floor(idx / n);
    const wrappedIdx = ((idx % n) + n) % n;
    return [rawList[wrappedIdx][0] + wraps * loopDuration, rawList[wrappedIdx][1]];
  };

  const getSlope = (idx: number, dim: number): number => {
    const [tPrev, vPrev] = getKey(idx - 1);
    const [tNext, vNext] = getKey(idx + 1);
    const span = tNext - tPrev;
    return span > 1e-6 ? (vNext[dim] - vPrev[dim]) / span : 0;
  };

  return ((timeSec: number) => {
    let t = timeSec;
    if (loopDuration > 0) {
      const origin = rawList[0][0];
      t = origin + ((((t - origin) % loopDuration) + loopDuration) % loopDuration);
    }
    let seg = 0;
    const maxSeg = loopDuration > 0 ? n - 1 : n - 2;
    while (seg < maxSeg && t > getKey(seg + 1)[0]) seg++;

    const [t0, a] = getKey(seg);
    const [t1, b] = getKey(seg + 1);
    const h = Math.max(1e-6, t1 - t0);
    const u = Math.max(0, Math.min(1, (t - t0) / h));
    const u2 = u * u;
    const u3 = u2 * u;

    const out = new Array<number>(dims);
    for (let d = 0; d < dims; d++) {
      const m0 = getSlope(seg, d);
      const m1 = getSlope(seg + 1, d);
      out[d] =
        a[d] * (2 * u3 - 3 * u2 + 1) +
        b[d] * (3 * u2 - 2 * u3) +
        h * (m0 * (u3 - 2 * u2 + u) + m1 * (u3 - u2));
    }

    if (isScalar) return out[0];
    if (isVec3) return new THREE.Vector3(out[0], out[1], out[2]);
    return out;
  }) as any;
}

/**
 * Inspects a WebGLRenderer context and recommends safe quality defaults so CPU SwiftShader
 * workers never stall or time out on multi-pass accumulation.
 */
export function recommendRenderQuality(renderer: THREE.WebGLRenderer): {
  rendererString: string;
  isSoftwareRenderer: boolean;
  recommendedSubSamples: number;
  shadowMapSize: number;
  aoSamples: number;
} {
  let rendererString = '';
  try {
    const gl = renderer.getContext();
    const ext = gl.getExtension('WEBGL_debug_renderer_info');
    if (ext) {
      rendererString = String(gl.getParameter(ext.UNMASKED_RENDERER_WEBGL) || '');
    }
  } catch {
    rendererString = '';
  }
  const isSoftware = /swiftshader|llvmpipe|software|swangle/i.test(rendererString) || rendererString === '';
  return {
    rendererString,
    isSoftwareRenderer: isSoftware,
    recommendedSubSamples: isSoftware ? 1 : 4,
    shadowMapSize: isSoftware ? 1024 : 2048,
    aoSamples: isSoftware ? 8 : 16,
  };
}

/**
 * Generates a compact, seamless 3D tileable Data3DTexture (R=gradient FBM, G=coarse Worley, B=fine Worley, A=soft noise).
 * CPU-baked once at startup so SwiftShader scenes get zero-stall 3D turbulence/cloud/weathering lookups.
 */
export function createTileableNoise3DTexture(size = 32, seed = 11): THREE.Data3DTexture {
  const N = Math.max(8, Math.min(64, Math.floor(size)));
  const data = new Uint8Array(N * N * N * 4);

  const periodicValue = (fx: number, fy: number, fz: number, period: number, salt: number): number => {
    const px = fx * period;
    const py = fy * period;
    const pz = fz * period;
    const ix = Math.floor(px);
    const iy = Math.floor(py);
    const iz = Math.floor(pz);
    const ux = px - ix;
    const uy = py - iy;
    const uz = pz - iz;
    const sx = ux * ux * (3 - 2 * ux);
    const sy = uy * uy * (3 - 2 * uy);
    const sz = uz * uz * (3 - 2 * uz);
    let acc = 0;
    for (let i = 0; i < 8; i++) {
      const ox = i & 1;
      const oy = (i >> 1) & 1;
      const oz = (i >> 2) & 1;
      const wx = ox ? sx : 1 - sx;
      const wy = oy ? sy : 1 - sy;
      const wz = oz ? sz : 1 - sz;
      const gx = ((ix + ox) % period + period) % period;
      const gy = ((iy + oy) % period + period) % period;
      const gz = ((iz + oz) % period + period) % period;
      acc += wx * wy * wz * latticeHash(gx, gy, gz, salt);
    }
    return acc;
  };

  const periodicWorley = (fx: number, fy: number, fz: number, cells: number, salt: number): number => {
    const px = fx * cells;
    const py = fy * cells;
    const pz = fz * cells;
    const ix = Math.floor(px);
    const iy = Math.floor(py);
    const iz = Math.floor(pz);
    const ux = px - ix;
    const uy = py - iy;
    const uz = pz - iz;
    let minD2 = 9.0;
    for (let dz = -1; dz <= 1; dz++) {
      for (let dy = -1; dy <= 1; dy++) {
        for (let dx = -1; dx <= 1; dx++) {
          const cx = ((ix + dx) % cells + cells) % cells;
          const cy = ((iy + dy) % cells + cells) % cells;
          const cz = ((iz + dz) % cells + cells) % cells;
          const jx = dx + latticeHash(cx, cy, cz, salt) - ux;
          const jy = dy + latticeHash(cx, cy, cz, salt + 13) - uy;
          const jz = dz + latticeHash(cx, cy, cz, salt + 29) - uz;
          const d2 = jx * jx + jy * jy + jz * jz;
          if (d2 < minD2) minD2 = d2;
        }
      }
    }
    return Math.max(0, 1 - Math.sqrt(minD2));
  };

  let idx = 0;
  for (let z = 0; z < N; z++) {
    const fz = (z + 0.5) / N;
    for (let y = 0; y < N; y++) {
      const fy = (y + 0.5) / N;
      for (let x = 0; x < N; x++) {
        const fx = (x + 0.5) / N;
        const fbmVal =
          0.54 * periodicValue(fx, fy, fz, 4, seed) +
          0.28 * periodicValue(fx, fy, fz, 8, seed + 101) +
          0.18 * periodicValue(fx, fy, fz, 16, seed + 203);
        const worleyCoarse =
          0.65 * periodicWorley(fx, fy, fz, 4, seed + 307) +
          0.35 * periodicWorley(fx, fy, fz, 8, seed + 409);
        const worleyFine =
          0.6 * periodicWorley(fx, fy, fz, 8, seed + 509) +
          0.4 * periodicWorley(fx, fy, fz, 16, seed + 613);
        const soft = periodicValue(fx, fy, fz, 6, seed + 719);

        data[idx++] = Math.round(Math.max(0, Math.min(1, fbmVal)) * 255);
        data[idx++] = Math.round(Math.max(0, Math.min(1, worleyCoarse)) * 255);
        data[idx++] = Math.round(Math.max(0, Math.min(1, worleyFine)) * 255);
        data[idx++] = Math.round(Math.max(0, Math.min(1, soft)) * 255);
      }
    }
  }

  const tex = new THREE.Data3DTexture(data, N, N, N);
  tex.format = THREE.RGBAFormat;
  tex.type = THREE.UnsignedByteType;
  tex.minFilter = THREE.LinearFilter;
  tex.magFilter = THREE.LinearFilter;
  tex.wrapS = THREE.RepeatWrapping;
  tex.wrapT = THREE.RepeatWrapping;
  tex.wrapR = THREE.RepeatWrapping;
  tex.unpackAlignment = 1;
  tex.needsUpdate = true;
  return tex;
}

export interface OceanWaveTerm {
  kx: number;
  kz: number;
  omega: number;
  k: number;
  phase: number;
  amplitude: number;
}

export interface ProceduralOceanOptions {
  width?: number;
  depth?: number;
  segmentsX?: number;
  segmentsZ?: number;
  y?: number;
  loopDurationSec?: number;
  waveCount?: number;
  longestWavelength?: number;
  steepness?: number;
  sharpness?: number;
  windAngleRad?: number;
  directionalSpread?: number;
  swells?: Array<{ wavelength: number; height: number; directionRad: number }>;
  deepColor?: number;
  absorption?: [number, number, number];
  subsurfaceColor?: number;
  skyHorizonColor?: number;
  sunDirection?: [number, number, number];
  sunRadiance?: [number, number, number];
  foamLevel?: number;
  seed?: number;
  maxFadeRadius?: number;
}

export function buildDispersionWaveSpectrum(opts: ProceduralOceanOptions = {}): OceanWaveTerm[] {
  const loop = Math.max(1, opts.loopDurationSec ?? 8);
  const count = Math.max(8, Math.min(48, Math.floor(opts.waveCount ?? 24)));
  const longest = Math.max(2, opts.longestWavelength ?? 22);
  const steep = opts.steepness ?? 0.036;
  const wind = opts.windAngleRad ?? 0;
  const spread = opts.directionalSpread ?? 1.05;
  const seed = opts.seed ?? 17;
  const g = 9.81;

  const minHarmonic = Math.max(1, Math.round(loop * Math.sqrt(g / (2 * Math.PI * longest))));
  const maxHarmonic = Math.max(minHarmonic + 6, Math.round(minHarmonic * 18));
  const terms: OceanWaveTerm[] = [];

  for (let i = 0; i < count; i++) {
    const frac = (i + 0.65 * hash32(i, seed)) / count;
    const harmonic = Math.max(1, Math.round(minHarmonic * Math.pow(maxHarmonic / minHarmonic, frac)));
    const omega = (2 * Math.PI * harmonic) / loop;
    const k = (omega * omega) / g;
    const angle = wind + spread * (hash32(i, seed + 3) + hash32(i, seed + 5) - 1);
    const amp = (steep / k) * (0.45 + hash32(i, seed + 7));
    terms.push({
      kx: Math.cos(angle) * k,
      kz: Math.sin(angle) * k,
      omega,
      k,
      phase: hash32(i, seed + 11) * Math.PI * 2,
      amplitude: amp,
    });
  }

  for (let i = 0; i < (opts.swells?.length ?? 0); i++) {
    const s = opts.swells![i];
    const k = (2 * Math.PI) / Math.max(1, s.wavelength);
    const naturalFreq = Math.sqrt(g * k) / (Math.PI * 2);
    const harmonic = Math.max(1, Math.round(loop * naturalFreq));
    const omega = (2 * Math.PI * harmonic) / loop;
    terms.push({
      kx: Math.cos(s.directionRad) * k,
      kz: Math.sin(s.directionRad) * k,
      omega,
      k,
      phase: hash32(i, seed + 97) * Math.PI * 2,
      amplitude: s.height * 0.5,
    });
  }

  terms.sort((a, b) => a.k - b.k);
  return terms;
}

/**
 * Loop-locked dispersion Gerstner ocean with synced CPU/GPU displacement, Beer-Lambert depth absorption,
 * Schlick Fresnel, GGX sun highlights, multi-scale cellular crest foam, and radial mist horizon blending.
 */
export function createProceduralOcean(opts: ProceduralOceanOptions = {}) {
  const waves = buildDispersionWaveSpectrum(opts);
  const sharpness = opts.sharpness ?? 0.72;
  const maxFade = opts.maxFadeRadius ?? Math.min(opts.width ?? 140, opts.depth ?? 140) * 0.48;
  const sunDir = new THREE.Vector3(...(opts.sunDirection ?? [-0.7, 0.24, -0.66])).normalize();
  const many = waves.length;

  const geo = new THREE.PlaneGeometry(
    opts.width ?? 140,
    opts.depth ?? 140,
    opts.segmentsX ?? 128,
    opts.segmentsZ ?? 128
  );
  geo.rotateX(-Math.PI / 2);

  const uniforms = {
    uTime: { value: 0 },
    uWave: { value: waves.map((w) => new THREE.Vector4(w.kx, w.kz, w.omega, w.phase)) },
    uAmp: { value: waves.map((w) => w.amplitude) },
    uSharp: { value: sharpness },
    uSun: { value: sunDir },
    uSunRad: { value: new THREE.Vector3(...(opts.sunRadiance ?? [4.8, 3.3, 1.9])) },
    uDeep: { value: new THREE.Color(opts.deepColor ?? 0x041824) },
    uClear: { value: new THREE.Vector3(...(opts.absorption ?? [0.34, 0.085, 0.065])) },
    uSubsurface: { value: new THREE.Color(opts.subsurfaceColor ?? 0x0e6c64) },
    uHorizon: { value: new THREE.Color(opts.skyHorizonColor ?? 0x7a9bb8) },
    uFoamLevel: { value: opts.foamLevel ?? 0.26 },
    uFadeRadius: { value: maxFade },
  };

  const mat = new THREE.ShaderMaterial({
    uniforms,
    transparent: true,
    vertexShader: `
      uniform float uTime;
      uniform float uSharp;
      uniform vec4 uWave[${many}];
      uniform float uAmp[${many}];
      varying vec3 vWorldPos;
      varying float vFold;
      varying float vCrest;
      varying vec2 vSurfXZ;

      void main() {
        vec3 base = (modelMatrix * vec4(position, 1.0)).xyz;
        vSurfXZ = base.xz;
        vec3 disp = vec3(0.0);
        float fold = 0.0;
        for (int i = 0; i < ${many}; i++) {
          vec4 w = uWave[i];
          float k = length(w.xy);
          float phase = dot(w.xy, base.xz) - w.z * uTime + w.w;
          float c = cos(phase);
          float s = sin(phase);
          float a = uAmp[i];
          disp.x += (w.x / k) * c * a * uSharp;
          disp.z += (w.y / k) * c * a * uSharp;
          disp.y += s * a;
          fold += k * a * s * uSharp;
        }
        vWorldPos = base + disp;
        vFold = clamp(fold, -0.8, 1.2);
        vCrest = disp.y;
        gl_Position = projectionMatrix * viewMatrix * vec4(vWorldPos, 1.0);
      }
    `,
    fragmentShader: `
      uniform float uTime;
      uniform float uSharp;
      uniform vec4 uWave[${many}];
      uniform float uAmp[${many}];
      uniform vec3 uSun;
      uniform vec3 uSunRad;
      uniform vec3 uDeep;
      uniform vec3 uClear;
      uniform vec3 uSubsurface;
      uniform vec3 uHorizon;
      uniform float uFoamLevel;
      uniform float uFadeRadius;
      varying vec3 vWorldPos;
      varying float vFold;
      varying float vCrest;
      varying vec2 vSurfXZ;

      float hash21(vec2 p) {
        p = fract(p * vec2(123.34, 456.21));
        p += dot(p, p + 45.32);
        return fract(p.x * p.y);
      }

      float cellFoam(vec2 p, float openThr) {
        vec2 i = floor(p);
        vec2 f = fract(p);
        float dMin = 8.0;
        for (int y = -1; y <= 1; y++) {
          for (int x = -1; x <= 1; x++) {
            vec2 g = vec2(float(x), float(y));
            vec2 o = vec2(hash21(i + g), hash21(i + g + 19.7));
            vec2 d = g + 0.12 + 0.76 * o - f;
            dMin = min(dMin, dot(d, d));
          }
        }
        return smoothstep(openThr - 0.12, openThr + 0.18, sqrt(dMin));
      }

      void main() {
        vec3 V = normalize(cameraPosition - vWorldPos);
        float dist = length(cameraPosition - vWorldPos);

        // Analytical multi-wave surface slope + sub-pixel roughness
        vec2 slope = vec2(0.0);
        float microRough = 0.018;
        for (int i = 0; i < ${many}; i++) {
          vec4 w = uWave[i];
          float k = length(w.xy);
          float detailAtten = 1.0 - smoothstep(18.0, 95.0, dist * k * 0.12);
          float phase = dot(w.xy, vSurfXZ) - w.z * uTime + w.w;
          float c = cos(phase);
          slope += w.xy * uAmp[i] * c * detailAtten;
          float ks = k * uAmp[i];
          microRough += 0.5 * ks * ks * (1.0 - detailAtten * detailAtten);
        }
        vec3 N = normalize(vec3(-slope.x / max(0.35, 1.0 - vFold), 1.0, -slope.y / max(0.35, 1.0 - vFold)));
        float nv = max(dot(N, V), 0.03);

        // Beer-Lambert volumetric underwater scatter + crest subsurface transmission
        float opticalDepth = clamp(2.8 - vCrest * 1.4, 0.25, 6.0);
        vec3 beer = uSunRad * exp(-uClear * opticalDepth);
        float forward = pow(max(dot(refract(-V, N, 0.72), uSun), 0.0), 5.0);
        vec3 waterInside = uDeep * (0.55 + 0.45 * max(N.y, 0.0)) + uSubsurface * beer * (0.08 + 0.35 * forward * smoothstep(-0.1, 0.65, vFold));

        // Sky reflection + Schlick Fresnel
        vec3 R = reflect(-V, N);
        R.y = abs(R.y) + 0.015;
        R = normalize(R);
        vec3 skyRef = mix(uHorizon, uHorizon * vec3(0.42, 0.58, 0.85), smoothstep(0.0, 0.55, R.y));
        float F = 0.02 + 0.98 * pow(1.0 - nv, 5.0) / (1.0 + 7.5 * sqrt(microRough));

        // GGX microfacet sun specular sparkle
        vec3 H = normalize(V + uSun);
        float a2 = clamp(0.0022 + 1.8 * microRough, 0.002, 0.55);
        float nh = max(dot(N, H), 0.0);
        float denom = nh * nh * (a2 - 1.0) + 1.0;
        float D = a2 / (3.14159265 * denom * denom);
        float Fh = 0.02 + 0.98 * pow(1.0 - max(dot(V, H), 0.0), 5.0);
        vec3 ggxSpec = min(uSunRad * D * Fh * 0.22 * smoothstep(-0.04, 0.12, dot(N, uSun)), vec3(18.0));

        vec3 col = mix(waterInside, skyRef, F) + ggxSpec;

        // Multi-scale cellular crest foam
        float foamEnergy = clamp(uFoamLevel * 0.75 + smoothstep(0.28, 0.78, vFold) * 0.85, 0.0, 1.0);
        float foamMask = cellFoam(vSurfXZ * 1.1, 0.92 - foamEnergy * 0.62) * mix(0.65, cellFoam(vSurfXZ * 3.7 + 4.2, 0.78 - foamEnergy * 0.45), smoothstep(55.0, 8.0, dist));
        float whiteCap = foamMask * smoothstep(0.18, 0.62, foamEnergy);
        vec3 foamLit = vec3(0.88, 0.92, 0.95) * (0.35 + 0.65 * clamp(dot(N, uSun) * 0.6 + 0.4, 0.0, 1.0));
        col = mix(col, foamLit, clamp(whiteCap, 0.0, 0.92));

        // Distance fade smoothly into sky horizon
        float edgeFade = 1.0 - smoothstep(uFadeRadius * 0.68, uFadeRadius, length(vWorldPos.xz));
        gl_FragColor = vec4(col, edgeFade);
      }
    `,
  });

  const mesh = new THREE.Mesh(geo, mat);
  mesh.position.y = opts.y ?? 0;

  /** CPU wave displacement matching vertex shader so boats, buoys & rafts ride waves accurately. */
  const sampleWaveDisplacement = (x: number, z: number, timeSec: number, minWavelength = 0.35): THREE.Vector3 => {
    const out = new THREE.Vector3();
    for (const w of waves) {
      if ((Math.PI * 2) / w.k < minWavelength) break;
      const phase = w.kx * x + w.kz * z - w.omega * timeSec + w.phase;
      const c = Math.cos(phase);
      const s = Math.sin(phase);
      out.x += (w.kx / w.k) * c * w.amplitude * sharpness;
      out.z += (w.kz / w.k) * c * w.amplitude * sharpness;
      out.y += s * w.amplitude;
    }
    return out;
  };

  /** Returns both displaced world surface point and analytical wave normal for pitch/roll floating objects. */
  const sampleWaveSurface = (
    x: number,
    z: number,
    timeSec: number,
    minWavelength = 0.6
  ): { position: THREE.Vector3; normal: THREE.Vector3 } => {
    const disp = sampleWaveDisplacement(x, z, timeSec, minWavelength);
    let sx = 0;
    let sz = 0;
    let fold = 0;
    for (const w of waves) {
      if ((Math.PI * 2) / w.k < minWavelength) break;
      const phase = w.kx * x + w.kz * z - w.omega * timeSec + w.phase;
      const c = Math.cos(phase);
      const s = Math.sin(phase);
      sx += w.kx * w.amplitude * c;
      sz += w.kz * w.amplitude * c;
      fold += w.k * w.amplitude * s * sharpness;
    }
    const denom = Math.max(0.4, 1 - fold);
    const normal = new THREE.Vector3(-sx / denom, 1, -sz / denom).normalize();
    return {
      position: new THREE.Vector3(x + disp.x, (opts.y ?? 0) + disp.y, z + disp.z),
      normal,
    };
  };

  return {
    mesh,
    material: mat,
    waves,
    sampleWaveDisplacement,
    sampleWaveSurface,
    update: (timeSec: number) => {
      uniforms.uTime.value = timeSec;
    },
  };
}

export interface AtmosphericSkyOptions {
  sunDirection?: [number, number, number];
  zenithColor?: number;
  horizonColor?: number;
  glowColor?: number;
  groundColor?: number;
  radius?: number;
  starIntensity?: number;
  cloudCover?: number;
  flashSkyColor?: number;
  addDome?: boolean;
}

/**
 * Creates a procedural atmospheric equirectangular dome with optional cloud cover, stars,
 * Henyey-Greenstein sun scatter, PMREM environment reflections, and deterministic lightning/fire flash blending.
 */
export function createAtmosphericSkyAndHaze(
  renderer: THREE.WebGLRenderer,
  scene: THREE.Scene,
  opts: AtmosphericSkyOptions = {}
) {
  const sun = new THREE.Vector3(...(opts.sunDirection ?? [-0.7, 0.25, -0.66])).normalize();
  const uniforms = {
    uSun: { value: sun },
    uZenith: { value: new THREE.Color(opts.zenithColor ?? 0x0b1f3f) },
    uHorizon: { value: new THREE.Color(opts.horizonColor ?? 0x9b5d3b) },
    uGlow: { value: new THREE.Color(opts.glowColor ?? 0xffb366) },
    uGround: { value: new THREE.Color(opts.groundColor ?? 0x0b111a) },
    uStars: { value: opts.starIntensity ?? 0.25 },
    uCloudCover: { value: opts.cloudCover ?? 0.48 },
    uFlash: { value: 0 },
    uFlashColor: { value: new THREE.Color(opts.flashSkyColor ?? 0xbcd8ff) },
    uTime: { value: 0 },
  };

  const skyMat = new THREE.ShaderMaterial({
    uniforms,
    side: THREE.BackSide,
    depthWrite: false,
    vertexShader: `
      varying vec3 vDir;
      void main() {
        vDir = normalize(position);
        gl_Position = projectionMatrix * modelViewMatrix * vec4(position, 1.0);
      }
    `,
    fragmentShader: `
      uniform vec3 uSun;
      uniform vec3 uZenith;
      uniform vec3 uHorizon;
      uniform vec3 uGlow;
      uniform vec3 uGround;
      uniform vec3 uFlashColor;
      uniform float uStars;
      uniform float uCloudCover;
      uniform float uFlash;
      uniform float uTime;
      varying vec3 vDir;

      float hash31(vec3 p) {
        p = fract(p * 0.1031);
        p += dot(p, p.yzx + 33.33);
        return fract((p.x + p.y) * p.z);
      }

      float valueNoise(vec2 p) {
        vec2 i = floor(p);
        vec2 f = fract(p);
        vec2 u = f * f * (3.0 - 2.0 * f);
        float a = hash31(vec3(i, 1.0));
        float b = hash31(vec3(i + vec2(1.0, 0.0), 1.0));
        float c = hash31(vec3(i + vec2(0.0, 1.0), 1.0));
        float d = hash31(vec3(i + vec2(1.0, 1.0), 1.0));
        return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
      }

      float fbm(vec2 p) {
        return 0.54 * valueNoise(p) + 0.28 * valueNoise(p * 2.1 + 3.4) + 0.18 * valueNoise(p * 4.3 + 7.1);
      }

      // Henyey-Greenstein forward scattering phase
      float hgPhase(float cosTheta, float g) {
        float g2 = g * g;
        return (1.0 - g2) / max(0.05, pow(1.0 + g2 - 2.0 * g * cosTheta, 1.5)) * 0.08;
      }

      void main() {
        vec3 d = normalize(vDir);
        float up = max(d.y, 0.0);
        float sunCos = max(dot(d, uSun), 0.0);
        vec3 col = mix(uHorizon, uZenith, 1.0 - exp(-up * 4.2));
        col += uGlow * (0.14 * pow(sunCos, 4.0) + 0.35 * pow(sunCos, 24.0) + 1.4 * smoothstep(0.9985, 0.9997, sunCos));

        if (uStars > 0.01 && d.y > 0.02) {
          vec3 starCell = floor(d * 380.0);
          float s = step(0.9984, hash31(starCell)) * pow(hash31(starCell + 17.0), 5.0);
          col += vec3(s * uStars * smoothstep(0.03, 0.35, d.y));
        }

        if (uCloudCover > 0.02 && d.y > 0.018) {
          vec2 cloudUv = d.xz / (d.y + 0.14) * 1.35 + vec2(uTime * 0.01, 0.0);
          float density = smoothstep(1.0 - uCloudCover * 1.15, 0.95, fbm(cloudUv));
          float phase = hgPhase(dot(d, uSun), 0.62) * 5.0 + 0.35;
          vec3 cloudLit = mix(uZenith * 0.7 + vec3(0.06), uGlow * phase + uHorizon * 0.45, smoothstep(-0.1, 0.75, sunCos));
          float horizonHaze = exp(-d.y * 5.0);
          col = mix(col, mix(cloudLit, uHorizon, horizonHaze * 0.65), density * smoothstep(0.018, 0.14, d.y));
        }

        if (d.y < 0.0) {
          col = mix(uHorizon * 0.75, uGround, smoothstep(0.0, -0.14, d.y));
        }

        col += uFlashColor * uFlash * (0.28 + 0.72 * smoothstep(0.0, 0.55, d.y));
        gl_FragColor = vec4(col, 1.0);
      }
    `,
  });

  let dome: THREE.Mesh | null = null;
  if (opts.addDome !== false) {
    dome = new THREE.Mesh(new THREE.SphereGeometry(opts.radius ?? 180, 32, 20), skyMat);
    scene.add(dome);
  }

  // Generate matching RoomEnvironment PMREM so PBR metals catch natural bounce cleanly on CPU SwiftShader.
  const pmrem = new THREE.PMREMGenerator(renderer);
  const envTexture = pmrem.fromScene(new RoomEnvironment(), 0.04).texture;
  pmrem.dispose();
  scene.environment = envTexture;

  /** Optional height-falloff distance haze helper matching exponential altitude fog cleanly. */
  const createHeightFogPass = (hazeOpts: {
    density?: number;
    scaleHeight?: number;
    maxOpacity?: number;
  } = {}) =>
    new ShaderPass({
      uniforms: {
        tDiffuse: { value: null },
        uHorizon: uniforms.uHorizon,
        uGlow: uniforms.uGlow,
        uSun: uniforms.uSun,
        uDensity: { value: hazeOpts.density ?? 0.008 },
        uScaleHeight: { value: hazeOpts.scaleHeight ?? 24 },
        uMaxOpacity: { value: hazeOpts.maxOpacity ?? 0.75 },
      },
      vertexShader: `
        varying vec2 vUv;
        void main() {
          vUv = uv;
          gl_Position = projectionMatrix * modelViewMatrix * vec4(position, 1.0);
        }
      `,
      fragmentShader: `
        uniform sampler2D tDiffuse;
        uniform vec3 uHorizon;
        uniform vec3 uGlow;
        uniform vec3 uSun;
        uniform float uDensity;
        uniform float uScaleHeight;
        uniform float uMaxOpacity;
        varying vec2 vUv;
        void main() {
          vec4 base = texture2D(tDiffuse, vUv);
          // Horizon-banded altitude glow approximation safe on WebGL2/SwiftShader without requiring extra depth RT
          float band = 1.0 - smoothstep(0.15, 0.78, vUv.y);
          float fogFactor = min(uMaxOpacity, 1.0 - exp(-uDensity * 18.0 * (0.45 + 0.55 * band)));
          vec3 airTint = mix(uHorizon, uGlow * 0.85, band * 0.35);
          gl_FragColor = vec4(mix(base.rgb, airTint, fogFactor * 0.38), base.a);
        }
      `,
    });

  return {
    dome,
    skyMaterial: skyMat,
    envTexture,
    uniforms,
    createHeightFogPass,
    setFlash: (amount: number) => {
      uniforms.uFlash.value = Math.max(0, Math.min(2, amount));
    },
    update: (timeSec: number, flashAmount = 0) => {
      uniforms.uTime.value = timeSec;
      uniforms.uFlash.value = Math.max(0, Math.min(2, flashAmount));
    },
  };
}

export interface WeatherMaterialOptions {
  scale?: number;
  bumpStrength?: number;
  wearMix?: number;
  wetHeightY?: number;
  wetTintHex?: number;
}

/**
 * Triplanar object-space weathering injector for any THREE.MeshStandardMaterial:
 * breaks up uniform plastic primitives with deterministic 3D micro-dents, edge/crevice color variation,
 * roughness scatter, and optional low-elevation dampness/moss.
 */
export function weatherMaterial<T extends THREE.MeshStandardMaterial>(
  material: T,
  opts: WeatherMaterialOptions = {}
): T {
  const scale = opts.scale ?? 1.0;
  const bumpStrength = opts.bumpStrength ?? 0.25;
  const wearMix = opts.wearMix ?? 0.38;
  const wetHeightY = opts.wetHeightY ?? -999;
  const wetTint = new THREE.Color(opts.wetTintHex ?? 0x1a281d);

  material.customProgramCacheKey = () =>
    `trimqa_weather_${scale.toFixed(3)}_${bumpStrength.toFixed(3)}_${wearMix.toFixed(3)}_${wetHeightY.toFixed(2)}_${wetTint.getHexString()}`;

  material.onBeforeCompile = (shader) => {
    shader.uniforms.uWScale = { value: 1 / Math.max(0.05, scale) };
    shader.uniforms.uWBump = { value: bumpStrength };
    shader.uniforms.uWMix = { value: wearMix };
    shader.uniforms.uWWetY = { value: wetHeightY };
    shader.uniforms.uWWetTint = { value: wetTint };

    shader.vertexShader = shader.vertexShader
      .replace('#include <common>', '#include <common>\nvarying vec3 vWSpot;\nvarying vec3 vWFace;')
      .replace('#include <begin_vertex>', '#include <begin_vertex>\nvWSpot = position;\nvWFace = normal;');

    shader.fragmentShader = shader.fragmentShader
      .replace(
        '#include <common>',
        `#include <common>
        varying vec3 vWSpot;
        varying vec3 vWFace;
        uniform float uWScale;
        uniform float uWBump;
        uniform float uWMix;
        uniform float uWWetY;
        uniform vec3 uWWetTint;
        float wHash31(vec3 p) {
          p = fract(p * 0.1031);
          p += dot(p, p.yzx + 33.33);
          return fract((p.x + p.y) * p.z);
        }
        float wNoise3(vec3 p) {
          vec3 i = floor(p);
          vec3 f = fract(p);
          vec3 u = f * f * (3.0 - 2.0 * f);
          return mix(
            mix(mix(wHash31(i), wHash31(i + vec3(1,0,0)), u.x), mix(wHash31(i + vec3(0,1,0)), wHash31(i + vec3(1,1,0)), u.x), u.y),
            mix(mix(wHash31(i + vec3(0,0,1)), wHash31(i + vec3(1,0,1)), u.x), mix(wHash31(i + vec3(0,1,1)), wHash31(i + vec3(1,1,1)), u.x), u.y),
            u.z
          );
        }
        float wDents(vec3 p) {
          vec3 q = p * uWScale;
          return 0.55 * wNoise3(q * 1.4) + 0.30 * wNoise3(q * 3.7 + 4.1) + 0.15 * wNoise3(q * 9.2 + 8.7);
        }`
      )
      .replace(
        '#include <roughnessmap_fragment>',
        `#include <roughnessmap_fragment>
        float wGrain = wDents(vWSpot + 17.3);
        diffuseColor.rgb *= mix(1.0, 0.55 + 0.85 * wGrain, uWMix);
        roughnessFactor = clamp(roughnessFactor * mix(1.0, 0.50 + 0.90 * wGrain, uWMix), 0.05, 1.0);
        if (uWWetY > -500.0) {
          float dampMask = 1.0 - smoothstep(uWWetY - 0.12, uWWetY + 0.28 + wGrain * 0.2, vWSpot.y);
          diffuseColor.rgb = mix(diffuseColor.rgb, uWWetTint, dampMask * 0.65);
          roughnessFactor = mix(roughnessFactor, 0.14, dampMask * 0.72);
        }`
      )
      .replace(
        '#include <normal_fragment_maps>',
        `#include <normal_fragment_maps>
        {
          float eps = 0.025 / max(0.05, uWScale);
          float h0 = wDents(vWSpot);
          vec3 grad = vec3(
            wDents(vWSpot + vec3(eps, 0.0, 0.0)) - h0,
            wDents(vWSpot + vec3(0.0, eps, 0.0)) - h0,
            wDents(vWSpot + vec3(0.0, 0.0, eps)) - h0
          ) / eps;
          vec3 fn = normalize(vWFace);
          grad -= fn * dot(grad, fn);
          normal = normalize(normal - normalize(normalMatrix * grad + vec3(1e-6)) * min(length(grad) * uWBump, 1.25));
        }`
      );
  };
  material.needsUpdate = true;
  return material;
}

export interface ParticleSwarmOptions {
  count?: number;
  kind?: 'rain' | 'sparks' | 'snow' | 'embers';
  bounds?: [number, number, number];
  origin?: [number, number, number];
  loopDurationSec?: number;
  colorHex?: number;
  streakScale?: number;
  seed?: number;
}

/**
 * Single-draw-call GPU InstancedBufferGeometry particle streak swarm driven purely by time.
 * Wraps seamlessly modulo `loopDurationSec`.
 */
export function createLoopingParticleSwarm(opts: ParticleSwarmOptions = {}) {
  const count = Math.max(16, Math.min(2500, Math.floor(opts.count ?? 450)));
  const kind = opts.kind ?? 'rain';
  const bounds = opts.bounds ?? [18, 12, 18];
  const origin = opts.origin ?? [0, 0, 0];
  const loop = Math.max(1, opts.loopDurationSec ?? 8);
  const seed = opts.seed ?? 42;

  const baseQuad = new THREE.InstancedBufferGeometry();
  baseQuad.setAttribute(
    'position',
    new THREE.Float32BufferAttribute([-1, -1, 0, 1, -1, 0, 1, 1, 0, -1, 1, 0], 3)
  );
  baseQuad.setIndex([0, 1, 2, 0, 2, 3]);
  baseQuad.instanceCount = count;

  const seeds = new Float32Array(count * 4);
  for (let i = 0; i < count; i++) {
    seeds[i * 4 + 0] = hash32(i, seed + 1);
    seeds[i * 4 + 1] = hash32(i, seed + 2);
    seeds[i * 4 + 2] = hash32(i, seed + 3);
    seeds[i * 4 + 3] = hash32(i, seed + 4);
  }
  baseQuad.setAttribute('aSeed', new THREE.InstancedBufferAttribute(seeds, 4));

  const kindCode = kind === 'rain' ? 0 : kind === 'sparks' ? 1 : kind === 'snow' ? 2 : 3;
  const defaultColor =
    kind === 'rain' ? 0xbcd4ea : kind === 'sparks' ? 0xffb347 : kind === 'snow' ? 0xf8fafc : 0xff7b29;

  const uniforms = {
    uTime: { value: 0 },
    uLoop: { value: loop },
    uBounds: { value: new THREE.Vector3(...bounds) },
    uOrigin: { value: new THREE.Vector3(...origin) },
    uColor: { value: new THREE.Color(opts.colorHex ?? defaultColor) },
    uKind: { value: kindCode },
    uStreak: { value: opts.streakScale ?? (kind === 'rain' ? 0.36 : kind === 'sparks' ? 0.22 : 0.04) },
  };

  const mat = new THREE.ShaderMaterial({
    uniforms,
    transparent: true,
    depthWrite: false,
    blending: kind === 'sparks' || kind === 'embers' ? THREE.AdditiveBlending : THREE.NormalBlending,
    vertexShader: `
      attribute vec4 aSeed;
      uniform float uTime;
      uniform float uLoop;
      uniform vec3 uBounds;
      uniform vec3 uOrigin;
      uniform float uKind;
      uniform float uStreak;
      varying vec2 vQuad;
      varying float vAlpha;

      vec3 samplePos(float tSec) {
        float phase = fract(tSec / uLoop + aSeed.x);
        float px = (aSeed.y - 0.5) * uBounds.x;
        float pz = (aSeed.z - 0.5) * uBounds.z;
        if (uKind < 0.5) {
          // Falling rain with slight wind slant
          float py = (0.5 - phase) * uBounds.y;
          px += phase * 1.4;
          return uOrigin + vec3(px, py, pz);
        } else if (uKind < 1.5) {
          // Rising sparks with curl sway
          float py = (phase - 0.5) * uBounds.y;
          px += sin(phase * 12.566 + aSeed.w * 6.283) * 0.45;
          pz += cos(phase * 12.566 + aSeed.w * 6.283) * 0.45;
          return uOrigin + vec3(px, py, pz);
        } else if (uKind < 2.5) {
          // Gentle snow drift
          float py = (0.5 - phase) * uBounds.y;
          px += sin(phase * 6.283 + aSeed.w * 6.283) * 0.65;
          return uOrigin + vec3(px, py, pz);
        }
        // Embers
        float py = (phase - 0.5) * uBounds.y;
        px += sin(phase * 6.283 + aSeed.w * 10.0) * 0.8;
        return uOrigin + vec3(px, py, pz);
      }

      void main() {
        vQuad = position.xy;
        float dt = 0.025;
        vec3 pA = samplePos(uTime - dt);
        vec3 pB = samplePos(uTime + dt);
        vec3 vel = pB - pA;
        if (length(vel) > 1.5) {
          gl_Position = vec4(2.0, 2.0, 2.0, 1.0);
          vAlpha = 0.0;
          return;
        }
        vec3 p = (pA + pB) * 0.5;
        vec3 camDir = normalize(cameraPosition - p);
        vec3 dir = length(vel) > 1e-4 ? normalize(vel) : vec3(0.0, 1.0, 0.0);
        vec3 right = normalize(cross(camDir, dir));
        float width = uKind < 0.5 ? 0.012 : (uKind < 2.5 ? 0.028 : 0.036);
        float len = max(width, uStreak * (0.65 + 0.7 * aSeed.w));
        vec3 worldV = p + right * position.x * width + dir * position.y * len;
        vAlpha = 0.45 + 0.45 * sin(fract(uTime / uLoop + aSeed.x) * 3.14159);
        gl_Position = projectionMatrix * viewMatrix * vec4(worldV, 1.0);
      }
    `,
    fragmentShader: `
      uniform vec3 uColor;
      varying vec2 vQuad;
      varying float vAlpha;
      void main() {
        float dist = length(vQuad);
        float soft = smoothstep(1.0, 0.15, dist);
        if (soft <= 0.01) discard;
        gl_FragColor = vec4(uColor, soft * vAlpha * 0.75);
      }
    `,
  });

  const mesh = new THREE.Mesh(baseQuad, mat);
  mesh.frustumCulled = false;
  mesh.renderOrder = 10;

  return {
    mesh,
    update: (timeSec: number) => {
      uniforms.uTime.value = timeSec;
    },
  };
}

export interface FilmicFinishOptions {
  exposure?: number;
  contrast?: number;
  saturation?: number;
  vignette?: number;
  grainStrength?: number;
  chromaFringe?: number;
}

/**
 * Filmic S-curve color grading ShaderPass with highlight saturation retention, subtle shadow/highlight
 * split toning, radial edge chromatic fringe, vignette, and deterministic luma-weighted hash grain.
 */
export function createFilmicFinishPass(opts: FilmicFinishOptions = {}) {
  const uniforms = {
    tDiffuse: { value: null },
    uExposure: { value: opts.exposure ?? 1.02 },
    uContrast: { value: opts.contrast ?? 1.18 },
    uSaturation: { value: opts.saturation ?? 1.08 },
    uVignette: { value: opts.vignette ?? 0.25 },
    uGrain: { value: opts.grainStrength ?? 0.024 },
    uChroma: { value: opts.chromaFringe ?? 0.0025 },
    uFrameSeed: { value: 0 },
  };

  const pass = new ShaderPass({
    uniforms,
    vertexShader: `
      varying vec2 vUv;
      void main() {
        vUv = uv;
        gl_Position = projectionMatrix * modelViewMatrix * vec4(position, 1.0);
      }
    `,
    fragmentShader: `
      uniform sampler2D tDiffuse;
      uniform float uExposure;
      uniform float uContrast;
      uniform float uSaturation;
      uniform float uVignette;
      uniform float uGrain;
      uniform float uChroma;
      uniform float uFrameSeed;
      varying vec2 vUv;

      float filmHash(vec2 p, float s) {
        vec3 p3 = fract(vec3(p.xyx) * 0.1031 + s * 0.071);
        p3 += dot(p3, p3.yzx + 33.33);
        return fract((p3.x + p3.y) * p3.z);
      }

      void main() {
        vec2 off = vUv - 0.5;
        float fringe = dot(off, off) * uChroma;
        vec3 col = vec3(
          texture2D(tDiffuse, vUv + off * fringe).r,
          texture2D(tDiffuse, vUv).g,
          texture2D(tDiffuse, vUv - off * fringe).b
        ) * uExposure;

        float luma = dot(col, vec3(0.2126, 0.7152, 0.0722));
        col = max(mix(vec3(luma), col, uSaturation), vec3(1e-5));

        // Filmic S-curve rolloff keeping highlights natural
        float top = max(col.r, max(col.g, col.b));
        vec3 perChan = 1.0 / (1.0 + pow(vec3(0.22) / col, vec3(uContrast)));
        vec3 lumPres = col / max(1e-5, top) / (1.0 + pow(0.22 / max(1e-5, top), uContrast));
        col = mix(perChan, lumPres, 0.24);

        luma = dot(col, vec3(0.2126, 0.7152, 0.0722));
        col += mix(vec3(-0.012, 0.002, 0.022), vec3(0.024, 0.008, -0.016), smoothstep(0.18, 0.82, luma));

        float dist = length(off * vec2(1.0, 0.86)) * 1.45;
        col *= mix(1.0, max(0.35, 1.0 - uVignette), smoothstep(0.32, 1.0, dist));

        col += (filmHash(gl_FragCoord.xy, uFrameSeed) - 0.5) * uGrain * (1.0 - 0.55 * luma);
        gl_FragColor = vec4(clamp(col, 0.0, 1.0), 1.0);
      }
    `,
  });

  return {
    pass,
    setFrame: (frameIndex: number) => {
      pass.uniforms.uFrameSeed.value = frameIndex % 240;
    },
  };
}

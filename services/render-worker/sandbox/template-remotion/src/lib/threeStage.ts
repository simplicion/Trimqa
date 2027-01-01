import * as THREE from 'three';
import { RoomEnvironment } from 'three/examples/jsm/environments/RoomEnvironment.js';

export {
  hash32,
  fbm3D,
  createSplineCurve,
  recommendRenderQuality,
  createTileableNoise3DTexture,
  buildDispersionWaveSpectrum,
  createProceduralOcean,
  createAtmosphericSkyAndHaze,
  weatherMaterial,
  createLoopingParticleSwarm,
  createFilmicFinishPass,
  type SplineKeyframe,
  type OceanWaveTerm,
  type ProceduralOceanOptions,
  type AtmosphericSkyOptions,
  type WeatherMaterialOptions,
  type ParticleSwarmOptions,
  type FilmicFinishOptions,
} from './threeCinematicFx';

import { Reflector } from 'three/examples/jsm/objects/Reflector.js';
import { EffectComposer } from 'three/examples/jsm/postprocessing/EffectComposer.js';
import { RenderPass } from 'three/examples/jsm/postprocessing/RenderPass.js';
import { UnrealBloomPass } from 'three/examples/jsm/postprocessing/UnrealBloomPass.js';
import { ShaderPass } from 'three/examples/jsm/postprocessing/ShaderPass.js';
import { OutputPass } from 'three/examples/jsm/postprocessing/OutputPass.js';

export function seededRandom(seed: number): () => number {
  let s = (Math.floor(seed) >>> 0) || 1;
  return () => {
    s = (s * 1664525 + 1013904223) >>> 0;
    return s / 4294967296;
  };
}

export interface StudioStageOptions {
  backgroundHex?: number;
  enableShadows?: boolean;
  enableBloom?: boolean;
  enableColorGrading?: boolean;
  bloomThreshold?: number;
  bloomStrength?: number;
  bloomRadius?: number;
  gradeContrast?: number;
  gradeSaturation?: number;
  vignetteStrength?: number;
  toneMappingExposure?: number;
  envIntensity?: number;
}

export interface StudioStage {
  renderer: THREE.WebGLRenderer;
  scene: THREE.Scene;
  camera: THREE.PerspectiveCamera;
  keyLight: THREE.DirectionalLight;
  rimLight: THREE.DirectionalLight;
  composer: EffectComposer | null;
  renderAt: () => void;
  dispose: () => void;
}

/**
 * Creates a deterministic, studio-calibrated Three.js WebGL stage with PBR environment lighting,
 * soft shadow mapping, ACESFilmic tone mapping, and optional restrained UnrealBloomPass post-processing.
 */
export function createStudioStage(
  canvas: HTMLCanvasElement,
  width: number,
  height: number,
  opts: StudioStageOptions = {}
): StudioStage {
  const renderer = new THREE.WebGLRenderer({
    canvas,
    antialias: true,
    alpha: false,
    powerPreference: 'default',
    preserveDrawingBuffer: true,
  });
  renderer.setSize(width, height, false);
  renderer.setPixelRatio(1);
  renderer.outputColorSpace = THREE.SRGBColorSpace;
  renderer.toneMapping = THREE.ACESFilmicToneMapping;
  renderer.toneMappingExposure = opts.toneMappingExposure ?? 1.05;

  const enableShadows = opts.enableShadows !== false;
  renderer.shadowMap.enabled = enableShadows;
  renderer.shadowMap.type = THREE.PCFSoftShadowMap;

  const scene = new THREE.Scene();
  scene.background = new THREE.Color(opts.backgroundHex ?? 0x0b0f17);

  const pmrem = new THREE.PMREMGenerator(renderer);
  const envTex = pmrem.fromScene(new RoomEnvironment(), 0.04).texture;
  scene.environment = envTex;
  scene.environmentIntensity = opts.envIntensity ?? 0.65;

  const camera = new THREE.PerspectiveCamera(34, width / height, 0.1, 120);
  camera.position.set(0, 2.2, 8.2);
  camera.lookAt(0, 0.4, 0);

  const hemi = new THREE.HemisphereLight(0xf1f5f9, 0x0f172a, 0.55);
  scene.add(hemi);

  const keyLight = new THREE.DirectionalLight(0xfff8ef, 2.2);
  keyLight.position.set(4.5, 7.5, 5.0);
  if (enableShadows) {
    keyLight.castShadow = true;
    keyLight.shadow.mapSize.set(2048, 2048);
    keyLight.shadow.camera.near = 1.0;
    keyLight.shadow.camera.far = 26;
    const d = 6;
    keyLight.shadow.camera.left = -d;
    keyLight.shadow.camera.right = d;
    keyLight.shadow.camera.top = d;
    keyLight.shadow.camera.bottom = -d;
    keyLight.shadow.bias = -0.0004;
    keyLight.shadow.normalBias = 0.025;
  }
  scene.add(keyLight);

  const rimLight = new THREE.DirectionalLight(0x38bdf8, 1.35);
  rimLight.position.set(-4.5, 3.2, -5.0);
  scene.add(rimLight);

  let composer: EffectComposer | null = null;
  const wantsBloom = opts.enableBloom !== false;
  const wantsGrade = opts.enableColorGrading === true;
  if (wantsBloom || wantsGrade) {
    composer = new EffectComposer(renderer);
    composer.addPass(new RenderPass(scene, camera));
    if (wantsBloom) {
      const bloom = new UnrealBloomPass(
        new THREE.Vector2(width, height),
        opts.bloomStrength ?? 0.28,
        opts.bloomRadius ?? 0.35,
        opts.bloomThreshold ?? 0.88
      );
      composer.addPass(bloom);
    }
    if (wantsGrade) {
      const gradePass = new ShaderPass({
        uniforms: {
          tDiffuse: { value: null },
          uContrast: { value: opts.gradeContrast ?? 1.07 },
          uSaturation: { value: opts.gradeSaturation ?? 1.1 },
          uVignette: { value: opts.vignetteStrength ?? 0.24 },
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
          uniform float uContrast;
          uniform float uSaturation;
          uniform float uVignette;
          varying vec2 vUv;
          void main() {
            vec4 tex = texture2D(tDiffuse, vUv);
            vec3 col = tex.rgb;
            float luma = dot(col, vec3(0.2126, 0.7152, 0.0722));
            col = mix(vec3(luma), col, uSaturation);
            col = (col - 0.5) * uContrast + 0.5;
            // Subtle warm highlights & cool shadow balance
            col += mix(vec3(-0.014, 0.002, 0.022), vec3(0.028, 0.014, -0.012), smoothstep(0.18, 0.82, luma));
            float dist = distance(vUv, vec2(0.5));
            col *= 1.0 - smoothstep(0.38, 0.92, dist) * uVignette;
            gl_FragColor = vec4(clamp(col, 0.0, 1.0), tex.a);
          }
        `,
      });
      composer.addPass(gradePass);
    }
    composer.addPass(new OutputPass());
  }

  return {
    renderer,
    scene,
    camera,
    keyLight,
    rimLight,
    composer,
    renderAt: () => {
      if (composer) {
        composer.render();
      } else {
        renderer.render(scene, camera);
      }
    },
    dispose: () => {
      composer?.dispose();
      envTex.dispose();
      pmrem.dispose();
      renderer.dispose();
    },
  };
}

/**
 * Deterministic GLSL custom water/reflective horizon plane with vertex ripples and Fresnel specular sheen.
 */
export function createWaterPlane(opts: {
  width?: number;
  depth?: number;
  deepColor?: number;
  shallowColor?: number;
  opacity?: number;
} = {}) {
  const geo = new THREE.PlaneGeometry(opts.width ?? 18, opts.depth ?? 18, 96, 96);
  geo.rotateX(-Math.PI / 2);

  const uniforms = {
    uTime: { value: 0 },
    uDeep: { value: new THREE.Color(opts.deepColor ?? 0x070d18) },
    uShallow: { value: new THREE.Color(opts.shallowColor ?? 0x164e63) },
    uOpacity: { value: opts.opacity ?? 0.92 },
  };

  const mat = new THREE.ShaderMaterial({
    uniforms,
    transparent: true,
    vertexShader: `
      uniform float uTime;
      varying float vElev;
      varying vec3 vNormalW;
      varying vec3 vWorldPos;
      void main() {
        vec3 pos = position;
        float w1 = sin(pos.x * 1.45 + uTime * 1.4) * cos(pos.z * 1.15 - uTime * 1.1) * 0.055;
        float w2 = sin((pos.x + pos.z) * 2.6 - uTime * 2.0) * 0.024;
        pos.y += w1 + w2;
        vElev = w1 + w2;
        vec3 n = normalize(vec3(
          -(cos(pos.x * 1.45 + uTime * 1.4) * 1.45 * 0.055),
          1.0,
          -(sin(pos.z * 1.15 - uTime * 1.1) * 1.15 * 0.055)
        ));
        vNormalW = normalize((modelMatrix * vec4(n, 0.0)).xyz);
        vec4 wp = modelMatrix * vec4(pos, 1.0);
        vWorldPos = wp.xyz;
        gl_Position = projectionMatrix * viewMatrix * wp;
      }
    `,
    fragmentShader: `
      uniform vec3 uDeep;
      uniform vec3 uShallow;
      uniform float uOpacity;
      varying float vElev;
      varying vec3 vNormalW;
      varying vec3 vWorldPos;
      void main() {
        vec3 viewDir = normalize(cameraPosition - vWorldPos);
        float fresnel = pow(1.0 - max(dot(viewDir, vNormalW), 0.0), 3.4);
        float radialFade = 1.0 - smoothstep(4.5, 8.8, length(vWorldPos.xz));
        vec3 col = mix(uDeep, uShallow, clamp(fresnel * 0.85 + (vElev + 0.06) * 2.5, 0.0, 1.0));
        col += vec3(0.42, 0.65, 0.85) * pow(max(dot(reflect(-normalize(vec3(4.0, 6.0, 4.0)), vNormalW), viewDir), 0.0), 28.0) * 0.35;
        gl_FragColor = vec4(col, uOpacity * radialFade);
      }
    `,
  });

  const mesh = new THREE.Mesh(geo, mat);
  mesh.position.y = -1.05;
  return {
    mesh,
    update: (timeSec: number) => {
      uniforms.uTime.value = timeSec;
    },
  };
}

/**
 * Deterministic InstancedMesh helper for crisp repeated 3D architectural elements.
 */
export function createSeededInstancedMesh(
  geometry: THREE.BufferGeometry,
  material: THREE.Material,
  transforms: Array<{ position: [number, number, number]; rotation?: [number, number, number]; scale?: [number, number, number] }>,
  tintHexes?: number[]
): THREE.InstancedMesh {
  const mesh = new THREE.InstancedMesh(geometry, material, transforms.length);
  const dummy = new THREE.Object3D();
  const col = new THREE.Color();

  transforms.forEach((tr, i) => {
    dummy.position.set(tr.position[0], tr.position[1], tr.position[2]);
    dummy.rotation.set(tr.rotation?.[0] ?? 0, tr.rotation?.[1] ?? 0, tr.rotation?.[2] ?? 0);
    dummy.scale.set(tr.scale?.[0] ?? 1, tr.scale?.[1] ?? 1, tr.scale?.[2] ?? 1);
    dummy.updateMatrix();
    mesh.setMatrixAt(i, dummy.matrix);
    if (tintHexes && tintHexes.length > 0) {
      col.setHex(tintHexes[i % tintHexes.length]);
      mesh.setColorAt(i, col);
    }
  });
  mesh.instanceMatrix.needsUpdate = true;
  if (mesh.instanceColor) mesh.instanceColor.needsUpdate = true;
  mesh.castShadow = true;
  mesh.receiveShadow = true;
  return mesh;
}

/**
 * Deterministic soft GPU particle system driven purely by `timeSec` (`frame / fps`).
 */
export function createParticleSystem(opts: {
  count?: number;
  spreadX?: number;
  spreadY?: number;
  spreadZ?: number;
  colorHex?: number;
  size?: number;
  opacity?: number;
  seed?: number;
} = {}) {
  const count = opts.count ?? 140;
  const rng = seededRandom(opts.seed ?? 42);
  const sx = opts.spreadX ?? 9;
  const sy = opts.spreadY ?? 6;
  const sz = opts.spreadZ ?? 7;

  const basePos = new Float32Array(count * 3);
  const livePos = new Float32Array(count * 3);
  const phases = new Float32Array(count);

  for (let i = 0; i < count; i++) {
    basePos[i * 3] = (rng() - 0.5) * sx;
    basePos[i * 3 + 1] = (rng() - 0.5) * sy + 0.5;
    basePos[i * 3 + 2] = (rng() - 0.5) * sz;
    phases[i] = rng() * Math.PI * 2;
  }
  livePos.set(basePos);

  const geo = new THREE.BufferGeometry();
  geo.setAttribute('position', new THREE.BufferAttribute(livePos, 3));

  const spriteCanvas = document.createElement('canvas');
  spriteCanvas.width = 64;
  spriteCanvas.height = 64;
  const ctx = spriteCanvas.getContext('2d');
  if (ctx) {
    const grad = ctx.createRadialGradient(32, 32, 2, 32, 32, 30);
    grad.addColorStop(0, 'rgba(255,255,255,1)');
    grad.addColorStop(0.45, 'rgba(255,255,255,0.45)');
    grad.addColorStop(1, 'rgba(255,255,255,0)');
    ctx.fillStyle = grad;
    ctx.fillRect(0, 0, 64, 64);
  }
  const tex = new THREE.CanvasTexture(spriteCanvas);

  const mat = new THREE.PointsMaterial({
    color: opts.colorHex ?? 0x94a3b8,
    size: opts.size ?? 0.085,
    map: tex,
    transparent: true,
    opacity: opts.opacity ?? 0.38,
    depthWrite: false,
    blending: THREE.AdditiveBlending,
  });

  const points = new THREE.Points(geo, mat);
  return {
    points,
    update: (timeSec: number) => {
      const attr = geo.getAttribute('position') as THREE.BufferAttribute;
      for (let i = 0; i < count; i++) {
        const ph = phases[i];
        livePos[i * 3] = basePos[i * 3] + Math.sin(timeSec * 0.45 + ph) * 0.16;
        livePos[i * 3 + 1] = basePos[i * 3 + 1] + Math.cos(timeSec * 0.38 + ph * 1.3) * 0.22;
        livePos[i * 3 + 2] = basePos[i * 3 + 2] + Math.sin(timeSec * 0.3 + ph * 0.7) * 0.12;
      }
      attr.needsUpdate = true;
    },
  };
}

/**
 * Helper to enforce synchronous WebGL mount + draw inside React useLayoutEffect so
 * Remotion single-frame stills and multi-worker Chromium captures NEVER screenshot a blank canvas.
 */
export function useSynchronousWebGLStage() {
  return 'Always call createStudioStage() AND your first stage.renderAt() inside React useLayoutEffect(() => { ... }, [width, height]), NEVER defer createStudioStage() into useEffect() while calling renderAt() inside useLayoutEffect().';
}

export type ProceduralMaterialKind = 'sand' | 'rust_metal' | 'rock' | 'wood' | 'moss' | 'bark' | 'foliage';

export interface ProceduralTexturePack {
  map: THREE.DataTexture;
  normalMap: THREE.DataTexture;
  roughnessMap: THREE.DataTexture;
  displacementMap: THREE.DataTexture;
  alphaMap?: THREE.DataTexture;
}

function hash2D(ix: number, iy: number, seed: number): number {
  const n = Math.sin(ix * 127.1 + iy * 311.7 + seed * 74.7) * 43758.5453123;
  return n - Math.floor(n);
}

function valueNoise2D(x: number, y: number, period: number, seed: number): number {
  const xi = Math.floor(x);
  const yi = Math.floor(y);
  const xf = x - xi;
  const yf = y - yi;
  const u = xf * xf * (3 - 2 * xf);
  const v = yf * yf * (3 - 2 * yf);
  const x0 = ((xi % period) + period) % period;
  const x1 = (x0 + 1) % period;
  const y0 = ((yi % period) + period) % period;
  const y1 = (y0 + 1) % period;
  const a = hash2D(x0, y0, seed);
  const b = hash2D(x1, y0, seed);
  const c = hash2D(x0, y1, seed);
  const d = hash2D(x1, y1, seed);
  return a * (1 - u) * (1 - v) + b * u * (1 - v) + c * (1 - u) * v + d * u * v;
}

export function fbm2DTileable(u: number, v: number, baseFreq: number, octaves: number, seed: number): number {
  let amp = 0.5;
  let freq = baseFreq;
  let sum = 0;
  let norm = 0;
  for (let i = 0; i < octaves; i++) {
    sum += amp * valueNoise2D(u * freq, v * freq, Math.max(2, Math.round(freq)), seed + i * 17);
    norm += amp;
    amp *= 0.5;
    freq *= 2;
  }
  return norm > 0 ? sum / norm : 0;
}

function buildNormalTextureFromHeight(
  height: Float32Array,
  size: number,
  strength: number,
  rx: number,
  ry: number
): THREE.DataTexture {
  const norm = new Uint8Array(new ArrayBuffer(size * size * 4));
  for (let y = 0; y < size; y++) {
    const ym = (y - 1 + size) % size;
    const yp = (y + 1) % size;
    for (let x = 0; x < size; x++) {
      const xm = (x - 1 + size) % size;
      const xp = (x + 1) % size;
      const dx = (height[y * size + xp] - height[y * size + xm]) * strength;
      const dy = (height[yp * size + x] - height[ym * size + x]) * strength;
      const nx = -dx;
      const ny = -dy;
      const nz = 1.0;
      const invLen = 1.0 / Math.hypot(nx, ny, nz);
      const idx4 = (y * size + x) * 4;
      norm[idx4] = Math.round((nx * invLen * 0.5 + 0.5) * 255);
      norm[idx4 + 1] = Math.round((ny * invLen * 0.5 + 0.5) * 255);
      norm[idx4 + 2] = Math.round((nz * invLen * 0.5 + 0.5) * 255);
      norm[idx4 + 3] = 255;
    }
  }
  const tex = new THREE.DataTexture(norm, size, size, THREE.RGBAFormat);
  tex.wrapS = THREE.RepeatWrapping;
  tex.wrapT = THREE.RepeatWrapping;
  tex.repeat.set(rx, ry);
  tex.colorSpace = THREE.NoColorSpace;
  tex.needsUpdate = true;
  return tex;
}

/**
 * Generates seamless tileable PBR maps (albedo map, Sobel tangent-space normalMap,
 * roughnessMap splitting shiny/matte regions, displacementMap, and foliage alphaMap).
 */
export function createProceduralTexturePack(opts: {
  kind: ProceduralMaterialKind;
  size?: number;
  seed?: number;
  repeat?: [number, number];
  normalStrength?: number;
}): ProceduralTexturePack {
  const size = opts.size ?? 128;
  const seed = opts.seed ?? 101;
  const [rx, ry] = opts.repeat ?? [2, 2];
  const strength = opts.normalStrength ?? 2.8;

  const height = new Float32Array(size * size);
  const albedo = new Uint8Array(new ArrayBuffer(size * size * 4));
  const rough = new Uint8Array(new ArrayBuffer(size * size * 4));
  const disp = new Uint8Array(new ArrayBuffer(size * size * 4));
  const norm = new Uint8Array(new ArrayBuffer(size * size * 4));
  const alphaData = opts.kind === 'foliage' ? new Uint8Array(new ArrayBuffer(size * size * 4)) : null;

  for (let y = 0; y < size; y++) {
    const v = y / size;
    for (let x = 0; x < size; x++) {
      const u = x / size;
      const idx = y * size + x;
      const idx4 = idx * 4;

      let h = 0.5;
      let rC = 128;
      let gC = 128;
      let bC = 128;
      let rVal = 0.7;

      if (opts.kind === 'sand') {
        const ripple = Math.sin(u * Math.PI * 18 + fbm2DTileable(u, v, 4, 3, seed) * 5) * 0.5 + 0.5;
        const grain = fbm2DTileable(u, v, 16, 4, seed + 5);
        h = ripple * 0.45 + grain * 0.55;
        rC = Math.round(188 + h * 46);
        gC = Math.round(132 + h * 36);
        bC = Math.round(78 + h * 26);
        rVal = 0.78 + (1 - h) * 0.18;
      } else if (opts.kind === 'rust_metal') {
        const rustMask = fbm2DTileable(u, v, 6, 4, seed);
        const micro = fbm2DTileable(u, v, 24, 3, seed + 31);
        const isRust = rustMask > 0.48;
        h = 0.5 + (isRust ? -0.18 * rustMask : 0.08 * micro);
        if (isRust) {
          rC = Math.round(115 + micro * 55);
          gC = Math.round(52 + micro * 28);
          bC = Math.round(28 + micro * 16);
          rVal = 0.86 + micro * 0.12;
        } else {
          const steel = 165 + Math.round(micro * 45);
          rC = steel;
          gC = steel + 4;
          bC = steel + 10;
          rVal = 0.14 + micro * 0.14;
        }
      } else if (opts.kind === 'rock') {
        const crack = Math.abs(fbm2DTileable(u, v, 6, 4, seed) - 0.5) * 2.0;
        const ridge = Math.pow(crack, 0.55);
        const grit = fbm2DTileable(u, v, 20, 3, seed + 9);
        h = ridge * 0.75 + grit * 0.25;
        const tone = Math.round(52 + h * 76);
        rC = tone + 8;
        gC = tone + 4;
        bC = tone;
        rVal = 0.72 + (1 - ridge) * 0.24;
      } else if (opts.kind === 'wood') {
        const warp = fbm2DTileable(u, v, 4, 3, seed) * 2.2;
        const rings = Math.sin((v * 14 + warp) * Math.PI * 2) * 0.5 + 0.5;
        const plank = Math.floor(u * 4) % 2;
        h = rings * 0.7 + fbm2DTileable(u, v, 16, 2, seed + 13) * 0.3;
        const shade = plank === 0 ? 1.0 : 0.9;
        rC = Math.round((88 + h * 54) * shade);
        gC = Math.round((56 + h * 34) * shade);
        bC = Math.round((34 + h * 20) * shade);
        rVal = 0.58 + (1 - h) * 0.3;
      } else if (opts.kind === 'moss') {
        const clump = fbm2DTileable(u, v, 8, 4, seed);
        h = clump;
        rC = Math.round(38 + clump * 44);
        gC = Math.round(82 + clump * 68);
        bC = Math.round(32 + clump * 28);
        rVal = 0.85 + (1 - clump) * 0.12;
      } else if (opts.kind === 'bark') {
        const furrow = fbm2DTileable(u * 2.5, v * 0.5, 8, 4, seed);
        h = furrow;
        rC = Math.round(48 + furrow * 42);
        gC = Math.round(36 + furrow * 30);
        bC = Math.round(28 + furrow * 22);
        rVal = 0.88;
      } else {
        // foliage card with serrated silhouette cutout alphaMap
        const n = fbm2DTileable(u, v, 8, 3, seed);
        const cx = Math.abs(u - 0.5) * 2.0;
        const blade = Math.max(0, 1.0 - cx * 1.45 - Math.abs(v - 0.5) * 1.2 + (n - 0.5) * 0.42);
        h = n;
        rC = Math.round(36 + n * 44);
        gC = Math.round(92 + n * 78);
        bC = Math.round(38 + n * 30);
        rVal = 0.46 + n * 0.25;
        if (alphaData) {
          const a = blade > 0.28 ? 255 : 0;
          alphaData[idx4] = a;
          alphaData[idx4 + 1] = a;
          alphaData[idx4 + 2] = a;
          alphaData[idx4 + 3] = 255;
        }
      }

      height[idx] = h;
      albedo[idx4] = Math.min(255, Math.max(0, rC));
      albedo[idx4 + 1] = Math.min(255, Math.max(0, gC));
      albedo[idx4 + 2] = Math.min(255, Math.max(0, bC));
      albedo[idx4 + 3] = 255;

      const rByte = Math.round(Math.min(1, Math.max(0.05, rVal)) * 255);
      rough[idx4] = rByte;
      rough[idx4 + 1] = rByte;
      rough[idx4 + 2] = rByte;
      rough[idx4 + 3] = 255;

      const dByte = Math.round(Math.min(1, Math.max(0, h)) * 255);
      disp[idx4] = dByte;
      disp[idx4 + 1] = dByte;
      disp[idx4 + 2] = dByte;
      disp[idx4 + 3] = 255;
    }
  }

  const normalMap = buildNormalTextureFromHeight(height, size, strength, rx, ry);

  const wrap = (data: Uint8Array<ArrayBuffer>, isSrgb: boolean) => {
    const tex = new THREE.DataTexture(data, size, size, THREE.RGBAFormat);
    tex.wrapS = THREE.RepeatWrapping;
    tex.wrapT = THREE.RepeatWrapping;
    tex.repeat.set(rx, ry);
    tex.colorSpace = isSrgb ? THREE.SRGBColorSpace : THREE.NoColorSpace;
    tex.needsUpdate = true;
    return tex;
  };

  return {
    map: wrap(albedo, true),
    normalMap,
    roughnessMap: wrap(rough, false),
    displacementMap: wrap(disp, false),
    ...(alphaData ? { alphaMap: wrap(alphaData, false) } : {}),
  };
}

/**
 * Carves real cliffs, rocky ridges, or desert sand dunes using deterministic FBM vertex displacement.
 */
export function createDisplacementTerrainMesh(opts: {
  width?: number;
  depth?: number;
  segments?: number;
  heightScale?: number;
  kind?: 'sand' | 'rock' | 'moss';
  seed?: number;
}): THREE.Mesh {
  const width = opts.width ?? 22;
  const depth = opts.depth ?? 22;
  const seg = opts.segments ?? 72;
  const heightScale = opts.heightScale ?? 1.4;
  const kind = opts.kind ?? 'rock';
  const seed = opts.seed ?? 303;

  const geo = new THREE.PlaneGeometry(width, depth, seg, seg);
  geo.rotateX(-Math.PI / 2);
  const pos = geo.attributes.position as THREE.BufferAttribute;
  for (let i = 0; i < pos.count; i++) {
    const x = pos.getX(i);
    const z = pos.getZ(i);
    const u = (x / width + 0.5) * 1.8;
    const v = (z / depth + 0.5) * 1.8;
    const n = fbm2DTileable(u, v, 3, 4, seed);
    const ridge = kind === 'rock' ? Math.pow(n, 1.55) : n;
    pos.setY(i, (ridge - 0.35) * heightScale);
  }
  geo.computeVertexNormals();

  const pack = createProceduralTexturePack({ kind, seed, repeat: [4, 4] });
  const mat = new THREE.MeshStandardMaterial({
    map: pack.map,
    normalMap: pack.normalMap,
    roughnessMap: pack.roughnessMap,
    roughness: 1.0,
    metalness: 0.04,
  });

  const mesh = new THREE.Mesh(geo, mat);
  mesh.receiveShadow = true;
  mesh.castShadow = true;
  return mesh;
}

/**
 * Recursive fractal tree / branch generator paired with alpha-masked foliage cards (casts crisp shadows).
 */
export function createFractalTreeGroup(opts: {
  seed?: number;
  levels?: number;
  trunkHeight?: number;
  trunkRadius?: number;
} = {}): THREE.Group {
  const rng = seededRandom(opts.seed ?? 77);
  const maxLevel = Math.min(4, Math.max(2, opts.levels ?? 3));
  const rootGroup = new THREE.Group();

  const barkPack = createProceduralTexturePack({ kind: 'bark', seed: (opts.seed ?? 77) + 1, repeat: [1, 2] });
  const barkMat = new THREE.MeshStandardMaterial({
    map: barkPack.map,
    normalMap: barkPack.normalMap,
    roughnessMap: barkPack.roughnessMap,
    roughness: 1.0,
    metalness: 0.02,
  });

  const leafPack = createProceduralTexturePack({ kind: 'foliage', seed: (opts.seed ?? 77) + 2, repeat: [1, 1] });
  const leafMat = new THREE.MeshStandardMaterial({
    map: leafPack.map,
    alphaMap: leafPack.alphaMap,
    alphaTest: 0.45,
    side: THREE.DoubleSide,
    roughness: 0.68,
    metalness: 0.02,
  });

  function grow(parent: THREE.Object3D, length: number, radius: number, level: number) {
    const segGeo = new THREE.CylinderGeometry(radius * 0.72, radius, length, 8);
    segGeo.translate(0, length / 2, 0);
    const branch = new THREE.Mesh(segGeo, barkMat);
    branch.castShadow = true;
    branch.receiveShadow = true;
    parent.add(branch);

    const tip = new THREE.Group();
    tip.position.y = length;
    parent.add(tip);

    if (level >= maxLevel) {
      for (let c = 0; c < 4; c++) {
        const card = new THREE.Mesh(new THREE.PlaneGeometry(length * 1.15, length * 1.15), leafMat);
        card.rotation.set((rng() - 0.5) * 1.1, (c * Math.PI) / 2 + rng() * 0.4, (rng() - 0.5) * 0.9);
        card.castShadow = true;
        card.receiveShadow = true;
        tip.add(card);
      }
      return;
    }

    const children = level === 0 ? 3 : 2;
    for (let i = 0; i < children; i++) {
      const childHolder = new THREE.Group();
      childHolder.rotation.y = (i * Math.PI * 2) / children + rng() * 0.5;
      childHolder.rotation.z = 0.42 + rng() * 0.35;
      tip.add(childHolder);
      grow(childHolder, length * (0.68 + rng() * 0.1), radius * 0.68, level + 1);
    }
  }

  grow(rootGroup, opts.trunkHeight ?? 1.8, opts.trunkRadius ?? 0.16, 0);
  return rootGroup;
}

/**
 * Combines a Three.js Planar Reflector mirror + animated flow-map wave shader + underwater Voronoi caustics helper.
 */
export function createReflectiveWaterWithCaustics(opts: {
  width?: number;
  depth?: number;
  y?: number;
  reflectionTextureSize?: number;
  deepColor?: number;
  shallowColor?: number;
  flowSpeed?: number;
} = {}) {
  const width = opts.width ?? 16;
  const depth = opts.depth ?? 16;
  const texSize = opts.reflectionTextureSize ?? 768;
  const y = opts.y ?? -0.8;

  const reflectorGeo = new THREE.PlaneGeometry(width, depth);
  const reflector = new Reflector(reflectorGeo, {
    clipBias: 0.003,
    textureWidth: texSize,
    textureHeight: texSize,
    color: 0x3b5568,
  });
  reflector.rotation.x = -Math.PI / 2;
  reflector.position.y = y - 0.01;

  const uniforms = {
    uTime: { value: 0 },
    uFlowSpeed: { value: opts.flowSpeed ?? 0.35 },
    uDeep: { value: new THREE.Color(opts.deepColor ?? 0x071521) },
    uShallow: { value: new THREE.Color(opts.shallowColor ?? 0x164e63) },
  };

  const flowWaterMat = new THREE.ShaderMaterial({
    uniforms,
    transparent: true,
    depthWrite: false,
    vertexShader: `
      uniform float uTime;
      uniform float uFlowSpeed;
      varying vec2 vUv;
      varying float vRipple;
      varying vec3 vWorldPos;
      void main() {
        vUv = uv;
        vec3 p = position;
        float w = sin(p.x * 2.1 + uTime * 1.8 * uFlowSpeed) * cos(p.z * 1.7 - uTime * 1.5 * uFlowSpeed) * 0.025;
        p.y += w;
        vRipple = w;
        vec4 wp = modelMatrix * vec4(p, 1.0);
        vWorldPos = wp.xyz;
        gl_Position = projectionMatrix * viewMatrix * wp;
      }
    `,
    fragmentShader: `
      uniform float uTime;
      uniform float uFlowSpeed;
      uniform vec3 uDeep;
      uniform vec3 uShallow;
      varying vec2 vUv;
      varying float vRipple;
      varying vec3 vWorldPos;
      void main() {
        vec2 flow = vec2(sin(vUv.y * 6.283) * 0.25 + 0.65, cos(vUv.x * 6.283) * 0.15 + 0.35);
        float c1 = sin((vUv.x + flow.x * uTime * 0.2 * uFlowSpeed) * 28.0 + sin(vUv.y * 20.0));
        float c2 = cos((vUv.y + flow.y * uTime * 0.25 * uFlowSpeed) * 24.0 - cos(vUv.x * 18.0));
        float caustic = pow(abs(c1 * c2), 3.0);
        vec3 col = mix(uDeep, uShallow, clamp(vRipple * 14.0 + 0.35, 0.0, 1.0)) + vec3(0.45, 0.78, 0.92) * caustic * 0.35;
        gl_FragColor = vec4(col, 0.38);
      }
    `,
  });

  const surfaceGeo = new THREE.PlaneGeometry(width, depth, 48, 48);
  surfaceGeo.rotateX(-Math.PI / 2);
  const surface = new THREE.Mesh(surfaceGeo, flowWaterMat);
  surface.position.y = y;

  const group = new THREE.Group();
  group.add(reflector);
  group.add(surface);

  return {
    group,
    reflector,
    surface,
    update: (timeSec: number) => {
      uniforms.uTime.value = timeSec;
    },
  };
}

/**
 * Animated Voronoi-style underwater caustics projection material for submerged rocks & riverbed floors.
 */
export function createCausticFloorMaterial(opts: { baseColor?: number; causticColor?: number; speed?: number } = {}) {
  const uniforms = {
    uTime: { value: 0 },
    uSpeed: { value: opts.speed ?? 0.9 },
    uBase: { value: new THREE.Color(opts.baseColor ?? 0x1e293b) },
    uCaustic: { value: new THREE.Color(opts.causticColor ?? 0x7dd3fc) },
  };
  const mat = new THREE.ShaderMaterial({
    uniforms,
    vertexShader: `
      varying vec3 vWorldPos;
      varying vec3 vNormalW;
      void main() {
        vNormalW = normalize((modelMatrix * vec4(normal, 0.0)).xyz);
        vec4 wp = modelMatrix * vec4(position, 1.0);
        vWorldPos = wp.xyz;
        gl_Position = projectionMatrix * viewMatrix * wp;
      }
    `,
    fragmentShader: `
      uniform float uTime;
      uniform float uSpeed;
      uniform vec3 uBase;
      uniform vec3 uCaustic;
      varying vec3 vWorldPos;
      varying vec3 vNormalW;
      void main() {
        vec2 p = vWorldPos.xz * 1.45;
        float t = uTime * uSpeed;
        float w1 = sin(p.x * 2.4 + t + sin(p.y * 2.1 - t * 0.7));
        float w2 = cos(p.y * 2.7 - t * 0.9 + cos(p.x * 1.9 + t * 0.8));
        float ridge = 1.0 - abs(w1 + w2) * 0.5;
        float caustic = pow(clamp(ridge, 0.0, 1.0), 6.0);
        float topMask = clamp(vNormalW.y * 0.8 + 0.2, 0.0, 1.0);
        gl_FragColor = vec4(uBase + uCaustic * caustic * 0.85 * topMask, 1.0);
      }
    `,
  });
  return {
    material: mat,
    update: (timeSec: number) => {
      uniforms.uTime.value = timeSec;
    },
  };
}

/**
 * Translucent backlit Subsurface Scattering (SSS) material for tattered flags, leaves, canvas & fabric.
 */
export function createSubsurfaceMaterial(opts: {
  color?: number;
  subsurfaceColor?: number;
  lightDirection?: [number, number, number];
  power?: number;
  intensity?: number;
} = {}) {
  const ld = new THREE.Vector3(...(opts.lightDirection ?? [4, 6, 4])).normalize();
  const uniforms = {
    uColor: { value: new THREE.Color(opts.color ?? 0xd97706) },
    uSssColor: { value: new THREE.Color(opts.subsurfaceColor ?? 0xfde68a) },
    uLightDir: { value: ld },
    uPower: { value: opts.power ?? 2.6 },
    uIntensity: { value: opts.intensity ?? 1.25 },
  };
  return new THREE.ShaderMaterial({
    uniforms,
    side: THREE.DoubleSide,
    vertexShader: `
      varying vec3 vNormalW;
      varying vec3 vWorldPos;
      void main() {
        vNormalW = normalize((modelMatrix * vec4(normal, 0.0)).xyz);
        vec4 wp = modelMatrix * vec4(position, 1.0);
        vWorldPos = wp.xyz;
        gl_Position = projectionMatrix * viewMatrix * wp;
      }
    `,
    fragmentShader: `
      uniform vec3 uColor;
      uniform vec3 uSssColor;
      uniform vec3 uLightDir;
      uniform float uPower;
      uniform float uIntensity;
      varying vec3 vNormalW;
      varying vec3 vWorldPos;
      void main() {
        vec3 N = normalize(vNormalW);
        vec3 V = normalize(cameraPosition - vWorldPos);
        vec3 L = normalize(uLightDir);
        float wrapDiff = clamp((dot(N, L) + 0.35) / 1.35, 0.0, 1.0);
        vec3 backVec = normalize(L + N * 0.45);
        float sss = pow(clamp(dot(V, -backVec), 0.0, 1.0), uPower) * uIntensity;
        vec3 col = uColor * (0.22 + wrapDiff * 0.78) + uSssColor * sss;
        gl_FragColor = vec4(col, 1.0);
      }
    `,
  });
}

/**
 * View-angle Fresnel grazing rim material tracing metallic spikes, helmets & silhouettes.
 */
export function createFresnelRimMaterial(opts: {
  baseColor?: number;
  rimColor?: number;
  rimPower?: number;
  rimIntensity?: number;
} = {}) {
  return new THREE.ShaderMaterial({
    uniforms: {
      uBase: { value: new THREE.Color(opts.baseColor ?? 0x1e293b) },
      uRim: { value: new THREE.Color(opts.rimColor ?? 0x38bdf8) },
      uPower: { value: opts.rimPower ?? 3.2 },
      uIntensity: { value: opts.rimIntensity ?? 1.4 },
    },
    vertexShader: `
      varying vec3 vNormalW;
      varying vec3 vWorldPos;
      void main() {
        vNormalW = normalize((modelMatrix * vec4(normal, 0.0)).xyz);
        vec4 wp = modelMatrix * vec4(position, 1.0);
        vWorldPos = wp.xyz;
        gl_Position = projectionMatrix * viewMatrix * wp;
      }
    `,
    fragmentShader: `
      uniform vec3 uBase;
      uniform vec3 uRim;
      uniform float uPower;
      uniform float uIntensity;
      varying vec3 vNormalW;
      varying vec3 vWorldPos;
      void main() {
        vec3 N = normalize(vNormalW);
        vec3 V = normalize(cameraPosition - vWorldPos);
        float fresnel = pow(1.0 - max(dot(N, V), 0.0), uPower);
        float key = max(dot(N, normalize(vec3(0.5, 0.8, 0.4))), 0.0);
        vec3 col = uBase * (0.25 + 0.75 * key) + uRim * fresnel * uIntensity;
        gl_FragColor = vec4(col, 1.0);
      }
    `,
  });
}

/**
 * Soft additive Volumetric God-Ray light shaft cone for morning mist or canyon sunbeams.
 */
export function createVolumetricShaftCone(opts: {
  topRadius?: number;
  bottomRadius?: number;
  height?: number;
  color?: number;
  opacity?: number;
} = {}): THREE.Mesh {
  const geo = new THREE.CylinderGeometry(opts.topRadius ?? 0.35, opts.bottomRadius ?? 2.4, opts.height ?? 9, 28, 1, true);
  const mat = new THREE.ShaderMaterial({
    transparent: true,
    depthWrite: false,
    side: THREE.DoubleSide,
    blending: THREE.AdditiveBlending,
    uniforms: {
      uColor: { value: new THREE.Color(opts.color ?? 0xfef3c7) },
      uOpacity: { value: opts.opacity ?? 0.16 },
    },
    vertexShader: `
      varying vec2 vUv;
      varying vec3 vNormalW;
      varying vec3 vWorldPos;
      void main() {
        vUv = uv;
        vNormalW = normalize((modelMatrix * vec4(normal, 0.0)).xyz);
        vec4 wp = modelMatrix * vec4(position, 1.0);
        vWorldPos = wp.xyz;
        gl_Position = projectionMatrix * viewMatrix * wp;
      }
    `,
    fragmentShader: `
      uniform vec3 uColor;
      uniform float uOpacity;
      varying vec2 vUv;
      varying vec3 vNormalW;
      varying vec3 vWorldPos;
      void main() {
        vec3 V = normalize(cameraPosition - vWorldPos);
        float edge = pow(abs(dot(normalize(vNormalW), V)), 1.6);
        float vFade = smoothstep(0.0, 0.25, vUv.y) * smoothstep(1.0, 0.18, vUv.y);
        gl_FragColor = vec4(uColor, edge * vFade * uOpacity);
      }
    `,
  });
  return new THREE.Mesh(geo, mat);
}

/**
 * Procedural HDR blackbody fire shader mesh driven by `timeSec` so Bloom catches the bright core (anti-plastic flames).
 */
export function createProceduralFireMesh(opts: { radius?: number; height?: number } = {}) {
  const geo = new THREE.ConeGeometry(opts.radius ?? 0.55, opts.height ?? 1.9, 24, 32, true);
  geo.translate(0, (opts.height ?? 1.9) * 0.5, 0);
  const uniforms = {
    uTime: { value: 0 },
  };
  const mat = new THREE.ShaderMaterial({
    uniforms,
    transparent: true,
    depthWrite: false,
    side: THREE.DoubleSide,
    blending: THREE.AdditiveBlending,
    vertexShader: `
      uniform float uTime;
      varying vec2 vUv;
      void main() {
        vUv = uv;
        vec3 p = position;
        float sway = sin(uTime * 6.5 + p.y * 4.2) * 0.14 * uv.y;
        p.x += sway;
        p.z += cos(uTime * 5.2 + p.y * 3.8) * 0.1 * uv.y;
        gl_Position = projectionMatrix * modelViewMatrix * vec4(p, 1.0);
      }
    `,
    fragmentShader: `
      uniform float uTime;
      varying vec2 vUv;
      float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
      float noise(vec2 p) {
        vec2 i = floor(p); vec2 f = fract(p);
        vec2 u = f * f * (3.0 - 2.0 * f);
        return mix(mix(hash(i), hash(i + vec2(1,0)), u.x), mix(hash(i + vec2(0,1)), hash(i + vec2(1,1)), u.x), u.y);
      }
      void main() {
        vec2 uv = vUv;
        float turb = noise(vec2(uv.x * 6.0, uv.y * 5.0 - uTime * 3.4)) * 0.65
                   + noise(vec2(uv.x * 13.0, uv.y * 10.0 - uTime * 6.1)) * 0.35;
        float shape = (1.0 - uv.y) * 1.15 - (1.0 - turb) * 0.48;
        float core = clamp(shape * 1.8, 0.0, 1.0);
        vec3 deepRed = vec3(1.1, 0.18, 0.02);
        vec3 orange = vec3(2.0, 0.72, 0.08);
        vec3 whiteHot = vec3(2.9, 2.4, 1.5);
        vec3 col = mix(deepRed, orange, smoothstep(0.15, 0.55, core));
        col = mix(col, whiteHot, smoothstep(0.62, 0.95, core));
        float alpha = smoothstep(0.05, 0.35, shape) * (1.0 - smoothstep(0.75, 1.0, uv.y));
        gl_FragColor = vec4(col, alpha);
      }
    `,
  });
  const mesh = new THREE.Mesh(geo, mat);
  return {
    mesh,
    update: (timeSec: number) => {
      uniforms.uTime.value = timeSec;
    },
  };
}

export type StudioSurfaceKind =
  | 'asphalt'
  | 'wood'
  | 'anodized_metal'
  | 'brushed_metal'
  | 'pcb'
  | 'rubber'
  | 'stucco'
  | 'cutting_mat';

/**
 * Generates procedural FBM noise albedo variations, Sobel tangent normal maps, and calibrated
 * roughness grading maps for studio hardware, streets, metals, rubber, and electronics.
 */
export function createStudioSurfaceTextures(opts: {
  kind: StudioSurfaceKind;
  baseHex: number;
  size?: number;
  seed?: number;
  repeat?: [number, number];
  normalStrength?: number;
}): { map: THREE.DataTexture; normalMap: THREE.DataTexture; roughnessMap: THREE.DataTexture } {
  const size = opts.size ?? 128;
  const seed = opts.seed ?? 307;
  const [rx, ry] = opts.repeat ?? [2, 2];
  const base = new THREE.Color(opts.baseHex);
  const br = base.r * 255;
  const bg = base.g * 255;
  const bb = base.b * 255;

  const [minRough, maxRough, defaultStrength] =
    opts.kind === 'brushed_metal'
      ? [0.16, 0.34, 1.4]
      : opts.kind === 'anodized_metal'
        ? [0.22, 0.42, 1.2]
        : opts.kind === 'pcb'
          ? [0.34, 0.54, 1.8]
          : opts.kind === 'cutting_mat'
            ? [0.58, 0.78, 1.1]
            : opts.kind === 'wood'
              ? [0.56, 0.84, 2.2]
              : opts.kind === 'rubber'
                ? [0.78, 0.94, 2.6]
                : opts.kind === 'stucco'
                  ? [0.80, 0.95, 2.4]
                  : [0.82, 0.96, 3.0];

  const height = new Float32Array(size * size);
  const albedo = new Uint8Array(new ArrayBuffer(size * size * 4));
  const rough = new Uint8Array(new ArrayBuffer(size * size * 4));

  for (let y = 0; y < size; y++) {
    const v = y / size;
    for (let x = 0; x < size; x++) {
      const u = x / size;
      const idx = y * size + x;
      const idx4 = idx * 4;
      let h = 0.5;

      if (opts.kind === 'brushed_metal' || opts.kind === 'anodized_metal') {
        const streak = fbm2DTileable(u * 0.5, v * 10, 8, 3, seed);
        const micro = fbm2DTileable(u, v, 24, 2, seed + 17);
        h = streak * 0.72 + micro * 0.28;
      } else if (opts.kind === 'wood') {
        const warp = fbm2DTileable(u, v, 4, 3, seed) * 2.0;
        const rings = Math.sin((v * 12 + warp) * Math.PI * 2) * 0.5 + 0.5;
        h = rings * 0.72 + fbm2DTileable(u, v, 16, 2, seed + 19) * 0.28;
      } else {
        const macro = fbm2DTileable(u, v, 6, 3, seed);
        const grit = fbm2DTileable(u, v, 24, 3, seed + 29);
        h = macro * 0.5 + grit * 0.5;
      }

      height[idx] = h;
      const shade = 0.86 + h * 0.28;
      albedo[idx4] = Math.min(255, Math.max(0, Math.round(br * shade)));
      albedo[idx4 + 1] = Math.min(255, Math.max(0, Math.round(bg * shade)));
      albedo[idx4 + 2] = Math.min(255, Math.max(0, Math.round(bb * shade)));
      albedo[idx4 + 3] = 255;

      const rVal = minRough + (1 - h) * (maxRough - minRough);
      const rByte = Math.round(Math.min(1, Math.max(0.05, rVal)) * 255);
      rough[idx4] = rByte;
      rough[idx4 + 1] = rByte;
      rough[idx4 + 2] = rByte;
      rough[idx4 + 3] = 255;
    }
  }

  const wrap = (data: Uint8Array<ArrayBuffer>, isSrgb: boolean) => {
    const tex = new THREE.DataTexture(data, size, size, THREE.RGBAFormat);
    tex.wrapS = THREE.RepeatWrapping;
    tex.wrapT = THREE.RepeatWrapping;
    tex.repeat.set(rx, ry);
    tex.colorSpace = isSrgb ? THREE.SRGBColorSpace : THREE.NoColorSpace;
    tex.needsUpdate = true;
    return tex;
  };

  return {
    map: wrap(albedo, true),
    normalMap: buildNormalTextureFromHeight(height, size, opts.normalStrength ?? defaultStrength, rx, ry),
    roughnessMap: wrap(rough, false),
  };
}

/**
 * Synthesizes a procedural atmospheric HDRI sky dome + equirectangular PMREM environment map
 * so metallic/glossy PBR surfaces reflect crisp sky, sun glow, and ground bounce naturally.
 */
export function createProceduralHdriSky(
  renderer: THREE.WebGLRenderer,
  scene: THREE.Scene,
  opts: {
    zenithHex?: number;
    horizonHex?: number;
    groundHex?: number;
    sunDirection?: [number, number, number];
    radius?: number;
    addDome?: boolean;
  } = {}
): { dome: THREE.Mesh | null; envTexture: THREE.Texture; skyTexture: THREE.CanvasTexture } {
  const c = document.createElement('canvas');
  c.width = 512;
  c.height = 256;
  const ctx = c.getContext('2d')!;

  const zenith = new THREE.Color(opts.zenithHex ?? 0x2b6cb0);
  const horizon = new THREE.Color(opts.horizonHex ?? 0xdbeafe);
  const ground = new THREE.Color(opts.groundHex ?? 0x64748b);

  const grad = ctx.createLinearGradient(0, 0, 0, 256);
  grad.addColorStop(0.0, `#${zenith.getHexString()}`);
  grad.addColorStop(0.46, `#${horizon.getHexString()}`);
  grad.addColorStop(0.51, '#fef3c7');
  grad.addColorStop(0.62, `#${ground.getHexString()}`);
  grad.addColorStop(1.0, '#1e293b');
  ctx.fillStyle = grad;
  ctx.fillRect(0, 0, 512, 256);

  // Soft sun disc + atmospheric corona
  const sun = new THREE.Vector3(...(opts.sunDirection ?? [0.55, 0.52, -0.65])).normalize();
  const sunU = (Math.atan2(sun.z, sun.x) / (Math.PI * 2) + 0.5) * 512;
  const sunV = (Math.acos(Math.max(-1, Math.min(1, sun.y))) / Math.PI) * 256;
  const sunG = ctx.createRadialGradient(sunU, sunV, 3, sunU, sunV, 88);
  sunG.addColorStop(0, 'rgba(255, 251, 235, 1.0)');
  sunG.addColorStop(0.2, 'rgba(254, 240, 138, 0.65)');
  sunG.addColorStop(0.65, 'rgba(253, 224, 71, 0.14)');
  sunG.addColorStop(1, 'rgba(253, 224, 71, 0.0)');
  ctx.fillStyle = sunG;
  ctx.fillRect(0, 0, 512, 256);

  const skyTexture = new THREE.CanvasTexture(c);
  skyTexture.mapping = THREE.EquirectangularReflectionMapping;
  skyTexture.colorSpace = THREE.SRGBColorSpace;

  const pmrem = new THREE.PMREMGenerator(renderer);
  const envTexture = pmrem.fromEquirectangular(skyTexture).texture;
  pmrem.dispose();
  scene.environment = envTexture;

  let dome: THREE.Mesh | null = null;
  if (opts.addDome !== false) {
    dome = new THREE.Mesh(
      new THREE.SphereGeometry(opts.radius ?? 55, 32, 20),
      new THREE.MeshBasicMaterial({ map: skyTexture, side: THREE.BackSide, depthWrite: false })
    );
    scene.add(dome);
  }

  return { dome, envTexture, skyTexture };
}

/**
 * Soft multi-stop radial ambient occlusion contact decal to seat wheels, props, and structures firmly.
 */
export function createContactAoShadow(opts: {
  width?: number;
  depth?: number;
  opacity?: number;
} = {}): THREE.Mesh {
  const c = document.createElement('canvas');
  c.width = 128;
  c.height = 128;
  const ctx = c.getContext('2d')!;
  const grad = ctx.createRadialGradient(64, 64, 8, 64, 64, 62);
  grad.addColorStop(0, 'rgba(10, 14, 22, 0.72)');
  grad.addColorStop(0.5, 'rgba(10, 14, 22, 0.34)');
  grad.addColorStop(1, 'rgba(10, 14, 22, 0.0)');
  ctx.fillStyle = grad;
  ctx.fillRect(0, 0, 128, 128);
  const tex = new THREE.CanvasTexture(c);
  const mesh = new THREE.Mesh(
    new THREE.PlaneGeometry(opts.width ?? 2.8, opts.depth ?? 2.8),
    new THREE.MeshBasicMaterial({
      map: tex,
      transparent: true,
      opacity: opts.opacity ?? 0.65,
      depthWrite: false,
    })
  );
  mesh.rotation.x = -Math.PI / 2;
  return mesh;
}

/**
 * Velocity-driven motion-blur speed streak ribbons for high-velocity driving or flight passes.
 */
export function createMotionBlurStreakGroup(opts: {
  count?: number;
  colorHex?: number;
  length?: number;
} = {}) {
  const count = opts.count ?? 14;
  const group = new THREE.Group();
  const rng = seededRandom(77);
  const mat = new THREE.MeshBasicMaterial({
    color: opts.colorHex ?? 0xf8fafc,
    transparent: true,
    opacity: 0.0,
    depthWrite: false,
    blending: THREE.AdditiveBlending,
    side: THREE.DoubleSide,
  });
  const baseLen = opts.length ?? 2.4;
  const items: Array<{ mesh: THREE.Mesh; speed: number; offset: number }> = [];
  for (let i = 0; i < count; i++) {
    const m = new THREE.Mesh(new THREE.PlaneGeometry(baseLen * (0.5 + rng() * 0.7), 0.012 + rng() * 0.012), mat);
    m.position.set((rng() - 0.5) * 4, 0.35 + rng() * 2.2, (rng() - 0.5) * 3.2);
    group.add(m);
    items.push({ mesh: m, speed: 5 + rng() * 8, offset: rng() * 10 });
  }
  return {
    group,
    update: (timeSec: number, intensity: number) => {
      const clamped = Math.max(0, Math.min(1, intensity));
      mat.opacity = clamped * 0.14;
      group.visible = clamped > 0.02;
      if (!group.visible) return;
      for (const it of items) {
        it.mesh.position.x = (((timeSec * it.speed + it.offset) % 8) - 4);
      }
    },
  };
}

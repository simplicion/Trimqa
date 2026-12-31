import * as THREE from 'three';
import { RoomEnvironment } from 'three/examples/jsm/environments/RoomEnvironment.js';
import { GLTFLoader, type GLTF } from 'three/examples/jsm/loaders/GLTFLoader.js';
import { EffectComposer } from 'three/examples/jsm/postprocessing/EffectComposer.js';
import { RenderPass } from 'three/examples/jsm/postprocessing/RenderPass.js';
import { UnrealBloomPass } from 'three/examples/jsm/postprocessing/UnrealBloomPass.js';
import { ShaderPass } from 'three/examples/jsm/postprocessing/ShaderPass.js';
import { OutputPass } from 'three/examples/jsm/postprocessing/OutputPass.js';

/**
 * Calibrated semi-realistic engineering & cutaway stage helper (30–60 m scene scale,
 * sun-behind-camera azimuth rule so lit faces look directly at the lens, and IBL reflections).
 */
export interface RealStageOptions {
  backgroundHex?: number;
  fogHex?: number;
  fogDensity?: number;
  toneMappingExposure?: number;
  envIntensity?: number;
  sunAzimuthOffsetRad?: number;
  sunElevationRad?: number;
  sunIntensity?: number;
  skyTopHex?: number;
  skyHorizonHex?: number;
  groundBounceHex?: number;
  stageScaleMeters?: number;
}

export interface RealStageHandle {
  renderer: THREE.WebGLRenderer;
  scene: THREE.Scene;
  camera: THREE.PerspectiveCamera;
  sunLight: THREE.DirectionalLight;
  hemiLight: THREE.HemisphereLight;
  fillLight: THREE.DirectionalLight;
  updateSunBehindCamera: (focusTarget?: THREE.Vector3) => void;
  dispose: () => void;
}

/**
 * Creates a calibrated physical PBR stage (`30–60 m` architecture scale) with equirectangular/PMREM
 * environment reflections and automatic sun-behind-camera azimuth alignment.
 */
export function createRealStage(
  canvas: HTMLCanvasElement,
  width: number,
  height: number,
  opts: RealStageOptions = {}
): RealStageHandle {
  const renderer = new THREE.WebGLRenderer({
    canvas,
    antialias: true,
    alpha: false,
    powerPreference: 'default',
    preserveDrawingBuffer: true,
  });
  renderer.setSize(width, height, false);
  renderer.setPixelRatio(1);
  renderer.shadowMap.enabled = true;
  renderer.shadowMap.type = THREE.PCFSoftShadowMap;
  renderer.toneMapping = THREE.ACESFilmicToneMapping;
  renderer.toneMappingExposure = opts.toneMappingExposure ?? 1.06;
  renderer.outputColorSpace = THREE.SRGBColorSpace;

  const scene = new THREE.Scene();
  const bg = opts.backgroundHex ?? 0x87b5d8;
  scene.background = new THREE.Color(bg);
  if ((opts.fogDensity ?? 0.0085) > 0) {
    scene.fog = new THREE.FogExp2(opts.fogHex ?? bg, opts.fogDensity ?? 0.0085);
  }
  scene.environmentIntensity = opts.envIntensity ?? 0.9;

  const pmrem = new THREE.PMREMGenerator(renderer);
  const envTex = pmrem.fromScene(new RoomEnvironment(), 0.04).texture;
  scene.environment = envTex;
  pmrem.dispose();

  const scale = Math.max(12, opts.stageScaleMeters ?? 40);
  const camera = new THREE.PerspectiveCamera(42, width / height, 0.1, scale * 6);
  camera.position.set(scale * 0.28, scale * 0.16, scale * 0.42);
  camera.lookAt(0, scale * 0.06, 0);

  const hemiLight = new THREE.HemisphereLight(
    opts.skyTopHex ?? 0xdbeafe,
    opts.groundBounceHex ?? 0x78716c,
    0.72
  );
  scene.add(hemiLight);

  const sunLight = new THREE.DirectionalLight(0xfff4d6, opts.sunIntensity ?? 2.6);
  sunLight.castShadow = true;
  sunLight.shadow.mapSize.set(2048, 2048);
  const frustum = scale * 0.55;
  sunLight.shadow.camera.near = 0.5;
  sunLight.shadow.camera.far = scale * 3.2;
  sunLight.shadow.camera.left = -frustum;
  sunLight.shadow.camera.right = frustum;
  sunLight.shadow.camera.top = frustum;
  sunLight.shadow.camera.bottom = -frustum;
  sunLight.shadow.bias = -0.0004;
  sunLight.shadow.normalBias = 0.03;
  scene.add(sunLight);
  scene.add(sunLight.target);

  const fillLight = new THREE.DirectionalLight(0x93c5fd, 0.55);
  fillLight.position.set(-scale * 0.5, scale * 0.28, -scale * 0.35);
  scene.add(fillLight);

  const updateSunBehindCamera = (focusTarget = new THREE.Vector3(0, 0, 0)) => {
    const camDir = new THREE.Vector3().subVectors(camera.position, focusTarget);
    camDir.y = 0;
    if (camDir.lengthSq() < 1e-4) camDir.set(0, 0, 1);
    camDir.normalize();
    const azOffset = opts.sunAzimuthOffsetRad ?? Math.PI / 4; // 35-55 deg off camera-to-subject axis
    const el = opts.sunElevationRad ?? 0.62;
    const dist = scale * 0.9;
    const horiz = Math.cos(el) * dist;
    const rx = camDir.x * Math.cos(azOffset) - camDir.z * Math.sin(azOffset);
    const rz = camDir.x * Math.sin(azOffset) + camDir.z * Math.cos(azOffset);
    sunLight.position.set(
      focusTarget.x + rx * horiz,
      focusTarget.y + Math.sin(el) * dist,
      focusTarget.z + rz * horiz
    );
    sunLight.target.position.copy(focusTarget);
    sunLight.target.updateMatrixWorld();
  };

  updateSunBehindCamera();

  return {
    renderer,
    scene,
    camera,
    sunLight,
    hemiLight,
    fillLight,
    updateSunBehindCamera,
    dispose: () => {
      envTex.dispose();
      renderer.dispose();
    },
  };
}

/**
 * Animated dual-wave procedural water plane calibrated for engineering cutaways & outdoor builds.
 */
export function createRealWater(opts: {
  width?: number;
  depth?: number;
  y?: number;
  deepHex?: number;
  shallowHex?: number;
  waveHeight?: number;
} = {}) {
  const width = opts.width ?? 42;
  const depth = opts.depth ?? 42;
  const uniforms = {
    uTime: { value: 0 },
    uWave: { value: opts.waveHeight ?? 0.14 },
    uDeep: { value: new THREE.Color(opts.deepHex ?? 0x0b3b59) },
    uShallow: { value: new THREE.Color(opts.shallowHex ?? 0x228be6) },
  };
  const geo = new THREE.PlaneGeometry(width, depth, 64, 64);
  geo.rotateX(-Math.PI / 2);
  const mat = new THREE.ShaderMaterial({
    uniforms,
    transparent: true,
    vertexShader: `
      uniform float uTime;
      uniform float uWave;
      varying float vElev;
      varying vec2 vUv;
      void main() {
        vUv = uv;
        vec3 p = position;
        float w1 = sin(p.x * 0.55 + uTime * 1.4) * cos(p.z * 0.45 - uTime * 1.1);
        float w2 = sin(p.x * 1.35 - uTime * 2.1 + p.z * 0.9) * 0.35;
        float elev = (w1 + w2) * uWave;
        p.y += elev;
        vElev = elev;
        gl_Position = projectionMatrix * modelViewMatrix * vec4(p, 1.0);
      }
    `,
    fragmentShader: `
      uniform vec3 uDeep;
      uniform vec3 uShallow;
      uniform float uWave;
      varying float vElev;
      varying vec2 vUv;
      void main() {
        float crest = clamp((vElev / max(0.01, uWave)) * 0.5 + 0.5, 0.0, 1.0);
        vec3 col = mix(uDeep, uShallow, crest);
        float glint = smoothstep(0.76, 0.98, crest) * 0.32;
        gl_FragColor = vec4(col + vec3(glint), 0.86);
      }
    `,
  });
  const mesh = new THREE.Mesh(geo, mat);
  mesh.position.y = opts.y ?? 0;
  mesh.receiveShadow = true;
  return {
    mesh,
    update: (timeSec: number) => {
      uniforms.uTime.value = timeSec;
    },
  };
}

/**
 * Postprocessing pipeline matching `RealPost`: RenderPass + high-threshold HDR Bloom (>2.5) + subtle grade.
 */
export function createRealPost(
  renderer: THREE.WebGLRenderer,
  scene: THREE.Scene,
  camera: THREE.Camera,
  width: number,
  height: number,
  opts: {
    bloomThreshold?: number;
    bloomStrength?: number;
    bloomRadius?: number;
    contrast?: number;
    saturation?: number;
  } = {}
) {
  const composer = new EffectComposer(renderer);
  composer.addPass(new RenderPass(scene, camera));
  const bloom = new UnrealBloomPass(
    new THREE.Vector2(width, height),
    opts.bloomStrength ?? 0.32,
    opts.bloomRadius ?? 0.35,
    opts.bloomThreshold ?? 2.5
  );
  composer.addPass(bloom);
  const gradePass = new ShaderPass({
    uniforms: {
      tDiffuse: { value: null },
      uContrast: { value: opts.contrast ?? 1.05 },
      uSaturation: { value: opts.saturation ?? 1.08 },
    },
    vertexShader: `varying vec2 vUv; void main(){ vUv = uv; gl_Position = projectionMatrix * modelViewMatrix * vec4(position, 1.0); }`,
    fragmentShader: `
      uniform sampler2D tDiffuse;
      uniform float uContrast;
      uniform float uSaturation;
      varying vec2 vUv;
      void main() {
        vec4 c = texture2D(tDiffuse, vUv);
        vec3 col = (c.rgb - 0.5) * uContrast + 0.5;
        float luma = dot(col, vec3(0.2126, 0.7152, 0.0722));
        col = mix(vec3(luma), col, uSaturation);
        gl_FragColor = vec4(clamp(col, 0.0, 1.0), c.a);
      }
    `,
  });
  composer.addPass(gradePass);
  composer.addPass(new OutputPass());
  return {
    composer,
    render: () => composer.render(),
    dispose: () => composer.dispose(),
  };
}

/**
 * Engineering animated pipe along a 3D CatmullRomCurve3 spline with smooth assembly growth.
 */
export function createAnimatedPipe(opts: {
  points: [number, number, number][];
  radius?: number;
  colorHex?: number;
  metalness?: number;
  roughness?: number;
}) {
  const vectors = opts.points.map(([x, y, z]) => new THREE.Vector3(x, y, z));
  const curve = new THREE.CatmullRomCurve3(vectors);
  const segs = Math.max(24, vectors.length * 14);
  const geo = new THREE.TubeGeometry(curve, segs, opts.radius ?? 0.14, 12, false);
  const mat = new THREE.MeshStandardMaterial({
    color: opts.colorHex ?? 0x94a3b8,
    metalness: opts.metalness ?? 0.75,
    roughness: opts.roughness ?? 0.28,
  });
  const mesh = new THREE.Mesh(geo, mat);
  mesh.castShadow = true;
  mesh.receiveShadow = true;
  const totalIndices = geo.index ? geo.index.count : geo.attributes.position.count;
  return {
    mesh,
    curve,
    setProgress: (u: number) => {
      const clamped = Math.max(0, Math.min(1, u));
      geo.setDrawRange(0, Math.round(totalIndices * clamped));
    },
  };
}

/**
 * Animated directional flow arrows marching cleanly along any 3D curve (liquid, steam, voltage).
 */
export function createFlowArrows(opts: {
  curve: THREE.Curve<THREE.Vector3>;
  count?: number;
  colorHex?: number;
  emissiveHex?: number;
  scale?: number;
  speed?: number;
}) {
  const count = opts.count ?? 8;
  const s = opts.scale ?? 0.16;
  const speed = opts.speed ?? 0.35;
  const group = new THREE.Group();
  const geo = new THREE.ConeGeometry(s * 0.7, s * 1.9, 8);
  geo.rotateX(Math.PI / 2);
  const mat = new THREE.MeshStandardMaterial({
    color: opts.colorHex ?? 0x38bdf8,
    emissive: opts.emissiveHex ?? 0x0284c7,
    emissiveIntensity: 0.9,
    roughness: 0.25,
    metalness: 0.2,
  });
  const arrows: THREE.Mesh[] = [];
  for (let i = 0; i < count; i++) {
    const m = new THREE.Mesh(geo, mat);
    group.add(m);
    arrows.push(m);
  }
  const pos = new THREE.Vector3();
  const tan = new THREE.Vector3();
  const lookAtVec = new THREE.Vector3();
  return {
    group,
    update: (timeSec: number) => {
      for (let i = 0; i < count; i++) {
        const u = ((timeSec * speed + i / count) % 1 + 1) % 1;
        opts.curve.getPointAt(u, pos);
        opts.curve.getTangentAt(u, tan);
        const arrow = arrows[i];
        arrow.position.copy(pos);
        lookAtVec.copy(pos).add(tan);
        arrow.lookAt(lookAtVec);
      }
    },
  };
}

/**
 * Deterministic overshoot DropIn placement curve for Build-It-Up engineering explainers.
 */
export function computeDropInTransform(opts: {
  frame: number;
  startFrame: number;
  durationFrames?: number;
  dropHeight?: number;
}): { yOffset: number; scale: number; visible: boolean } {
  const dur = Math.max(4, opts.durationFrames ?? 18);
  const raw = (opts.frame - opts.startFrame) / dur;
  if (raw < 0) {
    return { yOffset: opts.dropHeight ?? 4.0, scale: 0.001, visible: false };
  }
  const t = Math.min(1, raw);
  const c1 = 1.70158;
  const c3 = c1 + 1;
  const easeOutBack = 1 + c3 * Math.pow(t - 1, 3) + c1 * Math.pow(t - 1, 2);
  const settle = Math.min(1, Math.max(0, 1 - Math.pow(1 - t, 3)));
  return {
    yOffset: (opts.dropHeight ?? 4.0) * (1 - settle),
    scale: Math.max(0.01, easeOutBack),
    visible: true,
  };
}

/**
 * Loads a GLB/GLTF asset (such as /opt/3d-assets/sailor.glb or Blender outputs) cleanly.
 */
export function loadGltfAsset(url: string): Promise<GLTF> {
  const loader = new GLTFLoader();
  return loader.loadAsync(url);
}

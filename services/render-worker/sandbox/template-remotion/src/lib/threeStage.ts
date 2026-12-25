import * as THREE from 'three';
import { RoomEnvironment } from 'three/examples/jsm/environments/RoomEnvironment.js';
import { EffectComposer } from 'three/examples/jsm/postprocessing/EffectComposer.js';
import { RenderPass } from 'three/examples/jsm/postprocessing/RenderPass.js';
import { UnrealBloomPass } from 'three/examples/jsm/postprocessing/UnrealBloomPass.js';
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
  bloomThreshold?: number;
  bloomStrength?: number;
  bloomRadius?: number;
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
  if (opts.enableBloom !== false) {
    composer = new EffectComposer(renderer);
    composer.addPass(new RenderPass(scene, camera));
    const bloom = new UnrealBloomPass(
      new THREE.Vector2(width, height),
      opts.bloomStrength ?? 0.28,
      opts.bloomRadius ?? 0.35,
      opts.bloomThreshold ?? 0.88
    );
    composer.addPass(bloom);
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

// The 3D styles drawn on the GPU (Video/SceneKitVideoRenderer.swift) with three.js on the RTX: the same
// sets, jointed characters, pixel sprites and camera as the CPU renderer — every piece of them from the
// original Core — lit as SceneKit lit them: cel bands and ink outlines for the 3D animation look,
// physically based materials for HD-2D and the realistic look, the sun's soft shadows, linear fog, a
// reflecting water floor, and an exposure metered from frame to frame like a camera. The sky is left
// transparent: the compositor paints the Core's sky behind it.
import * as THREE from 'three';
import { mergeGeometries } from 'three/examples/jsm/utils/BufferGeometryUtils.js';
import { Reflector } from 'three/examples/jsm/objects/Reflector.js';
import { FINISH, type GpuFrame, type GpuMesh, type GpuRig, type GpuShot, type GpuSprite } from '../../shared/video';

const f32 = (b: Uint8Array) => new Float32Array(b.buffer, b.byteOffset, b.byteLength >> 2);
const u32 = (b: Uint8Array) => new Uint32Array(b.buffer, b.byteOffset, b.byteLength >> 2);
const srgb = (c: number[]) => new THREE.Color().setRGB(c[0] ?? 0, c[1] ?? 0, c[2] ?? 0, THREE.SRGBColorSpace);
const smooth = (a: number, b: number, x: number) => { const t = Math.min(Math.max((x - a) / (b - a), 0), 1); return t * t * (3 - 2 * t); };

/**
 * The cel shader's bands (SceneKitVideoRenderer.celShader) as three.js reads a toon gradient at
 * N·L × 0.5 + 0.5: light 0.45 past N·L 0.08–0.16, full past 0.5–0.58.
 */
function celRamp(): THREE.DataTexture {
  const n = 512;
  const data = new Uint8Array(n * 4);
  for (let i = 0; i < n; i++) {
    const ndl = ((i + 0.5) / n) * 2 - 1;
    const v = Math.round((0.45 * smooth(0.08, 0.16, ndl) + 0.55 * smooth(0.5, 0.58, ndl)) * 255);
    data.set([v, v, v, 255], i * 4);
  }
  const t = new THREE.DataTexture(data, n, 1, THREE.RGBAFormat);
  t.colorSpace = THREE.NoColorSpace;
  t.magFilter = THREE.LinearFilter;
  t.minFilter = THREE.LinearFilter;
  t.generateMipmaps = false;
  t.needsUpdate = true;
  return t;
}

interface ActorRig { parts: THREE.Mesh[]; outlines: THREE.Mesh[] }

export class Gpu3D {
  readonly canvas: HTMLCanvasElement;
  private renderer: THREE.WebGLRenderer;
  private scene = new THREE.Scene();
  private camera = new THREE.PerspectiveCamera(50, 16 / 9, 0.05, 3000);
  private sun = new THREE.DirectionalLight(0xffffff, 1);
  private ambient = new THREE.AmbientLight(0xffffff, 1);
  private fill = new THREE.DirectionalLight(0xffffff, 1);
  private ramp = celRamp();
  private geometries = new Map<string, THREE.BufferGeometry>();
  private materials = new Map<string, THREE.Material>();
  private outlineMaterials = new Map<number, THREE.Material>();
  private spriteTextures = new Map<string, THREE.DataTexture>();
  private spriteMaterials = new Map<string, THREE.MeshBasicMaterial>();
  private spriteGeometry: THREE.PlaneGeometry;
  private rigs = new Map<number, ActorRig>();
  private sprites = new Map<number, THREE.Mesh>();
  private set: THREE.Object3D[] = [];
  private reflector: Reflector | null = null;
  private shot: GpuShot | null = null;
  private meter = document.createElement('canvas');
  private meterCtx: CanvasRenderingContext2D;
  /** Exposure in the light's own units, metered from frame to frame like a camera. */
  exposure = 1;
  /** A correction asked for by the quality check (1 = none). */
  exposureBias = 1;
  private meterTarget = 0.42;
  private probeNeeded = true;
  /** Part of the video size the GPU draws at (the compositor enlarges it smoothly). */
  scale = 1;
  private recent: number[] = [];
  /** Seconds per GPU frame, averaged over the frames drawn so far. */
  averageSeconds = 0;
  private frames = 0;

  constructor(readonly width: number, readonly height: number, readonly style: string, private readonly log: (line: string) => void = () => undefined) {
    this.canvas = document.createElement('canvas');
    this.renderer = new THREE.WebGLRenderer({ canvas: this.canvas, alpha: true, antialias: true, preserveDrawingBuffer: true, powerPreference: 'high-performance' });
    this.renderer.setPixelRatio(1);
    this.renderer.setClearColor(0x000000, 0);
    this.renderer.outputColorSpace = THREE.SRGBColorSpace;
    this.renderer.toneMapping = THREE.NoToneMapping;
    this.renderer.shadowMap.enabled = true;
    this.renderer.shadowMap.type = THREE.PCFShadowMap;
    this.renderer.setSize(width, height, false);
    this.camera.near = 0.05;
    this.camera.far = 3000;
    this.meter.width = 32;
    this.meter.height = 18;
    this.meterCtx = this.meter.getContext('2d', { willReadFrequently: true })!;
    const plane = new THREE.PlaneGeometry(1, 1);
    // The plane's bottom edge at the feet.
    plane.translate(0, 0.5, 0);
    this.spriteGeometry = plane;
  }

  /** Whether this PC can draw the 3D styles on its GPU (WebGL2). */
  static available(): boolean {
    try { return !!document.createElement('canvas').getContext('webgl2'); } catch { return false; }
  }

  get skyExposure(): number { return this.exposure * this.exposureBias * (this.shot?.lightExposure ?? 1); }

  // Frames ---------------------------------------------------------------------------------------------

  /** The frame without its sky (transparent there), drawn on `canvas`. */
  render(frame: GpuFrame): HTMLCanvasElement {
    for (const m of frame.meshes) this.addMesh(m);
    if (frame.shot) this.buildShot(frame.shot);
    this.place(frame.camera);
    this.updateActors(frame);
    if (this.probeNeeded) {
      // A small first look at a new shot sets the exposure before the real frame.
      this.probeNeeded = false;
      this.renderer.setSize(96, 54, false);
      for (let i = 0; i < 2; i++) {
        this.applyLights(frame.tint);
        this.draw();
        this.measure(1);
      }
    }
    this.applyLights(frame.tint);
    const w = Math.max(16, Math.round(this.width * this.scale));
    const h = Math.max(16, Math.round(this.height * this.scale));
    this.renderer.setSize(w, h, false);
    const started = performance.now();
    this.draw();
    // Reading the meter waits for the GPU: the time includes the whole frame.
    this.measure(0.5);
    this.adapt((performance.now() - started) / 1000);
    return this.canvas;
  }

  private draw() {
    this.camera.aspect = this.width / this.height;
    this.camera.updateProjectionMatrix();
    this.fitShadow();
    this.renderer.render(this.scene, this.camera);
  }

  /**
   * A slow GPU (a virtual machine without one) draws smaller pictures rather than taking minutes per
   * video: half size above 0.6 s a frame, a third above 1.5 s.
   */
  private adapt(seconds: number) {
    this.frames++;
    this.averageSeconds += (seconds - this.averageSeconds) / this.frames;
    this.recent.push(seconds);
    if (this.recent.length > 3) this.recent.shift();
    if (this.recent.length !== 3) return;
    const mean = (this.recent[0]! + this.recent[1]! + this.recent[2]!) / 3;
    let next = this.scale;
    if (mean > 1.5 && this.scale > 0.34) next = Math.max(this.scale * 0.5, 0.34);
    else if (mean > 0.6 && this.scale > 0.5) next = 0.5;
    if (next !== this.scale) {
      this.log(`Video: the GPU takes ${mean.toFixed(2)} s a frame; drawing at ${Math.round(next * 100)}% size`);
      this.scale = next;
      this.recent = [];
    }
  }

  // Exposure ---------------------------------------------------------------------------------------------

  /** Measures the drawn (opaque) part of the frame and moves the exposure towards the place's target brightness. */
  private measure(damping: number) {
    const w = 32;
    const h = 18;
    const g = this.meterCtx;
    g.clearRect(0, 0, w, h);
    g.imageSmoothingEnabled = true;
    g.imageSmoothingQuality = 'low';
    g.drawImage(this.canvas, 0, 0, w, h);
    const px = g.getImageData(0, 0, w, h).data;
    let logSum = 0;
    let count = 0;
    for (let i = 0; i < w * h; i++) {
      const a = px[i * 4 + 3]! / 255;
      if (a <= 0.5) continue;
      // getImageData gives straight (not premultiplied) colour.
      const l = 0.2126 * (px[i * 4]! / 255) + 0.7152 * (px[i * 4 + 1]! / 255) + 0.0722 * (px[i * 4 + 2]! / 255);
      logSum += Math.log(Math.max(l, 0.004));
      count++;
    }
    if (count < (w * h) / 20) return;
    const average = Math.exp(logSum / count);
    // Display brightness goes as light^(1/2.2): scale the light by the ratio to the 2.2.
    let step = Math.pow(this.meterTarget / Math.max(average, 0.004), 2.2);
    step = Math.min(Math.max(step, 0.5), 2);
    step = Math.pow(step, damping);
    const maximum = this.shot?.linear ? 5 : 4;
    this.exposure = Math.min(Math.max(this.exposure * step, 0.35), maximum);
  }

  private applyLights(tint: number[]) {
    const s = this.shot;
    if (!s) return;
    const e = this.exposure * this.exposureBias * s.lightExposure;
    // SceneKit's intensity 1000 lights a white surface at full brightness; three.js divides by π.
    const k = Math.PI;
    if (s.linear) {
      this.sun.intensity = 1.3 * s.sunK * e * k;
      this.ambient.intensity = 0.62 * s.ambK * e * k;
      this.fill.intensity = 0.22 * s.ambK * e * k;
    } else {
      this.sun.intensity = 0.95 * s.sunK * e * k;
      this.ambient.intensity = 0.8 * s.ambK * e * k;
      this.fill.intensity = 0.3 * s.ambK * e * k;
    }
    // Sprites are not lit: they take the scene's light here.
    const t = new THREE.Color(tint[0]! * e, tint[1]! * e, tint[2]! * e);
    for (const m of this.spriteMaterials.values()) m.color.copy(t);
  }

  // The set ------------------------------------------------------------------------------------------------

  private addMesh(m: GpuMesh) {
    const g = new THREE.BufferGeometry();
    g.setAttribute('position', new THREE.BufferAttribute(f32(m.positions).slice(), 3));
    g.setAttribute('normal', new THREE.BufferAttribute(f32(m.normals).slice(), 3));
    g.setIndex(new THREE.BufferAttribute(u32(m.indices).slice(), 1));
    this.geometries.get(m.key)?.dispose();
    this.geometries.set(m.key, g);
  }

  private clearSet() {
    for (const o of this.set) {
      this.scene.remove(o);
      if (o instanceof THREE.Mesh && o.userData.ownGeometry) (o.geometry as THREE.BufferGeometry).dispose();
    }
    this.set = [];
    for (const r of this.rigs.values()) for (const n of [...r.parts, ...r.outlines]) this.scene.remove(n);
    this.rigs.clear();
    for (const n of this.sprites.values()) this.scene.remove(n);
    this.sprites.clear();
    if (this.reflector) { this.scene.remove(this.reflector); this.reflector.dispose(); this.reflector = null; }
  }

  private add(o: THREE.Object3D) { this.scene.add(o); this.set.push(o); }

  private buildShot(s: GpuShot) {
    this.clearSet();
    this.shot = s;
    this.probeNeeded = true;
    this.meterTarget = s.meterTarget;
    this.scene.fog = s.fogColor && s.fogEnd ? new THREE.Fog(srgb(s.fogColor), 0, s.fogEnd) : null;
    // Lights: the sun (shadows), the sky's ambient light, and the ground's light from below.
    this.sun.color.copy(srgb(s.sunColor));
    this.sun.castShadow = true;
    this.sun.shadow.mapSize.set(1024, 1024);
    this.sun.shadow.radius = 2;
    this.sun.shadow.intensity = s.shadowAlpha;
    this.sun.shadow.bias = -0.0005;
    this.sun.shadow.normalBias = 0.02;
    this.ambient.color.copy(srgb(s.ambientColor));
    this.fill.color.copy(srgb(s.fillColor));
    this.fill.castShadow = false;
    for (const l of [this.sun, this.ambient, this.fill, this.sun.target, this.fill.target]) if (!l.parent) this.scene.add(l);
    // The fill light shines straight up, from the ground.
    this.fill.position.set(0, -1, 0);
    this.fill.target.position.set(0, 0, 0);
    // Ground.
    if (s.terrain && this.geometries.has(s.terrain) && s.terrainColors) {
      const g = this.geometries.get(s.terrain)!.clone();
      g.setAttribute('color', new THREE.BufferAttribute(f32(s.terrainColors).slice(), 3));
      const mesh = new THREE.Mesh(g, this.material('#FFFFFF', FINISH.ground, true));
      mesh.receiveShadow = true;
      mesh.castShadow = false;
      mesh.userData.ownGeometry = true;
      this.add(mesh);
    }
    // Water: a floor at the water's height that reflects what stands over it.
    if (s.water) {
      const plane = new THREE.PlaneGeometry(6000, 6000);
      plane.rotateX(-Math.PI / 2);
      const water = new THREE.Mesh(plane, this.waterMaterial(s.water.color));
      water.position.y = s.water.level;
      water.receiveShadow = true;
      water.userData.ownGeometry = true;
      this.add(water);
      const reflector = new Reflector(new THREE.PlaneGeometry(6000, 6000), {
        textureWidth: Math.max(16, Math.round(this.width * 0.5)), textureHeight: Math.max(16, Math.round(this.height * 0.5)),
        clipBias: 0.003, shader: reflectionShader(s.water.reflectivity),
      });
      reflector.rotateX(-Math.PI / 2);
      reflector.position.y = s.water.level + 0.001;
      (reflector.material as THREE.ShaderMaterial).transparent = true;
      (reflector.material as THREE.ShaderMaterial).depthWrite = false;
      this.reflector = reflector;
      this.scene.add(reflector);
    }
    // Scenery, merged into a few draw calls: one per material, one per outline width.
    const byMaterial = new Map<string, THREE.BufferGeometry[]>();
    const byOutline = new Map<number, THREE.BufferGeometry[]>();
    const matrix = new THREE.Matrix4();
    for (const p of s.props) {
      const base = this.geometries.get(p.mesh);
      if (!base) continue;
      matrix.fromArray(p.matrix);
      const g = base.clone().applyMatrix4(matrix);
      const key = `${p.color}|${p.finish}`;
      byMaterial.set(key, [...(byMaterial.get(key) ?? []), g]);
      if (p.outline > 0) {
        const bucket = Math.max(1, Math.round(p.outline * 500));
        byOutline.set(bucket, [...(byOutline.get(bucket) ?? []), g]);
      }
    }
    for (const [key, list] of byMaterial) {
      const merged = mergeGeometries(list, false);
      if (!merged) continue;
      const [color, finish] = key.split('|');
      const mesh = new THREE.Mesh(merged, this.material(color!, Number(finish)));
      mesh.castShadow = true;
      mesh.receiveShadow = true;
      mesh.userData.ownGeometry = true;
      this.add(mesh);
    }
    for (const [bucket, list] of byOutline) {
      const merged = mergeGeometries(list, false);
      if (!merged) continue;
      const hull = new THREE.Mesh(merged, this.outlineMaterial(bucket / 500));
      hull.castShadow = false;
      hull.userData.ownGeometry = true;
      this.add(hull);
    }
    this.exposure = 1;
  }

  /** The sun's shadow covers what the camera sees up to 80 m (SceneKit fitted it the same way). */
  private fitShadow() {
    const s = this.shot;
    if (!s) return;
    const cam = this.camera;
    cam.updateMatrixWorld();
    const far = Math.min(80, cam.far);
    const tanY = Math.tan((cam.fov * Math.PI) / 360);
    const tanX = tanY * cam.aspect;
    const corners: THREE.Vector3[] = [];
    for (const d of [cam.near, far]) for (const sx of [-1, 1]) for (const sy of [-1, 1]) corners.push(new THREE.Vector3(sx * tanX * d, sy * tanY * d, -d).applyMatrix4(cam.matrixWorld));
    const center = corners.reduce((a, b) => a.add(b), new THREE.Vector3()).multiplyScalar(1 / corners.length);
    const toSun = new THREE.Vector3(s.toSun[0], s.toSun[1], s.toSun[2]).normalize();
    this.sun.position.copy(center).addScaledVector(toSun, 200);
    this.sun.target.position.copy(center);
    this.sun.updateMatrixWorld();
    this.sun.target.updateMatrixWorld();
    const up = Math.abs(toSun.y) > 0.99 ? new THREE.Vector3(0, 0, 1) : new THREE.Vector3(0, 1, 0);
    this.sun.shadow.camera.up.copy(up);
    const view = new THREE.Matrix4().lookAt(this.sun.position, center, up);
    const inverse = new THREE.Matrix4().makeBasis(
      new THREE.Vector3().setFromMatrixColumn(view, 0), new THREE.Vector3().setFromMatrixColumn(view, 1), new THREE.Vector3().setFromMatrixColumn(view, 2),
    ).invert();
    const box = new THREE.Box3();
    for (const c of corners) box.expandByPoint(c.clone().sub(this.sun.position).applyMatrix4(inverse));
    const shadowCam = this.sun.shadow.camera;
    shadowCam.left = box.min.x;
    shadowCam.right = box.max.x;
    shadowCam.bottom = box.min.y;
    shadowCam.top = box.max.y;
    // Everything between the sun's side of the view and its far end casts into it.
    shadowCam.near = 0.5;
    shadowCam.far = Math.max(-box.min.z, 1) + 10;
    shadowCam.updateProjectionMatrix();
  }

  private place(c: number[]) {
    this.camera.fov = c[6]!;
    this.camera.near = c[7]!;
    this.camera.position.set(c[0]!, c[1]!, c[2]!);
    this.camera.up.set(0, 1, 0);
    this.camera.lookAt(c[3]!, c[4]!, c[5]!);
  }

  // Characters ----------------------------------------------------------------------------------------------

  private updateActors(frame: GpuFrame) {
    const seen = new Set<number>();
    for (const sprite of frame.sprites) {
      seen.add(sprite.id);
      this.updateSprite(sprite);
    }
    const m = new THREE.Matrix4();
    for (const r of frame.rigs) {
      seen.add(r.id);
      const rig = this.rig(r);
      if (!rig) continue;
      const t = f32(r.transforms);
      for (let i = 0; i < rig.parts.length && (i + 1) * 16 <= t.length; i++) {
        m.fromArray(t, i * 16);
        for (const node of [rig.parts[i], rig.outlines[i]]) {
          if (!node) continue;
          node.matrix.copy(m);
          node.matrixWorldNeedsUpdate = true;
          node.visible = true;
        }
      }
    }
    // Characters off stage in this frame.
    for (const [id, r] of this.rigs) if (!seen.has(id)) for (const n of [...r.parts, ...r.outlines]) n.visible = false;
    for (const [id, n] of this.sprites) if (!seen.has(id)) n.visible = false;
  }

  private rig(r: GpuRig): ActorRig | null {
    const found = this.rigs.get(r.id);
    if (found) return found;
    if (!r.parts) return null;
    const parts: THREE.Mesh[] = [];
    const outlines: THREE.Mesh[] = [];
    for (const p of r.parts) {
      const g = this.geometries.get(p.mesh);
      if (!g) continue;
      const node = new THREE.Mesh(g, this.material(p.color, p.finish));
      node.matrixAutoUpdate = false;
      node.castShadow = true;
      node.receiveShadow = true;
      this.scene.add(node);
      parts.push(node);
      if (r.outline > 0) {
        const hull = new THREE.Mesh(g, this.outlineMaterial(r.outline));
        hull.matrixAutoUpdate = false;
        hull.castShadow = false;
        this.scene.add(hull);
        outlines.push(hull);
      }
    }
    const rig = { parts, outlines };
    this.rigs.set(r.id, rig);
    return rig;
  }

  private updateSprite(s: GpuSprite) {
    let node = this.sprites.get(s.id);
    if (!node) {
      node = new THREE.Mesh(this.spriteGeometry);
      node.castShadow = true;
      this.scene.add(node);
      this.sprites.set(s.id, node);
    }
    node.material = this.spriteMaterial(s);
    const perPixel = s.heightM / Math.max(s.rows, 1);
    node.scale.set(s.width * perPixel, s.height * perPixel, 1);
    node.position.set(s.position[0]!, s.position[1]!, s.position[2]!);
    // Billboard about the vertical axis: it turns to the camera, never tips.
    node.rotation.set(0, Math.atan2(this.camera.position.x - node.position.x, this.camera.position.z - node.position.z), 0);
    node.visible = true;
  }

  private spriteMaterial(s: GpuSprite): THREE.MeshBasicMaterial {
    const found = this.spriteMaterials.get(s.key);
    if (found) return found;
    let texture = this.spriteTextures.get(s.key);
    if (!texture && s.image) {
      // The core's pictures run top to bottom; textures bottom to top.
      const rows = new Uint8Array(s.image.byteLength);
      const stride = s.width * 4;
      for (let y = 0; y < s.height; y++) rows.set(s.image.subarray((s.height - 1 - y) * stride, (s.height - y) * stride), y * stride);
      texture = new THREE.DataTexture(rows, s.width, s.height, THREE.RGBAFormat);
      texture.colorSpace = THREE.SRGBColorSpace;
      texture.magFilter = THREE.NearestFilter;
      texture.minFilter = THREE.NearestFilter;
      texture.generateMipmaps = false;
      texture.needsUpdate = true;
      this.spriteTextures.set(s.key, texture);
    }
    const m = new THREE.MeshBasicMaterial({ map: texture ?? null, alphaTest: 0.5, side: THREE.DoubleSide, transparent: false });
    this.spriteMaterials.set(s.key, m);
    return m;
  }

  // Materials -------------------------------------------------------------------------------------------------

  private material(hex: string, finish: number, vertexColors = false): THREE.Material {
    const key = `${hex}|${finish}|${vertexColors}`;
    const found = this.materials.get(key);
    if (found) return found;
    const color = new THREE.Color(hex);
    let m: THREE.Material;
    if (finish === FINISH.emissive) {
      m = new THREE.MeshBasicMaterial({ color, side: THREE.DoubleSide });
    } else if (this.style === 'toon3D') {
      m = new THREE.MeshToonMaterial({ color, gradientMap: this.ramp, side: THREE.DoubleSide, vertexColors });
    } else {
      let roughness = 0.8;
      let metalness = 0;
      let glass = false;
      switch (finish) {
        case FINISH.metal: roughness = 0.32; metalness = 0.85; break;
        case FINISH.plastic: roughness = 0.42; break;
        case FINISH.glass: roughness = 0.06; glass = true; break;
        case FINISH.water: roughness = 0.1; break;
        case FINISH.stone: roughness = 0.9; break;
        case FINISH.wood: roughness = 0.75; break;
        case FINISH.ground: roughness = 0.95; break;
      }
      m = new THREE.MeshStandardMaterial({ color, roughness, metalness, side: THREE.DoubleSide, vertexColors, transparent: glass, opacity: glass ? 0.55 : 1, depthWrite: !glass });
    }
    this.materials.set(key, m);
    return m;
  }

  private waterMaterial(c: number[]): THREE.Material {
    const color = srgb(c);
    return this.style === 'toon3D'
      ? new THREE.MeshLambertMaterial({ color })
      : new THREE.MeshStandardMaterial({ color, roughness: 0.12, metalness: 0 });
  }

  /** The ink hull: the back faces, pushed out along their normals, in near-black. */
  private outlineMaterial(width: number): THREE.Material {
    // Widths in steps of 2 mm share a material.
    const bucket = Math.max(1, Math.round(width * 500));
    const found = this.outlineMaterials.get(bucket);
    if (found) return found;
    const m = new THREE.MeshBasicMaterial({ color: new THREE.Color().setRGB(0.07, 0.06, 0.09, THREE.SRGBColorSpace), side: THREE.BackSide });
    const outlineWidth = bucket / 500;
    m.onBeforeCompile = (shader) => {
      shader.vertexShader = shader.vertexShader.replace('#include <begin_vertex>', `#include <begin_vertex>\ntransformed += normalize(normal) * ${outlineWidth.toFixed(5)};`);
    };
    m.customProgramCacheKey = () => `outline-${bucket}`;
    this.outlineMaterials.set(bucket, m);
    return m;
  }

  dispose() {
    this.clearSet();
    for (const g of this.geometries.values()) g.dispose();
    for (const m of [...this.materials.values(), ...this.outlineMaterials.values(), ...this.spriteMaterials.values()]) m.dispose();
    for (const t of this.spriteTextures.values()) t.dispose();
    this.ramp.dispose();
    this.renderer.dispose();
  }
}

/** The water's reflection (SCNFloor): what stands over the water, mixed in at the floor's reflectivity. */
function reflectionShader(reflectivity: number) {
  return {
    name: 'KyoraWaterReflection',
    uniforms: { color: { value: null }, tDiffuse: { value: null }, textureMatrix: { value: null } },
    vertexShader: `
      uniform mat4 textureMatrix;
      varying vec4 vUv;
      #include <common>
      #include <logdepthbuf_pars_vertex>
      void main() {
        vUv = textureMatrix * vec4(position, 1.0);
        gl_Position = projectionMatrix * modelViewMatrix * vec4(position, 1.0);
        #include <logdepthbuf_vertex>
      }`,
    fragmentShader: `
      uniform sampler2D tDiffuse;
      varying vec4 vUv;
      #include <logdepthbuf_pars_fragment>
      void main() {
        #include <logdepthbuf_fragment>
        vec4 base = texture2DProj(tDiffuse, vUv);
        gl_FragColor = vec4(base.rgb, base.a * ${reflectivity.toFixed(3)});
        #include <tonemapping_fragment>
        #include <colorspace_fragment>
      }`,
  };
}

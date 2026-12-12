// The nano-particle entrance and exit of the 3D projection (about 2.4 s in, 1.4 s out):
//
//   enter: the wallpaper's core flashes → a jet of particles bursts from where it is on the screen →
//   they swirl in curl noise → settle on the grid lines, the emitter ring and every surface of every
//   object (sampled by area) → a glowing cross-section sweeps up from the floor and "prints" the real
//   meshes, while the particles it passes flare and burn out like sparks. A synthesized materialise
//   sound plays along.
//   exit: a glowing edge sweeps down through the objects, dissolving them into particles that swirl
//   and are drawn back into the core.
//   burst: a new object made while the space is open rises in a small burst of its own.
//
// The particles move on analytic paths computed in the vertex shader (start, swirl, target, the
// sweep), so a million of them cost one draw a frame; an RTX-class GPU gets 1,048,576 of them, other
// GPUs 262,144. Additive soft points give them their glow (the window is transparent, so there is no
// full-screen bloom pass).
import * as THREE from 'three';
import type { SpaceEngine } from './SpaceEngine';

const VERTEX = /* glsl */ `
attribute vec3 target;
attribute vec4 seed;
attribute vec3 tint;
uniform float uTime;      // seconds since the effect began
uniform float uMode;      // 0 enter, 1 exit, 2 burst
uniform vec3 uCore;       // where the particles come from (or go back to)
uniform float uSweepLo;
uniform float uSweepHi;
uniform float uSweepStart;
uniform float uSweepEnd;
uniform float uScale;     // point size for the viewport
varying vec3 vColor;
varying float vAlpha;

// Curl-like noise: three phase-shifted sine fields (cheap, smooth and divergence-free enough to swirl).
vec3 swirl(vec3 p, float t, float s) {
  return vec3(
    sin(p.y * 3.1 + t * 1.7 + s * 6.28) + sin(p.z * 2.3 - t * 1.3),
    sin(p.z * 2.7 + t * 1.5 + s * 3.14) + sin(p.x * 3.3 + t * 1.1),
    sin(p.x * 2.9 - t * 1.9 + s * 9.42) + sin(p.y * 2.1 + t * 1.6)
  ) * 0.5;
}

float sweepAt(float t) {
  float k = smoothstep(uSweepStart, uSweepEnd, t);
  return mix(uSweepLo, uSweepHi, k);
}

void main() {
  float t = uTime;
  vec3 p;
  float alpha;
  float glow = 0.0;
  vec3 dir = normalize(seed.yzw * 2.0 - 1.0 + vec3(0.0001));
  if (uMode < 0.5) {
    // Enter: out of the core, swirl, settle on the target, burn out when the sweep passes it.
    float born = 0.12 + seed.x * 0.3;
    float jet = clamp((t - born) / 0.55, 0.0, 1.0);
    vec3 out1 = uCore + dir * (0.05 + 0.55 * jet * (0.4 + seed.y)) + swirl(uCore + dir, t, seed.x) * 0.22 * jet;
    float settle = smoothstep(0.7 + seed.z * 0.4, 1.45 + seed.z * 0.45, t);
    p = mix(out1, target, settle) + swirl(target * 4.0, t * 2.0, seed.w) * 0.006 * (1.0 - settle * 0.7);
    float sweep = sweepAt(t);
    float past = smoothstep(0.0, 0.06, sweep - target.y);
    glow = exp(-pow((sweep - target.y) * 40.0, 2.0)) * step(uSweepStart, t);
    alpha = step(born, t) * (1.0 - past * smoothstep(0.0, 0.25, t - uSweepStart));
    p.y += past * 0.04 * seed.x;
  } else if (uMode < 1.5) {
    // Exit: the edge sweeps down; what it passes leaves as particles drawn back into the core.
    float sweep = mix(uSweepHi, uSweepLo, smoothstep(0.0, 0.7, t));
    float leave = clamp((t - (0.7 * (uSweepHi - target.y) / max(0.001, uSweepHi - uSweepLo))) / 0.65, 0.0, 1.0);
    float pull = smoothstep(0.0, 1.0, leave);
    vec3 mid = mix(target, uCore, pull) + swirl(target * 3.0, t * 1.5, seed.x) * 0.25 * sin(pull * 3.14159);
    p = mid;
    glow = exp(-pow((sweep - target.y) * 40.0, 2.0));
    alpha = step(0.001, leave) * (1.0 - smoothstep(0.85, 1.0, pull));
  } else {
    // Burst: a small cloud around the new object gathers onto it, then the sweep prints it.
    float settle = smoothstep(0.05 + seed.z * 0.2, 0.55 + seed.z * 0.25, t);
    vec3 from = target + dir * (0.12 + 0.25 * seed.y);
    p = mix(from, target, settle) + swirl(target * 5.0, t * 2.0, seed.w) * 0.01 * (1.0 - settle);
    float sweep = sweepAt(t);
    float past = smoothstep(0.0, 0.05, sweep - target.y);
    glow = exp(-pow((sweep - target.y) * 50.0, 2.0)) * step(uSweepStart, t);
    alpha = (1.0 - past * smoothstep(0.0, 0.2, t - uSweepStart)) * smoothstep(0.0, 0.08, t);
  }
  vec4 mv = modelViewMatrix * vec4(p, 1.0);
  gl_Position = projectionMatrix * mv;
  float size = (1.0 + glow * 2.5) * (0.6 + seed.x * 0.8);
  gl_PointSize = clamp(uScale * size / max(0.05, -mv.z), 1.0, 9.0);
  vColor = mix(tint, vec3(1.0), 0.35 + glow * 0.65);
  vAlpha = clamp(alpha, 0.0, 1.0) * (0.55 + glow);
}
`;

const FRAGMENT = /* glsl */ `
varying vec3 vColor;
varying float vAlpha;
void main() {
  vec2 c = gl_PointCoord - 0.5;
  float d = dot(c, c);
  if (d > 0.25) discard;
  float soft = exp(-d * 14.0);
  gl_FragColor = vec4(vColor * soft, vAlpha * soft);
}
`;

/** How many particles this GPU gets: a million on an RTX-class (discrete) GPU, 262,144 on others, and
 *  65,536 when WebGL is drawn in software (no usable GPU). */
export function particleBudget(renderer: THREE.WebGLRenderer): number {
  const gl = renderer.getContext();
  const info = gl.getExtension('WEBGL_debug_renderer_info');
  const name = String(info ? gl.getParameter(info.UNMASKED_RENDERER_WEBGL) : '').toLowerCase();
  if (/swiftshader|llvmpipe|software|basic render/.test(name)) return 65_536;
  return /rtx|geforce|radeon rx|arc a\d/.test(name) ? 1_048_576 : 262_144;
}

interface Target { positions: Float32Array; colors: Float32Array; lo: number; hi: number }

/** Points on the stage and on the objects' surfaces (by area), each with the colour it lands on. */
function sampleTargets(engine: SpaceEngine, count: number, ids: string[] | null): Target {
  const positions = new Float32Array(count * 3);
  const colors = new Float32Array(count * 3);
  const surfaces = engine.surfaces(ids);
  const cyan = new THREE.Color(0, 0.9, 1);
  // Triangles with their areas.
  const tris: { a: THREE.Vector3; b: THREE.Vector3; c: THREE.Vector3; area: number; color: THREE.Color }[] = [];
  let total = 0;
  for (const s of surfaces) {
    const g = s.mesh.geometry as THREE.BufferGeometry;
    const pos = g.getAttribute('position') as THREE.BufferAttribute;
    const index = g.getIndex();
    const m = s.mesh.matrixWorld;
    const n = index ? index.count : pos.count;
    for (let i = 0; i + 2 < n; i += 3) {
      const ia = index ? index.getX(i) : i, ib = index ? index.getX(i + 1) : i + 1, ic = index ? index.getX(i + 2) : i + 2;
      const a = new THREE.Vector3().fromBufferAttribute(pos, ia).applyMatrix4(m);
      const b = new THREE.Vector3().fromBufferAttribute(pos, ib).applyMatrix4(m);
      const c = new THREE.Vector3().fromBufferAttribute(pos, ic).applyMatrix4(m);
      const area = new THREE.Vector3().subVectors(b, a).cross(new THREE.Vector3().subVectors(c, a)).length() / 2;
      if (area <= 0) continue;
      total += area;
      tris.push({ a, b, c, area, color: s.color });
    }
  }
  const cumulative = new Float64Array(tris.length);
  let acc = 0;
  tris.forEach((t, i) => { acc += t.area; cumulative[i] = acc; });
  const onObjects = ids ? count : tris.length ? Math.floor(count * 0.72) : 0;
  const onRing = ids ? 0 : Math.floor(count * 0.06);
  let lo = Infinity, hi = -Infinity;
  let i = 0;
  const put = (x: number, y: number, z: number, c: THREE.Color) => {
    positions[i * 3] = x; positions[i * 3 + 1] = y; positions[i * 3 + 2] = z;
    colors[i * 3] = c.r; colors[i * 3 + 1] = c.g; colors[i * 3 + 2] = c.b;
    lo = Math.min(lo, y); hi = Math.max(hi, y);
    i++;
  };
  for (let k = 0; k < onObjects && tris.length; k++) {
    const r = Math.random() * total;
    let a = 0, b = tris.length - 1;
    while (a < b) { const mid = (a + b) >> 1; if (cumulative[mid] < r) a = mid + 1; else b = mid; }
    const t = tris[a];
    let u = Math.random(), v = Math.random();
    if (u + v > 1) { u = 1 - u; v = 1 - v; }
    put(t.a.x + (t.b.x - t.a.x) * u + (t.c.x - t.a.x) * v, t.a.y + (t.b.y - t.a.y) * u + (t.c.y - t.a.y) * v,
      t.a.z + (t.b.z - t.a.z) * u + (t.c.z - t.a.z) * v, t.color);
  }
  for (let k = 0; k < onRing; k++) {
    const a = Math.random() * Math.PI * 2;
    put(Math.cos(a) * 0.55, 0.001, -0.05 + Math.sin(a) * 0.55, cyan);
  }
  // The rest on the grid lines near the workspace (denser in the middle, as the lines fade outwards).
  while (i < count) {
    const along = (Math.random() * 2 - 1) * 1.6 * Math.sqrt(Math.random());
    const line = Math.round((Math.random() * 2 - 1) * 1.6 * Math.sqrt(Math.random()) / 0.1) * 0.1;
    if (Math.random() < 0.5) put(along, 0, line, cyan); else put(line, 0, along, cyan);
  }
  if (!Number.isFinite(lo)) { lo = 0; hi = 0.3; }
  return { positions, colors, lo, hi };
}

/** A short synthesized "materialise": a rising, filtered shimmer over a soft noise swell. */
function materialiseSound(reverse = false) {
  try {
    const ctx = new AudioContext();
    const now = ctx.currentTime;
    const len = reverse ? 1.3 : 2.3;
    const out = ctx.createGain();
    out.gain.setValueAtTime(0.0001, now);
    out.gain.exponentialRampToValueAtTime(0.18, now + 0.15);
    out.gain.exponentialRampToValueAtTime(0.0001, now + len);
    out.connect(ctx.destination);
    const noise = ctx.createBuffer(1, Math.floor(ctx.sampleRate * len), ctx.sampleRate);
    const data = noise.getChannelData(0);
    for (let i = 0; i < data.length; i++) data[i] = Math.random() * 2 - 1;
    const src = ctx.createBufferSource();
    src.buffer = noise;
    const band = ctx.createBiquadFilter();
    band.type = 'bandpass';
    band.Q.value = 6;
    band.frequency.setValueAtTime(reverse ? 4200 : 300, now);
    band.frequency.exponentialRampToValueAtTime(reverse ? 260 : 5200, now + len * 0.85);
    src.connect(band).connect(out);
    src.start(now);
    for (const [f, d] of [[440, 0], [660, 0.12], [990, 0.25]] as const) {
      const osc = ctx.createOscillator();
      const g = ctx.createGain();
      osc.type = 'sine';
      osc.frequency.setValueAtTime(reverse ? f * 2 : f, now + d);
      osc.frequency.exponentialRampToValueAtTime(reverse ? f * 0.5 : f * 2.2, now + len * 0.9);
      g.gain.setValueAtTime(0.0001, now + d);
      g.gain.exponentialRampToValueAtTime(0.05, now + d + 0.3);
      g.gain.exponentialRampToValueAtTime(0.0001, now + len);
      osc.connect(g).connect(out);
      osc.start(now + d);
      osc.stop(now + len);
    }
    setTimeout(() => void ctx.close(), (len + 0.3) * 1000);
  } catch { /* no audio: the picture alone */ }
}

export class Particles {
  private points: THREE.Points | null = null;
  private flash: THREE.Sprite | null = null;
  private material: THREE.ShaderMaterial | null = null;
  private start = 0;
  private duration = 0;
  private resolve: (() => void) | null = null;
  private budget: number;

  constructor(private readonly engine: SpaceEngine) {
    this.budget = particleBudget(engine.renderer);
  }

  /** Where a point of the page lies in the space, `depth` metres in front of the camera. */
  private unproject(from: { x: number; y: number } | undefined, depth: number): THREE.Vector3 {
    const cam = this.engine.camera;
    const r = this.engine.canvas.getBoundingClientRect();
    const x = from ? ((from.x - r.left) / r.width) * 2 - 1 : 0;
    const y = from ? -((from.y - r.top) / r.height) * 2 + 1 : 0;
    const ray = new THREE.Vector3(x, y, 0.5).unproject(cam).sub(cam.position).normalize();
    return cam.position.clone().add(ray.multiplyScalar(depth));
  }

  private build(target: Target, count: number, core: THREE.Vector3, mode: number, sweep: [number, number]) {
    this.clear();
    const g = new THREE.BufferGeometry();
    const seeds = new Float32Array(count * 4);
    for (let i = 0; i < seeds.length; i++) seeds[i] = Math.random();
    g.setAttribute('position', new THREE.BufferAttribute(target.positions, 3));
    g.setAttribute('target', new THREE.BufferAttribute(target.positions, 3));
    g.setAttribute('seed', new THREE.BufferAttribute(seeds, 4));
    g.setAttribute('tint', new THREE.BufferAttribute(target.colors, 3));
    this.material = new THREE.ShaderMaterial({
      vertexShader: VERTEX, fragmentShader: FRAGMENT, transparent: true, depthWrite: false, depthTest: mode !== 0,
      blending: THREE.AdditiveBlending,
      uniforms: {
        uTime: { value: 0 }, uMode: { value: mode }, uCore: { value: core }, uScale: { value: this.engine.renderer.getPixelRatio() * 3.2 },
        uSweepLo: { value: target.lo - 0.02 }, uSweepHi: { value: target.hi + 0.02 }, uSweepStart: { value: sweep[0] }, uSweepEnd: { value: sweep[1] },
      },
    });
    this.points = new THREE.Points(g, this.material);
    this.points.frustumCulled = false;
    this.points.renderOrder = 10;
    this.engine.scene.add(this.points);
  }

  private clear() {
    if (this.points) { this.engine.scene.remove(this.points); this.points.geometry.dispose(); this.material?.dispose(); }
    if (this.flash) { this.engine.scene.remove(this.flash); this.flash.material.dispose(); }
    this.points = null; this.flash = null; this.material = null;
  }

  private run(duration: number, step: (t: number) => void): Promise<void> {
    this.resolve?.();
    this.start = performance.now();
    this.duration = duration;
    return new Promise((resolve) => {
      this.resolve = resolve;
      this.engine.onFrame = (now) => {
        const t = (now - this.start) / 1000;
        if (this.material) this.material.uniforms.uTime.value = t;
        step(t);
        if (t >= this.duration) {
          this.engine.onFrame = undefined;
          this.clear();
          this.engine.setClip(null);
          this.engine.setStageOpacity(1);
          this.engine.invalidate();
          const r = this.resolve;
          this.resolve = null;
          r?.();
        }
      };
      this.engine.invalidate();
    });
  }

  /** The projection rises out of the core (at `from`, CSS px of this page; the middle when unknown). */
  enter(from?: { x: number; y: number }): Promise<void> {
    const core = this.unproject(from, Math.max(0.6, this.engine.distance * 0.75));
    const target = sampleTargets(this.engine, this.budget, null);
    this.build(target, this.budget, core, 0, [1.45, 2.3]);
    // The core's flash.
    const flashTexture = new THREE.CanvasTexture(radialGlow());
    this.flash = new THREE.Sprite(new THREE.SpriteMaterial({ map: flashTexture, color: 0x9ff6ff, transparent: true, blending: THREE.AdditiveBlending, depthWrite: false, depthTest: false }));
    this.flash.position.copy(core);
    this.flash.renderOrder = 11;
    this.engine.scene.add(this.flash);
    const clip = new THREE.Plane(new THREE.Vector3(0, -1, 0), target.lo - 0.02);
    this.engine.setClip(clip);
    this.engine.setStageOpacity(0);
    materialiseSound(false);
    return this.run(2.4, (t) => {
      if (this.flash) {
        const k = t < 0.12 ? t / 0.12 : Math.max(0, 1 - (t - 0.12) / 0.4);
        this.flash.material.opacity = k;
        this.flash.scale.setScalar(0.08 + 0.5 * k);
      }
      // The sweep line rises with the particles' burn-out: the meshes print below it.
      const k = THREE.MathUtils.smoothstep(t, 1.45, 2.3);
      clip.constant = THREE.MathUtils.lerp(target.lo - 0.02, target.hi + 0.02, k);
      this.engine.setStageOpacity(THREE.MathUtils.smoothstep(t, 1.0, 1.8));
    });
  }

  /** The projection sinks back into the core (at `to`, CSS px of this page). */
  exit(to?: { x: number; y: number }): Promise<void> {
    const core = this.unproject(to, Math.max(0.6, this.engine.distance * 0.75));
    const count = Math.min(this.budget, 524_288);
    const target = sampleTargets(this.engine, count, null);
    this.build(target, count, core, 1, [0, 0.7]);
    const clip = new THREE.Plane(new THREE.Vector3(0, -1, 0), target.hi + 0.02);
    this.engine.setClip(clip);
    materialiseSound(true);
    return this.run(1.4, (t) => {
      clip.constant = THREE.MathUtils.lerp(target.hi + 0.02, target.lo - 0.02, THREE.MathUtils.smoothstep(t, 0, 0.7));
      this.engine.setStageOpacity(1 - THREE.MathUtils.smoothstep(t, 0.3, 1.1));
    });
  }

  /** A new object rises in a small burst of particles while the space is open. */
  burst(id: string) {
    if (this.resolve) return; // the entrance or the exit is running: it carries the new object too
    const count = 60_000;
    const target = sampleTargets(this.engine, count, [id]);
    if (!Number.isFinite(target.lo)) return;
    this.build(target, count, new THREE.Vector3(), 2, [0.45, 0.95]);
    const clip = new THREE.Plane(new THREE.Vector3(0, -1, 0), target.lo - 0.02);
    this.engine.setClip(clip, [id]);
    void this.run(1.1, (t) => {
      clip.constant = THREE.MathUtils.lerp(target.lo - 0.02, target.hi + 0.02, THREE.MathUtils.smoothstep(t, 0.45, 0.95));
    });
  }

  dispose() {
    this.engine.onFrame = undefined;
    this.clear();
    this.resolve?.();
  }
}

/** A soft white disc for the core's flash. */
function radialGlow(): HTMLCanvasElement {
  const c = document.createElement('canvas');
  c.width = c.height = 128;
  const g = c.getContext('2d')!;
  const grad = g.createRadialGradient(64, 64, 0, 64, 64, 64);
  grad.addColorStop(0, 'rgba(255,255,255,1)');
  grad.addColorStop(0.25, 'rgba(160,245,255,0.8)');
  grad.addColorStop(1, 'rgba(0,230,255,0)');
  g.fillStyle = grad;
  g.fillRect(0, 0, 128, 128);
  return c;
}

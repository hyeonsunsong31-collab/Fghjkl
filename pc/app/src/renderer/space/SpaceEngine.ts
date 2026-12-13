// The 3D project space (Space3D/SceneController.swift's view side + ProjectSpaceView.swift), drawn with
// three.js instead of RealityKit: the orbit camera (field of view 50°, its limits and its 0.6 s glides),
// the three lights, the fading 0.1 m grid, the 0.55 m emitter ring, the objects with HoloMaterials, the
// framing that keeps every object in the part of the screen the HUD leaves free, and the pointer:
// drag an object to move it (in the plane facing the camera), drag empty space to orbit, Shift or the
// middle button to pan, the wheel over an object to scale it (elsewhere to zoom), Ctrl+wheel as a pinch,
// Q/E to turn the selection, a click to select, a double click to focus, the right button for the menu.
// The camera's hands work it as on the iPad: the reticle follows the index finger, a pinch grabs and
// drags, both hands pinching scale (spread or close them) and turn (twist the pair) what they point at.
import * as THREE from 'three';
import { RoomEnvironment } from 'three/examples/jsm/environments/RoomEnvironment.js';
import { GLTFExporter } from 'three/examples/jsm/exporters/GLTFExporter.js';
import type { MeshBuffers, SceneDocumentJSON, SceneObjectJSON, Vec3 } from '../../shared/space';
import type { HandGestureEvent, Point2 } from '../../shared/vision';
import { BACKGROUND, GRID, isSolid, lineMaterial, paletteColor, partMaterial, type RenderStyle } from './palette';
import { textGeometry } from './text3d';

export interface SpaceHost {
  mesh(shape: string, size: Vec3, param: number): Promise<MeshBuffers>;
  select(id: string | null): void;
  beginManipulation(): void;
  drag(id: string, position: Vec3): void;
  endManipulation(): void;
  scaleBy(id: string, factor: number): void;
  rotateBy(id: string, degrees: number): void;
  /** Two hands: the scale and the turn about the vertical axis, from where the gesture began. */
  scaleTo(id: string, scale: Vec3): void;
  rotationY(id: string, degrees: number): void;
  contextMenu(id: string, x: number, y: number): void;
  cameraChanged(azimuth: number): void;
}

/** Screen area (CSS px) the HUD covers over the space: framing keeps objects out of it. */
export interface Insets { top: number; right: number; bottom: number; left: number }

/** RootView.hudInsets: the status bar, the command deck and the chat. */
export function hudInsets(width: number, height: number): Insets {
  const wide = width > 760;
  return { top: 64, left: 0, bottom: height * (wide ? 0.33 : 0.52), right: wide ? 336 : 0 };
}

const clampE = (e: number) => Math.max(-0.2, Math.min(1.45, e));
const clampD = (d: number) => Math.max(0.35, Math.min(6, d));
const DEG = Math.PI / 180;

/** SceneController.quaternion: degrees, applied z, then x, then y. */
export function objectQuaternion(degrees: Vec3): THREE.Quaternion {
  return new THREE.Quaternion().setFromEuler(new THREE.Euler(degrees[0] * DEG, degrees[1] * DEG, degrees[2] * DEG, 'YXZ'));
}

/** Where the camera sits for an orbit (SceneController.updateCamera). */
export function orbitOffset(azimuth: number, elevation: number, distance: number): THREE.Vector3 {
  const e = clampE(elevation), d = clampD(distance);
  return new THREE.Vector3(d * Math.cos(e) * Math.sin(azimuth), d * Math.sin(e), d * Math.cos(e) * Math.cos(azimuth));
}

interface Glide { from: { pos: THREE.Vector3; target: THREE.Vector3 }; to: { pos: THREE.Vector3; target: THREE.Vector3 }; start: number; duration: number }

export class SpaceEngine {
  readonly renderer: THREE.WebGLRenderer;
  readonly scene = new THREE.Scene();
  readonly camera = new THREE.PerspectiveCamera(50, 1, 0.01, 100);
  readonly root = new THREE.Group();
  document: SceneDocumentJSON = { name: 'Project', objects: [], selectedID: null };
  style: RenderStyle = 'auto';
  hoveredID: string | null = null;
  insets: Insets = { top: 0, right: 0, bottom: 0, left: 0 };
  /** Hooks for the particles (they draw over the space's own frame). */
  onFrame?: (time: number) => void;
  /** The print sweep: objects show only below this plane while they materialise (null: whole). */
  private clip: THREE.Plane | null = null;
  /** Objects outside the sweep (already standing while another one materialises). */
  private clipOnly: Set<string> | null = null;
  private stageOpacity = 1;

  azimuth = 0;
  elevation = 0.38;
  distance = 1.7;
  target = new THREE.Vector3(0, 0.22, -0.05);

  private entities = new Map<string, THREE.Object3D>();
  private shown = new Map<string, string>(); // id → what its entity was built from
  private meshes = new Map<string, Promise<THREE.BufferGeometry | null>>();
  private glide: Glide | null = null;
  private dirty = true;
  private frame = 0;
  private width = 1;
  private height = 1;
  private readonly raycaster = new THREE.Raycaster();
  private drag: { id: string; plane: THREE.Plane; offset: THREE.Vector3; moved: boolean } | null = null;
  private orbitFrom: { x: number; y: number; pan: boolean } | null = null;
  private pointerDown: { x: number; y: number; t: number } | null = null;
  private building = 0;
  /** Hand tracking (SceneController.reticle / reticlePinching): where the hands point, CSS px of the page. */
  reticle: { x: number; y: number } | null = null;
  reticlePinching = false;
  onReticle?: () => void;
  private handDrag: { id: string; plane: THREE.Plane; offset: THREE.Vector3 } | null = null;
  private gestureStart: { id: string; scale: Vec3; rotation: Vec3 } | null = null;

  constructor(readonly canvas: HTMLCanvasElement, private readonly host: SpaceHost, readonly options: { transparent: boolean }) {
    this.renderer = new THREE.WebGLRenderer({ canvas, antialias: true, alpha: options.transparent, preserveDrawingBuffer: true, powerPreference: 'high-performance' });
    this.renderer.setPixelRatio(Math.min(2, window.devicePixelRatio || 1));
    this.renderer.toneMapping = THREE.ACESFilmicToneMapping;
    this.renderer.toneMappingExposure = 1.05;
    this.renderer.outputColorSpace = THREE.SRGBColorSpace;
    this.renderer.localClippingEnabled = true;
    if (options.transparent) this.renderer.setClearColor(0x000000, 0);
    else this.scene.background = BACKGROUND;
    // RealityKit lights its physically based materials with a soft environment as well.
    const pmrem = new THREE.PMREMGenerator(this.renderer);
    this.scene.environment = pmrem.fromScene(new RoomEnvironment(), 0.04).texture;
    this.scene.environmentIntensity = 0.55;
    this.scene.add(this.root);
    this.addLighting();
    this.addGrid();
    this.updateCamera(false);
    this.attachInput();
    const loop = (t: number) => {
      this.frame = requestAnimationFrame(loop);
      this.tick(t);
    };
    this.frame = requestAnimationFrame(loop);
  }

  dispose() {
    cancelAnimationFrame(this.frame);
    this.renderer.dispose();
  }

  // MARK: Lights, grid, ring (SceneController.addLighting / addGrid) ----------------------------------

  private addLighting() {
    const key = new THREE.DirectionalLight(new THREE.Color().setRGB(0.75, 0.92, 1, THREE.SRGBColorSpace), 2.4);
    key.position.set(0.8, 1.6, 1.2);
    this.scene.add(key, key.target);
    const fill = new THREE.PointLight(new THREE.Color().setRGB(0, 0.85, 1, THREE.SRGBColorSpace), 2.2, 4, 2);
    fill.position.set(-0.8, 0.6, 0.6);
    this.scene.add(fill);
    // Neutral front fill so painted and metal parts keep their true colours.
    const front = new THREE.DirectionalLight(0xffffff, 1.2);
    front.position.set(-0.6, 0.5, 1.6);
    front.target.position.set(0, 0.2, 0);
    this.scene.add(front, front.target);
  }

  private addGrid() {
    // Wide enough to fill the view when the camera backs off; lines fade towards the edges.
    const extent = 4.0, step = 0.1, levels = 8;
    const lines = Math.round(extent / step);
    const byLevel: number[][] = Array.from({ length: levels }, () => []);
    for (let i = -lines; i <= lines; i++) {
      const k = i * step;
      const level = Math.min(levels - 1, Math.floor(Math.abs(k) / extent * levels));
      byLevel[level].push(-extent, 0, k, extent, 0, k, k, 0, -extent, k, 0, extent);
    }
    byLevel.forEach((v, level) => {
      const g = new THREE.BufferGeometry();
      g.setAttribute('position', new THREE.Float32BufferAttribute(v, 3));
      const lines3 = new THREE.LineSegments(g, lineMaterial(GRID, 0.35 * (1 - level / levels)));
      lines3.name = 'grid';
      this.scene.add(lines3);
    });
    // Holographic emitter ring under the workspace.
    const ring = new THREE.Mesh(new THREE.TorusGeometry(0.55, 0.004, 6, 96), new THREE.MeshBasicMaterial({ color: paletteColor('cyan'), transparent: true, opacity: 0.8 }));
    ring.rotation.x = Math.PI / 2;
    ring.position.set(0, 0.001, -0.05);
    ring.name = 'ring';
    this.scene.add(ring);
  }

  // MARK: Camera ---------------------------------------------------------------------------------------

  resize(width: number, height: number) {
    this.width = Math.max(1, width);
    this.height = Math.max(1, height);
    this.renderer.setSize(this.width, this.height, false);
    this.camera.aspect = this.width / this.height;
    this.camera.updateProjectionMatrix();
    this.insets = hudInsets(this.width, this.height);
    this.dirty = true;
  }

  updateCamera(animated: boolean) {
    const offset = orbitOffset(this.azimuth, this.elevation, this.distance);
    const pos = this.target.clone().add(offset);
    this.glide = null;
    if (animated) {
      this.glide = {
        from: { pos: this.camera.position.clone(), target: this.lookTarget.clone() },
        to: { pos, target: this.target.clone() }, start: performance.now(), duration: 600,
      };
    } else {
      this.camera.position.copy(pos);
      this.lookTarget.copy(this.target);
      this.camera.lookAt(this.target);
    }
    this.host.cameraChanged(this.azimuth);
    this.dirty = true;
  }
  private lookTarget = new THREE.Vector3(0, 0.22, -0.05);

  orbit(dx: number, dy: number) {
    this.azimuth -= dx * 0.008;
    this.elevation = clampE(this.elevation + dy * 0.006);
    this.updateCamera(false);
  }

  zoomCamera(factor: number) {
    this.distance = clampD(this.distance / Math.max(0.2, factor));
    this.updateCamera(false);
  }

  panCamera(dx: number, dy: number) {
    const scale = 0.0015 * this.distance;
    const right = new THREE.Vector3(Math.cos(this.azimuth), 0, -Math.sin(this.azimuth));
    this.target.add(right.multiplyScalar(-dx * scale)).add(new THREE.Vector3(0, dy * scale, 0));
    this.updateCamera(false);
  }

  resetCamera() {
    this.azimuth = 0; this.elevation = 0.38; this.distance = 1.7; this.target.set(0, 0.22, -0.05);
    this.updateCamera(true);
  }

  /** SceneController.frameAll: aim at the group so it sits in the part of the view the HUD leaves free,
   *  and back the camera off just enough to fit it (never zooms in on the user). */
  frameAll(animated = true) {
    const objs = this.document.objects;
    if (!objs.length) return;
    const lo = new THREE.Vector3(Infinity, Infinity, Infinity), hi = new THREE.Vector3(-Infinity, -Infinity, -Infinity);
    for (const o of objs) {
      const half = new THREE.Vector3(o.size[0] * o.scale[0] / 2, o.size[1] * o.scale[1] / 2, o.size[2] * o.scale[2] / 2);
      const composite = !!o.parts?.length;
      // Composite models stand on their origin; primitives are centred on it.
      const centre = new THREE.Vector3(o.position[0], o.position[1] + (composite ? half.y : 0), o.position[2]);
      lo.min(centre.clone().sub(half));
      hi.max(centre.clone().add(half));
    }
    const centre = lo.clone().add(hi).multiplyScalar(0.5);
    const radius = Math.max(0.2, hi.clone().sub(lo).length() / 2);
    const w = this.width, h = this.height, ins = this.insets;
    const freeW = Math.max(w * 0.35, w - ins.left - ins.right);
    const freeH = Math.max(h * 0.35, h - ins.top - ins.bottom);
    const cx = (ins.left + freeW / 2 - w / 2) / (w / 2);
    const cy = (ins.top + freeH / 2 - h / 2) / (h / 2);
    const tanV = Math.tan(50 * Math.PI / 360);
    const tanH = tanV * (w / h);
    const fitAngle = Math.min(Math.atan(tanH * (freeW / w)), Math.atan(tanV * (freeH / h)));
    this.distance = Math.max(this.distance, Math.min(6, radius / Math.sin(fitAngle) * 1.1));
    const d = clampD(this.distance), e = clampE(this.elevation);
    const forward = new THREE.Vector3(Math.cos(e) * Math.sin(this.azimuth), Math.sin(e), Math.cos(e) * Math.cos(this.azimuth)).negate();
    const right = new THREE.Vector3(Math.cos(this.azimuth), 0, -Math.sin(this.azimuth));
    const up = new THREE.Vector3().crossVectors(right, forward);
    this.target.copy(centre).sub(right.multiplyScalar(cx * d * tanH)).add(up.multiplyScalar(cy * d * tanV));
    this.updateCamera(animated);
  }

  /** Double click: focus an object, or reset the view on empty space. */
  focus(id: string | null) {
    const o = id ? this.document.objects.find((x) => x.id === id) : undefined;
    if (!o) { this.resetCamera(); return; }
    this.target.set(o.position[0], o.position[1] + o.size[1] * o.scale[1] * 0.3, o.position[2]);
    const footprint = Math.max(o.size[0] * o.scale[0], o.size[2] * o.scale[2], 0.1);
    this.distance = Math.max(0.5, footprint * 6);
    this.updateCamera(true);
  }

  // MARK: Objects (SceneController.makeEntity / sync) ---------------------------------------------------

  /** Show the document: new and changed objects are built, the rest only move. */
  async show(document: SceneDocumentJSON, rebuild: string[] = []): Promise<void> {
    const previousSelection = this.document.selectedID ?? null;
    this.document = document;
    const live = new Set(document.objects.map((o) => o.id));
    for (const [id, e] of this.entities) {
      if (live.has(id)) continue;
      this.root.remove(e);
      this.entities.delete(id);
      this.shown.delete(id);
    }
    const all = rebuild.includes('*');
    const highlight = new Set([previousSelection, document.selectedID ?? null].filter((x): x is string => !!x));
    const build = ++this.building;
    for (const o of document.objects) {
      const look = this.lookKey(o);
      const existing = this.entities.get(o.id);
      if (existing && !all && !rebuild.includes(o.id) && !highlight.has(o.id) && this.shown.get(o.id) === look) {
        this.place(existing, o);
        continue;
      }
      const entity = await this.makeEntity(o);
      if (build !== this.building && this.entities.has(o.id)) continue; // a newer show replaced it meanwhile
      const old = this.entities.get(o.id);
      if (old) this.root.remove(old);
      this.root.add(entity);
      this.entities.set(o.id, entity);
      this.shown.set(o.id, look);
    }
    this.dirty = true;
  }

  setStyle(style: RenderStyle) {
    this.style = style;
    void this.show(this.document, ['*']);
  }

  entity(id: string): THREE.Object3D | undefined { return this.entities.get(id); }

  private lookKey(o: SceneObjectJSON): string {
    const sel = o.id === this.document.selectedID ? 's' : '';
    const hov = o.id === this.hoveredID ? 'h' : '';
    const parts = o.parts?.map((p) => `${p.shape}${p.size}${p.color}${p.material}${p.param}${p.position}${p.rotation}`).join('|') ?? '';
    return `${o.shape}${o.size}${o.color}${o.material}${o.param}${o.text}${this.style}${sel}${hov}${parts}`;
  }

  private place(e: THREE.Object3D, o: { position: Vec3; rotation: Vec3; scale?: Vec3 }) {
    e.position.set(o.position[0], o.position[1], o.position[2]);
    e.quaternion.copy(objectQuaternion(o.rotation ?? [0, 0, 0]));
    const s = o.scale ?? [1, 1, 1];
    e.scale.set(s[0], s[1], s[2]);
  }

  private geometry(o: SceneObjectJSON): Promise<THREE.BufferGeometry | null> {
    if (o.shape === 'text') return textGeometry(o.text ?? 'Kyora');
    const param = o.param ?? 0;
    const key = `${o.shape}-${o.size[0]}-${o.size[1]}-${o.size[2]}-${param}`;
    let g = this.meshes.get(key);
    if (!g) {
      g = this.host.mesh(o.shape, o.size, param).then((m) => {
        const geo = new THREE.BufferGeometry();
        geo.setAttribute('position', new THREE.BufferAttribute(m.positions, 3));
        geo.setAttribute('normal', new THREE.BufferAttribute(m.normals, 3));
        if (m.uvs.length) geo.setAttribute('uv', new THREE.BufferAttribute(m.uvs, 2));
        geo.setIndex(new THREE.BufferAttribute(m.indices, 1));
        geo.computeBoundingSphere();
        return geo;
      }).catch(() => null);
      this.meshes.set(key, g);
    }
    return g;
  }

  private async makeEntity(o: SceneObjectJSON): Promise<THREE.Object3D> {
    const selected = o.id === this.document.selectedID;
    const hovered = o.id === this.hoveredID;
    let entity: THREE.Object3D;
    if (o.parts?.length) {
      const group = new THREE.Group();
      const solid = isSolid(this.style, true);
      const geometries = await Promise.all(o.parts.map((p) => this.geometry(p)));
      o.parts.forEach((p, i) => {
        const g = geometries[i];
        if (!g) return;
        const child = new THREE.Mesh(g, partMaterial(paletteColor(p.color), p.material, solid, selected, hovered));
        this.place(child, p);
        group.add(child);
      });
      entity = group;
    } else {
      const g = await this.geometry(o);
      entity = g ? new THREE.Mesh(g, partMaterial(paletteColor(o.color), o.material ?? 'plastic', isSolid(this.style, false), selected, hovered)) : new THREE.Group();
    }
    entity.name = o.id;
    entity.userData.objectID = o.id;
    entity.traverse((c) => { c.userData.objectID = o.id; });
    this.place(entity, o);
    this.applyClip(entity);
    return entity;
  }

  /** The print sweep: show objects (or only `ids`) below `plane` (null: show them whole again). */
  setClip(plane: THREE.Plane | null, ids: string[] | null = null) {
    this.clip = plane;
    this.clipOnly = ids ? new Set(ids) : null;
    for (const e of this.entities.values()) this.applyClip(e);
    this.dirty = true;
  }

  private applyClip(e: THREE.Object3D) {
    const on = this.clip && (!this.clipOnly || this.clipOnly.has(e.userData.objectID));
    e.traverse((c) => {
      const m = (c as THREE.Mesh).material as THREE.Material | THREE.Material[] | undefined;
      if (!m) return;
      for (const mat of Array.isArray(m) ? m : [m]) { mat.clippingPlanes = on ? [this.clip!] : null; mat.needsUpdate = true; }
    });
  }

  /** The grid and the ring fade in as the particles settle on them. */
  setStageOpacity(k: number) {
    if (Math.abs(k - this.stageOpacity) < 0.002) return;
    this.stageOpacity = k;
    this.scene.traverse((c) => {
      if (c.name !== 'grid' && c.name !== 'ring') return;
      const m = (c as THREE.Mesh).material as THREE.Material & { opacity: number; userData: { base?: number } };
      m.userData.base ??= m.opacity;
      m.opacity = m.userData.base * k;
    });
    this.dirty = true;
  }

  /** Every object's meshes as world-space triangles (the particles settle on their surfaces). */
  surfaces(ids: string[] | null = null): { mesh: THREE.Mesh; color: THREE.Color }[] {
    const out: { mesh: THREE.Mesh; color: THREE.Color }[] = [];
    this.root.updateMatrixWorld(true);
    for (const [id, e] of this.entities) {
      if (ids && !ids.includes(id)) continue;
      e.traverse((c) => {
        const mesh = c as THREE.Mesh;
        if (!mesh.isMesh) return;
        const mat = mesh.material as THREE.MeshStandardMaterial;
        out.push({ mesh, color: mat.color?.clone() ?? new THREE.Color(0, 0.9, 1) });
      });
    }
    return out;
  }

  // MARK: Pointer (ProjectSpaceView.Coordinator) -------------------------------------------------------

  private ndc(x: number, y: number): THREE.Vector2 {
    const r = this.canvas.getBoundingClientRect();
    return new THREE.Vector2(((x - r.left) / r.width) * 2 - 1, -((y - r.top) / r.height) * 2 + 1);
  }

  /** The object under a point (CSS px in the page). */
  objectAt(x: number, y: number): string | null {
    this.raycaster.setFromCamera(this.ndc(x, y), this.camera);
    const hits = this.raycaster.intersectObjects([...this.entities.values()], true);
    for (const h of hits) {
      const id = h.object.userData.objectID as string | undefined;
      if (id) return id;
    }
    return null;
  }

  private hover(id: string | null) {
    if (id === this.hoveredID) return;
    const old = this.hoveredID;
    this.hoveredID = id;
    void this.show(this.document, [old, id].filter((x): x is string => !!x));
  }

  private attachInput() {
    const c = this.canvas;
    c.addEventListener('contextmenu', (e) => {
      e.preventDefault();
      const id = this.objectAt(e.clientX, e.clientY);
      if (id) { this.host.select(id); this.host.contextMenu(id, e.clientX, e.clientY); }
    });
    c.addEventListener('pointerdown', (e) => {
      if (e.button === 2) return;
      c.setPointerCapture(e.pointerId);
      this.pointerDown = { x: e.clientX, y: e.clientY, t: performance.now() };
      const pan = e.button === 1 || e.shiftKey;
      const id = pan ? null : this.objectAt(e.clientX, e.clientY);
      const o = id ? this.document.objects.find((x) => x.id === id) : undefined;
      if (o) {
        // Drag in the plane through the object that faces the camera.
        const normal = this.target.clone().sub(this.camera.position).normalize();
        const plane = new THREE.Plane().setFromNormalAndCoplanarPoint(normal, new THREE.Vector3(...o.position));
        this.raycaster.setFromCamera(this.ndc(e.clientX, e.clientY), this.camera);
        const hit = this.raycaster.ray.intersectPlane(plane, new THREE.Vector3());
        if (hit) {
          this.drag = { id: o.id, plane, offset: new THREE.Vector3(...o.position).sub(hit), moved: false };
          return;
        }
      }
      this.orbitFrom = { x: e.clientX, y: e.clientY, pan };
    });
    c.addEventListener('pointermove', (e) => {
      if (this.drag) {
        this.raycaster.setFromCamera(this.ndc(e.clientX, e.clientY), this.camera);
        if (!this.raycaster.ray.intersectPlane(this.drag.plane, new THREE.Vector3())) return;
        if (!this.drag.moved) { this.drag.moved = true; this.host.beginManipulation(); this.host.select(this.drag.id); }
        this.dragTo(this.drag, e.clientX, e.clientY);
        return;
      }
      if (this.orbitFrom) {
        const dx = e.clientX - this.orbitFrom.x, dy = e.clientY - this.orbitFrom.y;
        this.orbitFrom = { ...this.orbitFrom, x: e.clientX, y: e.clientY };
        if (this.orbitFrom.pan) this.panCamera(dx, dy); else this.orbit(dx, dy);
        return;
      }
      this.hover(this.objectAt(e.clientX, e.clientY));
    });
    const up = (e: PointerEvent) => {
      const down = this.pointerDown;
      this.pointerDown = null;
      const still = down && Math.hypot(e.clientX - down.x, e.clientY - down.y) < 4;
      if (this.drag) {
        if (this.drag.moved) this.host.endManipulation();
        else if (still) this.host.select(this.drag.id);
        this.drag = null;
      } else if (still && down) {
        // A click on empty space: no selection.
        this.host.select(this.objectAt(e.clientX, e.clientY));
      }
      this.orbitFrom = null;
    };
    c.addEventListener('pointerup', up);
    c.addEventListener('pointercancel', up);
    c.addEventListener('pointerleave', () => { if (!this.drag && !this.orbitFrom) this.hover(null); });
    c.addEventListener('dblclick', (e) => this.focus(this.objectAt(e.clientX, e.clientY)));
    c.addEventListener('wheel', (e) => {
      e.preventDefault();
      const factor = Math.exp(-e.deltaY * 0.004 * (e.deltaMode === 1 ? 16 : 1));
      // Ctrl+wheel is the trackpad's pinch: the object under the pointer (or the selection) scales.
      const id = this.objectAt(e.clientX, e.clientY) ?? (e.ctrlKey ? this.document.selectedID ?? null : null);
      if (id) this.host.scaleBy(id, factor); else this.zoomCamera(factor);
    }, { passive: false });
    window.addEventListener('keydown', (e) => {
      const id = this.document.selectedID;
      if (!id || e.repeat && false) return;
      if (e.key === 'q' || e.key === 'Q') this.host.rotateBy(id, 15);
      else if (e.key === 'e' || e.key === 'E') this.host.rotateBy(id, -15);
    });
  }

  /** SceneController.drag(to:): the object follows the point in its drag plane, kept on the floor. */
  private dragTo(state: { id: string; plane: THREE.Plane; offset: THREE.Vector3 }, x: number, y: number) {
    this.raycaster.setFromCamera(this.ndc(x, y), this.camera);
    const hit = this.raycaster.ray.intersectPlane(state.plane, new THREE.Vector3());
    if (!hit) return;
    const p = hit.add(state.offset);
    const o = this.document.objects.find((x) => x.id === state.id);
    if (o) {
      // Kept on the floor, as SceneController.drag(to:) does (the core applies the same rule).
      p.y = o.shape === 'group' ? Math.max(p.y, 0) : Math.max(p.y, o.size[1] * o.scale[1] / 2 - 0.001);
      o.position = [p.x, p.y, p.z];
      const ent = this.entities.get(o.id);
      if (ent) this.place(ent, o);
      this.dirty = true;
    }
    this.host.drag(state.id, [p.x, p.y, p.z]);
  }

  // MARK: Hands (JarvisController.handleHandEvents, SceneController's hand side) -------------------------

  /** One camera frame's gestures, in the order they happened. Points are 0…1 of this view. */
  handEvents(events: HandGestureEvent[]) {
    const r = this.canvas.getBoundingClientRect();
    const at = (p: Point2) => ({ x: r.left + p.x * r.width, y: r.top + p.y * r.height });
    for (const e of events) {
      switch (e.kind) {
        case 'pointer': {
          const q = at(e.point);
          this.reticle = q;
          this.reticlePinching = false;
          this.hover(this.objectAt(q.x, q.y));
          break;
        }
        case 'grabBegan': {
          const q = at(e.point);
          this.reticle = q;
          this.reticlePinching = true;
          this.beginHandDrag(q.x, q.y);
          break;
        }
        case 'grabMoved': {
          const q = at(e.point);
          this.reticle = q;
          if (this.handDrag) this.dragTo(this.handDrag, q.x, q.y);
          break;
        }
        case 'grabEnded':
          this.reticlePinching = false;
          this.endHandDrag();
          break;
        case 'twoHandBegan': this.beginTwoHands(); break;
        case 'twoHandScale': this.twoHands(e.ratio, null); break;
        case 'twoHandRotate': this.twoHands(null, e.radians); break;
        case 'twoHandEnded': this.endTwoHands(); break;
        case 'handsLost':
          this.reticle = null;
          this.endHandDrag();
          break;
      }
    }
    this.onReticle?.();
  }

  /** SceneController.beginDrag(at:): grab the object under the point (nothing when nothing is there). */
  private beginHandDrag(x: number, y: number) {
    const id = this.objectAt(x, y);
    const o = id ? this.document.objects.find((v) => v.id === id) : undefined;
    if (!o) return;
    const normal = this.target.clone().sub(this.camera.position).normalize();
    const plane = new THREE.Plane().setFromNormalAndCoplanarPoint(normal, new THREE.Vector3(...o.position));
    this.raycaster.setFromCamera(this.ndc(x, y), this.camera);
    const hit = this.raycaster.ray.intersectPlane(plane, new THREE.Vector3());
    if (!hit) return;
    this.host.beginManipulation();
    this.handDrag = { id: o.id, plane, offset: new THREE.Vector3(...o.position).sub(hit) };
    this.host.select(o.id);
  }

  private endHandDrag() {
    if (!this.handDrag) return;
    this.handDrag = null;
    this.host.endManipulation();
  }

  /** SceneController.beginTwoHandGesture: what the hands point at (or the selection). */
  private beginTwoHands() {
    const id = this.hoveredID ?? this.document.selectedID ?? null;
    const o = id ? this.document.objects.find((v) => v.id === id) : undefined;
    if (!o) return;
    this.host.beginManipulation();
    this.gestureStart = { id: o.id, scale: [...o.scale], rotation: [...o.rotation] };
  }

  /** SceneController.twoHandGesture: scale = start × ratio (0.05…12), turn = start − twist. */
  private twoHands(ratio: number | null, radians: number | null) {
    const start = this.gestureStart;
    if (!start) return;
    const o = this.document.objects.find((v) => v.id === start.id);
    if (!o) return;
    if (ratio !== null) {
      o.scale = start.scale.map((v) => Math.max(0.05, Math.min(12, v * ratio))) as Vec3;
      this.host.scaleTo(o.id, o.scale);
    }
    if (radians !== null) {
      o.rotation = [o.rotation[0], start.rotation[1] - radians * 180 / Math.PI, o.rotation[2]];
      this.host.rotationY(o.id, o.rotation[1]);
    }
    const ent = this.entities.get(o.id);
    if (ent) this.place(ent, o);
    this.dirty = true;
  }

  private endTwoHands() {
    if (!this.gestureStart) return;
    this.gestureStart = null;
    this.host.endManipulation();
  }

  // MARK: Drawing --------------------------------------------------------------------------------------

  private tick(time: number) {
    if (this.glide) {
      const g = this.glide;
      const k = Math.min(1, (time - g.start) / g.duration);
      const ease = k < 0.5 ? 2 * k * k : 1 - Math.pow(-2 * k + 2, 2) / 2;
      this.camera.position.lerpVectors(g.from.pos, g.to.pos, ease);
      this.lookTarget.lerpVectors(g.from.target, g.to.target, ease);
      this.camera.lookAt(this.lookTarget);
      if (k >= 1) this.glide = null;
      this.dirty = true;
    }
    const animating = !!this.onFrame;
    if (!this.dirty && !animating) return;
    this.dirty = false;
    this.onFrame?.(time);
    this.renderer.render(this.scene, this.camera);
  }

  /** Draw now (the particles and a snapshot ask for a frame). */
  invalidate() { this.dirty = true; }

  /** The objects as a binary glTF (GLB, base64), with their real materials and placement. */
  async exportGLB(): Promise<string | null> {
    try {
      const glb = await new GLTFExporter().parseAsync(this.root, { binary: true }) as ArrayBuffer;
      let s = '';
      const bytes = new Uint8Array(glb);
      for (let i = 0; i < bytes.length; i += 0x8000) s += String.fromCharCode(...bytes.subarray(i, i + 0x8000));
      return btoa(s);
    } catch { return null; }
  }

  /** The space as a PNG data URL (the wallpaper), drawn on the HUD's background colour. */
  snapshot(): string {
    const background = this.scene.background;
    this.scene.background = BACKGROUND;
    this.renderer.render(this.scene, this.camera);
    const url = this.canvas.toDataURL('image/png');
    this.scene.background = background;
    this.dirty = true;
    return url;
  }

  /** Screen points of the floor's stage (the ring and a margin around it) and each object's box: where
   *  the projection takes the pointer when it floats above other apps. */
  interactiveShapes(): { stage: { x: number; y: number }[]; boxes: { x: number; y: number; w: number; h: number }[] } {
    const toScreen = (v: THREE.Vector3) => {
      const p = v.clone().project(this.camera);
      return { x: (p.x + 1) / 2 * this.width, y: (1 - p.y) / 2 * this.height, behind: p.z > 1 };
    };
    const stage: { x: number; y: number }[] = [];
    for (let i = 0; i < 48; i++) {
      const a = (i / 48) * Math.PI * 2;
      const s = toScreen(new THREE.Vector3(Math.cos(a) * 0.72, 0, -0.05 + Math.sin(a) * 0.72));
      if (!s.behind) stage.push({ x: s.x, y: s.y });
    }
    const boxes: { x: number; y: number; w: number; h: number }[] = [];
    for (const e of this.entities.values()) {
      const box = new THREE.Box3().setFromObject(e);
      if (box.isEmpty()) continue;
      let x0 = Infinity, y0 = Infinity, x1 = -Infinity, y1 = -Infinity;
      for (const cx of [box.min.x, box.max.x]) for (const cy of [box.min.y, box.max.y]) for (const cz of [box.min.z, box.max.z]) {
        const s = toScreen(new THREE.Vector3(cx, cy, cz));
        x0 = Math.min(x0, s.x); y0 = Math.min(y0, s.y); x1 = Math.max(x1, s.x); y1 = Math.max(y1, s.y);
      }
      boxes.push({ x: x0 - 8, y: y0 - 8, w: x1 - x0 + 16, h: y1 - y0 + 16 });
    }
    return { stage, boxes };
  }
}

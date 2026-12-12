// The 3D space through kyora-core: the original SceneDocument (placement, references, 100-step undo),
// MeshGenerator's meshes, and DesignStudio's designs (here without a language model: the parametric
// library and the placeholder, as on an iPad without Apple Intelligence).
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { KyoraCore } from '../src/main/core/KyoraCore';

const here = path.dirname(fileURLToPath(import.meta.url));
const exe = process.env.KYORA_CORE
  ?? path.resolve(here, '../../core-host/.stage/.build/release', process.platform === 'win32' ? 'kyora-core.exe' : 'kyora-core');
const available = fs.existsSync(exe);

describe.skipIf(!available)('3D space in the core', () => {
  const core = new KyoraCore(exe);
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'kyora-space-'));
  let h = '';
  beforeAll(async () => {
    await core.start();
    h = (await core.call<any>('scene.open', { file: path.join(dir, 'current.json') })).h;
  }, 30_000);
  afterAll(async () => { await core.stop(); fs.rmSync(dir, { recursive: true, force: true }); });

  it('makes three red cubes side by side, clones one, and undoes', async () => {
    const made = await core.call<any>('scene.add', { h, shape: 'cube', color: 'red', count: 3 });
    expect(made.ids).toHaveLength(3);
    const xs = made.document.objects.map((o: any) => o.position[0]);
    expect(new Set(xs.map((x: number) => x.toFixed(2))).size).toBe(3); // placed apart, never on top of each other
    expect(made.document.selectedID).toBe(made.ids[2]);
    const cloned = await core.call<any>('scene.clone', { h, params: {}, count: 2 });
    expect(cloned.ids).toHaveLength(2);
    expect(cloned.document.objects).toHaveLength(5);
    const moved = await core.call<any>('scene.move', { h, params: { targetColor: 'red', ordinal: '1' }, direction: 'up', amount: 0.3, azimuth: 0 });
    expect(moved.ok).toBe(true);
    const first = moved.document.objects[0];
    expect(first.position[1]).toBeGreaterThan(made.document.objects[0].position[1] + 0.29);
    const undone = await core.call<any>('scene.undo', { h });
    expect(undone.document.objects[0].position[1]).toBeCloseTo(made.document.objects[0].position[1], 5);
    expect((await core.call<any>('scene.undo', { h })).document.objects).toHaveLength(3);
    expect((await core.call<any>('scene.redo', { h })).document.objects).toHaveLength(5);
  });

  it('keeps a dragged object on the floor and clamps its scale', async () => {
    const id = (await core.call<any>('scene.add', { h, shape: 'sphere', color: 'blue', count: 1 })).ids[0];
    const dragged = await core.call<any>('scene.transform', { h, id, kind: 'drag', position: [0.5, -2, 0.1] });
    const o = dragged.document.objects.find((x: any) => x.id === id);
    expect(o.position[1]).toBeGreaterThanOrEqual(o.size[1] / 2 - 0.0011);
    const big = await core.call<any>('scene.transform', { h, id, kind: 'scaleBy', factor: 100 });
    expect(big.document.objects.find((x: any) => x.id === id).scale).toEqual([12, 12, 12]);
  });

  it('saves the project in the iPad\'s format and exports OBJ', async () => {
    await core.call('scene.save', { h, file: path.join(dir, 'current.json') });
    const saved = JSON.parse(fs.readFileSync(path.join(dir, 'current.json'), 'utf8'));
    expect(saved.objects.length).toBeGreaterThan(3);
    expect(saved.objects[0].position).toHaveLength(3);
    const obj = path.join(dir, 'model.obj');
    const r = await core.call<any>('scene.exportOBJ', { h, file: obj });
    expect(r.value).toBeGreaterThan(3);
    expect(fs.readFileSync(obj, 'utf8')).toMatch(/^# Exported by Kyora\no /);
    const reopened = await core.call<any>('scene.open', { file: path.join(dir, 'current.json') });
    expect(reopened.loaded).toBe(true);
    expect(reopened.document.objects).toHaveLength(saved.objects.length);
  });

  it('generates the original meshes', async () => {
    const m = await core.call<any>('mesh.generate', { shape: 'cube', size: [0.2, 0.2, 0.2] });
    expect(m.vertexCount).toBeGreaterThanOrEqual(24);
    expect(m.positions.byteLength).toBe(m.vertexCount * 12);
    expect(m.indices.byteLength).toBe(m.indexCount * 4);
    expect(m.indexCount % 3).toBe(0);
    const torus = await core.call<any>('mesh.generate', { shape: 'torus', size: [0.3, 0.06, 0.3], segments: 40 });
    expect(torus.vertexCount).toBeGreaterThan(200);
  });

  it('designs from the parametric library without a language model, and refines the design', async () => {
    const d = await core.call<any>('design.design', { request: 'design a red sports car with gold wheels and a spoiler', korean: false });
    expect(d.parts).toBeGreaterThan(6);
    expect(d.source).toMatch(/library/);
    expect(d.report.length).toBeGreaterThan(10);
    const added = await core.call<any>('scene.addComposite', { h, spec: d.spec, design: d.design });
    const car = added.document.objects.find((o: any) => o.id === added.ids[0]);
    expect(car.shape).toBe('group');
    expect(car.parts.length).toBe(d.parts);
    const target = await core.call<any>('scene.designTarget', { h });
    expect(target.id).toBe(car.id);
    const refined = await core.call<any>('design.refine', { request: 'make the wheels blue', korean: false, base: target.design });
    expect(refined.parts).toBeGreaterThan(6);
    const replaced = await core.call<any>('scene.replaceDesign', { h, id: car.id, spec: refined.spec, design: refined.design });
    expect(replaced.document.objects.find((o: any) => o.id === car.id).parts.some((p: any) => p.color === 'blue')).toBe(true);
  }, 30_000);
});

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

  it('turns hands into the original gestures: a pinch grabs and drags, two hands scale and twist', async () => {
    const { CoreAPI } = await import('../src/main/core/CoreAPI');
    const api = new CoreAPI(core);
    const g = await api.gestureCreate(true);
    // A hand in the camera picture (not mirrored): thumb and index tips `gap` apart around (x, y).
    const hand = (x: number, y: number, pinch: boolean) => {
      const gap = pinch ? 0.01 : 0.12;
      const thumb = { x: x - gap / 2, y }, index = { x: x + gap / 2, y }, wrist = { x, y: y + 0.19 }, mid = { x, y: y + 0.07 };
      const f = (tip: { x: number; y: number }) => ({ tip, pip: tip, mcp: mid });
      return { wrist, thumb: { tip: thumb, ip: thumb, mp: thumb }, fingers: [f(index), f(mid), f(mid), f(mid)], confidence: 0.9, chirality: 'right' as const };
    };
    let t = 10;
    const frame = (hands: ReturnType<typeof hand>[]) => api.gestureProcess(g, hands, (t += 1 / 30));
    const open = await frame([hand(0.3, 0.5, false)]);
    // Not pinching, the pointer is the index tip (0.36), mirrored as the front camera's picture.
    expect(open).toEqual([{ kind: 'pointer', point: { x: expect.closeTo(0.64, 3), y: expect.closeTo(0.5, 3) } }]);
    const began = await frame([hand(0.3, 0.5, true)]);
    expect(began[0].kind).toBe('grabBegan');
    const moved = await frame([hand(0.25, 0.5, true)]);
    expect(moved[0].kind).toBe('grabMoved');
    // The hand moved to its right (smoothed by the original's 1€ filter).
    expect((moved[0] as { point: { x: number } }).point.x).toBeGreaterThan((began[0] as { point: { x: number } }).point.x);
    expect((await frame([hand(0.25, 0.5, false)])).map((e) => e.kind)).toEqual(['grabEnded', 'pointer']);
    // Both hands pinching: began, then scale and rotation relative to the start.
    expect((await frame([hand(0.35, 0.5, true), hand(0.65, 0.5, true)])).map((e) => e.kind)).toContain('twoHandBegan');
    const spread = await frame([hand(0.25, 0.45, true), hand(0.75, 0.55, true)]);
    const scale = spread.find((e) => e.kind === 'twoHandScale') as { ratio: number } | undefined;
    const turn = spread.find((e) => e.kind === 'twoHandRotate') as { radians: number } | undefined;
    // Spread apart and twisted (smoothed, so less than the raw 1.7× and 0.2 rad in one frame).
    expect(scale!.ratio).toBeGreaterThan(1.05);
    expect(Math.abs(turn!.radians)).toBeGreaterThan(0.01);
    // Six frames without hands: everything ends and the hands are lost.
    let lost: string[] = [];
    for (let i = 0; i < 6; i++) lost = lost.concat((await frame([])).map((e) => e.kind));
    expect(lost).toContain('twoHandEnded');
    expect(lost[lost.length - 1]).toBe('handsLost');
  });
});

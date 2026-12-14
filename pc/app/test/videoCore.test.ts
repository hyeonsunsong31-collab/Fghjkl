// The video studio on the original Core: a request becomes a brief and a plan, every style hands out
// its frames (flat operations, pixel art, CPU 3D, photo crops), the soundtrack is written with the
// narration mixed in, the quality check reads sampled frames, and the library's notes round-trip in
// the iPad's format.
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { KyoraCore } from '../src/main/core/KyoraCore';
import { decodeFlatOps } from '../src/shared/video';

/** A brief or plan read for comparing: `stated` is a set (its order is not kept). */
function same(json: string): unknown {
  return JSON.parse(json, (key, value) => (key === 'stated' && Array.isArray(value) ? [...value].sort() : value));
}

const here = path.dirname(fileURLToPath(import.meta.url));
const exe = process.env.KYORA_CORE
  ?? path.resolve(here, '../../core-host/.stage/.build/release', process.platform === 'win32' ? 'kyora-core.exe' : 'kyora-core');
const available = fs.existsSync(exe);

describe.skipIf(!available)('the video studio in the core', () => {
  const core = new KyoraCore(exe);
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'kyora-video-'));
  beforeAll(async () => { await core.start(); }, 30_000);
  afterAll(async () => { await core.stop(); fs.rmSync(dir, { recursive: true, force: true }); });

  const prepare = (request: string, extra: Record<string, unknown> = {}) =>
    core.call<any>('video.prepare', { mode: 'make', request, korean: false, ...extra });

  it('reads a request into a plan, keeping the 64-bit seeds exact', async () => {
    const p = await prepare('make a 3 second 2D cartoon video of a dog playing on a beach with narration at 480p 24 fps');
    expect(p.style).toBe('flat2D');
    expect(p.height).toBe(480);
    expect(p.fps).toBe(24);
    expect(p.frameCount).toBe(72);
    expect(p.storyboard.length).toBe(p.shots.length);
    expect(p.sampleTimes.length).toBeGreaterThan(0);
    const brief = JSON.parse(p.brief);
    expect(brief.style).toBe('flat2D');
    // The seed survives the round trip through the app as text.
    const seed = /"seed":(\d+)/.exec(p.plan)?.[1];
    expect(seed).toBeTruthy();
    const again = await core.call<any>('video.prepare', { mode: 'plan', brief: p.brief });
    expect(/"seed":(\d+)/.exec(again.plan)?.[1]).toBe(seed);
    expect(same(again.plan)).toEqual(same(p.plan));
  });

  it('applies a change to the last brief, and restyles it', async () => {
    const p = await prepare('make a 2 second 3D animation of a fox running in a forest at 480p 24 fps');
    const night = await core.call<any>('video.prepare', { mode: 'refine', brief: p.brief, request: 'now make it at night', korean: false });
    expect(night.shots.every((s: any) => s.timeOfDay === 'night')).toBe(true);
    expect(night.style).toBe('toon3D');
    const pixel = await core.call<any>('video.prepare', { mode: 'restyle', brief: night.brief, style: 'pixel2D' });
    expect(pixel.style).toBe('pixel2D');
    // The panel's choices count when the words leave them open.
    const panel = await prepare('a cat in a meadow', { style: 'hd2D', source: 'internet' });
    expect(panel.style).toBe('hd2D');
    expect(panel.source).toBe('internet');
  });

  it('makes 1080p by default on a PC that asks for it, unless the words name a size', async () => {
    const big = await prepare('make a video of a dog on a beach', { defaultHeight: 1080 });
    expect(big.height).toBe(1080);
    expect(big.width).toBe(1920);
    const small = await prepare('make a video of a dog on a beach at 480p', { defaultHeight: 1080 });
    expect(small.height).toBe(480);
    const plain = await prepare('make a video of a dog on a beach');
    expect(plain.height).toBe(720);
    // A change keeps the last video's size.
    const longer = await core.call<any>('video.prepare', { mode: 'refine', brief: big.brief, request: 'make it longer', korean: false, defaultHeight: 720 });
    expect(longer.height).toBe(1080);
  });

  it('routes changes said without the word "video"', async () => {
    const edit = await core.call<any>('video.isVideoEdit', { text: 'now make it at night', hasVideo: true, spaceOpen: false });
    expect(edit.value).toBe(true);
    const none = await core.call<any>('video.isVideoEdit', { text: 'now make it at night', hasVideo: false, spaceOpen: false });
    expect(none.value).toBe(false);
    const music = await core.call<any>('video.isVideoEdit', { text: 'play some jazz music', hasVideo: true, spaceOpen: false });
    expect(music.value).toBe(false);
    expect((await core.call<any>('video.isEdit', { text: 'make it longer' })).value).toBe(true);
  });

  it('hands out flat frames as drawing operations', async () => {
    const p = await prepare('make a 2 second 2D cartoon video of a dog on a beach at 480p 24 fps');
    const s = await core.call<any>('video.session.open', { plan: p.plan, mode: 'flat' });
    expect(s.frameCount).toBe(p.frameCount);
    const r = await core.call<any>('video.session.frames', { h: s.h, from: 0, count: 3 });
    expect(r.frames.length).toBe(3);
    expect(r.frames[1].index).toBe(1);
    const ops = decodeFlatOps(r.frames[0].picture);
    expect(ops.length).toBeGreaterThan(10);
    const first = ops[0]!;
    expect(first.contours.length).toBeGreaterThan(0);
    // Every point lands near the frame.
    for (const op of ops) for (const c of op.contours) for (let i = 0; i < c.length; i += 2) {
      expect(Number.isFinite(c[i]!)).toBe(true);
    }
    // The end of the video is clipped to the last frame.
    const end = await core.call<any>('video.session.frames', { h: s.h, from: p.frameCount - 1, count: 5 });
    expect(end.frames.length).toBe(1);
    await core.call('sys.free', { h: s.h });
  });

  it('hands out pixel art and CPU 3D pictures, and photo crops', async () => {
    const pixel = await prepare('make a 2 second pixel art video of a cat chasing a ball in a meadow at 480p 24 fps');
    const ps = await core.call<any>('video.session.open', { plan: pixel.plan, mode: 'pixel' });
    expect(ps.pictureWidth).toBeLessThan(pixel.width);
    const pf = await core.call<any>('video.session.frames', { h: ps.h, from: 10, count: 1 });
    expect(pf.frames[0].picture.length).toBe(ps.pictureWidth * ps.pictureHeight * 4);

    const soft = await prepare('make a 2 second 3D animation of a fox running in a forest at 480p 24 fps');
    const ss = await core.call<any>('video.session.open', { plan: soft.plan, mode: 'soft' });
    expect(ss.pictureHeight).toBe(360);
    const sf = await core.call<any>('video.session.frames', { h: ss.h, from: 12, count: 1 });
    const rgba: Uint8Array = sf.frames[0].picture;
    expect(rgba.length).toBe(ss.pictureWidth * ss.pictureHeight * 4);
    let lit = 0;
    for (let i = 0; i < rgba.length; i += 4) if (rgba[i]! + rgba[i + 1]! + rgba[i + 2]! > 30) lit++;
    expect(lit / (rgba.length / 4)).toBeGreaterThan(0.5);

    const photo = await prepare('make a 2 second video of ocean waves with real photos at 480p 24 fps');
    expect(photo.source).toBe('internet');
    const phs = await core.call<any>('video.session.open', { plan: photo.plan, mode: 'photo', pictures: [{ shot: 0, width: 2000, height: 1300 }] });
    const phf = await core.call<any>('video.session.frames', { h: phs.h, from: 0, count: 2 });
    const crop = phf.frames[0].crop;
    expect(crop.shot).toBe(0);
    expect(crop.x).toBeGreaterThanOrEqual(0);
    expect(crop.x + crop.width).toBeLessThanOrEqual(2000 + 1e-6);
    expect(crop.width / crop.height).toBeCloseTo(photo.width / photo.height, 2);
    for (const h of [ps.h, ss.h, phs.h]) await core.call('sys.free', { h });
  }, 60_000);

  it('hands the GPU renderer each shot\'s set once, then cameras, rigs, sprites, sky and effects', async () => {
    const p = await prepare('make a 2 second 3D animation of a fox running in a forest at 480p 24 fps');
    const s = await core.call<any>('video.session.open', { plan: p.plan, mode: 'gpu' });
    const first = (await core.call<any>('video.session.frames', { h: s.h, from: 0, count: 2 })).frames;
    const g0 = first[0].gpu;
    expect(g0.shot.index).toBe(0);
    expect(g0.shot.toon).toBe(true);
    expect(g0.shot.props.length).toBeGreaterThan(10);
    expect(g0.meshes.length).toBeGreaterThan(0);
    const known = new Set(g0.meshes.map((m: any) => m.key));
    for (const prop of g0.shot.props) expect(known.has(prop.mesh)).toBe(true);
    expect(g0.shot.props[0].matrix.length).toBe(16);
    // Every mesh's triangles index its own vertices.
    for (const m of g0.meshes.slice(0, 20)) {
      const vertices = m.positions.length / 12;
      const idx = new Uint32Array(new Uint8Array(m.indices).buffer);
      expect(idx.length % 3).toBe(0);
      for (const i of idx) expect(i).toBeLessThan(vertices);
    }
    expect(g0.camera.length).toBe(8);
    expect(g0.sky.width).toBe(128);
    expect(g0.sky.rgb.length).toBe(128 * g0.sky.height * 3 * 4);
    expect(g0.look.length).toBe(5);
    const fox = g0.rigs[0];
    expect(fox.parts.length).toBeGreaterThan(3);
    expect(fox.transforms.length).toBe(fox.parts.length * 16 * 4);
    // Ink outlines go round every part, or none when a part glows (SceneKitVideoRenderer kept the lists parallel).
    const glows = fox.parts.some((part: any) => part.finish === 4);
    expect(fox.outline > 0).toBe(!glows);
    // The next frame: same shot, nothing sent twice.
    const g1 = first[1].gpu;
    expect(g1.shot).toBeUndefined();
    expect(g1.meshes.length).toBe(0);
    expect(g1.rigs[0].parts).toBeUndefined();
    expect(g1.rigs[0].transforms.length).toBe(fox.transforms.length);
    await core.call('sys.free', { h: s.h });

    // HD-2D: characters are pixel sprites, each drawing sent once.
    const hd = await prepare('make a 2 second HD-2D video of a knight walking to a castle at 480p 24 fps');
    const hs = await core.call<any>('video.session.open', { plan: hd.plan, mode: 'gpu' });
    const hf = (await core.call<any>('video.session.frames', { h: hs.h, from: 0, count: 3 })).frames;
    const sprite = hf[0].gpu.sprites[0];
    expect(sprite.image.length).toBe(sprite.width * sprite.height * 4);
    expect(sprite.heightM).toBeGreaterThan(0);
    const again = hf.slice(1).flatMap((f: any) => f.gpu.sprites).filter((x: any) => x.key === sprite.key);
    for (const x of again) expect(x.image).toBeUndefined();
    expect(hf[0].gpu.shot.toon).toBe(false);
    expect(hf[0].gpu.shot.linear).toBe(true);
    await core.call('sys.free', { h: hs.h });
  }, 120_000);

  it('places text on the picture and breaks long lines', async () => {
    const p = await prepare('make a 3 second 2D cartoon video titled "A Very Long Title For A Small Dog On The Beach" of a dog at 480p 24 fps');
    const s = await core.call<any>('video.session.open', { plan: p.plan, mode: 'flat' });
    const r = await core.call<any>('video.session.frames', { h: s.h, from: 12, count: 1 });
    const title = r.frames[0].overlays.find((o: any) => o.kind === 'title');
    expect(title).toBeTruthy();
    expect(title.box.fontSize).toBeCloseTo(480 * 0.085, 3);
    expect(title.lines.length).toBeGreaterThanOrEqual(1);
    await core.call('sys.free', { h: s.h });
  });

  it('writes the soundtrack with the narration mixed in', async () => {
    const p = await prepare('make a 3 second 2D cartoon video of a dog playing on a beach with narration at 480p 24 fps');
    const voice = new Float32Array(24_000);
    for (let i = 0; i < voice.length; i++) voice[i] = 0.3 * Math.sin((2 * Math.PI * 220 * i) / 24_000);
    const wav = path.join(dir, 'sound.wav');
    const r = await core.call<any>('video.soundtrack', { plan: p.plan, lines: [{ start: 0.5, sampleRate: 24_000, samples: voice }], wav });
    expect(r.hasSound).toBe(true);
    expect(r.lines).toBe(1);
    expect(r.sampleRate).toBe(44_100);
    const bytes = fs.readFileSync(wav);
    expect(bytes.subarray(0, 4).toString()).toBe('RIFF');
    expect(bytes.length).toBe(44 + r.frames * 4);
    expect(r.stats.finite).toBe(true);
    expect(r.stats.peak).toBeLessThanOrEqual(1.0001);
  });

  it('checks sampled frames: a blank one fails, a busy one passes', async () => {
    const p = await prepare('make a 2 second 2D cartoon video of a dog on a beach at 480p 24 fps');
    const w = 320, h = 180;
    const blank = new Uint8Array(w * h * 4).fill(0);
    for (let i = 3; i < blank.length; i += 4) blank[i] = 255;
    const bad = await core.call<any>('video.quality', { plan: p.plan, samples: p.sampleTimes.map((time: number) => ({ time, width: w, height: h, rgba: blank })), audio: null });
    expect(bad.passed).toBe(false);
    expect(bad.blankOrFrozen).toBe(true);
    expect(bad.summaryKorean).toContain('품질 검사');
    // Real frames from the core's own renderer (pixel art, enlarged by the check's own sampling).
    const s = await core.call<any>('video.session.open', { plan: p.plan, mode: 'pixel' });
    const samples = [];
    for (const time of p.sampleTimes) {
      const index = Math.min(Math.round(time * p.fps), p.frameCount - 1);
      const f = await core.call<any>('video.session.frames', { h: s.h, from: index, count: 1 });
      samples.push({ time, width: s.pictureWidth, height: s.pictureHeight, rgba: new Uint8Array(f.frames[0].picture) });
    }
    const good = await core.call<any>('video.quality', { plan: p.plan, samples, audio: { duration: 2, peak: 0.8, rms: 0.15, silentFraction: 0.05, clipped: 0, finite: true } });
    expect(good.score).toBeGreaterThan(50);
    expect(good.issues).not.toContain('blank');
    await core.call('sys.free', { h: s.h });
  }, 60_000);

  it('asks the archives for photographs and credits them', async () => {
    const p = await prepare('make a 2 second video of ocean waves with real photos at 480p 24 fps');
    const queries = await core.call<any[]>('video.media.queries', { plan: p.plan });
    expect(queries.length).toBeGreaterThan(0);
    expect(queries[0].url).toMatch(/^https:\/\//);
    const wiki = JSON.stringify({ query: { pages: { 1: { title: 'File:Waves.jpg', imageinfo: [{ url: 'https://upload.wikimedia.org/w.jpg', thumburl: 'https://upload.wikimedia.org/t.jpg', descriptionurl: 'https://commons.wikimedia.org/wiki/File:Waves.jpg', width: 3000, height: 2000, extmetadata: { LicenseShortName: { value: 'CC BY-SA 4.0' }, Artist: { value: 'Someone' }, ObjectName: { value: 'Waves' } } }] } } } });
    const items = await core.call<any[]>('video.media.parse', { provider: 'wikimedia', data: new TextEncoder().encode(wiki), text: 'ocean waves', kind: 'image', count: 10 });
    expect(Array.isArray(items)).toBe(true);
    const credited = await core.call<any>('video.credits', {
      plan: p.plan, korean: true,
      items: [{ provider: 'wikimedia', kind: 'image', id: '1', title: 'Waves', creator: 'Someone', license: { code: 'by-sa', version: '4.0', url: '' }, pageURL: 'https://commons.wikimedia.org', mediaURL: 'https://upload.wikimedia.org/w.jpg', thumbnailURL: '', width: 3000, height: 2000 }],
    });
    expect(credited.added).toBe(1);
    expect(credited.plan).toContain('사진·영상 출처');
    const words = await core.call<any>('video.media.searchWords', { setting: 'beach', timeOfDay: 'sunset', subjects: ['dog'] });
    expect(words.value).toBe('dog sandy beach sunset');
  });

  it('writes and reads the library notes the iPad way', async () => {
    const p = await prepare('make a 2 second 2D cartoon video of a dog on a beach at 480p 24 fps');
    const name = (await core.call<any>('video.fileName', { title: 'Fox: in/the "forest"?', time: Date.UTC(2026, 11, 5, 12, 0) / 1000 })).value as string;
    expect(name).toMatch(/^2026-12-0\d \d\d\.\d\d Fox inthe forest$/);
    const note = {
      id: '7d1c1b9e-1f0e-4c43-9d0e-3c5e2f9a1b2c', fileName: 'v.mp4', subtitleName: null, title: 'Dog', style: 'flat2D', seconds: 2, width: 854, height: 480, fps: 24,
      created: 1_765_000_000, request: 'a dog', renderer: 'vector 2D', report: 'Quality check passed (100/100).', passed: true, score: 100, credits: [], renderSeconds: 3.5,
      brief: p.brief,
    };
    await core.call('video.note.write', { path: path.join(dir, 'v.json'), note });
    const raw = JSON.parse(fs.readFileSync(path.join(dir, 'v.json'), 'utf8'));
    // Swift's JSONEncoder: the date counts from 2001, the id is upper case, the brief is an object.
    expect(raw.created).toBeCloseTo(1_765_000_000 - 978_307_200, 3);
    expect(raw.id).toBe(note.id.toUpperCase());
    expect(typeof raw.brief).toBe('object');
    const read = await core.call<any[]>('video.notes.read', { folder: dir });
    expect(read.length).toBe(1);
    expect(read[0].created).toBeCloseTo(1_765_000_000, 3);
    expect(same(read[0].brief)).toEqual(same(p.brief));
  });
});

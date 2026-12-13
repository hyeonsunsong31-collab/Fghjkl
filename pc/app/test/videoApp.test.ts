// The video studio's app side: H.264 levels and rates, the flat style's operations read back, which
// frames the quality check copies, the FFmpeg arguments, the cache names, the byte ranges the player
// asks for, and free names in the Videos folder.
import { describe, expect, it } from 'vitest';
import { avcCodecs, avcLevel, decodeFlatOps, videoBitrate } from '../src/shared/video';
import { pictureMode, rendererName, sampleFrames } from '../src/main/video/VideoProduction';
import { h264Encoders, muxArgs } from '../src/main/video/VideoMux';
import { gerund, describe as describeShot, stableHash } from '../src/main/video/VideoMediaFetcher';
import { batchSize, detach, workerCount } from '../src/main/video/VideoFrames';
import { filmic, shoulder, skyPixels } from '../src/renderer/video/compose';
import { appFile, byteRange } from '../src/main/support/appProtocol';
import { freeName } from '../src/main/video/videoIPC';

describe('encoding', () => {
  it('picks the H.264 level the frame size and rate need', () => {
    expect(avcLevel(852, 480, 24)).toBe(31);
    expect(avcLevel(1280, 720, 30)).toBe(31);
    expect(avcLevel(1280, 720, 60)).toBe(32);
    expect(avcLevel(1920, 1080, 30)).toBe(40);
    expect(avcLevel(1920, 1080, 60)).toBe(42);
    expect(avcLevel(3840, 2160, 30)).toBe(51);
    expect(avcLevel(3840, 2160, 60)).toBe(52);
    expect(avcCodecs(1920, 1080, 30)).toEqual(['avc1.640028', 'avc1.4D0028', 'avc1.420028']);
  });

  it('keeps the original bit rate: 0.12 bits a pixel, at least 800 kbit/s', () => {
    expect(videoBitrate(1280, 720, 30)).toBe(3_317_760);
    expect(videoBitrate(320, 180, 24)).toBe(800_000);
  });
});

describe('the flat style', () => {
  it('reads the core\'s words back into operations', () => {
    const words: number[] = [];
    const f = (v: number) => { const b = new Float32Array([v]); words.push(new Uint32Array(b.buffer)[0]!); };
    words.push(2);
    // A solid fill with one triangle.
    words.push(0 | (0 << 8) | (0 << 16)); f(0); f(1); f(0.5); f(0); f(1);
    words.push(1); words.push(3); f(0); f(0); f(10); f(0); f(5); f(8);
    // A closed stroke with a radial paint is skipped by the compositor, but read all the same.
    words.push(1 | (2 << 8) | (1 << 16)); f(2.5); f(1); f(1); f(1); f(1); f(0); f(0); f(0); f(0); f(4); f(4); f(3);
    words.push(1); words.push(2); f(1); f(1); f(2); f(2);
    const ops = decodeFlatOps(new Uint8Array(new Uint32Array(words).buffer));
    expect(ops.length).toBe(2);
    expect(ops[0]!.fill).toBe(true);
    expect(ops[0]!.paint).toEqual({ type: 'solid', color: [1, 0.5, 0, 1] });
    expect(Array.from(ops[0]!.contours[0]!)).toEqual([0, 0, 10, 0, 5, 8]);
    expect(ops[1]!.fill).toBe(false);
    expect(ops[1]!.closed).toBe(true);
    expect(ops[1]!.width).toBe(2.5);
    expect(ops[1]!.paint.type).toBe('radial');
    expect(Array.from(ops[1]!.contours[0]!)).toEqual([1, 1, 2, 2]);
  });
});

describe('production', () => {
  it('copies the frames the quality check looks at, one a frame, in order', () => {
    expect(sampleFrames([0.35, 0.75], 24, 48)).toEqual([{ index: 8, time: 8 / 24 }, { index: 18, time: 18 / 24 }]);
    // Two moments in the same frame: the second is the next frame (one copy a frame).
    expect(sampleFrames([0.5, 0.5], 10, 20).map((s) => s.index)).toEqual([5, 6]);
    expect(sampleFrames([5], 10, 20)).toEqual([]);
  });

  it('names the picture source as the original did', () => {
    expect(pictureMode('flat2D', false)).toBe('flat');
    expect(pictureMode('pixel2D', false)).toBe('pixel');
    expect(pictureMode('toon3D', false)).toBe('soft');
    expect(pictureMode('flat2D', true)).toBe('photo');
    expect(rendererName('soft', 'procedural')).toBe('CPU 3D');
    expect(rendererName('photo', 'internet')).toBe('photographs');
    expect(rendererName('photo', 'generated')).toBe('illustrations');
  });

  it('spreads frames over the cores the laptop can spare', () => {
    expect(workerCount('soft', 16)).toBe(6);
    expect(workerCount('flat', 8)).toBe(2);
    expect(workerCount('soft', 4)).toBe(1);
    expect(workerCount('photo', 16)).toBe(1);
    expect(batchSize('soft')).toBeLessThan(batchSize('flat'));
  });

  it('muxes with FFmpeg: the picture as encoded, AAC sound, the index first', () => {
    expect(muxArgs('v.mp4', 's.wav', 'o.mp4', null, 1_000_000)).toEqual([
      '-y', '-v', 'error', '-i', 'v.mp4', '-i', 's.wav', '-map', '0:v:0', '-map', '1:a:0', '-c:v', 'copy',
      '-c:a', 'aac', '-b:a', '160k', '-shortest', '-movflags', '+faststart', 'o.mp4',
    ]);
    expect(muxArgs('v.mp4', null, 'o.mp4', 'h264_nvenc', 5_000_000)).toEqual([
      '-y', '-v', 'error', '-i', 'v.mp4', '-map', '0:v:0', '-c:v', 'h264_nvenc', '-b:v', '5000000', '-pix_fmt', 'yuv420p', '-movflags', '+faststart', 'o.mp4',
    ]);
    expect(h264Encoders(true, 'win32')[0]).toBe('h264_nvenc');
    expect(h264Encoders(false, 'linux')).toEqual(['libx264']);
  });
});

describe('the 3D styles on the GPU', () => {
  it('chooses the GPU for the 3D styles when the page has WebGL2', () => {
    expect(pictureMode('toon3D', false, true)).toBe('gpu');
    expect(pictureMode('hd2D', false, true)).toBe('gpu');
    expect(pictureMode('flat2D', false, true)).toBe('flat');
    expect(rendererName('gpu', 'procedural')).toBe('GPU 3D');
    expect(workerCount('gpu', 16)).toBe(1);
  });

  it('tones the Core\'s sky as the compositor did', () => {
    expect(shoulder(0.5)).toBe(0.5);
    expect(shoulder(-1)).toBe(0);
    expect(shoulder(5)).toBeLessThan(1);
    expect(shoulder(5)).toBeGreaterThan(0.99);
    expect(filmic(0)).toBe(0);
    expect(filmic(100)).toBe(1);
    expect(filmic(0.5)).toBeCloseTo((0.5 * (2.51 * 0.5 + 0.03)) / (0.5 * (2.43 * 0.5 + 0.59) + 0.14), 6);
    const px = skyPixels(new Float32Array([0.5, 0.25, 1, 2, 0, 0]), 2, 1, 1, false);
    expect(Array.from(px)).toEqual([127, 63, Math.floor(shoulder(1) * 255), 255, 254, 0, 0, 255]);
    const lin = skyPixels(new Float32Array([0.18, 0.18, 0.18]), 1, 1, 2, true);
    expect(lin[0]).toBe(Math.floor(Math.pow(filmic(0.36), 1 / 2.2) * 255));
  });

  it('copies every piece of binary a frame holds', () => {
    const big = new Uint8Array(1000);
    const frame = { index: 1, gpu: { meshes: [{ positions: big.subarray(10, 20) }], sky: { rgb: big.subarray(0, 8) } } };
    const d = detach(frame);
    expect(d.gpu.meshes[0]!.positions.buffer.byteLength).toBe(10);
    expect(d.gpu.sky.rgb.byteLength).toBe(8);
    expect(d.index).toBe(1);
  });
});

describe('photographs', () => {
  it('names cached pictures with FNV-1a as the iPad did', () => {
    expect(stableHash('')).toBe('cbf29ce484222325');
    expect(stableHash('a')).toBe('af63dc4c8601ec8c');
  });

  it('describes a shot for an image model', () => {
    expect(gerund('run')).toBe('running');
    expect(gerund('dance')).toBe('dancing');
    expect(gerund('tie')).toBe('tying');
    expect(gerund('fly')).toBe('flying');
    expect(describeShot({ setting: 'beach', timeOfDay: 'day', kinds: ['dog', 'dog', 'ball'], action: 'run' }, 'sandy beach')).toBe('dog and ball running in a sandy beach');
  });
});

describe('the library', () => {
  it('serves finished videos, and nothing beside them', () => {
    expect(appFile('kyora-app://videos/2026-12-13%2008.02%20Fox.mp4', '/r', '/m', '/v')).toBe('/v/2026-12-13 08.02 Fox.mp4');
    expect(appFile('kyora-app://videos/a.jpg', '/r', '/m', '/v')).toBe('/v/a.jpg');
    expect(appFile('kyora-app://videos/a.json', '/r', '/m', '/v')).toBeNull();
    expect(appFile('kyora-app://videos/..%2Fsecret.mp4', '/r', '/m', '/v')).toBeNull();
    expect(appFile('kyora-app://videos/a.mp4', '/r', '/m')).toBeNull();
  });

  it('answers the byte ranges a player asks for', () => {
    expect(byteRange('bytes=0-', 1000)).toEqual({ start: 0, end: 999 });
    expect(byteRange('bytes=100-199', 1000)).toEqual({ start: 100, end: 199 });
    expect(byteRange('bytes=900-5000', 1000)).toEqual({ start: 900, end: 999 });
    expect(byteRange('bytes=-100', 1000)).toEqual({ start: 900, end: 999 });
    expect(byteRange('bytes=1000-', 1000)).toBeNull();
    expect(byteRange(null, 1000)).toBeNull();
  });

  it('saves a copy under a free name', () => {
    const taken = new Set(['/d/a.mp4', '/d/a (2).mp4']);
    expect(freeName('/d', 'a.mp4', (p) => taken.has(p))).toBe('a (3).mp4');
    expect(freeName('/d', 'b.mp4', (p) => taken.has(p))).toBe('b.mp4');
  });
});

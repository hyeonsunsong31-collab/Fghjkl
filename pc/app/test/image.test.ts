// On-device illustrations (SD-Turbo): the CLIP tokenizer against Hugging Face's own ids, the sampler's
// schedule as diffusers computes it, half-precision numbers, and — with the models present — a whole
// picture drawn on the processor.
import fs from 'node:fs';
import path from 'node:path';
import { execFileSync } from 'node:child_process';
import { describe, expect, it } from 'vitest';
import { ClipTokenizer, END, START } from '../src/main/image/clipTokenizer';
import { fromHalfBits, gaussian, sigma, sigmas, startLatents, toHalfBits, trailingTimesteps } from '../src/main/image/sdTurbo';

const models = process.env.KYORA_SD_MODELS ?? '/tmp/claude-0/s/754659447078/scratchpad/sdmodel';
const tokenizerFile = path.join(models, 'tokenizer', 'tokenizer.json');
const haveTokenizer = fs.existsSync(tokenizerFile);

// Hugging Face tokenizers 0.22 on microsoft/sd-turbo-webnn's tokenizer.json.
const GOLDEN: Record<string, number[]> = {
  'a photo of a cat': [49406, 320, 1125, 539, 320, 2368, 49407],
  'dog and ball running in a sandy beach': [49406, 1929, 537, 1069, 2761, 530, 320, 10355, 2117, 49407],
  'An illustration of a fox running in a forest trees, vibrant colours, soft light': [49406, 550, 6052, 539, 320, 3240, 2761, 530, 320, 4167, 4682, 267, 14270, 7626, 267, 3773, 1395, 49407],
  "Don't stop: 3 rockets & 12 stars!!": [49406, 847, 713, 1691, 281, 274, 13292, 261, 272, 273, 2895, 748, 49407],
  'café naïve résumé': [49406, 15304, 1097, 35689, 563, 29106, 7054, 4166, 49407],
  '고양이 cat': [49406, 36216, 254, 31625, 239, 34746, 2368, 49407],
  'knight walking in a medieval castle at night': [49406, 7355, 3941, 530, 320, 10789, 3540, 536, 930, 49407],
};

describe.skipIf(!haveTokenizer)('the CLIP tokenizer', () => {
  const tokenizer = haveTokenizer ? ClipTokenizer.fromJSON(fs.readFileSync(tokenizerFile, 'utf8')) : null!;
  it('reads text exactly as Hugging Face does', () => {
    for (const [text, ids] of Object.entries(GOLDEN)) expect([START, ...tokenizer.tokens(text), END]).toEqual(ids);
  });
  it('fills to 77 with the SD 2.x pad and cuts long prompts', () => {
    const ids = tokenizer.encode('a photo of a cat');
    expect(ids.length).toBe(77);
    expect(Array.from(ids.slice(0, 7))).toEqual(GOLDEN['a photo of a cat']);
    expect(ids[7]).toBe(0);
    expect(ids[76]).toBe(0);
    const long = tokenizer.encode('cat '.repeat(200));
    expect(long[0]).toBe(START);
    expect(long[76]).toBe(END);
  });
});

describe('the SD-Turbo sampler', () => {
  it('starts at t = 999, where σ is about 14.6146', () => {
    expect(trailingTimesteps(1)).toEqual([999]);
    expect(trailingTimesteps(2)).toEqual([999, 499]);
    expect(trailingTimesteps(4)).toEqual([999, 749, 499, 249]);
    expect(sigma(999)).toBeCloseTo(14.6146, 3);
    expect(sigma(0)).toBeCloseTo(0.0292, 3);
    expect(sigmas([999]).at(-1)).toBe(0);
  });

  it('draws the same noise for the same seed, normally distributed', () => {
    const a = startLatents(42, 1);
    const b = startLatents(42, 1);
    expect(a).toEqual(b);
    expect(startLatents(43, 1)[0]).not.toBe(a[0]);
    let mean = 0;
    let sq = 0;
    for (const v of a) { mean += v; sq += v * v; }
    mean /= a.length;
    const sd = Math.sqrt(sq / a.length - mean * mean);
    expect(Math.abs(mean)).toBeLessThan(0.05);
    expect(sd).toBeGreaterThan(0.95);
    expect(sd).toBeLessThan(1.05);
    expect(gaussian(1)()).toBe(gaussian(1)());
  });

  it('writes and reads half-precision numbers', () => {
    for (const v of [0, 1, -2, 0.5, 999, 14.6146, 65504, 1e-5, -3.14159]) {
      const back = fromHalfBits(toHalfBits(v));
      expect(Math.abs(back - v)).toBeLessThanOrEqual(Math.abs(v) * 1e-3 + 1e-7);
    }
    expect(toHalfBits(1)).toBe(0x3c00);
    expect(toHalfBits(-2)).toBe(0xc000);
    expect(toHalfBits(65504)).toBe(0x7bff);
    expect(toHalfBits(1e6)).toBe(0x7c00);
    expect(fromHalfBits(0x0001)).toBeCloseTo(2 ** -24, 30);
    expect(toHalfBits(2 ** -24)).toBe(1);
  });
});

const e2e = process.env.KYORA_SD_E2E === '1' && ['text_encoder', 'unet', 'vae_decoder'].every((d) => fs.existsSync(path.join(models, d, 'model.onnx')));

describe.skipIf(!e2e)('a whole picture on the processor', () => {
  it('draws a recognisable, colourful picture from a prompt', async () => {
    const { InProcessImageRunner } = await import('../src/main/image/imageRunner');
    const runner = new InProcessImageRunner();
    const provider = await runner.open({
      textEncoder: path.join(models, 'text_encoder', 'model.onnx'), unet: path.join(models, 'unet', 'model.onnx'),
      vaeDecoder: path.join(models, 'vae_decoder', 'model.onnx'), tokenizer: tokenizerFile,
    }, 'cpu', 4);
    expect(provider).toBe('cpu');
    const out = await runner.generate(process.env.KYORA_SD_PROMPT ?? 'a red fox running in a green forest, colorful storybook illustration', 7);
    expect(out.width).toBe(512);
    expect(out.height).toBe(512);
    let sum = 0;
    let sq = 0;
    const n = out.width * out.height;
    for (let i = 0; i < n; i++) {
      const l = (out.rgba[i * 4]! + out.rgba[i * 4 + 1]! + out.rgba[i * 4 + 2]!) / 3;
      sum += l;
      sq += l * l;
    }
    const mean = sum / n;
    const sd = Math.sqrt(sq / n - mean * mean);
    expect(mean).toBeGreaterThan(20);
    expect(mean).toBeLessThan(235);
    expect(sd).toBeGreaterThan(15);
    const raw = path.join(models, 'out.rgba');
    fs.writeFileSync(raw, out.rgba);
    try { execFileSync('ffmpeg', ['-v', 'error', '-y', '-f', 'rawvideo', '-pix_fmt', 'rgba', '-s', '512x512', '-i', raw, path.join(models, 'out.png')]); } catch { /* a look only */ }
    console.log(`picture in ${Math.round(out.ms)} ms, mean ${mean.toFixed(1)}, contrast ${sd.toFixed(1)}`);
    await runner.close();
  }, 600_000);
});

describe('pictures for the video studio', () => {
  it('describes a shot in the illustration style, with a seed that stays the same', async () => {
    const { illustrationPrompt, seedOf } = await import('../src/main/image/prompts');
    const p = illustrationPrompt('dog and ball running in a sandy beach');
    expect(p.startsWith('dog and ball running in a sandy beach, ')).toBe(true);
    expect(p).toMatch(/illustration/);
    expect(seedOf('0|a fox')).toBe(seedOf('0|a fox'));
    expect(seedOf('0|a fox')).not.toBe(seedOf('1|a fox'));
    expect(seedOf('')).toBe(0x811c9dc5);
  });

  it('finds the picture model only when all four files are there', async () => {
    const os = await import('node:os');
    const { imageModels } = await import('../src/main/image/ImageProcess');
    const root = fs.mkdtempSync(path.join(os.tmpdir(), 'kyora-sd-'));
    expect(imageModels(root)).toBeNull();
    const dir = path.join(root, 'sd-turbo');
    fs.mkdirSync(dir);
    for (const f of ['text_encoder.onnx', 'unet.onnx', 'vae_decoder.onnx']) fs.writeFileSync(path.join(dir, f), 'x');
    expect(imageModels(root)).toBeNull();
    fs.writeFileSync(path.join(dir, 'tokenizer.json'), '{}');
    expect(imageModels(root)?.unet).toBe(path.join(dir, 'unet.onnx'));
    fs.rmSync(root, { recursive: true, force: true });
  });
});

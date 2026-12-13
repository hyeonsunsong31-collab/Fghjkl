// The PC's eyes: PaddleOCR's steps around its two networks (the recogniser's characters, the detector's
// size, the boxes in a probability map, CTC decoding, reading order), the words the models' labels
// become, and — when the text models are on this machine (KYORA_OCR_MODELS, a folder with the
// downloaded models/ocr files) — a real read of Korean and English.
import fs from 'node:fs';
import path from 'node:path';
import { describe, expect, it } from 'vitest';
import { ctcCharacters, ctcDecode, detectBoxes, detectorSize, readingOrder, type ReadLine } from '../src/main/vision/ocr';
import { COCO_WORDS, IMAGENET_WORDS, sceneWords } from '../src/main/vision/labels';

describe('text reading steps', () => {
  it("reads the recogniser's characters as PaddleOCR does (YAML quoting, blank first, space last)", () => {
    const yml = "PostProcess:\n  name: CTCLabelDecode\n  character_dict:\n  - 가\n  - '!'\n  - ''''\n  - '#'\n  - a\n";
    expect(ctcCharacters(yml)).toEqual(['', '가', '!', "'", '#', 'a', ' ']);
  });

  it('sizes the detector input to multiples of 32 within the longest side', () => {
    expect(detectorSize(1920, 1080, 1280)).toEqual({ width: 1280, height: 704 });
    expect(detectorSize(100, 40, 1280)).toEqual({ width: 96, height: 32 });
  });

  it('finds a text box in a probability map, grown by the unclip ratio, in picture pixels', () => {
    const W = 64, H = 32;
    const map = new Float32Array(W * H);
    for (let y = 12; y < 20; y++) for (let x = 10; x < 50; x++) map[y * W + x] = 0.9;
    const boxes = detectBoxes(map, W, H, W * 2, H * 2);
    expect(boxes).toHaveLength(1);
    const [tl, tr, br, bl] = boxes[0];
    expect(tl[0]).toBeLessThan(20);
    expect(tr[0]).toBeGreaterThan(98);
    expect(bl[1] - tl[1]).toBeGreaterThan(16); // 8 rows × 2, plus the unclip margin
    expect(br[1]).toBeGreaterThan(tr[1]);
  });

  it('decodes CTC greedily: repeats and blanks dropped, Hangul composed', () => {
    const chars = ['', '안', '녕', ' '];
    const steps = [[0.1, 0.8, 0.05, 0.05], [0.1, 0.8, 0.05, 0.05], [0.9, 0.05, 0.03, 0.02], [0.1, 0.1, 0.7, 0.1], [0.1, 0.1, 0.1, 0.7]];
    const probs = new Float32Array(steps.flat());
    const r = ctcDecode(probs, steps.length, 4, chars);
    expect(r.text).toBe('안녕 ');
    expect(r.score).toBeCloseTo((0.8 + 0.7 + 0.7) / 3, 5);
  });

  it('puts pieces in reading order and joins pieces on one line', () => {
    const piece = (text: string, x: number, y: number): ReadLine => ({ text, score: 0.9, box: [[x, y], [x + 50, y], [x + 50, y + 20], [x, y + 20]] });
    const lines = readingOrder([piece('world', 70, 12), piece('second', 0, 60), piece('hello', 0, 10)], 200);
    expect(lines.map((l) => l.text)).toEqual(['hello world', 'second']);
  });
});

describe('what the models call things, in the Core\'s words', () => {
  it('maps COCO and ImageNet names to the words SceneSummary knows', () => {
    expect(COCO_WORDS['cell phone']).toBe('cellphone');
    expect(IMAGENET_WORDS['golden retriever']).toBe('dog');
    expect(IMAGENET_WORDS['notebook']).toBe('laptop');
    expect(IMAGENET_WORDS['coffee mug']).toBe('mug');
  });

  it('counts people, lists animals apart and keeps the best labels', () => {
    const w = sceneWords(
      [{ name: 'person', score: 0.9 }, { name: 'person', score: 0.4 }, { name: 'cup', score: 0.7 }, { name: 'dog', score: 0.8 }, { name: 'laptop', score: 0.5 }],
      [{ name: 'notebook', score: 0.5 }, { name: 'laptop', score: 0.3 }, { name: 'tabby', score: 0.3 }, { name: 'tiger cat', score: 0.25 }, { name: 'web site', score: 0.05 }],
    );
    expect(w.people).toBe(1);
    expect(w.animals).toEqual(['dog', 'cat']); // the detector's dog; the classifier's cat breeds add up to 0.55
    expect(w.labels[0].name).toBe('laptop'); // notebook + laptop, 0.8
    expect(w.labels[0].confidence).toBeCloseTo(0.8, 5);
    expect(w.labels.map((l) => l.name)).toEqual(['laptop', 'cup']); // "screen" (web site) under 0.1
  });
});

const models = process.env.KYORA_OCR_MODELS;
const have = !!models && fs.existsSync(path.join(models, 'korean_PP-OCRv5_mobile_rec.onnx'));

describe.skipIf(!have)('reading text with the downloaded models', () => {
  it('reads Korean and English lines', async () => {
    const { InProcessOcrRunner } = await import('../src/main/vision/ocrRunner');
    const r = new InProcessOcrRunner();
    await r.open({ detector: path.join(models!, 'PP-OCRv5_mobile_det.onnx'), recogniser: path.join(models!, 'korean_PP-OCRv5_mobile_rec.onnx'), characters: path.join(models!, 'korean_PP-OCRv5_mobile_rec.yml') }, 'cpu', 2);
    const picture = JSON.parse(fs.readFileSync(path.join(models!, 'test-picture.json'), 'utf8')) as { width: number; height: number; base64: string; lines: string[] };
    const lines = await r.read({ width: picture.width, height: picture.height, data: new Uint8Array(Buffer.from(picture.base64, 'base64')), order: 'rgba' });
    expect(lines.map((l) => l.text)).toEqual(picture.lines);
    await r.close();
  }, 60_000);
});

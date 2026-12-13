// The utility process that reads text in pictures (started by OcrProcess.ts): one request at a time.
import { InProcessOcrRunner, type OcrModels, type OcrProvider, type ReadOptions } from './ocrRunner';
import type { ReadLine } from './ocr';

export type OcrRequest =
  | { id: number; op: 'open'; models: OcrModels; provider: OcrProvider; threads: number }
  | { id: number; op: 'read'; width: number; height: number; data: Uint8Array; order: 'rgba' | 'bgra'; options: ReadOptions }
  | { id: number; op: 'close' };
export interface OcrReply { id: number; error?: string; provider?: OcrProvider; lines?: ReadLine[]; ms?: number }

const port = (process as unknown as { parentPort: { on(event: 'message', f: (e: { data: unknown }) => void): void; postMessage(m: unknown): void } }).parentPort;
const runner = new InProcessOcrRunner();
let queue: Promise<void> = Promise.resolve();

port.on('message', (e) => {
  const req = e.data as OcrRequest;
  queue = queue.then(async () => {
    const reply: OcrReply = { id: req.id };
    const began = Date.now();
    try {
      if (req.op === 'open') reply.provider = await runner.open(req.models, req.provider, req.threads);
      else if (req.op === 'read') reply.lines = await runner.read({ width: req.width, height: req.height, data: req.data, order: req.order }, req.options);
      else await runner.close();
    } catch (err: any) {
      reply.error = err?.message ?? String(err);
    }
    reply.ms = Date.now() - began;
    port.postMessage(reply);
  });
});

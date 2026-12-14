// The utility process that draws pictures (started by ImageProcess.ts): one request at a time.
import { InProcessImageRunner, type Generated, type ImageModels, type ImageProvider } from './imageRunner';

export type ImageRequest =
  | { id: number; op: 'open'; models: ImageModels; provider: ImageProvider; threads: number }
  | { id: number; op: 'generate'; prompt: string; seed: number; steps: number }
  | { id: number; op: 'close' };
export interface ImageReply { id: number; error?: string; provider?: ImageProvider; deviceId?: number; image?: Generated; ms?: number }

// onnxruntime keeps float16 tensors in a Float16Array when the JavaScript engine has one (Electron's
// does), but its native binding reads only the older typed arrays and sees such a tensor as empty:
// here every float16 tensor stays in a Uint16Array of binary16 bits, as onnxruntime does without one.
Reflect.deleteProperty(globalThis, 'Float16Array');

const port = (process as unknown as { parentPort: { on(event: 'message', f: (e: { data: unknown }) => void): void; postMessage(m: unknown): void } }).parentPort;
const runner = new InProcessImageRunner();
let queue: Promise<void> = Promise.resolve();

port.on('message', (e) => {
  const req = e.data as ImageRequest;
  queue = queue.then(async () => {
    const reply: ImageReply = { id: req.id };
    const began = Date.now();
    try {
      if (req.op === 'open') {
        reply.provider = await runner.open(req.models, req.provider, req.threads);
        reply.deviceId = runner.deviceId;
      } else if (req.op === 'generate') {
        reply.image = await runner.generate(req.prompt, req.seed, req.steps);
      } else {
        await runner.close();
      }
    } catch (err: any) {
      reply.error = err?.message ?? String(err);
    }
    reply.ms = Date.now() - began;
    port.postMessage(reply);
  });
});

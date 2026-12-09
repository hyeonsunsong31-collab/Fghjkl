// The utility process that makes Kokoro's speech (started by KokoroProcess.ts): requests come in from
// the app one at a time, the samples go back.
import { InProcessKokoroRunner, type KokoroReply, type KokoroRequest } from './kokoroRunner';

const port = (process as unknown as { parentPort: { on(event: 'message', f: (e: { data: unknown }) => void): void; postMessage(m: unknown): void } }).parentPort;
const runner = new InProcessKokoroRunner();
let queue: Promise<void> = Promise.resolve();

port.on('message', (e) => {
  const req = e.data as KokoroRequest;
  queue = queue.then(async () => {
    const reply: KokoroReply = { id: req.id };
    try {
      if (req.op === 'open') await runner.open(req.model, req.provider, req.threads);
      else if (req.op === 'run') reply.samples = await runner.run(req.tokens, req.style, req.speed);
      else await runner.close();
    } catch (err: any) {
      reply.error = err?.message ?? String(err);
    }
    port.postMessage(reply);
  });
});

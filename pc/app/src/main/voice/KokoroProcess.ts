// Kokoro's network in Electron's utility process (see kokoroRunner.ts for why). If that process ends
// (a GPU driver taking it down, say), what was asked fails with KokoroRunnerLost and the next open
// starts a new one.
import { utilityProcess, type UtilityProcess } from 'electron';
import { Log } from '../support/log';
import { KokoroRunnerLost, type KokoroProvider, type KokoroReply, type KokoroRequest, type KokoroRunner } from './kokoroRunner';

type Pending = { resolve: (r: KokoroReply) => void; reject: (e: Error) => void; timer: NodeJS.Timeout };
type Ask = KokoroRequest extends infer R ? (R extends { id: number } ? Omit<R, 'id'> : never) : never;

export class KokoroProcess implements KokoroRunner {
  private child?: UtilityProcess;
  private nextId = 1;
  private pending = new Map<number, Pending>();

  constructor(private readonly script: string) {}

  private start(): UtilityProcess {
    if (this.child) return this.child;
    const child = utilityProcess.fork(this.script, [], { serviceName: 'Kyora voice', stdio: 'pipe' });
    child.stdout?.on('data', (d) => Log.voice.info(`[kokoro] ${String(d).trim()}`));
    child.stderr?.on('data', (d) => Log.voice.warn(`[kokoro] ${String(d).trim()}`));
    child.on('message', (reply: KokoroReply) => {
      const p = this.pending.get(reply.id);
      if (!p) return;
      this.pending.delete(reply.id);
      clearTimeout(p.timer);
      p.resolve(reply);
    });
    child.on('exit', (code) => {
      if (this.child === child) this.child = undefined;
      if (this.pending.size) Log.voice.error(`Kokoro's process ended (code ${code}) with ${this.pending.size} request(s) waiting`);
      for (const [id, p] of this.pending) {
        clearTimeout(p.timer);
        p.reject(new KokoroRunnerLost(`Kokoro's process ended (code ${code})`));
        this.pending.delete(id);
      }
    });
    this.child = child;
    return child;
  }

  private ask(message: Ask, timeoutMs: number): Promise<KokoroReply> {
    const child = this.start();
    const id = this.nextId++;
    return new Promise<KokoroReply>((resolve, reject) => {
      const timer = setTimeout(() => {
        this.pending.delete(id);
        reject(new KokoroRunnerLost(`Kokoro did not answer in ${Math.round(timeoutMs / 1000)} s`));
        child.kill();
      }, timeoutMs);
      this.pending.set(id, { resolve, reject, timer });
      child.postMessage({ ...message, id });
    }).then((reply) => {
      if (reply.error) throw new Error(reply.error);
      return reply;
    });
  }

  async open(model: string, provider: KokoroProvider, threads: number): Promise<void> {
    await this.ask({ op: 'open', model, provider, threads }, 120_000);
  }

  async run(tokens: number[], style: Float32Array, speed: number): Promise<Float32Array> {
    const reply = await this.ask({ op: 'run', tokens, style, speed }, 60_000);
    return reply.samples instanceof Float32Array ? reply.samples : Float32Array.from((reply.samples as unknown as number[]) ?? []);
  }

  async close(): Promise<void> {
    if (!this.child) return;
    await this.ask({ op: 'close' }, 10_000).catch(() => undefined);
  }

  /** At quit: end the process. */
  stop() {
    this.child?.kill();
    this.child = undefined;
  }
}

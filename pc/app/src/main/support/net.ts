// Small networking helpers shared by the local AI servers (llama-server, whisper-server).
import net from 'node:net';

/** A free TCP port on the loopback interface. */
export function freePort(): Promise<number> {
  return new Promise((resolve, reject) => {
    const srv = net.createServer();
    srv.unref();
    srv.on('error', reject);
    srv.listen(0, '127.0.0.1', () => {
      const port = (srv.address() as net.AddressInfo).port;
      srv.close(() => resolve(port));
    });
  });
}

/** Flags a command-line program understands, read from its --help output (cached per binary). */
const helpCache = new Map<string, Set<string>>();
export async function helpFlags(binary: string, spawnHelp: (binary: string) => Promise<string>): Promise<Set<string>> {
  const cached = helpCache.get(binary);
  if (cached) return cached;
  const out = await spawnHelp(binary).catch(() => '');
  const flags = new Set<string>();
  for (const m of out.matchAll(/(?:^|[\s,])(--?[a-z0-9][a-z0-9-]*)/g)) flags.add(m[1]);
  // A --help that failed or timed out is asked again next time.
  if (flags.size) helpCache.set(binary, flags);
  return flags;
}

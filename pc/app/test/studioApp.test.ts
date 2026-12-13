// The studio's app side: the coding agent's prompt (files in the original's order, trimmed to the
// budget, last problems), its JSON schema, and the Wi-Fi server (serves the product's folder, nothing
// outside it).
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { describe, expect, it } from 'vitest';
import { codePlanSchema, makePrompt, rank, type AgentWorkspace } from '../src/main/studio/CodeAgent';
import { LocalWebServer } from '../src/main/studio/LocalWebServer';

describe("the coding agent's prompt", () => {
  const files: Record<string, string> = {
    '/style.css': 'body { color: red; }',
    '/index.html': '<!doctype html><script src="game.js"></script>',
    '/game.js': 'let speed = 1;\n'.repeat(50),
    '/dist/old.zip': 'zip',
    '/data.json': '{"level": 1}',
  };
  const ws: AgentWorkspace = {
    files: async () => Object.keys(files),
    read: async (p) => files[p] ?? null,
    size: async (p) => (files[p] ?? '').length,
    apply: async () => ({ applied: [], failed: [] }),
    verify: async () => [],
  };

  it('ranks the entry page first, then pages, scripts, styles, data', () => {
    expect(['/style.css', '/a.js', '/index.html', '/x.bin', '/b.json', '/p.html'].sort((a, b) => rank(a) - rank(b)))
      .toEqual(['/index.html', '/p.html', '/a.js', '/style.css', '/b.json', '/x.bin']);
  });

  it('shows the files in that order, leaves out dist, trims to the budget and lists the problems', async () => {
    const prompt = await makePrompt('make it faster', ws, ['✗ error: speed is not defined'], 400, false);
    expect(prompt.startsWith('Request: make it faster')).toBe(true);
    expect(prompt).not.toContain('/dist/old.zip');
    expect(prompt.indexOf('=== /index.html ===')).toBeLessThan(prompt.indexOf('=== /game.js ==='));
    expect(prompt).toContain('… (rest of the file not shown)');
    expect(prompt).toContain('✗ error: speed is not defined');
    expect(prompt.trim().endsWith('Write the summary in English.')).toBe(true);
  });

  it('asks for the summary before the edits (GeneratedCodePlan, at most 8 edits)', () => {
    expect(Object.keys(codePlanSchema.properties)).toEqual(['summary', 'edits']);
    expect(codePlanSchema.properties.edits.maxItems).toBe(8);
    expect(Object.keys(codePlanSchema.properties.edits.items.properties)).toEqual(['path', 'action', 'search', 'replacement']);
  });
});

describe('the Wi-Fi server', () => {
  it("serves the product's folder and nothing outside it", async () => {
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'kyora-web-'));
    fs.mkdirSync(path.join(dir, 'site'));
    fs.writeFileSync(path.join(dir, 'site', 'index.html'), '<h1>hello</h1>');
    fs.writeFileSync(path.join(dir, 'secret.txt'), 'no');
    const server = new LocalWebServer();
    try {
      const link = await server.serve(path.join(dir, 'site'));
      expect(link).toMatch(/^http:\/\/[\d.]+:\d+\/$/);
      const local = `http://127.0.0.1:${server.port}`;
      expect(await (await fetch(local + '/')).text()).toBe('<h1>hello</h1>');
      expect((await fetch(local + '/index.html')).headers.get('content-type')).toContain('text/html');
      // A way out of the folder never reaches the file next to it.
      const out = await fetch(local + '/%2e%2e/secret.txt');
      expect(out.status).not.toBe(200);
      expect(await out.text()).not.toBe('no');
      expect((await fetch(local + '/nothing.js')).status).toBe(404);
    } finally {
      server.stop();
      fs.rmSync(dir, { recursive: true, force: true });
    }
  });
});

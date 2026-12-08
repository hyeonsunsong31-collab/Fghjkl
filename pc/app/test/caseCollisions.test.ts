// Kyora is developed on Linux but runs on Windows, whose file system ignores case: two modules whose
// names differ only by case (holo.ts / Holo.tsx) resolve to the same file there and break the build.
import fs from 'node:fs';
import path from 'node:path';
import { describe, expect, it } from 'vitest';

const root = path.resolve(__dirname, '..');

function files(dir: string, out: string[] = []): string[] {
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    const full = path.join(dir, entry.name);
    if (entry.isDirectory()) files(full, out);
    else out.push(path.relative(root, full));
  }
  return out;
}

describe('module names on a case-insensitive file system', () => {
  it('has no two sources that differ only by case or extension', () => {
    const seen = new Map<string, string>();
    const clashes: string[] = [];
    for (const file of [...files(path.join(root, 'src')), ...files(path.join(root, 'test'))]) {
      const key = file.replace(/\.(tsx?|jsx?|mjs|cjs|css)$/, '').toLowerCase();
      const other = seen.get(key);
      if (other && other !== file) clashes.push(`${other} <-> ${file}`);
      else seen.set(key, file);
    }
    expect(clashes).toEqual([]);
  });
});

// UserDefaults of the original (JarvisVoiceProcessing, JarvisAddresseeMode, JarvisStartup*, …) as a
// small JSON file next to the records. Writes are atomic (temp file + rename).
import fs from 'node:fs';
import path from 'node:path';
import { JarvisPaths } from '../paths';

class DefaultsStore {
  private data: Record<string, unknown> | null = null;
  private get file() { return path.join(JarvisPaths.root, 'settings.json'); }

  private load(): Record<string, unknown> {
    if (this.data) return this.data;
    try { this.data = JSON.parse(fs.readFileSync(this.file, 'utf8')); } catch { this.data = {}; }
    return this.data!;
  }

  private save() {
    try {
      const tmp = this.file + '.tmp';
      fs.writeFileSync(tmp, JSON.stringify(this.data ?? {}, null, 1));
      fs.renameSync(tmp, this.file);
    } catch { /* settings stay in memory */ }
  }

  get<T>(key: string): T | undefined { return this.load()[key] as T | undefined; }
  string(key: string): string | null { const v = this.load()[key]; return typeof v === 'string' ? v : null; }
  bool(key: string): boolean { return this.load()[key] === true; }
  set(key: string, value: unknown) { this.load()[key] = value; this.save(); }
  remove(key: string) { delete this.load()[key]; this.save(); }
}

export const Defaults = new DefaultsStore();

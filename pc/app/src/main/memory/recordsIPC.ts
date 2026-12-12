// The history panel's window on the records: the conversation (searchable), the tasks with their
// explanations, the files Kyora made, the counts; the transcript export; and "show in folder" for a
// file (the iPad's share button) — only ever for Kyora's own files in Documents\Kyora.
import { ipcMain, shell } from 'electron';
import fs from 'node:fs';
import path from 'node:path';
import { IPC, type RecordsList, type RecordsRequest } from '../../shared/ipc';
import { JarvisPaths } from '../paths';
import type { RecordKeeper } from './RecordKeeper';

/** A file of Kyora's own from a record's path — relative to Documents (as the artifacts table keeps
 *  it) or absolute (a fresh export) — or null when it points anywhere outside Kyora's folder. */
export function ownFile(p: string, documents: string, root: string): string | null {
  if (!p || p.includes('\0')) return null;
  const full = path.resolve(path.isAbsolute(p) ? p : path.join(documents, p));
  const base = path.resolve(root);
  const fold = (s: string) => (process.platform === 'win32' ? s.toLowerCase() : s);
  return fold(full).startsWith(fold(base) + path.sep) ? full : null;
}

export function serveRecords(records: RecordKeeper) {
  ipcMain.handle(IPC.records, async (_e, r: RecordsRequest) => {
    switch (r?.kind) {
      case 'list': {
        const search = typeof r.search === 'string' && r.search.trim() ? r.search : undefined;
        const list: RecordsList = {
          messages: records.recentMessages(200, search), runs: records.recentRuns(100), artifacts: records.recentArtifacts(100), stats: records.stats(),
        };
        return list;
      }
      case 'explanations':
        return typeof r.runID === 'string' ? records.explanations(r.runID) : [];
      case 'export':
        return records.exportTranscript();
      case 'reveal': {
        const file = typeof r.path === 'string' ? ownFile(r.path, JarvisPaths.documents, JarvisPaths.root) : null;
        if (!file || !fs.existsSync(file)) return false;
        shell.showItemInFolder(file);
        return true;
      }
      default:
        return null;
    }
  });
}

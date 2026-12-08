// Records everything (requirement 2): tasks run, commands entered, every output (files of any
// type, conversation text, explanations by purpose, adjustment options, recommendations) and the
// latest workflow checkpoint.
//
// Storage: SQLite (the original schema, WAL) + an append-only JSONL journal per day in
// Documents\Kyora\Logs. A database copied over from the iPad's Kyora folder opens as is.
import { DatabaseSync, type StatementSync } from 'node:sqlite';
import { createHash, randomUUID } from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import { JarvisPaths, ensure } from '../paths';
import { Log } from '../support/log';
import type { AgentTurnResult, DetectedLanguage, Explanation, ExplanationKind, InputModality, StepStatus, Workflow } from '../../shared/types';

export interface MessageRecord { id: string; timestamp: number; role: string; text: string; language: string; runID?: string | null }
export interface RunRecord { id: string; title: string; status: string; action: string; start: number; end?: number | null; estimated?: number | null; actual?: number | null; error?: string | null }
export interface ArtifactRecord { id: string; path: string; type: string; size: number; timestamp: number; description: string }
export interface Stats { commands: number; runs: number; messages: number; explanations: number; artifacts: number }
export interface WorkflowCheckpoint { workflow: Workflow; savedAt: number; context: Record<string, string> }

/** Swift's default Date encoding (seconds since 2001-01-01). */
export const swiftNow = () => Date.now() / 1000 - 978_307_200;

const UTIS: Record<string, string> = {
  png: 'public.png', jpg: 'public.jpeg', jpeg: 'public.jpeg', gif: 'com.compuserve.gif', heic: 'public.heic', webp: 'org.webmproject.webp',
  mp4: 'public.mpeg-4', mov: 'com.apple.quicktime-movie', m4a: 'com.apple.m4a-audio', wav: 'com.microsoft.waveform-audio', mp3: 'public.mp3',
  txt: 'public.plain-text', md: 'net.daringfireball.markdown', json: 'public.json', html: 'public.html', htm: 'public.html', css: 'public.css',
  js: 'com.netscape.javascript-source', srt: 'public.plain-text', csv: 'public.comma-separated-values-text', pdf: 'com.adobe.pdf',
  zip: 'public.zip-archive', obj: 'public.geometry-definition-format', usdz: 'com.pixar.universal-scene-description-mobile',
  glb: 'org.khronos.gltf-binary', gltf: 'org.khronos.gltf', exe: 'com.microsoft.windows-executable', sh: 'public.shell-script',
  swift: 'public.swift-source', py: 'public.python-script', svg: 'public.svg-image', ics: 'com.apple.ical.ics', vcf: 'public.vcard',
};

function dayString(d = new Date()): string {
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
}

export class RecordKeeper {
  private db?: DatabaseSync;
  private statements = new Map<string, StatementSync>();
  /** A new conversation per launch, as on the iPad (earlier messages are still shown on restart). */
  readonly conversationID = randomUUID().toUpperCase();

  constructor(file = JarvisPaths.database) {
    try {
      ensure(path.dirname(file));
      const db = new DatabaseSync(file);
      db.exec('PRAGMA journal_mode=WAL;');
      db.exec('PRAGMA synchronous=NORMAL;');
      db.exec('PRAGMA foreign_keys=ON;');
      RecordKeeper.migrate(db);
      this.db = db;
    } catch (e: any) {
      Log.memory.error(`Database unavailable: ${e?.message ?? e}`);
    }
  }

  private static migrate(db: DatabaseSync) {
    db.exec(`
    CREATE TABLE IF NOT EXISTS commands(id TEXT PRIMARY KEY, ts REAL, text TEXT, modality TEXT, language TEXT,
        transcript TEXT, confidence REAL, intent TEXT);
    CREATE TABLE IF NOT EXISTS runs(id TEXT PRIMARY KEY, command_id TEXT, ts_start REAL, ts_end REAL, title TEXT,
        status TEXT, action TEXT, estimated REAL, actual REAL, error TEXT);
    CREATE TABLE IF NOT EXISTS steps(id TEXT PRIMARY KEY, run_id TEXT, idx INTEGER, title TEXT, tool TEXT, args TEXT,
        result TEXT, status TEXT, ts_start REAL, ts_end REAL, error TEXT);
    CREATE TABLE IF NOT EXISTS messages(id TEXT PRIMARY KEY, conversation_id TEXT, ts REAL, role TEXT, text TEXT,
        language TEXT, run_id TEXT);
    CREATE TABLE IF NOT EXISTS explanations(id TEXT PRIMARY KEY, run_id TEXT, ts REAL, kind TEXT, text TEXT, language TEXT);
    CREATE TABLE IF NOT EXISTS options(id TEXT PRIMARY KEY, run_id TEXT, ts REAL, label TEXT, utterance TEXT, chosen INTEGER DEFAULT 0);
    CREATE TABLE IF NOT EXISTS recommendations(id TEXT PRIMARY KEY, run_id TEXT, ts REAL, text TEXT, utterance TEXT);
    CREATE TABLE IF NOT EXISTS artifacts(id TEXT PRIMARY KEY, run_id TEXT, ts REAL, path TEXT, uti TEXT, size INTEGER,
        sha256 TEXT, description TEXT);
    CREATE TABLE IF NOT EXISTS checkpoints(workflow_id TEXT PRIMARY KEY, ts REAL, finished INTEGER, json TEXT);
    CREATE TABLE IF NOT EXISTS kv(key TEXT PRIMARY KEY, value TEXT);
    CREATE INDEX IF NOT EXISTS idx_messages_ts ON messages(ts);
    CREATE INDEX IF NOT EXISTS idx_commands_ts ON commands(ts);
    CREATE INDEX IF NOT EXISTS idx_runs_ts ON runs(ts_start);
    `);
  }

  get available(): boolean { return !!this.db; }

  private stmt(sql: string): StatementSync | undefined {
    if (!this.db) return undefined;
    let s = this.statements.get(sql);
    if (!s) { s = this.db.prepare(sql); this.statements.set(sql, s); }
    return s;
  }

  private write(sql: string, values: (string | number | null)[]) {
    try { this.stmt(sql)?.run(...values); } catch (e: any) { Log.memory.error(`DB write failed: ${e?.message ?? e}`); }
  }

  private query(sql: string, values: (string | number | null)[] = []): Record<string, any>[] {
    try { return (this.stmt(sql)?.all(...values) as Record<string, any>[]) ?? []; } catch (e: any) { Log.memory.error(`DB query failed: ${e?.message ?? e}`); return []; }
  }

  // Journal -------------------------------------------------------------------------------------------

  private journal(type: string, payload: Record<string, unknown>) {
    const entry: Record<string, unknown> = { ...payload, type, ts: new Date().toISOString().replace(/\.\d{3}Z$/, 'Z') };
    // Sorted keys, as the original's JSONSerialization(.sortedKeys).
    const sorted: Record<string, unknown> = {};
    for (const k of Object.keys(entry).sort()) sorted[k] = entry[k] ?? null;
    try { fs.appendFileSync(path.join(JarvisPaths.logs, `${dayString()}.jsonl`), JSON.stringify(sorted) + '\n'); } catch { /* journal is best effort */ }
  }

  // Logging API -----------------------------------------------------------------------------------------

  logCommand(text: string, modality: InputModality, language: DetectedLanguage, transcript: string | null, confidence: number | null, intent: string | null): string {
    const id = randomUUID().toUpperCase();
    this.write('INSERT INTO commands VALUES(?,?,?,?,?,?,?,?)', [id, Date.now() / 1000, text, modality, language, transcript, confidence, intent]);
    this.journal('command', { id, text, modality, language, intent, confidence });
    return id;
  }

  beginRun(commandID: string | null, title: string, action: string, estimated: number | null): string {
    const id = randomUUID().toUpperCase();
    this.write('INSERT INTO runs(id, command_id, ts_start, title, status, action, estimated) VALUES(?,?,?,?,?,?,?)',
      [id, commandID, Date.now() / 1000, title, 'running', action, estimated]);
    this.journal('run.begin', { id, title, action, estimated });
    return id;
  }

  endRun(id: string, success: boolean, actual: number, error: string | null) {
    this.write('UPDATE runs SET ts_end=?, status=?, actual=?, error=? WHERE id=?', [Date.now() / 1000, success ? 'succeeded' : 'failed', actual, error, id]);
    this.journal('run.end', { id, success, actual, error });
  }

  logStep(runID: string, index: number, title: string, tool: string | null, args: string | null, result: string | null,
    status: StepStatus, start: Date | null, end: Date | null, error: string | null) {
    this.write('INSERT OR REPLACE INTO steps VALUES(?,?,?,?,?,?,?,?,?,?,?)',
      [`${runID}#${index}`, runID, index, title, tool, args, result, status, start ? start.getTime() / 1000 : null, end ? end.getTime() / 1000 : null, error]);
    this.journal('step', { run: runID, index, title, tool, status, result, error });
  }

  logMessage(role: string, text: string, language: DetectedLanguage, runID: string | null) {
    if (!text) return;
    this.write('INSERT INTO messages VALUES(?,?,?,?,?,?,?)', [randomUUID().toUpperCase(), this.conversationID, Date.now() / 1000, role, text, language, runID]);
    this.journal('message', { role, text, language, run: runID });
  }

  logTurn(result: AgentTurnResult, runID: string) {
    const now = Date.now() / 1000;
    for (const e of result.explanations) {
      this.write('INSERT INTO explanations VALUES(?,?,?,?,?,?)', [randomUUID().toUpperCase(), runID, now, e.kind, e.text, result.language]);
      this.journal('explanation', { run: runID, kind: e.kind, text: e.text });
    }
    for (const o of result.options) {
      this.write('INSERT INTO options(id, run_id, ts, label, utterance) VALUES(?,?,?,?,?)', [o.id, runID, now, o.label, o.utterance]);
      this.journal('option', { run: runID, label: o.label, utterance: o.utterance });
    }
    for (const r of result.recommendations) {
      this.write('INSERT INTO recommendations VALUES(?,?,?,?,?)', [r.id, runID, now, r.text, r.utterance ?? null]);
      this.journal('recommendation', { run: runID, text: r.text });
    }
  }

  markOptionChosen(optionID: string) { this.write('UPDATE options SET chosen=1 WHERE id=?', [optionID]); }

  /** Store any generated file and record it (requirement 2: files of all types). */
  saveArtifact(data: Uint8Array, filename: string, runID: string | null, description: string): string | null {
    const dir = ensure(path.join(JarvisPaths.artifacts, dayString(), runID ?? 'manual'));
    const file = path.join(dir, filename);
    try { fs.writeFileSync(file, data); } catch (e: any) { Log.memory.error(`Artifact write failed: ${e?.message ?? e}`); return null; }
    this.registerArtifact(file, runID, description);
    return file;
  }

  /** Record a file that was written elsewhere (exports, downloads, snapshots). */
  registerArtifact(file: string, runID: string | null, description: string) {
    let size = 0;
    let sha = '';
    try {
      const data = fs.readFileSync(file);
      size = data.length;
      sha = createHash('sha256').update(data).digest('hex');
    } catch { sha = createHash('sha256').update('').digest('hex'); }
    const ext = path.extname(file).slice(1).toLowerCase();
    const uti = UTIS[ext] ?? 'public.data';
    const rel = path.relative(JarvisPaths.documents, file).split(path.sep).join('/');
    this.write('INSERT INTO artifacts VALUES(?,?,?,?,?,?,?,?)', [randomUUID().toUpperCase(), runID, Date.now() / 1000, rel, uti, size, sha, description]);
    this.journal('artifact', { path: rel, uti, size, sha256: sha, description });
  }

  // Checkpoints -------------------------------------------------------------------------------------------

  saveCheckpoint(checkpoint: WorkflowCheckpoint, progress: number, finished: boolean) {
    this.write('INSERT OR REPLACE INTO checkpoints VALUES(?,?,?,?)',
      [checkpoint.workflow.id, checkpoint.savedAt + 978_307_200, finished ? 1 : 0, JSON.stringify(checkpoint)]);
    this.journal('checkpoint', { workflow: checkpoint.workflow.id, status: checkpoint.workflow.status, progress });
  }

  latestUnfinishedCheckpoint(): WorkflowCheckpoint | null {
    const row = this.query('SELECT json FROM checkpoints WHERE finished=0 ORDER BY ts DESC LIMIT 1')[0];
    if (!row?.json) return null;
    try { return JSON.parse(row.json) as WorkflowCheckpoint; } catch { return null; }
  }

  // Queries -------------------------------------------------------------------------------------------------

  recentMessages(limit = 30, search?: string): MessageRecord[] {
    const rows = search
      ? this.query('SELECT * FROM messages WHERE text LIKE ? ORDER BY ts DESC LIMIT ?', [`%${search}%`, limit])
      : this.query('SELECT * FROM messages ORDER BY ts DESC LIMIT ?', [limit]);
    return rows.filter((r) => r.id && typeof r.ts === 'number').map((r) => ({
      id: r.id, timestamp: r.ts, role: r.role ?? '', text: r.text ?? '', language: r.language ?? 'en', runID: r.run_id ?? null,
    }));
  }

  recentRuns(limit = 50): RunRecord[] {
    return this.query('SELECT * FROM runs ORDER BY ts_start DESC LIMIT ?', [limit]).filter((r) => r.id && r.ts_start != null).map((r) => ({
      id: r.id, title: r.title ?? '', status: r.status ?? '', action: r.action ?? '', start: r.ts_start, end: r.ts_end ?? null,
      estimated: r.estimated ?? null, actual: r.actual ?? null, error: r.error ?? null,
    }));
  }

  explanations(runID: string): Explanation[] {
    return this.query('SELECT kind, text FROM explanations WHERE run_id=? ORDER BY ts', [runID])
      .filter((r) => ['error', 'answer', 'process', 'timeEstimate'].includes(r.kind) && r.text != null)
      .map((r) => ({ kind: r.kind as ExplanationKind, text: r.text }));
  }

  recentArtifacts(limit = 50): ArtifactRecord[] {
    return this.query('SELECT * FROM artifacts ORDER BY ts DESC LIMIT ?', [limit]).filter((r) => r.id && r.path).map((r) => ({
      id: r.id, path: r.path, type: r.uti ?? '', size: r.size ?? 0, timestamp: r.ts ?? 0, description: r.description ?? '',
    }));
  }

  stats(): Stats {
    const count = (t: string) => Number(this.query(`SELECT COUNT(*) AS n FROM ${t}`)[0]?.n ?? 0);
    return { commands: count('commands'), runs: count('runs'), messages: count('messages'), explanations: count('explanations'), artifacts: count('artifacts') };
  }

  // Settings (key–value) ----------------------------------------------------------------------------------------

  setting(key: string): string | null {
    const row = this.query('SELECT value FROM kv WHERE key=?', [key])[0];
    return row?.value ?? null;
  }

  setSetting(key: string, value: string) { this.write('INSERT OR REPLACE INTO kv VALUES(?,?)', [key, value]); }

  /** Export the whole conversation history as a Markdown file (an artefact itself). */
  exportTranscript(): string | null {
    const messages = this.recentMessages(10_000).reverse();
    const pad = (n: number) => String(n).padStart(2, '0');
    const fmt = (ts: number) => { const d = new Date(ts * 1000); return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())} ${pad(d.getHours())}:${pad(d.getMinutes())}:${pad(d.getSeconds())}`; };
    let md = '# Kyora transcript\n\n';
    for (const m of messages) md += `**${m.role}** · ${fmt(m.timestamp)}\n\n${m.text}\n\n`;
    const file = path.join(JarvisPaths.exports, `transcript-${dayString()}.md`);
    try { fs.writeFileSync(file, md, 'utf8'); } catch { return null; }
    this.registerArtifact(file, null, 'Conversation transcript export');
    return file;
  }

  /** Checkpoint the WAL into the main file (on idle, sleep and shutdown). */
  checkpointWAL() { try { this.db?.exec('PRAGMA wal_checkpoint(PASSIVE);'); } catch { /* ignore */ } }

  close() {
    try { this.db?.exec('PRAGMA wal_checkpoint(TRUNCATE);'); this.db?.close(); } catch { /* ignore */ }
    this.db = undefined;
    this.statements.clear();
  }
}

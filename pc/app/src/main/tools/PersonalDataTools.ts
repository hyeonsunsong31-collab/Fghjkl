// Calendars, reminders, contacts and files (Tools/PersonalDataTools.swift). The iPad used EventKit
// and Contacts; on the PC Kyora keeps them itself in personal.sqlite next to its records (the
// records database keeps the original schema), imports .ics/.vcf files, and reminders with a due
// time ring as Windows notifications. Calls and messages go to Phone Link through tel:/sms:.
import { DatabaseSync } from 'node:sqlite';
import { randomUUID } from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import { JarvisPaths } from '../paths';
import type { RecordKeeper } from '../memory/RecordKeeper';
import { URLOpener } from './URLOpener';
import { DeviceControls } from './DeviceControls';
import { Log } from '../support/log';

export interface ContactMatch { name: string; phones: string[]; emails: string[] }

/** ISO 8601 date-times the language model writes (2026-11-21T15:00), as the original accepted. */
export function parseDate(s: string): Date | null {
  if (!s) return null;
  const m = /^(\d{4})-(\d{2})-(\d{2})(?:[T ](\d{2}):(\d{2})(?::(\d{2}))?)?(Z|[+-]\d{2}:?\d{2})?$/.exec(s.trim());
  if (!m) return null;
  const [, y, mo, d, h = '0', mi = '0', sec = '0', tz] = m;
  if (tz) { const t = Date.parse(s.trim()); return Number.isFinite(t) ? new Date(t) : null; }
  const date = new Date(Number(y), Number(mo) - 1, Number(d), Number(h), Number(mi), Number(sec));
  return Number.isFinite(date.getTime()) ? date : null;
}

/** "EEE d MMM HH:mm" (Mon 7 Dec 15:00). */
function listDate(d: Date): string {
  const wd = new Intl.DateTimeFormat('en-GB', { weekday: 'short' }).format(d);
  const mon = new Intl.DateTimeFormat('en-GB', { month: 'short' }).format(d);
  return `${wd} ${d.getDate()} ${mon} ${String(d.getHours()).padStart(2, '0')}:${String(d.getMinutes()).padStart(2, '0')}`;
}

/** Unfolds RFC 5545/6350 content lines. */
function unfold(text: string): string[] { return text.replace(/\r?\n[ \t]/g, '').split(/\r?\n/); }

function icsDate(v: string): Date | null {
  const m = /^(\d{4})(\d{2})(\d{2})(?:T(\d{2})(\d{2})(\d{2})?(Z)?)?$/.exec(v.trim());
  if (!m) return null;
  const [, y, mo, d, h = '0', mi = '0', s = '0', z] = m;
  return z ? new Date(Date.UTC(+y, +mo - 1, +d, +h, +mi, +s)) : new Date(+y, +mo - 1, +d, +h, +mi, +s);
}

export class PersonalDataTools {
  private db?: DatabaseSync;

  constructor(private readonly records: RecordKeeper) {}

  private open(): DatabaseSync {
    if (this.db) return this.db;
    const db = new DatabaseSync(path.join(JarvisPaths.root, 'personal.sqlite'));
    db.exec(`PRAGMA journal_mode=WAL; PRAGMA synchronous=NORMAL;
      CREATE TABLE IF NOT EXISTS events(id TEXT PRIMARY KEY, title TEXT NOT NULL, start REAL NOT NULL, end REAL NOT NULL, location TEXT, notes TEXT);
      CREATE INDEX IF NOT EXISTS events_start ON events(start);
      CREATE TABLE IF NOT EXISTS reminders(id TEXT PRIMARY KEY, title TEXT NOT NULL, due REAL, done INTEGER NOT NULL DEFAULT 0, created REAL NOT NULL);
      CREATE TABLE IF NOT EXISTS contacts(id TEXT PRIMARY KEY, name TEXT NOT NULL, phones TEXT NOT NULL, emails TEXT NOT NULL);`);
    this.db = db;
    return db;
  }

  // MARK: Calendar

  async calendar(action: string, title: string, start: string, minutes: number): Promise<[boolean, string]> {
    const db = this.open();
    if (action === 'create') {
      const date = parseDate(start);
      if (!date) return [false, 'I need a valid start time.'];
      const t = title || 'Kyora';
      const begin = date.getTime();
      db.prepare('INSERT INTO events(id,title,start,end) VALUES(?,?,?,?)').run(randomUUID(), t, begin, begin + Math.max(15, minutes) * 60_000);
      return [true, `Created “${t}” at ${start}.`];
    }
    const now = Date.now();
    const rows = db.prepare('SELECT title, start FROM events WHERE start >= ? AND start < ? ORDER BY start LIMIT 10').all(now, now + 7 * 86_400_000) as { title: string; start: number }[];
    if (!rows.length) return [true, 'No events in the next seven days.'];
    return [true, rows.map((r) => `${listDate(new Date(r.start))} — ${r.title}`).join('\n')];
  }

  // MARK: Reminders

  async reminders(action: string, title: string, due: string): Promise<[boolean, string]> {
    const db = this.open();
    if (action === 'add') {
      const t = title || 'Kyora reminder';
      const d = parseDate(due);
      const id = randomUUID();
      db.prepare('INSERT INTO reminders(id,title,due,done,created) VALUES(?,?,?,0,?)').run(id, t, d ? d.getTime() : null, Date.now());
      if (d) DeviceControls.alerts.add({ id: `reminder-${id}`, at: d.getTime(), kind: 'alarm', title: 'Kyora', body: t });
      return [true, `Added reminder “${t}”.`];
    }
    const titles = (db.prepare('SELECT title FROM reminders WHERE done=0 ORDER BY COALESCE(due, created) LIMIT 15').all() as { title: string }[]).map((r) => r.title);
    return [true, titles.length ? titles.join('\n') : 'No open reminders.'];
  }

  // MARK: Contacts

  async lookupContact(name: string): Promise<ContactMatch[]> {
    const q = name.trim().toLowerCase();
    if (!q) return [];
    const rows = this.open().prepare('SELECT name, phones, emails FROM contacts').all() as { name: string; phones: string; emails: string }[];
    const compact = q.replaceAll(' ', '');
    return rows
      .filter((r) => { const n = r.name.toLowerCase(); return n.includes(q) || n.replaceAll(' ', '').includes(compact); })
      .slice(0, 5)
      .map((r) => ({ name: r.name, phones: JSON.parse(r.phones), emails: JSON.parse(r.emails) }));
  }

  /** Imports a vCard file (exported from a phone or Outlook). Returns the number of contacts. */
  importVCard(text: string): number {
    const db = this.open();
    const insert = db.prepare('INSERT INTO contacts(id,name,phones,emails) VALUES(?,?,?,?)');
    let count = 0, name = '', phones: string[] = [], emails: string[] = [];
    for (const line of unfold(text)) {
      const [rawKey, ...rest] = line.split(':');
      const value = rest.join(':').trim();
      const key = rawKey.split(';')[0].toUpperCase();
      if (key === 'BEGIN') { name = ''; phones = []; emails = []; }
      else if (key === 'FN') name = value;
      else if (key === 'N' && !name) name = value.split(';').filter(Boolean).slice(0, 2).join(' ');
      else if (key === 'TEL') phones.push(value);
      else if (key === 'EMAIL') emails.push(value);
      else if (key === 'END' && name) { insert.run(randomUUID(), name, JSON.stringify(phones), JSON.stringify(emails)); count++; }
    }
    Log.tools.info(`Contacts imported: ${count}`);
    return count;
  }

  /** Imports calendar events from an .ics file. Returns the number of events. */
  importICS(text: string): number {
    const db = this.open();
    const insert = db.prepare('INSERT INTO events(id,title,start,end,location,notes) VALUES(?,?,?,?,?,?)');
    let count = 0, inEvent = false;
    let ev: { title: string; start: Date | null; end: Date | null; location: string; notes: string } = { title: '', start: null, end: null, location: '', notes: '' };
    for (const line of unfold(text)) {
      const at = line.indexOf(':');
      if (at < 0) continue;
      const key = line.slice(0, at).split(';')[0].toUpperCase();
      const value = line.slice(at + 1).replace(/\\n/g, '\n').replace(/\\,/g, ',');
      if (key === 'BEGIN' && value === 'VEVENT') { inEvent = true; ev = { title: '', start: null, end: null, location: '', notes: '' }; }
      else if (!inEvent) continue;
      else if (key === 'SUMMARY') ev.title = value;
      else if (key === 'DTSTART') ev.start = icsDate(value);
      else if (key === 'DTEND') ev.end = icsDate(value);
      else if (key === 'LOCATION') ev.location = value;
      else if (key === 'DESCRIPTION') ev.notes = value;
      else if (key === 'END' && value === 'VEVENT') {
        inEvent = false;
        if (ev.start) {
          const s = ev.start.getTime();
          insert.run(randomUUID(), ev.title || 'Event', s, ev.end ? ev.end.getTime() : s + 3_600_000, ev.location, ev.notes);
          count++;
        }
      }
    }
    Log.tools.info(`Calendar events imported: ${count}`);
    return count;
  }

  // MARK: Calls & messages

  async call(contact: string): Promise<[boolean, string]> {
    let number = [...contact].filter((c) => /\d|\+/.test(c)).join('');
    if (number.length < 3) {
      const phone = (await this.lookupContact(contact))[0]?.phones[0];
      if (!phone) return [false, `I couldn't find a phone number for ${contact}.`];
      number = [...phone].filter((c) => /\d|\+/.test(c)).join('');
    }
    const ok = await URLOpener.open(`tel:${number}`);
    return [ok, ok ? number : 'This device cannot place calls.'];
  }

  async message(contact: string | null, body: string | null): Promise<[boolean, string]> {
    let number = '';
    if (contact) {
      number = [...contact].filter((c) => /\d|\+/.test(c)).join('');
      if (number.length < 3) {
        const phone = (await this.lookupContact(contact))[0]?.phones[0];
        if (phone) number = [...phone].filter((c) => /\d|\+/.test(c)).join('');
      }
    }
    const ok = await URLOpener.open(`sms:${number}&body=${encodeURIComponent(body ?? '')}`);
    return [ok, ok ? 'Opened Messages' : 'Messages is unavailable.'];
  }

  // MARK: Files (Documents › Kyora › Files)

  static get filesDirectory(): string { return JarvisPaths.files; }

  async files(action: string, filename: string, content: string, runID: string | null | undefined): Promise<[boolean, string]> {
    const safe = filename.replaceAll('/', '_').replaceAll('\\', '_').replaceAll('..', '_');
    switch (action) {
      case 'write': {
        if (!safe) return [false, 'A file name is required.'];
        const file = path.join(PersonalDataTools.filesDirectory, safe);
        try {
          const data = Buffer.from(content, 'utf8');
          const tmp = file + '.tmp';
          fs.writeFileSync(tmp, data);
          fs.renameSync(tmp, file);
          this.records.registerArtifact(file, runID ?? null, 'Text file written by Kyora');
          return [true, `Saved ${safe} (${data.length} bytes).`];
        } catch (e: any) { return [false, String(e?.message ?? e)]; }
      }
      case 'read': {
        try {
          const text = fs.readFileSync(path.join(PersonalDataTools.filesDirectory, safe), 'utf8');
          return [true, [...text].slice(0, 3000).join('')];
        } catch { return [false, `Couldn't read ${safe}.`]; }
      }
      default: {
        let names: string[] = [];
        try { names = fs.readdirSync(PersonalDataTools.filesDirectory); } catch { /* empty */ }
        return [true, names.length ? names.sort().join('\n') : 'The Kyora Files folder is empty.'];
      }
    }
  }
}

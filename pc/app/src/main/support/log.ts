// Log categories of the original (os.Logger subsystem com.jarvis.local.assistant): agent, voice,
// memory, space, vision, studio, video… Lines go to stderr and to Documents\Kyora\Logs\app-<day>.log.
import fs from 'node:fs';
import path from 'node:path';

let logDir: string | undefined;
let stream: fs.WriteStream | undefined;
let streamDay = '';

export function setLogDirectory(dir: string) { logDir = dir; }

function day(d = new Date()): string {
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
}

function write(category: string, level: string, message: string) {
  const now = new Date();
  const line = `${now.toISOString()} [${category}] ${level === 'info' ? '' : level.toUpperCase() + ' '}${message}`;
  if (process.env.KYORA_QUIET !== '1') process.stderr.write(line + '\n');
  if (!logDir) return;
  try {
    const d = day(now);
    if (!stream || streamDay !== d) {
      stream?.end();
      fs.mkdirSync(logDir, { recursive: true });
      stream = fs.createWriteStream(path.join(logDir, `app-${d}.log`), { flags: 'a' });
      streamDay = d;
    }
    stream.write(line + '\n');
  } catch { /* logging never breaks the app */ }
}

export interface Logger {
  info(message: string): void;
  warn(message: string): void;
  error(message: string): void;
}

function logger(category: string): Logger {
  return {
    info: (m) => write(category, 'info', m),
    warn: (m) => write(category, 'warn', m),
    error: (m) => write(category, 'error', m),
  };
}

export const Log = {
  agent: logger('agent'),
  voice: logger('voice'),
  memory: logger('memory'),
  space: logger('space'),
  vision: logger('vision'),
  studio: logger('studio'),
  video: logger('video'),
  llm: logger('llm'),
  tools: logger('tools'),
  app: logger('app'),
  presence: logger('presence'),
};

export function flushLogs(): Promise<void> {
  return new Promise((resolve) => { if (stream) stream.end(resolve); else resolve(); stream = undefined; });
}

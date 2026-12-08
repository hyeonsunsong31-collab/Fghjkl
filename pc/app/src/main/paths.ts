// Where Kyora keeps its program files and the user's records.
//
// Installed layout (made by setup/bootstrap.ps1):
//   %LOCALAPPDATA%\Programs\Kyora\
//     kyora-install.json                 marker + versions
//     runtime\electron\Kyora.exe         Electron (renamed), app in resources\app
//     core\kyora-core.exe (+ Swift/VC++ runtime DLLs)
//     helper\KyoraDesktop.exe
//     bin\<llama|whisper|ffmpeg|…>\      local AI runtimes
//     models\                            downloaded models
//   Documents\Kyora\                     everything the user owns: the iPad's "Files › Kyora"
//     jarvis.sqlite, Logs\, Artifacts\, Projects\, Exports\, Videos\, Brain\, Inbox\, Files\ …
import { app } from 'electron';
import fs from 'node:fs';
import path from 'node:path';

const exeSuffix = process.platform === 'win32' ? '.exe' : '';

function findInstallRoot(): string | undefined {
  if (process.env.KYORA_HOME) return process.env.KYORA_HOME;
  // runtime\electron\Kyora.exe → install root two levels up.
  const candidate = path.resolve(path.dirname(process.execPath), '..', '..');
  if (fs.existsSync(path.join(candidate, 'kyora-install.json'))) return candidate;
  return undefined;
}

/** The repository root when running from a checkout (pc/app/out/main.cjs). */
function findRepoRoot(): string | undefined {
  const candidate = path.resolve(__dirname, '..', '..', '..');
  return fs.existsSync(path.join(candidate, 'pc', 'core-host', 'stage.mjs')) ? candidate : undefined;
}

export const installRoot = findInstallRoot();
export const repoRoot = installRoot ? undefined : findRepoRoot();
export const isInstalled = !!installRoot;

/** Program files root: the install folder, or a dev folder next to the checkout. */
export const programRoot = process.env.KYORA_PROGRAM ?? installRoot ?? path.join(repoRoot ?? process.cwd(), 'pc', 'app', '.dev-home');

export function coreExe(): string {
  if (process.env.KYORA_CORE) return process.env.KYORA_CORE;
  if (installRoot) return path.join(installRoot, 'core', `kyora-core${exeSuffix}`);
  return path.join(repoRoot ?? '', 'pc', 'core-host', '.stage', '.build', 'release', `kyora-core${exeSuffix}`);
}

export function helperExe(): string {
  if (process.env.KYORA_HELPER) return process.env.KYORA_HELPER;
  return path.join(programRoot, 'helper', 'KyoraDesktop.exe');
}

export const binDir = path.join(programRoot, 'bin');
export const modelsDir = path.join(programRoot, 'models');

export function ensure(dir: string): string {
  fs.mkdirSync(dir, { recursive: true });
  return dir;
}

let movedOldFolder = false;

/** The original's JarvisPaths: the user's Kyora folder and its sub-folders. */
export const JarvisPaths = {
  /** The Documents folder (artifact paths are recorded relative to it, as on the iPad). */
  get documents(): string {
    if (process.env.KYORA_DATA) return path.dirname(process.env.KYORA_DATA);
    return app.getPath('documents');
  },
  get root(): string {
    if (!movedOldFolder) { movedOldFolder = true; moveOldFolder(); }
    if (process.env.KYORA_DATA) return ensure(process.env.KYORA_DATA);
    return ensure(path.join(this.documents, 'Kyora'));
  },
  get logs(): string { return ensure(path.join(this.root, 'Logs')); },
  get artifacts(): string { return ensure(path.join(this.root, 'Artifacts')); },
  get projects(): string { return ensure(path.join(this.root, 'Projects')); },
  get exports(): string { return ensure(path.join(this.root, 'Exports')); },
  /** Finished videos (MP4, subtitles and a note of how each was made). */
  get videos(): string { return ensure(path.join(this.root, 'Videos')); },
  get database(): string { return path.join(this.root, 'jarvis.sqlite'); },
  get brain(): string { return ensure(path.join(this.root, 'Brain')); },
  get inbox(): string { return ensure(path.join(this.root, 'Inbox')); },
  get files(): string { return ensure(path.join(this.root, 'Files')); },
  get workspaces(): string { return ensure(path.join(this.root, 'Workspaces')); },
  get stats(): string { return ensure(path.join(this.root, 'Stats')); },
  get bridge(): string { return ensure(path.join(this.root, 'Bridge')); },
  /** Large downloaded models (program files, not the user's documents). */
  get models(): string { return ensure(modelsDir); },
};

/** A new, empty folder for one arriving file (names never collide). */
export function newInboxFolder(): string {
  const id = Math.random().toString(16).slice(2, 10);
  return ensure(path.join(JarvisPaths.inbox, id));
}

/** The folder was called "Jarvis" before the assistant became Kyora: move it once, keeping
 *  the records, logs, projects and videos. */
function moveOldFolder() {
  if (process.env.KYORA_DATA) return;
  try {
    const docs = app.getPath('documents');
    const old = path.join(docs, 'Jarvis');
    const neu = path.join(docs, 'Kyora');
    if (!fs.existsSync(old) || !fs.statSync(old).isDirectory()) return;
    if (!fs.existsSync(neu)) { fs.renameSync(old, neu); return; }
    for (const name of fs.readdirSync(old)) {
      const target = path.join(neu, name);
      if (!fs.existsSync(target)) fs.renameSync(path.join(old, name), target);
    }
  } catch { /* the old folder stays where it is */ }
}

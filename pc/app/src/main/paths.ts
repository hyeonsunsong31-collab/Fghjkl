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
//   Documents\Kyora\                     everything the user owns (records, brain, videos, projects)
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
export const programRoot = installRoot ?? path.join(repoRoot ?? process.cwd(), 'pc', 'app', '.dev-home');

export function coreExe(): string {
  if (process.env.KYORA_CORE) return process.env.KYORA_CORE;
  if (installRoot) return path.join(installRoot, 'core', `kyora-core${exeSuffix}`);
  const dev = path.join(repoRoot ?? '', 'pc', 'core-host', '.stage', '.build', 'release', `kyora-core${exeSuffix}`);
  return dev;
}

export function helperExe(): string {
  return path.join(programRoot, 'helper', 'KyoraDesktop.exe');
}

export const binDir = path.join(programRoot, 'bin');
export const modelsDir = path.join(programRoot, 'models');

/** The user's Kyora folder (the iPad's "Files › Kyora"): records, brain, videos, projects, exports. */
export function dataRoot(): string {
  if (process.env.KYORA_DATA) return process.env.KYORA_DATA;
  return path.join(app.getPath('documents'), 'Kyora');
}

export function ensureDir(dir: string): string {
  fs.mkdirSync(dir, { recursive: true });
  return dir;
}

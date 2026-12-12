#!/usr/bin/env node
// Screenshots of the HUD in its states, for the design check against the iPad app (and for CI).
//   node scripts/capture.mjs <out-dir> [--size=1920x1032] [--only=name,name]
// Needs a built app (npm run build), a display (xvfb-run -a on Linux) and kyora-core (KYORA_CORE, as
// for the app). Each session starts Kyora with a fresh data folder and drives the controller from the
// main process (KYORA_TEST_HOOKS), so the pictures show real HUD states, not mock-ups.
import { createRequire } from 'node:module';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const require = createRequire(import.meta.url);
const { _electron } = require('playwright');
const electronPath = require('electron');

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const args = process.argv.slice(2);
const outDir = path.resolve(args.find((a) => !a.startsWith('--')) ?? 'captures');
const size = args.find((a) => a.startsWith('--size='))?.slice(7) ?? '1920x1032';
const only = args.find((a) => a.startsWith('--only='))?.slice(7).split(',');
fs.mkdirSync(outDir, { recursive: true });

const now = () => Date.now() / 1000 - 978307200;

/** Runs in Kyora's main process: `k` is { c, desk, records }. */
const drive = (body) => new Function('electron', 'arg', `const k = globalThis.__kyora; return (async () => { ${body} })();`);

/** A quiet room for the fake microphone (Chromium's default fake input is a loud beep). */
function quietRoom(file) {
  const rate = 48_000, n = rate * 2;
  const wav = Buffer.alloc(44 + n * 2);
  wav.write('RIFF', 0); wav.writeUInt32LE(36 + n * 2, 4); wav.write('WAVE', 8); wav.write('fmt ', 12);
  wav.writeUInt32LE(16, 16); wav.writeUInt16LE(1, 20); wav.writeUInt16LE(1, 22); wav.writeUInt32LE(rate, 24);
  wav.writeUInt32LE(rate * 2, 28); wav.writeUInt16LE(2, 32); wav.writeUInt16LE(16, 34); wav.write('data', 36); wav.writeUInt32LE(n * 2, 40);
  let seed = 2026;
  for (let i = 0; i < n; i++) {
    seed = (seed * 1103515245 + 12345) >>> 0;
    wav.writeInt16LE(Math.round(((seed / 2 ** 32) - 0.5) * 2 * 120), 44 + i * 2);
  }
  fs.writeFileSync(file, wav);
  return file;
}

async function session(name, options, shots) {
  if (only && !shots.some(([shot]) => only.includes(shot))) return;
  const data = fs.mkdtempSync(path.join(os.tmpdir(), `kyora-${name}-`));
  const room = quietRoom(path.join(data, 'room.wav'));
  const app = await _electron.launch({
    executablePath: electronPath,
    // SwiftShader draws WebGL where the display has no GPU (CI, a container): the 3D space needs it.
    args: [path.join(root, 'out'), '--no-sandbox', '--windowed', '--enable-unsafe-swiftshader', '--use-fake-device-for-media-stream', '--use-fake-ui-for-media-stream', `--use-file-for-fake-audio-capture=${room}`],
    env: {
      ...process.env,
      KYORA_DATA: data,
      KYORA_TEST_HOOKS: '1',
      KYORA_WINDOW_SIZE: options.size ?? size,
      ...(options.onboarded === false ? {} : { KYORA_SKIP_ONBOARDING: '1' }),
      ...(options.asleep ? { KYORA_START_ASLEEP: '1' } : {}),
    },
    timeout: 90_000,
  });
  try {
    const page = await app.firstWindow({ timeout: 90_000 });
    await page.waitForSelector('.hud-root', { timeout: 90_000 });
    await page.evaluate(() => document.fonts.ready.then(() => true));
    await page.waitForTimeout(1500);
    for (const [shot, body, wait = 1200, onPage] of shots) {
      if (body) await app.evaluate(drive(body), null);
      if (onPage) { await page.waitForTimeout(600); await onPage(page); }
      await page.waitForTimeout(wait);
      if (only && !only.includes(shot)) continue;
      const file = path.join(outDir, `${shot}.png`);
      await page.screenshot({ path: file });
      console.log(`captured ${path.relative(process.cwd(), file)}`);
    }
  } finally {
    await app.close().catch(() => {});
    fs.rmSync(data, { recursive: true, force: true });
  }
}

const workflow = (t) => `{
  id: 'wf1', title: 'Research and summarise', originalRequest: 'look up the James Webb telescope and summarise it',
  language: 'en', createdAt: ${t}, status: 'running', estimatedSeconds: 40,
  steps: [
    { id: 's1', title: 'Search the web for the James Webb telescope', status: 'succeeded', startedAt: ${t}, finishedAt: ${t + 2.4}, resultSummary: '8 results' },
    { id: 's2', title: 'Read the top pages', status: 'succeeded', startedAt: ${t + 2.4}, finishedAt: ${t + 9.1} },
    { id: 's3', title: 'Summarise what it found', status: 'running', startedAt: ${t + 9.1} },
    { id: 's4', title: 'Save the summary to Files', status: 'pending' },
  ],
}`;

const turn = `{
  reply: 'The James Webb Space Telescope orbits the Sun near L2, about 1.5 million kilometres from Earth, sir.',
  language: 'en', success: true, artifactPaths: [], estimatedSeconds: null,
  explanations: [
    { kind: 'answer', text: 'Webb observes in infrared, which lets it see through dust clouds and the light of the earliest galaxies.' },
    { kind: 'process', text: 'I searched the web, read three pages from NASA and ESA, and summarised the parts that agree.' },
    { kind: 'timeEstimate', text: 'That took about 12 seconds.' },
  ],
  options: [
    { id: 'o1', label: 'Shorter', utterance: 'make it shorter' },
    { id: 'o2', label: 'In Korean', utterance: 'say it in Korean' },
    { id: 'o3', label: 'Save it', utterance: 'save that to my files' },
  ],
  recommendations: [{ id: 'r1', text: 'Turn on deep think for longer research questions.', utterance: 'deep think on' }],
}`;

await session('main', {}, [
  ['01-awake', null, 2500],
  ['02-reply-en', `k.c.submit('what time is it', 'text');`, 1800],
  ['03-reply-ko', `k.c.submit('지금 몇 시야', 'text');`, 1800],
  ['04-thinking-workflow', `k.c.phase = 'thinking'; k.c.currentWorkflow = ${workflow(now())}; k.c.partialTranscript = '';`, 1500],
  ['05-turn-cards', `k.c.currentWorkflow = null; k.c.phase = 'listening'; k.c.lastTurn = ${turn};`, 1500],
  ['06-speaking', `k.c.phase = 'speaking';`, 1200],
  ['07-asleep', `k.c.lastTurn = null; await k.c.sleep();`, 2000],
]);

await session('onboarding', { onboarded: false }, [
  ['08-onboarding', null, 2500],
]);

await session('narrow', { size: '760x1000' }, [
  ['09-narrow', `k.c.submit('what time is it', 'text');`, 2500],
]);

await session('panels', {}, [
  ['10-history', `k.c.submit('what time is it', 'text'); await new Promise((r) => setTimeout(r, 1500)); k.c.submit('지금 몇 시야', 'text'); await new Promise((r) => setTimeout(r, 1500)); k.c.showPanel('history');`, 1500],
  ['11-history-tasks', null, 1200, (page) => page.getByRole('tab').nth(1).click()],
  ['12-history-task-open', null, 1200, (page) => page.locator('[role=button]').first().click()],
  ['13-help', `k.c.showPanel('help');`, 1200],
  ['14-settings', `k.c.showPanel('settings');`, 1800],
  ['15-settings-scrolled', null, 1200, (page) => page.locator('.panel-enter .holo-scroll').first().evaluate((el) => { el.scrollTop = el.scrollHeight; })],
  ['16-setup-guide', null, 1200, (page) => page.getByText(/setup guide|설정 가이드/).first().click()],
  ['17-brain', `k.c.showPanel('brain');`, 3000],
  ['18-input-check', `k.c.showPanel(null); k.c.showInputCheck = true;`, 2500],
  ['20-browser', `k.c.showPanel('browser');`, 1500],
  ['19-kyora-keyboard', `k.c.showInputCheck = false;`, 1200, async (page) => {
    await page.getByRole('button', { name: /쿄라 키보드|Kyora keyboard/ }).first().click();
    await page.waitForTimeout(800);
    for (const key of ['ㅎ', 'ㅏ', 'ㄴ', 'ㄱ', 'ㅡ', 'ㄹ']) { await page.locator(`[data-key="${key}"]`).first().click(); await page.waitForTimeout(120); }
  }],
]);

await session('space', {}, [
  ['21-space-entering', `k.c.setSpaceOpen(true);`, 1100],
  ['22-space-open', null, 2600],
  ['23-space-cubes', `k.c.submit('make three red cubes', 'text');`, 4000],
  ['24-space-design', `k.c.submit('design a red sports car with gold wheels and a spoiler', 'text');`, 7000],
  ['25-space-hologram', `k.c.submit('hologram mode', 'text');`, 2500],
]);

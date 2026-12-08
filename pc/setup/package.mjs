#!/usr/bin/env node
// Builds the folder and the zip the user downloads: Kyora-PC/ and Kyora-PC.zip.
//
//   node pc/setup/package.mjs --core <folder with kyora-core.exe and its DLLs> [--app pc/app/out] [--out dist]
//
//   Kyora-PC/
//     Kyora 시작.cmd · Kyora 제거.cmd · 설치·사용 안내.txt · LICENSES.txt
//     setup/   bootstrap.ps1 · uninstall.ps1 · build-helper.ps1 · manifest.json
//     app/     the built Electron app (pc/app/out)
//     core/    kyora-core.exe with the Swift and VC++ runtime DLLs (built by CI)
//     helper/  KyoraDesktop.cs (compiled on the user's PC by the installer)
//
// The zip stores names in UTF-8 (flagged, so Windows' own "Extract all" shows the Korean names).
import fs from 'node:fs';
import path from 'node:path';
import zlib from 'node:zlib';
import { fileURLToPath } from 'node:url';

const here = path.dirname(fileURLToPath(import.meta.url));
const pc = path.resolve(here, '..');
const args = process.argv.slice(2);
const opt = (name, fallback) => (args.includes(name) ? path.resolve(args[args.indexOf(name) + 1]) : fallback);
const core = opt('--core', null);
const app = opt('--app', path.join(pc, 'app', 'out'));
const out = opt('--out', path.join(pc, 'dist'));
if (!core) { console.error('usage: package.mjs --core <kyora-core folder> [--app pc/app/out] [--out dist]'); process.exit(2); }

const need = (file, what) => { if (!fs.existsSync(file)) { console.error(`missing ${what}: ${file}`); process.exit(1); } };
need(path.join(core, 'kyora-core.exe'), 'kyora-core.exe');
need(path.join(app, 'main.cjs'), 'the built app (npm run build in pc/app)');
need(path.join(here, 'manifest.json'), 'setup/manifest.json (from the download manifest workflow)');

const root = path.join(out, 'Kyora-PC');
fs.rmSync(root, { recursive: true, force: true });
fs.mkdirSync(root, { recursive: true });
const copy = (from, to) => { fs.mkdirSync(path.dirname(to), { recursive: true }); fs.cpSync(from, to, { recursive: true }); };

copy(path.join(here, 'Kyora 시작.cmd'), path.join(root, 'Kyora 시작.cmd'));
copy(path.join(here, 'Kyora 제거.cmd'), path.join(root, 'Kyora 제거.cmd'));
copy(path.join(here, 'guide.ko.txt'), path.join(root, '설치·사용 안내.txt'));
copy(path.join(here, 'LICENSES.txt'), path.join(root, 'LICENSES.txt'));
for (const f of ['bootstrap.ps1', 'uninstall.ps1', 'build-helper.ps1', 'manifest.json']) copy(path.join(here, f), path.join(root, 'setup', f));
copy(app, path.join(root, 'app'));
for (const f of fs.readdirSync(app)) if (f.endsWith('.map')) fs.rmSync(path.join(root, 'app', f));
for (const f of fs.readdirSync(core)) if (/\.(exe|dll)$/i.test(f)) copy(path.join(core, f), path.join(root, 'core', f));
copy(path.join(pc, 'helper', 'KyoraDesktop.cs'), path.join(root, 'helper', 'KyoraDesktop.cs'));

// The zip -------------------------------------------------------------------------------------------------
function walk(dir, base = '') {
  const list = [];
  for (const e of fs.readdirSync(dir, { withFileTypes: true }).sort((a, b) => a.name.localeCompare(b.name))) {
    const rel = base ? `${base}/${e.name}` : e.name;
    if (e.isDirectory()) list.push(...walk(path.join(dir, e.name), rel));
    else list.push(rel);
  }
  return list;
}

function dosTime(d) {
  const time = (d.getHours() << 11) | (d.getMinutes() << 5) | (d.getSeconds() >> 1);
  const date = ((d.getFullYear() - 1980) << 9) | ((d.getMonth() + 1) << 5) | d.getDate();
  return { time, date };
}

const zipFile = path.join(out, 'Kyora-PC.zip');
const fd = fs.openSync(zipFile, 'w');
let offset = 0;
const central = [];
const write = (buf) => { fs.writeSync(fd, buf); offset += buf.length; };
const { time, date } = dosTime(new Date());
for (const rel of walk(root)) {
  const name = Buffer.from(`Kyora-PC/${rel}`, 'utf8');
  const data = fs.readFileSync(path.join(root, ...rel.split('/')));
  const crc = zlib.crc32(data);
  const deflated = zlib.deflateRawSync(data, { level: 9 });
  const stored = deflated.length >= data.length;
  const body = stored ? data : deflated;
  const method = stored ? 0 : 8;
  if (offset > 0xffffffff || body.length > 0xffffffff) throw new Error('the zip would need zip64');
  const local = Buffer.alloc(30);
  local.writeUInt32LE(0x04034b50, 0); local.writeUInt16LE(20, 4); local.writeUInt16LE(0x0800, 6); local.writeUInt16LE(method, 8);
  local.writeUInt16LE(time, 10); local.writeUInt16LE(date, 12); local.writeUInt32LE(crc, 14);
  local.writeUInt32LE(body.length, 18); local.writeUInt32LE(data.length, 22); local.writeUInt16LE(name.length, 26); local.writeUInt16LE(0, 28);
  const at = offset;
  write(local); write(name); write(body);
  const entry = Buffer.alloc(46);
  entry.writeUInt32LE(0x02014b50, 0); entry.writeUInt16LE(20, 4); entry.writeUInt16LE(20, 6); entry.writeUInt16LE(0x0800, 8);
  entry.writeUInt16LE(method, 10); entry.writeUInt16LE(time, 12); entry.writeUInt16LE(date, 14); entry.writeUInt32LE(crc, 16);
  entry.writeUInt32LE(body.length, 20); entry.writeUInt32LE(data.length, 24); entry.writeUInt16LE(name.length, 28);
  entry.writeUInt32LE(at, 42);
  central.push(Buffer.concat([entry, name]));
}
const cdStart = offset;
for (const c of central) write(c);
const end = Buffer.alloc(22);
end.writeUInt32LE(0x06054b50, 0); end.writeUInt16LE(central.length, 8); end.writeUInt16LE(central.length, 10);
end.writeUInt32LE(offset - cdStart, 12); end.writeUInt32LE(cdStart, 16);
write(end);
fs.closeSync(fd);
console.log(`${root}\n${zipFile}: ${central.length} files, ${(offset / 1e6).toFixed(1)} MB`);

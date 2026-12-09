#!/usr/bin/env node
// Resolves pc/setup/manifest.src.json into pc/setup/manifest.json: for every file Kyora downloads, its
// URLs (original first, then mirrors), size and SHA-256. Archives are downloaded and opened to check
// that the program Kyora expects is inside (a renamed release asset fails here, not on the user's PC).
//
//   node pc/setup/make-manifest.mjs [--out manifest.json]
//
// Needs to reach Hugging Face, GitHub (releases and the API: GITHUB_TOKEN raises its rate limit), the
// npm registry and the other hosts named in the source. Run it in CI; commit the result.
import crypto from 'node:crypto';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const here = path.dirname(fileURLToPath(import.meta.url));
const args = process.argv.slice(2);
const outFile = args.includes('--out') ? path.resolve(args[args.indexOf('--out') + 1]) : path.join(here, 'manifest.json');
const source = JSON.parse(fs.readFileSync(path.join(here, 'manifest.src.json'), 'utf8'));
const scratch = fs.mkdtempSync(path.join(os.tmpdir(), 'kyora-manifest-'));
const ua = { 'user-agent': 'kyora-manifest' };

async function json(url, headers = {}) {
  for (let attempt = 1; ; attempt++) {
    const res = await fetch(url, { headers: { ...ua, ...headers } });
    if (res.ok) return res.json();
    if (attempt >= 4 || res.status === 404) throw new Error(`${url}: HTTP ${res.status}`);
    await new Promise((r) => setTimeout(r, attempt * 3000));
  }
}

/** Download to a scratch file, hashing as it goes. */
async function download(url) {
  for (let attempt = 1; ; attempt++) {
    try {
      const res = await fetch(url, { headers: ua, redirect: 'follow' });
      if (!res.ok) throw new Error(`HTTP ${res.status}`);
      const file = path.join(scratch, crypto.randomUUID());
      const hash = crypto.createHash('sha256');
      const out = fs.createWriteStream(file);
      let size = 0;
      for await (const chunk of res.body) {
        hash.update(chunk);
        size += chunk.length;
        if (!out.write(chunk)) await new Promise((r) => out.once('drain', r));
      }
      await new Promise((r, j) => out.end((e) => (e ? j(e) : r())));
      return { file, size, sha256: hash.digest('hex') };
    } catch (e) {
      if (attempt >= 4) throw new Error(`${url}: ${e.message}`);
      await new Promise((r) => setTimeout(r, attempt * 3000));
    }
  }
}

/** The names in a zip archive (central directory; zip64 too). */
function zipEntries(file) {
  const fd = fs.openSync(file, 'r');
  try {
    const size = fs.fstatSync(fd).size;
    const tailLength = Math.min(size, 65_557);
    const tail = Buffer.alloc(tailLength);
    fs.readSync(fd, tail, 0, tailLength, size - tailLength);
    let eocd = -1;
    for (let i = tailLength - 22; i >= 0; i--) if (tail.readUInt32LE(i) === 0x06054b50) { eocd = i; break; }
    if (eocd < 0) throw new Error('not a zip archive');
    let count = tail.readUInt16LE(eocd + 10);
    let cdSize = tail.readUInt32LE(eocd + 12);
    let cdOffset = tail.readUInt32LE(eocd + 16);
    if (count === 0xffff || cdOffset === 0xffffffff) {
      const locator = eocd - 20;
      if (locator >= 0 && tail.readUInt32LE(locator) === 0x07064b50) {
        const at = Number(tail.readBigUInt64LE(locator + 8));
        const z = Buffer.alloc(56);
        fs.readSync(fd, z, 0, 56, at);
        count = Number(z.readBigUInt64LE(32));
        cdSize = Number(z.readBigUInt64LE(40));
        cdOffset = Number(z.readBigUInt64LE(48));
      }
    }
    const cd = Buffer.alloc(cdSize);
    fs.readSync(fd, cd, 0, cdSize, cdOffset);
    const names = [];
    for (let p = 0, n = 0; n < count && p + 46 <= cd.length; n++) {
      if (cd.readUInt32LE(p) !== 0x02014b50) break;
      const nameLength = cd.readUInt16LE(p + 28), extra = cd.readUInt16LE(p + 30), comment = cd.readUInt16LE(p + 32);
      names.push(cd.toString('utf8', p + 46, p + 46 + nameLength));
      p += 46 + nameLength + extra + comment;
    }
    return names;
  } finally {
    fs.closeSync(fd);
  }
}

function checkArchive(item, file) {
  const names = zipEntries(file);
  const want = item.expect.toLowerCase();
  const found = names.find((n) => n.replace(/\\/g, '/').split('/').pop().toLowerCase() === want);
  if (!found) throw new Error(`${item.id}: ${item.expect} is not in the archive (${names.slice(0, 40).join(', ')}${names.length > 40 ? ', …' : ''})`);
  // The folder inside the archive that holds it ('' at the top).
  return found.replace(/\\/g, '/').split('/').slice(0, -1).join('/');
}

const hfTrees = new Map();
async function hfEntry(repo, rev, file) {
  const key = `${repo}@${rev}`;
  if (!hfTrees.has(key)) hfTrees.set(key, await json(`https://huggingface.co/api/models/${repo}/tree/${rev}?recursive=1`));
  const entry = hfTrees.get(key).find((e) => e.type === 'file' && e.path === file);
  if (!entry) throw new Error(`${repo}@${rev}: no ${file}`);
  return entry;
}

const releases = new Map();
const auth = () => (process.env.GITHUB_TOKEN ? { authorization: `Bearer ${process.env.GITHUB_TOKEN}` } : {});

/** "latest": the newest published release of the repository whose assets match every pattern the
 *  source asks of it (llama.cpp tags builds before all of their files are uploaded). A stable release
 *  is preferred; llama.cpp publishes every build as a pre-release, so its items say "prerelease": true,
 *  and a repository with no complete stable release falls back to its newest complete pre-release. */
async function latestComplete(repo) {
  const wanted = source.items.filter((i) => i.github?.repo === repo && i.github.tag === 'latest');
  const patterns = wanted.map((i) => new RegExp(i.github.asset));
  const anyPre = wanted.some((i) => i.github.prerelease === true);
  const list = await json(`https://api.github.com/repos/${repo}/releases?per_page=50`, { accept: 'application/vnd.github+json', ...auth() });
  const complete = list.filter((r) => !r.draft && patterns.every((re) => r.assets.filter((a) => re.test(a.name)).length === 1));
  let release = anyPre ? complete[0] : complete.find((r) => !r.prerelease);
  if (!release && complete[0]) {
    release = complete[0];
    console.log(`(${repo}: no complete stable release among the newest ${list.length}; using pre-release ${release.tag_name})`);
  }
  if (!release) {
    // Say what the newest releases do have, so a renamed asset is a one-line fix.
    const seen = list.filter((r) => !r.draft).slice(0, 3).map((r) =>
      `  ${r.tag_name}${r.prerelease ? ' (pre-release)' : ''}: ${r.assets.map((a) => a.name).filter((n) => /win|x64|\.zip$/i.test(n)).join(', ') || '(no assets)'}`);
    throw new Error(`${repo}: no recent release has every file (${patterns.join(', ')})\n${seen.join('\n')}`);
  }
  console.log(`(${repo}: ${release.tag_name}${release.prerelease ? ', pre-release' : ''})`);
  return release;
}

async function githubAsset(repo, tag, pattern) {
  const key = `${repo}@${tag}`;
  if (!releases.has(key)) {
    releases.set(key, tag === 'latest'
      ? await latestComplete(repo)
      : await json(`https://api.github.com/repos/${repo}/releases/tags/${tag}`, { accept: 'application/vnd.github+json', ...auth() }));
  }
  const release = releases.get(key);
  const re = new RegExp(pattern);
  const assets = release.assets.filter((a) => re.test(a.name));
  if (assets.length !== 1) throw new Error(`${key}: ${assets.length} assets match ${pattern} (${release.assets.map((a) => a.name).join(', ')})`);
  return assets[0];
}

async function resolve(item) {
  const out = { id: item.id, row: item.row ?? item.id, when: item.when ?? 'always' };
  if (item.label) out.label = item.label;
  if (item.labelKo) out.labelKo = item.labelKo;
  let fetched = null;
  if (item.hf) {
    const { repo, rev, path: file } = item.hf;
    const entry = await hfEntry(repo, rev, file);
    const encoded = file.split('/').map(encodeURIComponent).join('/');
    out.urls = [`https://huggingface.co/${repo}/resolve/${rev}/${encoded}`, `https://hf-mirror.com/${repo}/resolve/${rev}/${encoded}`];
    out.size = entry.size;
    if (entry.lfs?.oid) out.sha256 = entry.lfs.oid;
    else { fetched = await download(out.urls[0]); out.sha256 = fetched.sha256; }
  } else if (item.github) {
    const asset = await githubAsset(item.github.repo, item.github.tag, item.github.asset);
    out.version = releases.get(`${item.github.repo}@${item.github.tag}`).tag_name;
    out.urls = [asset.browser_download_url];
    out.size = asset.size;
    if (asset.digest?.startsWith('sha256:')) out.sha256 = asset.digest.slice(7);
  } else if (item.url) {
    out.urls = item.url.urls;
  } else {
    throw new Error(`${item.id}: no source`);
  }
  if (item.archive) {
    // Archives are always fetched: the program inside is checked, and the hash confirmed.
    fetched ??= await download(out.urls[0]);
    if (out.sha256 && out.sha256 !== fetched.sha256) throw new Error(`${item.id}: SHA-256 differs from the published digest`);
    out.sha256 = fetched.sha256;
    out.size = fetched.size;
    out.archive = item.archive;
    out.expect = item.expect;
    out.inside = checkArchive(item, fetched.file);
  } else if (!out.sha256) {
    fetched ??= await download(out.urls[0]);
    out.sha256 = fetched.sha256;
    out.size = fetched.size;
  }
  if (fetched) fs.rmSync(fetched.file, { force: true });
  out.dest = item.dest;
  return out;
}

async function bootstrap() {
  const { electron, npm } = source.bootstrap;
  const v = electron.version;
  const name = `electron-v${v}-win32-x64.zip`;
  const sums = await (await fetch(`https://github.com/electron/electron/releases/download/v${v}/SHASUMS256.txt`, { headers: ua })).text();
  const line = sums.split(/\r?\n/).find((l) => l.endsWith(`*${name}`) || l.endsWith(` ${name}`));
  if (!line) throw new Error(`no ${name} in SHASUMS256.txt`);
  const electronAsset = await githubAsset('electron/electron', `v${v}`, `^${name.replace(/[.]/g, '\\.')}$`);
  const result = {
    electron: {
      version: v, file: name, size: electronAsset.size, sha256: line.split(/\s+/)[0],
      urls: [electronAsset.browser_download_url, `https://cdn.npmmirror.com/binaries/electron/${v}/${name}`],
    },
    npm: {},
  };
  for (const [pkg, version] of Object.entries(npm)) {
    const meta = await json(`https://registry.npmjs.org/${pkg}/${version}`);
    const tarball = meta.dist.tarball;
    const got = await download(tarball);
    fs.rmSync(got.file, { force: true });
    result.npm[pkg] = {
      version, size: got.size, sha256: got.sha256, integrity: meta.dist.integrity,
      urls: [tarball, tarball.replace('https://registry.npmjs.org/', 'https://registry.npmmirror.com/')],
    };
  }
  return result;
}

// --only id,id: resolve just those (a quick look; nothing is written).
const only = args.includes('--only') ? args[args.indexOf('--only') + 1].split(',') : null;
const items = [];
for (const item of source.items.filter((i) => !only || only.includes(i.id))) {
  process.stdout.write(`${item.id} … `);
  const r = await resolve(item);
  items.push(r);
  console.log(`${(r.size / 1e6).toFixed(1)} MB ${r.sha256.slice(0, 12)}${r.inside !== undefined ? ` (in "${r.inside}")` : ''}`);
}
if (only) { fs.rmSync(scratch, { recursive: true, force: true }); process.exit(0); }
process.stdout.write('bootstrap … ');
const boot = await bootstrap();
console.log('ok');
const manifest = {
  version: 1,
  generated: new Date().toISOString(),
  bootstrap: boot,
  rows: source.rows,
  items,
};
fs.writeFileSync(outFile, JSON.stringify(manifest, null, 2) + '\n');
fs.rmSync(scratch, { recursive: true, force: true });
const total = items.reduce((s, i) => s + i.size, 0);
console.log(`wrote ${outFile}: ${items.length} files, ${(total / 1e9).toFixed(2)} GB in all`);

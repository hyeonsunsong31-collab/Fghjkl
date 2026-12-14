// The pictures of photo-based videos (Video/VideoMediaFetcher.swift): free photographs from the open
// archives (no account, no key; only licences that allow reuse; the Core builds the searches and reads
// the answers), downloaded into a cache and decoded on the video page, shrunk to 2,400 px. Everything
// is optional: with no network the video falls back to animation. Illustrations made on the PC come
// from an image generator when one is installed (none: the animation, as on an iPad without Image
// Playground).
import fs from 'node:fs';
import path from 'node:path';
import type { CoreAPI } from '../core/CoreAPI';
import { seedOf } from '../image/prompts';
import { Log } from '../support/log';

/** MediaItem (Core): what the archives answered. */
export interface MediaItem {
  provider: string; kind: string; id: string; title: string; creator: string;
  license: { code: string; version: string; url: string };
  pageURL: string; mediaURL: string; thumbnailURL: string; width: number; height: number;
}

/** A picture for one shot: decoded on the page (kept there by shot), its size, and its credit. */
export interface ShotPicture { width: number; height: number; item: MediaItem | null; credit: string | null }

export interface ShotWords { setting: string; timeOfDay: string; kinds: string[]; action: string }

export interface MediaDeps {
  core: CoreAPI;
  /** Decodes a picture on the video page and keeps it as shot `shot`: its size, or null. */
  decode(shot: number, bytes: Uint8Array, maxPixels: number): Promise<{ width: number; height: number } | null>;
  drop(shot: number): void;
  fetch(url: string): Promise<Uint8Array | null>;
  cacheDir: string;
}

export const USER_AGENT = 'KyoraVideo/1.0 (Windows PC; on-device video maker)';

/** FNV-1a: the same name for the same address in every launch (and the iPad's cache names). */
export function stableHash(text: string): string {
  let h = 0xcbf29ce484222325n;
  for (const byte of new TextEncoder().encode(text)) {
    h ^= BigInt(byte);
    h = (h * 0x100000001b3n) & 0xffffffffffffffffn;
  }
  return h.toString(16);
}

/** An HTTP GET with the original's limits (12 s to answer, 40 s in all); null when it fails. */
export async function fetchBytes(url: string, fetcher: typeof fetch = fetch): Promise<Uint8Array | null> {
  const controller = new AbortController();
  const all = setTimeout(() => controller.abort(), 40_000);
  try {
    const r = await fetcher(url, { headers: { 'User-Agent': USER_AGENT }, signal: controller.signal });
    if (!r.ok) return null;
    return new Uint8Array(await r.arrayBuffer());
  } catch {
    return null;
  } finally {
    clearTimeout(all);
  }
}

/** Downloads (or reads from the cache) a picture. */
async function downloadImage(url: string, deps: MediaDeps): Promise<Uint8Array | null> {
  const local = path.join(deps.cacheDir, `${stableHash(url)}.img`);
  try { return new Uint8Array(await fs.promises.readFile(local)); } catch { /* not cached */ }
  const data = await deps.fetch(url);
  if (data && data.byteLength < 40_000_000) {
    try {
      await fs.promises.mkdir(deps.cacheDir, { recursive: true });
      await fs.promises.writeFile(local, data);
    } catch { /* a cache only */ }
  }
  return data;
}

/** One photograph per shot, searched with the plan's words, in shot order. Shots for which nothing usable was found are missing. */
export async function photographs(plan: string, shots: ShotWords[], topic: string, deps: MediaDeps,
                                  progress: (f: number) => void, cancelled: () => boolean): Promise<Map<number, ShotPicture>> {
  const result = new Map<number, ShotPicture>();
  const used = new Set<string>();
  const queries = await deps.core.call<{ provider: string; text: string; kind: string; count: number; url: string | null }[]>('video.media.queries', { plan });
  const byWords = new Map<string, { item: MediaItem; credit: string }[]>();
  const add = (words: string, items: { item: MediaItem; credit: string }[]) => byWords.set(words, [...(byWords.get(words) ?? []), ...items]);
  // Search each distinct set of words once, best archive first.
  let done = 0;
  for (const q of queries) {
    if (cancelled()) break;
    done++;
    progress((done / Math.max(queries.length, 1)) * 0.5);
    if ((byWords.get(q.text)?.length ?? 0) >= 4) continue;
    if (!q.url) continue;
    const data = await deps.fetch(q.url);
    if (!data) continue;
    add(q.text, await deps.core.call('video.media.parse', { provider: q.provider, data, text: q.text, kind: q.kind, count: q.count }));
  }
  // A topic search fills the gaps ("northern lights", "whale shark").
  if (topic && [...byWords.values()].every((v) => !v.length)) {
    for (const provider of ['wikimedia', 'openverse']) {
      const url = (await deps.core.call<{ value: string }>('video.media.searchURL', { provider, text: topic, kind: 'image', count: 10 })).value;
      const data = url ? await deps.fetch(url) : null;
      if (data) add(topic, await deps.core.call('video.media.parse', { provider, data, text: topic, kind: 'image', count: 10 }));
    }
  }
  for (let index = 0; index < shots.length; index++) {
    if (cancelled()) break;
    progress(0.5 + (0.5 * index) / Math.max(shots.length, 1));
    const shot = shots[index]!;
    const words = (await deps.core.call<{ value: string }>('video.media.searchWords', { setting: shot.setting, timeOfDay: shot.timeOfDay, subjects: shot.kinds })).value;
    let candidates = byWords.get(words) ?? [];
    if (!candidates.length) candidates = byWords.get(topic) ?? [];
    if (!candidates.length) candidates = [...byWords.values()].flat();
    for (const { item, credit } of candidates) {
      const key = item.provider + item.id;
      if (used.has(key)) continue;
      if (!/^https:\/\//i.test(item.mediaURL)) continue;
      const bytes = await downloadImage(item.mediaURL, deps);
      if (!bytes) continue;
      const size = await deps.decode(index, bytes, 2400);
      if (!size) continue;
      // Too small to fill a frame without looking soft.
      if (size.width < 640 || size.height < 360) { deps.drop(index); continue; }
      used.add(key);
      result.set(index, { width: size.width, height: size.height, item, credit });
      break;
    }
  }
  Log.tools.info(`Video media: ${result.size} of ${shots.length} shots got a photograph`);
  return result;
}

/** A short English description of a shot for an image model (VideoMediaFetcher.describe). */
export function describe(shot: ShotWords, place: string): string {
  const subjects: string[] = [];
  for (const kind of shot.kinds.slice(0, 3)) if (!subjects.includes(kind)) subjects.push(kind);
  const who = subjects.length ? subjects.join(' and ') + ' ' : '';
  const action = shot.action && shot.action !== 'idle' ? gerund(shot.action) + ' ' : '';
  return (who + action + 'in a ' + place).trim();
}

/** "run" → "running", "dance" → "dancing", "fly" → "flying". */
export function gerund(verb: string): string {
  const doubled = new Set(['run', 'swim', 'sit', 'hop', 'dig', 'spin', 'skip', 'jog', 'stop', 'shop', 'get', 'hit', 'win']);
  if (doubled.has(verb)) return verb + verb[verb.length - 1] + 'ing';
  if (verb.endsWith('ie')) return verb.slice(0, -2) + 'ying';
  if (verb.endsWith('e') && !verb.endsWith('ee') && verb.length > 2) return verb.slice(0, -1) + 'ing';
  return verb + 'ing';
}

/** The PC's image model (SD-Turbo; without it, illustrations fall back to the animation). */
export interface ImageGenerator {
  readonly available: boolean;
  /** A picture of a shot's description (encoded), or null. */
  generate(description: string, seed: number, cancelled: () => boolean): Promise<Uint8Array | null>;
  /** The batch is over: the model's memory goes back. */
  finish?(): Promise<void>;
}

/** One illustration per shot, described from the shot (VideoMediaFetcher.illustrations). */
export async function illustrations(shots: ShotWords[], generator: ImageGenerator | null, deps: MediaDeps,
                                    progress: (f: number) => void, cancelled: () => boolean): Promise<Map<number, ShotPicture>> {
  const result = new Map<number, ShotPicture>();
  if (!generator?.available) return result;
  try {
    for (let index = 0; index < shots.length; index++) {
      if (cancelled()) break;
      progress(index / Math.max(shots.length, 1));
      const shot = shots[index]!;
      const place = (await deps.core.call<{ value: string }>('video.media.searchWords', { setting: shot.setting, timeOfDay: shot.timeOfDay, subjects: [] })).value;
      const description = describe(shot, place);
      const bytes = await generator.generate(description, seedOf(`${index}|${description}`), cancelled).catch((e) => {
        Log.tools.warn(`Video media: picture ${index + 1} failed: ${(e as Error).message}`);
        return null;
      });
      if (!bytes) continue;
      const size = await deps.decode(index, bytes, 2400);
      if (size) result.set(index, { width: size.width, height: size.height, item: null, credit: null });
    }
  } finally {
    await generator.finish?.();
  }
  Log.tools.info(`Video media: ${result.size} of ${shots.length} shots got an illustration`);
  return result;
}

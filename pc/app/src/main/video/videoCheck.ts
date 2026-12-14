// The CI's video check (Agent/JarvisController+VideoTests.swift): videos made the way a user asks for
// them — typed requests go through the grammar to the video studio — in every style, one change said
// without the word "video", and one from real photographs; each file is opened and measured.
import { execFile } from 'node:child_process';
import path from 'node:path';
import type { JarvisController } from '../agent/JarvisController';
import { mediaTool } from '../platform/Media';
import type { VideoResult, VideoStudio } from './VideoStudio';

const CASES: [string, string][] = [
  ['make a 2 second 3D animation of a fox running in a forest at 480p 24 fps', 'toon3D'],
  ['make a 2 second realistic video of a car driving through a city at night at 480p 24 fps', 'realistic'],
  ['make a 2 second HD-2D video of a knight walking to a castle at 480p 24 fps', 'hd2D'],
  ['make a 2 second pixel art video of a cat chasing a ball in a meadow at 480p 24 fps', 'pixel2D'],
  ['make a 3 second 2D cartoon video of a dog playing on a beach with narration at 480p 24 fps', 'flat2D'],
];

const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));

/** Waits for the studio to start a job and finish it. */
async function waitForVideo(studio: VideoStudio): Promise<VideoResult | null> {
  let started = false;
  for (let i = 0; i < 160 && !started; i++) {
    if (studio.isWorking) started = true;
    else await sleep(125);
  }
  if (!started) return null;
  for (let i = 0; i < 2400 && studio.isWorking; i++) await sleep(250);
  return studio.phase === 'done' ? studio.current : null;
}

/** The streams in a file, read by ffprobe: "h264 852x480 48f, aac" and the length. */
function probe(file: string): Promise<{ streams: string; seconds: number }> {
  const tool = mediaTool('ffprobe');
  if (!tool) return Promise.resolve({ streams: 'no ffprobe', seconds: 0 });
  return new Promise((resolve) => {
    execFile(tool, ['-v', 'error', '-show_entries', 'stream=codec_name,width,height,nb_frames:format=duration', '-of', 'json', file],
      { timeout: 20_000, windowsHide: true }, (err, out) => {
        if (err) { resolve({ streams: `probe failed: ${err.message}`, seconds: 0 }); return; }
        try {
          const j = JSON.parse(String(out));
          const streams = (j.streams ?? []).map((s: any) => (s.width ? `${s.codec_name} ${s.width}x${s.height} ${s.nb_frames}f` : s.codec_name)).join(', ');
          resolve({ streams, seconds: Number(j.format?.duration) || 0 });
        } catch { resolve({ streams: 'unreadable', seconds: 0 }); }
      });
  });
}

async function measure(studio: VideoStudio, r: VideoResult | null, expected: string) {
  if (!r) return { expected, phase: studio.phase, message: studio.message };
  const file = studio.file(r);
  const p = await probe(file);
  return {
    expected, style: r.style, match: r.style === expected || r.renderer === expected, renderer: r.renderer, score: r.score, passed: r.passed,
    made: Math.round(r.renderSeconds * 10) / 10, seconds: Math.round(p.seconds * 100) / 100, streams: p.streams, file: path.basename(file),
  };
}

export async function videoCheck(c: JarvisController): Promise<Record<string, unknown>> {
  const studio = c.video as VideoStudio;
  const began = Date.now();
  const results: Record<string, unknown>[] = [];
  for (const [text, expected] of CASES) {
    await c.submit(text, 'text');
    results.push(await measure(studio, await waitForVideo(studio), expected));
  }
  // A change said without "video": routed to the last video.
  await c.submit('now make it at night', 'text');
  const edited = await waitForVideo(studio);
  const night = studio.plan?.shots.every((s) => s.timeOfDay === 'night') ?? false;
  // Real photographs from the open archives (the runner has internet).
  await c.submit('make a 2 second video of ocean waves with real photos at 480p 24 fps', 'text');
  const photos = await measure(studio, await waitForVideo(studio), 'photographs');
  const credits = studio.current?.credits.length ?? 0;
  // Pictures drawn by the PC's picture model (SD-Turbo), when it is there.
  let illustrations: Record<string, unknown> = { skipped: 'no picture model' };
  if (studio.view().images.installed) {
    await c.submit('make a 3 second video of a fox running in a forest with ai generated images at 480p 24 fps', 'text');
    illustrations = { ...(await measure(studio, await waitForVideo(studio), 'illustrations')), device: studio.view().images.device };
  }
  return {
    results, edit: { night, style: edited?.style ?? null, renderer: edited?.renderer ?? null }, photos, illustrations,
    credits, seconds: Math.round((Date.now() - began) / 1000),
    done: results.filter((r) => 'score' in r).length,
  };
}

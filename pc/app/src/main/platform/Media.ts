// Recordings and videos through FFmpeg (downloaded at first boot into bin/ffmpeg): their length
// (ffprobe), their sound as 16 kHz mono samples for the speech recogniser, and a frame as a JPEG.
// The iPad did these with AVFoundation.
import { execFile, spawn } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import { binDir } from '../paths';

/** FFmpeg's program (or ffprobe's): the downloaded one, or one on the PATH (development, Linux). */
export function mediaTool(tool: 'ffmpeg' | 'ffprobe'): string | null {
  const exe = process.platform === 'win32' ? `${tool}.exe` : tool;
  const own = path.join(binDir, 'ffmpeg', exe);
  if (fs.existsSync(own)) return own;
  for (const dir of (process.env.PATH ?? '').split(path.delimiter)) {
    const candidate = path.join(dir, exe);
    if (dir && fs.existsSync(candidate)) return candidate;
  }
  return null;
}

/** A recording's or video's length in seconds (0 when it cannot be read). */
export function mediaDuration(file: string): Promise<number> {
  const probe = mediaTool('ffprobe');
  if (!probe) return Promise.resolve(0);
  return new Promise((resolve) => {
    execFile(probe, ['-v', 'error', '-show_entries', 'format=duration', '-of', 'default=nw=1:nk=1', file], { timeout: 20_000, windowsHide: true }, (err, out) => {
      const seconds = parseFloat(String(out).trim());
      resolve(!err && Number.isFinite(seconds) ? seconds : 0);
    });
  });
}

/** The sound of a recording or video as 16 kHz mono float samples (at most `maxSeconds`). */
export function mediaSamples(file: string, maxSeconds: number, timeoutMs: number): Promise<Float32Array> {
  const ffmpeg = mediaTool('ffmpeg');
  if (!ffmpeg) return Promise.reject(new Error('FFmpeg is not downloaded yet'));
  return new Promise((resolve, reject) => {
    const child = spawn(ffmpeg, ['-v', 'error', '-i', file, '-t', String(Math.ceil(maxSeconds)), '-vn', '-ac', '1', '-ar', '16000', '-f', 'f32le', 'pipe:1'], { windowsHide: true });
    const chunks: Buffer[] = [];
    let error = '';
    const timer = setTimeout(() => { child.kill(); reject(new Error('reading the sound took too long')); }, timeoutMs);
    child.stdout.on('data', (d: Buffer) => chunks.push(d));
    child.stderr.on('data', (d: Buffer) => { error += String(d); });
    child.on('error', (e) => { clearTimeout(timer); reject(e); });
    child.on('close', (code) => {
      clearTimeout(timer);
      const all = Buffer.concat(chunks);
      if (code !== 0 && !all.length) { reject(new Error(error.trim().split('\n').pop() || `ffmpeg ended with ${code}`)); return; }
      const samples = new Float32Array(Math.floor(all.length / 4));
      for (let i = 0; i < samples.length; i++) samples[i] = all.readFloatLE(i * 4);
      resolve(samples);
    });
  });
}

/** One frame of a video at `seconds`, as a JPEG at most 1280 px wide (null when there is none). */
export function mediaFrame(file: string, seconds: number): Promise<Buffer | null> {
  const ffmpeg = mediaTool('ffmpeg');
  if (!ffmpeg) return Promise.resolve(null);
  return new Promise((resolve) => {
    const child = spawn(ffmpeg, ['-v', 'error', '-ss', seconds.toFixed(2), '-i', file, '-frames:v', '1', '-vf', "scale='min(1280,iw)':-2", '-f', 'image2pipe', '-vcodec', 'mjpeg', '-q:v', '3', 'pipe:1'], { windowsHide: true });
    const chunks: Buffer[] = [];
    const timer = setTimeout(() => { child.kill(); resolve(null); }, 30_000);
    child.stdout.on('data', (d: Buffer) => chunks.push(d));
    child.on('error', () => { clearTimeout(timer); resolve(null); });
    child.on('close', () => { clearTimeout(timer); const all = Buffer.concat(chunks); resolve(all.length ? all : null); });
  });
}

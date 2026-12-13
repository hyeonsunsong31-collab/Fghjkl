// The finished file (VideoEncoder.swift's last step): FFmpeg puts the picture track and the sound
// together — the picture as it was encoded, the sound as 160 kbit/s stereo AAC — and moves the index
// to the front so the video starts playing at once. When the page could only encode VP9, the picture
// is converted to H.264 here, on the RTX's NVENC when there is one.
import { execFile } from 'node:child_process';
import { mediaTool } from '../platform/Media';

function run(ffmpeg: string, args: string[], timeoutMs: number): Promise<void> {
  return new Promise((resolve, reject) => {
    execFile(ffmpeg, args, { timeout: timeoutMs, windowsHide: true, maxBuffer: 4 * 1024 * 1024 }, (err, _out, stderr) => {
      if (err) reject(new Error(String(stderr).trim().split('\n').slice(-2).join(' ') || err.message));
      else resolve();
    });
  });
}

/** H.264 encoders to try when converting, best first. */
export function h264Encoders(nvidia: boolean, platform = process.platform): string[] {
  const list = nvidia ? ['h264_nvenc'] : [];
  if (platform === 'win32') list.push('h264_qsv', 'h264_amf', 'libx264', 'h264_mf');
  else list.push('libx264');
  return list;
}

export function muxArgs(video: string, audio: string | null, out: string, transcode: string | null, bitrate: number): string[] {
  const args = ['-y', '-v', 'error', '-i', video];
  if (audio) args.push('-i', audio);
  args.push('-map', '0:v:0');
  if (audio) args.push('-map', '1:a:0');
  if (transcode) args.push('-c:v', transcode, '-b:v', String(bitrate), '-pix_fmt', 'yuv420p');
  else args.push('-c:v', 'copy');
  if (audio) args.push('-c:a', 'aac', '-b:a', '160k', '-shortest');
  args.push('-movflags', '+faststart', out);
  return args;
}

export async function muxVideo(o: { video: string; audio: string | null; out: string; transcode: boolean; bitrate: number; nvidia: boolean; seconds: number }) {
  const ffmpeg = mediaTool('ffmpeg');
  if (!ffmpeg) throw new Error('FFmpeg is not downloaded yet');
  const timeout = 60_000 + o.seconds * 4_000;
  if (!o.transcode) {
    await run(ffmpeg, muxArgs(o.video, o.audio, o.out, null, o.bitrate), timeout);
    return;
  }
  let last: Error | null = null;
  for (const encoder of h264Encoders(o.nvidia)) {
    try {
      await run(ffmpeg, muxArgs(o.video, o.audio, o.out, encoder, o.bitrate), timeout + o.seconds * 8_000);
      return;
    } catch (e) {
      last = e as Error;
    }
  }
  throw last ?? new Error('no H.264 encoder');
}

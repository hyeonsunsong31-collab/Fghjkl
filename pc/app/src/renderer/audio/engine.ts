// The HUD's audio engine, the PC's AudioEngineHub: the microphone (getUserMedia → a 16 kHz audio
// context → an AudioWorklet that hands 100 ms blocks to the main process) and Kyora's voice
// (WebAudio, chunks scheduled back to back; the main process hears when playback starts and drains).
import type { AudioCommand, MicResult } from '../../shared/ipc';

interface Capture {
  ctx: AudioContext;
  stream: MediaStream;
  source: MediaStreamAudioSourceNode;
  node: AudioWorkletNode;
  sink: GainNode;
}

let capture: Capture | null = null;
let playCtx: AudioContext | null = null;
let playhead = 0;
const active = new Set<AudioBufferSourceNode>();
let playGeneration = 0;
/** Bumped by `stop`: sources stopped then must not report a drain. */
let playToken = 0;

function errorKind(e: unknown): MicResult['kind'] {
  const name = (e as { name?: string })?.name ?? '';
  if (name === 'NotAllowedError' || name === 'SecurityError' || name === 'PermissionDeniedError') return 'denied';
  if (name === 'NotFoundError' || name === 'OverconstrainedError' || name === 'DevicesNotFoundError') return 'noDevice';
  return 'other';
}

function errorText(e: unknown): string {
  const err = e as { name?: string; message?: string };
  return [err?.name, err?.message].filter(Boolean).join(': ') || String(e);
}

async function startMic(echoCancellation: boolean): Promise<boolean> {
  const stream = await navigator.mediaDevices.getUserMedia({
    audio: { echoCancellation, noiseSuppression: false, autoGainControl: false, channelCount: 1 },
    video: false,
  });
  try {
    const ctx = new AudioContext({ sampleRate: 16_000, latencyHint: 'interactive' });
    await ctx.audioWorklet.addModule(new URL('./capture-worklet.js', document.baseURI).href);
    const source = ctx.createMediaStreamSource(stream);
    const node = new AudioWorkletNode(ctx, 'kyora-capture', { numberOfInputs: 1, numberOfOutputs: 1, outputChannelCount: [1], channelCount: 1, channelCountMode: 'explicit' });
    const sink = ctx.createGain();
    sink.gain.value = 0;
    node.port.onmessage = (e: MessageEvent<Float32Array>) => window.kyora.audio.block(e.data);
    source.connect(node);
    node.connect(sink);
    sink.connect(ctx.destination);
    if (ctx.state === 'suspended') await ctx.resume();
    capture = { ctx, stream, source, node, sink };
    const settings = stream.getAudioTracks()[0]?.getSettings();
    return settings?.echoCancellation === true;
  } catch (e) {
    for (const t of stream.getTracks()) t.stop();
    throw e;
  }
}

function stopMic() {
  const c = capture;
  capture = null;
  if (!c) return;
  c.node.port.onmessage = null;
  try { c.source.disconnect(); c.node.disconnect(); c.sink.disconnect(); } catch { /* already gone */ }
  for (const t of c.stream.getTracks()) t.stop();
  void c.ctx.close().catch(() => undefined);
}

function play(samples: Float32Array, sampleRate: number, generation: number) {
  if (!playCtx) playCtx = new AudioContext({ latencyHint: 'playback' });
  if (playCtx.state === 'suspended') void playCtx.resume();
  playGeneration = generation;
  if (!samples.length) return;
  const buffer = playCtx.createBuffer(1, samples.length, sampleRate);
  buffer.copyToChannel(new Float32Array(samples), 0);
  const node = playCtx.createBufferSource();
  node.buffer = buffer;
  node.connect(playCtx.destination);
  const start = Math.max(playCtx.currentTime + 0.02, playhead);
  node.start(start);
  playhead = start + buffer.duration;
  const token = playToken;
  if (active.size === 0) window.kyora.audio.playback({ playing: true, generation });
  active.add(node);
  node.onended = () => {
    if (token !== playToken) return;
    active.delete(node);
    node.disconnect();
    if (active.size === 0) window.kyora.audio.playback({ playing: false, generation: playGeneration });
  };
}

function stopPlayback() {
  playToken++;
  for (const n of active) { try { n.stop(); n.disconnect(); } catch { /* ended */ } }
  active.clear();
  playhead = 0;
}

async function handle(c: AudioCommand) {
  switch (c.op) {
    case 'micStart':
    case 'micRestart': {
      stopMic();
      try {
        const ec = await startMic(c.echoCancellation);
        window.kyora.audio.micResult({ id: c.id, ok: true, echoCancellation: ec });
      } catch (e) {
        window.kyora.audio.micResult({ id: c.id, ok: false, error: errorText(e), kind: errorKind(e) });
      }
      break;
    }
    case 'micStop': stopMic(); break;
    case 'play': play(c.samples, c.sampleRate, c.generation); break;
    case 'stop': stopPlayback(); break;
  }
}

/** Start answering audio commands (once, in the HUD). */
export function startAudioEngine() {
  window.kyora.audio.onCommand((c) => { void handle(c); });
  window.kyora.audio.ready();
}

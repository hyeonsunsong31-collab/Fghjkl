// The main process's half of the audio bridge. The iPad captured and played audio with one
// AVAudioEngine (AudioEngineHub); on the PC the HUD renderer does both — getUserMedia and an
// AudioWorklet deliver 16 kHz mono blocks, WebAudio plays Kyora's voice — and this bridge gives the
// speech services the same interfaces they had: a microphone source and an audio output.
import { ipcMain, type WebContents } from 'electron';
import { IPC, type AudioCommand, type MicResult, type PlaybackState } from '../../shared/ipc';
import { MicrophoneError, type MicrophoneSource } from '../voice/SpeechInputService';
import type { AudioOut } from '../voice/SpeechOutputService';
import { Log } from '../support/log';

/** The microphone as the bridge keeps it (a MicrophoneSource whose state the bridge updates). */
interface BridgeMicrophone extends MicrophoneSource {
  isCapturing: boolean;
  echoCancellation: boolean;
  ensureStopped(): void;
}

export class RendererAudioBridge {
  private target: WebContents | null = null;
  private engineReady = false;
  private nextID = 1;
  private pending = new Map<number, { resolve: (r: MicResult) => void; timer: NodeJS.Timeout }>();
  private lastGeneration = 0;
  private readyCount = 0;
  /** The audio engine came up in a HUD (`first` false: a new HUD replaced one that went away). */
  onReady?: (first: boolean) => void;

  readonly microphone: BridgeMicrophone = (() => {
    const bridge = this;
    const mic = {
      isCapturing: false,
      echoCancellation: false,
      get isPlaying() { return bridge.speaker.isPlaying; },
      onBlock: undefined as ((samples: Float32Array) => void) | undefined,
      async start(options: { echoCancellation: boolean }) { await bridge.micCommand('micStart', options.echoCancellation); },
      async restart(options: { echoCancellation: boolean }) { await bridge.micCommand('micRestart', options.echoCancellation); },
      stop() { mic.isCapturing = false; bridge.send({ op: 'micStop' }); },
      ensureStopped() { if (mic.isCapturing) mic.stop(); },
    };
    return mic;
  })();

  readonly speaker: AudioOut & { isPlaying: boolean } = (() => {
    const bridge = this;
    const out = {
      isPlaying: false,
      onDrained: undefined as (() => void) | undefined,
      play(samples: Float32Array, sampleRate: number, generation: number) {
        bridge.lastGeneration = generation;
        if (!bridge.send({ op: 'play', samples, sampleRate, generation })) {
          // No audio engine (the HUD is starting, or a smoke test): nothing to wait for.
          setImmediate(() => out.onDrained?.());
          return;
        }
        out.isPlaying = true;
      },
      stop() { out.isPlaying = false; bridge.send({ op: 'stop' }); },
    };
    return out;
  })();

  constructor() {
    ipcMain.on(IPC.audioReady, (e) => {
      this.target = e.sender;
      this.engineReady = true;
      e.sender.once('destroyed', () => { if (this.target === e.sender) { this.target = null; this.engineReady = false; this.microphone.isCapturing = false; } });
      Log.voice.info('Audio engine: ready in the HUD');
      this.readyCount++;
      this.onReady?.(this.readyCount === 1);
    });
    ipcMain.on(IPC.audioMicResult, (_e, r: MicResult) => {
      const p = this.pending.get(r.id);
      if (!p) return;
      this.pending.delete(r.id);
      clearTimeout(p.timer);
      p.resolve(r);
    });
    ipcMain.on(IPC.audioBlock, (_e, samples: Float32Array) => {
      if (!this.microphone.isCapturing) return;
      this.microphone.onBlock?.(samples instanceof Float32Array ? samples : new Float32Array(samples as ArrayLike<number>));
    });
    ipcMain.on(IPC.audioPlayback, (_e, s: PlaybackState) => {
      if (s.generation !== this.lastGeneration) return;
      this.speaker.isPlaying = s.playing;
      if (!s.playing) this.speaker.onDrained?.();
    });
  }

  /** The audio engine is running in a renderer. */
  get ready(): boolean { return this.engineReady && !!this.target && !this.target.isDestroyed(); }

  private send(command: AudioCommand): boolean {
    if (!this.ready) return false;
    this.target!.send(IPC.audioCommand, command);
    return true;
  }

  private async micCommand(op: 'micStart' | 'micRestart', echoCancellation: boolean) {
    if (!this.ready) throw new MicrophoneError('The audio engine is not running yet (the HUD is starting)', 'other');
    const id = this.nextID++;
    const result = await new Promise<MicResult>((resolve) => {
      const timer = setTimeout(() => { this.pending.delete(id); resolve({ id, ok: false, error: 'The microphone did not answer in 10 s', kind: 'other' }); }, 10_000);
      this.pending.set(id, { resolve, timer });
      this.send({ op, id, echoCancellation });
    });
    if (!result.ok) {
      this.microphone.isCapturing = false;
      throw new MicrophoneError(result.error ?? 'The microphone could not start', result.kind ?? 'other');
    }
    this.microphone.isCapturing = true;
    this.microphone.echoCancellation = result.echoCancellation ?? echoCancellation;
  }
}

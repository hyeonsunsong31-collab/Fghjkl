// The servers' command lines against the --help of the pinned builds (llama.cpp b13086,
// whisper.cpp b4938), including the GPU path CI cannot run.
import { describe, expect, it } from 'vitest';
import { LlamaServer } from '../src/main/llm/LlamaServer';
import { WhisperServer } from '../src/main/voice/WhisperServer';
import { helpFlags } from '../src/main/support/net';

// Excerpts of `llama-server --help` (b13086): -fa takes a value, there is no --no-webui.
const llamaHelp = `
-fa,   --flash-attn [on|off|auto]       set Flash Attention use ('on', 'off', or 'auto', default: 'auto')
-ctk,  --cache-type-k TYPE              KV cache data type for K
-ctv,  --cache-type-v TYPE              KV cache data type for V
-ngl,  --gpu-layers, --n-gpu-layers N   max. number of layers to store in VRAM
-fit,  --fit [on|off]                   whether to adjust unset arguments to fit in device memory
-fitt, --fit-target MiB0,MiB1,MiB2,...
-np,   --parallel N                     number of server slots (default: -1, -1 = auto)
--jinja, --no-jinja                     whether to use jinja template engine for chat (default: enabled)
--reasoning-format FORMAT               controls whether thought tags are allowed and/or extracted
-mm,   --mmproj FILE                    path to a multimodal projector file
--mmproj-offload, --no-mmproj-offload   whether to enable GPU offloading for multimodal projector
--ui-config, --webui-config JSON        JSON that provides default UI settings
`;

const gpu = {
  binary: 'llama-server.exe', model: 'Qwen3.5-9B-Q4_K_S.gguf', mmproj: 'mmproj-F16.gguf', mmprojOnCpu: true,
  contextSize: 16384, gpuLayers: 99, fit: true, fitMarginMiB: 768, flashAttention: true, kvQuant: 'q8_0', threads: 8, parallel: 1, label: '9B · CUDA 12',
} as const;

describe('llama-server command line', () => {
  it('uses the GPU options b13086 lists, with their values', async () => {
    const caps = await helpFlags('llama-b13086', async () => llamaHelp);
    const a = LlamaServer.args(gpu as any, 8080, caps);
    const after = (flag: string) => a[a.indexOf(flag) + 1];
    expect(after('--flash-attn')).toBe('on');
    expect(after('--fit')).toBe('on');
    expect(after('--fit-target')).toBe('768');
    expect(after('-ctk')).toBe('q8_0');
    expect(a).toContain('--no-mmproj-offload');
    expect(after('--reasoning-format')).toBe('deepseek');
    expect(a).not.toContain('--no-webui');
    expect(a).not.toContain('-fa');
  });

  it('keeps to the basics when the build lists nothing', () => {
    const a = LlamaServer.args(gpu as any, 8080, new Set());
    expect(a.slice(0, 15)).toEqual(['-m', gpu.model, '--host', '127.0.0.1', '--port', '8080', '-c', '16384', '--jinja', '-ngl', '99', '--parallel', '1', '--mmproj', gpu.mmproj]);
    for (const f of ['--no-webui', '--flash-attn', '-fa', '--fit', '-ctk', '--reasoning-format']) expect(a).not.toContain(f);
  });

  it('asks a build again whose --help gave nothing', async () => {
    let asked = 0;
    const flaky = async () => (++asked === 1 ? '' : llamaHelp);
    expect((await helpFlags('llama-flaky', flaky)).size).toBe(0);
    expect((await helpFlags('llama-flaky', flaky)).has('--fit')).toBe(true);
    expect(asked).toBe(2);
  });
});

describe('whisper-server command line', () => {
  it('turns on VAD with the Silero model when the build has it', async () => {
    const help = `  -fa,       --flash-attn        [true   ] enable flash attention
  -sns,      --suppress-nst      [false  ] suppress non-speech tokens
             --vad                           [false  ] enable Voice Activity Detection (VAD)
  -vm FNAME, --vad-model FNAME               [       ] VAD model path`;
    const caps = await helpFlags('whisper-b4938', async () => help);
    const a = WhisperServer.args({ binary: 'whisper-server.exe', model: 'ggml-large-v3-turbo-q5_0.bin', vadModel: 'ggml-silero-v6.2.0.bin', threads: 8, gpu: true, flashAttention: true, label: 'turbo · GPU' } as any, 9090, caps);
    expect(a[a.indexOf('-vm') + 1]).toBe('ggml-silero-v6.2.0.bin');
    expect(a).toContain('--vad');
    expect(a).toContain('-sns');
  });
});

describe('whisper-server requests', () => {
  const fields = (f: FormData) => Object.fromEntries([...f.entries()].filter(([k]) => k !== 'file').map(([k, v]) => [k, String(v)]));

  it('leaves out the language probabilities when the language is fixed', () => {
    // b4938 crashes making them for audio its VAD empties (offset past the end, language id -2).
    const f = fields(WhisperServer.form(new Float32Array(160), { language: 'ko', prompt: 'Kyora' }));
    expect(f.no_language_probabilities).toBe('true');
    expect(f.language).toBe('ko');
    expect(f.response_format).toBe('verbose_json');
    expect(f.prompt).toBe('Kyora');
    expect(f.vad).toBeUndefined();
  });

  it('asks for them when whisper chooses the language, and can skip the VAD (the warm-up)', () => {
    expect(fields(WhisperServer.form(new Float32Array(160), { language: 'auto' })).no_language_probabilities).toBeUndefined();
    expect(fields(WhisperServer.form(new Float32Array(160), { language: 'en', vad: false })).vad).toBe('false');
  });
});

describe('whisper-server crash report', () => {
  it('keeps the lines that say what happened, not the model details', async () => {
    const { lastLines } = await import('../src/main/voice/WhisperServer');
    const log = [
      'whisper_vad_init_with_params: encoder_in_channels[0] = 129',
      'whisper_vad_init_with_params: lstm_hidden_size = 128',
      'whisper_vad_segments_from_probs: Final speech segments after filtering: 0',
      'whisper_lang_auto_detect_with_state: offset 0ms is past the end of the audio (0ms)',
      'whisper_lang_str_full: unknown language id -2',
      '',
    ].join('\n');
    expect(lastLines(log, 12).split('\n')).toEqual([
      'whisper_vad_segments_from_probs: Final speech segments after filtering: 0',
      'whisper_lang_auto_detect_with_state: offset 0ms is past the end of the audio (0ms)',
      'whisper_lang_str_full: unknown language id -2',
    ]);
  });
});

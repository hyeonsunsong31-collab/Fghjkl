// SD-Turbo's sampling, as diffusers runs stabilityai/sd-turbo: EulerDiscreteScheduler with the scaled
// linear betas of Stable Diffusion 2.1 (0.00085 → 0.012 over 1000 steps), "trailing" timesteps (one
// step is t = 999), noise predicted as epsilon, no guidance; latents start as Gaussian noise times the
// largest sigma, the UNet sees them scaled by 1/√(σ²+1), and the VAE decodes latents / 0.18215.

export const TRAIN_STEPS = 1000;
export const VAE_SCALE = 0.18215;
export const LATENT = { channels: 4, height: 64, width: 64 } as const;

/** ᾱ_t for t = 0…999 (scaled_linear: betas evenly spaced in √β, then squared). */
export function alphasCumprod(): Float64Array {
  const a = Math.sqrt(0.00085);
  const b = Math.sqrt(0.012);
  const out = new Float64Array(TRAIN_STEPS);
  let product = 1;
  for (let i = 0; i < TRAIN_STEPS; i++) {
    const s = a + ((b - a) * i) / (TRAIN_STEPS - 1);
    product *= 1 - s * s;
    out[i] = product;
  }
  return out;
}

const AC = alphasCumprod();

/** σ_t = √((1 − ᾱ_t) / ᾱ_t). */
export function sigma(t: number): number {
  const ac = AC[Math.min(Math.max(Math.round(t), 0), TRAIN_STEPS - 1)]!;
  return Math.sqrt((1 - ac) / ac);
}

/** "trailing" spacing: round(arange(1000, 0, −1000/n)) − 1 → [999] for one step, [999, 499] for two… */
export function trailingTimesteps(steps: number): number[] {
  const n = Math.max(1, Math.min(Math.round(steps), TRAIN_STEPS));
  const out: number[] = [];
  for (let k = 0; k < n; k++) out.push(Math.round(TRAIN_STEPS - (k * TRAIN_STEPS) / n) - 1);
  return out;
}

/** The sigmas of a schedule, with the final 0. */
export function sigmas(timesteps: number[]): number[] {
  return [...timesteps.map(sigma), 0];
}

/** A seeded normal sampler (mulberry32 + Box–Muller): the same seed draws the same picture. */
export function gaussian(seed: number): () => number {
  let s = seed >>> 0;
  const uniform = () => {
    s = (s + 0x6d2b79f5) >>> 0;
    let t = s;
    t = Math.imul(t ^ (t >>> 15), t | 1);
    t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
  let spare: number | null = null;
  return () => {
    if (spare !== null) { const v = spare; spare = null; return v; }
    let u = 0;
    while (u <= 1e-12) u = uniform();
    const v = uniform();
    const r = Math.sqrt(-2 * Math.log(u));
    spare = r * Math.sin(2 * Math.PI * v);
    return r * Math.cos(2 * Math.PI * v);
  };
}

/** The starting latents: noise × the largest sigma (init_noise_sigma for trailing spacing). */
export function startLatents(seed: number, first: number): Float32Array {
  const n = LATENT.channels * LATENT.height * LATENT.width;
  const draw = gaussian(seed);
  const out = new Float32Array(n);
  for (let i = 0; i < n; i++) out[i] = draw() * first;
  return out;
}

/** One Euler step for epsilon prediction: x + (σ_next − σ) · ε. */
export function eulerStep(latents: Float32Array, eps: Float32Array, s: number, next: number): Float32Array {
  const out = new Float32Array(latents.length);
  const dt = next - s;
  for (let i = 0; i < latents.length; i++) out[i] = latents[i]! + eps[i]! * dt;
  return out;
}

/** The UNet's input: latents / √(σ² + 1). */
export function scaleInput(latents: Float32Array, s: number): Float32Array {
  const k = 1 / Math.sqrt(s * s + 1);
  const out = new Float32Array(latents.length);
  for (let i = 0; i < latents.length; i++) out[i] = latents[i]! * k;
  return out;
}

/** The VAE's output (−1…1, planar RGB) as RGBA bytes. */
export function toRGBA(image: Float32Array, width: number, height: number): Uint8Array {
  const n = width * height;
  const out = new Uint8Array(n * 4);
  for (let i = 0; i < n; i++) {
    for (let c = 0; c < 3; c++) {
      const v = Math.min(Math.max(image[c * n + i]! / 2 + 0.5, 0), 1);
      out[i * 4 + c] = Math.round(v * 255);
    }
    out[i * 4 + 3] = 255;
  }
  return out;
}

// Half precision ---------------------------------------------------------------------------------------

const f32 = new Float32Array(1);
const u32 = new Uint32Array(f32.buffer);

/** IEEE 754 binary16 bits of a number (round to nearest even). */
export function toHalfBits(value: number): number {
  f32[0] = value;
  const x = u32[0]!;
  const sign = (x >>> 16) & 0x8000;
  const exp = (x >>> 23) & 0xff;
  let mant = x & 0x7fffff;
  if (exp === 0xff) return sign | 0x7c00 | (mant ? 0x200 : 0);
  let e = exp - 127 + 15;
  if (e >= 0x1f) return sign | 0x7c00;
  if (e <= 0) {
    if (e < -10) return sign;
    mant |= 0x800000;
    const shift = 14 - e;
    let half = mant >>> shift;
    const rest = mant & ((1 << shift) - 1);
    const halfway = 1 << (shift - 1);
    if (rest > halfway || (rest === halfway && (half & 1))) half++;
    return sign | half;
  }
  let half = (e << 10) | (mant >>> 13);
  const rest = mant & 0x1fff;
  if (rest > 0x1000 || (rest === 0x1000 && (half & 1))) half++;
  return sign | half;
}

/** A number from binary16 bits. */
export function fromHalfBits(h: number): number {
  const sign = h & 0x8000 ? -1 : 1;
  const exp = (h >>> 10) & 0x1f;
  const mant = h & 0x3ff;
  if (exp === 0) return sign * mant * 2 ** -24;
  if (exp === 0x1f) return mant ? NaN : sign * Infinity;
  return sign * (1 + mant / 1024) * 2 ** (exp - 15);
}

type Half = Uint16Array | { length: number; [i: number]: number };

/** A float16 tensor's data from numbers: Float16Array where the runtime has it, binary16 bits otherwise. */
export function toHalf(values: Float32Array): Half {
  const Float16 = (globalThis as unknown as { Float16Array?: { from(v: ArrayLike<number>): Half } }).Float16Array;
  if (Float16) return Float16.from(values);
  const out = new Uint16Array(values.length);
  for (let i = 0; i < values.length; i++) out[i] = toHalfBits(values[i]!);
  return out;
}

/** Numbers from a float16 tensor's data (a Float16Array, or binary16 bits in a Uint16Array). */
export function fromHalf(data: unknown): Float32Array {
  if (data instanceof Uint16Array) {
    const out = new Float32Array(data.length);
    for (let i = 0; i < data.length; i++) out[i] = fromHalfBits(data[i]!);
    return out;
  }
  if (data instanceof Float32Array) return data;
  return Float32Array.from(data as ArrayLike<number>);
}

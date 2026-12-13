// The camera finish of the 3D looks (Core VideoFinish.apply) on the GPU: the same quarter-size copy
// (the average of every other pixel of each 4×4 block), the same box blurs with the edges held, the
// same bloom threshold, the same bilinear reads back up, then the colour grade, the vignette and the
// miniature blur — the CPU code's arithmetic, pass by pass, in WebGL2 instead of Swift.

const VERTEX = `#version 300 es
in vec2 p;
void main() { gl_Position = vec4(p, 0.0, 1.0); }`;

/** Quarter-size copy: block (bx, by) averages the pixels at offsets 0 and 2 inside it. */
const DOWNSAMPLE = `#version 300 es
precision highp float;
uniform sampler2D src;
uniform ivec2 size;
out vec4 color;
void main() {
  ivec2 b = ivec2(gl_FragCoord.xy);
  vec3 sum = vec3(0.0);
  float n = 0.0;
  for (int dy = 0; dy < 4; dy += 2) {
    for (int dx = 0; dx < 4; dx += 2) {
      ivec2 q = b * 4 + ivec2(dx, dy);
      if (q.x < size.x && q.y < size.y) { sum += texelFetch(src, q, 0).rgb; n += 1.0; }
    }
  }
  color = vec4(sum / max(n, 1.0), 1.0);
}`;

/** One direction of the separable box blur, edges clamped; optionally the bloom threshold first. */
const BLUR = `#version 300 es
precision highp float;
uniform sampler2D src;
uniform ivec2 size;
uniform ivec2 dir;
uniform int radius;
uniform int threshold;
out vec4 color;
vec3 at(ivec2 q) {
  vec3 c = texelFetch(src, clamp(q, ivec2(0), size - 1), 0).rgb;
  if (threshold == 1) {
    // Display values: only real highlights (lamps, sun glints, snow in sun) glow.
    float lum = 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b;
    float keep = lum > 0.85 ? (lum - 0.85) / max(lum, 1e-4) : 0.0;
    c *= keep;
  }
  return c;
}
void main() {
  ivec2 b = ivec2(gl_FragCoord.xy);
  vec3 sum = vec3(0.0);
  for (int k = -radius; k <= radius; k++) sum += at(b + dir * k);
  color = vec4(sum / float(2 * radius + 1), 1.0);
}`;

/** The full-size pass: tilt-shift and bloom from the small pictures, grade, vignette. */
const FINAL = `#version 300 es
precision highp float;
uniform sampler2D src;
uniform sampler2D soft;
uniform sampler2D glow;
uniform ivec2 size;
uniform ivec2 small;
uniform float sat;
uniform float contrast;
uniform float vignette;
uniform float bloom;
uniform float tilt;
uniform float focus;
out vec4 color;
vec3 bilinear(sampler2D t, vec2 sxy) {
  ivec2 s0 = min(ivec2(sxy), small - 1);
  ivec2 s1 = min(s0 + 1, small - 1);
  vec2 w = sxy - vec2(s0);
  vec3 a00 = texelFetch(t, s0, 0).rgb;
  vec3 a10 = texelFetch(t, ivec2(s1.x, s0.y), 0).rgb;
  vec3 a01 = texelFetch(t, ivec2(s0.x, s1.y), 0).rgb;
  vec3 a11 = texelFetch(t, s1, 0).rgb;
  return a00 * (1.0 - w.x) * (1.0 - w.y) + a10 * w.x * (1.0 - w.y) + a01 * (1.0 - w.x) * w.y + a11 * w.x * w.y;
}
void main() {
  // The canvas's rows count from the bottom; the picture's from the top.
  int x = int(gl_FragCoord.x);
  int y = size.y - 1 - int(gl_FragCoord.y);
  vec3 c = texelFetch(src, ivec2(x, y), 0).rgb;
  float v = float(y) / float(size.y);
  float kTilt = 0.0;
  if (tilt > 0.0) {
    float d = abs(v - focus);
    float t = clamp((d - 0.22) / 0.3, 0.0, 1.0);
    kTilt = t * t * (3.0 - 2.0 * t) * tilt;
  }
  if (kTilt > 0.01 || bloom > 0.001) {
    vec2 sxy = max((vec2(float(x), float(y)) + 0.5) / 4.0 - 0.5, vec2(0.0));
    if (kTilt > 0.01) c += (bilinear(soft, sxy) - c) * kTilt;
    if (bloom > 0.001) c += bilinear(glow, sxy) * bloom;
  }
  float lum = 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b;
  c = (lum + (c - lum) * sat - 0.5) * contrast + 0.5;
  if (vignette > 0.0) {
    float dx = (float(x) / float(size.x) - 0.5) * 1.6;
    float dy = v - 0.5;
    float e = dx * dx + dy * dy;
    float t = clamp((e - 0.25) / 0.5, 0.0, 1.0);
    c *= 1.0 - vignette * t * t * (3.0 - 2.0 * t);
  }
  color = vec4(clamp(c, 0.0, 1.0), 1.0);
}`;

interface Target { tex: WebGLTexture; fb: WebGLFramebuffer; w: number; h: number }

export interface FinishLook { saturation: number; contrast: number; bloom: number; vignette: number; tiltShift: number }

export class FinishPass {
  readonly canvas: HTMLCanvasElement;
  private gl: WebGL2RenderingContext;
  private programs = new Map<string, WebGLProgram>();
  private source: WebGLTexture;
  private targets = new Map<string, Target>();
  private float: boolean;

  constructor() {
    this.canvas = document.createElement('canvas');
    const gl = this.canvas.getContext('webgl2', { alpha: false, antialias: false, preserveDrawingBuffer: true, premultipliedAlpha: false });
    if (!gl) throw new Error('no WebGL2');
    this.gl = gl;
    this.float = !!gl.getExtension('EXT_color_buffer_float');
    const buffer = gl.createBuffer();
    gl.bindBuffer(gl.ARRAY_BUFFER, buffer);
    gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([-1, -1, 3, -1, -1, 3]), gl.STATIC_DRAW);
    this.source = this.texture();
  }

  private texture(): WebGLTexture {
    const gl = this.gl;
    const t = gl.createTexture()!;
    gl.bindTexture(gl.TEXTURE_2D, t);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.NEAREST);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.NEAREST);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
    return t;
  }

  private target(name: string, w: number, h: number): Target {
    const old = this.targets.get(name);
    if (old && old.w === w && old.h === h) return old;
    const gl = this.gl;
    const tex = this.texture();
    if (this.float) gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA16F, w, h, 0, gl.RGBA, gl.HALF_FLOAT, null);
    else gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA8, w, h, 0, gl.RGBA, gl.UNSIGNED_BYTE, null);
    const fb = gl.createFramebuffer()!;
    gl.bindFramebuffer(gl.FRAMEBUFFER, fb);
    gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, tex, 0);
    const t = { tex, fb, w, h };
    this.targets.set(name, t);
    return t;
  }

  private program(name: string, fragment: string): WebGLProgram {
    const found = this.programs.get(name);
    if (found) return found;
    const gl = this.gl;
    const compile = (type: number, src: string) => {
      const s = gl.createShader(type)!;
      gl.shaderSource(s, src);
      gl.compileShader(s);
      if (!gl.getShaderParameter(s, gl.COMPILE_STATUS)) throw new Error(`finish shader: ${gl.getShaderInfoLog(s)}`);
      return s;
    };
    const p = gl.createProgram()!;
    gl.attachShader(p, compile(gl.VERTEX_SHADER, VERTEX));
    gl.attachShader(p, compile(gl.FRAGMENT_SHADER, fragment));
    gl.bindAttribLocation(p, 0, 'p');
    gl.linkProgram(p);
    if (!gl.getProgramParameter(p, gl.LINK_STATUS)) throw new Error(`finish program: ${gl.getProgramInfoLog(p)}`);
    this.programs.set(name, p);
    return p;
  }

  private draw(p: WebGLProgram, out: Target | null, w: number, h: number, setup: (loc: (n: string) => WebGLUniformLocation | null) => void) {
    const gl = this.gl;
    gl.useProgram(p);
    gl.bindFramebuffer(gl.FRAMEBUFFER, out ? out.fb : null);
    gl.viewport(0, 0, w, h);
    gl.enableVertexAttribArray(0);
    gl.vertexAttribPointer(0, 2, gl.FLOAT, false, 0, 0);
    setup((n) => gl.getUniformLocation(p, n));
    gl.drawArrays(gl.TRIANGLES, 0, 3);
  }

  private bind(unit: number, tex: WebGLTexture) {
    const gl = this.gl;
    gl.activeTexture(gl.TEXTURE0 + unit);
    gl.bindTexture(gl.TEXTURE_2D, tex);
  }

  /** Two box blurs of `radius` (each a row pass then a column pass) from `from` into `name`. */
  private blur(from: Target | WebGLTexture, name: string, w: number, h: number, radius: number, threshold: boolean): Target {
    const gl = this.gl;
    const p = this.program('blur', BLUR);
    const a = this.target(`${name}-a`, w, h);
    const b = this.target(`${name}-b`, w, h);
    let input: WebGLTexture = 'tex' in from ? from.tex : from;
    let first = true;
    for (let pass = 0; pass < 2; pass++) {
      for (const [dx, dy, out] of [[1, 0, a], [0, 1, b]] as const) {
        this.bind(0, input);
        this.draw(p, out, w, h, (u) => {
          gl.uniform1i(u('src'), 0);
          gl.uniform2i(u('size'), w, h);
          gl.uniform2i(u('dir'), dx, dy);
          gl.uniform1i(u('radius'), radius);
          gl.uniform1i(u('threshold'), threshold && first ? 1 : 0);
        });
        first = false;
        input = out.tex;
      }
    }
    return b;
  }

  /** The finished picture of `image` (the sky and the GPU's picture, composed), in `this.canvas`. */
  apply(image: TexImageSource, w: number, h: number, look: FinishLook, focusY: number): HTMLCanvasElement {
    const gl = this.gl;
    if (this.canvas.width !== w || this.canvas.height !== h) { this.canvas.width = w; this.canvas.height = h; }
    gl.bindTexture(gl.TEXTURE_2D, this.source);
    gl.pixelStorei(gl.UNPACK_FLIP_Y_WEBGL, false);
    gl.pixelStorei(gl.UNPACK_PREMULTIPLY_ALPHA_WEBGL, false);
    gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA8, gl.RGBA, gl.UNSIGNED_BYTE, image);
    const sw = Math.ceil(w / 4);
    const sh = Math.ceil(h / 4);
    const needSmall = look.bloom > 0.001 || look.tiltShift > 0.001;
    let soft: Target | null = null;
    let glow: Target | null = null;
    if (needSmall) {
      const small = this.target('small', sw, sh);
      this.bind(0, this.source);
      this.draw(this.program('down', DOWNSAMPLE), small, sw, sh, (u) => {
        gl.uniform1i(u('src'), 0);
        gl.uniform2i(u('size'), w, h);
      });
      if (look.tiltShift > 0.001) soft = this.blur(small, 'soft', sw, sh, 2, false);
      if (look.bloom > 0.001) glow = this.blur(small, 'glow', sw, sh, 3, true);
    }
    this.bind(0, this.source);
    this.bind(1, soft?.tex ?? this.source);
    this.bind(2, glow?.tex ?? this.source);
    this.draw(this.program('final', FINAL), null, w, h, (u) => {
      gl.uniform1i(u('src'), 0);
      gl.uniform1i(u('soft'), 1);
      gl.uniform1i(u('glow'), 2);
      gl.uniform2i(u('size'), w, h);
      gl.uniform2i(u('small'), sw, sh);
      gl.uniform1f(u('sat'), look.saturation);
      gl.uniform1f(u('contrast'), look.contrast);
      gl.uniform1f(u('vignette'), look.vignette);
      gl.uniform1f(u('bloom'), look.bloom * 0.6);
      gl.uniform1f(u('tilt'), soft ? Math.min(look.tiltShift, 1) : 0);
      gl.uniform1f(u('focus'), Math.min(Math.max(focusY, 0.2), 0.85));
    });
    return this.canvas;
  }
}

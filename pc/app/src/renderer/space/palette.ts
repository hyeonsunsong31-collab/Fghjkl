// HoloPalette and HoloMaterials (Space3D/HoloMaterials.swift): the colours by name, and how objects are
// drawn — translucent emissive holograms, or real materials (paint, metal, chrome, glass, rubber, wood,
// stone, fabric, lights) with a faint holographic glow. Designed models get real materials by default
// ("auto"); "hologram mode" and "realistic mode" switch everything.
import * as THREE from 'three';

const NAMED: Record<string, [number, number, number]> = {
  red: [1.0, 0.24, 0.27], maroon: [0.5, 0.1, 0.15], orange: [1.0, 0.56, 0.16], yellow: [1.0, 0.88, 0.25], lime: [0.65, 0.95, 0.2],
  green: [0.25, 0.8, 0.4], darkgreen: [0.12, 0.45, 0.22], teal: [0.1, 0.6, 0.6], cyan: [0.0, 0.9, 1.0], blue: [0.2, 0.48, 1.0],
  navy: [0.1, 0.16, 0.42], purple: [0.66, 0.38, 1.0], pink: [1.0, 0.5, 0.75], white: [0.96, 0.96, 0.96], beige: [0.9, 0.83, 0.68],
  brown: [0.5, 0.32, 0.18], black: [0.1, 0.1, 0.1], gray: [0.56, 0.56, 0.56], grey: [0.56, 0.56, 0.56], darkgray: [0.29, 0.29, 0.29],
  darkgrey: [0.29, 0.29, 0.29], silver: [0.78, 0.8, 0.84], gold: [1.0, 0.78, 0.3],
};

/** HoloPalette.uiColor: a colour name, or "#RRGGBB" from the language model; cyan otherwise. */
export function paletteRGB(name: string | null | undefined): [number, number, number] {
  const key = (name ?? '').trim().toLowerCase();
  if (key.startsWith('#') && /^#[0-9a-f]{6}$/.test(key)) {
    const v = parseInt(key.slice(1), 16);
    return [((v >> 16) & 0xff) / 255, ((v >> 8) & 0xff) / 255, (v & 0xff) / 255];
  }
  return NAMED[key] ?? NAMED.cyan;
}

/** The colour as three.js takes it (the palette's values are sRGB, as UIColor's). */
export function paletteColor(name: string | null | undefined): THREE.Color {
  const [r, g, b] = paletteRGB(name);
  return new THREE.Color().setRGB(r, g, b, THREE.SRGBColorSpace);
}

export const BACKGROUND = new THREE.Color().setRGB(0.01, 0.03, 0.075, THREE.SRGBColorSpace);
export const GRID = new THREE.Color().setRGB(0.0, 0.85, 1.0, THREE.SRGBColorSpace);

export type RenderStyle = 'auto' | 'hologram' | 'solid';

/** RenderStyle.solid(composite:): real materials for this object? */
export function isSolid(style: RenderStyle, composite: boolean): boolean {
  return style === 'auto' ? composite : style === 'solid';
}

/** HoloMaterials.body: semi-transparent, emissive "hologram" body. */
export function bodyMaterial(color: THREE.Color, selected: boolean, hovered: boolean): THREE.MeshStandardMaterial {
  return new THREE.MeshStandardMaterial({
    color, metalness: 0.55, roughness: 0.22, emissive: color, emissiveIntensity: selected ? 1.3 : hovered ? 0.95 : 0.5,
    transparent: true, opacity: selected ? 0.92 : 0.82,
  });
}

/** HoloMaterials.part: a designed part with its real material and a faint holographic glow. */
export function partMaterial(color: THREE.Color, material: string | null | undefined, solid: boolean, selected: boolean, hovered: boolean): THREE.MeshStandardMaterial {
  if (!solid) return bodyMaterial(color, selected, hovered);
  const glow = selected ? 0.32 : hovered ? 0.2 : 0.07;
  const m = new THREE.MeshStandardMaterial({ color, emissive: color, emissiveIntensity: glow });
  switch (material ?? 'plastic') {
    case 'paint': m.metalness = 0.35; m.roughness = 0.2; break;
    case 'metal': m.metalness = 0.8; m.roughness = 0.3; m.emissiveIntensity = glow + 0.06; break;
    case 'chrome': m.metalness = 0.9; m.roughness = 0.1; m.emissiveIntensity = glow + 0.1; break;
    case 'glass': m.metalness = 0.1; m.roughness = 0.04; m.emissiveIntensity = glow + 0.12; m.transparent = true; m.opacity = 0.42; break;
    case 'rubber': m.metalness = 0; m.roughness = 0.92; break;
    case 'wood': m.metalness = 0; m.roughness = 0.7; break;
    case 'stone': m.metalness = 0; m.roughness = 0.88; break;
    case 'fabric': m.metalness = 0; m.roughness = 0.96; break;
    case 'emissive': m.metalness = 0; m.roughness = 0.4; m.emissiveIntensity = selected ? 2.6 : 2.0; break;
    default: m.metalness = 0.05; m.roughness = 0.45; break;
  }
  return m;
}

/** HoloMaterials.line: unlit and translucent (the grid, the emitter ring). */
export function lineMaterial(color: THREE.Color, opacity = 0.75): THREE.LineBasicMaterial {
  return new THREE.LineBasicMaterial({ color, transparent: true, opacity, depthWrite: false });
}

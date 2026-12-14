// The words SD-Turbo draws a shot from, and the seed that makes the same video draw the same pictures.

/** A shot described (VideoMediaFetcher.describe) in the style the iPad asked Image Playground for first: an illustration. */
export function illustrationPrompt(description: string): string {
  return `${description}, colorful storybook illustration, soft light, detailed`;
}

/** FNV-1a of the words: a seed that is the same in every launch. */
export function seedOf(text: string): number {
  let h = 0x811c9dc5;
  for (const b of new TextEncoder().encode(text)) { h ^= b; h = Math.imul(h, 0x01000193) >>> 0; }
  return h >>> 0;
}

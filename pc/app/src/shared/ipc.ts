// IPC contract between the main process and the renderers (HUD, overlays, projection).
// Channel names are shared so both sides stay in step.

export const IPC = {
  /** renderer → main (invoke): the core host's build and protocol info. */
  coreInfo: 'core:info',
  /** renderer → main (send): the renderer finished its first paint. */
  rendererReady: 'renderer:ready',
} as const;

export interface CoreInfo {
  build: string;
  protocolVersion: number;
  totalNeurons: string;
  appVersion: string;
  platform: string;
}

/** What the preload exposes as `window.kyora`. */
export interface KyoraBridge {
  coreInfo(): Promise<CoreInfo>;
  rendererReady(info: { view: string }): void;
}

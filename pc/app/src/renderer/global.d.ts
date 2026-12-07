import type { KyoraBridge } from '../shared/ipc';

declare global {
  interface Window { kyora: KyoraBridge }
}
export {};

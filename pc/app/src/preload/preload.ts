// Sandboxed preload: the only door between the renderers and the main process.
import { contextBridge, ipcRenderer } from 'electron';
import { IPC, type KyoraBridge } from '../shared/ipc';

const bridge: KyoraBridge = {
  coreInfo: () => ipcRenderer.invoke(IPC.coreInfo),
  rendererReady: (info) => ipcRenderer.send(IPC.rendererReady, info),
};

contextBridge.exposeInMainWorld('kyora', bridge);

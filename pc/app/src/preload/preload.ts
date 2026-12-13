// Sandboxed preload: the only door between the renderers and the main process.
import { contextBridge, ipcRenderer, webUtils, type IpcRendererEvent } from 'electron';
import { IPC, type KyoraBridge } from '../shared/ipc';

function subscribe<T>(channel: string, listener: (value: T) => void): () => void {
  const wrapped = (_e: IpcRendererEvent, value: T) => listener(value);
  ipcRenderer.on(channel, wrapped);
  return () => { ipcRenderer.removeListener(channel, wrapped); };
}

const bridge: KyoraBridge = {
  coreInfo: () => ipcRenderer.invoke(IPC.coreInfo),
  rendererReady: (info) => ipcRenderer.send(IPC.rendererReady, info),
  state: () => ipcRenderer.invoke(IPC.state),
  onState: (listener) => subscribe(IPC.statePatch, listener),
  onMessages: (listener) => subscribe(IPC.messages, listener),
  onLatticeTick: (listener) => subscribe(IPC.latticeTick, listener),
  act: (name, ...args) => ipcRenderer.invoke(IPC.act, { name, args }),
  pathForFile: (file) => webUtils.getPathForFile(file),
  layout: () => ipcRenderer.invoke(IPC.layout),
  onLayout: (listener) => subscribe(IPC.layout, listener),
  requestInput: (request) => ipcRenderer.send(IPC.requestInput, request),
  reportInputRect: (rect) => ipcRenderer.send(IPC.inputRect, rect),
  onOverlayState: (listener) => subscribe(IPC.overlayState, listener),
  onFieldInput: (listener) => subscribe(IPC.fieldInput, listener),
  records: ((request: unknown) => ipcRenderer.invoke(IPC.records, request)) as KyoraBridge['records'],
  settings: (request) => ipcRenderer.invoke(IPC.settings, request),
  brain: ((request: unknown) => ipcRenderer.invoke(IPC.brain, request)) as KyoraBridge['brain'],
  inputCheck: (request) => ipcRenderer.invoke(IPC.inputCheck, request),
  keyboard: ((request: unknown) => ipcRenderer.invoke(IPC.keyboard, request)) as KyoraBridge['keyboard'],
  browser: (request) => ipcRenderer.invoke(IPC.browser, request),
  browserRect: (rect) => ipcRenderer.send(IPC.browserRect, rect),
  onBrowserState: (listener) => subscribe(IPC.browserState, listener),
  space: {
    onShow: (listener) => subscribe(IPC.spaceShow, listener),
    onCommand: (listener) => subscribe(IPC.spaceCommand, listener),
    mesh: (shape, size, param) => ipcRenderer.invoke(IPC.spaceMesh, { shape, size, param }),
    act: (act) => ipcRenderer.invoke(IPC.spaceAct, act),
    report: (report) => ipcRenderer.send(IPC.spaceReport, report),
  },
  studio: (request) => ipcRenderer.invoke(IPC.studio, request),
  studioPreviewRect: (rect) => ipcRenderer.send(IPC.studioPreviewRect, rect),
  onStudioState: (listener) => subscribe(IPC.studioState, listener),
  video: (action) => ipcRenderer.invoke(IPC.video, action),
  onVideoState: (listener) => subscribe(IPC.videoState, listener),
  videoPage: {
    onCommand: (listener) => subscribe(IPC.videoCommand, listener),
    send: (event) => ipcRenderer.send(IPC.videoEvent, event),
  },
  vision: {
    onControl: (listener) => subscribe(IPC.visionControl, listener),
    reply: (reply) => ipcRenderer.send(IPC.visionReply, reply),
    hands: (hands) => ipcRenderer.send(IPC.visionHands, hands),
    scene: (scene) => ipcRenderer.send(IPC.visionScene, scene),
    attention: (attention) => ipcRenderer.send(IPC.visionAttention, attention),
  },
  float: {
    hit: (inside) => ipcRenderer.send(IPC.floatHit, { inside }),
    drag: (phase, dx, dy) => ipcRenderer.send(IPC.floatDrag, { phase, dx, dy }),
    close: () => ipcRenderer.send(IPC.floatClose),
  },
  onProbe: (listener) => subscribe(IPC.probe, listener),
  overlay: {
    onOpen: (listener) => subscribe(IPC.overlayOpen, listener),
    send: (event) => ipcRenderer.send(IPC.overlayInput, event),
  },
  audio: {
    ready: () => ipcRenderer.send(IPC.audioReady),
    onCommand: (listener) => subscribe(IPC.audioCommand, listener),
    micResult: (result) => ipcRenderer.send(IPC.audioMicResult, result),
    block: (samples) => ipcRenderer.send(IPC.audioBlock, samples),
    playback: (state) => ipcRenderer.send(IPC.audioPlayback, state),
  },
};

contextBridge.exposeInMainWorld('kyora', bridge);

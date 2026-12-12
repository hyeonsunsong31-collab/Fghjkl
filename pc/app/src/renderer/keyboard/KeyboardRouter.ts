// Where the Kyora keyboard types (Hologram/JarvisKeyboard.swift KeyboardRouter): the fields register
// themselves (their text, how to change it, what "send" does), and the keyboard types into the one it
// follows. Korean is composed into syllables by the original HangulComposer in kyora-core.
//
// On the PC the system keyboard is the physical one, which reaches a field on the desktop through the
// input overlay. The Kyora keyboard comes up with ⌨︎, or for every field once the input check's
// "Kyora keyboard: Always" is chosen (then a click on a field shows it instead of the overlay).
import { useSyncExternalStore } from 'react';

export interface KeyboardTarget {
  get(): string;
  set(text: string): void;
  submit(text: string): void;
}

type Layout = 'korean' | 'english' | 'symbols';

interface State {
  visible: boolean;
  targetID: string | null;
  layout: Layout;
  shifted: boolean;
  rows: string[][];
}

/** Fields inside a sheet: the sheet shows the keyboard itself (the HUD's is behind it). */
const SHEET_TARGETS = new Set(['input-check']);
const LAYOUT_KEY = 'JarvisKeyboardLayout';

const targets = new Map<string, KeyboardTarget>();
/** The last letters layout (the original kept it in UserDefaults; outside a page there is none). */
const store: Pick<Storage, 'getItem' | 'setItem'> | null = typeof localStorage === 'undefined' ? null : localStorage;
let letters: Layout = store?.getItem(LAYOUT_KEY) === 'english' ? 'english' : 'korean';
let state: State = { visible: false, targetID: null, layout: letters, shifted: false, rows: [] };
const listeners = new Set<() => void>();
let busy: Promise<unknown> = Promise.resolve();
let mode: 'auto' | 'always' | 'off' = 'auto';

function set(patch: Partial<State>) {
  state = { ...state, ...patch };
  for (const l of listeners) l();
}

async function loadRows() {
  const rows = await window.kyora.keyboard({ op: 'rows', layout: state.layout, shifted: state.shifted }).catch(() => [] as string[][]);
  set({ rows });
}

/** Keys apply one after another (each edit starts from the text the previous one left). */
function edit(change: (text: string) => Promise<string>) {
  const id = state.targetID;
  const target = id ? targets.get(id) : undefined;
  if (!target) return;
  busy = busy.then(async () => {
    const next = await change(target.get()).catch(() => null);
    if (next !== null && next !== undefined) target.set(next);
  });
}

function note(text: string) { console.info(`Kyora keyboard: ${text}`); }

export const KeyboardRouter = {
  get state() { return state; },
  subscribe(l: () => void) { listeners.add(l); return () => { listeners.delete(l); }; },

  /** A field is on screen; `null` when it goes away. */
  register(id: string, target: KeyboardTarget | null) {
    if (target) targets.set(id, target);
    else {
      targets.delete(id);
      if (state.targetID === id) set({ visible: false, targetID: null });
    }
  },

  /** The input check's choice: 'always' shows the keyboard for every field that is clicked. */
  async refreshMode() { mode = await window.kyora.keyboard({ op: 'mode' }).catch(() => mode); return mode; },
  get mode() { return mode; },

  /** A field was clicked: true when the Kyora keyboard takes it (instead of the input overlay). */
  focus(id: string): boolean {
    if (mode !== 'always') { if (state.visible && state.targetID !== id) set({ targetID: id }); return state.visible && state.targetID === id; }
    this.show(id, 'always on');
    return true;
  },

  /** ⌨︎: on or off for this field. */
  toggle(id: string) {
    if (state.visible && state.targetID === id) this.hide();
    else this.show(id, 'the keyboard button');
  },

  show(id: string, reason: string) {
    if (!targets.has(id)) return;
    const wasVisible = state.visible;
    set({ visible: true, targetID: id });
    if (!state.rows.length) void loadRows();
    if (!wasVisible) note(`shown (${reason}) for ${id}`);
  },

  hide() {
    void window.kyora.keyboard({ op: 'end' }).catch(() => {});
    if (state.visible) { set({ visible: false }); note('hidden'); }
  },

  press(key: string) {
    edit((text) => window.kyora.keyboard({ op: 'type', key, text }));
    if (state.shifted && state.layout !== 'symbols') { set({ shifted: false }); void loadRows(); }
  },
  space() { this.press(' '); },
  backspace() { edit((text) => window.kyora.keyboard({ op: 'backspace', text })); },
  paste() { edit((text) => window.kyora.keyboard({ op: 'paste', text })); },

  submit() {
    const id = state.targetID;
    const target = id ? targets.get(id) : undefined;
    if (!target) return;
    busy = busy.then(async () => {
      await window.kyora.keyboard({ op: 'end' }).catch(() => {});
      const text = target.get();
      note(`send (${Array.from(text).length} characters) for ${id}`);
      target.submit(text);
    });
  },

  toggleShift() { set({ shifted: !state.shifted }); void loadRows(); },

  /** 한 ⇄ A */
  toggleLanguage() {
    void window.kyora.keyboard({ op: 'end' }).catch(() => {});
    const korean = state.layout === 'korean' || (state.layout === 'symbols' && letters === 'korean');
    this.setLayout(korean ? 'english' : 'korean');
  },

  /** 123 ⇄ letters */
  toggleSymbols() {
    void window.kyora.keyboard({ op: 'end' }).catch(() => {});
    this.setLayout(state.layout === 'symbols' ? letters : 'symbols');
  },

  setLayout(next: Layout) {
    if (next !== 'symbols') { letters = next; store?.setItem(LAYOUT_KEY, next); }
    set({ layout: next, shifted: false });
    void loadRows();
  },

  /** The keyboard belongs at the bottom of the HUD now (not in a sheet). */
  get visibleOnMainScreen() { return state.visible && !SHEET_TARGETS.has(state.targetID ?? ''); },
  visibleInSheet(id: string) { return state.visible && state.targetID === id; },
};

/** The router's state for a component (re-renders when it changes). */
export function useKeyboard(): State {
  return useSyncExternalStore(KeyboardRouter.subscribe, () => state);
}

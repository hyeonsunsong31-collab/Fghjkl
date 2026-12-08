// The controller's state as the renderers see it: the whole state once, then the changed fields and
// the conversation's changes as they come. Components read it with `useKyora(selector)`; canvases
// read the live values with `live()` on each frame (no re-render).
import { useRef, useSyncExternalStore } from 'react';
import type { ControllerState } from '../shared/types';
import type { MessageOp } from '../shared/ipc';

let state: ControllerState | null = null;
const listeners = new Set<() => void>();

function emit() { for (const l of listeners) l(); }

function subscribe(listener: () => void) {
  listeners.add(listener);
  return () => { listeners.delete(listener); };
}

function applyMessages(s: ControllerState, op: MessageOp): ControllerState {
  switch (op.op) {
    case 'append': return { ...s, messages: [...s.messages, op.message] };
    case 'update': return {
      ...s,
      messages: s.messages.map((m) => (m.id === op.id ? { ...m, text: op.text, isStreaming: op.isStreaming } : m)),
    };
    case 'trim': return { ...s, messages: s.messages.slice(op.count) };
    case 'reset': return { ...s, messages: op.messages };
  }
}

/** Load the state and follow its changes. Resolves once the first state is in. */
export async function connect(): Promise<ControllerState> {
  const pending: ((s: ControllerState) => ControllerState)[] = [];
  // Changes that arrive while the first state is on its way are applied after it.
  window.kyora.onState((patch) => {
    if (!state) { pending.push((s) => ({ ...s, ...patch })); return; }
    state = { ...state, ...patch };
    emit();
  });
  window.kyora.onMessages((op) => {
    if (!state) { pending.push((s) => applyMessages(s, op)); return; }
    state = applyMessages(state, op);
    emit();
  });
  let s = await window.kyora.state();
  for (const f of pending) s = f(s);
  state = s;
  emit();
  return s;
}

/** The current state (after `connect`). */
export function live(): ControllerState { return state!; }

/** A value from the state; the component re-renders when it changes. */
export function useKyora<T>(selector: (s: ControllerState) => T): T {
  return useSyncExternalStore(subscribe, () => selector(state!));
}

function shallowEqual(a: Record<string, unknown>, b: Record<string, unknown>): boolean {
  const ka = Object.keys(a), kb = Object.keys(b);
  if (ka.length !== kb.length) return false;
  for (const k of ka) if (!Object.is(a[k], b[k])) return false;
  return true;
}

/** Several values at once (an object); re-renders only when one of them changes. */
export function useKyoraShallow<T extends Record<string, unknown>>(selector: (s: ControllerState) => T): T {
  const cache = useRef<T | null>(null);
  return useSyncExternalStore(subscribe, () => {
    const next = selector(state!);
    if (cache.current && shallowEqual(cache.current, next)) return cache.current;
    cache.current = next;
    return next;
  });
}

/** Ask the controller to do something (a user action). */
export function act(name: Parameters<typeof window.kyora.act>[0], ...args: unknown[]) {
  return window.kyora.act(name, ...args).catch((e) => console.error(`action ${name} failed`, e));
}

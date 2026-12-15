import { useCallback, useEffect, useRef, useState } from 'react';

/// State kept with `fishpocket.storage`, where the agent can read and change it too:
/// `[value, setValue, ready]`. `read` makes a valid value out of what was saved (null when nothing
/// was). A change made from outside, by the agent, replaces what is on screen. Outside Fish Pocket
/// the page still works; it just keeps nothing.
export function useSaved(key, read) {
  const [state, setState] = useState(() => ({ value: read(null), ready: false, mine: false }));
  const reader = useRef(read);
  reader.current = read;
  const queue = useRef({ busy: false, next: undefined });

  useEffect(() => {
    const storage = window.fishpocket?.storage;
    if (!storage) {
      setState((current) => ({ ...current, ready: true }));
      return undefined;
    }
    let live = true;
    (async () => {
      let value = null;
      try {
        value = await storage.get(key);
      } catch (error) {
        console.error(error);
      }
      if (live) setState({ value: reader.current(value), ready: true, mine: false });
    })();
    const stop = storage.onChange((change) => {
      if (change.key === key) setState({ value: reader.current(change.value), ready: true, mine: false });
    });
    return () => {
      live = false;
      stop();
    };
  }, [key]);

  // One write at a time, of the latest value: quick taps do not pile up writes.
  useEffect(() => {
    const storage = window.fishpocket?.storage;
    if (!state.mine || !storage) return;
    const pending = queue.current;
    pending.next = state.value;
    if (pending.busy) return;
    pending.busy = true;
    (async () => {
      while (pending.next !== undefined) {
        const value = pending.next;
        pending.next = undefined;
        try {
          await storage.set(key, value);
        } catch (error) {
          console.error(error);
        }
      }
      pending.busy = false;
    })();
  }, [state]);

  const setValue = useCallback((next) => {
    setState((current) => ({ value: typeof next === 'function' ? next(current.value) : next, ready: true, mine: true }));
  }, []);
  return [state.value, setValue, state.ready];
}

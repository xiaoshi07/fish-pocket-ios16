import { useCallback, useEffect, useRef, useState } from 'react';

/// Outside Fish Pocket there is no `fishpocket`: the ledger still works, kept in this page's
/// localStorage, so the app can be tried in any browser.
const pageStorage = {
  async get(key) {
    const text = localStorage.getItem(`receipts.${key}`);
    return text == null ? null : JSON.parse(text);
  },
  async set(key, value) {
    localStorage.setItem(`receipts.${key}`, JSON.stringify(value));
  },
  onChange() {
    return () => {};
  },
};

const storage = () => window.fishpocket?.storage || pageStorage;

/// State kept with `fishpocket.storage`, where the agent can read and change it too:
/// `[value, setValue, ready]`. `read` makes a valid value out of what was saved (null when nothing
/// was). A change made from outside, by the agent, replaces what is on screen.
export function useSaved(key, read) {
  const [state, setState] = useState(() => ({ value: read(null), ready: false, mine: false }));
  const reader = useRef(read);
  reader.current = read;
  const queue = useRef({ busy: false, next: undefined });

  useEffect(() => {
    let live = true;
    (async () => {
      let value = null;
      try {
        value = await storage().get(key);
      } catch (error) {
        console.error(error);
      }
      if (live) setState({ value: reader.current(value), ready: true, mine: false });
    })();
    const stop = storage().onChange((change) => {
      if (change.key === key) setState({ value: reader.current(change.value), ready: true, mine: false });
    });
    return () => {
      live = false;
      stop();
    };
  }, [key]);

  // One write at a time, of the latest value.
  useEffect(() => {
    if (!state.mine) return;
    const pending = queue.current;
    pending.next = state.value;
    if (pending.busy) return;
    pending.busy = true;
    (async () => {
      while (pending.next !== undefined) {
        const value = pending.next;
        pending.next = undefined;
        try {
          await storage().set(key, value);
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

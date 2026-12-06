/**
 * Reconnect full-pass gate (v2.7.89) — pure, no Firebase/Electron imports,
 * so the rule is unit-tested here and the engine is a thin applicator.
 *
 * THE WASTE THIS FIXES (proven, not speculative): the realtime child
 * listeners (onChildAdded/onChildChanged/onChildRemoved + the debounced
 * batch queue) resume with deltas on their own when the socket
 * reconnects, so re-running the full pass on every reconnect
 * re-downloads all thirteen collections — a full get() + hashValue over
 * each whole node, including sales — for nothing. On a flapping
 * connection (the OFFLINE badge on the laptop) that storm repeats
 * constantly, which is both the tap lag and a real contributor to the
 * past download-bandwidth overage. Downloads do not grow stored size;
 * this gate saves bandwidth and UI time, nothing else.
 *
 * RULE: the full pass runs on the FIRST connect after the worker
 * starts (fresh launch / first attach after an offline period — the
 * safety net), and NEVER on later reconnects. A connect while auth is
 * terminally blocked does not consume the first pass: the pass is owed
 * until it actually runs. Manual "Sync now" (requestFullSync) is
 * unaffected — it always runs a full pass on demand.
 */
export interface ReconnectState {
  connected: boolean;
  authBlocked: boolean;
}

export function createReconnectFullPassGate(): {
  shouldRunFullPass(state: ReconnectState): boolean;
} {
  let initialFullPassDone = false;
  return {
    shouldRunFullPass({ connected, authBlocked }: ReconnectState): boolean {
      if (!connected || authBlocked) return false;
      if (initialFullPassDone) return false;
      initialFullPassDone = true;
      return true;
    },
  };
}

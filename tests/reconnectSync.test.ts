// Reconnect full-pass gate: the full pass runs once, on the first
// connect after worker start, and never on later reconnects — the
// realtime child listeners resume with deltas on their own. A
// reconnect must therefore issue no full-node get() at all: the gate
// is the sole decider in the connected handler, and runFullSyncPass is
// the only full-get path that handler can reach. Run with: npm test

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createReconnectFullPassGate } from '../src/core/reconnectSync.ts';

test('first connect runs the full pass', () => {
  const gate = createReconnectFullPassGate();
  assert.equal(gate.shouldRunFullPass({ connected: true, authBlocked: false }), true);
});

test('flapping reconnects never run the full pass again', () => {
  const gate = createReconnectFullPassGate();
  assert.equal(gate.shouldRunFullPass({ connected: true, authBlocked: false }), true);
  // Disconnect/reconnect storm: ten more connects, zero passes.
  for (let i = 0; i < 10; i++) {
    assert.equal(gate.shouldRunFullPass({ connected: false, authBlocked: false }), false);
    assert.equal(gate.shouldRunFullPass({ connected: true, authBlocked: false }), false);
  }
});

test('disconnects do not consume the first pass', () => {
  const gate = createReconnectFullPassGate();
  assert.equal(gate.shouldRunFullPass({ connected: false, authBlocked: false }), false);
  assert.equal(gate.shouldRunFullPass({ connected: false, authBlocked: false }), false);
  assert.equal(gate.shouldRunFullPass({ connected: true, authBlocked: false }), true);
  assert.equal(gate.shouldRunFullPass({ connected: true, authBlocked: false }), false);
});

test('auth-blocked connects do not consume the first pass', () => {
  const gate = createReconnectFullPassGate();
  assert.equal(gate.shouldRunFullPass({ connected: true, authBlocked: true }), false);
  assert.equal(gate.shouldRunFullPass({ connected: true, authBlocked: true }), false);
  // Auth resolves, next connect runs the owed first pass exactly once.
  assert.equal(gate.shouldRunFullPass({ connected: true, authBlocked: false }), true);
  assert.equal(gate.shouldRunFullPass({ connected: true, authBlocked: false }), false);
});

test('auth-blocked reconnects after the first pass stay quiet', () => {
  const gate = createReconnectFullPassGate();
  assert.equal(gate.shouldRunFullPass({ connected: true, authBlocked: false }), true);
  assert.equal(gate.shouldRunFullPass({ connected: true, authBlocked: true }), false);
  assert.equal(gate.shouldRunFullPass({ connected: true, authBlocked: false }), false);
});

test('a fresh worker start gets its own first pass', () => {
  const first = createReconnectFullPassGate();
  assert.equal(first.shouldRunFullPass({ connected: true, authBlocked: false }), true);
  const second = createReconnectFullPassGate();
  assert.equal(second.shouldRunFullPass({ connected: true, authBlocked: false }), true);
  assert.equal(first.shouldRunFullPass({ connected: true, authBlocked: false }), false);
  assert.equal(second.shouldRunFullPass({ connected: true, authBlocked: false }), false);
});

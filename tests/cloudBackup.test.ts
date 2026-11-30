// Unit tests for src/core/cloudBackup.ts (the v2.6.12 Drive retention
// rules, extracted so they can run without Electron or network access).
// Run with: npm test  (node --test, no extra dependencies)

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { selectFilesToDelete } from '../src/core/cloudBackup.ts';

const file = (id: string, createdTime: string) => ({ id, name: `mart-pos-${id}.db`, createdTime });

test('keeps the newest N and deletes the rest', () => {
  const files = [
    file('a', '2026-11-28T10:00:00Z'),
    file('b', '2026-11-30T10:00:00Z'),
    file('c', '2026-11-29T10:00:00Z'),
  ];
  assert.deepEqual(selectFilesToDelete(files, 2), ['a']);
  assert.deepEqual(selectFilesToDelete(files, 3), []);
  assert.deepEqual(selectFilesToDelete(files, 0), ['b', 'c', 'a']);
});

test('unparseable dates sort as oldest and are pruned first', () => {
  const files = [file('good', '2026-11-30T10:00:00Z'), file('bad', 'not-a-date')];
  assert.deepEqual(selectFilesToDelete(files, 1), ['bad']);
});

test('empty list and keepCount above length delete nothing', () => {
  assert.deepEqual(selectFilesToDelete([], 30), []);
  assert.deepEqual(selectFilesToDelete([file('a', '2026-11-30T10:00:00Z')], 30), []);
});

test('ties keep the earlier-listed file', () => {
  const files = [file('first', '2026-11-30T10:00:00Z'), file('second', '2026-11-30T10:00:00Z')];
  assert.deepEqual(selectFilesToDelete(files, 1), ['second']);
});

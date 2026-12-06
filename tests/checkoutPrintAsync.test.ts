// Regression tests for the async checkout print (v2.7.93).
// The old checkout handler awaited printReceipt() — the legacy
// OS-driver path spawns a hidden BrowserWindow with a 10-second safety
// timeout, so on a laptop with no printer transport configured every
// sale waited on the print attempt AFTER the sale was already saved.
// Checkout must return as soon as the sale is saved; a failed legacy
// print reports through the 'print-failed' event instead.
// Source assertions follow the noirGraphiteTheme.test.ts precedent:
// main.ts imports Electron, so it cannot be executed under plain node.
// Run with: npm test

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const read = (rel: string) => readFileSync(path.join(root, rel), 'utf8');

const main = read('src/main.ts');
const preload = read('src/preload.ts');
const types = read('src/types.ts');
const app = read('src/App.tsx');
const scanner = read('src/hooks/useScanner.ts');

function checkoutBlock(src: string): string {
  const start = src.indexOf("ipcMain.handle('checkout'");
  assert.ok(start >= 0, 'checkout handler not found in main.ts');
  const end = src.indexOf("ipcMain.handle('add-manual-closing-sale'", start);
  assert.ok(end > start, 'checkout handler end not found');
  return src.slice(start, end);
}

test('checkout never awaits the legacy receipt print', () => {
  const block = checkoutBlock(main);
  assert.ok(!block.includes('await printReceipt'), 'checkout must not await printReceipt');
  assert.ok(block.includes('void printReceipt('), 'legacy print must run in the background');
  assert.ok(block.includes('reportPrintFailed'), 'a failed background print must report via reportPrintFailed');
  assert.ok(main.includes("webContents.send('print-failed'"), "failure must reach the renderer as a 'print-failed' event");
  assert.ok(block.includes('return { success: true, saleId, printFailed }'), 'checkout must still return the sale immediately');
});

test('print-failed channel is wired through preload, types, and the renderer', () => {
  assert.ok(preload.includes('onPrintFailed'), 'preload must expose onPrintFailed');
  assert.ok(preload.includes("ipcRenderer.on('print-failed'"), "preload must listen for 'print-failed'");
  assert.ok(types.includes('onPrintFailed'), 'window.api type must declare onPrintFailed');
  assert.ok(app.includes('window.api.onPrintFailed'), 'App must subscribe to onPrintFailed');
  assert.ok(
    app.includes('is saved, but the receipt did not print. Reprint it from Sales Records.'),
    'the failure toast must keep the exact wording the old synchronous branch used',
  );
});

test('explicit reprint still awaits the print (user asked for a print)', () => {
  const start = main.indexOf("ipcMain.handle('print-receipt'");
  assert.ok(start >= 0, 'print-receipt handler not found');
  const block = main.slice(start, main.indexOf("ipcMain.handle('get-print-queue-status'", start));
  assert.ok(block.includes('await printReceipt'), 'reprint is an explicit print action and must still await it');
});

test('scanner hook no longer logs every keystroke', () => {
  assert.ok(!scanner.includes('[Scanner KeyDown]'), 'per-keystroke debug log must be gone');
});

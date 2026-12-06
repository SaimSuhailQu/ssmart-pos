// Noir Graphite theme regression: the desktop POS screen must read exactly
// like the phone theme — flat graphite, platinum accents, no navy/blue
// stops anywhere on the POS screen. The values below are the approved
// mockup tokens (see .scratch/theme-mockup/desktop-noir-graphite-notes.md).
// Run with: npm test

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const read = (rel: string) => readFileSync(path.join(root, rel), 'utf8');

const css = read('src/index.css');
const tailwind = read('tailwind.config.js');
const app = read('src/App.tsx');
const licenseGate = read('src/components/LicenseGate.tsx');

// Navy / blue-grey stops that used to tint the glass surfaces, table
// headers, scrollbars, and the status-slate scale. None may remain in the
// theme sources or on the POS screen.
const NAVY_STOPS = [
  '15, 23, 42', // slate-900
  '9, 13, 22', // slate-950
  '30, 41, 59', // slate-800
  '18, 24, 38',
  '11, 17, 32',
  '148, 163, 184', // slate-400
  '100, 116, 139', // slate-500
  '#64748b',
  '#94a3b8',
  '#f1f5f9',
  '#f8fafc',
  '#334155',
];

test('no navy/blue stops remain in theme CSS or tailwind config', () => {
  for (const stop of NAVY_STOPS) {
    assert.ok(!css.includes(stop), `index.css still contains navy stop ${stop}`);
    assert.ok(!tailwind.includes(stop), `tailwind.config.js still contains navy stop ${stop}`);
  }
});

test('backdrop is flat graphite with a platinum top aura only', () => {
  assert.ok(css.includes('background-color: #070708;'), 'body must sit on flat #070708');
  assert.ok(
    css.includes('rgba(237, 237, 234, 0.07)'),
    'top aura must be 7% platinum',
  );
  // The old extra glows (second/third radial gradients) are gone: exactly
  // one radial-gradient in the body rule.
  const bodyRule = css.slice(css.indexOf('body {'), css.indexOf('}', css.indexOf('body {')));
  assert.equal(
    (bodyRule.match(/radial-gradient/g) || []).length,
    1,
    'body must have exactly one radial gradient (top aura only)',
  );
});

test('checkout card and glass surfaces use graphite gradients', () => {
  assert.ok(css.includes('#17171A'), 'hero gradient start #17171A must be present');
  assert.ok(css.includes('#101012'), 'hero gradient end #101012 must be present');
  assert.ok(
    css.includes('rgba(237, 237, 234, 0.13)'),
    'platinum 13% border must be present',
  );
  assert.ok(css.includes('rgba(27, 27, 30,'), 'elevated graphite rgb(27,27,30) (#1B1B1E) must be present');
});

test('table header, scrollbar, and body text use graphite tokens', () => {
  assert.ok(css.includes('background: #141416;'), 'table header must sit on #141416');
  assert.ok(css.includes('rgba(237, 237, 234, 0.2)'), 'scrollbar must use platinum');
  assert.ok(css.includes('text-content-primary'), 'body text must be content-primary');
  assert.ok(!css.includes('text-slate-100'), 'body must not use slate-100');
});

test('checkout button uses the phone primary-button decoration', () => {
  assert.ok(css.includes('.btn-checkout-platinum'), 'checkout utility class must exist');
  assert.ok(css.includes('#D9D9DC'), 'platinum gradient end #D9D9DC must be present');
  assert.ok(css.includes('border-radius: 10px;'), 'checkout button radius must be 10px');
  assert.ok(app.includes('btn-checkout-platinum'), 'App.tsx must apply the checkout class');
  assert.ok(!app.includes('bg-brand-200 text-canvas shadow-sm'), 'no solid platinum active fill may remain on POS buttons');
});

test('nav items use the platinum wash, inactive items stay muted', () => {
  assert.ok(css.includes('.nav-item-active'), 'nav active utility class must exist');
  assert.ok(
    css.includes('rgba(237, 237, 234, 0.08)'),
    'active nav wash must be 8% platinum',
  );
  assert.ok(app.includes('nav-item-active'), 'App.tsx must apply the nav active class');
  assert.ok(!app.includes('bg-violet-600'), 'no violet active state may remain on the navbar');
  assert.ok(
    app.includes("text-content-muted hover:text-white hover:bg-canvas-card/60'"),
    'inactive nav items must use muted #8E8E93 text',
  );
});

test('status-slate scale is neutral graphite', () => {
  assert.ok(tailwind.includes("DEFAULT: '#8E8E93'"), 'slate DEFAULT must be #8E8E93');
  assert.ok(tailwind.includes("light: '#D8D8D6'"), 'slate light must be #D8D8D6');
  assert.ok(tailwind.includes("dark: '#3F3F46'"), 'slate dark must be #3F3F46');
});

test('drive-backup warning reads amber, pill surfaces read graphite', () => {
  assert.ok(
    app.includes("!cloudBackup.configured ? 'text-status-amber'"),
    'unconfigured drive backup text must be amber',
  );
  assert.ok(
    licenseGate.includes('bg-[#151517]/95'),
    'license pill must sit on #151517',
  );
  assert.ok(
    licenseGate.includes('border-[rgba(255,255,255,0.14)]'),
    'license pill must use the white-14% border',
  );
  assert.ok(
    licenseGate.includes('text-status-emerald'),
    'Master Access text must stay green',
  );
});

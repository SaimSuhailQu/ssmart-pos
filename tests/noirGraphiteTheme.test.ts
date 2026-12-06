// Noir Graphite theme regression: the desktop POS screen must read exactly
// like the phone theme — flat graphite, platinum accents, no navy/blue
// stops anywhere on the POS screen. The values below are the approved
// mockup tokens (see .scratch/theme-mockup/desktop-noir-graphite-notes.md).
// Run with: npm test

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, readFileSync, statSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const read = (rel: string) => readFileSync(path.join(root, rel), 'utf8');

const css = read('src/index.css');
const tailwind = read('tailwind.config.js');
const app = read('src/App.tsx');
const licenseGate = read('src/components/LicenseGate.tsx');
const indexHtml = read('index.html');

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

// ---------------------------------------------------------------------------
// v2.7.92 — one pill clear of the nav, Inter same as mobile, phone icons,
// merged POS Terminal / Sales Records pill.
// ---------------------------------------------------------------------------

test('status pill has a reserved band below the nav and cannot cover labels', () => {
  // The spacer lives in flow inside renderNavbar, after </nav>.
  const navClose = app.indexOf('</nav>');
  const spacer = app.indexOf('pill-clearance', navClose);
  assert.ok(navClose !== -1, 'App.tsx must close the nav element');
  assert.ok(spacer !== -1 && spacer > navClose, 'pill-clearance spacer must follow </nav> in renderNavbar');
  assert.ok(
    app.indexOf('pill-clearance', navClose) < app.indexOf('{/* Backups dialog', navClose),
    'spacer must sit between </nav> and the dialogs, still inside renderNavbar',
  );
  assert.ok(css.includes('.pill-clearance'), 'index.css must define .pill-clearance');
  assert.ok(css.includes('height: 3rem;'), 'pill clearance must be 3rem (h-12: pill ~28px + 12px offset, with daylight to spare)');
  // The pill itself is still fixed at bottom-3 in LicenseGate.
  assert.ok(licenseGate.includes('fixed bottom-3'), 'license pill must stay fixed bottom-3');
});

test('Inter is the primary font and is bundled, not just named', () => {
  // Bundled variable font file must exist and be non-trivial.
  const fontPath = path.join(root, 'src/assets/fonts/inter/inter-variable.woff2');
  assert.ok(existsSync(fontPath), 'bundled Inter variable font must exist');
  assert.ok(statSync(fontPath).size > 10000, 'bundled Inter font must be a real woff2 file');
  assert.ok(css.includes("@font-face"), 'index.css must declare @font-face for Inter');
  assert.ok(css.includes('inter-variable.woff2'), '@font-face must point at the bundled file');
  assert.ok(css.includes('font-weight: 100 900;'), 'variable font must declare its weight axis');
  // Inter-first stacks everywhere; Outfit/Playfair must be gone from the
  // stacks and no webfont link may remain.
  assert.ok(tailwind.includes("sans: ['Inter'"), 'tailwind sans must start with Inter');
  assert.ok(tailwind.includes("display: ['Inter'"), 'tailwind display must start with Inter');
  assert.ok(!tailwind.includes("'Outfit'"), 'tailwind must not list Outfit in any font stack');
  assert.ok(!tailwind.includes('Playfair'), 'tailwind must not reference Playfair Display');
  assert.ok(css.includes("font-family: 'Inter'"), '.font-outfit must resolve Inter-first');
  assert.ok(!indexHtml.includes('fonts.googleapis.com'), 'index.html must not load webfonts');
  assert.ok(!indexHtml.includes('Playfair'), 'index.html must not reference Playfair Display');
});

test('nav and pill icons mirror the phone icons', () => {
  // Phone sources (v2 notes mapping table): dock cart_fill / book_fill /
  // cube_box_fill / money_dollar_circle_fill, metric-card doc_text_fill /
  // chart_bar_fill, daily_cash_screen calendar, login-screen lock.
  const pairs: Array<[string, string, string]> = [
    ['<ShoppingCart size={15} /> POS Terminal', 'ShoppingCart', 'POS Terminal'],
    ['<ReceiptText size={15} /> Sales Records', 'ReceiptText', 'Sales Records'],
    ['<Grid2x2 size={15} /> Inventory', 'Grid2x2', 'Inventory'],
    ['<Book size={15} /> Customers & Khata', 'Book', 'Customers & Khata'],
    ['<Box size={15} /> Vendors & POs', 'Box', 'Vendors & POs'],
    ['<CircleDollarSign size={15} /> Expenses', 'CircleDollarSign', 'Expenses'],
    ['<Calendar size={15} /> Daily Cash', 'Calendar', 'Daily Cash'],
    ['<SquareMenu size={15} /> Daily Records', 'SquareMenu', 'Daily Records'],
    ['<Lock size={14} /> Lock', 'Lock', 'Lock button'],
  ];
  for (const [snippet, icon, label] of pairs) {
    assert.ok(app.includes(snippet), `${label} must use the ${icon} icon`);
  }
  // No-equivalent flags from the v2 notes: Barcode Printer keeps its
  // desktop glyph, Drive backup keeps its cloud, Financials keeps bars.
  assert.ok(app.includes('<Printer size={15} /> Barcode Printer'), 'Barcode Printer glyph is retained (no phone equivalent)');
  assert.ok(app.includes('<BarChart3 size={15} /> Financials'), 'Financials keeps its bar glyph');
  assert.ok(app.includes('<Cloud size={13}'), 'Drive backup keeps its cloud glyph (no phone equivalent)');
  // Old nav glyphs must be gone from the navbar (LayoutGrid survives only
  // on the Catalog toggler).
  for (const gone of ['<PackageOpen', '<Users size', '<Truck size', '<Wallet size', '<ClipboardList', '<DollarSign size', '<Shield size']) {
    assert.ok(!app.includes(gone), `old nav icon ${gone} must not remain`);
  }
  assert.ok(app.includes("<LayoutGrid size={15} /> {isCatalogOpen ? 'Close Catalog'"), 'LayoutGrid must survive only on the Catalog toggler');
});

test('POS Terminal and Sales Records share one pill container', () => {
  assert.ok(css.includes('.nav-pill-group'), 'index.css must define .nav-pill-group');
  assert.ok(css.includes('border-radius: 9999px;'), 'pill group must be fully rounded');
  assert.ok(css.includes('background: rgba(21, 21, 23, 0.95);'), 'pill group must use the #151517 status-pill surface');
  const groupAt = app.indexOf('nav-pill-group');
  const posAt = app.indexOf('POS Terminal', groupAt);
  const salesAt = app.indexOf('Sales Records', groupAt);
  assert.ok(groupAt !== -1 && posAt > groupAt && salesAt > posAt, 'both items must sit inside the pill group');
  // Both keep their own view actions and active states.
  assert.ok(app.includes("posActions.setView('POS')"), 'POS Terminal must keep its own action');
  assert.ok(app.includes("posActions.setView('SALES_RECORD')"), 'Sales Records must keep its own action');
  const groupSlice = app.slice(groupAt, app.indexOf('</div>', salesAt));
  assert.equal((groupSlice.match(/nav-item-active/g) || []).length, 2, 'both pill segments must keep their own active state');
});

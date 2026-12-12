// Build 3 (templates + starters) screenshots, 2026-12-12. Usage:
//   node capture.mjs before|after
// Needs the server from ./.codex/start_server.sh and docs/ux-review-2026-11/mockup/seed.rb.
// Same page, same data, 1440 wide, deviceScaleFactor 2. Element shots after scrolling into
// view (a full-page shot leaves the report's iframe blank).
import { createRequire } from 'node:module';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const require = createRequire('/opt/node-tools/node_modules/');
const { chromium } = require('playwright');
const HERE = path.dirname(fileURLToPath(import.meta.url));
const phase = process.argv[2] || 'after';
const BASE = process.env.RMP_URL || 'http://127.0.0.1:3000';
const PASSWORD = process.env.RMP_ADMIN_PASSWORD || 'Redmine7Test!';
const P = '/projects/e2e-project/reporter/templates';

const browser = await chromium.launch({ args: ['--no-sandbox'] });
const context = await browser.newContext({ viewport: { width: Number(process.env.VW || 1440), height: 900 }, deviceScaleFactor: 2, locale: 'en-GB', timezoneId: 'Europe/Brussels' });
const page = await context.newPage();
page.on('pageerror', (e) => console.log('PAGE ERROR', e.message));
await page.goto(`${BASE}/login`);
await page.fill('#username', 'manager');
await page.fill('#password', PASSWORD);
await page.click('#login-submit');
await page.waitForLoadState('networkidle');

const out = (n) => path.join(HERE, `${n}-${phase}.png`);
async function shot(name, selector) {
  if (selector) {
    const el = page.locator(selector).first();
    await el.scrollIntoViewIfNeeded();
    await el.screenshot({ path: out(name) });
  } else {
    await page.screenshot({ path: out(name), fullPage: true });
  }
  console.log('wrote', out(name));
}
async function go(p) { await page.goto(BASE + p); await page.waitForLoadState('networkidle'); }

// item 8: the New report template page, as it opens
await go(`${P}/new`);
await shot('8-new-page');
// item 8: with a starter applied: editor, Visible, lint
await go(`${P}/new?starter=chart-report`);
await shot('8-new-with-starter');
console.log('page height', await page.evaluate(() => document.documentElement.scrollHeight));
await shot('8-editor-and-visible', '#reporter-template-form');
// item 8: the chart helper
if (phase === 'before') {
  await shot('8-chart-form', '#reporter-chart-form');
} else {
  await page.click('#reporter-chart-open');
  await page.waitForSelector('.ui-dialog #reporter-chart-form', { state: 'visible' });
  await shot('8-chart-form', '.ui-dialog.modal');
  await page.click('.ui-dialog.modal .ui-dialog-titlebar-close');
}
// items 6 and 7: the chart-report starter rendered (the editor's own Preview)
for (const [id, name] of [['chart-report', '7-chart-report'], ['aggregate-report', '6-aggregate-report'], ['spent-time-report', '6-spent-time-report'], ['version-status', '6-version-status']]) {
  await go(`${P}/new?starter=${id}`);
  await page.click('input[name=preview]');
  await page.waitForLoadState('networkidle');
  await page.waitForTimeout(2500);
  const frame = page.locator('iframe.reporter-report-frame').first();
  if (await frame.count()) {
    await shot(name, 'iframe.reporter-report-frame');
  } else {
    console.log('no report frame for', id);
    await shot(name);
  }
}
await browser.close();

// Build H1 (per-user state for report blocks): GUI checkpoint, synthetic data only.
//
//   ./.codex/start_server.sh
//   (cd redmine && RAILS_ENV=production bundle exec rails runner ../docs/ux-review-2026-11/mockup/seed.rb)
//   (cd redmine && RAILS_ENV=production bundle exec rails runner ../docs/template-support-2026-12/h1-user-state/seed-h1.rb)
//   node docs/template-support-2026-12/h1-user-state/capture.mjs
//
// 1440 wide, deviceScaleFactor 2, element shots after scrolling into view (a full-page shot
// leaves a sandboxed srcdoc frame blank, HANDOVER §2). No CSP bypass and no injected CSS.
// Writes the PNGs and console.txt next to this file.
import { createRequire } from 'node:module';
import { execSync } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

function loadPlaywright() {
  const roots = [process.cwd() + '/', '/opt/node-tools/node_modules/', '/usr/local/lib/node_modules/', '/usr/lib/node_modules/'];
  try { roots.push(execSync('npm root -g', { stdio: ['ignore', 'pipe', 'ignore'] }).toString().trim() + '/'); } catch { /* no npm */ }
  for (const r of roots) { try { return createRequire(r)('playwright'); } catch { /* next */ } }
  throw new Error('Playwright not found');
}

const HERE = path.dirname(fileURLToPath(import.meta.url));
const BASE = process.env.RMP_URL || 'http://127.0.0.1:3000';
const PASSWORD = process.env.RMP_USER_PASSWORD || process.env.RMP_ADMIN_PASSWORD || 'Redmine7Test!';
const P = '/projects/e2e-project/reporter';
const WIDGET = 'iframe.reporter-report-frame';
const BLOCK = '#reporter-block-report_by_issues';
const log = [];

const { chromium } = loadPlaywright();
const browser = await chromium.launch();
const context = await browser.newContext({ viewport: { width: 1440, height: 1000 }, deviceScaleFactor: 2,
                                           locale: 'en-GB', timezoneId: 'Europe/Brussels' });

async function login(page) {
  await page.goto(`${BASE}/login`);
  await page.fill('#username', 'manager');
  await page.fill('#password', PASSWORD);
  await Promise.all([page.waitForNavigation(), page.click('#login-submit')]);
}

function watch(page) {
  page.on('console', (m) => log.push(`[console.${m.type()}] ${m.text()}`));
  page.on('request', (r) => { if (r.url().includes('user_state')) { log.push(`[request] ${r.method()} ${r.url().replace(BASE, '')}`); } });
  page.on('response', (r) => { if (r.url().includes('user_state')) { log.push(`[response] ${r.status()} ${r.url().replace(BASE, '')}`); } });
}

async function starredTab(page) {
  await page.goto(`${BASE}${P}`);
  const href = await page.locator('#content .tabs a[href*="reporter?tab="]', { hasText: 'Starred' }).first().getAttribute('href');
  await page.goto(`${BASE}${href}`);
  await page.waitForLoadState('load');
  await page.waitForTimeout(1500);
}

async function shot(page, selector, name) {
  const el = page.locator(selector).first();
  await el.scrollIntoViewIfNeeded();
  await page.mouse.move(0, 0);
  await page.waitForTimeout(500);
  const file = path.join(HERE, `${name}.png`);
  await el.screenshot({ path: file });
  console.log(file);
}

const page = await context.newPage();
watch(page);
await login(page);

// Start from nothing, so the run is repeatable.
await starredTab(page);
const reset = page.locator('.reporter-user-state-reset a');
if (await reset.count()) {
  page.once('dialog', (d) => d.accept());
  await Promise.all([page.waitForNavigation(), reset.click()]);
  await page.waitForTimeout(1500);
}

// 1. three rows starred
const frame = page.frameLocator(WIDGET);
for (const n of [3, 5, 6]) {
  await frame.locator(`#demo-rows tr:nth-child(${n}) .demo-star`).click();
  await page.waitForTimeout(400);
}
await page.waitForTimeout(800);
await shot(page, BLOCK, '01-starred');

// 2. after a reload, the stars are kept (and the reset link appears)
log.push('--- reload ---');
await page.reload();
await page.waitForLoadState('load');
await page.waitForTimeout(2000);
log.push(`[note after reload] ${await frame.locator('#demo-note').textContent()}`);
await shot(page, BLOCK, '02-after-reload');

// 3. the reset link, then what reset does
await shot(page, '.reporter-user-state-reset', '03-reset-link');
page.once('dialog', (d) => { log.push(`[confirm] ${d.message()}`); d.accept(); });
await Promise.all([page.waitForNavigation(), page.locator('.reporter-user-state-reset a').click()]);
await page.waitForTimeout(2000);
log.push(`[flash] ${await page.locator('#flash_notice').textContent().catch(() => '(none)')}`);
await shot(page, '#content', '03b-after-reset');

// 4. the same template in the editor's preview: no state, said so by the template
log.push('--- preview ---');
await page.goto(`${BASE}${P}/templates`);
const link = page.locator('a', { hasText: 'Starred issues demo' }).first();
await link.click();
await page.waitForLoadState('load');
const edit = page.locator('a[href$="/edit"]').first();
await edit.click();
await page.waitForLoadState('load');
await Promise.all([page.waitForNavigation(), page.locator('input[type=submit][formaction*="preview"], button[formaction*="preview"]').first().click()]);
await page.waitForTimeout(2500);
log.push(`[preview note] ${await page.frameLocator(WIDGET).locator('#demo-note').textContent()}`);
await shot(page, WIDGET, '04-preview-unavailable');

fs.writeFileSync(path.join(HERE, 'console.txt'), log.join('\n') + '\n');
await browser.close();

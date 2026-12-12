// Build A (links out of the report frame): before/after evidence, synthetic data only.
//
//   ./.codex/start_server.sh
//   (cd redmine && RAILS_ENV=production bundle exec rails runner ../docs/ux-review-2026-11/mockup/seed.rb)
//   (cd redmine && RAILS_ENV=production bundle exec rails runner ../docs/template-support-2026-12/a-links/seed-links.rb)
//   node docs/template-support-2026-12/a-links/capture.mjs before   # or: after
//
// 1440 wide, deviceScaleFactor 2, element shots after scrolling into view (a full-page shot
// leaves a sandboxed srcdoc frame blank, HANDOVER §2). No CSP bypass and no injected CSS.
// Writes <name>-<stage>.png and console-<stage>.txt next to this file.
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
const STAGE = process.argv[2] || 'before';
const P = '/projects/e2e-project/reporter';
const log = [];

const { chromium } = loadPlaywright();
const browser = await chromium.launch();
const context = await browser.newContext({ viewport: { width: 1440, height: 1000 }, deviceScaleFactor: 2,
                                           locale: 'en-GB', timezoneId: 'Europe/Brussels' });
context.on('page', (p) => log.push(`[new tab] ${p.url()}`));

async function login(page) {
  await page.goto(`${BASE}/login`);
  await page.fill('#username', 'manager');
  await page.fill('#password', PASSWORD);
  await Promise.all([page.waitForNavigation(), page.click('#login-submit')]);
}

function watch(page, label) {
  page.on('console', (m) => log.push(`[${label} console.${m.type()}] ${m.text()}`));
  page.on('framenavigated', (f) => log.push(`[${label} navigated${f === page.mainFrame() ? ' TOP' : ' frame'}] ${f.url()}`));
}

async function linksTab(page) {
  await page.goto(`${BASE}${P}`);
  const href = await page.locator('#content .tabs a[href*="reporter?tab="]', { hasText: 'Links' }).first().getAttribute('href');
  await page.goto(`${BASE}${href}`);
  await page.waitForLoadState('load');
  await page.waitForTimeout(1500);
}

async function shot(page, selector, name) {
  const el = page.locator(selector).first();
  if (await el.count() === 0) { log.push(`skip ${name}: ${selector} not on the page`); return; }
  await el.scrollIntoViewIfNeeded();
  await page.mouse.move(0, 0);
  await page.waitForTimeout(500);
  const file = path.join(HERE, `${name}-${STAGE}.png`);
  await el.screenshot({ path: file });
  console.log(file);
}

const WIDGET = 'iframe.reporter-report-frame';
const BLOCK = '#reporter-block-report_by_issues';

function frameOf(page) {
  return page.frames().find((f) => f !== page.mainFrame() && f.url() === 'about:srcdoc');
}

const page = await context.newPage();
watch(page, 'dashboard');
await login(page);
await linksTab(page);
await shot(page, BLOCK, 'widget');

// 1. a table link: the status link in the first row of the table.
log.push('--- click: table link (first status) ---');
await page.frameLocator(WIDGET).locator('table.list a').first().click();
await page.waitForTimeout(2000);
if (STAGE === 'before') {
  await shot(page, BLOCK, 'table-link-click');
} else {
  await shot(page, '#content', 'table-link-target');
}

// 2. a chart drill click on the first bar.
await linksTab(page);
log.push('--- click: chart bar ---');
const frame = frameOf(page);
const point = await frame.evaluate(() => {
  const canvas = document.querySelector('canvas');
  const chart = window.Chart && window.Chart.getChart(canvas);
  const bar = chart.getDatasetMeta(0).data[0];
  const box = canvas.getBoundingClientRect();
  return { x: box.left + bar.x, y: box.top + (bar.y + bar.base) / 2 };
});
const frameBox = await page.locator(WIDGET).first().boundingBox();
const opened = context.waitForEvent('page', { timeout: 4000 }).catch(() => null);
await page.mouse.click(frameBox.x + point.x, frameBox.y + point.y);
const tab = await opened;
await page.waitForTimeout(1500);
if (tab) {
  await tab.waitForLoadState('load');
  log.push(`[chart drill opened] ${tab.url()}`);
  await shot(tab, '#content', 'chart-drill-target');
  await tab.close();
} else {
  log.push('[chart drill opened] nothing');
  await shot(page, BLOCK, 'chart-drill-click');
}

if (STAGE === 'after') {
  // 3. the dialog
  await linksTab(page);
  log.push('--- click: dialog button ---');
  await page.frameLocator(WIDGET).locator('#demo-dialog').click();
  await page.waitForSelector('.ui-dialog iframe', { timeout: 5000 });
  await page.waitForTimeout(2500);
  await page.screenshot({ path: path.join(HERE, `dialog-${STAGE}.png`) });
  console.log('dialog');
  await page.keyboard.press('Escape');
  await page.waitForTimeout(800);
  log.push(`[dialog open after Escape] ${await page.locator('.ui-dialog:visible').count()}`);
  log.push(`[frame state] ${await page.frameLocator(WIDGET).locator('#demo-state').textContent()}`);

  // 4. a refused outside link
  log.push('--- click: outside link ---');
  await page.frameLocator(WIDGET).locator('a', { hasText: 'An outside site' }).click();
  await page.waitForTimeout(1000);
  await shot(page, BLOCK, 'refused');

  // 5. refresh
  log.push('--- click: refresh ---');
  await page.frameLocator(WIDGET).locator('#demo-refresh').click();
  await page.waitForTimeout(3000);
  log.push(`[after refresh, top url] ${page.url()}`);
}

fs.writeFileSync(path.join(HERE, `console-${STAGE}.txt`), log.join('\n') + '\n');
console.log(log.join('\n'));
await browser.close();

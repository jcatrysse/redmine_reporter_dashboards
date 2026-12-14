// Build H3 (Redmine's own issue context menu on a right-click in a report): evidence shots,
// synthetic data only.
//
//   ./.codex/start_server.sh
//   (cd redmine && RAILS_ENV=production bundle exec rails runner ../docs/ux-review-2026-11/mockup/seed.rb)
//   (cd redmine && RAILS_ENV=production bundle exec rails runner ../docs/template-support-2026-12/h3-context-menu/seed-context-menu.rb)
//   node docs/template-support-2026-12/h3-context-menu/capture.mjs
//
// 1440 wide, deviceScaleFactor 2, viewport shots (an element shot would not include the menu,
// which is outside the frame). No CSP bypass and no injected CSS. Writes NN-name.png and
// console.txt next to this file.
import { createRequire } from 'node:module';
import { execSync } from 'node:child_process';
import path from 'node:path';
import fs from 'node:fs';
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
const log = [];
const { chromium } = loadPlaywright();
const browser = await chromium.launch();

async function session(login, viewport = { width: 1440, height: 900 }) {
  const context = await browser.newContext({ viewport, deviceScaleFactor: 2, locale: 'en-GB', timezoneId: 'Europe/Brussels' });
  const page = await context.newPage();
  page.on('console', (m) => log.push(`[${login} console.${m.type()}] ${m.text()}`));
  await page.goto(`${BASE}/login`);
  await page.fill('#username', login);
  await page.fill('#password', PASSWORD);
  await Promise.all([page.waitForNavigation(), page.click('#login-submit')]);
  return page;
}

const frameOf = (page) => page.frames().find((f) => f !== page.mainFrame() && f.url() === 'about:srcdoc');

async function settle(page) {
  await page.waitForLoadState('load');
  await page.waitForTimeout(1500);
}

// Select two rows in the frame (click, then ctrl-click) and right-click the second.
async function selectTwoAndRightClick(page, { first = 1, second = 3, at } = {}) {
  const frame = frameOf(page);
  const rows = frame.locator('tr[data-issue-id]');
  await rows.nth(first).click();
  await rows.nth(second).click({ modifiers: ['Control'] });
  await rows.nth(second).click({ button: 'right', position: at });
  await page.waitForTimeout(1200);
}

async function shot(page, name) {
  const file = path.join(HERE, `${name}.png`);
  await page.screenshot({ path: file });
  console.log(file);
}

async function projectTab(page) {
  await page.goto(`${BASE}/projects/e2e-project/reporter`);
  const href = await page.locator('#content .tabs a[href*="reporter?tab="]', { hasText: 'Context menu' }).first().getAttribute('href');
  await page.goto(`${BASE}${href}`);
  await settle(page);
}

// 1. My page, manager.
{
  const page = await session('manager');
  await page.goto(`${BASE}/my/page`);
  await settle(page);
  await selectTwoAndRightClick(page);
  await shot(page, '01-my-page');

  // 2. The project page.
  await projectTab(page);
  await selectTwoAndRightClick(page);
  await shot(page, '02-project-page');

  // 3. Near the right and bottom edge: a short window, the frame scrolled to the bottom.
  const small = await session('manager', { width: 1100, height: 520 });
  await projectTab(small);
  const frame = frameOf(small);
  const rows = frame.locator('tr[data-issue-id]');
  await rows.nth(2).click();
  await rows.nth(4).click({ modifiers: ['Control'] });
  await rows.nth(4).scrollIntoViewIfNeeded();
  await small.evaluate(() => window.scrollBy(0, 200));
  await small.waitForTimeout(300);
  const at = await rows.nth(4).boundingBox();
  await rows.nth(4).click({ button: 'right', position: { x: Math.max(10, at.width - 12), y: Math.min(at.height - 2, 14) } });
  await small.waitForTimeout(1200);
  await shot(small, '03-edge-flipped');
}

// 4. A reader without edit rights: core's reduced menu.
{
  const page = await session('viewer');
  await projectTab(page);
  await selectTwoAndRightClick(page);
  await shot(page, '04-reduced-menu-viewer');
}

// 5. A surface that cannot show it (the template's own page): the report's fallback is shown.
{
  const page = await session('manager');
  await page.goto(`${BASE}/projects/e2e-project/reporter/templates`);
  const link = page.locator('a', { hasText: 'Context menu demo' }).first();
  await link.click();
  await settle(page);
  await selectTwoAndRightClick(page);
  await page.waitForTimeout(800);
  await shot(page, '05-no-menu-fallback');
}

fs.writeFileSync(path.join(HERE, 'console.txt'), log.join('\n') + '\n');
await browser.close();

// UX build 2 (report widget): before/after screenshots of the same pages, same data.
//
//   ./.codex/start_server.sh
//   (cd redmine && RAILS_ENV=production bundle exec rails runner ../docs/ux-review-2026-11/mockup/seed.rb)
//   node docs/ux-review-2026-11/build/2-widget/capture.mjs before   # or: after
//
// 1440 wide, deviceScaleFactor 2. Element shots after scrolling the element into view: a
// full-page shot leaves a sandboxed srcdoc iframe blank (HANDOVER §2). No CSP bypass, no
// injected CSS: this is the page exactly as the plugin serves it.
import { createRequire } from 'node:module';
import { execSync } from 'node:child_process';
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

const { chromium } = loadPlaywright();
const browser = await chromium.launch();

async function session(login) {
  const context = await browser.newContext({ viewport: { width: 1440, height: 1000 }, deviceScaleFactor: 2,
                                             locale: 'en-GB', timezoneId: 'Europe/Brussels' });
  const page = await context.newPage();
  await page.goto(`${BASE}/login`);
  await page.fill('#username', login);
  await page.fill('#password', PASSWORD);
  await Promise.all([page.waitForNavigation(), page.click('#login-submit')]);
  return page;
}

async function tab(page, title) {
  await page.goto(`${BASE}${P}`);
  const href = await page.locator('#content .tabs a[href*="reporter?tab="]', { hasText: title }).first().getAttribute('href');
  await page.goto(`${BASE}${href}`);
  await page.waitForLoadState('load');
  await page.waitForTimeout(1500); // the frames post their height, charts draw
}

async function shot(page, selector, name) {
  const el = page.locator(selector).first();
  if (await el.count() === 0) { console.log(`skip ${name}: ${selector} not on the page`); return; }
  await el.scrollIntoViewIfNeeded();
  await page.waitForTimeout(400);
  const file = path.join(HERE, `${name}-${STAGE}.png`);
  await el.screenshot({ path: file });
  console.log(file);
}

const manager = await session('manager');
await tab(manager, 'Overview');
await shot(manager, '#reporter-block-report_by_issues', 'report');
await shot(manager, '#reporter-block-report_by_issues__1', 'unconfigured-editor');
if (STAGE === 'after') {
  // The Options toggle loads the form on click.
  const toggle = manager.locator('#reporter-block-report_by_issues__1 a.icon-settings').first();
  if (await toggle.count()) {
    await toggle.click();
    await manager.waitForSelector('#report_by_issues__1-settings form', { timeout: 5000 });
    await shot(manager, '#reporter-block-report_by_issues__1', 'unconfigured-editor-options');
  }
}
await tab(manager, 'Charts');
await shot(manager, '#reporter-block-report_by_issues', 'charts');
await shot(manager, '#reporter-block-report_by_spent_time', 'degraded');

// The template page (item 8 note: follows 2b).
await manager.goto(`${BASE}/projects/e2e-project/reporter/templates`);
const show = await manager.locator('a', { hasText: 'Status charts' }).first().getAttribute('href');
await manager.goto(`${BASE}${show}`);
await manager.waitForTimeout(1500);
await shot(manager, '#content', 'template-show');

const viewer = await session('viewer');
await tab(viewer, 'Overview');
await shot(viewer, '#reporter-block-report_by_issues__1', 'unconfigured-reader');
await tab(viewer, 'Charts');
await shot(viewer, '#reporter-block-report_by_spent_time', 'time-reader');

await browser.close();

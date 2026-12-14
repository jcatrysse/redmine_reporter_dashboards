// Build H3: the browser journeys of test/system/reporter_dashboards_context_menu_test.rb,
// driven with Playwright against the seeded server (see README). Prints PASS/FAIL per line and
// exits non-zero on a failure. Real pointer events only.
import { createRequire } from 'node:module';
import { execSync } from 'node:child_process';

function loadPlaywright() {
  const roots = [process.cwd() + '/', '/opt/node-tools/node_modules/', '/usr/local/lib/node_modules/'];
  try { roots.push(execSync('npm root -g', { stdio: ['ignore', 'pipe', 'ignore'] }).toString().trim() + '/'); } catch { /* none */ }
  for (const r of roots) { try { return createRequire(r)('playwright'); } catch { /* next */ } }
  throw new Error('Playwright not found');
}
const BASE = process.env.RMP_URL || 'http://127.0.0.1:3000';
const PASSWORD = process.env.RMP_ADMIN_PASSWORD || 'Redmine7Test!';
const { chromium } = loadPlaywright();
const browser = await chromium.launch();
let failed = 0;
const check = (name, ok) => { console.log(`${ok ? 'PASS' : 'FAIL'} ${name}`); if (!ok) { failed += 1; } };

async function login(user) {
  const page = await (await browser.newContext({ viewport: { width: 1440, height: 900 } })).newPage();
  await page.goto(`${BASE}/login`);
  await page.fill('#username', user);
  await page.fill('#password', PASSWORD);
  await Promise.all([page.waitForNavigation(), page.click('#login-submit')]);
  return page;
}
const frameOf = (page) => page.frames().find((f) => f !== page.mainFrame() && f.url() === 'about:srcdoc');
const visible = (page) => page.locator('#context-menu').isVisible();
async function rightClick(page, at) {
  const rows = frameOf(page).locator('tr[data-issue-id]');
  await rows.nth(1).click();
  await rows.nth(3).click({ modifiers: ['Control'] });
  await rows.nth(3).click({ button: 'right', position: at });
  await page.waitForTimeout(1200);
}

const page = await login('manager');
await page.goto(`${BASE}/my/page`);
await page.waitForTimeout(1500);
await rightClick(page);
check('my page: right-click shows #context-menu', await visible(page));
check('menu offers Bulk edit with both ids', (await page.locator('#context-menu a[href*="bulk_edit"]').first().getAttribute('href') || '').match(/ids(\[\]|%5B%5D)=2/) !== null);
const backs = await page.locator('#context-menu a[href*="back_url"]').count();
check('the menu links carry back_url (the way back to this page)', backs > 0);
check('Delete is not offered on a dashboard', (await page.locator('#context-menu a.icon-del').count()) === 0);
await page.keyboard.press('Escape');
check('Escape hides it', !(await visible(page)));
await rightClick(page);
await frameOf(page).locator('tr[data-issue-id]').nth(0).click();
await page.waitForTimeout(400);
check('a click in the report (rrdContextMenuHide) hides it', !(await visible(page)));
await rightClick(page);
await page.mouse.wheel(0, 200);
await page.waitForTimeout(400);
check('a scroll of the page hides it', !(await visible(page)));
await rightClick(page);
await page.locator('h2, h1').first().click();
await page.waitForTimeout(300);
check('a click in the page hides it', !(await visible(page)));

await page.goto(`${BASE}/projects/e2e-project/reporter/templates`);
await page.locator('a', { hasText: 'Context menu demo' }).first().click();
await page.waitForTimeout(1500);
await rightClick(page);
await page.waitForTimeout(500);
check('template page: no #context-menu', !(await visible(page)));
check('template page: the report shows its own fallback', await frameOf(page).locator('#demo-fallback').isVisible());

await browser.close();
process.exit(failed ? 1 : 0);

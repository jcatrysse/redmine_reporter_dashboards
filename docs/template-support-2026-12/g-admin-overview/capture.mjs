// Build G evidence. node capture.mjs   (Redmine on RMP_URL, default :3000, seeded by seed.rb)
// Synthetic data only. 1440 wide, deviceScaleFactor 2, element shots of #content.
import { createRequire } from 'node:module';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
let pw; for (const r of ['/opt/node-tools/node_modules/', process.cwd() + '/', '/usr/local/lib/node_modules/', '/usr/lib/node_modules/', '/opt/node22/lib/node_modules/']) { try { pw = createRequire(r)('playwright'); break; } catch { /* next */ } }
if (!pw) throw new Error('Playwright not found');
const HERE = path.dirname(fileURLToPath(import.meta.url));
const BASE = process.env.RMP_URL || 'http://127.0.0.1:3000';
const PASSWORD = process.env.RMP_USER_PASSWORD || 'Redmine7Test!';
const browser = await pw.chromium.launch();

async function session(login) {
  const ctx = await browser.newContext({ viewport: { width: 1440, height: 900 }, deviceScaleFactor: 2, locale: 'en-GB', timezoneId: 'Europe/Brussels' });
  const page = await ctx.newPage();
  await page.goto(`${BASE}/login`);
  await page.fill('#username', login);
  await page.fill('#password', PASSWORD);
  await Promise.all([page.waitForNavigation(), page.click('#login-submit')]);
  return page;
}
async function shot(page, name, url, selector = '#main') {
  const response = await page.goto(BASE + url);
  await page.waitForLoadState('load');
  await page.locator(selector).first().screenshot({ path: path.join(HERE, `${name}.png`) });
  console.log('ok', `${name}.png`, response.status());
}

const admin = await session('admin');
await shot(admin, '01-templates', '/admin/reporter_dashboards?tab=templates');
await shot(admin, '02-schedules', '/admin/reporter_dashboards?tab=schedules');
await shot(admin, '03-mail-sends', '/admin/reporter_dashboards?tab=mail_sends');
await shot(admin, '04-share-links', '/admin/reporter_dashboards?tab=share_links');
const priv = await admin.evaluate(() => [...document.querySelectorAll('#project_id option')].find(o => /e2e-private|Private/i.test(o.textContent))?.value);
await shot(admin, '05-empty-state', `/admin/reporter_dashboards?tab=share_links&project_id=${priv}`);
await shot(admin, '06-global-template-editor', '/admin/reporter_dashboards/templates/new');
const manager = await session('manager');
await shot(manager, '07-non-admin-403', '/admin/reporter_dashboards');
await browser.close();

// Build C evidence. node capture.mjs before|after   (Redmine on RMP_URL, default :3000)
// Synthetic data from seed.rb. 1440 wide, deviceScaleFactor 2, element shots after scrolling
// into view (an iframe element shot, never a full-page one: full-page leaves iframes blank).
import { createRequire } from 'node:module';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
const require = createRequire('/opt/node-tools/node_modules/');
let pw; for (const r of ['/opt/node-tools/node_modules/', process.cwd() + '/', '/usr/local/lib/node_modules/', '/usr/lib/node_modules/']) { try { pw = createRequire(r)('playwright'); break; } catch { /* next */ } }
if (!pw) throw new Error('Playwright not found');
const HERE = path.dirname(fileURLToPath(import.meta.url));
const label = process.argv[2];
if (!['before', 'after'].includes(label)) throw new Error('usage: capture.mjs before|after');
const BASE = process.env.RMP_URL || 'http://127.0.0.1:3000';
const P = '/projects/e2e-project/reporter/templates';
const browser = await pw.chromium.launch();
const ctx = await browser.newContext({ viewport: { width: 1440, height: 900 }, deviceScaleFactor: 2, locale: 'en-GB', timezoneId: 'Europe/Brussels' });
const page = await ctx.newPage();
await page.goto(`${BASE}/login`);
await page.fill('#username', 'manager');
await page.fill('#password', process.env.RMP_USER_PASSWORD || 'Redmine7Test!');
await Promise.all([page.waitForNavigation(), page.click('#login-submit')]);

async function idOf(name) {
  await page.goto(BASE + P);
  const href = await page.locator(`a:text-is("${name}")`).first().getAttribute('href');
  return href.match(/templates\/(\d+)/)[1];
}
async function shot(name, url, selector) {
  await page.goto(BASE + url);
  await page.waitForLoadState('load');
  await page.waitForTimeout(1500);
  const el = page.locator(selector).first();
  await el.scrollIntoViewIfNeeded();
  await el.screenshot({ path: path.join(HERE, `${name}-${label}.png`) });
  console.log('ok', `${name}-${label}.png`);
}
const labels = await idOf('Build C: period labels');
const kpi = process.env.SKIP_KPI ? null : await idOf('Build C: open, on time, quarter').catch(() => null);
const lint = await idOf('Build C: lint demo');
await shot('01-period-labels', `${P}/${labels}`, 'iframe');
if (kpi) await shot('02-open-ontime-quarter-net', `${P}/${kpi}`, 'iframe');
await shot('03-lint-panel', `${P}/${lint}/edit`, '#reporter-template-lint');
await browser.close();

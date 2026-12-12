// Build F evidence. node capture.mjs before|after   (Redmine on RMP_URL, default :3000)
// Synthetic data from seed.rb. 1440 wide, deviceScaleFactor 2, element shots after scrolling
// into view (an iframe element shot, never a full-page one: full-page leaves iframes blank).
import { createRequire } from 'node:module';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
let pw; for (const r of ['/opt/node-tools/node_modules/', process.cwd() + '/', '/usr/local/lib/node_modules/', '/usr/lib/node_modules/', '/opt/node22/lib/node_modules/']) { try { pw = createRequire(r)('playwright'); break; } catch { /* next */ } }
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
  await page.waitForTimeout(2000);
  const el = page.locator(selector).first();
  await el.scrollIntoViewIfNeeded();
  await el.screenshot({ path: path.join(HERE, `${name}-${label}.png`) });
  console.log('ok', `${name}-${label}.png`);
}
const ids = {};
for (const [key, name] of [['fields', 'Build F: custom fields'], ['series', 'Build F: time series links'],
                           ['window', 'Build F: open and closed window'], ['rollup', 'Build F: rollup chart']]) {
  ids[key] = await idOf(name);
}
await shot('01-custom-fields', `${P}/${ids.fields}`, 'iframe');
await shot('02-time-series-links', `${P}/${ids.series}`, 'iframe');
await shot('03-closed-window-and-state', `${P}/${ids.window}`, 'iframe');
await shot('04-rollup-chart', `${P}/${ids.rollup}`, 'iframe');

// Does a click on a series link go through the link bridge, and where does it land?
if (label === 'after') {
  await page.goto(`${BASE}${P}/${ids.series}`);
  await page.waitForTimeout(2000);
  const frame = page.frameLocator('iframe').first();
  const link = frame.locator('a', { hasText: /^\d+$/ }).first();
  const href = await link.getAttribute('href');
  console.log('first series link:', href);
  await Promise.all([page.waitForNavigation({ timeout: 15000 }).catch(() => null), link.click()]);
  await page.waitForTimeout(1500);
  console.log('landed on:', page.url());
  await page.screenshot({ path: path.join(HERE, '02-time-series-click-target-after.png'), clip: { x: 0, y: 0, width: 1440, height: 700 } });
}
await browser.close();

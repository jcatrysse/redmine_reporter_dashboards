// Build H2 evidence. node capture.mjs   (Redmine on RMP_URL, default :3000, seeded by seed.rb)
// Synthetic data only. 1440 wide, deviceScaleFactor 2.
import { createRequire } from 'node:module';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
let pw; for (const r of ['/opt/node-tools/node_modules/', process.cwd() + '/', '/usr/local/lib/node_modules/', '/usr/lib/node_modules/', '/opt/node22/lib/node_modules/']) { try { pw = createRequire(r)('playwright'); break; } catch { /* next */ } }
if (!pw) throw new Error('Playwright not found');
const HERE = path.dirname(fileURLToPath(import.meta.url));
const BASE = process.env.RMP_URL || 'http://127.0.0.1:3000';
const PASSWORD = process.env.RMP_USER_PASSWORD || 'Redmine7Test!';
const PROJECT = 'e2e-project';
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
async function go(page, url) {
  const response = await page.goto(BASE + url);
  await page.waitForLoadState('load');
  return response.status();
}
async function snap(page, name, selector = '#main') {
  await page.waitForTimeout(400);
  await page.locator(selector).first().screenshot({ path: path.join(HERE, `${name}.png`) });
  console.log('ok', `${name}.png`);
}
async function templateId(page, name) {
  await go(page, `/projects/${PROJECT}/reporter/templates`);
  const href = await page.locator('a', { hasText: name }).first().getAttribute('href');
  return href.match(/templates\/(\d+)/)[1];
}

const admin = await session('admin');
const review = await templateId(admin, 'Build H2: project review');
const plain = await templateId(admin, 'Build H2: plain status');

// 1 + 2: the template form, collapsed and expanded.
await go(admin, `/projects/${PROJECT}/reporter/templates/${review}/edit`);
await snap(admin, '01-template-form-collapsed', '#reporter-template-form');
await admin.click('#reporter-extra-lists legend');
await snap(admin, '02-template-form-expanded', '#reporter-template-form');

// 3 + 4: My page block settings. A fresh block on a template WITHOUT lists, then the
// same form with the template switched to one WITH two lists (the fieldset follows).
await go(admin, '/my/page');
const fresh = admin.locator('#block-report_by_issues__2');
const select = fresh.locator('select[name$="[report_template_id]"]');
await select.selectOption({ label: 'Build H2: plain status' });
await fresh.screenshot({ path: path.join(HERE, '03-my-page-settings-without-lists.png') });
console.log('ok 03-my-page-settings-without-lists.png');
await select.selectOption({ label: 'Build H2: project review' });
await admin.waitForTimeout(200);
await fresh.screenshot({ path: path.join(HERE, '04-my-page-settings-with-lists.png') });
console.log('ok 04-my-page-settings-with-lists.png');

// 6 + 7: the rendered blocks on My page — both lists, and one list not configured.
await go(admin, '/my/page');
await admin.waitForTimeout(1500);
await admin.locator('#block-report_by_issues').screenshot({ path: path.join(HERE, '06-block-two-lists.png') });
console.log('ok 06-block-two-lists.png');
await admin.locator('#block-report_by_issues__1').screenshot({ path: path.join(HERE, '07-block-list-not-configured.png') });
console.log('ok 07-block-list-not-configured.png');

// 5: the project dashboard block settings, opened through the block's own Options.
await go(admin, `/projects/${PROJECT}/reporter`);
const tabLink = admin.locator('a', { hasText: 'Build H2 review' }).first();
if (await tabLink.count()) { await tabLink.click(); await admin.waitForLoadState('load'); }
const options = admin.locator('#reporter-block-report_by_issues a.reporter-report-options').first();
await options.click();
await admin.waitForSelector('#report_by_issues-settings form');
await admin.waitForTimeout(300);
await admin.locator('#reporter-block-report_by_issues').screenshot({ path: path.join(HERE, '05-project-block-settings.png') });
console.log('ok 05-project-block-settings.png');

// 8: the editor preview with the list pickers (Preview once so the pickers keep a choice).
await go(admin, `/projects/${PROJECT}/reporter/templates/${review}/edit`);
await admin.locator('select[name="preview_list_query_ids[lessons]"]').selectOption({ label: 'Build H2: lessons learned' });
await Promise.all([admin.waitForNavigation(), admin.click('input[name=preview]')]);
await admin.locator('iframe').last().scrollIntoViewIfNeeded();
await admin.waitForTimeout(3000);
await snap(admin, '08-editor-preview-pickers', '#main');

await browser.close();

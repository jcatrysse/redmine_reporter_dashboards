// Build D screenshots. Same data before and after (seed-d.rb on the e2e project), 1440 wide,
// deviceScaleFactor 2, element screenshots after scrolling into view; PDFs are downloaded
// through the real controller and rendered with pdftoppm.
//
//   node capture.mjs before|after        (needs a Redmine on RMP_URL, default :3000, seeded)
import { createRequire } from 'node:module';
import { execSync, execFileSync } from 'node:child_process';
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
const label = process.argv[2];
if (!['before', 'after'].includes(label)) throw new Error('usage: capture.mjs before|after');
const BASE = process.env.RMP_URL || 'http://127.0.0.1:3000';
const PASSWORD = process.env.RMP_ADMIN_PASSWORD || 'Redmine7Test!';
const P = '/projects/e2e-project/reporter/templates';
const TMP = process.env.CAPTURE_TMP || '/tmp';
const { chromium } = loadPlaywright();
const browser = await chromium.launch();
const context = await browser.newContext({ viewport: { width: 1440, height: 900 }, deviceScaleFactor: 2, locale: 'en-GB', timezoneId: 'Europe/Brussels' });
const page = await context.newPage();
await page.goto(`${BASE}/login`);
await page.fill('#username', 'admin');
await page.fill('#password', PASSWORD);
await Promise.all([page.waitForNavigation(), page.click('#login-submit')]);

async function templateId(name) {
  await page.goto(BASE + P);
  const href = await page.locator(`a:text-is("${name}")`).first().getAttribute('href');
  return href.match(/templates\/(\d+)/)[1];
}

// The form region from "Page size" down to the "Enabled" checkbox, which is where the two new
// fields sit, next to the margins.
async function formShot(id, file) {
  await page.goto(`${BASE}${P}/${id}/edit`);
  await page.waitForLoadState('load');
  const top = page.locator('#template_page_size').locator('xpath=ancestor::p[1]');
  const bottom = page.locator('#template_enabled').locator('xpath=ancestor::p[1]');
  await top.scrollIntoViewIfNeeded();
  const a = await top.boundingBox();
  const b = await bottom.boundingBox();
  await page.screenshot({ path: path.join(HERE, file), clip: { x: a.x - 8, y: a.y - 8, width: 1150, height: b.y + b.height - a.y + 16 } });
  console.log('ok', file);
}

async function pdfShot(id, name, pages) {
  const response = await context.request.get(`${BASE}${P}/${id}/document`);
  if (!response.ok()) throw new Error(`document ${id}: HTTP ${response.status()}`);
  const pdf = path.join(TMP, `${name}-${label}.pdf`);
  fs.writeFileSync(pdf, await response.body());
  for (const n of pages) {
    const out = path.join(HERE, `${name}-${label}-p${n}`);
    execFileSync('pdftoppm', ['-png', '-r', '110', '-f', String(n), '-l', String(n), '-singlefile', pdf, out]);
    console.log('ok', `${name}-${label}-p${n}.png`);
  }
}

const late = await templateId('D example: late drawing');
const form = await templateId('D example: handover form');

await formShot(form, `01-form-${label}.png`);
await pdfShot(late, '02-late-drawing', [1]);

if (label === 'after') {
  // Set the two fields through the form, as an author would.
  await page.goto(`${BASE}${P}/${form}/edit`);
  await page.fill('#template_page_header', 'Handover form | {{template}}');
  await page.fill('#template_page_footer', 'Page {{page}} of {{pages}}');
  await Promise.all([page.waitForNavigation(), page.locator('#reporter-template-form input[type=submit], #reporter-template-form button[type=submit]').first().click()]);
  await formShot(form, '01-form-after-filled.png');
}
await pdfShot(form, '03-furniture', label === 'after' ? [1, 2] : [1]);
await browser.close();

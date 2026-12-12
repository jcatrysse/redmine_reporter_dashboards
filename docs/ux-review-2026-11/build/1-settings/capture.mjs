// Build 1 screenshots (Settings tab, notices, schedules warning, admin settings, permission
// labels). Same page, same data (mockup/seed.rb + seed-extra.rb), 1440 wide, deviceScaleFactor 2.
//
//   node capture.mjs before|after            (needs a Redmine on RMP_URL, default :3000)
//
// Element screenshots (#content or the named fieldset) after scrolling into view.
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
const label = process.argv[2];
if (!['before', 'after'].includes(label)) throw new Error('usage: capture.mjs before|after');
const BASE = process.env.RMP_URL || 'http://127.0.0.1:3000';
const PASSWORD = process.env.RMP_USER_PASSWORD || process.env.RMP_ADMIN_PASSWORD || 'Redmine7Test!';
const P = '/projects/e2e-project';
const { chromium } = loadPlaywright();
const browser = await chromium.launch();

async function session(user) {
  const context = await browser.newContext({ viewport: { width: 1440, height: 900 }, deviceScaleFactor: 2, locale: 'en-GB', timezoneId: 'Europe/Brussels' });
  const page = await context.newPage();
  await page.goto(`${BASE}/login`);
  await page.fill('#username', user);
  await page.fill('#password', PASSWORD);
  await Promise.all([page.waitForNavigation(), page.click('#login-submit')]);
  return { context, page };
}

async function shot(page, name, url, selector, { wait } = {}) {
  await page.goto(BASE + url);
  await page.waitForLoadState('load');
  if (wait) await page.waitForSelector(wait, { timeout: 15000 });
  await page.waitForTimeout(600);
  const el = page.locator(selector).first();
  await el.scrollIntoViewIfNeeded();
  await el.screenshot({ path: path.join(HERE, `${name}-${label}.png`) });
  console.log('ok', `${name}-${label}.png`);
}

const manager = await session('manager');
await shot(manager.page, '01-settings-tab', `${P}/settings/reporter_dashboards`, '#content',
  { wait: label === 'after' ? '#tab-content-reporter_dashboards table.list, #tab-content-reporter_dashboards p.nodata' : '#tab-content-reporter_dashboards' });
await shot(manager.page, '02-schedules-member', `${P}/reporter/schedules`, '#content');
await shot(manager.page, '03-sent-reports', `${P}/reporter/mail`, '#content');
await manager.context.close();

const viewer = await session('viewer');
await shot(viewer.page, '04-schedules-reader', `${P}/reporter/schedules`, '#content');
await viewer.context.close();

const admin = await session('admin');
await shot(admin.page, '05-schedules-admin', `${P}/reporter/schedules`, '#content');
await shot(admin.page, '06-plugin-settings', '/settings/plugin/redmine_reporter_dashboards', '#content');
await shot(admin.page, '07-render-preflight', '/admin/reporter_dashboards/preflight', '#content');
// The roles screen: the fieldsets of this plugin's two project modules.
await admin.page.goto(`${BASE}/roles`);
const managerHref = await admin.page.locator('table.roles a', { hasText: /^Manager$/ }).first().getAttribute('href');
await shot(admin.page, '08-role-permissions', `${managerHref}`, 'fieldset:has(> legend:has-text("Reports"))', {});
await admin.context.close();
await browser.close();

// Helpers for the UX walkthrough (see README.md in this directory).
//
// One `Walker` drives one browser at one width. Every page it visits is recorded: HTTP
// status, browser title, the h2, which main-menu or admin-menu item is marked current,
// whether the page scrolls sideways, and every JavaScript error. Screenshots go to
// <out>/<browser>-<width>/<step>.png and the record to <out>/<browser>-<width>.json.
import { createRequire } from 'node:module';
import { execSync } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';

function loadPlaywright() {
  const roots = [process.cwd() + '/'];
  try { roots.push(execSync('npm root -g', { stdio: ['ignore', 'pipe', 'ignore'] }).toString().trim() + '/'); } catch { /* no npm */ }
  roots.push('/opt/node-tools/node_modules/', '/usr/local/lib/node_modules/', '/usr/lib/node_modules/');
  for (const r of roots) {
    try { return createRequire(r)('playwright'); } catch { /* next */ }
  }
  throw new Error('Playwright not found: npm install -g playwright');
}

export const BASE = process.env.WALK_URL || 'http://127.0.0.1:3000';
export const PASSWORD = process.env.WALK_PASSWORD || 'Walkthrough1!';

export class Walker {
  constructor(browserName, width, out) {
    this.browserName = browserName;
    this.width = width;
    this.dir = path.join(out, `${browserName}-${width}`);
    this.out = out;
    this.records = [];
    this.user = 'anonymous';
    fs.mkdirSync(this.dir, { recursive: true });
  }

  async start() {
    const pw = loadPlaywright();
    this.browser = await pw[this.browserName].launch();
    await this.fresh();
  }

  async fresh() {
    if (this.context) await this.context.close();
    this.context = await this.browser.newContext({
      viewport: { width: this.width, height: 900 },
      acceptDownloads: true,
      locale: 'en-GB',
      colorScheme: process.env.WALK_COLOR_SCHEME || 'light'
    });
    this.page = await this.context.newPage();
    this.errors = [];
    this.page.on('pageerror', e => this.errors.push(`pageerror: ${String(e.message || e).split('\n')[0]}`));
    // A 4xx page logs "Failed to load resource" for itself; the status is recorded anyway,
    // so only failing sub-requests (scripts, styles, XHR, frames) count as errors here.
    this.page.on('console', m => {
      if (m.type() === 'error' && !/Failed to load resource/.test(m.text())) this.errors.push(`console: ${m.text().split('\n')[0]}`);
    });
    this.page.on('response', r => {
      if (r.status() >= 400 && r.request().resourceType() !== 'document') {
        this.errors.push(`request: ${r.status()} ${r.request().resourceType()} ${r.url().replace(BASE, '')}`);
      }
    });
    this.page.on('dialog', d => { this.lastDialog = d.message(); d.accept(); });
  }

  async login(user) {
    await this.fresh();
    this.user = user;
    if (user === 'anonymous') return;
    await this.page.goto(`${BASE}/login`);
    await this.page.fill('#username', user);
    await this.page.fill('#password', PASSWORD);
    await this.page.click('#login-submit');
    await this.page.waitForLoadState('load');
  }

  async settle() {
    await this.page.waitForLoadState('load').catch(() => {});
    await this.page.waitForLoadState('networkidle', { timeout: 5000 }).catch(() => {});
  }

  async go(urlPath) {
    const response = await this.page.goto(BASE + urlPath);
    await this.settle();
    this.lastStatus = response ? response.status() : null;
    return this.lastStatus;
  }

  // What a person sees of where they are: the facts the report compares with core.
  async facts() {
    return this.page.evaluate(() => {
      const text = el => (el ? el.innerText.replace(/\s+/g, ' ').trim() : null);
      const h2 = document.querySelector('#content h2');
      const firstListCell = document.querySelector('#content table.list tbody tr td');
      return {
        url: location.pathname + location.search,
        title: document.title,
        h2: text(h2),
        breadcrumb: h2 ? h2.querySelectorAll('a').length > 0 : false,
        currentMenu: [...document.querySelectorAll('#main-menu a.selected, #admin-menu a.selected')].map(text),
        currentTab: [...document.querySelectorAll('#content .tabs a.selected')].map(text),
        flash: [...document.querySelectorAll('#flash_notice, #flash_error, #flash_warning, .flash, #errorExplanation')].map(text),
        firstListCellAlign: firstListCell ? getComputedStyle(firstListCell).textAlign : null,
        sidewaysScroll: document.documentElement.scrollWidth > window.innerWidth + 1,
        contextual: [...document.querySelectorAll('#content > .contextual a')].map(text).filter(Boolean)
      };
    });
  }

  // A screenshot plus the facts, under a step id that the report cites.
  async shot(step, caption, extra = {}) {
    const file = path.join(this.dir, `${step}.png`);
    await this.page.screenshot({ path: file, fullPage: true });
    const facts = await this.facts();
    const record = { step, caption, user: this.user, status: this.lastStatus, ...facts,
                     errors: this.errors.splice(0), ...extra };
    this.records.push(record);
    return record;
  }

  // A step that must not stop the walk when it fails: the failure is itself a record.
  async step(step, caption, fn) {
    try {
      await fn();
    } catch (e) {
      const record = { step, caption, user: this.user, failed: String(e.message || e).split('\n')[0] };
      this.records.push(record);
      try { await this.page.screenshot({ path: path.join(this.dir, `${step}-failed.png`), fullPage: true }); } catch { /* closed */ }
    }
  }

  async done() {
    await this.browser.close();
    fs.writeFileSync(path.join(this.out, `${this.browserName}-${this.width}.json`),
                     JSON.stringify(this.records, null, 2) + '\n');
    return this.records;
  }
}

// Reseeds the development database so every browser and width starts from the same state.
export function reseed() {
  const dir = process.env.WALK_REDMINE_DIR || '/opt/redmine70';
  const here = path.dirname(new URL(import.meta.url).pathname);
  const env = { ...process.env, WALK_RESET: '1' };
  execSync(`bundle exec rails runner ${here}/seed.rb -e development`, { cwd: dir, env, stdio: 'inherit' });
  execSync(`bundle exec rails runner ${here}/legacy_seed.rb -e development`, { cwd: dir, env, stdio: 'inherit' });
}

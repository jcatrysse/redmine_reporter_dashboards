// The round-3 walk: the workflows round 3 changed, walked as a person through the visible
// controls, with the data of seed.rb plus round3_seed.rb. Like walk.mjs it records rather
// than asserts; a step that cannot be done is recorded as failed, and that failure is the
// finding. Run round3_seed.rb is done here before every browser and width.
//
//   WALK_URL=http://127.0.0.1:3000 WALK_REDMINE_DIR=/path/to/redmine WALK_OUT=tmp/round3 \
//     node test/walkthrough/round3.mjs
//
// The scenarios (role, start, what the person expects to see):
//   U01 tabber    Projects » Harbour      no Settings in the project menu (UX-30, Jan 17/12)
//   U02 tabber    Project dashboard       "Add tab" in the tab bar
//   U03 tabber    Add tab                 the new tab is saved and selected, and says who adds blocks
//   U04 manager   Settings, Reports tab   templates, schedules and the dashboard-tabs line, as before
//   U05 reader    Settings, Reports tab   the templates, as before (view permission)
//   P01 admin     Administration » Plugins » Configure: the asset settings
//   P02 admin     External, one pinned URL and one URL without a hash: the list says which is
//                 pinned, the warning names the other; reloaded, it is kept
//   P03 manager   New template with the pinned script: no CDN warning, the report runs it
//   P04 manager   New template with an unpinned CDN script: the warning names the setting,
//                 the report is refused naming the URL
//   P05 admin     the pin changed to a hash the file does not have
//   P06 manager   the pinned template again: the report fails, saying the content does not
//                 match its hash
//   P07 admin, manager  the host listed as well as the pin: the page warns that the host line
//                 admits every file there, and chart.js 4.4.0 on that host runs (Jan, 17/12)
//   Q01 manager   New template from "One document per issue": the QR code under issue 1
//   N01 admin     language Nederlands: the asset settings list in Dutch, then back to English
//
// WALK_WIDTHS defaults to 1366,1024,400. WALK_ONLY=N01 walks the Dutch step alone.
import { execSync } from 'node:child_process';
import path from 'node:path';
import { Walker } from './lib.mjs';

const OUT = process.env.WALK_OUT || 'tmp/round3';
const BROWSERS = (process.env.WALK_BROWSERS || 'chromium,firefox').split(',');
const WIDTHS = (process.env.WALK_WIDTHS || '1366,1024,400').split(',').map(Number);
const PINNED = 'https://cdn.jsdelivr.net/npm/chart.js@4.4.1/dist/chart.umd.min.js';
const PINNED_HASH = 'sha384-9nhczxUqK87bcKHh20fSQcTGD4qq5GhayNYSYWqwBkINBhOfQLg/P5HG5lF1urn4';
// A hash of the right length that chart.js 4.4.1 does not have.
const WRONG_HASH = 'sha384-AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA';
const UNPINNED = 'https://cdn.jsdelivr.net/npm/chart.js@4.4.0/dist/chart.umd.min.js';

function seed() {
  const dir = process.env.WALK_REDMINE_DIR || '/opt/redmine70';
  const here = path.dirname(new URL(import.meta.url).pathname);
  execSync(`bundle exec rails runner ${here}/round3_seed.rb -e development`, { cwd: dir, stdio: 'inherit' });
}

function chartBody(url) {
  return `<p id="out">not run</p>\n<script src="${url}"></script>\n` +
         "<script>document.getElementById('out').textContent = 'Chart.js ' + Chart.version;</script>\n";
}

// Core's scrolling tab strips (the project menu at 1024 px, the settings tabs): press its
// right arrow, as a person does, until the item is fully on screen.
async function reveal(t, item, strip) {
  for (let i = 0; i < 12; i += 1) {
    const box = await item.boundingBox();
    const arrow = t.page.locator(`${strip} .tabs-buttons .tab-right`).first();
    if (!(await arrow.isVisible())) return;
    // On screen means left of the arrows, which sit over the end of the strip.
    const buttons = await t.page.locator(`${strip} .tabs-buttons`).first().boundingBox();
    if (box && box.x >= 0 && box.x + box.width <= buttons.x) return;
    await arrow.click();
    await t.page.waitForTimeout(250);
  }
}

// A menu link by its class, where a person finds it: in the project, top or admin menu on a
// wide screen (behind core's scroll arrow when the strip is too long), in core's flyout (the
// menu button at the top left) on a phone, or in the Administration page's own list.
async function menuLink(t, cls) {
  const places = ['#main-menu', '#top-menu', '#account', '#admin-menu', '#admin-index'];
  const toggle = t.page.locator('.mobile-toggle-button');
  const phone = await toggle.isVisible();
  for (const place of places) {
    const link = t.page.locator(`${place} a.${cls}`).first();
    if ((await link.count()) === 0) continue;
    if (phone && place !== '#admin-index') continue;
    if (place === '#main-menu') await reveal(t, link, '#main-menu');
    if (!(await link.isVisible())) continue;
    await link.click();
    await t.settle();
    return;
  }
  if (phone) {
    await toggle.click();
    await t.page.locator(`.flyout-menu a.${cls}`).first().click();
  } else {
    // Redmine 7 keeps the account links in the avatar menu at the top right.
    await t.page.locator('#account .dropdown-trigger').click();
    await t.page.locator(`#account a.${cls}`).first().click();
  }
  await t.settle();
}

// Through the visible menus: Projects, then the project.
async function openProject(t, name) {
  await t.go('/');
  await menuLink(t, 'projects');
  await t.page.locator('#content a', { hasText: name }).first().click();
  await t.settle();
}

// The project menu as a person reads it, on a phone in the flyout.
async function menu(t) {
  const wide = await t.page.locator('#main-menu li a').allInnerTexts();
  const flyout = await t.page.locator('.flyout-menu .js-project-menu a, .flyout-menu .menu-children a').allInnerTexts().catch(() => []);
  return { projectMenu: wide, flyout };
}

async function openSettingsTab(t) {
  await openProject(t, 'Harbour survey 2026');
  await menuLink(t, 'settings');
  const tab = t.page.locator('#tab-reporter_dashboards');
  await reveal(t, tab, '#content .tabs');
  await tab.click();
  await t.page.waitForSelector('#tab-content-reporter_dashboards h3, #tab-content-reporter_dashboards p', { timeout: 15000 });
  await t.settle();
}

async function openPluginSettings(t) {
  await t.go('/');
  await menuLink(t, 'administration');
  await menuLink(t, 'plugins');
  await t.page.locator('#plugin-redmine_reporter_dashboards a', { hasText: /Configure|Configureren/ }).click();
  await t.settle();
}

async function assetFacts(t) {
  return t.page.evaluate(() => ({
    policy: document.querySelector('#settings_asset_policy')?.value,
    entries: [...document.querySelectorAll('#reporter-asset-allowlist-entries tr')].map(r => r.innerText.replace(/\s+/g, ' ').trim()),
    warnings: [...document.querySelectorAll('#content .warning')].map(w => w.innerText.replace(/\s+/g, ' ').trim())
  }));
}

async function saveAssets(t, allowlist) {
  await t.page.selectOption('#settings_asset_policy', 'external');
  await t.page.fill('#settings_asset_allowlist', allowlist);
  await t.page.locator('#content input[type=submit]').first().click();
  await t.settle();
}

async function newTemplate(t, name, body) {
  await openSettingsTab(t);
  await t.page.locator('#tab-content-reporter_dashboards a.icon-add', { hasText: 'New report template' }).click();
  await t.settle();
  await t.page.fill('#template_name', name);
  if (body !== null) await t.page.fill('#template_content', body);
  await t.page.locator('input[type=submit][name=commit]').click();
  await t.settle();
}

async function reportFacts(t) {
  const frames = t.page.locator('#content iframe');
  const frameText = (await frames.count()) > 0
    ? await t.page.frameLocator('#content iframe').first().locator('body').innerText({ timeout: 15000 }).catch(e => `(frame: ${e.message.split('\n')[0]})`)
    : null;
  const qr = (await frames.count()) > 0
    ? await t.page.frameLocator('#content iframe').first().locator('svg[role=img]').count().catch(() => -1)
    : 0;
  return t.page.evaluate(([text, codes]) => ({
    frameText: text ? text.replace(/\s+/g, ' ').trim().slice(0, 300) : null,
    qrCodes: codes,
    failure: [...document.querySelectorAll('#content .flash, #content #errorExplanation, #content p.warning, #content div.warning, #content .rrd-failure')]
      .map(e => e.innerText.replace(/\s+/g, ' ').trim()).slice(0, 4),
    lint: (document.querySelector('#reporter-lint, .reporter-lint, #content .lint') || { innerText: '' }).innerText.replace(/\s+/g, ' ').trim().slice(0, 400),
    lintAnywhere: /Library loaded from a CDN/.test(document.querySelector('#content').textContent)
  }), [frameText, qr]);
}

async function walk(t) {
  await t.login('tabber');
  await t.step('U01', 'Tab manager in Harbour', async () => {
    await openProject(t, 'Harbour survey 2026');
    await t.shot('U01', 'Harbour overview for the Tab manager: no Settings in the menu', { menu: await menu(t) });
  });
  await t.step('U02', 'Project dashboard', async () => {
    await menuLink(t, 'reporter-project-page');
    await t.shot('U02', 'The dashboard, "Add tab" in the tab bar', {
      addTab: await t.page.locator('#reporter-tab-add').count(), menu: await menu(t)
    });
  });
  await t.step('U03', 'Add a tab', async () => {
    await t.page.locator('#reporter-tab-add').click();
    await t.settle();
    await t.page.fill('input[name="reporter_project_tab[title]"]', `Round 3 ${t.browserName} ${t.width}`);
    await t.page.locator('#reporter-dashboard-settings input[type=submit][value="Add"]').click();
    await t.settle();
    await t.shot('U03', 'The new tab is saved and selected, and says who adds blocks', {
      tabs: await t.page.locator('#reporter-dashboard-tabs a').allInnerTexts(),
      selected: await t.page.locator('#reporter-dashboard-tabs a.selected').allInnerTexts(),
      empty: await t.page.locator('#reporter-project-page p.nodata').allInnerTexts()
    });
  });

  await t.login('manager');
  await t.step('U04', 'Manager: Settings, Reports and dashboards', async () => {
    await openSettingsTab(t);
    await t.shot('U04', 'The tab as before: templates, schedules, the dashboard-tabs line', {
      headings: await t.page.locator('#tab-content-reporter_dashboards h3').allInnerTexts(),
      dashboardLine: await t.page.locator('#tab-content-reporter_dashboards p em.info').allInnerTexts()
    });
  });

  await t.login('reader');
  await t.step('U05', 'Reader: Settings, Reports and dashboards', async () => {
    await openSettingsTab(t);
    await t.shot('U05', 'The reader keeps the tab (view reports)', {
      headings: await t.page.locator('#tab-content-reporter_dashboards h3').allInnerTexts()
    });
  });

  await t.login('admin');
  await t.step('P01', 'Plugin settings', async () => {
    await openPluginSettings(t);
    await t.shot('P01', 'The asset settings, Bundled and empty', await assetFacts(t));
  });
  await t.step('P02', 'Pin one URL, leave another without a hash', async () => {
    await saveAssets(t, `${PINNED} ${PINNED_HASH}\n${UNPINNED}`);
    await t.shot('P02', 'Saved: the pinned entry is listed, the other is in the warning', await assetFacts(t));
    await t.page.reload();
    await t.settle();
    await t.shot('P02b', 'Reloaded: kept', await assetFacts(t));
  });

  await t.login('manager');
  await t.step('P03', 'A template with the pinned script', async () => {
    await newTemplate(t, `Round 3 pinned chart ${t.width}`, chartBody(PINNED));
    await t.page.waitForTimeout(1500);
    await t.shot('P03', 'The report ran the pinned library; no CDN warning', await reportFacts(t));
  });
  await t.step('P04', 'A template with an unpinned CDN script', async () => {
    await newTemplate(t, `Round 3 unpinned chart ${t.width}`, chartBody(UNPINNED));
    await t.page.waitForTimeout(1500);
    await t.shot('P04', 'Refused, naming the URL; the CDN warning points to the setting', await reportFacts(t));
  });

  await t.login('admin');
  await t.step('P05', 'The pin changed to a wrong hash', async () => {
    await openPluginSettings(t);
    await saveAssets(t, `${PINNED} ${WRONG_HASH}`);
    await t.shot('P05', 'Saved with a hash the file does not have', await assetFacts(t));
  });

  await t.login('manager');
  await t.step('P06', 'The pinned template again', async () => {
    await openSettingsTab(t);
    await t.page.locator('#tab-content-reporter_dashboards table.list td.name a', { hasText: `Round 3 pinned chart ${t.width}` }).click();
    await t.settle();
    await t.page.waitForTimeout(1500);
    await t.shot('P06', 'The report fails: its content does not match the hash', await reportFacts(t));
  });

  await t.login('admin');
  await t.step('P07a', 'The host listed as well as the pin', async () => {
    await openPluginSettings(t);
    await saveAssets(t, `cdn.jsdelivr.net\n${PINNED} ${PINNED_HASH}`);
    await t.shot('P07a', 'Saved: the page warns that the host line admits every file there', {
      ...(await assetFacts(t)),
      exposed: await t.page.locator('#reporter-asset-pins-exposed li').allInnerTexts()
    });
  });
  await t.login('manager');
  await t.step('P07', 'Another file on the pinned host', async () => {
    await openSettingsTab(t);
    await t.page.locator('#tab-content-reporter_dashboards table.list td.name a', { hasText: `Round 3 unpinned chart ${t.width}` }).click();
    await t.settle();
    await t.page.waitForTimeout(1500);
    await t.shot('P07', 'The host line admits chart.js 4.4.0: the report runs it', await reportFacts(t));
  });
  await t.step('Q01', 'One document per issue, with its QR code', async () => {
    await openSettingsTab(t);
    await t.page.locator('#tab-content-reporter_dashboards a.icon-add', { hasText: 'New report template' }).click();
    await t.settle();
    await t.page.locator('#content a', { hasText: 'One document per issue' }).first().click();
    await t.settle();
    await t.page.fill('#template_name', `Round 3 issue document ${t.width}`);
    await t.page.locator('input[type=submit][name=commit]').click();
    await t.settle();
    await t.page.fill('#content input[name="issue_ids"], #content input[id*="issue_ids"]', '1');
    await t.page.locator('#content input[type=submit][value="Apply"], #content button', { hasText: 'Apply' }).first().click();
    await t.settle();
    await t.page.waitForTimeout(1000);
    await t.shot('Q01', 'Issue 1 with its QR code under it', await reportFacts(t));
  });

  await walkDutch(t);
}

// N01 on its own as well (WALK_ONLY=N01), so it can be walked again without the rest.
async function walkDutch(t) {
  await t.login('admin');
  await t.step('N01', 'The asset settings in Dutch', async () => {
    await menuLink(t, 'my-account');
    await t.page.selectOption('#user_language', 'nl');
    await t.page.locator('#my_account_form input[type=submit]:visible').first().click();
    await t.settle();
    await openPluginSettings(t);
    await saveAssets(t, `${PINNED} ${PINNED_HASH}\ncdn.example.org`);
    await t.shot('N01', 'Asset settings in Dutch: the entries list and its columns', await assetFacts(t));
    await menuLink(t, 'my-account');
    await t.page.selectOption('#user_language', 'en');
    await t.page.locator('#my_account_form input[type=submit]:visible').first().click();
    await t.settle();
  });
}

for (const browser of BROWSERS) {
  for (const width of WIDTHS) {
    seed();
    const t = new Walker(browser, width, OUT);
    await t.start();
    await (process.env.WALK_ONLY === 'N01' ? walkDutch(t) : walk(t));
    const records = await t.done();
    const failed = records.filter(r => r.failed);
    console.log(`${browser} ${width}: ${records.length} records, ${failed.length} failed` +
                (failed.length ? `\n  ${failed.map(r => `${r.step}: ${r.failed}`).join('\n  ')}` : ''));
  }
}

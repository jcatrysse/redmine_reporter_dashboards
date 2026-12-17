// The round-4 walk: the workflows round 4 changed, walked as a person through the visible
// controls, with the data of seed.rb, round3_seed.rb and round4_seed.rb (run before every
// browser and width). It records rather than asserts; a step that cannot be done is recorded
// as failed, and that failure is the finding. Every page it visits is also searched for an em
// or en dash in its visible text (Jan's rule, point 6).
//
//   WALK_URL=http://127.0.0.1:3000 WALK_REDMINE_DIR=/path/to/redmine WALK_OUT=tmp/round4 \
//     node test/walkthrough/round4.mjs
//
// The scenarios (role, start, what the person expects to see):
//   M01 admin    My page                 the wide list fills the block; the table is not cut (point 8)
//   M02 manager  My page                 the big list says it is larger than a block allows, links
//                                        to the report's own page, keeps the correlation id (point 2)
//   M03 manager  M02's link              the report's own page renders the report
//   L01 admin    Project » Settings » Reports and dashboards: Sharing column, one-line
//                                        descriptions, short output labels, check boxes (point 3)
//   L02 admin    right-click a row on the tab: core's menu; Visible » to any users on two rows;
//                                        back on the tab, both say "to any users" (points 3, 4)
//   L03 manager  the same tab             boxes on the rows the manager may edit, no "For all
//                                        projects" in the menu's Project folder
//   L04 reader   the same tab             the list without boxes or menu
//   L05 viewer   Harbour settings        no reports tab (no permission)
//   L06 admin    Office move » Settings  the tab is called "Reports" (reports module only)
//   F01 admin    edit the global template from the tab: one Project select on "For all projects",
//                                        nothing greyed (Jan's "a project must be chosen")
//   F02 admin    choose Harbour, save    the template is "Not shared"; edit, choose "For all
//                                        projects", save: "With all projects" again
//   F03 manager  edit a Harbour template the select lists only projects (no "For all projects")
//   I01 manager  "Import report templates" under the list: upload the two-template bundle, the
//                                        plan offers "to any users", Import, both listed
//   I02 admin    the same upload         the plan offers "For all projects" as the target
//   O01 admin    Plugins » Configure, PDF tab: block output limit 2 by default; set it to 1, Apply
//   O02 manager  My page                 the big list says it is larger than the 1 MB a block allows,
//                                        and that an administrator can raise the limit
//   O03 admin    set the block limit to 32, Apply; manager's My page renders the big list
//   O04 admin    enter 99: the browser refuses it (the field's maximum is 32); set 2 again
//   W01 manager  Harbour » Settings » Reports and dashboards » "Round 4 images": the attached
//                                        photo shows in the report; the three images that are not
//                                        attached are one notice naming them
//   S01 admin    Administration » Plugins » Configure: tabs PDF, External scripts, Mail; the
//                                        engine check says "Not checked yet" (point 5)
//   S02 admin    Check again             the status line shows the result, engine and time;
//                                        Details and Engines compared open on click
//   S03 admin    External scripts, Mail  one short hint per field
//   S04 admin    Administration          no "Render preflight" in the menu; Reports shows the
//                                        roles that may write templates
//   S05 admin    an old preflight bookmark lands on the PDF tab (typed URL: that is the scenario)
//   N01 beheerder (Dutch) the settings tab and the plugin settings in Dutch
//
// WALK_WIDTHS defaults to 1366,1024,400. WALK_ONLY=S01,S02 walks those steps alone.
import { execSync } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import { Walker, BASE } from './lib.mjs';

const OUT = process.env.WALK_OUT || 'tmp/round4';
const BROWSERS = (process.env.WALK_BROWSERS || 'chromium,firefox').split(',');
const WIDTHS = (process.env.WALK_WIDTHS || '1366,1024,400').split(',').map(Number);
const ONLY = process.env.WALK_ONLY ? process.env.WALK_ONLY.split(',') : null;
const REDMINE = process.env.WALK_REDMINE_DIR || '/opt/redmine70';

function seed() {
  const here = path.dirname(new URL(import.meta.url).pathname);
  const env = { ...process.env, WALK_RESET: '1' };
  for (const file of ['seed.rb', 'round3_seed.rb', 'round4_seed.rb']) {
    execSync(`bundle exec rails runner ${here}/${file} -e development`, { cwd: REDMINE, env, stdio: 'inherit' });
  }
}

// Core's scrolling tab strips: press the right arrow until the item is on screen.
async function reveal(t, item, strip) {
  for (let i = 0; i < 12; i += 1) {
    const box = await item.boundingBox();
    const arrow = t.page.locator(`${strip} .tabs-buttons .tab-right`).first();
    if (!(await arrow.isVisible())) return;
    const buttons = await t.page.locator(`${strip} .tabs-buttons`).first().boundingBox();
    if (box && box.x >= 0 && box.x + box.width <= buttons.x) return;
    await arrow.click();
    await t.page.waitForTimeout(250);
  }
}

// A menu link by its class, where a person finds it (see round3.mjs).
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
    await t.page.locator('#account .dropdown-trigger').click();
    await t.page.locator(`#account a.${cls}`).first().click();
  }
  await t.settle();
}

async function openProject(t, name) {
  await t.go('/');
  await menuLink(t, 'projects');
  await t.page.locator('#content a', { hasText: name }).first().click();
  await t.settle();
}

async function openSettingsTab(t, project = 'Harbour survey 2026') {
  await openProject(t, project);
  await menuLink(t, 'settings');
  const tab = t.page.locator('#tab-reporter_dashboards');
  if ((await tab.count()) === 0) return false;
  await reveal(t, tab, '#content .tabs');
  await tab.click();
  await t.page.waitForSelector('#tab-content-reporter_dashboards h3, #tab-content-reporter_dashboards p', { timeout: 15000 });
  await t.settle();
  return true;
}

async function openPluginSettings(t) {
  await t.go('/');
  await menuLink(t, 'administration');
  await menuLink(t, 'plugins');
  await t.page.locator('#plugin-redmine_reporter_dashboards a', { hasText: /Configure|Configureren/ }).click();
  await t.settle();
}

// What a person reads of the template list.
async function listFacts(t, scope = '#content') {
  return t.page.evaluate((sel) => {
    const table = document.querySelector(`${sel} table.reporter-templates`);
    if (!table) return { table: false };
    const head = [...table.querySelectorAll('thead th')].map(th => th.innerText.trim());
    const rows = [...table.querySelectorAll('tbody tr')].map(tr => {
      const cell = c => tr.querySelector(`td.${c}`);
      const desc = cell('description');
      return {
        name: cell('name')?.innerText.trim(),
        box: !!tr.querySelector('input[name="ids[]"]'),
        descriptionOneLine: desc ? desc.querySelector('span').getBoundingClientRect().height < 24 : null,
        descriptionCut: desc ? desc.querySelector('span').scrollWidth > desc.querySelector('span').clientWidth : null,
        title: desc?.getAttribute('title'),
        output: cell('output')?.innerText.trim(),
        visibility: cell('visibility')?.innerText.trim(),
        sharing: cell('sharing')?.innerText.trim(),
        nameAlign: cell('name') ? getComputedStyle(cell('name')).textAlign : null
      };
    });
    return { table: true, head, rows };
  }, scope);
}

// Em and en dashes in what the page shows (Jan's rule), with a little context.
async function dashes(t) {
  return t.page.evaluate(() => {
    const text = document.body.innerText;
    const hits = [];
    const re = /.{0,30}[\u2013\u2014].{0,30}/g;
    let m;
    while ((m = re.exec(text)) && hits.length < 5) hits.push(m[0]);
    return hits;
  });
}

async function shot(t, step, caption, extra = {}) {
  return t.shot(step, caption, { dashes: await dashes(t), ...extra });
}

const steps = {
  async M01(t) {
    await t.login('admin');
    await menuLink(t, 'my-page');
    await t.page.waitForTimeout(1500);
    const frame = await t.page.evaluate(() => {
      const f = document.querySelector('#block-report_by_issues iframe');
      if (!f) return null;
      return { frame: Math.round(f.getBoundingClientRect().width), box: Math.round(f.parentElement.getBoundingClientRect().width) };
    });
    const cut = await t.page.frameLocator('#block-report_by_issues iframe').locator('table').evaluate(
      el => ({ table: Math.round(el.scrollWidth), view: document.documentElement.clientWidth })
    ).catch(e => String(e.message).split('\n')[0]);
    await shot(t, 'M01', 'My page: the wide list fills the block', { frame, cut });
  },
  async M02(t) {
    await t.login('manager');
    await menuLink(t, 'my-page');
    const warning = await t.page.locator('#block-report_by_issues p.reporter-report-diagnostic').innerText().catch(() => null);
    await shot(t, 'M02', 'My page: the big list says why it failed', { warning });
  },
  async M03(t) {
    await t.page.locator('#block-report_by_issues p.reporter-report-diagnostic a').click();
    await t.settle();
    const frames = await t.page.locator('#content iframe').count();
    await shot(t, 'M03', 'The report on its own page', { frames });
  },
  async L01(t) {
    await t.login('admin');
    await openSettingsTab(t);
    await shot(t, 'L01', 'Settings tab: the template list', { list: await listFacts(t, '#tab-content-reporter_dashboards') });
  },
  async L02(t) {
    const tab = '#tab-content-reporter_dashboards';
    for (const name of ['Issue list', 'Created and closed per month']) {
      await t.page.locator(`${tab} tr`, { hasText: name }).locator('input[name="ids[]"]').check();
    }
    await t.page.locator(`${tab} tr`, { hasText: 'Issue list' }).locator('td.output').click({ button: 'right' });
    await t.page.waitForSelector('#context-menu ul', { timeout: 5000 });
    await shot(t, 'L02a', 'The right-click menu on the settings tab');
    await t.page.locator('#context-menu a.submenu', { hasText: 'Visible' }).hover();
    await t.page.locator('#context-menu a', { hasText: 'to any users' }).click();
    await t.settle();
    await t.page.waitForSelector(`${tab} table.reporter-templates`, { timeout: 15000 }).catch(() => {});
    await shot(t, 'L02b', 'Back on the settings tab after the bulk change', { list: await listFacts(t, tab) });
  },
  async L03(t) {
    await t.login('manager');
    await openSettingsTab(t);
    const tab = '#tab-content-reporter_dashboards';
    const list = await listFacts(t, tab);
    await t.page.locator(`${tab} tr`, { hasText: 'Issue sheet' }).locator('input[name="ids[]"]').check();
    await t.page.locator(`${tab} tr`, { hasText: 'Issue sheet' }).locator('td.output').click({ button: 'right' });
    await t.page.waitForSelector('#context-menu ul', { timeout: 5000 });
    await t.page.locator('#context-menu a.submenu', { hasText: 'Project' }).hover().catch(() => {});
    const menu = await t.page.locator('#context-menu').innerText();
    await shot(t, 'L03', 'Manager: boxes and the menu, no "For all projects"', { list, menu });
  },
  async L04(t) {
    await t.login('reader');
    await openSettingsTab(t);
    await shot(t, 'L04', 'Reader: the list without boxes', { list: await listFacts(t, '#tab-content-reporter_dashboards') });
  },
  async L05(t) {
    await t.login('viewer');
    await openProject(t, 'Harbour survey 2026');
    const settings = await t.page.locator('#main-menu a.settings').count();
    await shot(t, 'L05', 'Member without permissions: no Settings, so no reports tab', { settings });
  },
  async L06(t) {
    await t.login('admin');
    await openProject(t, 'Office move');
    await menuLink(t, 'settings');
    const label = await t.page.locator('#tab-reporter_dashboards').innerText().catch(() => null);
    await shot(t, 'L06', 'Office move (reports module only): the tab is called Reports', { label });
  },
  async F01(t) {
    await t.login('admin');
    await openSettingsTab(t);
    await t.page.locator('#tab-content-reporter_dashboards tr', { hasText: 'Open work by status' }).locator('a.icon-edit').click();
    await t.settle();
    const select = await t.page.evaluate(() => {
      const s = document.querySelector('#template_project_id');
      return s && { disabled: s.disabled, selected: s.options[s.selectedIndex].text, options: [...s.options].map(o => o.text) };
    });
    await shot(t, 'F01', 'Edit a global template: one Project select', {
      select, forAllBox: await t.page.locator('#template_for_all[type=checkbox]').count()
    });
  },
  async F02(t) {
    await t.page.selectOption('#template_project_id', { label: 'Harbour survey 2026' });
    await t.page.locator('input[type=submit][name=commit]').click();
    await t.settle();
    await openSettingsTab(t);
    const after = (await listFacts(t, '#tab-content-reporter_dashboards')).rows.find(r => r.name.startsWith('Open work by status'));
    await t.page.locator('#tab-content-reporter_dashboards tr', { hasText: 'Open work by status' }).locator('a.icon-edit').click();
    await t.settle();
    await t.page.selectOption('#template_project_id', { label: /For all projects/ }).catch(async () => {
      await t.page.selectOption('#template_project_id', 'all');
    });
    await t.page.locator('input[type=submit][name=commit]').click();
    await t.settle();
    await openSettingsTab(t);
    const back = (await listFacts(t, '#tab-content-reporter_dashboards')).rows.find(r => r.name.startsWith('Open work by status'));
    await shot(t, 'F02', 'Moved into Harbour and back to all projects', { after, back });
  },
  async F03(t) {
    await t.login('manager');
    await openSettingsTab(t);
    await t.page.locator('#tab-content-reporter_dashboards tr', { hasText: 'Issue list' }).locator('a.icon-edit').click();
    await t.settle();
    const options = await t.page.locator('#template_project_id option').allInnerTexts().catch(() => []);
    await shot(t, 'F03', 'Manager edits a Harbour template', { options });
  },
  async I01(t) {
    await t.login('manager');
    await openSettingsTab(t);
    await t.page.locator('#tab-content-reporter_dashboards a', { hasText: 'Import report templates' }).click();
    await t.settle();
    await t.page.setInputFiles('#import-template input[type=file]', path.join(REDMINE, 'tmp/round4/bundle.json'));
    await t.page.locator('#import-template input[type=submit]').click();
    await t.settle();
    const plan = await t.page.evaluate(() => ({
      targets: [...document.querySelectorAll('input[name=import_target]')].map(i => i.value),
      visibility: [...document.querySelectorAll('input[name=import_visibility]')].map(i => i.value),
      rows: [...document.querySelectorAll('#reporter-import-plan tbody tr')].map(r => r.innerText.replace(/\s+/g, ' ').trim())
    }));
    await shot(t, 'I01a', 'The plan of a two-template bundle', { plan });
    await t.page.check('input[name=import_visibility][value=public]').catch(() => {});
    await t.page.locator('#reporter-import-apply').click();
    await t.settle();
    await shot(t, 'I01b', 'Imported', {
      rows: await t.page.locator('#reporter-import-plan tbody tr').allInnerTexts()
    });
    await openSettingsTab(t);
    const imported = (await listFacts(t, '#tab-content-reporter_dashboards')).rows.filter(r => r.name.startsWith('Round 4 imported'));
    await shot(t, 'I01c', 'Both imported templates in the list', { imported });
  },
  async I02(t) {
    await t.login('admin');
    await openSettingsTab(t);
    await t.page.locator('#tab-content-reporter_dashboards a', { hasText: 'Import report templates' }).click();
    await t.settle();
    await t.page.setInputFiles('#import-template input[type=file]', path.join(REDMINE, 'tmp/round4/bundle.json'));
    await t.page.locator('#import-template input[type=submit]').click();
    await t.settle();
    const targets = await t.page.locator('#reporter-import-form label.block').allInnerTexts();
    await shot(t, 'I02', 'Administrator: the plan offers For all projects', { targets });
  },
  async S01(t) {
    await t.login('admin');
    await openPluginSettings(t);
    const tabs = await t.page.locator('#content div.tabs a').allInnerTexts();
    const status = await t.page.locator('#reporter-preflight-status').innerText().catch(() => null);
    await shot(t, 'S01', 'Plugin settings: three tabs, the engine check', { tabs, status });
  },
  async S02(t) {
    await t.page.locator('#reporter-preflight-run').click();
    await t.page.waitForLoadState('load');
    await t.settle();
    const status = await t.page.locator('#reporter-preflight-status').innerText().catch(() => null);
    await t.page.locator('#reporter-preflight-details legend').click().catch(() => {});
    await t.page.locator('#reporter-engine-comparison legend').click().catch(() => {});
    await shot(t, 'S02', 'After Check again, details and comparison open', { status, url: t.page.url().replace(BASE, '') });
  },
  async S03(t) {
    await t.page.locator('#tab-scripts').click();
    const hints = await t.page.locator('#tab-content-scripts p > em.info').allInnerTexts();
    await shot(t, 'S03a', 'External scripts tab', { hints });
    await t.page.locator('#tab-mail').click();
    const mail = await t.page.locator('#tab-content-mail p > em.info').allInnerTexts();
    await t.page.locator('#content input[type=submit]').first().click();
    await t.settle();
    await shot(t, 'S03b', 'Mail tab, then Apply', { hints: mail });
  },
  async S04(t) {
    await t.go('/');
    await menuLink(t, 'administration');
    const menu = await t.page.locator('#admin-menu a, #admin-index a').allInnerTexts();
    await shot(t, 'S04a', 'Administration: no Render preflight', { preflight: menu.filter(x => /preflight/i.test(x)) });
    await menuLink(t, 'reporter-dashboards-admin-overview').catch(async () => {
      await t.page.locator('#admin-menu a', { hasText: 'Reports' }).first().click();
      await t.settle();
    });
    const audit = await t.page.locator('#tab-content-templates h3').allInnerTexts();
    await shot(t, 'S04b', 'Administration, Reports: roles that may write templates', { audit });
  },
  async S05(t) {
    await t.go('/admin/reporter_dashboards/preflight');
    await shot(t, 'S05', 'An old preflight bookmark', { url: t.page.url().replace(BASE, '') });
  },
  async O01(t) {
    await t.login('admin');
    await openPluginSettings(t);
    const field = '#settings_widget_output_limit_mb';
    const before = await t.page.locator(field).inputValue();
    const hint = await t.page.locator(field).locator('xpath=following-sibling::em').innerText();
    await t.page.locator(field).fill('1');
    await t.page.locator('#content input[type=submit]').first().click();
    await t.settle();
    const after = await t.page.locator(field).inputValue();
    const flash = await t.page.locator('#flash_notice').innerText().catch(() => null);
    await shot(t, 'O01', 'PDF tab: block output limit set to 1 MB', { before, hint, after, flash });
  },
  async O02(t) {
    await t.login('manager');
    await menuLink(t, 'my-page');
    const warning = await t.page.locator('#block-report_by_issues p.reporter-report-diagnostic').innerText().catch(() => null);
    await shot(t, 'O02', 'My page: the sentence names the 1 MB limit', { warning });
  },
  async O03(t) {
    await t.login('admin');
    await openPluginSettings(t);
    await t.page.locator('#settings_widget_output_limit_mb').fill('32');
    await t.page.locator('#content input[type=submit]').first().click();
    await t.settle();
    await t.login('manager');
    await menuLink(t, 'my-page');
    await t.page.waitForTimeout(2000);
    const frames = await t.page.locator('#block-report_by_issues iframe').count();
    const warning = await t.page.locator('#block-report_by_issues p.reporter-report-diagnostic').count();
    const heading = await t.page.frameLocator('#block-report_by_issues iframe').locator('h1').first().innerText().catch(() => null);
    await shot(t, 'O03', 'My page: with 32 MB the big list renders', { frames, warning, heading });
  },
  async O04(t) {
    await t.login('admin');
    await openPluginSettings(t);
    // The field's own bounds stop 99 in the browser; the server bounds it too (functional test).
    await t.page.locator('#settings_widget_output_limit_mb').fill('99');
    await t.page.locator('#content input[type=submit]').first().click();
    await t.page.waitForTimeout(500);
    const refusedBy = await t.page.locator('#settings_widget_output_limit_mb').evaluate(el => el.validationMessage);
    const flash = await t.page.locator('#flash_notice').count();
    await shot(t, 'O04', 'PDF tab: the browser refuses 99 before Apply', { refusedBy, flash });
    await t.page.locator('#settings_widget_output_limit_mb').fill('2');
    await t.page.locator('#content input[type=submit]').first().click();
    await t.settle();
  },
  async W01(t) {
    await t.login('manager');
    await openSettingsTab(t);
    await t.page.locator('#tab-content-reporter_dashboards a', { hasText: 'Round 4 images' }).click();
    await t.settle();
    await t.page.waitForTimeout(1500);
    const images = await t.page.frameLocator('#content iframe').locator('img').evaluateAll(
      list => list.map(img => ({ src: img.getAttribute('src').slice(0, 22), alt: img.getAttribute('alt'),
                                 width: img.naturalWidth }))
    ).catch(e => String(e.message).split('\n')[0]);
    const notices = await t.page.locator('.reporter-degradations li').allInnerTexts();
    await shot(t, 'W01', 'The photo attached to the issue shows; three missing images, one notice', { images, notices });
  },
  async N01(t) {
    await t.login('beheerder');
    await openSettingsTab(t);
    await shot(t, 'N01a', 'De instellingentab in het Nederlands', { list: await listFacts(t, '#tab-content-reporter_dashboards') });
  }
};

const ORDER = ['M01', 'M02', 'M03', 'L01', 'L02', 'L03', 'L04', 'L05', 'L06', 'F01', 'F02', 'F03',
  'I01', 'I02', 'S01', 'S02', 'S03', 'S04', 'S05', 'O01', 'O02', 'O03', 'O04', 'W01', 'N01'];
// At phone width only what is used on a phone: My page and the lists.
const PHONE = ['M01', 'M02', 'M03', 'L01', 'L04', 'L05', 'O02'];

const summary = {};
for (const browser of BROWSERS) {
  for (const width of WIDTHS) {
    seed();
    const t = new Walker(browser, width, OUT);
    await t.start();
    for (const id of ORDER) {
      if (ONLY && !ONLY.includes(id)) continue;
      if (width < 600 && !PHONE.includes(id)) continue;
      await t.step(id, id, () => steps[id](t));
    }
    const records = await t.done();
    summary[`${browser}-${width}`] = {
      failed: records.filter(r => r.failed).map(r => `${r.step}: ${r.failed}`),
      errors: records.flatMap(r => (r.errors || []).map(e => `${r.step}: ${e}`)),
      dashes: records.filter(r => r.dashes && r.dashes.length).map(r => `${r.step}: ${r.dashes.join(' | ')}`),
      sideways: records.filter(r => r.sidewaysScroll).map(r => r.step)
    };
  }
}
fs.writeFileSync(path.join(OUT, 'summary.json'), JSON.stringify(summary, null, 2) + '\n');
console.log(JSON.stringify(summary, null, 2));

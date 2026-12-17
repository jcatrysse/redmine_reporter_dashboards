// The round-2 walk (docs/audit/ux-walkthrough-2026-12-16.md, "Round 2"): the workflows the
// round-2 fixes changed or added, walked as a person through the visible controls, with the
// data of seed.rb. Like walk.mjs it records rather than asserts; a step that cannot be done
// is recorded as failed, and that failure is the finding.
//
//   WALK_URL=http://127.0.0.1:3000 WALK_REDMINE_DIR=/path/to/redmine WALK_OUT=tmp/round2 \
//     node test/walkthrough/round2.mjs
//
// The scenarios (role, start, what the person expects to see):
//   S01 manager   template list         boxes per row, names left-aligned, badges, icon actions
//   S02 manager   list, right-click     two templates made "to any users" from the menu (UX-06)
//   S03 manager   list, menu Edit       bulk form: "to these roles only" + Report reader (UX-06, Jan 16/12)
//   S04 manager   edit page             Project select moves a template to Fleet (UX-04)
//   S05 manager   edit page, History    two saves, the diff, Rollback saved as a new version (UX-09)
//   S06 manager   list, Copy            a prefilled private copy, created (UX-17)
//   S07 manager   list, Import          a two-template bundle: plan, new names, Import (UX-10)
//   S08 manager   New schedule          time zone select; saved switched off says so (UX-51/52/53)
//   S09 manager   dashboard, Add tab    an empty tab says how to fill it; Issues block form open (UX-24/23)
//   S10 manager   Send report by e-mail issue ids picked by subject (UX-60)
//   S11 admin     project, New template "For all projects" makes it global (UX-04)
//   S12 admin     Administration Reports right-click, Project, For all projects (UX-06/34)
//   S13 admin     global template edit  History link; browser title names it (UX-09/33)
//   S14 admin     Render preflight      Administration menu marked, no project menu (UX-33/36)
//   S15 admin     My page, Add          the report blocks named as on the dashboard (UX-25)
//   S16 reader    template list         no boxes, no menu; dashboard tab says No data (UX-06/24)
//   S17 viewer    template list         refused as before (no permission)
//   S18 outsider  project dashboard     refused as before (not a member)
//   N01..N04 beheerder (Dutch)          tab name, menu, plan and schedule form in Dutch (UX-26)
//
// WALK_WIDTHS defaults to 1366,1024,400.
import fs from 'node:fs';
import path from 'node:path';
import { Walker, BASE, reseed } from './lib.mjs';

const OUT = process.env.WALK_OUT || 'tmp/round2';
const BROWSERS = (process.env.WALK_BROWSERS || 'chromium,firefox').split(',');
const WIDTHS = (process.env.WALK_WIDTHS || '1366,1024,400').split(',').map(Number);
const P = '/projects/harbour';
const LIST = `${P}/reporter/templates`;

// A bundle of two templates: one whose name is taken in Harbour, one new.
const BUNDLE = path.join(OUT, 'round2-bundle.json');

async function rowOf(t, name) {
  return t.page.locator('#content table.list tbody tr', { has: t.page.locator('td.name a', { hasText: name }) }).first();
}

// Core's context menu: tick rows, right-click a cell that is not a link.
async function openMenu(t, names) {
  for (const name of names) await (await rowOf(t, name)).locator('td.checkbox input').check();
  const row = await rowOf(t, names[0]);
  await row.locator('td').nth(2).click({ button: 'right' });
  await t.page.waitForSelector('#context-menu', { state: 'visible', timeout: 5000 });
}

async function hoverFolder(t, label) {
  await t.page.locator('#context-menu a.submenu', { hasText: label }).hover();
  await t.page.waitForTimeout(300);
}

// Into an open submenu as a person moves: sideways first, then down to the item, so the
// pointer does not cross the folder below and open that one instead (a straight line from
// the folder to the item does, on a narrow screen).
async function clickInSubmenu(t, folder, item) {
  const from = await t.page.locator('#context-menu a.submenu', { hasText: folder }).boundingBox();
  const target = t.page.locator('#context-menu li.folder ul a', { hasText: item }).first();
  const to = await target.boundingBox();
  await t.page.mouse.move(to.x + to.width / 2, from.y + from.height / 2, { steps: 5 });
  await t.page.mouse.move(to.x + to.width / 2, to.y + to.height / 2, { steps: 5 });
  await target.click();
}

async function listFacts(t) {
  return t.page.evaluate(() => {
    const name = document.querySelector('#content table.list td.name');
    const del = document.querySelector('#content table.list td.buttons a.icon-del');
    // Reachable as a person reaches it on a phone: the list's own box scrolled to its end.
    const box = del ? del.closest('.autoscroll') : null;
    if (box) box.scrollLeft = box.scrollWidth;
    const rect = del ? del.getBoundingClientRect() : null;
    if (box) box.scrollLeft = 0;
    return {
      boxes: document.querySelectorAll('#content table.list input[name="ids[]"]').length,
      nameAlign: name ? getComputedStyle(name).textAlign : null,
      badges: [...document.querySelectorAll('#content table.list span.badge')].map(b => b.innerText),
      deleteReachable: rect ? rect.right <= window.innerWidth && rect.left >= 0 : null,
      visibility: [...document.querySelectorAll('#content table.list tbody tr')].map(r => r.innerText.replace(/\s+/g, ' ').trim())
    };
  });
}

async function walk(t) {
  await t.login('manager');
  await t.step('S01', 'Template list', async () => {
    await t.go(LIST);
    await t.shot('S01', 'Template list: a box per row, names at the left, badges, icon actions', await listFacts(t));
  });
  await t.step('S02', 'Two templates to any users from the menu', async () => {
    await t.go(LIST);
    await openMenu(t, ['Issue sheet', 'Created and closed per month']);
    await hoverFolder(t, 'Visible');
    await t.shot('S02a', 'Right-click on two templates, Visible open', {
      menu: await t.page.locator('#context-menu > ul > li > a').allInnerTexts()
    });
    await clickInSubmenu(t, 'Visible', 'to any users');
    await t.settle();
    await t.shot('S02', 'Both now "to any users"', await listFacts(t));
  });
  await t.step('S03', 'Bulk edit: roles', async () => {
    await t.go(LIST);
    await openMenu(t, ['Issue sheet', 'Created and closed per month']);
    await t.page.locator('#context-menu a.icon-edit').click();
    await t.settle();
    await t.page.check('input[name="template[visibility]"][value="1"]');
    await t.page.locator('label.role-visibility', { hasText: 'Report reader' }).locator('input').check();
    await t.shot('S03a', 'Bulk edit form: to these roles only, Report reader');
    await t.page.locator('#reporter-template-bulk-form input[type=submit]').click();
    await t.settle();
    await t.shot('S03', 'Back on the list, both "to these roles only"', await listFacts(t));
  });
  await t.step('S04', 'Move a template to Fleet', async () => {
    await t.go(LIST);
    await (await rowOf(t, 'Created and closed per month')).locator('a.icon-edit').click();
    await t.settle();
    const options = await t.page.locator('#template_project_id option').allInnerTexts();
    await t.page.selectOption('#template_project_id', { label: 'Fleet maintenance' });
    await t.shot('S04a', 'Edit: Project select set to Fleet maintenance', { projectsOffered: options,
      forAllBox: await t.page.locator('#template_for_all').count() });
    await t.page.locator('#reporter-template-form input[type=submit][name=commit]').click();
    await t.settle();
    await t.shot('S04', 'Saved: the template is shown in Fleet');
  });
  await t.step('S05', 'History, diff and rollback', async () => {
    await t.go(LIST);
    await (await rowOf(t, 'Issue list')).locator('a.icon-edit').click();
    await t.settle();
    const body = await t.page.inputValue('#template_content');
    await t.page.fill('#template_content', body + '\n<p>Checked by the walk.</p>\n');
    await t.page.locator('#reporter-template-form input[type=submit][name=commit]').click();
    await t.settle();
    await t.go(LIST);
    await (await rowOf(t, 'Issue list')).locator('a.icon-edit').click();
    await t.settle();
    await t.page.locator('#content > .contextual a.icon-history').click();
    await t.settle();
    await t.shot('S05a', 'History: the versions, newest first', {
      versions: await t.page.locator('table.wiki-page-versions tbody tr').count()
    });
    await t.page.locator('#reporter-template-history input[type=submit]').first().click();
    await t.settle();
    await t.shot('S05b', 'View differences: the added line marked');
    await t.page.locator('#content > .contextual a.icon-history').click();
    await t.settle();
    await t.page.locator('table.wiki-page-versions a', { hasText: 'Rollback to this version' }).last().click();
    await t.settle();
    await t.shot('S05', 'Rolled back: saved as a new version, back on the edit page', {
      dialog: t.lastDialog
    });
  });
  await t.step('S06', 'Copy a template', async () => {
    await t.go(LIST);
    await (await rowOf(t, 'Issue list')).locator('a.icon-copy').click();
    await t.settle();
    await t.shot('S06a', 'New template prefilled from Issue list', {
      name: await t.page.inputValue('#template_name')
    });
    await t.page.locator('#reporter-template-form input[type=submit][name=commit]').click();
    await t.settle();
    await t.shot('S06', 'The copy, created');
  });
  await t.step('S07', 'Import a bundle of two', async () => {
    await t.go(LIST);
    await t.page.setInputFiles('#import-template input[type=file]', BUNDLE);
    await t.page.locator('#import-template input[type=submit]').click();
    await t.settle();
    await t.shot('S07a', 'The plan: one name taken (skip), one new', {
      rows: await t.page.locator('#reporter-import-plan tbody tr').allInnerTexts()
    });
    await t.page.selectOption('#on_conflict', 'rename');
    await t.page.locator('#reporter-import-form input[type=submit]').first().click();
    await t.settle();
    await t.shot('S07b', 'Plan again with "Import it under a new name"', {
      rows: await t.page.locator('#reporter-import-plan tbody tr').allInnerTexts()
    });
    await t.page.click('#reporter-import-apply');
    await t.settle();
    await t.shot('S07', 'Imported: what was done, with links', {
      rows: await t.page.locator('#reporter-import-plan tbody tr').allInnerTexts()
    });
  });
  await t.step('S08', 'A new schedule, saved switched off', async () => {
    await t.go(`${P}/reporter/schedules/new`);
    const zones = await t.page.locator('#schedule_timezone option').count();
    await t.page.selectOption('#schedule_template_id', { label: 'Issue list' });
    await t.page.selectOption('#schedule_timezone', 'Brussels');
    await t.shot('S08a', 'Schedule form: time zone is a select', { zones });
    await t.page.locator('#reporter-schedule-form input[type=submit]').click();
    await t.settle();
    await t.shot('S08', 'Saved switched off: the page says so and why there is no next run');
  });
  await t.step('S09', 'A new dashboard tab', async () => {
    await t.go(`${P}/reporter`);
    // A block on the default tab stores it, under its English name: UX-26's case for N01.
    await t.page.selectOption('#reporter-block-select', 'news');
    await t.settle();
    await t.page.click('#reporter-tab-add');
    await t.settle();
    await t.page.fill('#reporter_project_tab_title', 'Walk tab');
    await t.page.locator('#reporter-dashboard-settings input[type=submit]').first().click();
    await t.settle();
    await t.shot('S09a', 'Empty tab: a heading, and the hint to use Add');
    await t.page.selectOption('#reporter-block-select', 'issuequery');
    await t.settle();
    await t.page.waitForSelector('#issuequery-settings select', { timeout: 5000 }).catch(() => {});
    await t.shot('S09', 'Issues block: its query form open', {
      formOpen: await t.page.locator('#issuequery-settings select').isVisible().catch(() => false)
    });
  });
  await t.step('S10', 'Mail: pick an issue by subject', async () => {
    await t.go(LIST);
    await t.page.locator('#content table.list a', { hasText: 'Issue list' }).first().click();
    await t.settle();
    await t.page.locator('#content > .contextual a.icon-email').click();
    await t.settle();
    await t.page.type('#issue_ids', 'Multibeam', { delay: 50 });
    await t.page.waitForSelector('.ui-autocomplete li', { timeout: 5000 });
    await t.shot('S10', 'Issue ids: the autocompleter offers issues by subject', {
      suggestions: await t.page.locator('.ui-autocomplete li').count()
    });
  });

  await t.login('admin');
  await t.step('S11', 'A global template from a project', async () => {
    await t.go(`${LIST}/new`);
    await t.page.fill('#template_name', 'Walk global');
    await t.page.fill('#template_content', '<p>{{ project.name }}</p>');
    await t.page.check('#template_for_all');
    await t.shot('S11a', 'New template: For all projects ticked');
    await t.page.locator('#reporter-template-form input[type=submit][name=commit]').click();
    await t.settle();
    await t.go(LIST);
    await t.shot('S11', 'Listed with the Global badge', await listFacts(t));
  });
  await t.step('S12', 'Administration: make two global', async () => {
    await t.go('/admin/reporter_dashboards?tab=templates');
    const rows = t.page.locator('#tab-content-templates table.list tbody tr');
    await rows.nth(0).locator('td.checkbox input').check();
    await rows.nth(1).locator('td.checkbox input').check();
    await rows.nth(0).locator('td').nth(3).click({ button: 'right' });
    await t.page.waitForSelector('#context-menu', { state: 'visible', timeout: 5000 });
    await hoverFolder(t, 'Project');
    await t.shot('S12a', 'Administration, right-click: Project, For all projects', {
      contextual: await t.page.locator('#content > .contextual a').allInnerTexts()
    });
    await clickInSubmenu(t, 'Project', 'For all projects');
    await t.settle();
    await t.shot('S12', 'Both global');
  });
  await t.step('S13', 'A global template: edit and History', async () => {
    await t.go('/admin/reporter_dashboards?tab=templates');
    await t.page.locator('#tab-content-templates a', { hasText: 'Open work by status' }).first().click();
    await t.settle();
    await t.shot('S13a', 'Global template editor: History link, the name in the browser title');
    await t.page.locator('#content > .contextual a.icon-history').click();
    await t.settle();
    await t.shot('S13', 'Its history');
  });
  await t.step('S14', 'Render preflight', async () => {
    await t.go('/admin');
    await t.page.locator('#admin-menu a', { hasText: 'Render preflight' }).click();
    await t.settle();
    await t.shot('S14', 'Preflight: Administration menu marked, no project menu', {
      projectMenu: await t.page.locator('#main-menu').count()
    });
  });
  await t.step('S15', 'My page: the report blocks', async () => {
    await t.go('/my/page');
    await t.shot('S15', 'My page Add list', {
      blocksOffered: await t.page.locator('#block-select option').allInnerTexts()
    });
  });

  await t.login('reader');
  await t.step('S16', 'Reader: list and an empty tab', async () => {
    await t.go(LIST);
    await t.shot('S16a', 'Reader: no boxes, no menu', await listFacts(t));
    await t.go(`${P}/reporter`);
    await t.page.locator('#reporter-dashboard-tabs a', { hasText: 'Walk tab' }).click().catch(() => {});
    await t.settle();
    await t.shot('S16', 'Reader on the empty tab: No data, no unconfigured Issues box');
  });
  await t.login('viewer');
  await t.step('S17', 'Member without the permission', async () => {
    const status = await t.go(LIST);
    await t.shot('S17', `Template list refused (${status})`);
  });
  await t.login('outsider');
  await t.step('S18', 'Non-member', async () => {
    const status = await t.go(`${P}/reporter`);
    await t.shot('S18', `Dashboard refused (${status})`);
  });
}

async function dutch(t) {
  await t.login('beheerder');
  await t.step('N01', 'Dashboard in Dutch', async () => {
    await t.go(`${P}/reporter`);
    await t.shot('N01', 'The default tab, stored by an English user, is named in Dutch', {
      tabs: await t.page.locator('#reporter-dashboard-tabs a').allInnerTexts()
    });
  });
  await t.step('N02', 'Menu in Dutch', async () => {
    await t.go(LIST);
    await openMenu(t, ['Issue list']);
    await hoverFolder(t, 'Zichtbaar');
    await t.shot('N02', 'The right-click menu in Dutch', {
      menu: await t.page.locator('#context-menu > ul > li > a').allInnerTexts()
    });
  });
  await t.step('N03', 'Import plan in Dutch', async () => {
    await t.go(LIST);
    await t.page.setInputFiles('#import-template input[type=file]', BUNDLE);
    await t.page.locator('#import-template input[type=submit]').click();
    await t.settle();
    await t.shot('N03', 'The plan in Dutch');
  });
  await t.step('N04', 'Schedule form in Dutch', async () => {
    await t.go(`${P}/reporter/schedules/new`);
    await t.shot('N04', 'Time zone and query help in Dutch');
  });
}

fs.mkdirSync(OUT, { recursive: true });
fs.writeFileSync(BUNDLE, JSON.stringify({
  format_version: 1,
  templates: [
    { name: 'Issue list', content: '<h1>Issue list from a bundle</h1>', output: 'combined' },
    { name: 'Walk bundle report', content: '<h1>{{ project.name }}</h1>', output: 'combined' }
  ]
}, null, 2));
const summary = [];
for (const browserName of BROWSERS) {
  for (const width of WIDTHS) {
    if (process.env.WALK_RESEED !== '0') reseed();
    const t = new Walker(browserName, width, OUT);
    await t.start();
    await walk(t);
    await dutch(t);
    const records = await t.done();
    summary.push({ browserName, width, steps: records.length,
                   failed: records.filter(r => r.failed).map(r => `${r.step}: ${r.failed}`),
                   jsErrors: records.flatMap(r => (r.errors || []).map(e => `${r.step}: ${e}`)),
                   sideways: records.filter(r => r.sidewaysScroll).map(r => r.step) });
  }
}
fs.writeFileSync(path.join(OUT, 'summary.json'), JSON.stringify(summary, null, 2) + '\n');
console.log(JSON.stringify(summary, null, 2));
console.log(`walked ${BASE}; screenshots and records in ${OUT}`);

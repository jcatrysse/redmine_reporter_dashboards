// The UX walkthrough of redmine_reporter_dashboards, as a person uses it.
// How to run it, and what it needs, is in README.md next to this file.
//
//   node test/walkthrough/walk.mjs                       # chromium+firefox, 1366 and 400 px
//   WALK_BROWSERS=firefox WALK_WIDTHS=400 node test/walkthrough/walk.mjs
//   WALK_PARTS=dutch WALK_RESEED=0 node test/walkthrough/walk.mjs   # one part only
//
// Each browser/width pair starts from a reseeded database (WALK_RESEED=0 skips that), walks
// every page and workflow below as the user who would, and writes screenshots plus a JSON
// record per page to WALK_OUT (default tmp/walkthrough). The step ids are the ones the audit
// report cites.
import fs from 'node:fs';
import path from 'node:path';
import { Walker, BASE, reseed } from './lib.mjs';

const OUT = process.env.WALK_OUT || 'tmp/walkthrough';
const BROWSERS = (process.env.WALK_BROWSERS || 'chromium,firefox').split(',');
const WIDTHS = (process.env.WALK_WIDTHS || '1366,400').split(',').map(Number);
const PARTS = (process.env.WALK_PARTS || 'walk,dutch').split(',');
const P = '/projects/harbour';

// The id of a template, found the way a person finds it: by its name in the list.
async function templateHref(t, name, project = P) {
  await t.go(`${project}/reporter/templates`);
  const link = t.page.locator('#content table.list a', { hasText: name }).first();
  return link.getAttribute('href');
}

async function revealOptions(t, block) {
  const box = t.page.locator(`#reporter-block-${block}`);
  await box.hover();
  await box.locator('.reporter-report-options').click({ force: true });
  await t.page.waitForSelector(`#${block}-settings form`, { timeout: 5000 });
}

async function walk(t) {
  // ------------------------------------------------------------------ A. project dashboard
  await t.login('admin');
  await t.step('A01', 'Empty project dashboard', async () => {
    await t.go(`${P}/reporter`);
    await t.shot('A01', 'Empty dashboard: the only content is "No data to display"');
  });
  await t.step('A02', 'Settings gear on an empty dashboard', async () => {
    await t.page.click('#reporter-dashboard-settings-toggle');
    await t.page.waitForTimeout(400);
    const visible = await t.page.locator('#reporter-dashboard-settings').isVisible().catch(() => false);
    await t.shot('A02', 'The gear was clicked on a dashboard that has no saved tab yet', { settingsBoxVisible: visible });
  });
  await t.step('A03', 'Add an issue report block', async () => {
    await t.page.selectOption('#reporter-block-select', 'report_by_issues');
    await t.settle();
    await t.shot('A03', 'A report block straight after "Add:": not set up yet, options icon only on hover');
  });
  await t.step('A04', 'Configure the report block', async () => {
    await revealOptions(t, 'report_by_issues');
    await t.shot('A04', 'The report block options: query and template');
    const select = t.page.locator('select[name="settings[report_by_issues][report_template_id]"]');
    const offered = await select.locator('option').allInnerTexts();
    await select.selectOption({ label: 'Issue list' });
    await t.page.locator('#report_by_issues-settings input[type=submit]').click();
    await t.settle();
    await t.page.waitForTimeout(1500);
    await t.shot('A05', 'The configured report block', { templatesOffered: offered });
  });
  await t.step('A06', 'Add a core block and a spent time report', async () => {
    await t.page.selectOption('#reporter-block-select', 'issuequery');
    await t.settle();
    await t.page.selectOption('#reporter-block-select', 'report_by_spent_time');
    await t.settle();
    const moves = await t.page.locator('.reporter-move-controls a').count();
    await t.shot('A06', 'Three blocks; moving is by arrow links, not drag and drop as on My page', { moveLinks: moves });
  });
  await t.step('A07', 'Move a block', async () => {
    const first = t.page.locator('.reporter-move-controls a').first();
    const title = await first.getAttribute('title');
    await t.page.locator('.mypage-box').first().hover();
    await first.click({ force: true });
    await t.settle();
    await t.shot('A07', `After pressing "${title}" on the first block`);
  });
  await t.step('A08', 'Dashboard settings box', async () => {
    await t.go(`${P}/reporter#reporter-dashboard-settings`);
    await t.page.click('#reporter-dashboard-settings-toggle');
    await t.page.waitForTimeout(300);
    if (!(await t.page.locator('#reporter-dashboard-settings').isVisible())) {
      await t.page.click('#reporter-dashboard-settings-toggle');
    }
    await t.shot('A08', 'The dashboard settings box opened with the gear');
  });
  await t.step('A09', 'Add a dashboard tab', async () => {
    await t.page.click('#reporter-tab-add');
    await t.settle();
    await t.shot('A09', 'The "Add tab" form');
    await t.page.fill('#reporter_project_tab_title', 'Fieldwork');
    await t.page.locator('#reporter-dashboard-settings input[type=submit]').first().click();
    await t.settle();
    await t.shot('A10', 'After adding the tab "Fieldwork"');
  });
  await t.step('A11', 'Remove a block', async () => {
    await t.go(`${P}/reporter`);
    const box = t.page.locator('.mypage-box').first();
    await box.hover();
    await box.locator('a.icon-close').click({ force: true });
    await t.settle();
    await t.shot('A11', 'After the close icon of the first block: removed without a question', { dialog: t.lastDialog || null });
    t.lastDialog = null;
  });
  await t.step('A12', 'Dashboards-only subproject', async () => {
    await t.go(`${P}-north/reporter`);
    const offered = await t.page.locator('#reporter-block-select option').allInnerTexts();
    await t.shot('A12', 'North quay has only the dashboards module: what "Add:" offers', { blocksOffered: offered });
    if (offered.includes('Issue report')) {
      await t.page.selectOption('#reporter-block-select', 'report_by_issues');
      await t.settle();
      await revealOptions(t, 'report_by_issues');
      const templates = await t.page.locator('select[name="settings[report_by_issues][report_template_id]"] option').allInnerTexts();
      await t.shot('A12b', 'North quay: the report block added anyway, and what its options offer', { templatesOffered: templates });
    }
  });
  await t.step('A13', 'Module off', async () => {
    await t.go('/projects/plain');
    await t.shot('A13', 'Office move: neither module, no "Project dashboard" item');
    await t.go('/projects/plain/reporter');
    await t.shot('A14', 'Office move: the dashboard URL with the module off');
  });

  await t.login('reader');
  await t.step('A15', 'Dashboard as a reader', async () => {
    await t.go(`${P}/reporter`);
    await t.shot('A15', 'Reader (view permission only): no Add, no gear, no block icons');
  });
  await t.login('viewer');
  await t.step('A16', 'Dashboard as a member without the permission', async () => {
    await t.go(P);
    await t.shot('A16', 'Viewer (core Reporter role only): no "Project dashboard" item');
    await t.go(`${P}/reporter`);
    await t.shot('A17', 'Viewer opens the dashboard URL directly');
  });
  await t.login('outsider');
  await t.step('A18', 'Dashboard as a non-member', async () => {
    await t.go(`${P}/reporter`);
    await t.shot('A18', 'Outsider opens the dashboard URL directly');
  });

  // ------------------------------------------------------------------ B. My page
  await t.login('admin');
  await t.step('B01', 'My page report block', async () => {
    await t.go('/my/page');
    const offered = await t.page.locator('#block-select option').allInnerTexts();
    await t.page.selectOption('#block-select', 'report_by_issues');
    await t.settle();
    await t.page.waitForTimeout(800);
    await t.shot('B01', 'My page after adding the plugin\'s "Issue report" block', { blocksOffered: offered });
  });
  await t.login('manager');
  await t.step('B02', 'My page with an old-style block', async () => {
    await t.go('/my/page');
    await t.shot('B02', 'Manager\'s My page: a report block that still points at a reporter template id');
  });

  // ------------------------------------------------------------------ C. project settings tab
  await t.login('admin');
  await t.step('C01', 'Settings tab, both modules', async () => {
    await t.go(`${P}/settings/reporter_dashboards`);
    await t.shot('C01', 'Settings → Reports and dashboards, both modules on');
  });
  await t.step('C02', 'Settings tab, dashboards only', async () => {
    await t.go(`${P}-north/settings/reporter_dashboards`);
    await t.shot('C02', 'Settings → Reports and dashboards, only the dashboards module on');
  });
  await t.login('reader');
  await t.step('C03', 'Settings as a reader', async () => {
    await t.go(`${P}/settings`);
    await t.shot('C03', 'Reader opens project settings');
  });

  // ------------------------------------------------------------------ D. templates
  await t.login('manager');
  await t.step('D01', 'Template list', async () => {
    await t.go(`${P}/reporter/templates`);
    const checkboxes = await t.page.locator('#content table.list input[type=checkbox]').count();
    await t.shot('D01', 'Report templates of the project', { rowCheckboxes: checkboxes });
  });
  await t.step('D02', 'New template', async () => {
    await t.page.click('#content .contextual a.icon-add');
    await t.settle();
    const radios = await t.page.locator('input[name="template[visibility]"]').count();
    const projectField = await t.page.locator('[name="template[project_id]"]').count();
    await t.shot('D02', 'New report template: the gallery and the form', { visibilityChoices: radios, projectField });
  });
  await t.step('D03', 'New from a starter', async () => {
    await t.page.locator('a', { hasText: 'Report with charts' }).first().click();
    await t.settle();
    await t.shot('D03', 'The form after choosing the "Report with charts" starter');
    await t.page.fill('#template_name', 'Harbour charts');
    await t.page.fill('#template_description', 'Status, assignee and monthly trend charts');
    await t.page.locator('#reporter-template-form input[name=commit]').click();
    await t.settle();
    await t.page.waitForTimeout(1500);
    await t.shot('D04', 'Where Create lands: the rendered report');
  });
  await t.step('D05', 'Show page: way back', async () => {
    const back = await t.page.locator('#content a', { hasText: /Report templates|Back/ }).count();
    await t.page.setViewportSize({ width: t.width, height: 900 });
    await t.page.screenshot({ path: path.join(t.dir, 'D05.png') });
    t.records.push({ step: 'D05', caption: 'Top of the show page: no link back to the list', user: t.user,
                     ...(await t.facts()), linksBackToList: back });
  });
  await t.step('D06', 'Edit and preview', async () => {
    await t.page.click('#content .contextual a.icon-edit');
    await t.settle();
    await t.shot('D06', 'Edit page of a project template');
    await t.page.locator('#reporter-template-form input[name=preview]').click();
    await t.settle();
    await t.page.waitForTimeout(1500);
    await t.shot('D07', 'Preview, rendered under the editor');
  });
  await t.step('D08', 'Linter and validation', async () => {
    const content = await t.page.inputValue('#template_content');
    await t.page.fill('#template_content', content + '\n{% for x in %}\n');
    await t.page.fill('#template_name', '');
    await t.page.locator('#reporter-template-form input[name=commit]').click();
    await t.settle();
    const kept = (await t.page.inputValue('#template_content')).includes('{% for x in %}');
    await t.shot('D08', 'Save with an empty name and a broken tag: errors and the lint panel', { typedContentKept: kept });
  });
  await t.step('D09', 'PDF download', async () => {
    const href = await templateHref(t, 'Issue list');
    await t.go(href);
    const [download] = await Promise.all([
      t.page.waitForEvent('download', { timeout: 60000 }),
      t.page.locator('#content .contextual a.icon-download').click()
    ]);
    const file = path.join(t.dir, 'D09-' + download.suggestedFilename());
    await download.saveAs(file);
    await t.shot('D09', 'Download as PDF from the show page', { download: download.suggestedFilename(), bytes: fs.statSync(file).size });
    fs.unlinkSync(file);
  });
  await t.step('D10', 'Per-issue template', async () => {
    const href = await templateHref(t, 'Issue sheet');
    await t.go(href);
    await t.shot('D10', 'A per-issue template opened from the list: no way to pick an issue');
  });
  await t.step('D11', 'Export', async () => {
    const href = await templateHref(t, 'Issue list');
    await t.go(`${href}/edit`);
    const [download] = await Promise.all([
      t.page.waitForEvent('download', { timeout: 30000 }),
      t.page.locator('#content .contextual a', { hasText: 'Export' }).click()
    ]);
    const file = path.join(t.dir, 'export.json');
    await download.saveAs(file);
    t.records.push({ step: 'D11', caption: 'Export from the edit page', user: t.user, download: download.suggestedFilename() });
  });
  await t.step('D12', 'GUI import', async () => {
    await t.go(`${P}/reporter/templates`);
    await t.page.setInputFiles('#file', path.join(t.dir, 'export.json'));
    await t.page.locator('#import-template input[type=submit]').click();
    await t.settle();
    await t.shot('D12', 'After importing the exported file: lands in the editor, private, same name');
    const bundle = path.join(t.out, 'bundle-all.json');
    if (fs.existsSync(bundle)) {
      await t.go(`${P}/reporter/templates`);
      await t.page.setInputFiles('#file', bundle);
      await t.page.locator('#import-template input[type=submit]').click();
      await t.settle();
      await t.shot('D13', 'Importing a multi-template bundle in the GUI');
    }
  });
  await t.step('D14', 'Delete', async () => {
    await t.go(`${P}/reporter/templates`);
    const row = t.page.locator('#content table.list tr', { hasText: 'Harbour charts' });
    await row.locator('a.icon-del').click();
    await t.settle();
    await t.shot('D14', 'After deleting a template from the list', { dialog: t.lastDialog || null });
    t.lastDialog = null;
  });
  await t.step('D15', 'Global template from a project, as manager', async () => {
    await t.go(`${P}/reporter/templates`);
    const row = t.page.locator('#content table.list tr', { hasText: 'Open work by status' });
    await t.shot('D15', 'Manager: the global template is listed without Edit', { editLinks: await row.locator('a.icon-edit').count() });
  });
  await t.login('admin');
  await t.step('D16', 'Global template edited from a project', async () => {
    const href = await templateHref(t, 'Open work by status');
    await t.go(`${href}/edit`);
    await t.shot('D16', 'Admin edits the global template from the project: nothing says it is global');
  });
  await t.login('reader');
  await t.step('D17', 'Templates as a reader', async () => {
    await t.go(`${P}/reporter/templates`);
    await t.shot('D17', 'Reader: the list, with no New, Edit or Import');
    await t.go(`${P}/reporter/templates/new`);
    await t.shot('D18', 'Reader opens the new-template URL');
  });
  await t.login('viewer');
  await t.step('D19', 'Templates without the permission', async () => {
    await t.go(`${P}/reporter/templates`);
    await t.shot('D19', 'Viewer opens the template list URL');
  });
  await t.login('admin');
  await t.step('D20', 'Templates with the module off', async () => {
    await t.go(`${P}-north/reporter/templates`);
    await t.shot('D20', 'North quay (reports module off): the template list URL');
  });

  // ------------------------------------------------------------------ E. global templates, Administration
  await t.step('E01', 'Administration → Reports', async () => {
    await t.go('/admin/reporter_dashboards');
    await t.shot('E01', 'Administration → Reports, templates tab');
  });
  await t.step('E02', 'New global template', async () => {
    await t.go('/admin/reporter_dashboards/templates/new');
    await t.shot('E02', 'New global template');
    await t.page.fill('#template_name', 'Company status table');
    await t.page.fill('#template_content', '<h1>{{ project.name }}</h1>');
    await t.page.locator('#reporter-template-form input[name=commit]').click();
    await t.settle();
    await t.shot('E03', 'Where Create lands for a global template');
  });
  await t.step('E04', 'Edit global template in Administration', async () => {
    await t.go('/admin/reporter_dashboards');
    await t.page.locator('#content table.list a', { hasText: 'Open work by status' }).first().click();
    await t.settle();
    const label = await t.page.locator('label[for=preview_project_id]').innerText().catch(() => null);
    await t.shot('E04', 'Edit global template: "Project" select between Preview and Cancel', { bottomFieldLabel: label });
    await t.page.selectOption('#preview_project_id', { label: 'Harbour survey 2026' }).catch(() => {});
    await t.page.locator('#reporter-template-form input[name=commit]').click();
    await t.settle();
    await t.shot('E05', 'After Save with "Harbour survey 2026" in the bottom select: still Global');
  });
  for (const tab of ['schedules', 'mail_sends', 'share_links']) {
    await t.step(`E06-${tab}`, `Administration → Reports, ${tab}`, async () => {
      await t.go(`/admin/reporter_dashboards?tab=${tab}`);
      await t.shot(`E06-${tab}`, `Administration → Reports, ${tab} tab`);
    });
  }
  await t.step('E07', 'Preflight', async () => {
    await t.go('/admin/reporter_dashboards/preflight');
    await t.shot('E07', 'Administration → Render preflight');
  });
  await t.step('E08', 'Global template inside a project', async () => {
    await t.go(`${P}/reporter/templates`);
    await t.shot('E08', 'The project list with the global templates');
  });

  // ------------------------------------------------------------------ F. share links
  await t.login('manager');
  let shareUrl = null;
  await t.step('F01', 'Share links', async () => {
    const href = await templateHref(t, 'Issue list');
    await t.go(href);
    await t.page.locator('#content .contextual a.icon-link').click();
    await t.settle();
    await t.shot('F01', 'Share links of a template, none yet');
    await t.page.locator('#content a', { hasText: 'New share link' }).click();
    await t.settle();
    await t.shot('F02', 'New share link form');
    await t.page.fill('#purpose', 'Weekly client update');
    await t.page.fill('#expires_in_days', '7');
    await t.page.check('#public_link').catch(() => {});
    await t.page.locator('#content form input[type=submit]').click();
    await t.settle();
    shareUrl = await t.page.locator('#content input[readonly], #content code').first().evaluate(e => e.value || e.innerText).catch(() => null);
    await t.shot('F03', 'After creating a share link', { shareUrl: shareUrl ? 'shown' : 'not found' });
  });
  await t.step('F04', 'Share link opened by a stranger', async () => {
    if (!shareUrl || !shareUrl.includes('/reporter/s/')) throw new Error('no share URL on the page');
    await t.login('anonymous');
    // A share link answers with the document itself, so the browser downloads it.
    const [download] = await Promise.all([
      t.page.waitForEvent('download', { timeout: 60000 }),
      t.page.goto(BASE + shareUrl.replace(/^https?:\/\/[^/]+/, '')).catch(() => null)
    ]);
    t.records.push({ step: 'F04', caption: 'The share link opened without an account', user: t.user,
                     download: download.suggestedFilename() });
  });

  // ------------------------------------------------------------------ G. ad-hoc mail
  await t.login('manager');
  await t.step('G01', 'Send by e-mail', async () => {
    const href = await templateHref(t, 'Issue list');
    await t.go(href);
    await t.page.locator('#content .contextual a.icon-email').click();
    await t.settle();
    await t.shot('G01', 'Send report by e-mail');
    await t.page.selectOption('#recipient_user_ids', { label: 'Ruben Reader' });
    await t.page.locator('#content form input[type=submit]').click();
    await t.settle();
    await t.page.waitForTimeout(1000);
    await t.shot('G02', 'Where Send lands');
  });

  // ------------------------------------------------------------------ H. schedules
  await t.step('H01', 'Schedules', async () => {
    await t.go(`${P}/reporter/schedules`);
    await t.shot('H01', 'Report schedules, none yet');
    await t.page.locator('#content .contextual a').first().click();
    await t.settle();
    const templates = await t.page.locator('#schedule_template_id option').allInnerTexts();
    await t.shot('H02', 'New schedule form', { templatesOffered: templates });
    await t.page.selectOption('#schedule_template_id', { label: 'Issue list' });
    await t.page.selectOption('#schedule_repeat', 'weekly');
    await t.page.fill('#schedule_start_date', '2026-12-21');
    await t.page.selectOption('#schedule_recipient_user_ids', { label: 'Ruben Reader' });
    await t.page.locator('#reporter-schedule-form input[name=commit]').click();
    await t.settle();
    await t.shot('H03', 'Where Create lands for a schedule');
    const test = t.page.locator('#content input[type=submit], #content button', { hasText: /test/i }).first();
    if (await test.count()) {
      await test.click();
      await t.settle();
      await t.page.waitForTimeout(1000);
      await t.shot('H04', 'After "Send a test"');
    }
  });
}

// ------------------------------------------------------------------ N. Dutch words
async function dutch(t) {
  await t.login('beheerder');
  for (const [step, url, caption] of [
    ['N01', `${P}/reporter`, 'Projectdashboard in het Nederlands'],
    ['N02', `${P}/settings/reporter_dashboards`, 'Instellingen → rapporten, in het Nederlands'],
    ['N03', `${P}/reporter/templates/new`, 'Nieuw rapportsjabloon, in het Nederlands'],
    ['N04', `${P}/reporter/schedules/new`, 'Nieuwe planning, in het Nederlands']
  ]) {
    await t.step(step, caption, async () => {
      await t.go(url);
      const english = await t.page.evaluate(() => {
        const words = /\b(Report templates|New report template|Report schedules|Sent reports|Dashboard tabs|Start from an example|Insert a chart|Template reference|Extra lists|Render as|Time zone|Recipients)\b/g;
        return [...new Set((document.querySelector('#content').innerText.match(words) || []))];
      });
      await t.shot(step, caption, { englishLeftOnPage: english });
    });
  }
}

fs.mkdirSync(OUT, { recursive: true });
const summary = [];
for (const browserName of BROWSERS) {
  for (const width of WIDTHS) {
    if (process.env.WALK_RESEED !== '0') reseed();
    const t = new Walker(browserName, width, OUT);
    await t.start();
    if (PARTS.includes('walk')) await walk(t);
    if (PARTS.includes('dutch')) await dutch(t);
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

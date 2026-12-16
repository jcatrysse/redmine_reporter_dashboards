// The round-1 walk (docs/audit/ux-walkthrough-2026-12-16.md, "Round 1"): the workflows the
// thirteen round-1 fixes changed or added, walked as a person through the visible controls,
// with the data of seed.rb. Like walk.mjs it records rather than asserts; a step that cannot
// be done is recorded as failed, and that failure is the finding.
//
//   WALK_URL=http://127.0.0.1:3000 WALK_REDMINE_DIR=/path/to/redmine WALK_OUT=tmp/round1 \
//     node test/walkthrough/round1.mjs
//
// WALK_WIDTHS defaults to 1366,1024,400 here: the report page and the dashboard are used on
// a phone, and 1024 is the narrow laptop.
import fs from 'node:fs';
import path from 'node:path';
import { Walker, BASE, reseed } from './lib.mjs';

const OUT = process.env.WALK_OUT || 'tmp/round1';
const BROWSERS = (process.env.WALK_BROWSERS || 'chromium,firefox').split(',');
const WIDTHS = (process.env.WALK_WIDTHS || '1366,1024,400').split(',').map(Number);
const P = '/projects/harbour';

// What a step needs to know beyond the shared facts.
async function measure(t, js) {
  return t.page.evaluate(js);
}

// Settings, then the "Reports and dashboards" tab, which loads its lists when it is opened.
async function openSettingsTab(t) {
  await t.go(`${P}/settings`);
  await t.page.click('#tab-reporter_dashboards');
  await t.page.waitForSelector('#tab-content-reporter_dashboards h3', { timeout: 10000 });
}

async function openTemplateFromSettings(t, name) {
  await openSettingsTab(t);
  await t.page.locator('#tab-content-reporter_dashboards table.list a', { hasText: name }).first().click();
  await t.settle();
}

// The issue list of Harbour itself, without its subproject (which has no reports module).
const OWN_ISSUES = `${P}/issues?set_filter=1&f[]=subproject_id&op[subproject_id]=!*&sort=id`;

async function ownIssueIds(t, count) {
  await t.go(OWN_ISSUES);
  const ids = await t.page.locator('table.issues tr.issue').evaluateAll(rows => rows.map(r => r.id.replace('issue-', '')));
  return ids.slice(0, count);
}

async function walk(t) {
  // --- UX-07 / UX-08: the report page's selection, reached from Settings ---------------------
  await t.login('manager');
  await t.step('R01', 'Per-issue template opened from Settings', async () => {
    await openTemplateFromSettings(t, 'Issue sheet');
    await t.shot('R01', 'Issue sheet from its list: the selection form above the refusal', {
      selectionForm: await t.page.locator('form#reporter-report-selection').count(),
      frames: await t.page.locator('#content iframe').count()
    });
  });
  await t.step('R02', 'Choose two issues and apply', async () => {
    const ids = await ownIssueIds(t, 2);
    await openTemplateFromSettings(t, 'Issue sheet');
    await t.page.fill('#issue_ids', ids.join(','));
    await t.page.locator('form#reporter-report-selection input[type=submit]').click();
    await t.settle();
    await t.shot('R02', `Two issues (${ids.join(', ')}): two documents`, {
      frames: await t.page.locator('#content iframe').count(),
      download: await t.page.locator('#content > .contextual a.icon-download').getAttribute('href').catch(() => null)
    });
  });
  await t.step('R03', 'A saved query on a combined report', async () => {
    await openTemplateFromSettings(t, 'Issue list');
    const options = await t.page.locator('#query_id option').allInnerTexts();
    if (options.length > 1) {
      await t.page.selectOption('#query_id', { index: 1 });
      await t.page.locator('form#reporter-report-selection input[type=submit]').click();
      await t.settle();
    }
    await t.shot('R03', 'Issue list with the first saved query applied', { queriesOffered: options });
  });
  await t.step('R04', 'Back to the list through the heading', async () => {
    await t.page.locator('#content h2 a').first().click();
    await t.settle();
    await t.shot('R04', 'The heading link leads back to Report templates');
  });

  // --- UX-07: the issue page and the issue list's context menu -------------------------------
  await t.step('R05', 'Issue page sidebar', async () => {
    const [first] = await ownIssueIds(t, 1);
    await t.go(`/issues/${first}`);
    const entries = await t.page.locator('#sidebar ul.reporter-issue-reports a').allInnerTexts();
    await t.shot('R05', 'The issue page offers the issue templates in the sidebar', { reportEntries: entries });
    // Below core's breakpoint the sidebar lives in the menu behind the header's button.
    if (t.width < 900) {
      await t.page.click('#header .mobile-toggle-button');
      await t.page.locator('.flyout-menu ul.reporter-issue-reports a', { hasText: 'Issue sheet' }).click();
    } else {
      await t.page.locator('#sidebar ul.reporter-issue-reports a', { hasText: 'Issue sheet' }).click();
    }
    await t.settle();
    await t.shot('R05b', 'Issue sheet for that one issue', {
      frames: await t.page.locator('#content iframe').count()
    });
  });
  await t.step('R06', 'Issue list context menu', async () => {
    await t.go(OWN_ISSUES);
    const rows = t.page.locator('table.issues tr.issue');
    for (let i = 0; i < 3; i++) await rows.nth(i).locator('td.checkbox input').check();
    // Not on a link: core leaves a right-click on a link to the browser's own menu.
    await rows.nth(0).locator('td.status').click({ button: 'right' });
    await t.page.waitForSelector('#context-menu', { state: 'visible', timeout: 5000 });
    const menu = await t.page.locator('#context-menu > ul > li > a').allInnerTexts();
    await t.page.locator('#context-menu a.submenu', { hasText: 'Reports' }).hover();
    await t.page.waitForTimeout(300);
    await t.shot('R06', 'Three issues selected, the Reports folder open', { contextMenu: menu });
    await t.page.locator('#context-menu a.reporter-issue-report', { hasText: 'Issue sheet' }).click();
    await t.settle();
    await t.shot('R06b', 'Issue sheet for the three selected issues', {
      frames: await t.page.locator('#content iframe').count()
    });
  });
  await t.login('viewer');
  await t.step('R07', 'Issue page without the reports permission', async () => {
    const [first] = await ownIssueIds(t, 1);
    if (first) await t.go(`/issues/${first}`);
    await t.shot('R07', 'No Reports section for a member without the permission', {
      reportEntries: await t.page.locator('#sidebar ul.reporter-issue-reports a').count()
    });
  });

  // --- UX-50 and the schedule recipients -----------------------------------------------------
  await t.login('manager');
  await t.step('R08', 'New schedule: templates and recipients offered', async () => {
    await openSettingsTab(t);
    await t.page.locator('#tab-content-reporter_dashboards a.icon-add', { hasText: 'New schedule' }).click();
    await t.settle();
    await t.shot('R08', 'The template select lists the global template; recipients may view reports', {
      templatesOffered: await t.page.locator('#schedule_template_id option').allInnerTexts(),
      recipientsOffered: await t.page.locator('#schedule_recipient_user_ids option').allInnerTexts()
    });
  });
  await t.step('R09', 'Schedule a global template', async () => {
    await t.page.selectOption('#schedule_template_id', { label: 'Open work by status (Global)' });
    await t.page.selectOption('#schedule_repeat', 'weekly');
    await t.page.locator('#reporter-schedule-form input[type=submit]').first().click();
    await t.settle();
    await t.shot('R09', 'The schedule with the global template is saved');
  });

  // --- UX-22 / UX-30: the dashboards-only project, as the administrator (as in the audit) ------
  await t.login('admin');
  await t.step('R10', 'Add on a dashboards-only project', async () => {
    await t.go('/projects/harbour-north/reporter');
    await t.shot('R10', 'North quay: Add offers no report block', {
      blocksOffered: await t.page.locator('#reporter-block-select option').allInnerTexts(),
      gear: await t.page.locator('#reporter-dashboard-settings-toggle').count()
    });
  });
  await t.step('R11', 'Settings of a dashboards-only project', async () => {
    await t.go('/projects/harbour-north/settings');
    await t.shot('R11', 'North quay settings: no Reports and dashboards tab', {
      tabs: await t.page.locator('#content .tabs a').allInnerTexts()
    });
  });

  // --- UX-20 / UX-21: the dashboard's own controls --------------------------------------------
  await t.step('R12', 'Gear on a dashboard never written to', async () => {
    await t.go('/projects/fleet/reporter');
    await t.shot('R12', 'Fleet dashboard before its first write: gear drawn only when it opens something', {
      gear: await t.page.locator('#reporter-dashboard-settings-toggle').count(),
      addTab: await t.page.locator('#reporter-tab-add').count()
    });
  });
  await t.login('manager');
  await t.step('R13', 'Dashboard with blocks', async () => {
    await t.go(`${P}/reporter`);
    if (await t.page.locator('#reporter-project-page .mypage-box').count() === 0) {
      // Choosing a block submits the form; wait for the page it lands on.
      await Promise.all([t.page.waitForNavigation(), t.page.selectOption('#reporter-block-select', 'issuesassignedtome')]);
      await t.settle();
    }
    const sizes = await measure(t, () => ({
      tabsWidth: (document.querySelector('#reporter-dashboard-tabs') || {}).offsetWidth || 0,
      addTabVisible: !!(document.querySelector('#reporter-tab-add') || {}).offsetWidth,
      firstBoxWidth: (document.querySelector('#reporter-project-page .mypage-box') || {}).offsetWidth || 0
    }));
    await t.shot('R13', 'Harbour dashboard: tabs and the first block keep their width', sizes);
  });

  // --- UX-05 and the Global marker ------------------------------------------------------------
  await t.login('admin');
  await t.step('R14', 'Global template in Administration', async () => {
    await t.go('/admin/reporter_dashboards');
    await t.page.locator('#tab-content-templates a', { hasText: 'Open work by status' }).first().click();
    await t.settle();
    await t.shot('R14', 'The preview project is labelled as the preview\'s data source', {
      previewLabel: await t.page.locator('label[for=preview_project_id]').innerText().catch(() => null)
    });
  });
  await t.step('R15', 'Global template from a project', async () => {
    await openTemplateFromSettings(t, 'Open work by status');
    await t.shot('R15', 'Opened from Harbour: the heading says Global');
  });

  // --- UX-01 / UX-02 on a schedule and on mail ------------------------------------------------
  await t.login('manager');
  await t.step('R16', 'Sent reports', async () => {
    await openSettingsTab(t);
    await t.page.locator('#tab-content-reporter_dashboards a', { hasText: 'Sent reports' }).click();
    await t.settle();
    await t.shot('R16', 'Sent reports: Settings marked, a title that names the page');
  });
}

async function dutch(t) {
  await t.login('beheerder');
  await t.step('R17', 'Report page in Dutch', async () => {
    await openTemplateFromSettings(t, 'Issue list');
    await t.shot('R17', 'The selection form and the heading in Dutch');
  });
  await t.step('R18', 'Issue page in Dutch', async () => {
    const [first] = await ownIssueIds(t, 1);
    await t.go(`/issues/${first}`);
    await t.shot('R18', 'The Reports section of the sidebar in Dutch', {
      sidebarHeadings: await t.page.locator('#sidebar h3').allInnerTexts()
    });
  });
}

fs.mkdirSync(OUT, { recursive: true });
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

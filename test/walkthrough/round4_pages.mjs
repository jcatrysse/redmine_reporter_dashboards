// Round 4: a capture of every page round 4 changes, as each role sees it, at each width and in
// each browser. Run on the base for the "before" shots and on the head for the "after" shots;
// the walk itself (the steps a person takes) is round4.mjs. This file only opens pages.
//
//   WALK_URL=http://127.0.0.1:3000 WALK_OUT=tmp/round4/before node test/walkthrough/round4_pages.mjs
//
// Needs seed.rb, round3_seed.rb and round4_seed.rb in the development database.
import { Walker } from './lib.mjs';

const OUT = process.env.WALK_OUT || 'tmp/round4/pages';
const BROWSERS = (process.env.WALK_BROWSERS || 'chromium,firefox').split(',');
const WIDTHS = (process.env.WALK_WIDTHS || '1366,1024,400').split(',').map(Number);

async function frameWidths(t) {
  return t.page.evaluate(() => [...document.querySelectorAll('iframe')].map(f => {
    const box = f.parentElement ? f.parentElement.getBoundingClientRect().width : null;
    return { frame: Math.round(f.getBoundingClientRect().width), box: box && Math.round(box) };
  }));
}

const PAGES = [
  // [step, user, path, caption]
  ['C01', 'admin', '/projects/harbour/settings/reporter_dashboards', 'Project settings, reports tab (admin)'],
  ['C02', 'manager', '/projects/harbour/settings/reporter_dashboards', 'Project settings, reports tab (manager)'],
  ['C03', 'reader', '/projects/harbour/settings/reporter_dashboards', 'Project settings, reports tab (reader)'],
  ['C04', 'admin', '/projects/harbour-north/settings', 'Settings of a project with only the dashboards module'],
  ['C05', 'admin', '/projects/harbour/settings/versions', 'Native: Project settings, Versions'],
  ['D01', 'admin', '/projects/harbour/reporter/templates', 'Templates page (admin)'],
  ['D02', 'manager', '/projects/harbour/reporter/templates', 'Templates page (manager)'],
  ['D03', 'viewer', '/projects/harbour/reporter/templates', 'Templates page (member without permissions)'],
  ['D04', 'admin', '/projects/harbour/reporter/templates/new', 'New template (admin)'],
  ['D05', 'manager', '/projects/harbour/reporter/templates/new', 'New template (manager)'],
  ['E01', 'admin', '/settings/plugin/redmine_reporter_dashboards', 'Plugin settings'],
  ['E02', 'admin', '/admin/reporter_dashboards/preflight', 'Preflight page'],
  ['E03', 'admin', '/admin', 'Administration menu'],
  ['E04', 'admin', '/admin/reporter_dashboards', 'Administration, Reports'],
  ['E05', 'admin', '/custom_fields', 'Native: Administration, Custom fields'],
  ['E06', 'admin', '/settings', 'Native: Administration, Settings tabs'],
  ['B01', 'admin', '/my/page', 'My page, wide list block'],
  ['B02', 'manager', '/my/page', 'My page, big list block (fails on the output limit)']
];

for (const browser of BROWSERS) {
  for (const width of WIDTHS) {
    const t = new Walker(browser, width, OUT);
    await t.start();
    let user = null;
    for (const [step, who, path, caption] of PAGES) {
      await t.step(step, caption, async () => {
        if (who !== user) { await t.login(who); user = who; }
        await t.go(path);
        if (step.startsWith('B')) await t.page.waitForTimeout(1500);
        await t.shot(step, caption, { frames: await frameWidths(t) });
      });
    }
    // The edit form of a global template, as an administrator and as a manager.
    for (const [step, who] of [['D06', 'admin'], ['D07', 'manager']]) {
      await t.step(step, `Edit a global template (${who})`, async () => {
        await t.login(who); user = who;
        await t.go('/projects/harbour/reporter/templates');
        const link = t.page.locator('tr', { hasText: 'Open work by status' }).locator('a.icon-edit').first();
        if (await link.count()) {
          await link.click();
          await t.settle();
        }
        await t.shot(step, `Edit a global template (${who})`);
      });
    }
    await t.done();
  }
}

// The settings gear on every configured report block (Jan, 2026-12-21), walked as a person
// through the visible controls, on the data of seed.rb and gear_seed.rb (the last one runs
// before every browser and width).
//
//   WALK_URL=http://127.0.0.1:3000 WALK_REDMINE_DIR=/path/to/redmine WALK_OUT=tmp/gear \
//     WALK_THEME=material node test/walkthrough/gear.mjs
//
// Unlike the older rounds it also CHECKS: each expectation is recorded with its answer, and
// the run ends with the ones that did not hold (exit code 1). WALK_THEME is '' (Redmine's
// default) or a theme directory; WALK_COLOR_SCHEME=dark asks for the dark colours.
//
// The scenarios (role, start, what the person expects to see):
//   P01 manager  Projects » Harbour » Project dashboard: a gear on each of the four report
//                blocks (chart, two lists, spent time, a report that cannot render), in the
//                same corner as the core block's
//   P02 manager  the chart's gear opens the form right under the title, with the stored
//                template and query chosen, and no private query
//   P03 manager  choose something else, Cancel: closed; after a reload nothing changed
//   P04 manager  another query, Save: the title names it, the block keeps its place, also
//                after a reload; the query link in the title opens the issue list
//   P05 manager  the template with two lists: the lists appear, are filled in, with a project
//                for one; Save: both lists show, no notice
//   P06 manager  back to the chart: no notice about the old lists, no error, same place
//   P07 manager  the template with ANOTHER list name: only that list is named as not chosen;
//                the gear fixes it
//   P08 manager  spent time: another template and query, over spent-time queries only
//   P09 manager  the report that cannot render: the gear replaces its template
//   P10 manager  template emptied: "not set up", still with a gear, which sets it again
//   P11 reader   the same dashboard: the reports, no gear anywhere, no settings link
//   P12 admin    not a member: the gear is there and saves
//   P13 manager / admin on a CLOSED project: no gear for the manager; admin has one
//   P15 manager  a query for another role, chosen by an administrator: it stays chosen without
//                its name, and changing the template alone does not clear it
//   P14 viewer   no Project dashboard in the menu
//   M01 manager  My page: a gear on both report blocks and on the core block
//   M02 manager  the gear opens right under the title, own private query offered; Cancel
//   M02b manager both report blocks: each gear opens its own form; a double click
//   M03 manager  another query and project, Save, reload
//   M04 manager  the template with two lists, then back to the chart: no notice, same place
//   M05 manager  spent time: another template, Save, reload
//   M06 manager  change without saving, reload the page: the form shows what is stored
//   M07 reader   My page is the reader's own: gear, change, save
//   M08 reader   the block was removed in another window: the gear reloads the page
//   M09 reader   the block added again: its form shows at once, after the save it has a gear
//   N01 beheerder (Dutch) both forms in Dutch; on My page a stored project that cannot be opened
//
// WALK_WIDTHS defaults to 1366,1024,400. WALK_ONLY=P01,P02 walks those steps alone.
import { execSync } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import { Walker, BASE } from './lib.mjs';

const OUT = process.env.WALK_OUT || 'tmp/gear';
const BROWSERS = (process.env.WALK_BROWSERS || 'chromium,firefox').split(',');
const WIDTHS = (process.env.WALK_WIDTHS || '1366,1024,400').split(',').map(Number);
const ONLY = process.env.WALK_ONLY ? process.env.WALK_ONLY.split(',') : null;
const REDMINE = process.env.WALK_REDMINE_DIR || '/opt/redmine70';

const BAR = 'Bar, created vs closed per month';
const LISTS = 'Weekly review';
const TEAM = 'Team meeting';
const ALL = 'Harbour, all issues';
const OPEN = 'Harbour, open issues';
const EVERYWHERE = 'All issues everywhere';

function seed() {
  const here = path.dirname(new URL(import.meta.url).pathname);
  execSync(`bundle exec rails runner ${here}/gear_seed.rb -e development`, { cwd: REDMINE, stdio: 'inherit' });
}

async function menuLink(t, cls) {
  const toggle = t.page.locator('.mobile-toggle-button');
  if (await toggle.isVisible()) {
    await toggle.click();
    const link = t.page.locator(`.flyout-menu a.${cls}`).first();
    if ((await link.count()) === 0) return false;
    await link.click();
  } else {
    // The Material theme moves both menus to a side navigation it builds after loading, and
    // hides core's; so take the one that is on screen.
    const menus = t.page.locator('#main-menu, #top-menu, [class*="sidenav"], .flyout-menu');
    const shown = menus.locator(`a.${cls}`).filter({ visible: true }).first();
    await shown.waitFor({ timeout: 3000 }).catch(() => {});
    const link = (await shown.count()) > 0 ? shown : t.page.locator(`#main-menu a.${cls}`).first();
    if ((await link.count()) === 0) return false;
    // Core's scrolling menu: press the right arrow until the item is on screen.
    for (let i = 0; i < 12; i += 1) {
      const arrow = t.page.locator('#main-menu .tabs-buttons .tab-right').first();
      if (!(await arrow.isVisible())) break;
      const box = await link.boundingBox();
      const buttons = await t.page.locator('#main-menu .tabs-buttons').first().boundingBox();
      if (box && box.x + box.width <= buttons.x) break;
      await arrow.click();
      await t.page.waitForTimeout(250);
    }
    await link.click();
  }
  await t.settle();
  return true;
}

async function openDashboard(t, project = 'Harbour survey 2026') {
  await t.go('/');
  await menuLink(t, 'projects');
  const link = t.page.locator('#content a', { hasText: project }).first();
  if ((await link.count()) === 0) { // a closed project is not in the default list
    const status = t.page.locator('#projects-index, #content').first();
    await status.waitFor();
    await t.go(`/projects?set_filter=1&f[]=status&op[status]==&v[status][]=5`);
  }
  await t.page.locator('#content a', { hasText: project }).first().click();
  await t.settle();
  return menuLink(t, 'reporter-project-page');
}

// One report block, on either page: its box, its form and what the title says.
class Block {
  constructor(t, page, name) {
    this.t = t;
    this.name = name;
    this.box = t.page.locator(`#${page === 'my' ? '' : 'reporter-'}block-${name}`);
    this.panel = t.page.locator(`#${name}-${page === 'my' ? 'options' : 'settings'}`);
  }

  gear() { return this.box.locator('.contextual a.icon-settings'); }

  title() { return this.box.locator('h3').first().innerText(); }

  select(key) { return this.box.locator(`select[name="settings[${this.name}][${key}]"]:visible`).first(); }

  chosen(key) { return this.select(key).evaluate(s => (s.selectedIndex < 0 ? '' : s.options[s.selectedIndex].text)); }

  async open() {
    // The gear toggles: with steps left out (WALK_ONLY) the form can still be open.
    if (!(await this.panel.isVisible())) {
      await this.gear().scrollIntoViewIfNeeded();
      await this.gear().click();
    }
    await this.select('report_template_id').waitFor({ state: 'visible' });
  }

  async save() {
    // The answer replaces the block: wait for the new one, not only for the response.
    await this.box.evaluate(node => node.setAttribute('data-walk-old', ''));
    const [response] = await Promise.all([
      this.t.page.waitForResponse(r => ['POST', 'PATCH'].includes(r.request().method())),
      this.box.locator('input[type=submit]:visible').first().click()
    ]);
    if (response.status() === 200) await this.box.and(this.t.page.locator(':not([data-walk-old])')).waitFor();
    await this.t.settle();
    return response.status();
  }

  async cancel(label = 'Cancel') { await this.panel.getByRole('link', { name: label }).click(); }

  // Every list of the form lies inside its own block, not over the one beside it.
  async inside() {
    const edge = await this.box.boundingBox();
    const lists = await this.panel.locator('select').filter({ visible: true }).all();
    for (const list of lists) {
      const box = await list.boundingBox();
      if (box.x < edge.x || box.x + box.width > edge.x + edge.width) return false;
    }
    return lists.length > 0;
  }

  // A list's project picker starts a line of its own under the list's query.
  async projectOnItsOwnLine(list) {
    const query = await this.select(`query_id_${list}`).boundingBox();
    const label = await this.select(`proj_id_${list}`).locator('xpath=..').boundingBox();
    return label.y >= query.y + query.height - 1;
  }

  // The form opens right under the title (as core's does), not under the report.
  async underTitle() {
    const title = await this.box.locator('h3').first().boundingBox();
    const first = await this.panel.locator('select').filter({ visible: true }).first().boundingBox();
    const gap = first.y - (title.y + title.height);
    return gap >= 0 && gap <= 100;
  }
}

async function run(browser, width) {
  seed();
  const t = new Walker(browser, width, OUT);
  await t.start();
  t.page.setDefaultTimeout(15000);
  const failed = [];
  let current = '';
  const check = (what, holds, seen = '') => {
    if (!holds) failed.push(`${current}: ${what}${seen === '' ? '' : ` (saw: ${String(seen).replace(/\s+/g, ' ').slice(0, 160)})`}`);
  };
  const step = async (id, caption, fn) => {
    if (ONLY && !ONLY.includes(id)) return;
    current = id;
    t.errors.length = 0;
    await t.step(id, caption, async () => { await fn(); await t.shot(id, caption); });
    const last = t.records[t.records.length - 1];
    if (last && last.step === id && last.failed) failed.push(`${id}: ${last.failed}`);
    if (t.errors.length) failed.push(`${id}: ${[...new Set(t.errors)].join(' | ')}`);
  };
  const order = () => t.page.locator('.mypage-box').evaluateAll(l => l.map(b => b.id).join(' '));
  const warnings = block => block.box.locator('p.warning').count();
  const frame = async block => {
    const content = await block.box.locator('iframe').first().getAttribute('srcdoc');
    return content.replace(/<style[\s\S]*?<\/style>/g, '');
  };
  const dash = name => new Block(t, 'project', name);
  const my = name => new Block(t, 'my', name);
  const myPage = async () => { await t.go('/'); await menuLink(t, 'my-page'); };
  const issues = 'report_by_issues';
  const REPORTS = [issues, `${issues}__1`, 'report_by_spent_time', `${issues}__2`];
  let place;

  if (!ONLY || ONLY.some(id => /^P(0|10)/.test(id))) {
    await t.login('manager');
    await openDashboard(t);
    place = await order();
  }
  await step('P01', 'project dashboard, manager: a gear on every report block', async () => {
    for (const name of REPORTS) check(`${name} has one visible gear`, (await dash(name).gear().count()) === 1 && await dash(name).gear().isVisible());
  });
  await step('P02', 'the gear of the plain chart opens its form', async () => {
    const b = dash(issues);
    await b.open();
    check('the form is right under the title', await b.underTitle());
    check('its lists stay inside the block', await b.inside());
    check('the stored template is chosen', (await b.chosen('report_template_id')) === BAR, await b.chosen('report_template_id'));
    check('the stored query is chosen', (await b.chosen('query_id')) === ALL, await b.chosen('query_id'));
    const names = await b.select('query_id').textContent();
    check('no private query is offered', !names.includes('My own list'));
    check('a roles query is offered', names.includes('Management list'));
    check('no sideways scroll', !(await t.facts()).sidewaysScroll);
    check('the lists stay inside the block', await b.inside());
  });
  await step('P03', 'change, cancel, reload: nothing changed', async () => {
    const b = dash(issues);
    if (!(await b.panel.isVisible())) await b.open();
    await b.select('report_template_id').selectOption({ label: LISTS });
    await b.select('query_id').selectOption({ label: OPEN });
    await b.cancel();
    check('the form is closed', !(await b.panel.isVisible()));
    check('the title is the old one', (await b.title()).includes(BAR), await b.title());
    await t.page.reload(); await t.settle();
    check('still the old one after a reload', (await b.title()).includes(BAR) && (await b.title()).includes(ALL), await b.title());
  });
  await step('P04', 'another query', async () => {
    const b = dash(issues);
    await b.open();
    await b.select('query_id').selectOption({ label: OPEN });
    check('saved', (await b.save()) === 200);
    check('the title names the new query', (await b.title()).includes(OPEN), await b.title());
    await t.page.reload(); await t.settle();
    check('also after a reload', (await b.title()).includes(OPEN) && (await b.title()).includes(BAR), await b.title());
    check('same place', (await order()) === place, await order());
    const link = b.box.locator('h3 a').first();
    const status = (await t.page.request.get(BASE + await link.getAttribute('href'))).status();
    check('the query link opens', status === 200, status);
  });
  await step('P05a', 'the template with two lists: its pickers', async () => {
    const b = dash(issues);
    await b.open();
    await b.select('report_template_id').selectOption({ label: LISTS });
    await b.select('query_id_lessons').selectOption({ label: ALL });
    check('a query with a project hides the project picker', (await b.select('proj_id_lessons').count()) === 0);
    await b.select('query_id_risks').selectOption({ label: EVERYWHERE });
    await b.select('proj_id_risks').selectOption({ label: 'Fleet maintenance' });
    check('no sideways scroll', !(await t.facts()).sidewaysScroll);
    check('the lists stay inside the block', await b.inside());
  });
  await step('P05b', 'the template with two lists, saved', async () => {
    const b = dash(issues);
    check('saved', (await b.save()) === 200);
    check('the title names the template', (await b.title()).includes(LISTS), await b.title());
    check('no notice', (await warnings(b)) === 0);
    check('90 lessons (with North quay) and 20 risks', /Lessons \(90\)[\s\S]*Open risks \(20\)/.test(await frame(b)));
  });
  await step('P06', 'back to the plain chart', async () => {
    const b = dash(issues);
    await b.open();
    check('the stored list is chosen', (await b.chosen('query_id_risks')) === EVERYWHERE);
    await b.select('report_template_id').selectOption({ label: BAR });
    check('the list pickers are gone', (await b.box.locator('fieldset:visible').count()) === 0);
    check('saved', (await b.save()) === 200);
    await t.page.reload(); await t.settle();
    check('the chart is back', (await b.title()).includes(BAR), await b.title());
    check('no notice', (await warnings(b)) === 0);
    check('same place', (await order()) === place, await order());
  });
  await step('P07', 'a template with another list name', async () => {
    const b = dash(issues);
    await b.open();
    await b.select('report_template_id').selectOption({ label: TEAM });
    check('saved', (await b.save()) === 200);
    const notices = await b.box.locator('p.warning').allInnerTexts();
    check('one notice, about To do', notices.length === 1 && notices[0].includes('To do'), notices.join(' / '));
    await b.open();
    check('the project of the list has its own line', await b.projectOnItsOwnLine('todo'));
    await t.shot('P07-open', 'a list without a query');
    await b.select('query_id_todo').selectOption({ label: OPEN });
    await b.save();
    check('the notice is gone', (await warnings(b)) === 0);
    await b.open();
    await b.select('report_template_id').selectOption({ label: BAR });
    await b.save();
  });
  await step('P08a', 'spent time: its form', async () => {
    const b = dash('report_by_spent_time');
    await b.open();
    check('the form is right under the title', await b.underTitle());
    check('its lists stay inside the block', await b.inside());
    check('the stored choices', (await b.chosen('report_template_id')) === 'Hours per activity' && (await b.chosen('query_id')) === 'All hours');
    check('no issue query', !(await b.select('query_id').textContent()).includes(ALL));
    check('no issue template', !(await b.select('report_template_id').textContent()).includes(BAR));
  });
  await step('P08b', 'spent time: another template and query', async () => {
    const b = dash('report_by_spent_time');
    await b.select('report_template_id').selectOption({ label: 'Number of time entries' });
    await b.select('query_id').selectOption({ label: 'Hours in Harbour' });
    check('saved', (await b.save()) === 200);
    await t.page.reload(); await t.settle();
    check('kept', /Number of time entries[\s\S]*Hours in Harbour/.test(await b.title()), await b.title());
    check('same place', (await order()) === place, await order());
  });
  await step('P09', 'a report that cannot render is replaced through its gear', async () => {
    const b = dash(`${issues}__2`);
    check('it says it cannot render', (await warnings(b)) === 1);
    await b.open();
    check('the form is right under the title', await b.underTitle());
    check('its lists stay inside the block', await b.inside());
    await b.select('report_template_id').selectOption({ label: BAR });
    check('saved', (await b.save()) === 200);
    check('it renders', (await b.box.locator('iframe').count()) === 1 && (await warnings(b)) === 0);
  });
  await step('P10', 'template emptied, then set again', async () => {
    const b = dash(`${issues}__2`);
    await b.open();
    await b.select('report_template_id').selectOption({ index: 0 });
    await b.save();
    check('not set up, with a gear', (await b.box.locator('iframe').count()) === 0 && await b.gear().isVisible());
    await b.open();
    await b.cancel();
    check('cancel closes it here too', !(await b.panel.isVisible()));
    await b.gear().click();
    await b.select('report_template_id').selectOption({ label: BAR });
    await b.save();
    check('it renders', (await b.box.locator('iframe').count()) === 1);
    check('same place', (await order()) === place, await order());
  });
  await step('P11', 'reader: the reports without a gear', async () => {
    await t.login('reader');
    await openDashboard(t);
    check('reports show', (await t.page.locator('.mypage-box iframe').count()) >= 3);
    check('no gear', (await t.page.locator('#content .icon-settings').count()) === 0);
    check('no settings link or container', !/report_settings|-settings"/.test(await t.page.locator('#reporter-project-page').innerHTML()));
  });
  await step('P12', 'admin, not a member: the gear saves', async () => {
    await t.login('admin');
    await openDashboard(t);
    const b = dash(issues);
    await b.open();
    check('no private query of somebody else', !(await b.select('query_id').textContent()).includes('My own list'));
    await b.select('query_id').selectOption({ label: 'Fleet, all issues' });
    check('saved', (await b.save()) === 200);
    check('the title names it', (await b.title()).includes('Fleet, all issues'), await b.title());
    await b.open();
  });
  await step('P15a', 'manager: a stored query of another role stays chosen', async () => {
    await t.login('admin');
    await openDashboard(t);
    let b = dash(issues);
    await b.open();
    await b.select('query_id').selectOption({ label: 'Auditors list (to these roles only)' });
    await b.save();
    check('admin sees its name', (await b.title()).includes('Auditors list'), await b.title());
    await t.login('manager');
    await openDashboard(t);
    b = dash(issues);
    await b.open();
    check('chosen, without its name', (await b.chosen('query_id')) === 'The current choice, which you cannot see', await b.chosen('query_id'));
    await b.select('report_template_id').selectOption({ label: LISTS });
  });
  await step('P15b', 'admin again: only the template changed', async () => {
    check('saved', (await dash(issues).save()) === 200);
    await t.login('admin');
    await openDashboard(t);
    const title = await dash(issues).title();
    check('the query is still there', title.includes(LISTS) && title.includes('Auditors list'), title);
  });
  await step('P13a', 'closed project, admin: a gear', async () => {
    await openDashboard(t, 'Old dock');
    const b = dash(issues);
    await b.open();
    await b.select('query_id').selectOption({ label: EVERYWHERE });
    check('saved', (await b.save()) === 200);
    check('the title names it', (await b.title()).includes(EVERYWHERE), await b.title());
  });
  await step('P13b', 'closed project, manager: no gear', async () => {
    await t.login('manager');
    await openDashboard(t, 'Old dock');
    check('the report shows', (await t.page.locator('.mypage-box iframe').count()) === 1);
    check('no gear on the block', (await t.page.locator('.mypage-box .icon-settings').count()) === 0);
  });
  await step('P14', 'viewer: no project dashboard', async () => {
    await t.login('viewer');
    check('no menu item', (await openDashboard(t)) === false);
  });

  if (!ONLY || ONLY.some(id => /^M0[1-6]/.test(id))) {
    await t.login('manager');
    await myPage();
    place = await order();
  }
  await step('M01', 'My page: a gear on both report blocks, like the core block', async () => {
    for (const name of [issues, 'report_by_spent_time', 'issuesassignedtome']) check(`${name} has one gear`, (await my(name).gear().count()) === 1 && await my(name).gear().isVisible());
    for (const name of [issues, 'report_by_spent_time']) check(`${name}: no form in the page`, (await my(name).box.locator('form, select').count()) === 0);
  });
  await step('M02', 'the gear opens the form; cancel', async () => {
    const b = my(issues);
    const columns = () => t.page.locator('#list-left, #list-right').evaluateAll(l => l.map(c => {
      const r = c.getBoundingClientRect();
      return `${Math.round(r.x)}/${Math.round(r.width)}`;
    }).join(' '));
    const before = await columns();
    await b.open();
    check('the columns stay as they were', (await columns()) === before, `${before} -> ${await columns()}`);
    check('the form is right under the title', await b.underTitle());
    check('its lists stay inside the block', await b.inside());
    check('the stored choices', (await b.chosen('report_template_id')) === BAR && (await b.chosen('query_id')) === ALL);
    check('the own private query is offered', (await b.select('query_id').textContent()).includes('My own list'));
    check('no sideways scroll', !(await t.facts()).sidewaysScroll);
    await t.shot('M02-open', 'My page: the form of the plain chart');
    await my('issuesassignedtome').gear().click();
    await t.shot('M02-core', "next to the core block's form");
    await my('issuesassignedtome').gear().click();
    await b.select('report_template_id').selectOption({ label: LISTS });
    await b.cancel();
    check('closed', !(await b.panel.isVisible()));
    await t.page.reload(); await t.settle();
    check('nothing changed', (await b.title()).includes(BAR), await b.title());
  });
  await step('M02b', 'two report blocks: each gear opens its own form', async () => {
    const [left, right] = [my(issues), my('report_by_spent_time')];
    await left.open();
    check('only its own', await left.panel.isVisible() && !(await right.panel.isVisible()));
    await right.open();
    check('both open', await left.panel.isVisible() && await right.panel.isVisible());
    check('issue templates left', (await left.select('report_template_id').textContent()).includes(BAR));
    check('spent-time templates right', !(await right.select('report_template_id').textContent()).includes(BAR));
    check('the core block is untouched', (await t.page.locator('#block-issuesassignedtome select:visible').count()) === 0);
    await t.shot('M02b-both', 'My page: both forms open');
    await left.gear().click();
    await left.panel.waitFor({ state: 'hidden' });
    check('the left gear closed the left form only', await right.panel.isVisible());
    await right.cancel();
    check('both closed', !(await left.panel.isVisible()) && !(await right.panel.isVisible()));
    await left.gear().dblclick();
    await left.select('report_template_id').waitFor({ state: 'visible' });
    await t.settle();
    check('a double click leaves it open, once', (await left.panel.locator('form').count()) === 1 && await left.panel.isVisible());
    await left.cancel();
  });
  await step('M03', 'another query and project', async () => {
    const b = my(issues);
    await b.open();
    await b.select('query_id').selectOption({ label: EVERYWHERE });
    await b.select('project_id').selectOption({ label: 'Fleet maintenance' });
    check('saved', (await b.save()) === 200);
    await t.page.reload(); await t.settle();
    check('kept, 20 issues', /All issues everywhere[\s\S]*\(20\)/.test(await b.title()), await b.title());
    check('same place', (await order()) === place, await order());
  });
  await step('M04a', 'the template with two lists', async () => {
    const b = my(issues);
    await b.open();
    await b.select('report_template_id').selectOption({ label: LISTS });
    check('the project of the list has its own line', await b.projectOnItsOwnLine('lessons'));
    await b.select('query_id_lessons').selectOption({ label: ALL });
    await b.select('query_id_risks').selectOption({ label: OPEN });
    check('saved', (await b.save()) === 200);
    check('no notice', (await warnings(b)) === 0);
    await b.open();
  });
  await step('M04b', 'and back to the plain chart', async () => {
    const b = my(issues);
    await b.select('report_template_id').selectOption({ label: BAR });
    await b.save();
    await t.page.reload(); await t.settle();
    check('the chart is back', (await b.title()).includes(BAR), await b.title());
    check('no notice', (await warnings(b)) === 0);
    check('same place', (await order()) === place, await order());
  });
  await step('M05', 'spent time: another template', async () => {
    const b = my('report_by_spent_time');
    await b.open();
    check('the form is right under the title', await b.underTitle());
    check('its lists stay inside the block', await b.inside());
    check('the stored choices', (await b.chosen('report_template_id')) === 'Hours per activity' && (await b.chosen('query_id')) === 'All hours');
    await b.select('report_template_id').selectOption({ label: 'Number of time entries' });
    await b.save();
    await t.page.reload(); await t.settle();
    check('kept', (await b.title()).includes('Number of time entries'), await b.title());
    check('same place', (await order()) === place, await order());
  });
  await step('M06', 'a change that was not saved is gone after a reload', async () => {
    const b = my(issues);
    await b.open();
    await b.select('report_template_id').selectOption({ label: TEAM });
    await t.page.reload(); await t.settle();
    await b.open();
    check('the stored template is chosen', (await b.chosen('report_template_id')) === BAR, await b.chosen('report_template_id'));
  });
  await step('M07', "reader: My page is the reader's own", async () => {
    await t.login('reader');
    await myPage();
    const b = my(issues);
    await b.open();
    check('no private query of somebody else', !(await b.select('query_id').textContent()).includes('My own list'));
    await b.select('query_id').selectOption({ label: OPEN });
    check('saved', (await b.save()) === 200);
    check('the title names it', (await b.title()).includes(OPEN), await b.title());
  });
  await step('M08', 'the block was removed in another window', async () => {
    const time = 'report_by_spent_time';
    const other = await t.context.newPage();
    await other.goto(t.page.url());
    await other.locator(`#block-${time} .contextual a.icon-close`).click();
    await other.locator(`#block-${time}`).waitFor({ state: 'detached' });
    await other.close();
    await Promise.all([t.page.waitForEvent('load'), my(time).gear().click()]);
    await t.settle();
    check('the page shows it is gone', (await my(time).box.count()) === 0);
    check('the other report is there', await my(issues).gear().isVisible());
    check('the refused request is the only error', t.errors.length === 1 && t.errors[0].startsWith('request: 404'), t.errors.join(' | '));
    t.errors.length = 0;
  });
  await step('M09', 'added again: its form shows at once, then the gear takes over', async () => {
    const b = my('report_by_spent_time');
    await t.page.locator('#block-select').selectOption('report_by_spent_time');
    await b.select('report_template_id').waitFor({ state: 'visible' });
    check('no gear yet', (await b.gear().count()) === 0);
    await t.shot('M09-new', 'My page: a report block that is not set up');
    await b.select('report_template_id').selectOption({ label: 'Hours per activity' });
    check('saved', (await b.save()) === 200);
    check('the report', (await b.title()).includes('Hours per activity'), await b.title());
    await b.open();
    check('the stored template is chosen', (await b.chosen('report_template_id')) === 'Hours per activity');
    await b.cancel();
  });
  await step('N01a', 'Dutch: the dashboard form', async () => {
    await t.login('beheerder');
    await openDashboard(t);
    const b = dash(issues);
    check('the gear says Opties', (await b.gear().getAttribute('title')) === 'Opties', await b.gear().getAttribute('title'));
    await b.open();
    check('Annuleren', (await b.panel.getByRole('link', { name: 'Annuleren' }).count()) === 1);
  });
  await step('N01b', 'Dutch: the My page form', async () => {
    await myPage();
    const b = my(issues);
    await b.open();
    check('Annuleren', (await b.panel.getByRole('link', { name: 'Annuleren' }).count()) === 1);
  });

  await step('N01c', 'Dutch: a stored project that cannot be opened stays chosen', async () => {
    const b = my('report_by_spent_time');
    const HIDDEN = 'De huidige keuze, die u niet kunt zien';
    check('the notice', (await warnings(b)) === 1 && (await b.box.locator('iframe').count()) === 0);
    check('its place is kept', (await b.chosen('project_id')) === HIDDEN, await b.chosen('project_id'));
    await b.select('query_id').selectOption({ label: 'Hours in Harbour' });
    check('saved', (await b.save()) === 200);
    check('still the notice, no wider report', (await warnings(b)) === 1 && (await b.chosen('project_id')) === HIDDEN);
    await b.select('project_id').selectOption({ index: 0 });
    check('saved again', (await b.save()) === 200);
    check('the report', (await b.box.locator('iframe').count()) === 1 && await b.gear().isVisible());
  });

  const records = await t.done();
  console.log(`${browser} ${width}: ${records.length} records, ${failed.length} not as expected`);
  failed.forEach(line => console.log(`  ${line}`));
  return failed;
}

fs.mkdirSync(OUT, { recursive: true });
const all = {};
for (const browser of BROWSERS) for (const width of WIDTHS) all[`${browser}-${width}`] = await run(browser, width);
fs.writeFileSync(path.join(OUT, 'summary.json'), JSON.stringify(all, null, 2) + '\n');
process.exitCode = Object.values(all).some(list => list.length) ? 1 : 0;

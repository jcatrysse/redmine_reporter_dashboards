// Whose hours a spent-time block counts, compared with Redmine's own list for the same user,
// on the data of seed.rb, gear_seed.rb and hours_seed.rb (the last one runs before every
// browser and width). Start and variables as gear.mjs.
//
//   WALK_URL=http://127.0.0.1:3000 WALK_REDMINE_DIR=/path/to/redmine WALK_OUT=tmp/hours \
//     WALK_THEME=material WALK_LANGUAGE=nl node test/walkthrough/hours.mjs
//
// For admin, reader (all hours), timer (own hours only) and mixed (own in one project, all in
// another, and a project without time tracking):
//   -my       My page: the block's count and hours, then its title's link to Redmine's list
//   -noquery  My page: the same block without a query counts the same
//   -harbour  Harbour » Project dashboard: the same comparison, subproject included
//   -fleet    Fleet » Project dashboard: the same comparison
// With WALK_NON_MEMBER=all, own or off (what Non member sees of the hours of a public project)
// only My page is walked: for outsider, who is a member of nothing, and for reader and timer.
// On each page the sentence above the report that says whose hours these are, or none.
import { execSync } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import { Walker } from './lib.mjs';

const OUT = process.env.WALK_OUT || 'tmp/hours';
const BROWSERS = (process.env.WALK_BROWSERS || 'chromium,firefox').split(',');
const WIDTHS = (process.env.WALK_WIDTHS || '1366,400').split(',').map(Number);
const REDMINE = process.env.WALK_REDMINE_DIR || '/opt/redmine70';
const TIME = 'report_by_spent_time';

// Who, and what the sentence above the report tells them on each page: that the hours are
// theirs only, that they are in this one project, that they are mixed, or nothing.
const NON_MEMBER = process.env.WALK_NON_MEMBER || '';
const USERS = {
  all: { outsider: { my: null }, reader: { my: null }, timer: { my: 'mixed' } },
  own: { outsider: { my: 'own' }, reader: { my: 'mixed' }, timer: { my: 'own' } },
  off: { outsider: { my: 'refused' }, reader: { my: null }, timer: { my: 'own' } }
}[NON_MEMBER] || {
  admin: { my: null, harbour: null, fleet: null },
  reader: { my: null, harbour: null, fleet: null },
  timer: { my: 'own', harbour: 'own', fleet: 'project' },
  mixed: { my: 'mixed', harbour: 'own', fleet: null }
};
const LANGUAGE = process.env.WALK_LANGUAGE || 'en';
const TOLD = {
  en: {
    own: 'Your role shows you only your own spent time, so this report counts your hours only.',
    project: 'Your role shows you only your own spent time in this project, so this report counts your hours only.',
    mixed: 'In at least one project your role shows you only your own spent time, so this report mixes project hours with yours.'
  },
  nl: {
    own: 'Uw rol toont u alleen uw eigen gespendeerde tijd, dus dit rapport telt alleen uw uren.',
    project: 'Uw rol toont u in dit project alleen uw eigen gespendeerde tijd, dus dit rapport telt alleen uw uren.',
    mixed: 'In minstens één project toont uw rol u alleen uw eigen gespendeerde tijd, dus dit rapport mengt projecturen met de uwe.'
  }
}[LANGUAGE];
const PROJECTS = { harbour: 'Harbour survey 2026', fleet: 'Fleet maintenance' };

async function menuLink(t, cls) {
  const toggle = t.page.locator('.mobile-toggle-button');
  if (await toggle.isVisible()) {
    await toggle.click();
    await t.page.locator(`.flyout-menu a.${cls}`).first().click();
  } else {
    // Material moves the menus to a side navigation it builds after loading.
    await t.page.locator(`a.${cls}`).filter({ visible: true }).first().click();
  }
  await t.settle();
}

// What the block says: the count in its title, and the count and hours its report prints.
async function block(box) {
  const title = await box.locator('h3').first().innerText();
  const body = await box.locator('iframe').first().getAttribute('srcdoc');
  return {
    title: Number(title.match(/\((\d+)\)\s*$/)[1]),
    entries: Number(body.match(/Entries: (\d+)/)[1]),
    hours: Number(body.match(/Hours: ([\d.]+)/)[1]),
    told: (await box.locator('p.warning').allInnerTexts()).map(text => text.trim()).join(' | ')
  };
}

// What Redmine's own spent-time list says: the total of its pages, or its rows, and its hours.
async function list(page) {
  const items = page.locator('.pagination .items').first();
  const paged = (await items.count()) ? (await items.innerText()).match(/\/(\d+)/) : null;
  const total = await page.locator('.query-totals .total-for-hours .value').first().innerText();
  const [whole, minutes] = total.includes(':') ? total.split(':').map(Number) : [Number(total.replace(',', '')), 0];
  return {
    entries: paged ? Number(paged[1]) : await page.locator('table.time-entries tbody tr.time-entry').count(),
    hours: whole + minutes / 60
  };
}

async function run(browser, width) {
  const here = path.dirname(new URL(import.meta.url).pathname);
  execSync(`bundle exec rails runner ${here}/hours_seed.rb -e development`, { cwd: REDMINE, stdio: 'inherit' });
  const t = new Walker(browser, width, OUT);
  await t.start();
  t.page.setDefaultTimeout(15000);
  const failed = [];
  const step = async (id, caption, fn) => {
    const check = (what, holds, seen = '') => { if (!holds) failed.push(`${id}: ${what} (saw: ${JSON.stringify(seen)})`); };
    t.errors.length = 0;
    await t.step(id, caption, () => fn(check));
    const last = t.records[t.records.length - 1];
    if (last && last.step === id && last.failed) failed.push(`${id}: ${last.failed}`);
    if (t.errors.length) failed.push(`${id}: ${[...new Set(t.errors)].join(' | ')}`);
  };
  const compare = async (id, caption, box, told, check) => {
    const ours = await block(box);
    check('title and report agree', ours.title === ours.entries, ours);
    check(told ? `the sentence "${told}"` : 'no sentence about hidden hours', ours.told === (told ? TOLD[told] : ''), ours);
    check('no sideways scroll', !(await t.facts()).sidewaysScroll);
    await t.shot(id, `${caption}: ${ours.entries} entries, ${ours.hours} hours`);
    await box.locator('h3 a').first().click();
    await t.settle();
    const theirs = await list(t.page);
    await t.shot(`${id}-list`, `Redmine's own list: ${theirs.entries} entries, ${theirs.hours.toFixed(2)} hours`);
    check('as many entries as Redmine lists', ours.entries === theirs.entries, [ours, theirs]);
    check('as many hours', Math.abs(ours.hours - theirs.hours) < 0.02, [ours, theirs]);
    console.log(`  ${browser} ${width} ${id}: ${ours.entries} entries, ${ours.hours} hours; Redmine ${theirs.entries}, ${theirs.hours.toFixed(2)}`);
    return ours;
  };

  for (const [user, told] of Object.entries(USERS)) {
    let own;
    await step(`${user}-my`, `${user}, My page`, async check => {
      await t.login(user);
      await menuLink(t, 'my-page');
      if (told.my === 'refused') {
        const box = t.page.locator(`#block-${TIME}`);
        check('the empty block and no report', await box.locator('p.nodata').count() === 1 && !(await box.locator('iframe, p.warning').count()), await box.innerText());
        await t.shot(`${user}-my`, `${user}, My page: no permission to see spent time`);
        return;
      }
      own = await compare(`${user}-my`, `${user}, My page`, t.page.locator(`#block-${TIME}`), told.my, check);
    });
    if (own) await step(`${user}-noquery`, `${user}, My page, no query`, async check => {
      await menuLink(t, 'my-page');
      const box = t.page.locator(`#block-${TIME}`);
      await box.locator('.contextual a.icon-settings').click();
      await box.locator(`select[name="settings[${TIME}][query_id]"]`).selectOption({ index: 0 });
      await box.evaluate(node => node.setAttribute('data-walk-old', ''));
      await box.locator('input[type=submit]').click();
      await t.page.locator(`#block-${TIME}:not([data-walk-old])`).waitFor();
      await t.settle();
      const seen = await block(box);
      check('the same without a query', seen.entries === own.entries && seen.hours === own.hours && seen.told === own.told, [seen, own]);
      await t.shot(`${user}-noquery`, `${user}, My page, no query`);
    });
    for (const [key, name] of Object.entries(NON_MEMBER ? {} : PROJECTS)) {
      await step(`${user}-${key}`, `${user}, ${name}`, async check => {
        await menuLink(t, 'projects');
        await t.page.locator('#content a', { hasText: name }).first().click();
        await t.settle();
        await menuLink(t, 'reporter-project-page');
        await compare(`${user}-${key}`, `${user}, ${name}`, t.page.locator(`#reporter-block-${TIME}`), told[key], check);
      });
    }
  }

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

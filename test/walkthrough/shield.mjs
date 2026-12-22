// The shield in the heading of a trusted report, on the data of shield_seed.rb (which runs
// before every browser and width, trusted_seed.rb with it). Start and variables as hours.mjs.
//
//   WALK_URL=http://127.0.0.1:3000 WALK_REDMINE_DIR=/path/to/redmine WALK_OUT=tmp/shield \
//     WALK_THEME=material WALK_LANGUAGE=nl node test/walkthrough/shield.mjs
//
// For trustreader (may not trust), trustpm (may) and admin, on My page and on the project
// dashboard, each with a trusted block and one whose trust is not in force:
//   - no line above the report but the bar an administrator is offered;
//   - the shield says its whole text to a screen reader, and in a tooltip on hover and when
//     the Tab key reaches it; it costs no height; its colour stands out from the page (3:1);
//   - the shield of the lapsed one is a link for trustpm and admin and opens the template;
//   - after Run with my rights the green shield takes the place of the bar;
//   - on a touch screen the first tap on a linked shield shows its text, the second opens it;
//   - on My page, the block drawn again after a save of its settings still has the tooltip.
// Then admin on the page of "Pump cards", whose three frames each have a bar; in the list of
// Administration > Reports, which has the same shields; and the icon of Reports in the
// administration menu, which has the colours of its neighbour Plugins.
// Every expectation is checked; the run ends with the ones that did not hold (exit code 1).
import { execSync } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import { Walker } from './lib.mjs';

const OUT = process.env.WALK_OUT || 'tmp/walkthrough-shield';
const BROWSERS = (process.env.WALK_BROWSERS || 'chromium,firefox').split(',');
const WIDTHS = (process.env.WALK_WIDTHS || '1366,400').split(',').map(Number);
const REDMINE = process.env.WALK_REDMINE_DIR || '/opt/redmine70';
const TEXT = {
  en: { run: /^Trusted template: runs with your rights\. Trusted by Redmine Admin on \S+\.$/,
        lapsed: /^Not running as trusted: the template, its asset settings or this Redmine's address changed after it was trusted\.$/,
        listed: /^Trusted by Redmine Admin on .+\.?$/, open: 'Open the template', offer: /Shown here without your rights\./, button: 'Run with my rights', trust: 'Trust',
        reports: 'Reports and dashboards' },
  nl: { run: /^Vertrouwd sjabloon: draait met uw rechten\. Vertrouwd door Redmine Admin op \S+\.$/,
        lapsed: /^Draait niet als vertrouwd: het sjabloon, .* zijn gewijzigd nadat het vertrouwd werd\.$/,
        listed: /^Vertrouwd door Redmine Admin op .+\.?$/, open: 'Sjabloon openen', offer: /Hier getoond zonder uw rechten\./, button: 'Uitvoeren met mijn rechten', trust: 'Vertrouwen',
        reports: 'Rapporten en dashboards' }
}[process.env.WALK_LANGUAGE || 'en'];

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

async function openProject(t) {
  await menuLink(t, 'projects');
  await t.page.locator('#content a', { hasText: 'Trust walk' }).first().click();
  await t.settle();
}

// The contrast of the icon's colour with what is behind it, as WCAG counts it.
async function contrast(shield) {
  return shield.evaluate(el => {
    const canvas = document.createElement('canvas').getContext('2d', { willReadFrequently: true });
    const rgb = colour => {
      canvas.clearRect(0, 0, 1, 1); canvas.fillStyle = colour; canvas.fillRect(0, 0, 1, 1);
      return [...canvas.getImageData(0, 0, 1, 1).data];
    };
    const light = ([r, g, b]) => [r, g, b].map(v => v / 255).map(v => (v <= 0.04045 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4))
      .reduce((sum, v, i) => sum + v * [0.2126, 0.7152, 0.0722][i], 0);
    let behind = el;
    while (behind && rgb(getComputedStyle(behind).backgroundColor)[3] === 0) behind = behind.parentElement;
    const [a, b] = [light(rgb(getComputedStyle(el.querySelector('svg')).stroke)),
                    behind ? light(rgb(getComputedStyle(behind).backgroundColor)) : 1].sort((x, y) => y - x);
    return Math.round((a + 0.05) / (b + 0.05) * 10) / 10;
  });
}

async function tooltip(t) {
  const tip = t.page.locator('.ui-tooltip').last();
  try { await tip.waitFor({ timeout: 3000 }); } catch { return null; }
  await t.page.waitForTimeout(500); // it fades in
  return tip.innerText();
}

async function tooltipGone(t) {
  await t.page.locator('.ui-tooltip').first().waitFor({ state: 'detached', timeout: 5000 }).catch(() => {});
  return (await t.page.locator('.ui-tooltip').count()) === 0;
}

// The shield as a person meets it: seen, pointed at, reached with the Tab key.
async function meets(t, box, id, text, link, check, caption) {
  const shield = box.locator('h3 .reporter-trust-shield');
  check('one shield', await shield.count() === 1, await shield.count());
  const name = await shield.getAttribute('aria-label');
  const told = link ? name.replace(new RegExp(` ${TEXT.open}$`), '') : name;
  check('it says its text', text.test(told) && (!link || told !== name), name);
  check(link ? 'it is a link' : 'it is no link', await shield.evaluate(el => el.tagName) === (link ? 'A' : 'SPAN'));
  check('its colour stands out', await contrast(shield) >= 3, await contrast(shield));
  // A heading that fills its line wraps its shield, as it wraps the PDF icon: not measured.
  if (text === TEXT.run) {
    const [height, without] = await shield.evaluate(el => {
      const heading = el.closest('h3');
      const heights = [heading.offsetHeight];
      el.style.display = 'none';
      heights.push(heading.offsetHeight);
      el.style.display = '';
      return heights;
    });
    check('it costs no height', height - without <= 1, [height, without]);
  }

  await t.page.mouse.move(0, 0);
  await shield.hover();
  check('the tooltip on hover', await tooltip(t) === name, name);
  await t.shot(`${id}-hover`, `${caption}, pointed at`);
  await t.page.mouse.move(0, 0);
  check('the tooltip goes', await tooltipGone(t));

  await box.locator('h3').evaluate(el => { el.tabIndex = -1; el.focus(); });
  let reached = false;
  for (let i = 0; i < 10 && !reached; i += 1) {
    await t.page.keyboard.press('Tab');
    reached = await shield.evaluate(el => el === document.activeElement);
  }
  check('the Tab key reaches it', reached);
  check('the tooltip on focus', await tooltip(t) === name, name);
  await t.shot(`${id}-focus`, `${caption}, reached with the Tab key`);
  await shield.evaluate(el => el.blur());
  check('the tooltip goes after focus', await tooltipGone(t));
}

async function run(browser, width) {
  const here = path.dirname(new URL(import.meta.url).pathname);
  execSync(`bundle exec rails runner ${here}/shield_seed.rb -e development`, { cwd: REDMINE, stdio: 'inherit' });
  const t = new Walker(browser, width, OUT);
  await t.start();
  const failed = [];
  const step = async (id, caption, fn) => {
    const check = (what, holds, seen = '') => { if (!holds) failed.push(`${id}: ${what} (saw: ${JSON.stringify(seen)})`); };
    t.page.setDefaultTimeout(15000);
    t.errors.length = 0;
    await t.step(id, caption, () => fn(check));
    const last = t.records[t.records.length - 1];
    if (last && last.step === id && last.failed) failed.push(`${id}: ${last.failed}`);
    if (t.errors.length) failed.push(`${id}: ${[...new Set(t.errors)].join(' | ')}`);
  };
  const surfaces = {
    my: { open: () => menuLink(t, 'my-page'), box: key => t.page.locator(`#block-${key}`) },
    project: { open: async () => { await openProject(t); await menuLink(t, 'reporter-project-page'); },
               box: key => t.page.locator(`#reporter-block-${key}`) }
  };

  for (const user of ['trustreader', 'trustpm', 'admin']) {
    for (const [name, { open, box }] of Object.entries(surfaces)) {
      const id = `${user}-${name}`;
      await step(`${id}-trusted`, `${user}, ${name}, the trusted report`, async check => {
        if (name === 'my') await t.login(user);
        t.page.setDefaultTimeout(15000);
        await open();
        const valve = box('report_by_issues');
        await t.shot(id, `${user}, ${name}, both blocks`);
        check('no sideways scroll', !(await t.facts()).sidewaysScroll);
        check('no line above a report', await t.page.locator('p.reporter-trusted-notice:not(.warning)').count() === 0);
        const bars = t.page.locator('p.warning.reporter-trusted-notice');
        if (user === 'admin') {
          check('the bar, once', await bars.count() === 1 && TEXT.offer.test(await bars.innerText()), await bars.allInnerTexts());
          check('no green shield yet', await valve.locator('.reporter-trust-shield:visible').count() === 0);
          await valve.getByRole('button', { name: TEXT.button }).click();
          check('the bar is gone', await bars.count() === 0);
          check('the report runs trusted', /allow-same-origin/.test(await valve.locator('iframe').getAttribute('sandbox')));
        } else {
          check('no bar', await bars.count() === 0);
        }
        await meets(t, valve, `${id}-trusted`, TEXT.run, false, check, `${user}, ${name}, trusted`);
      });
      await step(`${id}-lapsed`, `${user}, ${name}, the report whose trust is not in force`, async check => {
        const link = user !== 'trustreader';
        const gauge = box('report_by_issues__1');
        await meets(t, gauge, `${id}-lapsed`, TEXT.lapsed, link, check, `${user}, ${name}, lapsed`);
        if (!link) return;
        await gauge.locator('.reporter-trust-shield').focus();
        await t.page.keyboard.press('Enter');
        await t.page.waitForURL(/\/reporter\/templates\/\d+$/);
        await t.settle();
        check('it opens the template', /Gauge board/.test(await t.page.locator('#content h2').first().innerText()));
        check('where it can be trusted again', await t.page.locator('#content .contextual').getByRole('link', { name: TEXT.trust, exact: true }).count() === 1);
        const own = t.page.locator('#reporter-template-interface .reporter-trust-shield');
        check('its own page says why, without a link', TEXT.lapsed.test(await own.getAttribute('aria-label')) && await own.evaluate(el => el.tagName) === 'SPAN');
        check('beside the sentence, not above it', await own.evaluate(el => {
          const words = document.createRange();
          words.selectNode(el.nextSibling);
          return words.getClientRects()[0].top < el.getBoundingClientRect().bottom;
        }));
        await t.shot(`${id}-template`, `${user}, the template the shield links to`);
      });
    }
    await step(`${user}-redrawn`, `${user}, My page, a block drawn again after saving its settings`, async check => {
      await surfaces.my.open();
      const box = surfaces.my.box('report_by_issues__1');
      await box.locator('.reporter-report-options').click();
      const save = box.locator('form').getByRole('button').or(box.locator('form input[type=submit]')).first();
      await save.waitFor();
      await box.evaluate(node => node.setAttribute('data-walk-old', ''));
      await save.click();
      await t.page.locator('#block-report_by_issues__1:not([data-walk-old])').waitFor();
      await t.settle();
      await meets(t, box, `${user}-redrawn`, TEXT.lapsed, user !== 'trustreader', check, `${user}, My page, drawn again`);
    });
  }

  await step('admin-frames', 'admin, three frames on the page of one template', async check => {
    await openProject(t);
    await menuLink(t, 'settings');
    await t.page.locator('#content .tabs').getByRole('link', { name: TEXT.reports }).click();
    await t.settle();
    await t.page.locator('#content').getByRole('link', { name: 'Pump cards', exact: true }).first().click();
    await t.settle();
    const bars = t.page.getByRole('button', { name: TEXT.button });
    const shield = t.page.locator('#reporter-template-interface .reporter-trust-shield');
    check('a bar per frame', await bars.count() === 3, await bars.count());
    await t.shot('admin-frames-a', 'a bar on each frame');
    await bars.first().click();
    await bars.first().click();
    check('the shield, and the bar on the frame that waits', await shield.isVisible() && TEXT.run.test(await shield.getAttribute('aria-label')) && await bars.count() === 1);
    await t.shot('admin-frames-b', 'one frame not run yet');
    await bars.first().click();
    check('the shield stays, no bar', await shield.isVisible() && await bars.count() === 0);
    await t.shot('admin-frames', 'every frame runs');
  });

  await step('admin-list', 'admin, the same shields in the list of Administration > Reports', async check => {
    await menuLink(t, 'administration');
    await t.page.locator('#content a.reporter-dashboards-admin-overview').click();
    await t.settle();
    for (const [name, text] of [['Valve board', TEXT.listed], ['Gauge board', TEXT.lapsed]]) {
      const shield = t.page.locator('tr', { hasText: name }).locator('td.reporter-template-trusted .reporter-trust-shield');
      const told = await shield.getAttribute('aria-label');
      check(`${name}: its text`, text.test(told), told);
      check(`${name}: its colour stands out`, await contrast(shield) >= 3, await contrast(shield));
      await t.page.mouse.move(0, 0);
      await shield.hover();
      check(`${name}: the tooltip on hover`, await tooltip(t) === told, told);
      await t.shot(`admin-list-${name.slice(0, 5).toLowerCase()}`, `${name} in the list, pointed at`);
      await t.page.mouse.move(0, 0);
      check('the tooltip goes', await tooltipGone(t));
      await shield.focus();
      check(`${name}: the tooltip on focus`, await tooltip(t) === told, told);
      await shield.evaluate(el => el.blur());
      check('the tooltip goes after focus', await tooltipGone(t));
    }
  });

  // The icon of Reports in the administration menu beside that of Plugins: at rest, pointed at,
  // and as the page one is on.
  await step('admin-menu', 'admin, the icon of Reports in the administration menu', async check => {
    const colours = {};
    const items = { reports: 'a.reporter-dashboards-admin-overview', plugins: 'a.plugins' };
    for (const [name, link] of Object.entries(items)) {
      await menuLink(t, 'administration');
      const entry = t.page.locator(`#content ${link}`);
      const stroke = () => entry.locator('svg').evaluate(el => getComputedStyle(el).stroke);
      await t.page.mouse.move(0, 0);
      await t.page.waitForTimeout(300);
      const rest = await stroke();
      if (name === 'reports') await t.shot('admin-menu', 'the administration menu');
      await entry.hover();
      await t.page.waitForTimeout(300);
      const hover = await stroke();
      if (name === 'reports') await t.shot('admin-menu-hover', 'Reports pointed at');
      await entry.click();
      await t.settle();
      if (t.width < 900) await t.page.click('.mobile-toggle-button');
      const selected = t.page.locator(`${link}.selected`).filter({ visible: true }).first();
      await selected.waitFor();
      await t.page.waitForTimeout(500);
      if (name === 'reports') await t.shot('admin-menu-selected', 'on the Reports page');
      colours[name] = { rest, hover, selected: await selected.locator('svg').evaluate(el => getComputedStyle(el).stroke) };
    }
    check('the colours of Plugins', JSON.stringify(colours.reports) === JSON.stringify(colours.plugins), colours);
    console.log(`  ${browser} ${width} admin menu: ${JSON.stringify(colours.reports)}`);
  });

  await step('admin-touch', 'admin on a touch screen: the first tap tells, the second opens', async check => {
    const context = await t.browser.newContext({
      viewport: { width: t.width, height: 900 }, hasTouch: true, colorScheme: process.env.WALK_COLOR_SCHEME || 'light',
      storageState: await t.context.storageState()
    });
    const desk = t.page;
    t.page = await context.newPage();
    try {
      await t.go('/my/page');
      const run = t.page.locator('#block-report_by_issues button.reporter-trusted-run');
      await run.tap();
      const green = t.page.locator('#block-report_by_issues .reporter-trust-shield');
      await green.tap();
      check('the text of the green one on a tap', await tooltip(t) === await green.getAttribute('aria-label'));
      const shield = t.page.locator('#block-report_by_issues__1 a.reporter-trust-shield');
      await shield.tap();
      check('the text on the first tap', await tooltip(t) === await shield.getAttribute('aria-label'));
      check('still on My page', /\/my\/page$/.test(t.page.url()), t.page.url());
      await t.shot('admin-touch', 'after the first tap');
      await shield.tap();
      await t.page.waitForURL(/\/reporter\/templates\/\d+$/);
    } finally {
      await context.close();
      t.page = desk;
    }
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

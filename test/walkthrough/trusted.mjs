// Trusted templates walk (Jan, 2026-12-18). Run against a development Redmine seeded by
// trusted_seed.rb (it reseeds before every browser and width). Every step starts where a
// person starts and uses the visible controls; seeding between steps is data, not a shortcut.
//
//   node test/walkthrough/trusted.mjs
//
// Scenarios (role, start, expected):
//   T01 admin    Administration > Plugins > Configure > Trusted templates: the warning, the
//                sudo-mode line when sudo mode is off; tick, Apply, still ticked after a reload.
//   T02 author   (edit templates, no trust) the template page: no Trust link.
//   T03 trustpm  Settings > Reports > the template: untrusted (probe blocked); Trust: the
//                shield, then the probe a-e as Paula (her projects, kept, popup, issue title,
//                the status changed from New).
//   T04 reader   Project dashboard: the shield; the probe as Rita; Open gives a popup.
//   T05 viewer   My page (issue reset to New first): the shield; Redmine refuses Vic's post
//                (status stays New) and his /issues/new lists no Trust walk.
//   T06 admin    Project dashboard: untrusted with the bar; Run with my rights: trusted;
//                reload: untrusted again.
//   T07 trustpm  Edit: Stays trusted, Save: the changes since the trusted version; Save again:
//                still trusted; History: the trust history.
//   T08 trustpm  Edit, Save without Stays trusted: untrusted; history says why.
//   T09 admin    Administration > Reports: no Trust in the row; from the row to the template,
//                Trust there; Trusted column (shield, date, tooltip), Trusted only, Revoke from the
//                row's context menu, Trust again.
//   T10 reader   in Dutch: the shield on the dashboard.
//   T12 admin    Configure > Scripts: External with cdn.jsdelivr.net, Apply. reader: the
//                dashboard says it changed after it was trusted, no link. trustpm: the same
//                shield with Open the template; there, Trust: trusted again.
//   T13 admin    Users > trustpm > Lock. reader: the shield names Paula, no link. admin: the
//                shield with the link. (Paula is unlocked again afterwards.)
//   T14 trustpm  Settings > Reports > Script probe > Trust: the shield names the unpinned
//                script, no link on its own page. reader, Scripts tab: the shield, no link.
//                trustpm, Scripts tab: the shield and the link to the template.
//   T11 admin    setting off: no Trust link, the reader's dashboard untrusted, no shield.
//                (Run last; T12-T14 run before it.)
//
// Output: <WALK_OUT>/<browser>-<width>/<step>.png, <browser>-<width>.json (records with
// `expect` and `actual`), and summary.json with every step whose actual differs.
import { execSync } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import { Walker, BASE } from './lib.mjs';

const OUT = process.env.WALK_OUT || 'tmp/walkthrough-trusted';
const BROWSERS = (process.env.WALK_BROWSERS || 'chromium,firefox').split(',');
const WIDTHS = (process.env.WALK_WIDTHS || '1366,1024,400').split(',').map(Number);
const REDMINE = process.env.WALK_REDMINE_DIR || '/opt/redmine70';
const HERE = path.dirname(new URL(import.meta.url).pathname);

function runner(code) {
  execSync(`bundle exec rails runner -e development ${JSON.stringify(code)}`, { cwd: REDMINE, stdio: 'inherit' });
}

function reseed() {
  execSync(`bundle exec rails runner ${HERE}/trusted_seed.rb -e development`, { cwd: REDMINE, stdio: 'inherit' });
}

const FRAME = 'iframe.reporter-report-frame';
const CSP_REFUSAL = /Content Security Policy|Content-Security-Policy/;

async function probe(w, id, { wait = true } = {}) {
  const cell = w.page.frameLocator(FRAME).first().locator(`#probe-${id}`);
  const deadline = Date.now() + 15000;
  let text = await cell.textContent();
  while (wait && text === 'pending' && Date.now() < deadline) {
    await w.page.waitForTimeout(200);
    text = await cell.textContent();
  }
  return text;
}

async function probes(w) {
  return { a: await probe(w, 'a'), b: await probe(w, 'b'), d: await probe(w, 'd'), e: await probe(w, 'e') };
}

async function menu(w, name) {
  if (w.width < 900) {
    await w.page.click('.mobile-toggle-button');
    await w.page.locator('.flyout-menu').getByRole('link', { name, exact: true }).first().click();
  } else {
    await w.page.locator('#main-menu').getByRole('link', { name, exact: true }).first().click();
  }
  await w.settle();
}

async function topMenu(w, name) {
  if (w.width < 900) {
    await w.page.click('.mobile-toggle-button');
    await w.page.locator('.flyout-menu').getByRole('link', { name, exact: true }).first().click();
  } else {
    await w.page.locator('#top-menu').getByRole('link', { name, exact: true }).click();
  }
  await w.settle();
}

async function adminMenu(w, name) {
  await w.go('/admin');
  await w.page.locator('#admin-menu, #content').getByRole('link', { name, exact: true }).first().click();
  await w.settle();
}

async function openProject(w) {
  await w.go('/projects');
  await w.page.locator('#content').getByRole('link', { name: 'Trust walk', exact: true }).first().click();
  await w.settle();
}

async function openTemplate(w, name = 'Pump probe') {
  await openProject(w);
  await menu(w, 'Settings');
  await w.page.locator('#content .tabs').getByRole('link', { name: 'Reports and dashboards' }).click();
  await w.settle();
  await w.page.locator('#content').getByRole('link', { name, exact: true }).first().click();
  await w.settle();
}

async function openDashboard(w, tab) {
  await openProject(w);
  await menu(w, 'Project dashboard');
  if (tab) {
    await w.page.locator('#reporter-dashboard-tabs').getByRole('link', { name: tab, exact: true }).click();
    await w.settle();
  }
}

// What the shield in the heading says, in its tooltip and to a screen reader.
async function shieldText(w) {
  const shield = w.page.locator('.reporter-trust-shield:visible').first();
  await shield.waitFor({ timeout: 5000 });
  return shield.getAttribute('aria-label');
}

// The "Not running as trusted" shield, and whether it is a link.
async function lapse(w) {
  const shield = w.page.locator('.reporter-trust-shield.icon-error').first();
  if (await shield.count() === 0) return { line: null, links: 0 };
  return { line: await shield.getAttribute('aria-label'), links: await shield.evaluate(el => (el.tagName === 'A' ? 1 : 0)) };
}

function record(w, step, expect, actual) {
  const last = w.records.findLast(r => r.step === step);
  const ok = Object.keys(expect).every(k => (expect[k] instanceof RegExp ? expect[k].test(String(actual[k])) : expect[k] === actual[k]));
  if (last) Object.assign(last, { expect: JSON.stringify(expect, (k, v) => (v instanceof RegExp ? String(v) : v)), actual, ok });
  if (!ok) console.log(`  MISMATCH ${w.browserName}-${w.width} ${step}: ${JSON.stringify(actual)}`);
}

async function walk(browserName, width) {
  reseed();
  const w = new Walker(browserName, width, OUT);
  await w.start();

  await w.step('T01', 'admin turns on Allow trusted templates', async () => {
    await w.login('admin');
    await adminMenu(w, 'Plugins');
    await w.page.locator('tr', { hasText: 'Redmine Reporter Dashboards plugin' }).getByRole('link', { name: 'Configure' }).click();
    await w.settle();
    await w.page.locator('#content .tabs').getByRole('link', { name: 'Trusted templates' }).click();
    await w.shot('T01a', 'the Trusted templates tab, off');
    await w.page.check('#settings_trusted_templates');
    await w.page.getByRole('button', { name: 'Apply' }).click();
    await w.settle();
    await w.page.reload(); await w.settle();
    await w.page.locator('#content .tabs').getByRole('link', { name: 'Trusted templates' }).click();
    await w.shot('T01', 'saved and reloaded');
    record(w, 'T01', { checked: true, warning: true },
           { checked: await w.page.isChecked('#settings_trusted_templates'),
             warning: await w.page.locator('#tab-content-trusted .warning').first().isVisible() });
  });

  await w.step('T02', 'an author without the trust permission', async () => {
    await w.login('trustauthor');
    await openTemplate(w);
    await w.shot('T02', 'template page, no Trust link');
    record(w, 'T02', { trustLink: 0 }, { trustLink: await w.page.locator('#content .contextual a', { hasText: 'Trust' }).count() });
  });

  await w.step('T03', 'trustpm trusts the template from its page', async () => {
    await w.login('trustpm');
    await openTemplate(w);
    const before = await probe(w, 'a');
    await w.shot('T03a', 'untrusted: the probe is blocked');
    await w.page.locator('#content .contextual').getByRole('link', { name: 'Trust', exact: true }).click();
    await w.settle();
    const values = await probes(w);
    await w.shot('T03', 'trusted: the shield and the probe as Paula');
    record(w, 'T03', { before: /^blocked/, notice: /runs with your rights/, flash: /trusted/, a: /Trust walk/, b: 'kept', d: /Bug #\d+/, e: /^status (?!New)/ },
           { before, notice: await shieldText(w),
             flash: await w.page.locator('#flash_notice').innerText(), ...values });
  });

  await w.step('T04', 'trustreader on the project dashboard', async () => {
    await w.login('trustreader');
    await openProject(w);
    await menu(w, 'Project dashboard');
    const values = await probes(w);
    const popup = w.page.context().waitForEvent('page', { timeout: 10000 });
    await w.page.frameLocator(FRAME).first().getByRole('button', { name: 'Open' }).click();
    const opened = await popup;
    await opened.waitForLoadState();
    const c = await probe(w, 'c');
    const popupUrl = opened.url();
    await opened.close();
    await w.shot('T04', 'dashboard block, trusted');
    record(w, 'T04', { notice: /runs with your rights/, b: 'kept', c: 'opened', popup: /\/my\/page$/, e: /^status (?!New)/ },
           { notice: await shieldText(w), ...values, c, popup: popupUrl.replace(BASE, '') });
  });

  await w.step('T05', 'trustviewer on My page: Redmine refuses', async () => {
    runner("Issue.where(project_id: Project.find_by!(identifier: 'trust-walk').id).update_all(status_id: IssueStatus.find_by!(name: 'New').id)");
    await w.login('trustviewer');
    await w.go('/');
    await topMenu(w, 'My page');
    const values = await probes(w);
    await w.shot('T05', 'My page block, trusted, refused by Redmine');
    record(w, 'T05', { notice: /runs with your rights/, a: /^(?!.*Trust walk)/, e: 'status New' },
           { notice: await shieldText(w), ...values });
  });

  await w.step('T06', 'admin: untrusted first, then Run with my rights', async () => {
    await w.login('admin');
    await openProject(w);
    await menu(w, 'Project dashboard');
    const before = await probe(w, 'a');
    await w.shot('T06a', 'the bar, untrusted');
    await w.page.getByRole('button', { name: 'Run with my rights' }).click();
    await w.page.waitForTimeout(300);
    const after = await probe(w, 'a');
    const notice = await shieldText(w);
    await w.shot('T06', 'after the click');
    await w.page.reload(); await w.settle();
    const reloaded = await probe(w, 'a');
    const bar = await w.page.getByRole('button', { name: 'Run with my rights' }).count();
    record(w, 'T06', { before: /^blocked/, after: /Trust walk/, notice: /runs with your rights/, reloaded: /^blocked/, bar: 1 },
           { before, after, notice, reloaded, bar });
  });

  await w.step('T07', 'trustpm keeps the trust over a change', async () => {
    await w.login('trustpm');
    await openTemplate(w);
    await w.page.locator('#content .contextual').getByRole('link', { name: 'Edit', exact: true }).click();
    await w.settle();
    await w.shot('T07a', 'editor with Stays trusted');
    await w.page.fill('#template_content', (await w.page.inputValue('#template_content')) + '\n<p id="tweak">Tweaked</p>');
    await w.page.check('#stays_trusted');
    await w.page.getByRole('button', { name: 'Save', exact: true }).click();
    await w.settle();
    const changes = await w.page.locator('#reporter-template-trust pre.text-diff').innerText();
    await w.shot('T07b', 'the changes since the trusted version');
    await w.page.getByRole('button', { name: 'Save', exact: true }).click();
    await w.settle();
    const notice = await shieldText(w);
    await w.shot('T07c', 'saved, still trusted');
    await w.page.locator('#content .contextual').getByRole('link', { name: 'Edit', exact: true }).click();
    await w.settle();
    await w.page.locator('#content .contextual').getByRole('link', { name: 'History' }).click();
    await w.settle();
    const history = await w.page.locator('#reporter-template-trust-history').innerText();
    await w.shot('T07', 'history with the trust history');
    record(w, 'T07', { changes: /Tweaked/, notice: /runs with your rights/, history: /Kept trusted on save/ }, { changes, notice, history });
  });

  await w.step('T08', 'trustpm saves without Stays trusted', async () => {
    await w.login('trustpm');
    await openTemplate(w);
    await w.page.locator('#content .contextual').getByRole('link', { name: 'Edit', exact: true }).click();
    await w.settle();
    await w.page.fill('#template_description', 'Changed description');
    await w.page.getByRole('button', { name: 'Save', exact: true }).click();
    await w.settle();
    const notices = await w.page.locator('.reporter-trusted-notice, .reporter-trust-shield').count();
    await w.shot('T08', 'saved: no longer trusted');
    await w.page.locator('#content .contextual').getByRole('link', { name: 'Edit', exact: true }).click();
    await w.settle();
    await w.page.locator('#content .contextual').getByRole('link', { name: 'History' }).click();
    await w.settle();
    const history = await w.page.locator('#reporter-template-trust-history').innerText();
    await w.shot('T08b', 'history says why');
    record(w, 'T08', { notices: 0, history: /saved with changes/ }, { notices, history });
  });

  await w.step('T09', 'admin in Administration > Reports', async () => {
    await w.login('admin');
    await adminMenu(w, 'Reports');
    const trustInRow = await w.page.locator('tr', { hasText: 'Pump probe' }).getByRole('link', { name: 'Trust', exact: true }).count();
    // Trusting needs the template in front of you: from the row to its page, Trust there.
    await w.page.locator('tr', { hasText: 'Pump probe' }).getByRole('link', { name: 'Pump probe', exact: true }).click();
    await w.settle();
    await w.page.locator('#content .contextual').getByRole('link', { name: 'Trust', exact: true }).click();
    await w.settle();
    await adminMenu(w, 'Reports');
    const trustedCell = w.page.locator('tr', { hasText: 'Pump probe' }).locator('td.reporter-template-trusted');
    const cell = `${(await trustedCell.innerText()).trim()} | ${await trustedCell.locator('span.reporter-trust-shield').getAttribute('title')}`;
    await w.shot('T09a', 'trusted: the shield and the date, who and when in its tooltip');
    await w.page.getByRole('link', { name: 'Trusted only' }).click();
    await w.settle();
    const filtered = await w.page.locator('td.reporter-template-trusted').count();
    await w.shot('T09b', 'Trusted only');
    // Revoke trust is in the row's context menu, not in the row (Jan, 2026-12-20).
    const revokeInRow = await w.page.locator('tr', { hasText: 'Pump probe' }).getByRole('link', { name: 'Revoke trust' }).count();
    await w.page.locator('tr', { hasText: 'Pump probe' }).locator('td.reporter-template-trusted').click({ button: 'right' });
    await w.page.locator('#context-menu').getByRole('link', { name: 'Revoke trust' }).waitFor();
    await w.shot('T09b2', 'the row context menu with Revoke trust');
    await w.page.locator('#context-menu').getByRole('link', { name: 'Revoke trust' }).click();
    await w.settle();
    const afterRevoke = await w.page.locator('td.reporter-template-trusted').count();
    await w.shot('T09c', 'revoked: gone from Trusted only');
    await w.page.getByRole('link', { name: 'All', exact: true }).click();
    await w.settle();
    await w.page.locator('tr', { hasText: 'Pump probe' }).getByRole('link', { name: 'Pump probe', exact: true }).click();
    await w.settle();
    await w.page.locator('#content .contextual').getByRole('link', { name: 'Trust', exact: true }).click();
    await w.settle();
    await w.shot('T09', 'trusted again from its page');
    record(w, 'T09', { trustInRow: 0, cell: /^\S+ \| Trusted by Redmine Admin on .*, version \d+$/, filtered: 1,
                       revokeInRow: 0, afterRevoke: 0 },
           { trustInRow, cell, filtered, revokeInRow, afterRevoke });
  });

  await w.step('T10', 'trustreader in Dutch', async () => {
    runner("User.find_by!(login: 'trustreader').update!(language: 'nl')");
    await w.login('trustreader');
    await openProject(w);
    await menu(w, 'Projectdashboard');
    const notice = await shieldText(w);
    await w.shot('T10', 'the shield in Dutch');
    runner("User.find_by!(login: 'trustreader').update!(language: 'en')");
    record(w, 'T10', { notice: /Vertrouwd sjabloon: draait met uw rechten/ }, { notice });
  });

  await w.step('T12', 'asset settings changed: the reason, and the way back', async () => {
    await w.login('admin');
    await adminMenu(w, 'Plugins');
    await w.page.locator('tr', { hasText: 'Redmine Reporter Dashboards plugin' }).getByRole('link', { name: 'Configure' }).click();
    await w.settle();
    await w.page.locator('#tab-scripts').click();
    await w.page.selectOption('#settings_asset_policy', 'external');
    await w.page.fill('#settings_asset_allowlist', 'cdn.jsdelivr.net');
    await w.page.getByRole('button', { name: 'Apply' }).click();
    await w.settle();
    await w.login('trustreader');
    await openDashboard(w);
    const reader = await lapse(w);
    const a = await probe(w, 'a');
    await w.shot('T12a', 'reader: changed after it was trusted, no link');
    await w.login('trustpm');
    await openDashboard(w);
    const pm = await lapse(w);
    await w.shot('T12b', 'trustpm: the shield with the link');
    await w.page.locator('#content h3').getByRole('link', { name: /Open the template$/ }).click();
    await w.settle();
    const landed = await w.page.locator('#content h2').first().innerText();
    await w.page.locator('#content .contextual').getByRole('link', { name: 'Trust', exact: true }).click();
    await w.settle();
    const notice = await shieldText(w);
    await w.shot('T12', 'trusted again from the link');
    record(w, 'T12', { reader: /^Not running as trusted: the template, its asset settings or this Redmine's address changed after it was trusted\.$/,
                       readerLinks: 0, a: /^blocked/, pm: /changed after it was trusted\. Open the template$/, pmLinks: 1,
                       landed: /Pump probe/, notice: /runs with your rights/ },
           { reader: reader.line, readerLinks: reader.links, a, pm: pm.line, pmLinks: pm.links, landed, notice });
  });

  await w.step('T13', 'whoever trusted it is locked', async () => {
    await w.login('admin');
    await adminMenu(w, 'Users');
    await w.page.locator('#content table').getByRole('link', { name: 'trustpm', exact: true }).click();
    await w.settle();
    await w.page.locator('#content .contextual').getByRole('link', { name: 'Lock', exact: true }).click();
    await w.settle();
    await w.shot('T13a', 'Paula locked');
    await w.login('trustreader');
    await openDashboard(w);
    const reader = await lapse(w);
    await w.shot('T13b', 'reader: the shield names Paula');
    await w.login('admin');
    await openDashboard(w);
    const admin = await lapse(w);
    await w.shot('T13', 'admin: the shield with the link');
    runner("User.find_by!(login: 'trustpm').update!(status: User::STATUS_ACTIVE)");
    record(w, 'T13', { reader: /^Not running as trusted: Paula Manager, who trusted it, may no longer trust templates\.$/,
                       readerLinks: 0, admin: /may no longer trust templates\. Open the template$/, adminLinks: 1 },
           { reader: reader.line, readerLinks: reader.links, admin: admin.line, adminLinks: admin.links });
  });

  await w.step('T14', 'a script without a pin', async () => {
    await w.login('trustpm');
    await openTemplate(w, 'Script probe');
    await w.page.locator('#content .contextual').getByRole('link', { name: 'Trust', exact: true }).click();
    await w.settle();
    const own = await lapse(w);
    await w.shot('T14a', 'its own page: the script named, no link');
    await w.login('trustreader');
    await openDashboard(w, 'Scripts');
    const reader = await lapse(w);
    await w.shot('T14b', 'reader, Scripts tab: the shield, no link');
    await w.login('trustpm');
    await openDashboard(w, 'Scripts');
    const pm = await lapse(w);
    await w.shot('T14', 'trustpm, Scripts tab: the shield and the link');
    const unpinned = /^Not running as trusted: it loads https:\/\/cdn\.jsdelivr\.net\/npm\/canvas-confetti@1\.9\.3\/dist\/confetti\.browser\.min\.js without a pin to a hash or an integrity attribute\./;
    record(w, 'T14', { own: unpinned, ownLinks: 0, reader: unpinned, readerLinks: 0, pm: unpinned, pmLinks: 1 },
           { own: own.line, ownLinks: own.links, reader: reader.line, readerLinks: reader.links, pm: pm.line, pmLinks: pm.links });
  });

  await w.step('T11', 'setting off: no trust anywhere', async () => {
    await w.login('admin');
    await adminMenu(w, 'Plugins');
    await w.page.locator('tr', { hasText: 'Redmine Reporter Dashboards plugin' }).getByRole('link', { name: 'Configure' }).click();
    await w.settle();
    await w.page.locator('#content .tabs').getByRole('link', { name: 'Trusted templates' }).click();
    await w.page.uncheck('#settings_trusted_templates');
    await w.page.getByRole('button', { name: 'Apply' }).click();
    await w.settle();
    await openTemplate(w);
    const trustLinks = await w.page.locator('#content .contextual a', { hasText: 'Trust' }).count();
    await w.shot('T11a', 'template page, no trust UI');
    await w.login('trustreader');
    await openProject(w);
    await menu(w, 'Project dashboard');
    const notices = await w.page.locator('.reporter-trusted-notice, .reporter-trust-shield').count();
    const a = await probe(w, 'a');
    await w.shot('T11', 'dashboard untrusted');
    record(w, 'T11', { trustLinks: 0, notices: 0, a: /^blocked/ }, { trustLinks, notices, a });
  });

  return w.done();
}

fs.mkdirSync(OUT, { recursive: true });
const summary = {};
for (const browserName of BROWSERS) {
  for (const width of WIDTHS) {
    console.log(`== ${browserName} ${width}`);
    const records = await walk(browserName, width);
    summary[`${browserName}-${width}`] = {
      failed: records.filter(r => r.failed).map(r => `${r.step}: ${r.failed}`),
      mismatched: records.filter(r => r.ok === false).map(r => `${r.step}: ${JSON.stringify(r.actual)}`),
      passed: records.filter(r => r.ok === true).map(r => r.step),
      // The probe tries what only a trusted frame may do, so an UNTRUSTED frame refusing it
      // under its CSP is the expected result, not a page error. Counted, not listed.
      blockedByCsp: records.flatMap(r => (r.errors || []).filter(e => CSP_REFUSAL.test(e))).length,
      errors: records.flatMap(r => (r.errors || []).filter(e => !CSP_REFUSAL.test(e)).map(e => `${r.step}: ${e}`)),
      sideways: records.filter(r => r.sidewaysScroll).map(r => r.step)
    };
  }
}
fs.writeFileSync(path.join(OUT, 'summary.json'), JSON.stringify(summary, null, 2) + '\n');
console.log(JSON.stringify(summary, null, 2));

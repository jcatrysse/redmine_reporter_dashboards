// The asset-policy walk (Jan, 2026-12-18): does the Scripts tab of the plugin settings say what
// the policy does, and does a render then do what the page said? Walked as the administrator
// through the visible controls, with the data of seed.rb plus asset_policy_seed.rb. Like the
// other walks it records rather than asserts.
//
//   WALK_URL=http://127.0.0.1:3000 WALK_REDMINE_DIR=/path/to/redmine WALK_OUT=tmp/asset_policy \
//     node test/walkthrough/asset_policy.mjs
//
// Since Jan's decision of 2026-12-18 this Redmine's own https origin needs no list line, so the
// walk runs on three own origins, set by the seed (WALK_ORIGIN): https, http and an unknown host
// name. Over https on 127.0.0.1 the own URL that is not a file (B) is fetched and refused as a
// loopback address, which is what an internal Redmine sees.
//
// The scenarios (admin; start: Administration » Plugins » Configure » Scripts tab):
//   A00          the tab as it opens: the three mode labels, the info lines and the example
//   <mode>-<list> on the https origin, for each mode (bundled, redmine, external) and each list (empty; only this
//                Redmine's host; only a third-party host; one pinned URL): choose the mode, type
//                the list, Apply, open the Scripts tab again, reload; then Projects » Harbour »
//                Settings » Reports and dashboards » "Asset policy images", and record which of
//                its four images were drawn and which notices the report shows:
//                A a file of this Redmine, B a URL of this Redmine that is not a file,
//                C an image on the listed host, D the pinned URL.
//   O-<origin>-<mode>-<list>  on the http and the unknown origin: Redmine and External with an
//                empty list, External with a listed host, and the report for each.
//   N01..N06     admin in Dutch: the unused-list notices, External with an empty list, and the
//                own-host notices on http and on an unknown host name, then back to English.
//
// Renders are walked at the first width only: the width changes the page, not the render.
// WALK_WIDTHS defaults to 1366,1024.
import { execSync } from 'node:child_process';
import path from 'node:path';
import { Walker } from './lib.mjs';

const OUT = process.env.WALK_OUT || 'tmp/asset_policy';
const BROWSERS = (process.env.WALK_BROWSERS || 'chromium,firefox').split(',');
const WIDTHS = (process.env.WALK_WIDTHS || '1366,1024').split(',').map(Number);
const OWN_HOST = new URL(process.env.WALK_URL || 'http://127.0.0.1:3000').hostname;
const OWN_HOST_PORT = new URL(process.env.WALK_URL || 'http://127.0.0.1:3000').host;
const PIN = 'https://cdn.jsdelivr.net/gh/twitter/twemoji@14.0.2/assets/72x72/1f601.png ' +
            'sha384-buN0x9REosD5b6Ebd61xho8LRKp7ReSOSoKbFUa5wwFjkg2T106vVOcR4nurybwj';
const LISTS = { empty: '', own: OWN_HOST, third: 'cdn.jsdelivr.net', pin: PIN };
const MODES = ['bundled', 'redmine', 'external'];

function seed(origin = 'https', keepLanguage = false) {
  const dir = process.env.WALK_REDMINE_DIR || '/opt/redmine70';
  const here = path.dirname(new URL(import.meta.url).pathname);
  execSync(`bundle exec rails runner ${here}/asset_policy_seed.rb -e development`,
           { cwd: dir, stdio: 'inherit',
             env: { ...process.env, WALK_ORIGIN: origin, WALK_HOST: OWN_HOST_PORT,
                    WALK_KEEP_LANGUAGE: keepLanguage ? '1' : '' } });
}

// A menu link by its class where a person finds it (round3.mjs, without the phone flyout:
// this walk does not go below 1024 px).
async function menuLink(t, cls) {
  for (const place of ['#main-menu', '#top-menu', '#admin-menu', '#admin-index']) {
    const link = t.page.locator(`${place} a.${cls}`).first();
    if ((await link.count()) === 0 || !(await link.isVisible())) continue;
    await link.click();
    await t.settle();
    return;
  }
  await t.page.locator('#account .dropdown-trigger').click();
  await t.page.locator(`#account a.${cls}`).first().click();
  await t.settle();
}

async function openScriptsTab(t) {
  await t.page.locator('#tab-scripts').click();
  await t.page.waitForSelector('#tab-content-scripts #settings_asset_policy', { state: 'visible' });
}

async function openPluginSettings(t) {
  await t.go('/');
  await menuLink(t, 'administration');
  await menuLink(t, 'plugins');
  await t.page.locator('#plugin-redmine_reporter_dashboards a', { hasText: /Configure|Configureren/ }).click();
  await t.settle();
  await openScriptsTab(t);
}

async function scriptsFacts(t) {
  return t.page.evaluate(() => {
    const text = el => el.innerText.replace(/\s+/g, ' ').trim();
    const tab = document.querySelector('#tab-content-scripts');
    return {
      selectedTab: [...document.querySelectorAll('#content .tabs a.selected')].map(text),
      policy: document.querySelector('#settings_asset_policy')?.value,
      labels: [...document.querySelectorAll('#settings_asset_policy option')].map(text),
      info: [...tab.querySelectorAll('em.info')].slice(0, 2).map(text),
      example: [...tab.querySelectorAll('em.info code')].map(text),
      entries: [...tab.querySelectorAll('#reporter-asset-allowlist-entries tbody tr')].map(text),
      warnings: [...tab.querySelectorAll('.warning')].map(text)
    };
  });
}

async function saveScripts(t, mode, list) {
  await t.page.selectOption('#settings_asset_policy', mode);
  await t.page.fill('#settings_asset_allowlist', list);
  await t.page.locator('#content input[type=submit]').first().click();
  await t.settle();
}

async function openReport(t) {
  await t.go('/');
  await menuLink(t, 'projects');
  await t.page.locator('#content a', { hasText: 'Harbour survey 2026' }).first().click();
  await t.settle();
  await menuLink(t, 'settings');
  await t.page.locator('#tab-reporter_dashboards').click();
  await t.page.waitForSelector('#tab-content-reporter_dashboards table.list', { timeout: 15000 });
  await t.page.locator('#tab-content-reporter_dashboards a', { hasText: 'Asset policy images' }).first().click();
  await t.settle();
  await t.page.waitForTimeout(1500);
  const images = await t.page.frameLocator('#content iframe').locator('img').evaluateAll(
    // A left-out image is replaced by a GIF placeholder; these four are PNGs.
    list => list.map(img => `${img.getAttribute('alt')}: ` +
                            (/^data:image\/png/.test(img.getAttribute('src') || '') ? 'included' : 'left out'))
  ).catch(e => String(e.message).split('\n')[0]);
  const notices = await t.page.locator('.reporter-degradations li, #content .flash, #content div.warning')
    .allInnerTexts();
  return { images, notices: notices.map(n => n.replace(/\s+/g, ' ').trim()) };
}

async function walk(t, render) {
  await t.login('admin');
  await t.step('A00', 'The Scripts tab as it opens', async () => {
    await openPluginSettings(t);
    await t.shot('A00', 'Bundled, empty list: labels and info lines', await scriptsFacts(t));
  });
  for (const mode of MODES) {
    for (const [name, list] of Object.entries(LISTS)) {
      const id = `${mode}-${name}`;
      await t.step(id, `${mode} with list ${name}`, async () => {
        await openPluginSettings(t);
        await saveScripts(t, mode, list);
        const flash = await t.page.locator('#flash_notice').allInnerTexts();
        await openScriptsTab(t);
        await t.shot(`${id}-a`, `Saved ${mode} / ${name}`, { flash, ...(await scriptsFacts(t)) });
        await t.page.reload();
        await t.settle();
        await openScriptsTab(t);
        await t.shot(`${id}-b`, `Reloaded ${mode} / ${name}`, await scriptsFacts(t));
        if (render) await t.shot(`${id}-r`, `The report under ${mode} / ${name}`, await openReport(t));
      });
    }
  }
  for (const origin of ['http', 'unknown']) {
    await t.step(`O-${origin}`, `Own origin ${origin}`, async () => seed(origin));
    for (const [mode, name] of [['redmine', 'empty'], ['external', 'empty'], ['external', 'third']]) {
      const id = `O-${origin}-${mode}-${name}`;
      await t.step(id, `${mode} with list ${name} on an ${origin} own origin`, async () => {
        await openPluginSettings(t);
        await saveScripts(t, mode, LISTS[name]);
        await openScriptsTab(t);
        await t.shot(id, `${mode} / ${name} on ${origin}`, await scriptsFacts(t));
        if (render) await t.shot(`${id}-r`, `The report under ${mode} / ${name} on ${origin}`, await openReport(t));
      });
    }
  }
  await t.step('O-https', 'Own origin https again', async () => seed('https'));
  await t.step('N00', 'Admin in Dutch', async () => {
    await menuLink(t, 'my-account');
    await t.page.selectOption('#user_language', 'nl');
    await t.page.locator('#my_account_form input[type=submit]:visible').first().click();
    await t.settle();
  });
  for (const [id, mode, list, origin] of [['N01', 'redmine', '', 'https'], ['N02', 'bundled', LISTS.third, 'https'],
                                          ['N03', 'redmine', LISTS.third, 'https'], ['N04', 'external', '', 'https'],
                                          ['N05', 'redmine', '', 'http'], ['N06', 'external', '', 'unknown']]) {
    await t.step(id, `In Dutch: ${mode} / ${list || 'empty'} on ${origin}`, async () => {
      if (origin !== 'https') seed(origin, true);
      await openPluginSettings(t);
      await saveScripts(t, mode, list);
      await openScriptsTab(t);
      await t.shot(id, `In Dutch: ${mode} / ${list || 'empty'}`, await scriptsFacts(t));
    });
  }
  await t.step('N98', 'Own origin https again', async () => seed('https', true));
  await t.step('N99', 'Back to English', async () => {
    await menuLink(t, 'my-account');
    await t.page.selectOption('#user_language', 'en');
    await t.page.locator('#my_account_form input[type=submit]:visible').first().click();
    await t.settle();
  });
}

for (const browser of BROWSERS) {
  for (const [index, width] of WIDTHS.entries()) {
    seed();
    const t = new Walker(browser, width, OUT);
    await t.start();
    await walk(t, index === 0);
    const records = await t.done();
    const failed = records.filter(r => r.failed);
    console.log(`${browser} ${width}: ${records.length} records, ${failed.length} failed` +
                (failed.length ? `\n  ${failed.map(r => `${r.step}: ${r.failed}`).join('\n  ')}` : ''));
  }
}

// Build 2, the independent review's findings verified in a real browser against the running
// server (./.codex/start_server.sh + ../../mockup/seed.rb). Prints one line per check.
//   1. cold font cache: the font route delayed 1.5 s; the chart canvas must end up drawn in
//      Noto Sans (compared with a warm-cache render of the same chart, pixel for pixel).
//   2. @font-face src is a path on the page's own origin, and the fonts still load.
//   7. two clicks on Options while the first request is in flight: the form ends up shown.
import { createRequire } from 'node:module';
import crypto from 'node:crypto';
const { chromium } = createRequire('/opt/node-tools/node_modules/')('playwright');
const BASE = process.env.RMP_URL || 'http://127.0.0.1:3000';
const browser = await chromium.launch();

async function login(context) {
  const p = await context.newPage();
  await p.goto(`${BASE}/login`); await p.fill('#username', 'manager'); await p.fill('#password', 'Redmine7Test!');
  await Promise.all([p.waitForNavigation(), p.click('#login-submit')]);
  return p;
}

async function canvasHash(delayFonts) {
  const context = await browser.newContext({ viewport: { width: 1440, height: 1000 } });
  if (delayFonts) {
    await context.route('**/reporter_dashboards/fonts/**', async (route) => {
      await new Promise((r) => setTimeout(r, 1500)); await route.continue();
    });
  }
  const p = await login(context);
  await p.goto(`${BASE}/projects/e2e-project/reporter?tab=2`);
  await p.waitForTimeout(6000);
  const frame = p.frames().find((f) => f !== p.mainFrame());
  const data = await frame.evaluate(() => ({
    png: document.querySelector('canvas').toDataURL(),
    srcs: [...document.querySelectorAll('style')].map((s) => s.textContent).join('').match(/src:url\("[^"]*"\)/g),
    loaded: [...document.fonts].filter((f) => f.family.includes('Noto') && f.status === 'loaded').length,
  }));
  await context.close();
  return { hash: crypto.createHash('sha256').update(data.png).digest('hex').slice(0, 16), srcs: data.srcs, loaded: data.loaded };
}

const warm = await canvasHash(false);
const cold = await canvasHash(true);
console.log(`1. canvas warm ${warm.hash} | cold (fonts +1.5 s) ${cold.hash} | ${warm.hash === cold.hash ? 'SAME (redrawn in Noto)' : 'DIFFERENT'}`);
console.log(`2. @font-face src: ${JSON.stringify(warm.srcs)} | Noto faces loaded in the frame: ${warm.loaded}`);

{
  const context = await browser.newContext({ viewport: { width: 1440, height: 1000 } });
  const p = await login(context);
  await context.route('**/reporter/report_settings**', async (route) => {
    await new Promise((r) => setTimeout(r, 1000)); await route.continue();
  });
  await p.goto(`${BASE}/projects/e2e-project/reporter?tab=1`);
  const gear = p.locator('#reporter-block-report_by_issues__1 a.reporter-report-options');
  await gear.click(); await gear.click();
  await p.waitForTimeout(3000);
  const visible = await p.locator('#report_by_issues__1-settings form').isVisible();
  console.log(`7. two clicks while the request is in flight: form visible = ${visible}`);
  await context.close();
}
await browser.close();

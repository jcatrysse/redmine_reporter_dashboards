// Administration: the plugin settings page (assets, mail, engine), its engine check with a
// real engine run, Reports in the admin menu, and the statistics JSON endpoint; refusals.
import { e2e } from '../../.codex/e2e/lib.mjs';

const t = await e2e('admin');
const fail = (msg) => t.problems.push(msg);

await t.login('admin');
await t.go('/settings/plugin/redmine_reporter_dashboards');
await t.sudo();
await t.shot('settings', 'Plugin settings: asset policy, mail limits, external addresses and the PDF engine preference');
// Save unchanged: round trip.
await t.page.locator('#content input[type=submit]').first().click();
await t.page.waitForLoadState('load');
await t.settle();
await t.sudo();
t.check('save settings');
if (!(await t.page.locator('#flash_notice').count())) fail('saving the plugin settings shows no confirmation');
await t.shot('settings-saved', 'Settings saved: Redmine\'s "Successful update" notice');

// Reports in the admin menu.
await t.go('/admin');
await t.page.locator('#admin-menu a, #content a', { hasText: /^\s*Reports\s*$/ }).first().click();
await t.page.waitForLoadState('load');
await t.settle();
t.check('admin menu, Reports');
if (!t.page.url().endsWith('/admin/reporter_dashboards')) fail(`Reports in the admin menu opened ${t.page.url()}`);
await t.shot('reports', 'Administration, Reports: templates, schedules, sent mail and share links of every project');

// The engine check: a status line on the settings' PDF tab. The old preflight address lands there.
await t.go('/admin/reporter_dashboards/preflight');
if (!t.page.url().includes('/settings/plugin/redmine_reporter_dashboards')) fail(`the old preflight address opened ${t.page.url()}`);
const status = t.page.locator('#reporter-preflight-status');
await t.shot('preflight', 'Plugin settings, tab PDF: the engine check and its "Check again"');
await t.page.locator('#reporter-preflight-run').click();
await t.page.waitForLoadState('load');
await t.settle();
await t.sudo();
t.check('preflight run');
const out = (await status.innerText()).replace(/\s+/g, ' ');
console.log('  preflight: ' + out);
if (!/Every check passed|Nothing failed/.test(out)) fail(`the engine check reports: ${out}`);
await t.page.locator('#reporter-preflight-details > legend').click();
if (!(await t.page.locator('#reporter-preflight-details table.list tbody tr').first().isVisible())) fail('the engine check shows no details');
await t.shot('preflight-run', 'Engine check run: the engine rendered a probe, the details say what actually worked');

// Statistics endpoint (JSON), as admin, manager, outsider on the private project, and anonymous.
async function json(path) {
  const r = await t.page.request.get(t.BASE + path);
  let body = null;
  try { body = await r.json(); } catch { /* not json */ }
  return [r.status(), body];
}
let [s, b] = await json('/sql/stats/monthly_flow?project_id=e2e-project&months=3');
if (s !== 200 || !b || !Array.isArray(b.labels) || b.labels.length !== 3) fail(`stats as admin: ${s} ${JSON.stringify(b)}`);
else console.log(`  stats admin: total=${b.total} labels=${b.labels.join(',')}`);
[s, b] = await json('/sql/stats/monthly_flow?project_id=e2e-project&months=999');
if (s !== 200 || b.months !== 24) fail(`stats months cap: ${s} months=${b && b.months}`);
[s] = await json('/sql/stats/monthly_flow?project_id=nope');
if (s !== 404) fail(`stats unknown project: ${s}`);
await t.go('/sql/stats/monthly_flow?project_id=e2e-project&months=3');
await t.shot('stats-json', 'The monthly-flow statistics endpoint answers JSON for a visible project (months capped at 24)', { full: false });

await t.login('outsider');
[s] = await json('/sql/stats/monthly_flow?project_id=e2e-private');
if (s !== 404) fail(`stats private project as outsider: ${s}, expected 404`);
await t.go('/settings/plugin/redmine_reporter_dashboards', { status: 403 });
await t.go('/admin/reporter_dashboards/preflight', { status: 403 });
await t.shot('outsider-refused', 'A non-admin: plugin settings and preflight refused (403); the private project\'s statistics answer 404');

await t.anonymous();
const r = await t.page.request.get(t.BASE + '/sql/stats/monthly_flow?project_id=e2e-project', { maxRedirects: 0 });
if (r.status() === 200) fail('anonymous got statistics');

await t.done();

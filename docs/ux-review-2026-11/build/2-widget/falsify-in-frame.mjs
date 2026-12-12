// Build 2: the shared-layout claim measured INSIDE the real report frames, Noto Sans loaded.
// For every chart: Chart.js's chartArea against the server layout's plot, in % of the canvas.
//   node docs/ux-review-2026-11/build/2-widget/falsify-in-frame.mjs            # screen face
//   STRIP=1 node docs/ux-review-2026-11/build/2-widget/falsify-in-frame.mjs    # family removed
// STRIP=1 deletes `family` from every font option and redraws, i.e. Chart.js's own default
// face, which is what the screen output drew before this build. `chart_family` says which ran.
import { createRequire } from 'node:module';
const { chromium } = createRequire('/opt/node-tools/node_modules/')('playwright');
const b = await chromium.launch(); const p = await (await b.newContext({viewport:{width:1440,height:1000}})).newPage();
const errors = [];
p.on('console', m => { if (m.type() === 'error') errors.push(m.text()); });
await p.goto('http://127.0.0.1:3000/login'); await p.fill('#username','manager'); await p.fill('#password','Redmine7Test!');
await Promise.all([p.waitForNavigation(), p.click('#login-submit')]);
for (const tab of [1,2,3]) {
  await p.goto('http://127.0.0.1:3000/projects/e2e-project/reporter?tab=' + tab); await p.waitForTimeout(3000);
  for (const f of p.frames()) {
    if (f === p.mainFrame()) continue;
    if (process.env.STRIP) await f.evaluate(() => { window.__strip = true; }).catch(() => {});
    const r = await f.evaluate(async () => {
      await document.fonts.ready;
      if (window.__strip) {
        const strip = (o) => { if (o && typeof o === 'object') { if (o.font && typeof o.font === 'object') delete o.font.family; Object.values(o).forEach(strip); } };
        document.querySelectorAll('script[data-rd-chart-config]').forEach(s => { const c = window.Chart && Chart.getChart('rrd-chart-' + JSON.parse(s.textContent).id); if (c) { strip(c.config.options); c.update('none'); } });
      }
      const noto = document.fonts.check('12px "Noto Sans"') && [...document.fonts].some(ff => ff.family.includes('Noto') && ff.status === 'loaded');
      const out = [];
      document.querySelectorAll('script[data-rd-chart-config]').forEach(s => {
        const cfg = JSON.parse(s.textContent); const c = window.Chart && Chart.getChart('rrd-chart-' + cfg.id);
        if (!c) return; const a = c.chartArea, pl = cfg.axis.plot;
        const w = cfg.canvas.width, h = cfg.canvas.height, cw = c.width, ch = c.height;
        // scale the layout's plot to the drawn canvas size
        const sx = cw / w, sy = ch / h;
        out.push({ id: cfg.id, sized: [cw, ch, w, h], dl: ((a.left - pl.x*sx)/cw*100).toFixed(2), dr: ((a.right - (pl.x+pl.width)*sx)/cw*100).toFixed(2), dt: ((a.top - pl.y*sy)/ch*100).toFixed(2), db: ((a.bottom - (pl.y+pl.height)*sy)/ch*100).toFixed(2) });
      });
      const first = document.querySelector('script[data-rd-chart-config]'); const fc = first && window.Chart && Chart.getChart('rrd-chart-' + JSON.parse(first.textContent).id); const chartFace = fc ? ((fc.config.options.plugins.title.font || {}).family || 'Chart.js default') : null; return { noto, body_family: getComputedStyle(document.body).fontFamily, chart_family: chartFace, out };
    }).catch(e => ({ err: String(e) }));
    if (r.out && r.out.length || r.err) console.log('tab', tab, JSON.stringify(r));
  }
}
console.log('console errors:', JSON.stringify(errors));
await b.close();

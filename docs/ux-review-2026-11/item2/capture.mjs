// UX review 2026-11, item 2 (report widget). Mockup only: nothing is written to Redmine.
// Captures explain.png, layout.png, title-variants.png, corners.png, font.png, simple.png
// from a running Redmine (./.codex/start_server.sh, then ../mockup/seed.rb), as user
// `manager`, 1440 wide, deviceScaleFactor 2.
//
//   node docs/ux-review-2026-11/item2/capture.mjs            # all
//   node docs/ux-review-2026-11/item2/capture.mjs font       # by name
//
// The widget used throughout is the first widget of the "Charts" tab: template
// "Status charts" (starters/chart-report.liquid) on the saved query "UX open issues".
// Variants are clones of that real widget (same srcdoc, same sandbox), placed side by side
// on the same page; only CSS is injected. bypassCSP is needed for that injection only.
import { createRequire } from 'node:module';
import { execSync } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

function loadPlaywright() {
  const roots = [process.cwd() + '/', '/opt/node-tools/node_modules/', '/usr/local/lib/node_modules/', '/usr/lib/node_modules/'];
  try { roots.push(execSync('npm root -g', { stdio: ['ignore', 'pipe', 'ignore'] }).toString().trim() + '/'); } catch { /* no npm */ }
  for (const r of roots) { try { return createRequire(r)('playwright'); } catch { /* next */ } }
  throw new Error('Playwright not found');
}

const HERE = path.dirname(fileURLToPath(import.meta.url));
const OUT = HERE;
const BASE = process.env.RMP_URL || 'http://127.0.0.1:3000';
const PASSWORD = process.env.RMP_USER_PASSWORD || process.env.RMP_ADMIN_PASSWORD || 'Redmine7Test!';
const P = '/projects/e2e-project/reporter';
const BOX = '#reporter-block-report_by_issues';
const only = process.argv.slice(2);
const want = (n) => only.length === 0 || only.includes(n);
const FRAME_JS = fs.readFileSync(path.join(HERE, '..', 'mockup', 'report-frame.js'), 'utf8');
const FRAME_CSS = fs.readFileSync(path.join(HERE, '..', 'mockup', 'report-frame.css'), 'utf8');

const { chromium } = loadPlaywright();
const browser = await chromium.launch();
const context = await browser.newContext({ viewport: { width: 1440, height: 900 }, deviceScaleFactor: 2, bypassCSP: true, locale: 'en-GB', timezoneId: 'Europe/Brussels' });
const page = await context.newPage();
await page.goto(`${BASE}/login`);
await page.fill('#username', 'manager');
await page.fill('#password', PASSWORD);
await Promise.all([page.waitForNavigation(), page.click('#login-submit')]);

// Noto Sans as Redmine 7 ships it (app/assets/fonts, @font-face in application.css), as
// data URLs: the report frame's CSP has no font-src, so this is the mockup's way in.
let NOTO = '';
{
  const css = await page.evaluate(() => Array.from(document.styleSheets).map((s) => s.href).filter(Boolean));
  const app = css.find((h) => /application/.test(h));
  const text = await (await page.request.get(app)).text();
  for (const [file, weight, style] of [['NotoSans-Regular', 400, 'normal'], ['NotoSans-Bold', 700, 'normal'], ['NotoSans-Italic', 400, 'italic']]) {
    const m = text.match(new RegExp(`url\\(["']?([^)"']*${file}[^)"']*\\.woff2)`));
    const body = await (await page.request.get(new URL(m[1], app).toString())).body();
    NOTO += `@font-face{font-family:"Noto Sans";font-weight:${weight};font-style:${style};src:url(data:font/woff2;base64,${body.toString('base64')}) format("woff2");}`;
  }
}

// --- frame styles -------------------------------------------------------------------------
// "Redmine" default: what the plugin's default report stylesheet would look like if it
// followed core 7.0 (application.css: body 14px --oc-gray-9, links --oc-blue-9 without
// underline, h2/h3 sizes and --oc-gray-7, table.list colours). Template content and order
// untouched: its h1, its count line, its sections, its charts stay.
const FONT_STACK = {
  noto: '"Noto Sans", sans-serif',
  system: 'system-ui, -apple-system, "Segoe UI", Roboto, "Helvetica Neue", Arial, sans-serif',
  today: 'Helvetica, Arial, sans-serif',
};
const redmineCss = (family) => `
html, body { background: transparent; }
body { font-family: ${family}; font-size: 14px; line-height: 1.5; color: #212529; }
h1, h2, h3, h4 { font-family: ${family}; color: #495057; margin: 0 0 6px; }
h1 { font-size: 20px; font-weight: 700; }
h2 { font-size: 15px; font-weight: 700; margin-top: 4px; }
.rrd-muted, small, figcaption { color: #868e96; font-size: 13px; }
a { color: #1864ab; text-decoration: none; }
a:hover { text-decoration: underline; }
.rrd-card { border: 0; padding: 0; margin: 0 0 16px; }
table { border-collapse: collapse; width: 100%; }
th { background: #e9ecef; font-size: 14px; font-weight: 700; padding: 4px 6px; border-bottom: 2px solid #ced4da; }
td { padding: 3px 6px; border-bottom: 0; border-top: 1px solid #ced4da; }
tbody tr:hover td { background: #fff9db; }
`;
const fontOnlyCss = (family) => `body, h1, h2, h3, h4, th, td { font-family: ${family}; }`;
// Chart.js text in the same family (the emitter sets sizes only, so Chart.js's own default
// family applies today: chartjs_emitter.rb:227-287 set no 'family').
const chartFont = (family, grey) => `(() => {
  document.querySelectorAll('.rrd-chart-frame canvas').forEach((c) => {
    const ch = window.Chart && window.Chart.getChart && window.Chart.getChart(c);
    if (!ch) return;
    const o = ch.config.options;
    const f = (x) => Object.assign(x || {}, { family: ${JSON.stringify(family)} });
    o.plugins = o.plugins || {};
    if (o.plugins.legend && o.plugins.legend.labels) { o.plugins.legend.labels.font = f(o.plugins.legend.labels.font); ${grey ? "o.plugins.legend.labels.color = '#868e96';" : ''} }
    if (o.plugins.title) { o.plugins.title.font = f(o.plugins.title.font); ${grey ? "o.plugins.title.color = '#495057';" : ''} }
    Object.values(o.scales || {}).forEach((s) => {
      if (s.ticks) { s.ticks.font = f(s.ticks.font); ${grey ? "s.ticks.color = '#868e96';" : ''} }
      if (s.title) { s.title.font = f(s.title.font); ${grey ? "s.title.color = '#868e96';" : ''} }
      ${grey ? "if (s.grid) s.grid.color = '#e9ecef';" : ''}
    });
    ch.update('none');
  });
})()`;

// --- page helpers -------------------------------------------------------------------------
async function go(url) {
  await page.setViewportSize({ width: 1440, height: 900 });
  await page.goto(BASE + url);
  await page.waitForLoadState('load');
  const h = await page.evaluate(() => document.documentElement.scrollHeight);
  await page.setViewportSize({ width: 1440, height: Math.min(Math.max(h, 900), 12000) });
  await page.waitForTimeout(2500);
}

async function framesByTag() {
  const out = {};
  for (const f of page.frames()) {
    if (f === page.mainFrame()) continue;
    const h = await f.frameElement().catch(() => null);
    if (!h) continue;
    const tag = await h.evaluate((e) => e.dataset.ux || null);
    if (tag) out[tag] = { frame: f, handle: h };
  }
  return out;
}

async function fitFrames() {
  await page.waitForTimeout(600);
  for (const { frame, handle } of Object.values(await framesByTag())) {
    const h = await frame.evaluate(() => Math.ceil(document.documentElement.getBoundingClientRect().height));
    await handle.evaluate((e, hh) => { e.style.height = `${hh + 4}px`; e.style.minHeight = '0'; }, h);
  }
  const h = await page.evaluate(() => document.documentElement.scrollHeight);
  await page.setViewportSize({ width: 1440, height: Math.min(Math.max(h, 900), 12000) });
  await page.waitForTimeout(400);
}

// Builds a stage of clones of BOX. variants: [{ tag, caption, title, box, frameCss, chartJs, crop }]
async function stage(variants, { cols, legend, width } = {}) {
  await page.evaluate(({ variants, BOX, cols, legend, width }) => {
    const src = document.querySelector(BOX);
    const content = document.querySelector('#content');
    const st = document.createElement('div');
    st.id = 'ux-stage';
    st.style.cssText = `display:grid;grid-template-columns:${cols || `repeat(${variants.length},minmax(0,1fr))`};gap:28px;align-items:start;padding:20px 16px 24px;background:#fff;${width ? `width:${width}px;` : ''}`;
    variants.forEach((v) => {
      const col = document.createElement('div');
      col.className = 'ux-col';
      if (v.caption) {
        const cap = document.createElement('div');
        cap.className = 'ux-cap';
        cap.innerHTML = v.caption;
        cap.style.cssText = 'font:600 14px/1.4 "Noto Sans",sans-serif;color:#212529;margin:0 0 8px;min-height:40px';
        col.appendChild(cap);
      }
      let box;
      if (v.html) {
        box = document.createElement('div');
        box.innerHTML = v.html;
      } else {
        box = src.cloneNode(true);
        box.id = `${src.id}-${v.tag}`;
        box.querySelectorAll('iframe').forEach((f) => { f.dataset.ux = v.tag; });
        const ctx = box.querySelector(':scope > .contextual');
        if (ctx) ctx.remove();
      }
      col.appendChild(box);
      st.appendChild(col);
    });
    if (legend) {
      const lg = document.createElement('div');
      lg.className = 'ux-legend';
      lg.innerHTML = legend;
      st.appendChild(lg);
    }
    Array.from(content.children).forEach((c) => { c.style.display = 'none'; });
    content.prepend(st);
    window.scrollTo(0, 0);
  }, { variants, BOX, cols, legend, width });
  await page.waitForTimeout(2500);
  const fr = await framesByTag();
  for (const v of variants) {
    if (v.title) await page.evaluate(({ id, html }) => { document.querySelector(`#${id} > h3`).innerHTML = html; }, { id: `reporter-block-report_by_issues-${v.tag}`, html: v.title });
    if (v.box) await page.evaluate(({ id, css }) => { document.querySelector(`#${id}`).style.cssText += css; }, { id: `reporter-block-report_by_issues-${v.tag}`, css: v.box });
    if (v.iframe) await page.evaluate(({ tag, css }) => { document.querySelector(`iframe[data-ux="${tag}"]`).style.cssText += css; }, { tag: v.tag, css: v.iframe });
    const f = fr[v.tag] && fr[v.tag].frame;
    if (!f) continue;
    if (v.frameCss) await f.addStyleTag({ content: v.frameCss });
    if (v.chartJs) await f.evaluate(v.chartJs);
  }
  await fitFrames();
  for (const v of variants) {
    if (v.crop) {
      await page.evaluate(({ id, crop }) => {
        const b = document.querySelector(`#${id}`);
        b.style.maxHeight = `${crop}px`; b.style.overflow = 'hidden'; b.style.position = 'relative';
        const fade = document.createElement('div');
        fade.style.cssText = 'position:absolute;left:0;right:0;bottom:0;height:48px;background:linear-gradient(rgba(255,255,255,0),#fff)';
        b.appendChild(fade);
      }, { id: `reporter-block-report_by_issues-${v.tag}`, crop: v.crop });
    }
  }
}

async function shot(name, selector = '#ux-stage') {
  const loc = page.locator(selector).first();
  await loc.scrollIntoViewIfNeeded();
  await page.waitForTimeout(300);
  await loc.screenshot({ path: path.join(OUT, `${name}.png`) });
  console.log('wrote', name);
}

// Draws labelled boxes over the page. items: [{ rect:{x,y,w,h} (document coords), color, label, pos }]
async function overlay(items) {
  await page.evaluate((items) => {
    items.forEach((it) => {
      const r = it.rect;
      const pad = it.pad ?? 3;
      const b = document.createElement('div');
      b.className = 'ux-ov';
      b.style.cssText = `position:absolute;z-index:9999;pointer-events:none;left:${r.x - pad}px;top:${r.y - pad}px;width:${r.w + 2 * pad}px;height:${r.h + 2 * pad}px;border:2px ${it.dashed ? 'dashed' : 'solid'} ${it.color};border-radius:4px;box-sizing:border-box`;
      document.body.appendChild(b);
      if (!it.label) return;
      const l = document.createElement('div');
      l.className = 'ux-ov';
      l.innerHTML = it.label;
      const pos = it.pos || 'tl';
      const base = `position:absolute;z-index:10000;pointer-events:none;background:${it.color};color:#fff;font:600 12px/1.35 "Noto Sans",sans-serif;padding:2px 7px;border-radius:3px;white-space:nowrap;`;
      let where = '';
      if (pos === 'tl') where = `left:${r.x - pad}px;top:${r.y - pad - 20}px;`;
      if (pos === 'tr') where = `left:${r.x + r.w + pad}px;top:${r.y - pad - 20}px;transform:translateX(-100%);`;
      if (pos === 'bl') where = `left:${r.x - pad}px;top:${r.y + r.h + pad + 2}px;`;
      if (pos === 'br') where = `left:${r.x + r.w + pad}px;top:${r.y + r.h + pad + 2}px;transform:translateX(-100%);`;
      if (pos === 'in') where = `left:${r.x + 4}px;top:${r.y + 4}px;`;
      if (pos === 'inr') where = `left:${r.x + r.w - 4}px;top:${r.y + 4}px;transform:translateX(-100%);`;
      if (pos === 'r') where = `left:${r.x + r.w + pad + 8}px;top:${r.y + r.h / 2 - 10}px;`;
      l.style.cssText = base + where;
      document.body.appendChild(l);
    });
  }, items);
}

// Rects of elements inside a tagged frame, in document coordinates of the page.
async function frameRects(tag, selectors) {
  const { frame, handle } = (await framesByTag())[tag];
  const off = await handle.evaluate((e) => {
    const r = e.getBoundingClientRect();
    return { x: r.left + window.scrollX + e.clientLeft, y: r.top + window.scrollY + e.clientTop };
  });
  const inner = await frame.evaluate((sels) => sels.map((s) => {
    const list = Array.from(document.querySelectorAll(s.sel));
    const el = list[s.i || 0];
    if (!el) return null;
    const r = el.getBoundingClientRect();
    return { x: r.left, y: r.top, w: r.width, h: r.height };
  }), selectors);
  return inner.map((r) => r && { x: r.x + off.x, y: r.y + off.y, w: r.w, h: r.h });
}

async function pageRect(selector) {
  return page.evaluate((s) => {
    const e = document.querySelector(s);
    const r = e.getBoundingClientRect();
    return { x: r.left + window.scrollX, y: r.top + window.scrollY, w: r.width, h: r.height };
  }, selector);
}

const BLUE = '#1971c2';
const ORANGE = '#e8590c';
const PDF_ICON = () => page.evaluate((BOX) => document.querySelector(`${BOX} h3 a.reporter-report-pdf`).outerHTML, BOX);
const QUERY_LINK = () => page.evaluate((BOX) => document.querySelector(`${BOX} h3 a:not(.reporter-report-pdf)`).outerHTML, BOX);
const COUNT = () => page.evaluate((BOX) => (document.querySelector(`${BOX} h3`).textContent.match(/\((\d+)\)\s*Export/) || document.querySelector(`${BOX} h3`).textContent.match(/\((\d+)\)\s*$/m))[1], BOX);
const TEMPLATE_NAME = 'Status charts';

// =========================================================================== 1. explain
if (want('explain')) {
  await go(`${P}?tab=2`);
  const legend = `
    <div style="font:14px/1.5 'Noto Sans',sans-serif;color:#212529;padding-top:48px">
      <p style="margin:0 0 10px"><span style="display:inline-block;width:14px;height:14px;background:${BLUE};border-radius:3px;vertical-align:-2px"></span>
        <b>Blauw: de plugin.</b> Hetzelfde voor elk sjabloon. Het sjabloon kan dit niet wijzigen.</p>
      <p style="margin:0 0 10px"><span style="display:inline-block;width:14px;height:14px;background:${ORANGE};border-radius:3px;vertical-align:-2px"></span>
        <b>Oranje: het sjabloon.</b> Wat er staat, in welke volgorde, welke grafieken en tabellen. De auteur kiest.</p>
      <p style="margin:0 0 10px"><span style="display:inline-block;width:14px;height:14px;border:2px dashed ${ORANGE};border-radius:3px;vertical-align:-3px;box-sizing:border-box"></span>
        <b>Gestreept: samen.</b> Het sjabloon vraagt het element, de plugin geeft het zijn standaardopmaak
        (lettertype Helvetica/Arial, groottes, kleuren, tabellijnen, kaartrand, grafiekkleuren).</p>
      <p style="margin:16px 0 0;color:#495057">Die standaardopmaak is één stylesheet van de plugin, voor scherm en PDF.
        Een sjabloon mag er een eigen <code>&lt;style&gt;</code> bovenop zetten.</p>
    </div>`;
  await stage([{ tag: 'x', caption: '' }], { cols: '960px 1fr', legend: legend.replace('padding-top:48px', 'padding-top:150px') });
  await page.evaluate(() => { document.querySelectorAll('.ux-cap').forEach((c) => c.remove()); document.querySelector('#ux-stage').style.paddingTop = '34px'; });
  await fitFrames();
  // Title bar pieces, measured on text ranges so the boxes sit on the real glyphs.
  const h3parts = await page.evaluate(() => {
    const h3 = document.querySelector('#reporter-block-report_by_issues-x > h3');
    const doc = (r) => ({ x: r.left + window.scrollX, y: r.top + window.scrollY, w: r.width, h: r.height });
    const nodes = Array.from(h3.childNodes);
    const textRange = (pred) => {
      const n = nodes.find((x) => x.nodeType === 3 && pred(x.textContent));
      const rg = document.createRange(); rg.selectNodeContents(n);
      return rg;
    };
    const name = textRange((t) => /Status charts/.test(t));
    const nameTxt = nodes.find((x) => x.nodeType === 3 && /Status charts/.test(x.textContent));
    const startIdx = nameTxt.textContent.indexOf('Status');
    name.setStart(nameTxt, startIdx); name.setEnd(nameTxt, startIdx + 'Status charts'.length);
    // "(E2E project |" text node, the query link, the closing ")"
    const projTxt = nodes.find((x) => x.nodeType === 3 && /E2E project/.test(x.textContent));
    const link = h3.querySelector('a:not(.reporter-report-pdf)');
    const q = document.createRange();
    q.setStart(projTxt, projTxt.textContent.indexOf('('));
    q.setEndAfter(link);
    const after = link.nextSibling; // ")" ... "(38)"
    const cnt = document.createRange();
    const ci = after.textContent.lastIndexOf('(');
    cnt.setStart(after, ci); cnt.setEnd(after, after.textContent.lastIndexOf(')') + 1);
    const pdf = h3.querySelector('a.reporter-report-pdf');
    return { h3: doc(h3.getBoundingClientRect()), name: doc(name.getBoundingClientRect()), query: doc(q.getBoundingClientRect()), count: doc(cnt.getBoundingClientRect()), pdf: doc(pdf.getBoundingClientRect()) };
  });
  const boxR = await pageRect('#reporter-block-report_by_issues-x');
  const ifrR = await pageRect('iframe[data-ux="x"]');
  const [h1, muted, card0, card1, card2, card3, canvas0, table, th] = await frameRects('x', [
    { sel: 'body > h1' }, { sel: 'body > p.rrd-muted' },
    { sel: '.rrd-card', i: 0 }, { sel: '.rrd-card', i: 1 }, { sel: '.rrd-card', i: 2 }, { sel: '.rrd-card', i: 3 },
    { sel: '.rrd-chart-frame', i: 0 }, { sel: 'table' }, { sel: 'thead tr' },
  ]);
  const P_ = (t) => `<span style="opacity:.85">PLUGIN</span> · ${t}`;
  const T_ = (t) => `<span style="opacity:.85">SJABLOON</span> · ${t}`;
  await overlay([
    { rect: boxR, color: BLUE, label: P_('buitenkader: core-klasse <code>.mypage-box</code>'), pos: 'bl', pad: 6 },
    { rect: h3parts.name, color: BLUE, label: P_('naam sjabloon'), pos: 'bl', pad: 2 },
    { rect: h3parts.query, color: BLUE, label: P_('(project | query) als link'), pos: 'tl', pad: 2 },
    { rect: h3parts.count, color: BLUE, label: P_('aantal'), pos: 'bl', pad: 2 },
    { rect: h3parts.pdf, color: BLUE, label: P_('PDF'), pos: 'r', pad: 2 },
    { rect: ifrR, color: BLUE, label: P_('rapportkader: &lt;iframe&gt;, 2px rand, sleepgreep rechtsonder'), pos: 'br', pad: 1 },
    { rect: h1, color: ORANGE, label: T_('eigen kop &lt;h1&gt;'), pos: 'inr', pad: 2 },
    { rect: muted, color: ORANGE, label: T_('eigen telregel "38 issues in scope"'), pos: 'r', pad: 2 },
    { rect: card0, color: ORANGE, dashed: true, label: T_('sectie <code>div.rrd-card</code>') + ' &nbsp;|&nbsp; ' + P_('rand van die sectie'), pos: 'inr', pad: 0 },
    { rect: card1, color: ORANGE, dashed: true, label: T_('sectie'), pos: 'inr', pad: 0 },
    { rect: card2, color: ORANGE, dashed: true, label: T_('sectie'), pos: 'inr', pad: 0 },
    { rect: card3, color: ORANGE, dashed: true, label: T_('sectie, eigen kop &lt;h2&gt;'), pos: 'inr', pad: 0 },
    { rect: canvas0, color: ORANGE, dashed: true, label: T_('<code>{% chart %}</code>: welke grafiek, data, titel') + ' &nbsp;|&nbsp; ' + P_('tekent: Chart.js, standaard 640 px breed, kleuren, font'), pos: 'bl', pad: 4 },
    { rect: { x: table.x, y: table.y, w: table.w, h: table.h }, color: ORANGE, dashed: true, label: T_('tabel: kolommen en rijen') + ' &nbsp;|&nbsp; ' + P_('lettertype, tabellijnen, kleuren'), pos: 'bl', pad: 4 },
  ]);
  void th;
  await shot('explain');
}

// =========================================================================== 2. layout
if (want('layout')) {
  await go(`${P}?tab=1`);
  // The move and delete controls are core-hidden until hover (.mypage-box>.contextual,
  // application.css:2074-2075); shown permanently here so they are visible in one image.
  await page.addStyleTag({ content: '#reporter-project-page .mypage-box > .contextual { opacity: 1 !important; }' });
  await page.evaluate(() => {
    // One wrapper with the dashboard only: its contextual line, tab bar and widget rows.
    const content = document.querySelector('#content');
    const w = document.createElement('div');
    w.id = 'ux-layout';
    w.style.cssText = 'padding:12px 16px 16px;background:#fff';
    w.innerHTML = '<p style="font:600 15px/1.45 \'Noto Sans\',sans-serif;color:#212529;margin:0 0 30px">Bestaat vandaag al: widgets staan in rijen van 1, 2 of 3 naast elkaar en worden verplaatst met de pijltjes in de hoek van elke widget (alleen voor wie het dashboard mag beheren). Pijl links/rechts wisselt binnen de rij; pijl op/neer schuift aan bij de rij erboven/eronder, of maakt een nieuwe rij. Hier staan de knoppen altijd zichtbaar; in Redmine verschijnen ze bij hover.</p>';
    const ctx = content.querySelector(':scope > .contextual');
    const tabs = content.querySelector(':scope > .tabs') || content.querySelector('.tabs');
    const dash = content.querySelector('#reporter-project-page');
    [ctx, tabs, dash].forEach((n) => n && w.appendChild(n));
    Array.from(content.children).forEach((c) => { c.style.display = 'none'; });
    content.prepend(w);
    const act = document.querySelector('#reporter-block-activity');
    if (act) { act.style.maxHeight = '420px'; act.style.overflow = 'hidden'; }
    document.querySelectorAll('#reporter-project-page > .reporter-row').forEach((r) => { r.style.marginTop = '34px'; });
  });
  await page.waitForTimeout(500);
  const rows = await page.evaluate(() => Array.from(document.querySelectorAll('#reporter-project-page > .reporter-row')).map((r) => {
    const b = r.getBoundingClientRect();
    return { x: b.left + scrollX, y: b.top + scrollY, w: b.width, h: b.height, n: r.querySelectorAll(':scope > .mypage-box').length };
  }));
  const ctrls = await page.evaluate(() => Array.from(document.querySelectorAll('#reporter-project-page .mypage-box > .contextual')).map((c) => {
    const b = c.getBoundingClientRect();
    return { x: b.left + scrollX, y: b.top + scrollY, w: b.width, h: b.height };
  }));
  const addR = await pageRect('#reporter-block-form');
  const items = [];
  rows.forEach((r, i) => items.push({ rect: r, color: BLUE, label: `rij ${i + 1}: ${r.n} widget${r.n > 1 ? 's' : ''} naast elkaar`, pos: 'tl', pad: 6 }));
  ctrls.forEach((r, i) => items.push({ rect: r, color: ORANGE, label: i === 0 ? 'bestaande knoppen: omhoog, omlaag, links, rechts; kruisje = verwijderen' : '', pos: 'tr', pad: 3 }));
  items.push({ rect: addR, color: ORANGE, label: 'widget toevoegen (komt bovenaan, in een eigen rij)', pos: 'tr', pad: 3 });
  await overlay(items);
  await shot('layout-a', '#ux-layout');

  // Lower half: what "3 charts next to each other" meant: charts INSIDE one widget.
  await go(`${P}?tab=2`);
  await stage([{ tag: 'g', caption: 'Eerder voorstel "3 grafieken naast elkaar": de grafieken BINNEN één widget (inhoud van het sjabloon), niet drie widgets. Hieronder één widget, volle breedte.' }], { cols: '1fr' });
  const { frame } = (await framesByTag()).g;
  await frame.addStyleTag({ content: NOTO + FRAME_CSS });
  await frame.evaluate(`(${FRAME_JS})(${JSON.stringify({ chartHeight: 230, techPatterns: [] })})`);
  await fitFrames();
  const grid = await frameRects('g', [{ sel: '.ux-chart-grid' }]);
  await overlay([{ rect: grid[0], color: ORANGE, label: '3 grafieken naast elkaar, binnen deze ene widget', pos: 'br', pad: 4 }]);
  await page.evaluate(() => { document.querySelector('#ux-stage').style.paddingTop = '8px'; document.querySelector('.ux-cap').style.marginBottom = '26px'; });
  await shot('layout-b');
}

// =========================================================================== 3. title variants
if (want('titles')) {
  await go(`${P}?tab=2`);
  const pdf = await PDF_ICON();
  const q = await QUERY_LINK();
  const n = await COUNT();
  await stage([
    { tag: 'a', caption: '(a) Alleen de query: <code>&lt;query&gt; (aantal)</code>', title: `${q} (${n}) ${pdf}`, crop: 250 },
    { tag: 'b', caption: '(b) Sjabloon · query (vorig voorstel): <code>&lt;sjabloon&gt; · &lt;query&gt; (aantal)</code>', title: `${TEMPLATE_NAME} · ${q} (${n}) ${pdf}`, crop: 250 },
    { tag: 'c', caption: '(c) Vandaag: <code>&lt;sjabloon&gt; (&lt;project&gt; | &lt;query&gt; ) (aantal)</code>', crop: 250 },
  ], { cols: '1fr' });
  await shot('title-variants');
}

// =========================================================================== 4. corners
if (want('corners')) {
  // Core My page, for reference: the real /my/page box (manager's "Issues assigned to me").
  await page.setViewportSize({ width: 1440, height: 900 });
  await page.goto(`${BASE}/my/page`);
  await page.waitForTimeout(800);
  const coreBox = page.locator('#my-page .mypage-box').first();
  const coreCss = await coreBox.evaluate((e) => { const s = getComputedStyle(e); return `${s.borderTopWidth} ${s.borderTopStyle} ${s.borderTopColor}, radius ${s.borderTopLeftRadius}, shadow ${s.boxShadow}`; });
  console.log('core My page box:', coreCss);
  const coreHtml = await coreBox.evaluate((e) => {
    const c = e.cloneNode(true);
    c.querySelectorAll('.contextual').forEach((x) => x.remove());
    // Same width as the other columns: let the list wrap instead of forcing a scroll.
    return `<div id="my-page" style="all:unset;display:block">${c.outerHTML}</div>`;
  });

  await go(`${P}?tab=2`);
  const pdf = await PDF_ICON();
  const q = await QUERY_LINK();
  const n = await COUNT();
  const title = `${q} (${n}) ${pdf}`;
  const inner = { frameCss: NOTO + redmineCss(FONT_STACK.noto), chartJs: chartFont(FONT_STACK.noto, true), iframe: 'border:0;resize:none;' };
  await stage([
    { tag: 'a', caption: '(a) Core Redmine 7 <code>.mypage-box</code>: rand 1px gray-4, hoek 3px, lichte schaduw', title, ...inner },
    { tag: 'b', caption: '(b) Zachter: rand 1px gray-3, hoek 6px, zelfde schaduw', title, ...inner, box: 'border-color:#dee2e6;border-radius:6px;' },
    { tag: 'c', caption: '(c) Nog zachter: geen rand, hoek 6px, iets sterkere zachte schaduw', title, ...inner, box: 'border:0;border-radius:6px;box-shadow:0 1px 3px rgba(33,37,41,.10),0 2px 8px rgba(33,37,41,.06);' },
    { tag: 'm', caption: 'Ter vergelijking: core Mijn pagina, echt blok (kolommen Project en Tracker verborgen voor de breedte)', html: coreHtml },
  ], { cols: 'repeat(4,minmax(0,1fr))' });
  // Tall widgets next to a short core box: crop all to the same height.
  await page.evaluate(() => {
    document.querySelectorAll('#ux-stage .mypage-box').forEach((b) => {
      b.style.maxHeight = '440px'; b.style.overflow = 'hidden';
    });
    document.querySelectorAll('#ux-stage table.list').forEach((t) => {
      t.querySelectorAll('.project, .tracker, .checkbox').forEach((c) => { c.style.display = 'none'; });
    });
  });
  const rects = await page.evaluate(() => {
    const st = document.querySelector('#ux-stage').getBoundingClientRect();
    return Array.from(document.querySelectorAll('#ux-stage .mypage-box')).map((b) => { const r = b.getBoundingClientRect(); return { x: r.left - st.left, y: r.top - st.top, w: r.width, h: r.height }; });
  });
  fs.writeFileSync(path.join(OUT, '.corners-rects.json'), JSON.stringify(rects));
  await shot('corners-raw');
}

// =========================================================================== 5. font
if (want('font')) {
  await go(`${P}?tab=2`);
  const pdf = await PDF_ICON();
  const q = await QUERY_LINK();
  const n = await COUNT();
  const title = `${q} (${n}) ${pdf}`;
  const base = { title, iframe: 'border:0;resize:none;', box: 'max-height:820px;overflow:hidden;' };
  await stage([
    { tag: 'a', caption: '(a) Redmine-lettertype: Noto Sans, zoals Redmine 7 het meelevert', ...base, frameCss: NOTO + fontOnlyCss(FONT_STACK.noto), chartJs: chartFont(FONT_STACK.noto, false) },
    { tag: 'b', caption: '(b) Systeemlettertype: <code>system-ui</code> (hier Inter; Windows Segoe UI, Mac SF)', ...base, frameCss: fontOnlyCss(FONT_STACK.system), chartJs: chartFont(FONT_STACK.system, false) },
    { tag: 'c', caption: '(c) Vandaag: Helvetica, Arial (hier Liberation Sans)', ...base },
  ]);
  await shot('font');
}

// =========================================================================== 6. simple
if (want('simple')) {
  await go(`${P}?tab=2`);
  const pdf = await PDF_ICON();
  const q = await QUERY_LINK();
  const n = await COUNT();
  await stage([
    { tag: 'now', caption: 'Vandaag' },
    { tag: 'new', caption: 'Voorstel: titel = query, Redmine-lettertype en -stijl, buitenkader zoals core (a), geen binnenkaders. Inhoud zoals het sjabloon ze schreef.', title: `${q} (${n}) ${pdf}`, frameCss: NOTO + redmineCss(FONT_STACK.noto), chartJs: chartFont(FONT_STACK.noto, true), iframe: 'border:0;resize:none;' },
  ]);
  await shot('simple');
}

await browser.close();

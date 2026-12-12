/*
 * The chart bootstrap — the only JavaScript that touches chart data, and it contains no
 * interpolated value at all.
 *
 * WHAT IT IS FOR. `{% chart %}` emits a `<canvas>` and a
 * `<script type="application/json">` block; this file finds the blocks, parses them and
 * builds the charts. That separation is technical-spec.md §6's, and the reason for it is
 * `reference/verification-liquid-js-escaping.md`: as long as a template writes chart data
 * INTO JavaScript, some value ending in a backslash breaks the string it sits in and the
 * whole <script> block dies with a SyntaxError — chart gone, drill links gone, every later
 * statement gone, nothing in any log. Data in a data block cannot do that. There is no
 * JavaScript syntax to break out of, and the five characters that could still end the
 * ELEMENT are escaped server-side by ScriptSafeJson.
 *
 * CHART.JS IS NOT ALLOWED TO AUTO-SCALE. The server computed the axis — min, max, the tick
 * VALUES and the printed tick LABELS — and Chart.js takes those through two callbacks,
 * which cannot travel in JSON. So they are installed here, from arrays in the payload.
 * Left to itself Chart.js picks bounds from the data and a tick count from the canvas
 * size, and the PDF twin of the same chart then disagrees with the screen about what the
 * axis says.
 *
 * READINESS IS NOT THE AUTHOR'S JOB. begin() before the chart is constructed and end()
 * after, both here, so `chart_shell.js`'s contract covers every chart without a template
 * ever mentioning it. A chart that throws still calls fail(), which still counts as
 * finished: one broken chart must not hold the document open until the watchdog and cost
 * the reader every OTHER chart.
 */
(function (global) {
  'use strict';

  var SELECTOR = 'script[type="application/json"][data-rd-chart-config]';

  function readiness() {
    return global.__rd || { begin: function () {}, end: function () {}, fail: function () {} };
  }

  // A payload that does not parse is a bug in this plugin, not in the report. It is
  // reported through fail() so the degradation reaches the render's diagnostics, and the
  // rest of the document still draws.
  function parseConfig(node) {
    try {
      return JSON.parse(node.textContent);
    } catch (e) {
      return null;
    }
  }

  // THE TWO FUNCTIONS JSON CANNOT CARRY.
  //
  // afterBuildTicks replaces whatever Chart.js decided with exactly the server's values;
  // the label callback prints exactly the server's strings, so no locale-dependent number
  // formatting can differ between the browser and the PDF.
  function pinScale(options, axis) {
    if (!options || !options.scales || !axis || !axis.ticks) { return; }
    var scale = options.scales[axis.value_axis];
    if (!scale) { return; }

    var values = axis.ticks;
    var labels = axis.tick_labels || [];

    scale.afterBuildTicks = function (built) {
      built.ticks = values.map(function (value) { return { value: value }; });
    };
    scale.ticks = scale.ticks || {};
    scale.ticks.callback = function (value) {
      var index = values.indexOf(value);
      return index === -1 ? String(value) : labels[index];
    };
  }

  // B5 — A TOOLTIP THAT PRINTS A MAGNITUDE. A negated series hangs below the baseline so a
  // diverging chart can be drawn, and its numbers are negative inside the chart. The ticks
  // are strings the server already printed as magnitudes; a tooltip is built by Chart.js
  // from the raw value, so the one place left to say "3, not -3" is a callback — which JSON
  // cannot carry. Only the datasets the server named are touched. The number is formatted
  // like `ChartLayout#format_tick`: integers bare, otherwise two decimals with one trailing
  // zero dropped, so a tooltip and a tick read the same.
  function magnitude(value) {
    var n = Math.abs(Number(value));
    if (!isFinite(n)) { return String(value); }
    return n === Math.floor(n) ? String(n) : String(parseFloat(n.toFixed(2)));
  }

  function pinTooltips(options, negated) {
    if (!options || !negated || !negated.length) { return; }
    options.plugins = options.plugins || {};
    options.plugins.tooltip = options.plugins.tooltip || {};
    options.plugins.tooltip.callbacks = {
      label: function (item) {
        var name = item.dataset && item.dataset.label ? item.dataset.label + ': ' : '';
        if (negated.indexOf(item.datasetIndex) === -1) { return name + item.formattedValue; }
        var raw = item.parsed && typeof item.parsed === 'object'
          ? (item.chart.options.indexAxis === 'y' ? item.parsed.x : item.parsed.y)
          : item.parsed;
        return name + magnitude(raw);
      }
    };
  }

  // E4 — A LEGEND THAT SAYS WHAT IT DOES NOT SHOW. The server planned the legend (`ChartLayout`):
  // how many entries fit in the rows it has, the "+N" that stands for the rest, and the labels
  // it had to cut. Chart.js lays a legend out by itself and knows none of that, so the three
  // things JSON cannot carry are installed here: the entries it builds, a click that ignores the
  // "+N", and the full text in the canvas's tooltip. Every string arrived as data and goes to
  // `text` or `title`, which interpret nothing.
  //
  // A pie or a doughnut builds its legend from the DATA labels, a bar or a line from the datasets,
  // and Chart.js keeps the two in `Chart.overrides[type]`; the entries are generated by whichever
  // the chart's own type uses, and only then cut.
  function legendDefaults(type) {
    var chartjs = global.Chart;
    var base = chartjs && chartjs.defaults && chartjs.defaults.plugins && chartjs.defaults.plugins.legend;
    var own = chartjs && chartjs.overrides && chartjs.overrides[type] && chartjs.overrides[type].plugins &&
      chartjs.overrides[type].plugins.legend;
    if (!base) { return null; }
    return {
      generateLabels: (own && own.labels && own.labels.generateLabels) || base.labels.generateLabels,
      onClick: (own && own.onClick) || base.onClick
    };
  }

  function pinLegend(options, summary, canvas, type) {
    var legend = options && options.plugins && options.plugins.legend;
    var defaults = legendDefaults(type);
    if (!summary || typeof summary !== 'object' || !legend || !defaults) { return; }

    var shown = Number(summary.shown);
    var more = typeof summary.more === 'string' ? summary.more : null;
    var shortened = summary.shortened && typeof summary.shortened === 'object' ? summary.shortened : {};
    var hasOwn = Object.prototype.hasOwnProperty;

    legend.labels = legend.labels || {};
    legend.labels.generateLabels = function (chart) {
      var items = defaults.generateLabels(chart);
      if (isFinite(shown)) { items = items.slice(0, shown); }
      items.forEach(function (item) {
        if (typeof item.text === 'string' && hasOwn.call(shortened, item.text)) {
          item.text = String(shortened[item.text]);
        }
      });
      if (more !== null) {
        items.push({ text: more, fillStyle: 'rgba(0,0,0,0)', strokeStyle: 'rgba(0,0,0,0)', lineWidth: 0,
                     hidden: false, fontColor: '#666666', rrdMore: true });
      }
      return items;
    };
    legend.onClick = function (event, item, owner) {
      if (item && item.rrdMore) { return; }
      defaults.onClick.call(this, event, item, owner);
    };

    var tips = [];
    if (typeof summary.more_title === 'string') { tips.push(summary.more_title); }
    Object.keys(shortened).forEach(function (full) { tips.push(full); });
    if (tips.length) { canvas.setAttribute('title', tips.join('\n')); }
  }

  // B6 — THE DOUGHNUT'S CENTRE TEXT. Chart.js has no option for it; an inline plugin draws
  // it after the chart. The text arrived as JSON data and goes to `fillText`, which draws a
  // string and interprets nothing. The size, colour and face are the server's, so the SVG
  // twin (same size, same fit) and this agree.
  function centerTextPlugin(spec) {
    return {
      id: 'rrdCenterText',
      afterDraw: function (chart) {
        var area = chart.chartArea;
        if (!area || typeof spec.text !== 'string') { return; }
        var ctx = chart.ctx;
        ctx.save();
        ctx.textAlign = 'center';
        ctx.textBaseline = 'middle';
        ctx.fillStyle = typeof spec.color === 'string' ? spec.color : '#333333';
        ctx.font = 'bold ' + Number(spec.size) + 'px ' + (typeof spec.family === 'string' ? spec.family : 'sans-serif');
        ctx.fillText(spec.text, (area.left + area.right) / 2, (area.top + area.bottom) / 2);
        ctx.restore();
      }
    };
  }

  // Drill-through. `getElementsAtEventForMode` is the Chart.js 4 spelling of the
  // `getElementAtEvent` the old examples call — the rename is one of the six items in
  // §6's 2→4 work package, and doing it here means no template carries it.
  //
  // The URL is opened, never evaluated. It arrived as JSON data and it goes into
  // `location`; there is no path from a report's data into code position.
  //
  // BUILD A — THE FRAME ASKS ITS PARENT, because it cannot open anything itself. On screen a
  // chart lives in `sandbox="allow-scripts"` with no `allow-popups`, so the `window.open`
  // this used to call was refused by the browser on every click ("allow-popups permission is
  // not set") and every drill-through bar was dead. It now posts the same message the link
  // bridge does (`ReportFrame::LINK_BRIDGE_SCRIPT`), with `newTab: true` because a new tab is
  // what the old call meant, and the parent validates and opens it. Absolute first: the
  // drill URLs are absolute already, and the browser's own resolution against the document
  // makes sure of it. A document with no parent (opened on its own) keeps the old call.
  function openDrill(url) {
    var anchor = global.document.createElement('a');
    anchor.href = url;
    if (global.parent && global.parent !== global) {
      global.parent.postMessage({ rrdOpen: anchor.href, newTab: true }, '*');
    } else {
      global.open(anchor.href, '_blank', 'noopener');
    }
  }

  function attachDrill(chart, canvas, drill) {
    if (!drill) { return; }
    canvas.style.cursor = 'pointer';
    canvas.addEventListener('click', function (event) {
      var hits = chart.getElementsAtEventForMode(event, 'nearest', { intersect: true }, false);
      if (!hits.length) { return; }
      var row = drill[hits[0].datasetIndex];
      var url = row && row[hits[0].index];
      if (url) { openDrill(url); }
    });
  }

  // UX DECISION 2c (2026-12-12) — THE SCREEN FACE ARRIVES AFTER THE FIRST PAINT, so the
  // chart is drawn again once it has. On screen the emitter names Redmine's Noto Sans in
  // every font object; the frame loads it from the plugin's font route, and on a cold cache
  // that file comes in after Chart.js has already painted the canvas in the fallback face.
  // A canvas is never re-rendered by the browser on a font swap the way text is, so without
  // this the chart stays in system-ui while the text around it turns into Noto Sans (found
  // by the independent review of build 2, measured with the font route delayed 1.5 s).
  //
  // Bounded: readiness is released after FONT_WAIT_MS whatever happens, and a face that
  // never loads (no @font-face, a refused request) resolves at once with nothing to wait
  // for. The redraw still happens if the file arrives after the bound. Print output names
  // no family, so a PDF engine never reaches the wait.
  var FONT_WAIT_MS = 3000;

  function screenFamily(node) {
    if (!node || typeof node !== 'object') { return null; }
    if (node.font && typeof node.font === 'object' && typeof node.font.family === 'string') {
      return node.font.family;
    }
    var keys = Object.keys(node);
    for (var index = 0; index < keys.length; index += 1) {
      var found = screenFamily(node[keys[index]]);
      if (found) { return found; }
    }
    return null;
  }

  function afterFace(config, chart, done) {
    var family = config.output === 'html' ? screenFamily(config.options) : null;
    var fonts = global.document && global.document.fonts;
    if (!family || !fonts || typeof fonts.load !== 'function') { done(); return; }

    var released = false;
    function release() { if (!released) { released = true; done(); } }
    global.setTimeout(release, FONT_WAIT_MS);
    fonts.load('12px ' + family).then(function () {
      try { chart.update('none'); } catch (e) { /* the first paint stands */ }
      release();
    }, release);
  }

  function build(node) {
    var rd = readiness();
    var config = parseConfig(node);
    if (!config) { rd.fail('chart_config_unparsable'); return; }

    var frame = node.parentNode;
    var canvas = frame && frame.querySelector('canvas');
    if (!canvas) { rd.fail('chart_canvas_missing'); return; }
    if (!global.Chart) { rd.fail('chart_library_missing'); return; }

    pinScale(config.options, config.axis);
    if (config.axis) { pinScale(config.options, config.axis.secondary); }
    pinTooltips(config.options, config.negated);
    try {
      pinLegend(config.options, config.legend, canvas, config.type);
    } catch (e) { /* the legend stays Chart.js's own; the chart still draws */ }

    try {
      var chart = new global.Chart(canvas, {
        type: config.type,
        data: config.data,
        options: config.options,
        plugins: config.center_text ? [centerTextPlugin(config.center_text)] : []
      });
      attachDrill(chart, canvas, config.drill);
      afterFace(config, chart, function () { rd.end(); });
    } catch (e) {
      rd.fail('chart_draw_failed');
    }
  }

  // begin() for EVERY chart before ANY of them is built. Otherwise the first chart's
  // end() takes pending back to zero, the document declares itself ready, and an engine
  // snapshots it while the second chart is still drawing. `chart_shell.js` reopens
  // readiness on a late begin(), so this is belt and braces — but the belt is what stops
  // a two-chart report being a race.
  function boot(doc) {
    var nodes = doc.querySelectorAll(SELECTOR);
    var rd = readiness();
    var index;
    for (index = 0; index < nodes.length; index += 1) { rd.begin(); }
    for (index = 0; index < nodes.length; index += 1) { build(nodes[index]); }
  }

  global.__rdChartBoot = boot;

  if (global.document) {
    if (global.document.readyState === 'loading') {
      global.document.addEventListener('DOMContentLoaded', function () { boot(global.document); });
    } else {
      boot(global.document);
    }
  }
}(typeof window !== 'undefined' ? window : globalThis));

# Build B, chart options: before and after

Synthetic data only. Each scenario is one `{% chart %}` line (below) rendered through the real
tag and the real output binding, on screen (Chart.js canvas, 1440 wide, deviceScaleFactor 2,
element shot after scrolling into view) and as a PDF page (the SVG path, printed to PDF by
Chromium and rasterised with `pdftoppm`, page 1 of A4 landscape). Before = `67ad48d`, after =
this build. The "before" renders ignore parameters the old tag does not know, which is the
point: it is what an author got.

| Option | Markup | Before | After |
|---|---|---|---|
| B1 semantic colours | `colors: "Good=#2E7D32, Warn=#F9A825, Bad=#C62828"` | [screen](b1-semantic-colors-before-screen.png) [pdf](b1-semantic-colors-before-pdf.png) | [screen](b1-semantic-colors-after-screen.png) [pdf](b1-semantic-colors-after-pdf.png) |
| B1 ramp | `ramp: sequential` | [screen](b1-ramp-age-bands-before-screen.png) [pdf](b1-ramp-age-bands-before-pdf.png) | [screen](b1-ramp-age-bands-after-screen.png) [pdf](b1-ramp-age-bands-after-pdf.png) |
| B1 doughnut colours | `type: doughnut, colors: "#1B9E77, #D95F02, #7570B3"` | [screen](b1-pie-colors-before-screen.png) [pdf](b1-pie-colors-before-pdf.png) | [screen](b1-pie-colors-after-screen.png) [pdf](b1-pie-colors-after-pdf.png) |
| B2 Pareto | `cumulative: count, cumulative_as: percent, y2_max: 100` | [screen](b2-pareto-before-screen.png) [pdf](b2-pareto-before-pdf.png) | [screen](b2-pareto-after-screen.png) [pdf](b2-pareto-after-pdf.png) |
| B2 flow + backlog line | `line: open_at_end, y2: open_at_end, y2_title` | [screen](b2-flow-backlog-before-screen.png) [pdf](b2-flow-backlog-before-pdf.png) | [screen](b2-flow-backlog-after-screen.png) [pdf](b2-flow-backlog-after-pdf.png) |
| B2 running total | `cumulative: created, y2: "Cumulative created"` | [screen](b2-cumulative-count-before-screen.png) [pdf](b2-cumulative-count-before-pdf.png) | [screen](b2-cumulative-count-after-screen.png) [pdf](b2-cumulative-count-after-pdf.png) |
| B3 rollup rows | `from: versions, x: name, y: "open,closed"` | nothing drawn (the chart was refused) | [screen](b3-rollup-after-screen.png) [pdf](b3-rollup-after-pdf.png) |
| B3 flags stages | `from: flags` (buckets empty) | [screen](b3-stages-before-screen.png) [pdf](b3-stages-before-pdf.png) (empty chart) | [screen](b3-stages-after-screen.png) [pdf](b3-stages-after-pdf.png) |
| B4 height auto | `orientation: horizontal, height: auto` | [screen](b4-height-auto-before-screen.png) [pdf](b4-height-auto-before-pdf.png) | [screen](b4-height-auto-after-screen.png) [pdf](b4-height-auto-after-pdf.png) |
| B5 negate | `type: stacked_bar, negate: closed` | [screen](b5-diverging-before-screen.png) [pdf](b5-diverging-before-pdf.png) | [screen](b5-diverging-after-screen.png) [pdf](b5-diverging-after-pdf.png) |
| B6 y_max, legend top | `y_max: 100, legend_position: top` | [screen](b6-ymax-legend-top-before-screen.png) [pdf](b6-ymax-legend-top-before-pdf.png) | [screen](b6-ymax-legend-top-after-screen.png) [pdf](b6-ymax-legend-top-after-pdf.png) |
| B6 legend right | `legend_position: right` | [screen](b6-legend-right-before-screen.png) [pdf](b6-legend-right-before-pdf.png) | [screen](b6-legend-right-after-screen.png) [pdf](b6-legend-right-after-pdf.png) |
| B6 centre text | `type: doughnut, center_text: "68%"` | [screen](b6-center-text-before-screen.png) [pdf](b6-center-text-before-pdf.png) | [screen](b6-center-text-after-screen.png) [pdf](b6-center-text-after-pdf.png) |

What to look for: the ticks on the negated chart read 20, 10, 0, 10, 20 (magnitudes) on screen and
in the PDF; the second axis has the same ticks in both outputs; pie and doughnut legends are
beside the chart in the PDF after, where before the PDF laid them over the top of the pie.

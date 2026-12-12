# Build E, chart polish: before and after

Synthetic data only (`capture/render.rb` holds every number). Each scenario is one `{% chart %}` line rendered through the real tag and the real emitters: on screen as the Chart.js canvas (1440 wide, deviceScaleFactor 2, element shot after scrolling into view) and as the PDF path (the SVG, printed to PDF by Chromium, rasterised with `pdftoppm` at 192 dpi and trimmed). Before = `e64e5c3`, after = this build. The "before" renders ignore parameters the old tag does not know, which is what an author got. Re-create with `capture/render.rb` and `capture/capture.mjs` (usage in their headers).

| Item | Markup | Before | After | What it proves |
|---|---|---|---|---|
| E1 default names, Dutch reader | `y: "created,closed,open_at_end", line: open_at_end, y2: open_at_end` (locale nl) | [screen](e1-series-names-nl-before-screen.png) [pdf](e1-series-names-nl-before-pdf.png) | [screen](e1-series-names-nl-after-screen.png) [pdf](e1-series-names-nl-after-pdf.png) | The legend read `created`, `closed`, `open_at_end`; now Aangemaakt, Gesloten, Open aan het einde van de periode. The line still found its series by key. |
| E1 + E2 rename, palette from a variable | `colors: palette` (assigned once), `labels: "created=Raised, closed=Resolved"` | [screen](e1-labels-rename-before-screen.png) [pdf](e1-labels-rename-before-pdf.png) | [screen](e1-labels-rename-after-screen.png) [pdf](e1-labels-rename-after-pdf.png) | Before: `palette` was read as one colour and dropped (see diagnostics); both series stayed on the built-in palette and kept their keys as names. After: the palette applies, the legend says Raised and Resolved. |
| E3 colour list shorter than the items | `type: doughnut, colors: "#1B9E77, #D95F02, #7570B3"` on six slices | [screen](e3-colors-cycle-before-screen.png) [pdf](e3-colors-cycle-before-pdf.png) | [screen](e3-colors-cycle-after-screen.png) [pdf](e3-colors-cycle-after-pdf.png) | Before: slices 4 to 6 fell back to the Okabe-Ito palette (two colour schemes in one chart, and slice 6 nearly the colour of slice 2). After: the three colours repeat, one notice. |
| E4 legend wraps | `type: doughnut, legend_position: bottom, width: 460, height: auto`, seven entries | [screen](e4-legend-wraps-before-screen.png) [pdf](e4-legend-wraps-before-pdf.png) | [screen](e4-legend-wraps-after-screen.png) [pdf](e4-legend-wraps-after-pdf.png) | Before: five of seven entries on screen (Chart.js clipped the second row), no sign in the report. After: all seven, two rows, the chart is taller by the extra row. PDF: same rows. |
| E4 hard limit | thirty categories, `legend_position: bottom, height: auto` | [screen](e4-legend-hard-limit-before-screen.png) [pdf](e4-legend-hard-limit-before-pdf.png) | [screen](e4-legend-hard-limit-after-screen.png) [pdf](e4-legend-hard-limit-after-pdf.png) | Four rows, then `+16` with the hidden names in the tooltip (SVG `<title>`; canvas `title` on screen), and one `chart_legend_truncated` notice. |
| E5 x title clear of the legend | `type: stacked_bar, orientation: horizontal, x_title: "Issues per team (open, by priority)", legend_position: bottom` | [screen](e5-xtitle-legend-before-screen.png) [pdf](e5-xtitle-legend-before-pdf.png) | [screen](e5-xtitle-legend-after-screen.png) [pdf](e5-xtitle-legend-after-pdf.png) | PDF only changes: the title's descenders (p, y) touched the legend swatches before; after, the title has its own band above the legend. |
| E6 count axes | bar of counts 1, 2, 2, 1 | [screen](e6-count-axes-before-screen.png) [pdf](e6-count-axes-before-pdf.png) | [screen](e6-count-axes-after-screen.png) [pdf](e6-count-axes-after-pdf.png) | Before: 0, 0.5, 1, 1.5, 2. After: 0, 1, 2, in both outputs. |
| E7 doughnut from a crosstab | `type: doughnut, y: late` on a crosstab where the Late column is 0 for two of five teams | [screen](e7-pie-crosstab-before-screen.png) [pdf](e7-pie-crosstab-before-pdf.png) | [screen](e7-pie-crosstab-after-screen.png) [pdf](e7-pie-crosstab-after-pdf.png) | Before: `y:` was ignored (the first series was drawn) and a category with no slice (Beta, Epsilon) still had a legend entry. After: the Late series only; Gamma and Epsilon (0 late) are not slices and not legend entries. |

## The diagnostics each scenario produced

Notices are not visible in a picture, so they are listed. Before = old code, after = this build.

**e1-series-names-nl**

- before: none
- after: none

**e1-labels-rename**

- before: chart_option_ignored: colors: "palette" is not a #rgb or #rrggbb colour
- after: none

**e3-colors-cycle**

- before: none
- after: chart_option_ignored: colors: 3 colours for 6 items; the list repeats

**e4-legend-wraps**

- before: chart_label_truncated: 1 category label(s) are longer than 24 characters and were shortened, for example "Waiting for customer feedback" — widen the chart or shorten the labels
- after: none

**e4-legend-hard-limit**

- before: chart_palette_wrapped: 30 series share 7 colours, so two of them are drawn the same — the legend still tells them apart
- after: chart_palette_wrapped: 30 series share 7 colours, so two of them are drawn the same — the legend still tells them apart; chart_legend_truncated: the legend has 30 entries and room for 14 in 4 rows — the rest are summarised as a count with the full text on hover; use fewer categories or a wider chart

**e5-xtitle-legend**

- before: none
- after: none

**e6-count-axes**

- before: none
- after: none

**e7-pie-crosstab**

- before: none
- after: none

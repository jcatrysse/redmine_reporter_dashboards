# Build 2: report widget, report frame, screen stylesheet, Noto Sans route

Jan's decisions of 2026-12-12, items 2b, 2c, 2d, 2e, 4, 5 and the template page note of
item 8. Item 2a (the widget title) is deliberately unchanged.

Upstream **Redmine 7.0-stable**, production mode, PostgreSQL, Chromium 158 (Playwright), seeded
with `.codex/start_server.sh` and `docs/ux-review-2026-11/mockup/seed.rb`. 1440 wide,
deviceScaleFactor 2, element shots after scrolling into view, no CSS injected and no CSP
bypass: each image is the page as the plugin serves it. Only Redmine 7.0 was run.

    node docs/ux-review-2026-11/build/2-widget/capture.mjs before   # on the starting commit
    node docs/ux-review-2026-11/build/2-widget/capture.mjs after

| Shot | User | What to look at |
|---|---|---|
| `report-{before,after}.png` | manager | Overview tab, "Open work summary": no inner frame, Noto Sans, Redmine colours and `table.list` look, no `.rrd-card` borders, no resize grip (2b, 2c, 2e) |
| `charts-{before,after}.png` | manager | Charts tab, "Status charts": chart labels in Noto Sans too (Chart.js font family on screen) |
| `degraded-{before,after}.png` | manager | Charts tab, "Time by activity": the bold degradation block on top becomes one grey line at the foot, reworded (item 5) |
| `time-reader-{before,after}.png` | viewer | the same widget for a reader whose role shows only their own hours: the S-14 notice stays `p.warning` |
| `unconfigured-editor-{before,after}.png` | manager | item 4, editor: heading, "Not set up yet. Choose a report template under Options.", core's Options gear |
| `unconfigured-editor-options-after.png` | manager | the same after one click on Options: the form, fetched over XHR |
| `unconfigured-reader-{before,after}.png` | viewer | item 4, reader: the untitled yellow "No data to display" becomes heading + grey "Not set up yet." |
| `template-show-{before,after}.png` | manager | item 8 note: the template page shows the report without `.box`, frame border or grip, in the screen stylesheet. The yellow lint box under it is build 3's |

## Measurements

**The PDF did not change (2d).** The print stylesheet and the PDF document wrapper, computed on
the starting commit and on this build with the same script:

    print css    a36f185711a935355dba402abe11f89c543e64040d3622fee69996de9fa7dcf7 2553 bytes   (both)
    pdf document 75045a6712a7886978a8aaf156e9faaa8c556c1044fcef6f79f726b8f7f43f02 2668 bytes   (both)
    SvgRenderer::FONT_FAMILY  Helvetica, Arial, sans-serif                                     (both)

and the Chart.js `:pdf` output and the SVG output for bar, line, pie and stacked bar charts
are byte-identical (SHA-256 prefixes equal on both trees); only the `:html` (screen) output
changed, by the added font family. The existing PDF specs (`report_document_spec`,
`golden_svg_spec`, `report_run_spec`, the conformance fixtures) pass unchanged.

**The font route** (`curl -D -` against the running server): `200`, `content-type: font/woff2`,
`access-control-allow-origin: *`, `cache-control: max-age=31536000, public`,
`x-content-type-options: nosniff`; an unlisted name is `404`.

**Noto Sans really loads in the sandboxed frame**: `document.fonts.check('12px "Noto Sans"')`
and a `loaded` FontFace inside every report frame on the three tabs, no console error
(`falsifier-in-frame.txt`).

**The shared-layout claim with Noto Sans** (the falsifier's 2% tolerance, measured inside the
real frames, `falsifier-in-frame.txt`): at the authored 640 px width the largest deviation is
the left edge, 1.87%. The same frames with the family removed again (Chart.js default, the old
behaviour, `falsifier-in-frame-default-face.txt`): 2.10%. Noto moves the left edge by at most
0.7 points, in both directions. **Pre-existing, not from this build:** the "Created and closed
per month" line chart (legend plus x-axis title) has its bottom edge 5.72% off the layout with
either face, and a chart drawn narrower than its authored width (a 418 px widget) is up to 9.7%
off on the left with either face. The spec's own falsifier
(`spec/charts/shared_layout_falsifier_spec.rb`) uses one bar chart at 640 px and does not see
either case.

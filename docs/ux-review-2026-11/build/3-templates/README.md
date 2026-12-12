# Build 3: template editor pages and starters (items 6, 7, 8)

Captured with `capture.mjs before|after` (1440 wide, deviceScaleFactor 2) against the production-mode
server from `.codex/start_server.sh`, data from `docs/ux-review-2026-11/mockup/seed.rb`, logged in as
`manager`. "before" is `dd4a967` (the branch as this build started), "after" is this build.

| Shot | Item | What it shows |
|---|---|---|
| `8-new-page-{before,after}.png` | 8 | New report template as it opens: starter list vs card grid, reference closed |
| `8-new-with-starter-{before,after}.png` | 8 | A starter applied: editor, Visible like core, clean lint line |
| `8-editor-and-visible-{before,after}.png` | 8 | The form element only |
| `8-chart-form-{before,after}.png` | 8 | Chart form: box at the bottom vs core modal |
| `7-chart-report-{before,after}.png` | 7 | Report with charts, preview in the editor's frame (grid in the starter's own `<style>`) |
| `6-aggregate-report-*`, `6-spent-time-report-*`, `6-version-status-*` | 6 | Scope lines naming the render actor |

Notes: the preview frame here is about 1070px wide, so the grid shows two across; three across needs
a frame of 1100px or more. The PDF keeps one card per row (`@media screen`).
Starter thumbnails (`assets/images/starters/*.png`, `thumbnails.yml`) were redrawn with
`rake reporter_dashboards:gallery:verify RRD_THUMBNAILS=1` on the chromium_cdp engine only; gotenberg
and wkhtmltopdf are not available in this environment.

Follow-up 2026-12-12: the New/Edit pages did not load the plugin stylesheet at all (only show and
preview did), so the first "after" shots showed the old list. Fixed; the `8-*-after.png` shots are
retaken in a 1100px window (`VW=1100 node capture.mjs after`).

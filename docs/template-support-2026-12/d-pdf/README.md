# Build D screenshots: PDF readiness and page header/footer

Synthetic data only (`seed-d.rb` on the e2e project, `.codex/start_server.sh` users), Redmine
7.0-stable in production mode, 1440 wide, deviceScaleFactor 2 for the form shots. PDFs are
downloaded through the real `templates#document` action and rendered with `pdftoppm -r 110`.
`capture.mjs before|after` makes them. Before = `67ad48d`, after = this build.

| Shot | What it proves |
|---|---|
| [01-form-before.png](01-form-before.png) | The template form, margins down to Enabled, without the new fields (captured 900 px wide) |
| [01-form-after.png](01-form-after.png) | The same region with **Page header** and **Page footer** and their one-line help |
| [01-form-after-filled.png](01-form-after-filled.png) | The two fields filled in as an author would (`Handover form \| {{template}}`, `Page {{page}} of {{pages}}`) |
| [02-late-drawing-before-p1.png](02-late-drawing-before-p1.png) | D1 before: the template draws its line 1.5 s after load; the PDF was printed first and says `NOT-YET-DRAWN` |
| [02-late-drawing-after-p1.png](02-late-drawing-after-p1.png) | D1 after: same template, the PDF says `LATE-DRAWN-MARKER` |
| [03-furniture-before-p1.png](03-furniture-before-p1.png) | D2 before: a two-page form, no header or footer possible |
| [03-furniture-after-p1.png](03-furniture-after-p1.png), [p2](03-furniture-after-p2.png) | D2 after: header text left, template name right, "Page 1 of 2" and "Page 2 of 2" |

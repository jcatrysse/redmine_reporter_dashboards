# Multiview example

A small template that shows the block's own list and up to three extra lists in one
dashboard block, one section each, with one search box, a refresh button, and per section a
sort and a row count that are remembered for the reader. `docs/template-authoring.md`,
"A multiview: one section per list, remembered per reader", explains how it is built.

Synthetic data only (`seed.rb`), Redmine 7.0, development mode, 1366 wide.

| File | What it is |
|---|---|
| `multiview-demo.liquid` | the template; declare the extra lists `first`, `second`, `third` (all three Optional) |
| `seed.rb` | a project with twelve invented issues, three public queries, the template, and a report block at the top of `admin`'s My page with `first` and `second` chosen and `third` left empty (other blocks are kept; an existing report block is reconfigured) |
| `demo-my-page.png` | the block after the reader sorted the first section by Subject, chose 5 rows, reloaded the page and typed `a` in the search box: three sections, no notice for the empty third list, "Reset my saved layout" under the block |

Reproduce, from the Redmine root:

```bash
bundle exec rails runner plugins/redmine_reporter_dashboards/docs/template-support-2026-12/multiview/seed.rb
bundle exec rails s
```

Sign in as `admin` and open **My page**. The lint panel on the template's edit page reports
no findings.

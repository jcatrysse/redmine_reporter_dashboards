# Build C screenshots: aggregation and linter

Synthetic data only (`seed.rb`: 48 invented issues, templates written for this evidence).
Redmine 7.0-stable in production mode, 1440 wide, deviceScaleFactor 2, element shots after
scrolling into view (an iframe element, never a full-page shot). `capture.mjs before|after`.
Before = `redmine70-migration` at `7e37e64` (the commit before build C), after = this build.
Both runs use the same templates and the same database.

| Shot | What it proves | Before | After |
|---|---|---|---|
| 01 | `label_format: "%b %Y"` on a `group_by: period` report. Before, the unknown parameter is ignored and raw keys print; after, "Jan 2026". The drill links are unchanged | [01 before](01-period-labels-before.png) | [01 after](01-period-labels-after.png) |
| 02 | `group_by: open_closed` (linked by Redmine's open/closed operators), `date_field: closed` + `split_by: on_time` per quarter with `label_format: "Q%q %Y"`, and `net: true`. Before, none of it exists: the dimensions are refused, so the tables are empty and the quarter rows are raw month keys | [02 before](02-open-ontime-quarter-net-before.png) | [02 after](02-open-ontime-quarter-net-after.png) |
| 03 | The lint panel on a template with four faults (unknown filter `nl2br`, `issue.assigned_to`, `closed_statuses contains issue.status`, a mismatched `endfor`). Before, "No linter findings" | [03 before](03-lint-panel-before.png) | [03 after](03-lint-panel-after.png) |

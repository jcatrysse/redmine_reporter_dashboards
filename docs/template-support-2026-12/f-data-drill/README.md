# Build F screenshots: data, drill and docs

Synthetic data only (`seed.rb` on top of build C's 48 demo issues: invented users Owner/Kind/Budget
fields, three releases, four templates written for this evidence). Redmine 7.0-stable in production
mode, 1440 wide, deviceScaleFactor 2, element shots of the report iframe after scrolling into view.
`capture.mjs before|after`. Before = `e64e5c3` (the commit before build F), after = this build; same
database and same templates for both.

| Shot | What it proves | Before | After |
|---|---|---|---|
| 01 | F1. `custom_field` on a user and an enumeration field, and `group_by_custom_field`. Before: stored ids (`[5]`, `[1]`, groups `5`, `6`, `1`). After: names (`[Manager E2E]`, `[Survey]`) | [before](01-custom-fields-before.png) | [after](01-custom-fields-after.png) |
| 02 | F2. Created and closed per month with `drill: true`. Before: plain numbers. After: each number links to the issues of that period (the click lands on the filtered issue list, see the target shot) | [before](02-time-series-links-before.png) | [after](02-time-series-links-after.png), [click target](02-time-series-click-target-after.png) |
| 03 | F3 and F4. `closed_within_days: 30` (closed 33 before, 7 after) and `state: open` per status (53 before, closed statuses included; 20 after, open statuses only) | [before](03-closed-window-and-state-before.png) | [after](03-closed-window-and-state-after.png) |
| 04 | F8. A rollup as a chart: `y: completed_percent`, with `url`, `elapsed_percent` and `cost_<id>` in the table | [before](04-rollup-chart-before.png) | [after](04-rollup-chart-after.png) |

Everything else (F5, F6, F7, F9, the cost visibility, the exactness of every link) is proved by
`test/unit/reporter_dashboards_aggregate_options_test.rb`, which opens each URL as an `IssueQuery`
and compares the issues with the count. Not shown because chart bar clicks on the time series
belong to build E's `chart_tag` (it reads `<series>_urls` since df1ee9e).

# Build H3: Redmine's own issue context menu on a right-click in a report

Phase 1 (GUI checkpoint). Synthetic data only: `../../ux-review-2026-11/mockup/seed.rb` plus
`seed-context-menu.rb` (template "Context menu demo", tab "Context menu", my-page block for
`manager` and `viewer`). Upstream Redmine 7.0-stable, production mode, PostgreSQL, Chromium
(Playwright), 1440 wide, deviceScaleFactor 2, viewport shots. Only Redmine 7.0 and Chromium run.

    ./.codex/start_server.sh
    (cd redmine && RAILS_ENV=production bundle exec rails runner ../docs/ux-review-2026-11/mockup/seed.rb)
    (cd redmine && RAILS_ENV=production bundle exec rails runner ../docs/template-support-2026-12/h3-context-menu/seed-context-menu.rb)
    node docs/template-support-2026-12/h3-context-menu/capture.mjs

| Shot | Shows |
|---|---|
| `01-my-page.png` | My page: two selected rows, right-click, core's menu (Status, Assignee, ...) next to the cursor |
| `02-project-page.png` | same on the project dashboard block |
| `03-edge-flipped.png` | right-click near the right and bottom edge of a 1100x520 window: core flips the menu up and left |
| `04-reduced-menu-viewer.png` | a reader without edit rights: core's reduced menu (Bulk edit greyed, Watch, Filter, Copy) |
| `05-no-menu-fallback.png` | the template's own page cannot show the menu: the page answers `shown: false`, the report shows its own menu |

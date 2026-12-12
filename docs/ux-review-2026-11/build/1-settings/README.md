# Build 1 screenshots: Settings tab, notices, schedules warning, admin settings, permission labels

Same pages and data before and after (`../../mockup/seed.rb` plus `seed-extra.rb`), Redmine
7.0-stable-GEOxyz in production mode, 1440 wide, deviceScaleFactor 2, element shots after
scrolling into view. `capture.mjs before|after` makes them. Before = `redmine70-migration` at
`c6e7186`, after = this build.

| Item | Page | Before | After |
|---|---|---|---|
| 1 | Project settings, tab "Reports and dashboards" (manager). The tab is now remote: the lists load when it opens | [01-settings-tab-before.png](01-settings-tab-before.png) | [01-settings-tab-after.png](01-settings-tab-after.png) |
| 3, 3b | Schedules, project member (one yellow line, "An administrator can check the scheduler.") | [02](02-schedules-member-before.png) | [02](02-schedules-member-after.png) |
| 3, 3b | Schedules, reader without manage rights | [04](04-schedules-reader-before.png) | [04](04-schedules-reader-after.png) |
| 3b | Schedules, administrator (link to Render preflight) | [05](05-schedules-admin-before.png) | [05](05-schedules-admin-after.png) |
| 3 | Sent reports (grey scope line, status words) | [03](03-sent-reports-before.png) | [03](03-sent-reports-after.png) |
| 3 | Render preflight (grey notes) | [07](07-render-preflight-before.png) | [07](07-render-preflight-after.png) |
| 9 | Plugin settings (admin) | [06](06-plugin-settings-before.png) | [06](06-plugin-settings-after.png) |
| 10 | Role permissions, "Reports" module | [08](08-role-permissions-before.png) | [08](08-role-permissions-after.png) |

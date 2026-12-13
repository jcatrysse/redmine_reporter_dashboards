# Build G screenshots: Administration -> Reports

Synthetic data only (`seed.rb` on top of `.codex/start_server.sh`'s generic e2e seed: invented
users, `e2e-project`, `e2e-private`). Redmine 7.0-stable in production mode, 1440 wide,
deviceScaleFactor 2, `node capture.mjs`. There is no "before": the page is new.

| Shot | What it shows |
|---|---|
| [01](01-templates.png) | Report templates: two global templates (one private), project templates, "where used" (dashboard blocks, schedules, live share links), New report template |
| [02](02-schedules.png) | Report schedules across projects: recipients, repeat, last run with status, consecutive failures, enabled, Disable / Activate / Delete |
| [03](03-mail-sends.png) | Sent reports: recipient count with the external ones marked, status. Read only |
| [04](04-share-links.png) | Share links: revoked, public and limited links, opens, state, Revoke where not revoked yet |
| [05](05-empty-state.png) | Empty state: Share links filtered to `e2e-private`, which has none |
| [06](06-global-template-editor.png) | New global template in the shared editor, with the preview project picker beside Preview |
| [07](07-non-admin-403.png) | A signed-in non-admin (`manager`, every plugin permission) gets Redmine's 403 |

# UX walkthrough

A re-runnable walk through every page and workflow of this plugin, done the way a person
uses it: as an administrator, as a manager, as a reader who may only view, as a member
without the plugin's permissions, as a non-member, with the modules on and off, in
Chromium and Firefox, at desktop width (1366 px) and phone width (400 px).

It is not a test suite and it asserts nothing: it records what each page shows (HTTP
status, browser title, heading, the menu item marked current, sideways scrolling,
JavaScript errors and failed requests) and takes a screenshot per step. The audit of
2026-12-16 (`docs/audit/ux-walkthrough-2026-12-16.md`) cites the step ids; run the walk
again after a fix and compare.

## Files

| File | What it does |
|---|---|
| `seed.rb` | Synthetic users, projects, custom fields, ~110 issues, versions, time entries, five templates. `WALK_RESET=1` first deletes everything the plugin stored. |
| `legacy_seed.rb` | A stand-in `report_templates` table of the old reporter plugin with six rows, plus an old-style report block on a project dashboard and on a My page. |
| `walk.mjs` | The walk. Steps A (dashboard), B (My page), C (project settings tab), D (templates), E (Administration), F (share links), G (mail), H (schedules), N (Dutch). |
| `lib.mjs` | The `Walker`: login, navigation, the per-page record, screenshots. |
| `rake_walk.sh` | The administrator's rake workflows (migration from reporter, export, import, lint, schedules) with output and exit code per step. |
| `round1.mjs` | The workflows round 1 of the UX fixes changed (R steps), at 1366, 1024 and 400 px. |
| `round2.mjs` | The workflows round 2 changed (S steps, N for Dutch): bulk menu and form, move, history, copy, import plan, schedule form, dashboard empty states, Administration. Its header lists every scenario with its role. |
| `round3_seed.rb`, `round3.mjs` | Round 3 (U, P, Q, N steps): the "Tab manager" role without Settings (UX-30), pinned external scripts through the plugin settings and a real CDN fetch, `\| qr_code` from the starter gallery, the settings list in Dutch. The seed runs before every browser and width; P03 and P06 need the Redmine host to reach cdn.jsdelivr.net. |
| `asset_policy_seed.rb`, `asset_policy.mjs` | The asset policy on the plugin settings' Scripts tab (Jan, 2026-12-18): each mode with an empty list, this Redmine's host, a third-party host and a pinned URL; saved, reloaded, then a report with four images (a file of this Redmine, a URL of this Redmine that is not a file, a listed host, a pinned URL) to show what the render did. In Dutch at the end. Needs the Redmine host to reach cdn.jsdelivr.net. |
| `gear_seed.rb`, `gear.mjs` | The settings icon on every configured report block (Jan, 2026-12-21): P steps on the project dashboard, M on My page, N in Dutch; changing the query and the template, templates with and without extra lists, a report that cannot render, a closed project, cancelling, and a reader who gets no icon. The seed runs before every browser and width. It checks what it sees and exits 1 on a difference. `WALK_ONLY=P01,P02` runs those steps only; `WALK_COLOR_SCHEME=dark` asks for a dark theme (every walk). |
| `hours_seed.rb`, `hours.mjs` | Whose hours a spent-time block counts: admin, a reader of all hours, a member who sees only their own, and one with both roles in different projects. On My page and on two project dashboards the block's count and hours are compared with Redmine's own spent-time list for the same user, and the sentence about own hours must be the right one or absent. `WALK_LANGUAGE=nl` walks in Dutch. `WALK_NON_MEMBER=all`, `own` or `off` walks My page with a public project instead, for somebody without a membership too. Needs `gear_seed.rb` first. |
| `shield_seed.rb`, `shield.mjs` | The shield in the heading of a trusted report (Jan, 2026-12-22): trusted, not in force and offered to an administrator, on My page, a project dashboard and the template's page, for a reader, somebody who may trust, and admin. It checks the text (tooltip on hover and on keyboard focus, accessible name), the link, the contrast of the colour and that no line is left above the report. `WALK_THEME`, `WALK_COLOR_SCHEME` and `WALK_LANGUAGE` as above. It runs `trusted_seed.rb` itself. |

## What it needs

- A Redmine 7.0 checkout with this plugin under `plugins/redmine_reporter_dashboards`,
  migrated, running in **development** mode on its own database (never a test or
  production database: the seed deletes plugin data). Both seeds abort unless
  `Rails.env.development?`: `seed.rb` resets the password of the existing `admin` account
  and of the walk users to a default that is public in this repository, and
  `legacy_seed.rb` drops and rebuilds the `report_templates` table.
- Mail delivered to files, so the mail steps send nothing, in `config/configuration.yml`:

  ```yaml
  development:
    email_delivery:
      delivery_method: :file
      file_settings:
        location: tmp/walkthrough_mails
  ```
- Node with Playwright, and Chromium and Firefox for it.

## Running it

```bash
cd /path/to/redmine
REDMINE_LANG=en bundle exec rake redmine:load_default_data RAILS_ENV=development   # once
bundle exec rails server -e development -p 3000 &

cd /path/to/redmine_reporter_dashboards
export WALK_REDMINE_DIR=/path/to/redmine WALK_OUT=tmp/walkthrough
test/walkthrough/rake_walk.sh          # first: it also writes the bundles step D13 uploads
node test/walkthrough/walk.mjs         # chromium and firefox, 1366 and 400 px, ~15 minutes
```

| Variable | Default | Meaning |
|---|---|---|
| `WALK_URL` | `http://127.0.0.1:3000` | the Redmine to walk |
| `WALK_PASSWORD` | `Walkthrough1!` | password of every seeded user |
| `WALK_OUT` | `tmp/walkthrough` | where screenshots, records and rake output go |
| `WALK_BROWSERS` | `chromium,firefox` | comma-separated |
| `WALK_WIDTHS` | `1366,400` | comma-separated, in px |
| `WALK_PARTS` | `walk,dutch` | `dutch` alone walks only the N steps |
| `WALK_RESEED` | `1` | `0` skips the reseed before each browser/width pair |
| `WALK_REDMINE_DIR` | `/opt/redmine70` | where `rails runner` and `rake` are run |

Output: `<WALK_OUT>/<browser>-<width>/<step>.png`, `<browser>-<width>.json` (one record
per step), `summary.json` (failed steps, JavaScript errors, pages that scroll sideways per
pair) and `rake/NN-name.txt`.

A step that fails does not stop the walk: it is recorded with `failed` and a
`<step>-failed.png`. A failed step is often the finding itself (on 2026-12-16, A04, A07
and A09 failed at 400 px because the dashboard controls were not reachable there).

Firefox can log `downloadable font: download failed … status=2152398850` when a step
reloads the page while the report frame is still loading its font. That code is
`NS_BINDING_ABORTED`, a download cancelled by the navigation, not a missing font.

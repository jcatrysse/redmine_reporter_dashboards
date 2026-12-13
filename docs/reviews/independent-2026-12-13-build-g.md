# Independent review: build G (Administration -> Reports), 2026-12-13

Role 2 of CLAUDE.md, run as a **fresh subagent** (not self-review), briefed with the task and the
working-tree diff only, security focus: authorization, CSRF, IDOR via ids from other projects,
open redirect, information leak in the lists, mass assignment, XSS, N+1. It edited no repository
file (it ended with `git status --short`, which matched the implementer's own changes). It ran no
tests by instruction. Verdict: **no blocker; one major and several minors.**

## Findings and resolution

| # | Severity | Finding | Resolution |
|---|---|---|---|
| 1 | major | Rows whose project was deleted read "Global" (the helpers tested the association, not `project_id`). A mail send is never global, and a former project template linked to the global editor, which 404s for it | **Fixed.** The project cell is decided on `project_id`: nil is *Global*, an id with no row is *Project #id*, and such a template's name is plain text. Regression test `test_rows_of_a_deleted_project_are_not_called_global`, red against the pre-fix helper (measured by mutation) |
| 2 | minor | "Share links (Working)" counted used-up links: `ShareLink.live` excludes only revoked and expired | **Fixed.** `max_uses IS NULL OR use_count < max_uses` added. Covered by `test_where_used_skips_used_up_links_and_blocks_that_would_not_resolve`, red against the pre-fix query (mutation) |
| 3 | minor | The dashboard-block count reads every dashboard tab and counted a project template referenced from another project's tab, which the widget would not resolve; the comment claimed "fixed per page" | **Fixed** the count (global, or the tab's own project, as `WidgetReport.templates_for`) and the comment (cost grows with dashboard tabs, not issues). Same test as #2. The install-wide read stays: the reference is inside YAML and cannot be grouped in SQL |
| 4 | minor, pre-existing | `role_ids=` on a persisted template writes the join rows before `save`, so a 422 leaves the roles changed | **Not changed**, recorded: identical in `TemplatesController#update`; a fix belongs to both and is outside this build's scope. Open for Jan |
| 5 | minor | The filter's hidden `tab` went stale after a client-side tab switch | **Fixed.** A submit handler copies the selected tab into the field |
| 6 | nit | A scalar `schedule=1` was a 500; Rails' boolean cast read any unknown string as true | **Fixed.** Closed set `0/1/false/true`, anything else 422. Test `test_pause_accepts_only_a_closed_set_of_values` |
| 7 | nit | The "project missing" preview error is two translations joined | Kept: core's own `%{attribute} %{message}` shape, no new key |
| 8 | nit | A paused schedule still shows its next-run date | Kept: the project list behaves the same |
| 9 | nit | The filter offers every project (archived included), the preview picker only visible ones | Kept deliberately: oversight needs archived projects' rows; a preview over an archived project is not useful |
| 10 | nit | Global templates now have two edit forms (they were already editable by an admin from any project's Reports page) | Kept, as the task asked ("Global templates: create and edit here"). Open for Jan whether the project-page path should stay |
| 11 | nit | A project template's name opens its `show` page, which runs the report | Kept: the task asks for "their existing project page" |

## What the reviewer checked and found sound

`require_admin` unscoped and first; no API auth; every state change POST/PATCH/DELETE through
rails-ujs; `back_url` through core's `validate_back_url` (local paths only); global lookups
restricted to `project_id IS NULL`, so a project template id is a 404 on edit, update and preview;
`project_id`/`author_id` not permitted and forced on create; the `TemplatesController` refactor
moves the methods verbatim and keeps them private; `local_prefixes` resolves
`[admin_overview, templates, application]` on Rails 8.1; no `html_safe`/`raw` in new code; no
token or digest rendered; the locale key present in all twelve files.

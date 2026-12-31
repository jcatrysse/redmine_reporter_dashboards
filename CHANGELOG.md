# Changelog

Notable changes, newest first. Entries describe what changed for someone using or running
the plugin — the implementation record lives in the git history and in `docs/plan/`.

## [Unreleased]

This release makes the plugin standalone. `redmine_reporter` and the `redmineup` gem are no
longer needed by anything, including the report widgets. It also adds the whole delivery
surface: PDF engines you choose, ad-hoc mail, share links, import/export, and a report
template that can cover spent time.

### Checklists and calendar dates follow the other plugins' rules (2026-12-31)

- **`issue.checklists` is empty for an issue the person may see but not open** under
  redmine_view_issue_description, as the notes, attachments and helpdesk ticket already were.
- **The calendar block of a project dashboard places an issue only by the dates the viewer may see.**
  Where redmine_issue_field_visibility hides the start or due date, that date no longer selects the
  issue nor puts it on a day.
- **The calendar block shows its title once.**

### Long project names in a project list (2026-12-30)

- **A long project name no longer pushes the project list under the sidebar**, in the filter of
  *Administration → Reports* and beside the preview of a global template. The list is at most as wide
  as the page.

### `issue.overdue` follows the due date (2026-12-30)

- **`issue.overdue` is false in a report for a person from whom redmine_issue_field_visibility hides
  the due date**, as for an issue without one. `issue.due_date` was already empty for them, and the
  counting tags already followed the same rule.

### Removing a widget asks first (2026-12-29)

- **The close button of a widget on the project page now asks for confirmation.** The page is shared:
  a removed widget lost its settings for everyone, on one click.

### `issues.all` in imported templates (2026-12-26)

- **A template from `redmine_reporter` that uses `issues.all` or `time_entries.all` now prints its
  rows.** It was refused, so an imported template rendered an empty report with only a warning in
  the editor. `issues.all` is now the same as `issues`: the same records, read in the same batches,
  with the same limit of 5 000 per loop and the same notice when there are more.
- **The filters `sort`, `map`, `where`, `reverse` and `join` now work on `issues` and `time_entries`
  themselves.** They saw the collection as one value, so a loop over
  `issues | sort: "due_date"` printed nothing.
- The editor and `reporter_dashboards:lint_templates` no longer warn about `issues.all`. They do
  warn about `issues.all[0]`, which looks up the record with id 0, and `issues.all.last`: for the
  first record use `issues.first`.

### Gotenberg 9 (2026-12-26)

- **Gotenberg 9 is supported, next to 8**, and the example `docker-compose.gotenberg.yml` now
  starts 9.17.0. Version 8 ended with 8.40.0. Several flags have another name in version 9: take
  over the `command:` of the example when you upgrade your own container.
- The administrator guide describes how to set up Gotenberg: address, login, network, version and
  what happens when it is down.
- On the **PDF** tab the notice about the service stands above **Check again**, which it points to.

### No link to an issue you may not open (2026-12-26)

- **With `redmine_view_issue_description`, `issue.url` is empty and `issue.link` prints only its
  text for an issue the reader may see but not open.** Redmine refuses that page. On screen an
  `<a href="{{ issue.url }}">` then looks like text and a click does nothing. A template that is
  also printed or sent, or that builds on the address (`{{ issue.url }}/edit`), asks
  `{% if issue.url %}` first. Without that plugin nothing changes.

### Keeping Gotenberg up to date (2026-12-25)

- **The plugin no longer keeps a list of vulnerabilities in Gotenberg.** It is a separate service:
  whoever runs it keeps it up to date. Rendering with Gotenberg does not change.

### No empty Settings page in a closed project (2026-12-24)

- **Whoever may edit a project no longer gets a Settings page without a tab once the project is
  closed.** The two reading permissions of this plugin opened that page for every role. It now
  opens for whoever sees the **Reports and dashboards** tab there, which still works read-only
  in a closed project.

### No links that end in a refusal (2026-12-24)

- **An administrator no longer sees edit, copy, delete, trust and the right-click menu for a
  report template in a closed project.** Redmine refuses those pages there.
- ***Sent reports* is only shown to who may also read the reports**, as its page requires.
  *Send reports by e-mail* alone therefore no longer opens the **Reports and dashboards** tab
  and Project settings: that link was all there was.
- **A global template no longer offers *Send report by e-mail* and *Share links*.** Both pages work
  with the templates of the project itself and answered 404.
- The hint in an empty dashboard tab is grey, as the other hints. The yellow box is kept for
  *No data to display*.

### A shield instead of a line above a trusted report (2026-12-22)

- **A report that runs with your rights has a small green shield in its heading**, and one
  whose trust is not in force a red shield with a warning sign. Each was a line of text across
  the whole width above every report. Point at the shield, tap it or reach it with the Tab key
  to read the same text; a screen reader reads it too.
- **The red shield is the link to the template** for whoever may trust it again. On a touch
  screen the first tap shows the text and the second opens the template.
- An administrator keeps the bar with **Run with my rights**; the green shield takes its place
  once the report runs.
- **Administration » Reports shows the same shields** in its *Trusted* column, with the date or
  "Not in force" beside them.

### The Reports icon in the administration menu has the colour of the others (2026-12-22)

- It was dark where the other icons have the colour of a link.

### A spent-time widget over all projects is faster (2026-12-22)

- **The number of queries no longer grows with the number of projects.** To decide whether to
  say that you see only your own hours, a spent-time widget without a project ran four queries
  per project. Which hours you see, and when the sentence is shown, did not change.

### Public projects count for the sentence above a spent-time report (2026-12-22)

- **Somebody who is a member of no project, and sees the hours of public projects as a non
  member, is no longer told that the report is empty.** The other way round, somebody who sees
  all hours in their own projects and only their own in a public one now reads that the report
  is a mix.

### Own hours are no longer called a mix (2026-12-22)

- **Whoever sees only their own spent time in every project of a report reads that the report
  counts their hours only.** The sentence above it said that project hours were mixed with
  theirs, which is now kept for a report that can hold hours of others.

### Every report widget has its settings icon (2026-12-21)

- **A configured report widget can be changed in place**, on a project dashboard and on My
  page, for issue and spent-time reports: the settings icon opens the template and query
  selects. Before, only a widget whose template declares extra lists had it, and changing any
  other widget meant deleting it and adding it again. On a project dashboard it is there for
  those who may manage the dashboard.
- **The settings open under the widget's title**, where Redmine's own blocks open theirs,
  instead of under the report, and have a **Cancel** link.
- **My page fetches the form when the icon is clicked**, as a project dashboard does, so the
  page does not carry the lists of queries, templates and projects for every widget.
- **The selects stay inside the widget.** One with long names ran over the widget beside it.
- **A stored query or project you cannot see stays chosen**, shown as "The current choice, which
  you cannot see". Before, the select was blank and a save for another reason cleared the choice
  for everybody.

### Share links no longer keep the token in the page address (2026-12-21)

- **Opening a share link moves the reader to an address without the token**, so the token is
  not in the page, its history entry or anything that shows the page address. That address
  works only in the browser that opened the link; expiry, revocation and the use limit are
  checked on every request, as before. A script or download tool has to keep the cookie and
  follow the redirect.

### One project rule for every list, one query select (2026-12-21)

- **A saved query of one project counts that project**, on a dashboard of another project and
  on My page with another project chosen. It used to count nothing there.
- **Each extra list can have its own project**, used when its query is "For all projects";
  *Same as the block* by default.
- **The query select offers every query you can see** on My page and on the project dashboard,
  grouped like Redmine's sidebar. A project dashboard offers no private queries, and marks a
  query visible to some roles only. An existing dashboard widget with a private query no longer
  uses it. See *Which project a report counts* in the user guide.
- **A drill-through link of a "For all projects" query on a widget** is filtered on the
  projects the figure counts. The template's own page, PDF, mail and share links link as
  before.

### Trusted templates documented (2026-12-19)

- **New chapter *Trusted templates* in the template authoring guide**, with the REST API
  pattern and an example. The administrator guide names the settings path as the screen shows
  it, every way a save removes the trust, who sees the trust history, why administrators get
  **Run with my rights**, and what to check before trusting.

### A trusted template is an interface, not a report (2026-12-19)

- **No PDF, mail, schedule or share link of a template that was trusted.** The page no longer
  offers them, and Redmine refuses them when asked anyway, also a schedule or a share link made
  before the template was trusted: the schedule's owner gets the failure mail, the schedule list
  marks it, and the share link says the report is no longer shared. A saved change or a move
  that removes the trust leaves the template an interface; **Revoke trust** by hand makes it a
  report again, and its schedules and share links work again. With the trusted-templates setting
  off a recorded trust is ignored, so the template is a report until the setting is on again.
  See *Trusted templates* in the administrator guide.

### Administration » Reports: warnings instead of the roles table (2026-12-19)

- **The table "Roles that may write templates" is gone.** Who may write templates is read on
  **Roles and permissions**, like every other permission. Administration » Reports now says
  something only when a grant is risky, in one line with a link to Roles and permissions: a
  built-in role (Non member, Anonymous) holds a permission to write templates, or a role holds
  the old Reporter plugin's *manage_report_templates* and none of this plugin's.

### The block's project reaches the template (2026-12-19)

- **A template can open Redmine's new-issue form in the right project.** `block_project` is the
  project of the dashboard block (the project dashboard's, or the one chosen in a My page
  block's settings), `query.project` the project a saved query is stored in, and
  `project.new_issue_url` that project's new-issue form, empty where the reader may not add an
  issue or the project has no tracker for them. A template that built the form's address from
  `query.url` opened "No tracker is associated to this project" for a query stored in a project
  without trackers. See *Which project a new issue goes to* in the template authoring guide.

### Trusted templates (2026-12-18)

- **A report template can be trusted to run with its reader's own Redmine rights**, so its
  scripts can open, read and submit Redmine pages as the reader, and with the REST API on use
  the API with the reader's API key, with Redmine's permissions still applying. Off by default behind the new setting *Allow trusted templates*, which
  warns what it means. Administrators trust any template, project members with the new
  permission *Trust report templates* the templates of their own project. Any saved change or
  a move removes the trust unless the person who may trust confirms the changes; history,
  a Trusted column and filter in Administration » Reports, and a shield for readers show who
  trusted what. Administrators choose per page visit to run a trusted report with their
  rights. Anonymous readers, share links, mail, schedules and PDF are unchanged. Migration 014
  adds the trust columns and history table and reverses with the others.
- **A trusted template that is shown untrusted says why**, in the shield in its heading:
  changed after it was trusted, its truster may no longer trust, or it loads a script or SVG
  without a pin. This Redmine's own images, stylesheets and fonts no longer need a pin.

### External hosts (2026-12-18)

- **The asset host allowlist is now "External hosts", and this Redmine is never listed.** Under the Redmine asset policy, this Redmine's own https URLs are fetched without a line in the list; the list holds external hosts and pinned URLs only, and the settings page shows an example of each entry. When this Redmine's host name is not set, is not a host name or uses http, Redmine mode fetches nothing and the settings page says why.

### Reports render in their own Liquid environment (build AN, 2026-12-18)

- **Filters and tags another plugin adds to Liquid no longer change a report.** The RedmineUP
  plugins (through the `redmineup` gem) replace several of Liquid's own filters for every
  template in Redmine, among them `first`, `sort`, `where`, `concat`, `default`, `round`,
  `ceil`, `floor` and `modulo`. Reports, widgets, previews, the test list and mails now parse
  and render with Liquid's standard filters and tags plus this plugin's own, and nothing else,
  so a template gives the same output with or without other plugins installed. A filter or tag
  that only another plugin provides is now an unknown filter or tag here, and the lint panel
  says so before you render.
- **This plugin's tags stay out of other plugins' templates** where Liquid 5.5 or newer is
  installed. Before Liquid 5.5 (the RedmineUP plugins require Liquid 4), Liquid offers no way
  to keep them private, so they are still registered for every template, as before.

### Usability fixes, round 4

- **A report with accents, euro signs or dashes renders as fast as one without.** One
  non-ASCII character made the asset pass and the escaping pass slow down with the square of
  the report's size: a 300-row list in a My page block took more than 30 s. Both passes are
  now linear. Two small changes come with it. Tag and attribute names are compared with ASCII
  case folding only, as a browser compares them, where Unicode folding read `</ſcript>` as an
  end tag. A report with broken UTF-8 is now scanned for its images and files instead of
  failing with an error, and broken UTF-8 inside a style or a text area is read as text, as a
  browser reads it.
- **Images in a description or a note show the attachment.** `{{ issue.description | wiki:
  issue }}` and `{{ journal.notes | wiki: journal }}` point an inline image that names one of the
  issue's attachments at that attachment, as the issue page does, so it is embedded instead of
  left out. Several left-out images are one notice with a count and the names. A block over
  the budget for embedded images says so in one sentence.
- **The output limits are a setting.** The PDF tab of the plugin settings has an output
  limit for a block (default 2 MB, at most 32) and one for a report page and its PDF (default
  16 MB, at most 128). The limits on rendering work rise with them. The sentence a reader
  gets over the limit names it and says an administrator can raise it.
- **A report that could not be made says why, for the limits a reader can act on.** A
  dashboard or My page block over its output or time limit says the report is larger, or
  slower, than a block allows, to narrow the query or open the report on its own page, and
  links to that page. The template page, the failure mail and the failure PDF say the same
  for the report, PDF and file limits. The correlation id stays.
- **The template list reads like core's lists.** Global or not is a "Sharing" column with
  core's words ("With all projects", "Not shared"), as on Project settings, Versions. The
  description is one line, cut off, with the full text on hover. The output is a short label
  ("One document", "One per issue"). The Author column is gone, as on core's configuration
  lists; the template's page names its author.
- **Check boxes and the right-click menu on the project settings tab too**, as on the
  template list page: visibility, roles, enabled, project or global, delete. A change
  returns to the settings tab.
- **Where a template lives is one select**, "Project", with "For all projects" first for an
  administrator. It replaces the "For all projects" box with a greyed project select under
  it, which read as if a project had to be chosen. The bulk edit form uses the same select.
- **The project settings tab is named after what is on**: "Reports" when the project has only
  the reports module, "Reports and dashboards" with both.
- **An import can make the new templates visible to any users**, for whoever may publish a
  template there; private stays the default and the file still cannot choose.
- **The plugin settings are three tabs**, as core's Administration, Settings: **PDF**,
  **External scripts** and **Mail**, with one short hint per field. The engine comparison is
  collapsed.
- **The preflight is a status line on the PDF tab**: the last result for the engine in use,
  its version and when it ran, with **Check again**; the details open on click. Its
  Administration menu item is gone (an old bookmark opens the PDF tab); the rake task stays.
  The table of roles that may write templates moved to Administration, Reports.
- **Plain text.** No em or en dash in anything a user or an administrator reads: the twelve
  locale files, the views, the messages and rake output, the engine texts in
  `config/capabilities.yml`, the starters and the README, admin, user and template guides.
  The longest texts are shorter: one idea per sentence, Redmine's own words, no internals.
- **A report in a My page block uses the full width of the block.** The block did not load
  the plugin's stylesheet, so the report frame was 300 px wide and a wide list was cut off.

### Usability fixes, round 3

- **A script or stylesheet can be pinned to its hash.** A line of the asset host allowlist
  may be a full https URL followed by its `sha256-`, `sha384-` or `sha512-` hash. Under the
  External policy that one file is fetched, even from a host that is not listed, and only
  when its content has that hash; otherwise the report fails and names the file. A
  template's own `integrity` attribute is checked the same way. A host line still allows
  every file on its host; the settings page warns per pin whose host is also listed. The page
  lists each entry and whether it is pinned, and the linter's CDN warning is silent for a
  pinned URL.
- **`| qr_code`** prints a text or URL as an inline SVG QR code, drawn on the server, so it
  works in the browser and in the PDF without network access. The "Issue document" starter
  shows one under each issue.
- **"Manage project dashboard tabs" alone no longer opens Project settings**: tabs are managed
  on the dashboard. Roles that open the settings tab through reports, schedules or mail keep
  it. An empty tab tells such a member who adds blocks.
- Messages put into a flash (validation messages, a failed test send, a failed snapshot or
  mail) are escaped.

### Usability fixes, round 2

- **A template can be made global and moved** from its edit form: "For all projects" for an
  administrator, as on a saved query, and a project select for whoever may create templates
  in both projects. A move is refused while schedules, share links or dashboard blocks in
  other projects use the template. Administration → Reports uses the same form.
- **Templates are changed in bulk**, with check boxes and core's right-click menu on the
  template list and on Administration → Reports: visibility, enabled, project or global, and
  delete; a bulk edit form sets "to these roles only" and its roles. Every selected template
  must be one the user may change, or nothing is.
- **The template list imports bundles**: an upload of one template or many shows the plan
  first (create, overwrite, rename or skip per template, with linter counts), for this project
  or, for an administrator, for all projects, and Import applies it. New templates are
  private to the importer, as before.
- **A template has a history**: every save of a new body is a version; History on the edit
  page lists them as a wiki page's history does, shows the differences between two, and rolls
  back by saving an old body as a new version.
- **A template can be copied**, from the list and the edit page.
- **`migrate_from_reporter:run` accepts `RRD_VISIBILITY=public`** to create the copies visible
  to any users; it names the owner instead of "you", ends by listing the copies that need
  rework, and its advice is the bulk change. The plan speaks without internal risk ids;
  `lint_templates` names each template's project.
- Lists, refusals and Administration read as core's: names at the left, badges, icon-only row
  actions that stay on screen at phone width, the batch limit said in one translated sentence,
  Render preflight in the Administration menu, "New report template" at the top right.
- Schedules: the time zone is a select, a schedule saved switched off says so, its heading
  carries its rhythm, and its edit form says which stored recipients a save drops; the run's
  skipped-recipients note is translated. The mail form picks issues with core's autocompleter.
- Dashboard: an empty tab says how to fill it, the Issues block shows its query form open to a
  manager and nothing to a reader, the default tab name follows the reader's language, and My
  page names the report blocks as the dashboard does.
- The template reference lists only objects this installation has.
- Development mode no longer breaks after a code reload (the plugin's boot listener reloads
  with it).

### Usability fixes, round 1

- **Schedule recipients must be allowed to view reports, checked again at delivery.** The
  schedule form offers, and saves, only project members who may view reports in the project
  (the rule the ad-hoc mail form already had). At send time each recipient is checked
  again; anyone who no longer may is skipped, the run row says how many, and the schedule
  page says it before the next run.
- **A report covers the issues the reader chooses.** The report page has a saved-query select
  and, for an issue report, an issue-ID field, both kept in the PDF link; the issue page's
  sidebar and the issue list's context menu offer the issue templates the reader may run. A
  per-issue template over a large project is no longer refused with nothing to select with.
- **`import:plan` and `import:run` need a target**: `RRD_PROJECT=<identifier>` or
  `RRD_GLOBAL=1`. Without one they refuse (exit 2) instead of importing every template as a
  global one, and both print the target, the owner and the visibility first.
- **`export:bundle` says what it wrote**: without a variable it still writes the global
  templates only and now says so; `RRD_ALL=1` writes every template.
- Every template, schedule, mail and share-link page keeps Settings marked, has a heading that
  links back to its list, and a browser title that names it.
- The dashboard keeps its tabs and its first row at phone width; the settings gear appears
  only once there is a tab to set up; report blocks are not offered where the reports module
  is off, and such a project has no "Reports and dashboards" settings tab.
- A global template can be scheduled; a global template's preview project is labelled
  "Preview with data from"; a global template opened from a project says Global.
- The chart starter's "Open issues by assignee" counts open issues only, and every starter
  opens with two lines for the author instead of developer notes.
- The import refusal and the admin guide name rake tasks that exist.

### Report widgets carry their origin (build I)

- **The reporter migration no longer repoints widgets you configured here.** A report widget
  saved through this plugin's settings form (project dashboard or My page) is marked as
  ours, and the migration skips it. Before, a widget holding one of our template ids that
  happened to equal a `redmine_reporter` id was repointed to an unrelated copy.
- **My page report blocks are migrated too.** Old `report_by_issues` / `report_by_spent_time`
  blocks are repointed at the copy and marked, per user, and `…:plan` / `RRD_DRY_RUN=1`
  list them without writing.
- **A block is never moved onto the wrong kind of template**: an issues block only to an
  issues `combined` copy, a spent-time block only to a time-entries `combined` copy.
  Otherwise it is reported as `CANNOT SHOW THE COPY` and left alone.
- **Upgrade note:** widgets saved here before this version carry no marker, and **My page
  blocks are newly in scope** of the migration, so such a block whose template id equals a
  `redmine_reporter` id would be repointed. Run `…:plan` first, and re-save (after checking
  the picked template) every widget you configured here before running the migration for
  the first time. See *Report widgets on dashboards and on My page* in
  `docs/admin-guide.md`.
- No migration, permission, setting or route.

### Per-user state for report blocks (build H1, 2026-12-14)

- **A report on a dashboard can remember things per reader**: column layout, starred or
  pinned rows, favourites. The report asks the page with `{ rrdState: … }`; the value is
  stored in Redmine's database for that reader, in that block, for that block's template.
  See *Remembering things per user* in `docs/template-authoring.md`.
- Works on project dashboard and *My page* blocks for signed-in readers. Share links, PDFs,
  mailed reports, the preview and anonymous readers get `unavailable`, and the report frame
  stays as locked as before (same sandbox, same policy).
- **Reset my saved layout** under a block clears what the reader saved there. It is shown
  only once they have saved something.
- What readers saved is deleted with the user, the block, the tab or the template.
- New table `reporter_dashboards_user_states` (migration 012). No new permission or setting.

### Several saved queries per dashboard block (build H2, 2026-12-14)

- **Extra lists.** A report template can declare up to five named lists under *Extra lists
  (advanced)*, collapsed by default. A My page or project dashboard report block on such a
  template offers one saved-query picker per list, and `queries.<name>` in the template is
  that query's issues. `{% sql_aggregate query_slot: <name> %}` counts over it.
- A list with no usable query renders empty with a notice naming it. In a PDF, a schedule,
  mail or a share link the lists are empty with that notice; a block's own PDF export uses
  the block's choices.
- The editor preview offers the same pickers. The lint panel warns about undeclared and unused
  lists. Export and import carry the lists as an optional key; older bundles import unchanged
  and the bundle format version is still 1.
- Migration 013 adds one nullable column. Templates without extra lists look and render
  exactly as before.
- Fixed: the project dashboard's report settings form did not preselect the stored template
  and query.

### Redmine's context menu on a right-click in a report (build H3, 2026-12-14)

- **A report can open Redmine's own issue context menu.** On the project dashboard and on My
  page, a right-click on selected issue rows in a report can show the real menu: status, assignee,
  priority, edit and the rest, with the permissions of the issue list. The report sends
  `{ rrdContextMenu: { ids, x, y } }` and gets `{ rrdContextMenuResult: { shown } }` back, so it
  can fall back to its own menu. The page closes the menu on a click, Escape, scroll and resize;
  the report sends `{ rrdContextMenuHide: true }` for clicks inside the report. Not shown to an
  anonymous reader, on the template's own page, the preview, share links or PDF: those answer
  `shown: false`. Limits and a copy-paste snippet are in the template authoring guide.
- The report frame keeps `sandbox="allow-scripts"` and its policy; no script is added to it.
- No new permission, setting, table or migration.

### Administration → Reports (build G, 2026-12-13)

- **One administration page for the whole plugin.** Administration → Reports lists report
  templates, schedules, sent reports and share links across every project, filterable by
  project. An administrator can pause, resume and delete a schedule and revoke a share link
  there, without opening the project.
- **Global templates can be created and edited in the UI.** They used to be editable only from
  inside some project and creatable only by the rake import. The preview asks which project to
  take its data from.
- No new permission, setting, table or migration.

### Data, drill-through and documentation gaps (build F, 2026-12-12)

What 36 production report templates could not say before. All of it is optional and adds no
setting; the first item changes what an existing template prints.

- **Custom fields read the way a person reads them.** `custom_field`, `custom_field_by_id`,
  `issue.custom_field_value[...]` and `cfv.value` now answer a user field's **name** (in the
  installation's user format), an enumeration's **label** and a version's **name**, and a list of
  those for a field with several values; they used to answer the stored id or key. The stored
  value is `custom_field_raw` (name or id), `issue.custom_field_value.raw[...]` or `cfv.raw`, with
  the same visibility. `where_custom_field` matches the name and the old stored value alike;
  `group_by_custom_field` groups by the name. A deleted user prints blank. **A template that
  compared a user field with an id must use `custom_field_raw`.**
- **`sql_aggregate` links a time series.** With `drill: true`, `created_urls` and `closed_urls`
  (aligned with `labels`) open the issues created or closed in each period. `open_at_end` and
  `net` have no link, and `on_time` still has none except the new *open, past due* bucket.
- **`closed_within_days: N`** keeps every open issue and only the issues closed in the last N days
  (days in the report user's time zone). **`state: open|closed`** counts one side only. Both apply to every mode, and the
  links carry the same restriction (plain dates in the report user's time zone, and intersected with the saved query's own
  status filter, which now also holds for the `open_closed` and `flags` links), or are left out where
  one query cannot say it.
- **`on_time` splits the open bucket** into `open_past_due` and `open_not_due` (the old `open`
  key is gone; labels *Open, past due* and *Open, not yet due*), and a due-date cohort no longer
  lists the *No due date* series, which is zero there by construction.
- **`series_empty_label`** names the no-value series of a crosstab separately from `empty_label`.
  **`group_by_field: "Name"`** (or `cf:`) groups by a custom field by name.
- **`{% version_rollup %}` rows chart directly:** `url`, `completed_percent`, `elapsed_percent` and
  `cost_<field id>` on every row, so `{% chart from: rollup, x: name, y: completed_percent %}`
  draws bars that link to the version's issues.
- **Subtasks:** `issue.root_id`, `issue.depth` (visible ancestors) and `issue.parent_id` (both ids are
  nil for an issue you may not see), for indenting a saved query that is sorted by *Parent task*. Two queries for the whole result.
- **Documentation corrected:** the authoring guide's `issue.assigned_to` example (`issue.assignee`),
  what an attachment behind Redmine's login does in a PDF (an attachment you may see is embedded
  under every policy), what a refused image does, what refresh and dialogs really do, heading
  colour in a coloured banner, and what a capture holds when `| escape` is used inside it.

### Upgrade note: timestamps are counted in the report user's time zone (2026-12-13)

Period axes (`created`, `closed`, `updated`), the time series, `closed_within_days`, `on_time` and
"today" now use the time zone of the user the report is rendered for, as Redmine itself does, and
no longer the UTC day. **Counts near midnight, and at month, quarter and year edges, can differ from
before for a user whose zone is not UTC**; a user with no zone setting counts in UTC as before.
Drill links are plain dates read in the same zone, so bars and links agree. Two readers in
different zones can see different counts; a mailed or scheduled report uses the zone of the user
it is rendered as. On MySQL/MariaDB without the named time zone tables the report counts in UTC and
shows a notice (not verified here: only PostgreSQL was run). The aggregation kernel carries three
declared hunks for this (`docs/DECISIONS-2026-12-13-timezone.md`).

### Fixes after the second cross-review

- **Report refresh** finds its frame again by what it shows (the template and the record),
  not by its position on the page, and refuses, with a console note, when that cannot be
  decided. A refreshed report also starts with a clean height budget.
- **Charts:** a line of constant value with `y_max:` equal to it gets a real axis; a stacked
  chart whose series are all lines no longer adds the lines together in the browser.
- **Wording:** language-review corrections in nine locales (cumulative labels, page header
  help, one list label).

### Chart polish

Seven fixes found when a set of production templates was rewritten for this plugin. Charts drawn
by earlier templates look the same except where a point below says otherwise.

- **Series names (E1):** a time series is labelled in the reader's language ("Created", not
  `created`; `open_at_end` reads "Open at the end of the period"), and `labels: "created=Raised"`
  renames any series. `colors:`, `line:`, `negate:` and the rest match the stable key, so they keep
  working in every language. A running total is named after its source as the legend prints it.
- **Parameters from variables (E2):** `colors`, `line`, `y2`, `negate`, `cumulative` and `labels`
  resolve a bare variable like every other text parameter. **Upgrade note:** a bare name that is
  also a template variable (`line: closed` with an assigned `closed`) now reads the variable; quote
  it (`line: "closed"`) to keep the series name.
- **Colour lists (E3):** more colours than items is no longer reported, fewer colours repeat the
  list (one notice) instead of falling back to the built-in palette, and the built-in palette is
  only reported as wrapped when it really is.
- **Legends (E4, E5):** a legend that does not fit wraps onto extra rows on screen and in the PDF,
  `height: auto` grows the chart by them, and only past four rows is the rest summarised as "+N"
  with the full text on hover. A pie's labels are no longer cut at 24 characters on screen. The
  x-axis title no longer touches a legend below it in the PDF.
- **Count axes (E6):** an axis whose values are all whole numbers has whole-number ticks only.
- **Pie from a crosstab (E7):** `y:` chooses the series, and categories that are 0 leave the
  slices and the legend. **Upgrade note:** a `y:` on a crosstab pie that names no series is now
  refused (it used to be ignored).

### Chart options

`{% chart %}` can now draw what the production templates needed. All of it is optional; a chart
without these parameters looks as before, apart from the first item below.

- **Colours:** `colors:` (a list by position, or `name=#hex` pairs by series or category) and
  `ramp: sequential` for ordered buckets. Single-series bar and pie/doughnut charts colour per
  category.
- **Bars with lines:** `line:`, a second axis (`y2:`, `y2_title:`, `y2_max:`) and `cumulative:`
  with `cumulative_as: percent` for a Pareto line.
- **Charts from a `{% version_rollup %}` list** (`x:`, `y:`) **and from flags stages.**
- **`height: auto`**, and `width:` / `height:` from a variable.
- **`negate:`** for a diverging bar chart; ticks and tooltips show magnitudes.
- **`y_max:`, `legend_position:`, `center_text:`** (doughnut).
- Options that cannot apply are dropped and reported as `chart_option_ignored` instead of being
  drawn. Two older layout notes (`chart_label_truncated`, `chart_palette_wrapped`) are now
  reported too; they were computed and then lost.
- Changed: a pie or doughnut's legend is now drawn beside the chart in the PDF (it used to be a
  row laid over the top of the pie), and on screen it sits at the right as the layout says
  rather than below. The chart's legend box and axis titles on screen now take exactly the room
  the PDF layout gives them, which brings the two outputs closer together.

### Upgrading

- **An image that cannot be included no longer fails the whole report (2026-12-12).** A remote
  or relative image (for example in a ticket description printed with `| wiki`) made a PDF,
  mail or share-link render fail with `asset_unresolved`, and the reader got an error instead
  of the report. Such an image is now left out, and a notice under the report names its address.
  A stylesheet or script that cannot be included still fails the render, alone or beside an
  image.
- **A value written as JavaScript code is still left out, with clearer help (2026-12-12).**
  `var created = [{{ x.created | join: "," }}];` keeps printing an empty list. Write
  `var created = {{ x.created | json }};`. The editor's lint message, the notice under the
  report (which now names the line and the expression) and the migration survey all say so.
  An address made of a value and the template's own text after it is judged as the browser
  decodes the whole thing (`{{ prefix }}&#x73;cript:` is refused), and a comment, end tag or
  JavaScript escape split by a value is read across it.

- **Security: where a value lands decides what it may become (2026-12-12).** On top of
  escaping: a value printed into a link or file address (`href`, `src`, `action`, `srcset`, …)
  must be `http`, `https`, `mailto` or relative, otherwise it becomes `#`; in an event handler
  or a `<script>`, a value inside a JavaScript string is escaped for JavaScript, `| json` is
  allowed as code, and anything else is left out; a value in `srcdoc` is left out; a value in
  an unquoted attribute has spaces, quotes and `=` encoded. Each change is listed in the
  report's diagnostics. `| raw` is exempt. Your own literal addresses and scripts are never
  changed. A template that printed data as JavaScript code (`var x = {{ value }};`) now gets
  an empty value there, a custom-field number included (it is a string); write
  `{{ value | json }}`. `href="tel:{{ phone }}"` (and `sms:`, `ftp:`, …) now gives `tel:#`. A
  value in a tag or attribute name may only hold letters, digits, `_` and `-`, and may not name
  an event handler, an address attribute or an element such as `script`. Each value is decided
  on the finished page, as the browser reads it. After a construct that reading does not model
  (an `<svg>` holding a `<script>`, `<plaintext>`, an end tag with attributes), every later value
  prints empty, except numbers. An address is decided on its first 2 048 characters (one whose
  scheme cannot be decided there becomes `#`), a tag or attribute name may be at most 256
  characters, and `content` is checked for a refresh address on `<meta>` only (a long `content`
  there is left out).
- **Security, breaking: everything a template prints is HTML-escaped (2026-12-12).** A ticket
  subject, description, note, custom field value, project or user name containing markup was
  printed as markup, and a subject with an `onerror` handler ran in the report of everyone who
  opened it and could send what they saw to another site; in a PDF, mail or share link the same
  subject made the render fail. It is now shown as text. A template that printed a value holding
  markup **on purpose** now shows that markup as text; print it with `| raw` if, and only if,
  the template wrote that markup itself. `{% capture %}` results, `| escape`, `| wiki`,
  `| textile`, `| newline_to_br` and `issue.link` print as markup, and a template that already
  escaped shows the same text as before (`escape` followed by `strip`, a case filter,
  `truncate` or `newline_to_br` included; `truncate` now counts visible characters). A case
  filter or `truncate` applied to markup (a capture, `| wiki`) now shows it as text. What else changes: `| json` and `| js` print as before inside
  `<script>`/`<style>` and are HTML-escaped elsewhere (the same text on screen, and the same
  JSON once an attribute is decoded); `| js` writes quotes as `\u0027`/`\u0022` and `| json`
  writes `'` as `\u0027` (the same strings); `| newline_to_br` escapes the text before adding
  `<br />`; and `{{ list | join: "<br>" }}` prints the `<br>` as text. A captured value
  still compares, measures and filters as the text you printed into it (`==`, `contains`,
  `case`, `ifchanged`, `size`, `replace`, `split`, …), and `| json` / `| js` of it carry that
  text; `| json` of an escaped value or of `| wiki` markup carries it escaped, as before. The linter warns on `| raw` applied
  to data and on unquoted attributes, and reports a plain value in an event handler as an
  error. Run `rake reporter_dashboards:lint_templates` to find them. See *Escaping* in
  `docs/template-authoring.md`.
- **Breaking: a quoted value in a report tag now means that text and nothing else.** Before,
  `group_by: "status"` and `group_by: status` behaved the same. Now a quoted value is
  literal and an unquoted one is looked up as a Liquid variable first. This matters on
  spent-time reports, where `user` and `project` are also variable names — write those two
  as `group_by: "user"` and `group_by: "project"`. Run
  `rake reporter_dashboards:lint_templates` to find affected templates.
- **`{% geo_version_map %}` is deprecated and is removed in the next minor version.** Use
  `issue.target_version`, which answers the same questions directly. The tag still works and
  logs one deprecation line per process; the linter flags it.
- **Check who can author templates.** Authoring is code execution. **Administration → Render
  preflight** now opens with a table of every role holding an authoring permission. On a
  fresh Redmine, Redmine's own "load the default configuration" step may have given the
  *Manager* role permissions nobody chose.
- **Add a cron entry for the scheduler** if you use scheduled reports, and one for
  `reporter_dashboards:documents:purge` if you use share links. Neither runs by itself.

### Added

- **Links work in a report on screen (build A, 2026-12-12).** A link, a drill-through bar or
  cell and a `mailto:` in a report used to do nothing, or load the Redmine page inside the
  small report box as a signed-out user. They now open the Redmine page in the same tab or a
  new one, as the link asks. Only pages of this Redmine and `mailto:` are opened; anything
  else is refused with a line under the report, and only while the reader is working in the
  report. A report can also open a Redmine page in a dialog and refresh itself after a click
  or its dialog (`rrdDialog`, `rrdRefresh`), and templates get `query` (the saved
  query: name, list URL, filters, sort) and `site` (this Redmine's root URL) to build links
  with. See *Links, dialogs and refresh from a report* in `docs/template-authoring.md`. The
  report frame's sandbox is unchanged.

- **`label_format:` on `{% sql_aggregate %}`.** Period labels read "Jan 2026" or "Q1 2026" instead
  of `2026-01`, from a short list of safe directives. Only the label changes; drill-through
  links, counts and order do not.
- **Quarter periods, a due-date period, `open_closed` and `on_time` dimensions, and `net: true`.**
  `period: quarter`; `date_field: due`; `group_by: open_closed` (by the status's closed flag);
  `group_by: on_time` (closed on time, late, no due date, open); and a `net` series
  (created minus closed) on the time series. **One behaviour change:** `period: quarter` and
  `date_field: due` used to be unknown values that fell back to month and to `created` with a
  warning; a template that already said so now gets quarters and due dates.
- **Four more checks in the lint panel**: a template that does not parse in strict mode, an
  unknown filter (`nl2br` is `newline_to_br`), an unknown accessor on a drop (`issue.assigned_to`
  is `issue.assignee`), and `contains` against a reference (`closed_statuses contains
  issue.status` is false for every issue). The import survey reports them as well.

- **Report templates cover spent time.** Set a template's source to *Spent time* and the same
  tags report hours instead of issue counts, with eight dimensions from Redmine's own
  spent-time report.
- **PDF engines you choose.** Headless Chromium (the default, no service needed), Gotenberg,
  or wkhtmltopdf for migration. The administration page names what each engine needs and
  cannot do; `docs/engine-support-matrix.md` is generated from CI runs.
- **Reports embed their images and stylesheets** instead of leaving a gap. The default asset
  policy allows no network access at all; two wider policies fetch from hosts you list.
- **`{% chart %}`** — one line per chart. A `<canvas>` on screen, inline SVG in a PDF, from
  one layout calculation, so the two agree. Charts carry drill-through links and are readable
  without being seen.
- **`{% mermaid %}`** — flowcharts, sequence and gantt diagrams from text. Mermaid ships with
  the plugin; a diagram becomes vector graphics in a PDF.
- **Send a report by e-mail, once**, without creating a schedule — with a recipient policy,
  an audit row per send and a per-user rate limit.
- **Share links** — a URL serving a frozen snapshot, with a mandatory expiry, revocation, an
  optional use limit and an access log. Only a digest of the token is stored.
- **Import and export.** A template downloads as a versioned bundle and imports into another
  installation, with a dry run first.
- **A one-document-per-issue report downloads as a zip** when it covers several issues.
- **A failed report can produce a PDF that says so**, clearly labelled, instead of nothing.
- **`rake reporter_dashboards:render:preflight`** renders a real probe document through every
  engine and reads the result back out of the PDF. It catches "the container is healthy but
  every PDF silently loses its assets".
- **Page header and footer per template.** Two plain-text fields on the template form,
  printed on every PDF page by the engine: `Page {{page}} of {{pages}}`, a form title, the
  date. They travel in exported bundles. Needs migration 011 (two nullable columns, reversible).
- **A PDF waits for a template that draws with its own JavaScript.** A document that loads
  the readiness shell (`{% chart %}` always does) is printed after it has finished drawing, at
  most 10 seconds, instead of at page load. A document without it is printed immediately, as
  before. Before this, such a PDF could be printed before it had drawn.
- **A public font route for the report frame**, `GET /reporter_dashboards/fonts/:file`. It
  serves four Noto Sans files that Redmine 7 already ships, with `Access-Control-Allow-Origin: *`
  because the sandboxed frame has an opaque origin. No login, a fixed file list, cached for a
  year. See the administrator guide if you run Redmine behind a proxy.
- **Migration from `redmine_reporter` copies your templates across**, with a read-only survey
  first and a drift report afterwards.
- **A permission model in the normal Redmine way**, plus a warning at start-up when another
  plugin registers one of the same permission names.

### Changed

- Report widgets on project dashboards and on *My page* render this plugin's own templates
  through its own render path, and now show **only templates you are allowed to see**. The
  lookup they replaced applied no visibility rule at all.
- This plugin no longer patches `redmine_reporter`. If you still run it, its PDF export
  returns to its own behaviour.
- Reports declare their language as `<html lang="…">`.
- `render:preflight` no longer exits `0` after checking nothing.

### Fixed

- **`group_by: age` reported every issue as `(none)` on MariaDB**, and the total was taken
  from whichever group the server returned last, so an issue could vanish from the count as
  well as from its bucket. PostgreSQL and MySQL were unaffected. A counted axis is now read
  by position rather than by column alias. A *measured* age axis on MariaDB still needs three
  boundaries or fewer.
- The report and preview pages returned a 500 for any render by the compatibility engine.
- The spent-time documentation listed eleven groupings where there are eight.

### Removed

- The prepend into `redmine_reporter`'s issue drop. `issue.target_version` and
  `issue.custom_field_value` are unchanged in spelling and behaviour and now live on this
  plugin's own drop.

## [0.5.0]

### Security

- **The `/sql_stats` endpoint leaked issues the viewer could not see.** It aggregated over
  every issue in the project rather than the visible ones, so a user could read totals,
  statuses and a time series covering private issues and hidden trackers. It now aggregates
  over the viewer's visible scope.
- **`query_id:` could aggregate through somebody else's private query.** No issue data
  leaked, but the query's existence did. The lookup now goes through the viewer's visible
  queries.
- **`{% geo_version_map %}` read versions and project identifiers from invisible projects.**
  It now resolves both through the viewer's visible scope; an invisible project is
  indistinguishable from a missing one.
- **Dashboard widget settings were stored as posted.** Nothing checked keys or values, and
  the column is deserialized on every dashboard render, so a user who could manage a
  dashboard could persist unbounded data into it. Settings are now typed and bounded, and an
  over-limit value is dropped with one line in the log.

### Added

- Drill-through URLs: `drill: true` turns every bar, slice, point and crosstab cell into a
  link to the issue list, filtered to exactly that element, inheriting the report query's own
  filters, columns, grouping and sort.
- Custom-field, crosstab, period, age, flags and completeness dimensions for
  `{% sql_aggregate %}`, plus `measure:` / `of:` for sums, averages and distinct counts.
- `stats.open_at_end` — the backlog height per period, which a template cannot compute
  itself.
- `{% version_rollup %}` gained cost fields and per-version flag counts.

### Fixed

- Dashboard issue widgets reported the number of rows rendered rather than the number the
  query matches.

## [0.4.1] - 2026-07-31

- Fix the issue count next to a dashboard issue widget's title: it showed the
  number of rows rendered, so a widget limited to 25 items read "(25)" even when
  the query matched 43 issues. It now reports the number of issues the query
  matches (`IssueQuery#issue_count`), like Redmine's own My page widget and like
  the per-group badges inside the widget already did. Affects all five issue
  widgets (assigned to me, reported by me, updated by me, watched, custom query).

## [0.4.0] - 2026-07-08

- Harden the version status dashboard example against injection: version names are
  HTML-escaped in the card title and stripped of angle brackets before going into
  the Chart.js label arrays (defence in depth; names are manager-controlled).
- Add the `{% version_rollup %}` Liquid tag: aggregates a report's issues per
  target version entirely in SQL (counts, estimated/spent hours, MIN start / MAX
  due dates, and summed numeric custom fields such as cost) and returns one
  ready-to-render row per version. Replaces the `O(versions × issues)` Liquid
  double loop that made per-version dashboards slow on large issue sets. Cost
  sums mirror Redmine's own numeric custom-field totalling, so they are correct
  on PostgreSQL and MySQL. Scope resolution is now shared with `{% sql_aggregate %}`
  (extracted to `SqlAggregation::ScopeResolution`). `examples/version_status_dashboard.liquid`
  now builds on this tag and no longer iterates issues in Liquid.
- Add `VersionDrop#project_name` (alongside `project_identifier`).

## [0.3.0] - 2026-07-07

- Expose `issue.custom_field_value` on the Reporter issue drop: a by-**id**
  accessor for **any** custom field, e.g. `{{ issue.custom_field_value[20] }}`
  (the id may be an integer, string, or Liquid variable). Complements Reporter's
  by-name `custom_field` filter and is stable across field renames/translations.
  Returns the raw stored value (`nil` when unset) via `Issue#custom_field_value`;
  added through the same prepend as `issue.target_version`, so no Reporter file
  is edited.

## [0.2.0] - 2026-07-04

- When PDF generation fails, log the error class, the wkhtmltopdf exe path and
  the first backtrace line, so a non-runnable binary (missing shared libs) can be
  told apart from a rendering error.
- Expose `issue.target_version` on the Reporter issue drop: a `VersionDrop`
  wrapping the issue's target version with `id`, `name`, `description`,
  `effective_date`, `status`, `completed_percent`, `project_identifier`, and
  **absolute** `url` / `roadmap_url` / `issues_url` / `open_issues_url` /
  `closed_issues_url` / `time_url` (built from the Redmine host settings so links
  survive wkhtmltopdf PDF export). Added via a prepend on Reporter's issue drop,
  so no Reporter file is edited.
- Add an "Export as PDF" link to report widgets, generating the report for the
  widget's configured query via the Reporter plugin's own PDF pipeline.
- Make JavaScript charts (e.g. Chart.js) render in **all** Reporter PDFs
  (dashboard export, Reporter's own preview/export, scheduled reports): when a
  report contains a chart (a <canvas>), inject ES2015 polyfills for wkhtmltopdf's
  old WebKit and add a bounded delay so asynchronously-loaded chart scripts finish
  before capture. Chart-less reports are unaffected (no delay). Previously the
  canvas came out empty while the HTML/CSS around it rendered.
- Report widgets now resize their embedded frame as asynchronous content
  (charts, images, fonts) renders, so large reports are no longer cut off.
- Replace dashboard widget drag-and-drop with a flexible **rows** layout driven
  by up/down/left/right move buttons. Widgets can now be stacked one per line or
  placed several per line in any arrangement, without the fiddly jQuery-UI
  sortable. Existing dashboards are migrated to the new format automatically on
  first read.
- Add the `{% geo_version_map %}` Liquid tag: builds a version-name → id/metadata
  lookup so report templates can construct version-filtered URLs (roadmap,
  issues list, time entries) from the Reporter issue drop, which only exposes
  `issue.version` as a scalar name.

## [0.1.0] - 2026-05-31

- Initial release.

# UX, UI and workflow audit, 2026-12-16

Branch `redmine70-migration`, head `e2908a5`, on Redmine 7.0-stable (Rails 8.1, Ruby 3.3.6,
PostgreSQL 16), development mode, synthetic data only. An audit: no plugin code was changed.

## How this was done

- **Data.** `test/walkthrough/seed.rb`: four projects (`harbour` with both plugin modules,
  its subproject `harbour-north` with only the dashboards module, `fleet` with both,
  `plain` with neither), an administrator, a manager (role "Report manager": every
  permission of the plugin), a reader (role "Report reader": view issues, the dashboard
  and the reports, nothing else), a member with only core's Reporter role, a non-member,
  a manager with Dutch as language, three custom fields, 110 issues spread over 2026, five
  versions, 219 time entries, five templates (an issue list, a chart, a single-issue
  report with role visibility, a private one, one global). `legacy_seed.rb`: a stand-in
  `report_templates` table with six rows of the old reporter plugin and two old-style
  report widgets pointing at reporter ids. The starter gallery was walked through the GUI.
- **Walk.** `test/walkthrough/walk.mjs` (Playwright), every browser/width pair from a
  reseeded database: Chromium and Firefox, 1366 px and 400 px, as administrator, manager,
  reader, member without permission, non-member, with the modules on and off, and Dutch
  for the words: 63 steps per pair, plus the four Dutch steps N01 to N04. Rake workflows with `test/walkthrough/rake_walk.sh`.
  How to rerun both: `test/walkthrough/README.md`.
- **Records.** Screenshots in `docs/audit/ux-2026-12-16/` (`<step>-<browser>-<width>.png`),
  the per-step record of all four pairs in `docs/audit/ux-2026-12-16/walk-records.json`,
  the rake outputs in `docs/audit/ux-2026-12-16/rake/`.
- **Each page was compared with the nearest core page.** Where core is itself dated (the
  radio buttons of a visibility choice wrap badly at 400 px on core's own saved-query form
  too), the plugin follows core and nothing is counted.

Result of the walk itself: no JavaScript error on any page in either browser (one
Firefox font download cancelled by a page reload, `NS_BINDING_ABORTED`, is not a defect),
no page that scrolls sideways at 400 px, no step failed at desktop width, four steps
failed at 400 px in Chromium and two in Firefox, all on the dashboard (UX-21).

The findings were checked by an independent reviewer (a separate agent given the report,
the code and the screenshots, not the reasoning): nine corrections of citation and
wording were applied; no finding was withdrawn.

## Severity and count

| Severity | Meaning | Count |
|---|---|---|
| blocker | a workflow cannot be completed, or data ends up wrong | 2 |
| major | the user gets lost or needs a workaround | 18 |
| minor | inconsistent or cosmetic | 23 |
| proposal | an improvement beyond core | 2 |
| **total** | | **45** |

Jan's nine findings are all confirmed: UX-01 to UX-06 (his 1 to 6), UX-30 (7), UX-10 (8),
UX-35 (9). Two need a correction of detail: global templates *can* now be created in the
GUI, under Administration → Reports (Build G), only not from a project (UX-04); and the
"Project" field Jan had to fill in on a global template is the project the *preview* takes
its data from, not where the template lives (UX-05).

Each finding: the page and steps, where it occurs, the screenshot, the core page that does
it right, the cause, a fix with its size (S under a day, M a few days, L a week or more),
and the system test that would have caught it.

---

## 1. Report templates in a project

### UX-01 · major · No way back from a template to the list (Jan 1)
- **Steps.** Manager: Settings → Reports and dashboards → a template name. The page shows
  the report with Edit, Send, Share links, Download. Nothing leads back to the list; the
  browser's Back button is the only way, and after a Create or a Save not even that.
- **Where.** Chromium and Firefox, 1366 and 400 px.
- **Screenshot.** `ux-2026-12-16/D05-chromium-1366.png`, `D05-firefox-1366.png`.
- **Core.** Administration → Roles → a role: `title [l(:label_role_plural), roles_path], @role.name`
  (`app/views/roles/edit.html.erb:1`) gives "Roles » Manager" with the first part a link;
  Forums → a message: "Board » New message" (`app/views/boards/show.html.erb:17`).
- **Cause.** `app/views/reporter_dashboards/templates/show.html.erb:93` is a bare
  `<h2><%= @template.name %></h2>`; the contextual links at `:19` have no list link.
- **Fix (S).** Core's `title` helper on show, edit, new and preview:
  `title [l(:label_reporter_template_plural), project_reporter_templates_path(@project)], @template.name`.
  Same on the schedule pages (UX-53).
- **Test.** System: open a template, assert `#content h2 a[href$="/reporter/templates"]`
  and follow it.

### UX-02 · major · No menu item marked current, no breadcrumb, no page name in the browser title (Jan 2)
- **Steps.** Any template, schedule or sent-mail page in a project: no item of the project
  menu is highlighted (the pages belong to Settings, which is not marked); the browser tab
  reads "Harbour survey 2026 - Redmine" on every one of them, so several open tabs cannot
  be told apart.
- **Where.** Both browsers, both widths. Recorded per step as `currentMenu: []` and
  `title` in `walk-records.json` (D01 to D20, H01 to H03, G01).
- **Screenshot.** `D01-chromium-1366.png`, `D05-chromium-1366.png`.
- **Core.** `RepositoriesController` declares `menu_item :settings, only: [...]`
  (`app/controllers/repositories_controller.rb:28`), `IssueCategoriesController` declares
  `menu_item :settings` (`issue_categories_controller.rb:23`), so a page reached from a
  settings tab keeps Settings marked. The plugin's own settings-tab controller already does
  it (`app/controllers/reporter_dashboards/settings_tab_controller.rb:33`).
- **Cause.** No `menu_item` in `app/controllers/reporter_dashboards/templates_controller.rb:45-54`,
  `schedules_controller.rb:53`, `mail_controller.rb:48`; no `html_title` in
  `templates/index.html.erb`, `show.html.erb`, `new.html.erb`, `edit.html.erb`,
  `schedules/*.html.erb`, `mail/*.html.erb` (share links do set one).
- **Fix (S).** `menu_item :settings` in the three controllers; the `title` helper of UX-01
  sets the browser title as well.
- **Test.** System, per page: `assert_selector '#main-menu a.settings.selected'` and
  `assert_title(/Report templates/)`.

### UX-03 · minor · Name and description centred in the template list (Jan 3)
- **Steps.** Settings → Reports and dashboards, or the template list. Name and description
  sit in the middle of their columns; in core lists they start at the left.
- **Where.** Both browsers, both widths (`firstListCellAlign: center` at D01 and C03; the
  record of C01 measured a list on one of core's hidden settings tabs, but its screenshot
  shows the template names centred too).
- **Screenshot.** `D01-chromium-1366.png`, `C01-chromium-1366.png`.
- **Core.** `table.list td.name, td.description {text-align: start}`
  (`app/assets/stylesheets/application.css:565`), used by every core list.
- **Cause.** `app/views/reporter_dashboards/templates/_list.html.erb:24` and `:40` are
  plain `<td>` without `class="name"` / `class="description"`. The same partial feeds the
  settings tab, so both pages show it. Same on the refusal table of UX-16.
- **Fix (S).** Add the two classes.
- **Test.** System: computed `text-align` of `td.name` is `start`.

### UX-04 · major · Global or project is fixed at creation, and a template cannot move (Jan 4)
- **Steps.** New report template in a project: no choice "for all projects". Edit: no field
  for the project, so a template cannot be made global or moved to another project. A
  global template can be created only in Administration → Reports → New report template,
  which nothing in a project points to (Jan's "only through the rake import" is no longer
  true since Build G, but the way in is hidden).
- **Where.** Both browsers, both widths.
- **Screenshot.** `D02-chromium-1366.png` (new, no project choice), `E02-chromium-1366.png`
  (the separate global form).
- **Core.** Issues → Save query: "For all projects" check box beside the visibility
  (`app/views/queries/_form.html.erb:34-35`), for an administrator; on edit a project query
  can still be made global (only a query that is already global keeps the box disabled).
- **Cause.** `templates_controller.rb:95` sets `@template.project_id = @project.id`
  unconditionally, and `template_authoring.rb:68` does not permit `project_id`;
  `admin_overview_controller.rb` `create_template` forces `project_id = nil`.
- **Fix (M).** One form, as core's query form: "For all projects" for an administrator, and
  a project select on edit for whoever may author in the target project, checked in the
  controller. Drop the second editor in Administration or let it link to the same form.
- **Test.** System: as admin, create a template in a project with "For all projects",
  assert it is listed in another project with the Global marker; edit it and move it to
  `fleet`; as manager, assert the box is absent.

### UX-05 · major · The "Project" field under a global template is the preview project (Jan 5)
- **Steps.** Administration → Reports → a global template. Between Preview and Cancel is a
  field labelled "Project" with the first project preselected. It reads as "this template
  belongs to project X". Save keeps the template global; Preview without a project fails
  with "Project cannot be blank". The same global template opened from inside a project
  (as administrator) has no such field and nothing on the page says it is global.
- **Where.** Both browsers, both widths.
- **Screenshot.** `E04-chromium-1366.png`, `E04-firefox-1366.png`, `E05-chromium-1366.png`
  (still Global after saving with a project chosen), `D16-chromium-1366.png` (from a
  project: no Global marker).
- **Core.** No equivalent; the nearest is the query form, whose project scope is a
  labelled field in the form, not a control among the buttons.
- **Cause.** `app/views/reporter_dashboards/templates/_editor.html.erb:52-57` draws
  `label_tag 'preview_project_id', l(:field_project)`;
  `admin_overview_controller.rb:139` turns its absence into a "Project cannot be blank"
  error on the template.
- **Fix (S).** Label it "Preview with data from" and move it onto the preview's own line;
  word the error as a preview error. Show "(Global)" in the heading of the project-side
  editor too.
- **Test.** System: the label of `#preview_project_id` is not `field_project`; after Save
  the template is listed as Global.

### UX-06 · major · No way to change several templates at once (Jan 6)
- **Steps.** Making ten templates visible to a role means opening ten editors. The list
  has no check boxes, no context menu and no bulk edit; neither has Administration →
  Reports.
- **Where.** Both browsers, both widths (`rowCheckboxes: 0` at D01).
- **Screenshot.** `D01-chromium-1366.png`, `E01-chromium-1366.png`.
- **Core.** Issues, Spent time, Administration → Projects and Users: check boxes, right-click
  context menu, bulk edit (`app/controllers/context_menus/{issues,time_entries,projects,users}_controller.rb`).
- **Cause.** `templates/_list.html.erb` and `admin_overview/_templates.html.erb` render a
  plain list; there is no context-menu route for templates.
- **Fix (M).** Check boxes and a context menu on both lists with Visible (and roles),
  Enabled, Delete, and for an administrator "Move to project / Make global". It also
  answers UX-35.
- **Test.** System: select two rows, right-click, set "to any users", assert both changed.

### UX-07 · blocker · A per-issue template cannot be produced from its own page
- **Steps.** Manager opens "Issue sheet" (one document per issue) from the list. The page
  answers 422: "This export was refused. this export asks for 70 documents and the limit is
  50; select fewer, or ask an administrator to raise the limit". There is nothing on the
  page to select fewer with: no query, no issue picker. There is no entry from an issue,
  from the issue list or from its context menu either. The only ways to get one issue's
  document are typing `?query_id=` into the address bar or mailing it with issue ids.
- **Where.** Both browsers, both widths.
- **Screenshot.** `D10-chromium-1366.png`, `D10-firefox-1366.png`.
- **Core.** Issues → select issues → right-click → PDF (and the issue page's "Also
  available in: PDF"). The old reporter plugin offered its templates there too.
- **Cause.** `templates_controller.rb:432-447` runs over `report_scope(@project)`
  (`template_authoring.rb:184-192`), which takes only `params[:query_id]`; `show.html.erb`
  has no control that sets it (`:64` only forwards it), and no hook adds the report to the
  issue page or the issue context menu.
- **Fix (M).** A query select and an issue-id field on the show page (the schedule form
  already has the query select to copy), plus "Report" entries on the issue page and in
  the issue-list context menu that open the template with the selected ids.
- **Test.** System: open a per-issue template from issue #5's page, assert 200 and one
  document; from the issue list select three issues, context menu → template, assert three.

### UX-08 · major · A report always covers the whole project; the reader cannot choose
- **Steps.** "Issue list" or "Harbour charts" from the list: always every issue of the
  project the reader can see ("70 issues in scope"). No saved query, no filter, no period.
- **Where.** Both browsers, both widths.
- **Screenshot.** `D05-chromium-1366.png`.
- **Core.** Every core report page carries its filters (Issues, Spent time → Report, the
  Gantt and Calendar take the issue query).
- **Cause.** As UX-07: `query_id` is read but never offered.
- **Fix (S).** The same query select as UX-07, above the report, kept in the PDF link
  (which already forwards `query_id`).
- **Test.** System: choose a saved query, assert the count line changes and the PDF link
  carries the id.

### UX-09 · major · No version history and no rollback
- **Steps.** Edit a template, save, edit again: there is no history, no diff, no restore.
  The versions are stored (`reporter_dashboards_template_versions`) but nothing shows them.
- **Where.** Both browsers.
- **Screenshot.** `D06-chromium-1366.png` (the edit page: Export is the only action).
- **Core.** Wiki → History: list, diff, "Rollback to this version".
- **Cause.** `app/models/redmine_reporter_dashboards/template.rb:72` declares
  `has_many :versions`; `config/routes.rb` and `app/views/reporter_dashboards/templates/`
  have no history route or view.
- **Fix (M).** A History link on the edit page with core's wiki history layout, a diff and
  a restore that creates a new version.
- **Test.** System: save twice, open History, restore the first version, assert the
  content.

### UX-10 · major · GUI import: one template, this project, private; bundles refused (Jan 8)
- **Steps.** Template list → Import a report template. A file exported from this plugin
  lands in the editor as a new private template with the same name as the original. A
  bundle of two templates is refused. No way to import into another project or as global.
  The refusal sends the administrator to rake tasks that do not exist (UX-39).
- **Where.** Both browsers, both widths.
- **Screenshot.** `D12-chromium-1366.png`, `D13-chromium-1366.png`.
- **Core.** Issues → Import: a file of many rows, an options step (target project,
  mapping), a preview, then the result with per-row errors.
- **Cause.** `templates_controller.rb:185-235`: `parsed.entries.length > 1` is refused,
  `project_id` is the current project (`:221`), visibility is forced private.
- **Fix (M).** Accept bundles in the GUI with the plan/apply steps the rake task already
  has (`Reporting::BundleImport#plan`), a target choice (this project, global for an
  administrator) and the conflict policy; show the plan before writing.
- **Test.** System: upload a two-template bundle, see the plan, apply, assert two rows.

### UX-11 · minor · Two templates in one project may have the same name
- **Steps.** After importing an export of "Issue list", the project has two "Issue list"s;
  the schedule form then offers "Issue list" twice and nothing tells them apart.
- **Where.** Both browsers.
- **Screenshot.** `H02-chromium-1366.png`, `D12-chromium-1366.png`.
- **Core.** Saved queries, versions, issue categories: name unique per project.
- **Cause.** `template.rb:166` validates presence and length only; the GUI import keeps the
  name (the rake import renames or skips on conflict, the GUI does not).
- **Fix (S).** Uniqueness of name per project (scoped to `project_id`), and the GUI import
  appending " (2)" as the rake `rename` policy does.
- **Test.** Unit plus system: importing the same file twice gives two different names.

### UX-12 · minor · The edit heading loses the name after a failed save
- **Steps.** Edit, clear the name, Save: the heading becomes "Report template:".
- **Where.** Both browsers.
- **Screenshot.** `D08-chromium-1366.png`.
- **Core.** The issue form keeps the subject of the stored record in the heading.
- **Cause.** `templates/edit.html.erb:15` uses `@template.name`; the admin edit already
  uses `name_was` (`admin_overview/edit_template.html.erb`).
- **Fix (S).** `@template.name_was.presence || @template.name`.
- **Test.** System: as described, assert the heading keeps the old name.

### UX-13 · minor · "Global" and "Disabled" markers are unstyled text
- **Steps.** In the list, "Open work by status Global" reads as part of the name.
- **Where.** Both browsers.
- **Screenshot.** `D01-chromium-1366.png`.
- **Core.** `span.badge` with `badge-private` (`application.css:2161`) or
  `badge-status-closed` (`:2178`) on issues and projects.
- **Cause.** `templates/_list.html.erb:29` and `:37` use `span.tag`, which core does not
  style.
- **Fix (S).** `span.badge` with core's classes.
- **Test.** System: `assert_selector 'td.name span.badge', text: 'Global'`.

### UX-14 · minor · The template reference lists objects this installation does not have
- **Steps.** The "Template reference" sidebar of the editor lists `ticket`, `message`,
  `contact` (helpdesk and contacts plugins, not installed here) and shows `list` and
  `issues` twice.
- **Where.** Both browsers.
- **Screenshot.** `D08-chromium-1366.png` (right column).
- **Core.** n/a (core's wiki help lists only what applies).
- **Cause.** `lib/redmine_reporter_dashboards/liquid/drop_reference.rb:600` returns every
  section regardless of installed plugins; the `ticket` section is declared at `:467`.
- **Fix (S).** Hide sections whose source plugin is absent; give the repeated groups
  distinct titles (where they are a variable versus a loop item).
- **Test.** System: without the helpdesk plugin, no `ticket` group in the sidebar.

### UX-15 · major · The chart starter labels closed issues as open, and opens with internal notes
- **Steps.** New template → "Report with charts" → Create. The middle chart is titled
  "Open issues by assignee" but counts every issue (14 per person, 70 in total, closed ones
  included). The body of every starter opens with a long comment written for this
  repository's developers ("WHAT YOU DO NOT WRITE, and could not get right by hand …
  one engine's 2011 browser").
- **Where.** Both browsers (it is the data).
- **Screenshot.** `D05-chromium-1366.png` (the chart), `D08-chromium-1366.png` (the comment).
- **Core.** n/a.
- **Cause.** `starters/chart-report.liquid:31` aggregates `group_by: assignee` without an
  open-status filter, `:60` titles it "Open issues by assignee"; the comment blocks at the
  top of `starters/*.liquid`.
- **Fix (S).** Filter on open status (or retitle "Issues by assignee"); replace the comment
  with two lines a template author needs.
- **Test.** Gallery verify (`rake reporter_dashboards:gallery:verify`) with a fixture that
  has closed issues, asserting the assignee total equals the open count.

### UX-16 · minor · The refusal and the linter panel read as a log, not as Redmine
- **Steps.** The refusal of UX-07 reads "This export was refused / this export asks for 70
  documents …" (lower-case, the same words twice); its fact table and the linter's "What to
  do about it" column are centred.
- **Where.** Both browsers.
- **Screenshot.** `D10-chromium-1366.png`, `D08-chromium-1366.png`.
- **Core.** `#errorExplanation` with a sentence per error, left-aligned.
- **Cause.** `config/locales/en.yml:194` plus the message built in
  `lib/redmine_reporter_dashboards/render/batch_guard.rb:169`; table cells without a
  `name`/`description` class (see UX-03).
- **Fix (S).** One sentence ("This report would make 70 documents; the limit is 50. Choose
  a query or fewer issues."), left-aligned text cells.
- **Test.** System: the refusal page text, and computed alignment.

### UX-17 · proposal · No "Copy" for a template
- **Steps.** To start a variant of a template one must export and import it (UX-10, UX-11).
- **Where.** Chromium and Firefox, both widths.
- **Core.** Roles, trackers, issues, projects have Copy (`app/views/roles/index.html.erb:27`).
- **Fix (S).** A Copy action: new form prefilled, name " (copy)", private.
- **Test.** System: Copy, Create, assert two templates.

---

## 2. Project dashboard

### UX-20 · major · The settings gear does nothing on a new dashboard
- **Steps.** Administrator opens Project dashboard of a project that has no saved tab yet
  and clicks the gear: nothing opens. After the first block is added, the same gear works.
- **Where.** Both browsers, both widths (`settingsBoxVisible: false` at A02).
- **Screenshot.** `A02-chromium-1366.png`.
- **Core.** A control is drawn only when it can do something (My page's options icons).
- **Cause.** `app/views/reporter_project_pages/show.html.erb:18` draws the gear whenever
  the user may manage tabs; the settings box it toggles is rendered only when
  `@tab.persisted?` (`:37`), and the toggle script returns when the box is absent
  (`assets/javascripts/redmine_reporter_dashboards.js:12-15`).
- **Fix (S).** Render the box for the unsaved default tab too (create on save), or hide the
  gear until the tab exists.
- **Test.** System: fresh project, click the gear, assert `#reporter-dashboard-settings`
  visible.

### UX-21 · major · At phone width the dashboard tabs vanish and the first row is squeezed to nothing
- **Steps.** Administrator or manager on a 400 px screen opens the dashboard: the tab bar
  ("Overview", "Add tab") has zero width and is invisible; the first block of the first
  row is squeezed to one word per line, its options form to one letter per line. Tabs
  cannot be switched or added on a phone. A reader (no Add/gear) is not affected.
- **Where.** Chromium and Firefox at 400 px (steps A04, A07, A09 and A12 failed in
  Chromium, A07 and A09 in Firefox).
- **Screenshot.** `A06-chromium-400.png`, `A04-chromium-400.png`, `A06-firefox-400.png`.
- **Core.** My page at 400 px: the Add select sits above full-width blocks.
- **Cause.** `show.html.erb:8` floats the contextual box (Add + gear), which core's
  responsive CSS makes full width; `.tabs` and the flex `.reporter-row`
  (`assets/stylesheets/redmine_reporter_dashboards.css:34-36`) each start a new block
  formatting context and are laid out *beside* the full-width float, at width 0.
- **Fix (S).** `clear: both` on `#content > .tabs` and `#reporter-project-page` in the
  plugin's stylesheet (or `min-width: 100%` at narrow widths).
- **Test.** System at 400 px: `#reporter-tab-add` visible, first `.mypage-box` width
  greater than 300 px.

### UX-22 · major · Report blocks are offered where the reports module is off
- **Steps.** North quay (dashboards module only): Add offers "Issue report" and "Spent time
  report". Added, its options offer only global templates; without a global template it
  is a box that can never be set up.
- **Where.** Both browsers.
- **Screenshot.** `A12-chromium-1366.png`, `A12b-chromium-1366.png`.
- **Core.** My page offers the Calendar or Documents block only where the module exists;
  project menus drop items of disabled modules.
- **Cause.** `app/helpers/reporter_project_pages_helper.rb:204-212` builds the select from
  `ProjectPage.block_options` with no module check.
- **Fix (S).** Leave the report blocks out of Add when `reporter_dashboards_reports` is not
  enabled (or say so in the block). Decide first whether a global template on a project
  without the module is wanted at all.
- **Test.** System: in a dashboards-only project, the Add select has no `report_by_*`
  option.

### UX-23 · minor · The core "Issues" block hides its query choice
- **Steps.** Add → Issues: the block says "No data to display". The query select is behind
  the hover-only options icon. A reader sees an empty yellow box only a manager can fix.
- **Where.** Both browsers.
- **Screenshot.** `A06-chromium-1366.png`, `A15-chromium-1366.png`.
- **Core.** My page → Issues: the query form is open until a query is chosen
  (`app/views/my/blocks/_issue_query_selection.html.erb`, no `display:none`).
- **Cause.** `app/views/reporter_project_pages/core_blocks/_issue_query_selection.html.erb:13`
  (`style="display:none;"`) and `:38` (`p.nodata`).
- **Fix (S).** Show the form open for a manager, as core does; hide the block from readers
  until configured.
- **Test.** System: add Issues, assert the query select is visible.

### UX-24 · minor · An empty dashboard does not say what to do, and has no heading
- **Steps.** New dashboard: a yellow "No data to display" and no page heading; the Add
  select is the only hint.
- **Where.** Both browsers, both widths.
- **Screenshot.** `A01-chromium-1366.png`.
- **Core.** My page has an h2 "My page"; core's nodata is for empty lists.
- **Cause.** `show.html.erb:52` (`p.nodata` for an empty tab), no `<h2>` in the view.
- **Fix (S).** An h2 with the tab or project name, and an empty state that names the Add
  select for a manager.
- **Test.** System: empty dashboard as manager shows the hint, as reader does not.

### UX-25 · minor · The same block has two names
- **Steps.** The block is "Issue report" / "Spent time report" on the project dashboard and
  "Report by issues" / "Report by spent time" in My page's Add select.
- **Where.** Both browsers.
- **Screenshot.** `A12-chromium-1366.png` (dashboard); the My page labels are in the walk
  record of step B01 (`blocksOffered` in `walk-records.json`).
- **Core.** Core labels My page blocks from a locale key.
- **Cause.** The dashboard uses `label_reporter_widget_report_by_issues`
  (`config/locales/en.yml:19-20`); core's My page registers a discovered block with
  `label: name.to_sym` (`lib/redmine/my_page.rb:97`) and translates it as
  `l("my.blocks.#{label}", default: [label, label.to_s.humanize])` (`:67`). The plugin
  defines neither key, so core falls back to humanising the partial name.
- **Fix (S).** Add `my.blocks.report_by_issues` and `my.blocks.report_by_spent_time` in
  every locale with the dashboard's wording.
- **Test.** System: My page Add select contains "Issue report".

### UX-26 · minor · The first dashboard tab keeps the language of whoever opened it first
- **Steps.** The administrator (English) opened the dashboard first; the Dutch manager sees
  the tab "Overview" amid a Dutch page.
- **Where.** Both browsers.
- **Screenshot.** `N01-chromium-1366.png`.
- **Core.** Core stores no translated text as data; a default name is translated at display.
- **Cause.** `app/controllers/reporter_project_pages_controller.rb:265` stores
  `l(:label_reporter_default_dashboard_tab)` as the title.
- **Fix (S).** Store an empty title for the default tab and display the translated label.
- **Test.** System: create as an English user, view as a Dutch one.

### UX-27 · proposal · Blocks move by arrow links with a page reload
- **Steps.** Each move is a PATCH and a full reload; My page uses drag and drop.
- **Where.** Chromium and Firefox, both widths.
- **Screenshot.** `A06-chromium-1366.png`.
- **Core.** My page: `$('.block-receiver').sortable({handle: '.sort-handle'})`
  (`app/views/my/page.html.erb:25-28`).
- **Fix (M).** The same sortable on the dashboard rows, keeping the arrow links as the
  keyboard way.

---

## 3. Project settings tab "Reports and dashboards"

### UX-30 · major · With only the dashboards module the tab is a name and a count (Jan 7)
- **Steps.** North quay (dashboards module only), Settings → "Reports and dashboards": the
  whole tab is "Dashboard tabs in this project: 0." No link, no action, and no reports.
- **Where.** Both browsers, both widths.
- **Screenshot.** `C02-chromium-1366.png`.
- **Core.** Every core settings tab manages something (Versions, Issue categories,
  Repositories: a list with New, Edit, Delete).
- **Cause.** `lib/redmine_reporter_dashboards/settings_tab.rb:49` shows the tab when any
  section is allowed; the dashboard section is only
  `app/views/projects/settings/_reporter_dashboards.html.erb:78`, a count.
- **Fix (S).** Either no tab when the reports module is off (the dashboard is managed on the
  dashboard), or a "Dashboard" section that lists the tabs with rename, reorder and delete
  and a link to the dashboard, with the tab label following the enabled modules
  ("Dashboards" alone).
- **Test.** System: dashboards-only project, assert no tab, or a tab whose content has a
  link to the dashboard.

### UX-31 · major · Reading a report means going to Settings
- **Steps.** The reader (view permission only) finds no report in the project menu. The
  templates are under a "Settings" menu item that appears for them, holding a single tab.
  Running a report is reading, which Redmine keeps out of Settings.
- **Where.** Both browsers, both widths.
- **Screenshot.** `C03-chromium-1366.png`.
- **Core.** Things you read are project-menu items (Issues, Roadmap, Documents); Settings
  holds configuration and is shown only to people who configure something.
- **Cause.** `lib/redmine_reporter_dashboards/permissions.rb:272` gives
  `view_reporter_dashboards_reports` `settings_tab: true`, which adds `projects: [:settings]`
  to a read permission; `init.rb` (the comment above `menu :project_menu`) records the
  curator decision of 2026-08-21 that moved templates and schedules under Settings.
- **Fix (M).** A decision for Jan, because it reverses that decision for readers: a
  "Reports" project-menu item listing the templates a user may run (show page and PDF),
  while authoring, schedules and mail stay in Settings.
- **Test.** System: as reader, `#main-menu a.reports` exists and `#main-menu a.settings`
  does not.

### UX-32 · minor · At phone width the Delete action of a template row is cut off
- **Steps.** Settings → Reports and dashboards at 400 px: Edit shows, Delete is outside the
  table and unreachable.
- **Where.** Chromium and Firefox at 400 px.
- **Screenshot.** `C01-chromium-400.png`.
- **Core.** Core lists at 400 px keep their action icons (icon-only).
- **Cause.** `templates/_list.html.erb:53-56` uses icon-plus-label links in `td.buttons`;
  the table is wider than the screen and the tab content clips it.
- **Fix (S).** Icon-only actions as core's lists (`icon-only`), or the context menu of UX-06.
- **Test.** System at 400 px: the delete link is in the viewport.

---

## 4. Administration

### UX-33 · minor · Render preflight does not look like an Administration page
- **Steps.** Administration → Render preflight: the project menu bar ("Projects, Activity,
  Issues …") is shown, no item of the Administration menu is marked, the browser title is
  "Redmine". Administration → Reports → edit a global template: browser title
  "Report template", not its name.
- **Where.** Both browsers.
- **Screenshot.** `E07-chromium-1366.png`, `E04-chromium-1366.png`.
- **Core.** Administration → Settings: `layout 'admin'`, `self.main_menu = false`,
  `menu_item`, and `html_title` per page.
- **Cause.** `app/controllers/reporter_preflight_controller.rb:33` sets the layout only;
  `app/views/reporter_preflight/show.html.erb:12` sets no title;
  `admin_overview/edit_template.html.erb:11` titles every template the same.
- **Fix (S).** `self.main_menu = false`, `menu_item :reporter_dashboards_preflight`, and
  the `title` helper.
- **Test.** System: `#admin-menu a.selected` text "Render preflight".

### UX-34 · minor · Administration → Reports: "New report template" beside the table
- **Steps.** The link floats next to the template table and pushes the table narrow; at
  400 px the table is clipped (author and counts out of view).
- **Where.** Both browsers, both widths.
- **Screenshot.** `E01-chromium-1366.png`, `E01-chromium-400.png`.
- **Core.** Contextual links above the heading, at the top right (Administration → Users).
- **Cause.** `app/views/reporter_dashboards/admin_overview/_templates.html.erb:9` puts the
  `.contextual` inside the tab content, after the filters.
- **Fix (S).** Move it to the page's top contextual.
- **Test.** System: `#content > .contextual a.icon-add` present.

### UX-36 · minor · The preflight's authoring table still has a "Base reporting plugin" column
- **Steps.** Render preflight → "Template authoring — who can run server-side code": a
  column for a plugin this install does not have and no longer supports; text centred.
- **Where.** Both browsers.
- **Screenshot.** `E07-chromium-1366.png`.
- **Cause.** `app/views/reporter_preflight/show.html.erb:43`, key
  `label_reporter_authoring_audit_base` (`en.yml:77`).
- **Fix (S).** Show the column only when the old tables are present.
- **Test.** System: preflight without `report_templates` has no such column.

---

## 5. Schedules

### UX-50 · major · A global template cannot be scheduled
- **Steps.** Settings → Reports and dashboards → New schedule: the template select lists
  the project's own templates only; "Open work by status" (global, visible to all) is
  missing.
- **Where.** Both browsers.
- **Screenshot.** `H02-chromium-1366.png` (`templatesOffered` in the record).
- **Core.** n/a; the dashboard block offers global templates (`A05-chromium-1366.png`), so the two disagree.
- **Cause.** `app/views/reporter_dashboards/schedules/_form.html.erb:14-19` and
  `schedules_controller.rb:263` both scope `where(project_id: @project.id)`.
- **Fix (S).** `where(project_id: [nil, @project.id])` in both places, as the query select
  below it already does (`schedules_controller.rb:288`).
- **Test.** System: the global template is offered and a schedule with it saves.

### UX-51 · minor · Time zone is a free-text field
- **Steps.** New schedule → Time zone: an empty text field ("for example Europe/Brussels").
- **Where.** Chromium and Firefox, both widths.
- **Screenshot.** `H02-chromium-1366.png`.
- **Core.** My account → Preferences: `time_zone_select` (`app/views/users/_preferences.html.erb:3`).
- **Cause.** `schedules/_form.html.erb:56`.
- **Fix (S).** `time_zone_select` with a blank for "server default".
- **Test.** System: the field is a select.

### UX-52 · minor · A new schedule is created switched off, and its page does not say why it will not run
- **Steps.** Create a schedule without ticking Enabled (unticked by default): the show page
  says "Next run -" and "Enabled No", nothing more.
- **Where.** Chromium and Firefox, both widths.
- **Screenshot.** `H02-chromium-1366.png`, `H03-chromium-1366.png`.
- **Core.** n/a.
- **Cause.** `schedules_controller.rb:79-82` (`enabled: false` on new).
- **Fix (S).** Either default on, or a flash after Create "This schedule is off; enable it
  to start sending", and "Next run: not scheduled (disabled)".
- **Test.** System: create without Enabled, assert the hint.

### UX-53 · minor · A schedule has no name of its own
- **Steps.** The schedule page heading is the template's name ("Issue list"), as is the
  list entry; two weekly schedules of one template look identical. No breadcrumb (UX-01).
- **Where.** Chromium and Firefox, both widths.
- **Screenshot.** `H03-chromium-1366.png`.
- **Core.** Every core record has a name or subject.
- **Cause.** `app/helpers/reporter_dashboards/schedules_helper.rb:21` derives the name from
  the template; `schedules/show.html.erb:20`.
- **Fix (S).** "Issue list, weekly to 1 recipient" as the derived name, or a name field.
- **Test.** System: two schedules of one template have different headings.

---

## 6. Mail and share links

Both flows work end to end and follow core: Send report by e-mail lands back on the report
with "The report was sent to 1 recipient(s).", the share link page shows the address once,
lists the links with their state and a Revoke per link, and the link opened without an
account downloads the PDF (`G01`, `F01` to `F04` in the records).

### UX-60 · minor · Issues to mail are typed as ids
- **Steps.** Send report by e-mail → "Issue IDs": a text field for comma-separated ids.
- **Where.** Chromium and Firefox, both widths.
- **Screenshot.** `G01-chromium-1366.png`.
- **Core.** Issue relations and the parent task use the issue autocompleter.
- **Cause.** `app/views/reporter_dashboards/mail/new.html.erb:82`.
- **Fix (S).** Core's issue autocompleter, or the query select of UX-07.
- **Test.** System: type a subject fragment, pick an issue.

---

## 7. Migration from reporter, export and import (rake)

Outputs in `ux-2026-12-16/rake/`, in the order an administrator runs them.

### UX-35 · major · Every migrated copy is private to the actor (Jan 9)
- **Steps.** `rake reporter_dashboards:migrate_from_reporter:run`: six templates created,
  all "to me only" for the administrator, the old widgets repointed to them. The output
  says so and tells the administrator to "Open each template, set Visible … and save";
  until then every other user's dashboard and My page block shows a settings form instead
  of the report.
- **Where.** Command line.
- **Output.** `rake/03-migrate-run.txt`, `rake/06-migrated-templates.txt` (visibility=0).
- **Core.** n/a; core's own data import keeps what the source says.
- **Cause.** `lib/redmine_reporter_dashboards/import/runner.rb:421` creates every copy
  `VISIBILITY_PRIVATE`; `import/import_report.rb:137-146` prints the advice.
- **Fix (S/M).** `RRD_VISIBILITY=public|private` (default private, as now), and the bulk
  visibility change of UX-06 so the advice becomes one action.
- **Test.** Unit on the runner with `RRD_VISIBILITY=public`; system on the bulk change.

### UX-37 · blocker · Importing a project bundle without RRD_PROJECT makes every template global, silently
- **Steps.** `export:bundle RRD_PROJECT=harbour`, then `import:plan RRD_FILE=…` and
  `import:run RRD_FILE=…` without `RRD_PROJECT`. Plan and run both print "7 imported", the plan ends
  "Plan complete.", the run "OK.", both exit 0. All seven are now global templates, listed in every project (Jan did this).
  Neither output names the target, the owner or the visibility.
- **Where.** Command line.
- **Output.** `rake/09-import-plan-no-project.txt`, `rake/10-import-run-no-project.txt`,
  `rake/16-templates-after-import.txt` (ids 25-31 `(global)`).
- **Core.** Issues → Import asks for the target project before anything is imported.
- **Cause.** `lib/redmine_reporter_dashboards/exchange_tasks.rb:30` with `find_project`
  returning `nil` for an absent variable (`:48-50`, documented as "templates with no
  project"); `reporting/bundle_report.rb:33-51` prints provenance and per-template status
  but no target line. The bundle does not record which project it came from.
- **Fix (S).** Refuse (exit 2) a bundle exported from a project unless `RRD_PROJECT` or an
  explicit `RRD_GLOBAL=1` is given; print "Target: project harbour / global", "Owner:" and
  "Visibility:" at the top of plan and run; write the source project into the bundle.
- **Test.** Unit on `ExchangeTasks.call` without `RRD_PROJECT` for a project bundle:
  `Refused`; plan output contains "Target:".

### UX-38 · major · `export:bundle` without RRD_PROJECT exports only the global templates
- **Steps.** `rake reporter_dashboards:export:bundle RRD_OUT=all.json`, read as "all": the
  file has 2 templates (the global ones) of 13. The task's description says RRD_PROJECT
  "limits it to one project", which promises the opposite.
- **Where.** Command line.
- **Output.** `rake/08-export-all.txt`; D13's refusal says "This file contains 2 report
  templates".
- **Cause.** `lib/tasks/reporter_dashboards.rake:98-104` with `find_project(nil)`
  selecting `project_id: nil`.
- **Fix (S).** `RRD_PROJECT=*` (or `RRD_ALL=1`) for every template, and a description and
  output line that say "global templates only" when that is what is written.
- **Test.** Unit: export without the variable prints "global templates only".

### UX-39 · major · The GUI refusal names rake tasks that do not exist
- **Steps.** Import a bundle in the GUI: "Use the rake tasks reporter_dashboards:exchange:plan
  and :apply to import a whole bundle." The tasks are `reporter_dashboards:import:plan` and
  `reporter_dashboards:import:run`.
- **Where.** Both browsers.
- **Screenshot.** `D13-chromium-1366.png`.
- **Cause.** `config/locales/en.yml:259` (`error_reporter_template_import_many`), and the
  same text in the other locales.
- **Fix (S).** Correct the task names in every locale (moot once UX-10 lands).
- **Test.** A locale test that every `reporter_dashboards:` task named in a locale exists
  in `rake -T`.

### UX-40 · minor · The rake tasks pick the owner silently
- **Steps.** `migrate_from_reporter:run` and `import:run` without `RRD_ACTOR` pick an
  active administrator. The migration then prints "private to you", in a command that has
  no "you"; `import:run` says nothing about the owner at all (see UX-37).
- **Output.** `rake/03-migrate-run.txt` (line 15), `rake/10-import-run-no-project.txt`.
- **Cause.** `import/runner.rb:243` (`resolve_actor`), reused by `exchange_tasks.rb`.
- **Fix (S).** Print "Owner: admin (Ada Admin)" and write "private to admin".
- **Test.** Unit on the report text.

### UX-41 · minor · The migration plan speaks the project's internal language
- **Steps.** `migrate_from_reporter:plan` headings read "(R-15 query 1)" to "(R-15 query 4)"
  and section 6 asks the administrator to grep the production log so "the keep/drop
  decision for those two features" rests on measurement: a question for this project, not
  for an administrator.
- **Output.** `rake/01-migrate-plan.txt`.
- **Cause.** The headings at `lib/redmine_reporter_dashboards/import/plan_report.rb:94`,
  `:106`, `:137`; the section 6 text at `lib/redmine_reporter_dashboards/import/survey.rb:274-282`.
- **Fix (S).** Plain headings; drop section 6's log question.
- **Test.** Unit: the plan output contains no "R-15".

### UX-42 · minor · The migration run does not repeat what needs rework
- **Steps.** The plan flags "#706 Legacy chart" as needing rework; the run says "Every
  template is imported and matches its source" and does not mention it.
- **Output.** `rake/01-migrate-plan.txt`, `rake/03-migrate-run.txt`.
- **Cause.** `import/import_report.rb:214`.
- **Fix (S).** List the templates with lint errors at the end of the run with their new ids.
- **Test.** Unit on the run report with a source that has a lint error.

### UX-43 · minor · lint_templates does not say where a template lives
- **Steps.** After imports there are three "Legacy chart (reporter)" templates; the lint
  output names them by id and name only.
- **Output.** `rake/18-lint-templates.txt`.
- **Cause.** `lib/redmine_reporter_dashboards/lint_report.rb:104` and the entry lines.
- **Fix (S).** Add the project identifier or "(global)" to each entry.
- **Test.** Unit on the lint report.

---

## 8. Words

### UX-44 · minor · Words left to check in other languages
- **Steps.** Dutch walk (N01 to N04): every plugin label on the dashboard, the settings tab,
  the template form and the schedule form is Dutch. Two remain: the stored tab title
  (UX-26) and "renderidentiteit" in the schedule form's query help, a faithful translation
  of the English "render identity", which is internal vocabulary in both languages.
- **Where.** Chromium and Firefox, both widths.
- **Screenshot.** `N02-chromium-1366.png`.
- **Cause.** `text_reporter_schedule_query_info`, `config/locales/en.yml:312` and
  `nl.yml:312` (and the other locales).
- **Fix (S).** "Leave empty to report on every issue of this project that the chosen
  user may see." / "Laat leeg om te rapporteren over alle issues van dit project die de
  gekozen gebruiker mag zien."
- **Test.** n/a (copy).

---

## Proposals for a modern experience within Redmine's own look

1. **One place to read reports.** A "Reports" project-menu item for everybody who may view
   them: the templates as a list with the PDF one click away, filtered by a saved query
   (UX-07, UX-08, UX-31). Authoring, schedules and mail stay under Settings.
2. **Reports where the issues are.** "Report" in the issue page's "Also available in" and in
   the issue-list context menu, with the templates the user may run.
3. **Core's list behaviour everywhere.** Check boxes, context menu, bulk visibility and
   move, sortable columns, on the project list and on Administration → Reports (UX-06).
4. **One template form.** The same form in a project and in Administration, with "For all
   projects" and a project select, as core's saved-query form (UX-04, UX-05).
5. **History on the edit page**, laid out like the wiki's (UX-09).
6. **GUI import with a plan step**, the same plan the rake task prints (UX-10, UX-37).
7. **Drag and drop on the dashboard**, as on My page, keeping the arrows for the keyboard
   (UX-27).

## Prioritised fix list

| # | Finding | Severity | Size | Why first |
|---|---|---|---|---|
| 1 | UX-37 import without RRD_PROJECT goes global silently | blocker | S | wrong data in production, already happened |
| 2 | UX-07 per-issue template unusable from its page | blocker | M | a whole template kind cannot be used |
| 3 | UX-21 dashboard collapses at phone width | major | S | one CSS rule |
| 4 | UX-02 / UX-01 menu item, breadcrumb, title | major | S | every template page, one pattern |
| 5 | UX-39 refusal names non-existent tasks | major | S | sends admins to a dead end |
| 6 | UX-38 export without RRD_PROJECT is globals only | major | S | silent partial export |
| 7 | UX-20 gear does nothing on a new dashboard | major | S | first thing a manager clicks |
| 8 | UX-50 global templates not schedulable | major | S | two-line scope change |
| 9 | UX-15 chart starter mislabels data | major | S | wrong numbers under a right title |
| 10 | UX-05 preview-project field label | major | S | Jan's confusion |
| 11 | UX-22 report blocks without the module | major | S | dead-end block |
| 12 | UX-30 dashboards-only settings tab | major | S | Jan's item 7 |
| 13 | UX-08 query select on the show page | major | S | shares work with #2 |
| 14 | UX-04 global/project choice and move | major | M | Jan's item 4 |
| 15 | UX-06 bulk change, context menu | major | M | also closes UX-35 |
| 16 | UX-35 migrated copies private | major | S/M | with #15 |
| 17 | UX-10 GUI bundle import | major | M | after #1 |
| 18 | UX-09 history and rollback | major | M | |
| 19 | UX-31 reports outside Settings | major | M | needs Jan's decision first |
| 20 | the minor findings, grouped: UX-03, -11, -12, -13, -14, -16, -23, -24, -25, -26, -32, -33, -34, -36, -40 to -44, -51, -52, -53, -60 | minor | S each | one sweep |
| 21 | UX-17 Copy, UX-27 drag and drop | proposal | S, M | |

## The system tests that would have caught these

Most findings are of three kinds a per-function test does not see, and one walk-style
system test per kind would have caught them:

- **"Can a person get back?"** For every page: the menu item marked current, an h2 link to
  the parent list, a browser title with the page name (UX-01, -02, -33, -53).
- **"Does every control do something for every role and module state?"** For every
  contextual link, gear and Add option: click it as manager and as reader, with each module
  combination, and assert a visible result (UX-20, -22, -23, -30).
- **"Does it work at 400 px?"** The same steps at phone width, asserting that the
  controls a step needs are in the viewport (UX-21, -32, -34).

`test/walkthrough/walk.mjs` walks all three today but only records; each of the "Test" lines above is the assertion that would turn a record into a
system test.

---

## Round 1, 2026-12-16

Branch `fix/ux-round1`, from `0d82bed`. The thirteen findings of rows 1 to 13 of the fix list,
plus one security item added to the round (schedule recipients). The findings above are
left as they were found; this section says what became of them.

### How it was checked again

- **Two installations**, same Redmine `7.0-stable-GEOxyz` `d69b485`, PostgreSQL 16, production
  mode, the data of `test/walkthrough/seed.rb`:
  - *standalone*: Redmine with this plugin only, at `a844ded`;
  - *combined*: the framework's `harness/redmine7/kit`, 44 plugins on their
    `redmine70-migration` heads with this plugin at `a844ded` in place of the kit's head
    (`round1/combined-plugins.tsv` lists every plugin and commit).
- **The round-1 walk**, `test/walkthrough/round1.mjs`: 19 steps (R01 to R18, R05b, R06b),
  the workflows the fixes changed or added, through the visible controls only, in Chromium
  and Firefox at 1366, 1024 and 400 px, on both installations. All 12 runs: no failed step,
  no JavaScript error, no page that scrolls sideways (`round1/records/*/summary.json`).
- **The audit's own walk** (`walk.mjs`) again on the standalone installation, Chromium and
  Firefox at 1366 and 400 px: the four 400 px failures of A04, A07, A09 and A12 are gone.
  One step now fails by design: A02 clicks the settings gear of a dashboard that was never
  written to, and that gear is no longer drawn (UX-20). Firefox still logs the cancelled
  font download of A06 (`NS_BINDING_ABORTED`, see above).
- **The rake walk** (`rake_walk.sh`) on the standalone installation: `round1/rake/`.
- Development mode could not be used for the walks: a code reload re-runs `init.rb`, which
  then fails with `superclass mismatch for class RedmineReporterDashboardsLoader` and leaves
  the plugin's patches unapplied. Measured on `0d82bed` as well, so it is not from this
  round; it is listed under "Found on the way".

### The thirteen, and the fourteenth

| # | Finding | Result | Commit | After |
|---|---|---|---|---|
| 1 | UX-37 import without RRD_PROJECT goes global | fixed: `import:plan`/`import:run` refuse (exit 2) without `RRD_PROJECT` or `RRD_GLOBAL=1`, and open with Target, Owner and Visibility | `UX-37: a bundle import names its target…` | `round1/rake/09-import-plan-no-project.txt`, `10-…`, `12-import-run-fleet.txt` |
| 2 | UX-07 per-issue template unusable from its page | fixed: query select and issue-ID field on the report page; "Reports" in the issue page's sidebar and in the issue list's context menu | `UX-07, UX-08: a report covers the issues the reader chooses` | `R01-standalone-chromium-1366.png` (form above the refusal), `R02-…` (two issues, two documents), `R05-…`, `R05b-standalone-firefox-400.png`, `R06-combined-firefox-1366.png`, `R06b-…` |
| 3 | UX-21 dashboard collapses at phone width | fixed | `UX-21: the dashboard keeps its tabs…` | `R13-standalone-chromium-400.png`, `R13-combined-firefox-400.png` |
| 4 | UX-01 / UX-02 way back, menu item, title | fixed on every template, schedule, mail and share-link page | `UX-01, UX-02: every template, schedule, mail and share page has a way back` | `R04-standalone-chromium-1366.png`, `R16-standalone-chromium-1024.png` |
| 5 | UX-39 refusal names tasks that do not exist | fixed in all twelve locales and the admin guide | `UX-39: the import refusal and the admin guide name rake tasks that exist` | `D13-walk-standalone-chromium-1366.png` |
| 6 | UX-38 export without RRD_PROJECT is globals only | fixed: says "global templates only"; `RRD_ALL=1` writes every template | `UX-38: export:bundle says what it wrote…` | `round1/rake/08-export-all.txt` |
| 7 | UX-20 gear does nothing on a new dashboard | fixed: the gear is drawn only when its settings box is (My page's rule) | `UX-20: the settings gear is drawn only when it opens the settings` | `R10-standalone-chromium-1366.png` (no gear, nothing saved yet) |
| 8 | UX-50 global template not schedulable | fixed, and marked "(Global)" in the picker | `UX-50: a global template can be scheduled` | `R08-standalone-chromium-1366.png`, `R09-combined-firefox-1366.png` |
| 9 | UX-15 chart starter mislabels data | fixed (`state: open`); every starter opens with two lines for the author; thumbnails redrawn | `UX-15: the chart starter counts what its titles say…` | `assets/images/starters/chart-report.png` |
| 10 | UX-05 preview-project field | fixed: "Preview with data from", on its own line; the error names the preview; "(Global)" in the heading on the project side | `UX-05: the preview project of a global template says what it is` | `R14-standalone-firefox-1366.png`, `R15-combined-chromium-1366.png` |
| 11 | UX-22 report blocks without the module | fixed: not offered, and refused when posted by hand; a block placed earlier stays | `UX-22: report blocks are not offered where the reports module is off` | `R10-standalone-chromium-1366.png` |
| 12 | UX-30 dashboards-only settings tab | fixed: no tab where the reports module is off (see the open point below) | `UX-30: no settings tab where the reports module is off` | `R11-combined-firefox-1366.png` |
| 13 | UX-08 the reader cannot choose a saved query | fixed with #2 | see #2 | `R03-standalone-firefox-1366.png` |
| 14 | schedule recipients | fixed: only members who may view reports are offered and stored; checked again at send time, skipped recipients counted in the run row, and the schedule page says how many will be skipped | `Schedule recipients must be allowed to view reports, checked again at delivery` | `R08-standalone-chromium-1366.png` (recipients) |

In Dutch the new labels and the issue-page section read as the rest of the page
(`R17-combined-chromium-1366.png`, `R18-standalone-firefox-1366.png`).

### Still open after round 1

- **UX-30 leaves one role at an empty Settings page.** A role that holds only
  `manage_reporter_project_tabs` in a project with the dashboards module alone still gets the
  Settings menu item (the permission is mapped to the settings tab), and Settings then shows
  core's "No data". Either that permission stops opening Settings, or the tab stays for it;
  both change who sees what, so it is left for a decision.
- **Stored recipients who lost the permission are dropped on the next save of the schedule**,
  as the schedule page warns; the edit form itself does not say so.
- **The skipped-recipients note in the run row is English**, as the run row's other messages are.

### Found on the way, not part of this round

- Development mode: any code reload makes `init.rb` fail with `superclass mismatch for class
  RedmineReporterDashboardsLoader` (it is a top-level class while `Redmine::Hook::Listener` is
  reloaded), the plugin's patches are then missing and its pages answer 500. Reproduced on
  `0d82bed`.
- `test_without_redmine_checklists_there_are_no_checklists` fails on MySQL on `0d82bed` and on
  this branch: MySQL inlines the values, so the INSERT that creates the test's own template
  contains the word it greps for.
- The ad-hoc mail form's "Issue IDs" narrows a spent-time template by time-entry id; the
  report page now refuses an issue list for a spent-time template instead.
- `script/gates/zero_reporter.sh` fails on `0d82bed` already, on a comment in
  `reporter_project_pages_controller.rb`; `.codex/check_ruby_floor.sh` fails on files this
  round does not touch.

## Round 2, 2026-12-17

Branch `fix/ux-round2`, from `redmine70-migration` `786f952`. The five larger findings
(UX-04, UX-06, UX-09, UX-10, UX-35), the minor findings, UX-17 (Copy), and what round 1 left
open. The findings above are left as they were found; this section says what became of them.
The choices this round had to make are in `docs/DECISIONS-2026-12-17.md`.

### How it was checked again

- **Two installations**, same Redmine `7.0-stable-GEOxyz` `d69b485`, PostgreSQL 16,
  development mode (round 1's reload failure is fixed, see below), the data of
  `test/walkthrough/seed.rb`:
  - *standalone*: Redmine with this plugin only, at `5c12d28`;
  - *combined*: the framework's `harness/redmine7/kit`, 44 plugins on their
    `redmine70-migration` heads with this plugin at `5c12d28` in place of the kit's head
    (`round2/combined-plugins.tsv` lists every plugin and commit). Round 1's walk and the
    audit's walk ran there on `61a5707`, which differs from `5c12d28` only in the template
    list's `autoscroll` box and documentation.
- **The round-2 walk**, `test/walkthrough/round2.mjs`: 22 scenarios (S01 to S18, N01 to N04),
  36 steps, through the visible controls only, as administrator, manager, reader, a member
  without the permission, a non-member and a Dutch user; Chromium and Firefox at 1366, 1024
  and 400 px, on both installations. No JavaScript error and no page that scrolls sideways in
  any run (`round2/records/standalone/summary.json`, `round2/records/combined/summary.json`). One step fails at 400 px in both browsers, S02,
  in core's own context menu (see "Found on the way").
- **Round 1's walk** (`round1.mjs`) on both installations, all six browser and width pairs:
  20 of 20 steps, no JavaScript error, no sideways scroll.
- **The audit's own walk** (`walk.mjs`) on both installations: as after round 1, only A02
  fails, by design (UX-20), and Firefox logs the cancelled font download of A06.
- **The rake walk** (`rake_walk.sh`) on the standalone installation.

### The findings of this round

| Finding | Result | Commit | After |
|---|---|---|---|
| UX-04 global or project fixed at creation; no move | fixed: an administrator ticks "For all projects" on the form; a project template has a Project select (projects where the user may create templates); a move is refused while a schedule, share link or dashboard block in another project uses the template | `UX-04: a template can be made global and moved, from one form` | `S04-standalone-chromium-1366.png`, `S04a-…`, `S04a-combined-chromium-1366.png`, `S11-standalone-chromium-1366.png`, `S11a-…` |
| UX-06 no bulk change | fixed: core's check boxes and right-click menu on Report templates and Administration → Reports (Enabled, Visible, Project, Copy, Delete), and core's bulk edit form for "to these roles" | `UX-06: templates are changed in bulk, with core's check boxes and right-click menu` | `S02a-standalone-chromium-1366.png`, `S02a-combined-firefox-1366.png`, `S03-combined-chromium-1024.png`, `S03a-standalone-firefox-400.png`, `S12-standalone-chromium-1366.png`, `S12a-combined-firefox-1366.png` |
| UX-35 every migrated copy private | fixed: `RRD_VISIBILITY=public` on `migrate:run`; private stays the default, and the run says so with bulk advice | `UX-35, UX-40: the migration run may create public copies, and names their owner` | rake walk |
| UX-40 the owner picked silently | fixed: the run opens with "Owner" and names that user in the visibility lines | same | rake walk |
| UX-10 GUI import of one template only | fixed: upload, then the plan (target, conflict policy, what each template will become, lint), then Import; global target for administrators | `UX-10: the GUI imports bundles, with the rake task's plan step` | `S07-standalone-chromium-1366.png`, `S07a-…`, `S07b-…`, `S07a-combined-firefox-1366.png`, `N03-combined-firefox-1366.png` |
| UX-09 no history, no rollback | fixed: History (versions with author and date), a word diff between any two, Restore as a new version | `UX-09: a template has a history, a diff and a restore` | `S05-standalone-chromium-1366.png`, `S05a-…`, `S05b-…`, `S05b-combined-firefox-1366.png`, `S13a-standalone-chromium-1366.png` |
| UX-17 no Copy | done: Copy on the edit page, the list and the bulk menu; opens New with the body and "(copy)" | `UX-17: a template can be copied` | `S06a-standalone-chromium-1366.png` |
| UX-03 names centred | fixed: core's `name`/`description` cells | `UX-03, UX-13, UX-16, UX-32: …` | `S01-standalone-chromium-1366.png` |
| UX-11 duplicate names | partly: the GUI import skips or renames to "Name (2)" by default; no uniqueness rule (open, see below) | `UX-10: …` | `S07a-standalone-chromium-1366.png` |
| UX-12 heading after a failed save | fixed in round 1, now held by a test | `UX-14, UX-12: …` | test only |
| UX-13 unstyled markers | fixed: core badges | `UX-03, UX-13, …` | `S01-standalone-chromium-1366.png` |
| UX-14 reference lists absent objects | fixed in the editor's sidebar; the generated reference keeps every section | `UX-14, UX-12: …` | tests (`lint_panel`, sidebar sections) |
| UX-16 refusals read as a log | fixed | `UX-03, UX-13, UX-16, UX-32: …` | tests |
| UX-32 Delete cut off at phone width | fixed: icon-only row actions, and the table scrolls inside core's `autoscroll` box | `UX-03, …` and `UX-32: the template list scrolls in its box…` | `S01-standalone-chromium-400.png`, `S01-combined-firefox-400.png` |
| UX-23 Issues block hides its query | fixed: open form for a manager, nothing for a reader | `UX-23, UX-24, UX-25, UX-26: …` | `S09-standalone-chromium-1366.png`, `S09a-…`, `S09-combined-chromium-1366.png` |
| UX-24 empty dashboard | fixed: heading, and a hint to use the Add list | same | `S09-standalone-chromium-1366.png`, `S16a-…` |
| UX-25 one block, two names | fixed: My page uses the dashboard's names | same | `S15-standalone-chromium-1366.png` |
| UX-26 first tab in someone's language | fixed: the default tab name is shown in the reader's language | same | `N01-standalone-chromium-1366.png`, `N01-combined-firefox-1366.png` |
| UX-33 preflight not an Administration page | fixed: no project menu, its Administration item marked, a page title | `UX-33, UX-34, UX-36: …` | `S14-standalone-chromium-1366.png` |
| UX-34 "New report template" beside the table | fixed: contextual link at the top right | same | `S12-standalone-chromium-1366.png` |
| UX-36 "Base reporting plugin" column | fixed: shown only while a role holds that permission | same | `S14-standalone-chromium-1366.png` |
| UX-41 plan in internal language | fixed: no risk ids, no grep question | `UX-41, UX-42, UX-43: …` | rake walk |
| UX-42 run does not repeat rework | fixed: "Needs rework" with the new ids | same | rake walk |
| UX-43 lint without location | fixed: `#id name (project)` or `(global)` | same | rake walk |
| UX-44 words in other languages | fixed: "render identity" gone from the query help in all locales | `UX-44, UX-51, …` | `N04-standalone-chromium-1366.png` |
| UX-51 time zone free text | fixed: core's zone select | `UX-44, UX-51, UX-52, UX-53, UX-60: …` | `S08-standalone-chromium-1366.png`, `N04-…` |
| UX-52 created off, silently | fixed: a warning after save, "none: switched off" as next run | same | `S08a-standalone-chromium-1366.png` |
| UX-53 no schedule name | fixed with a derived heading (template, rhythm, first day) | same | `S08a-standalone-chromium-1366.png` |
| UX-60 issue ids typed | fixed: core's issue autocomplete | same | `S10-standalone-chromium-1366.png` |

Round 1's leftovers:

| Leftover | Result | Commit |
|---|---|---|
| development-mode reload (`superclass mismatch`) | fixed: the boot listener lives in the plugin's `lib/` and reloads with it; two reloads, no error, the issue sidebar hook still present | `Development mode: the boot listener reloads with the plugin's lib` |
| `zero_reporter` red on a comment | fixed: the comment reworded, gate unchanged | `zero_reporter gate: …` |
| checklists test red on MySQL | fixed: it matches statements that use the table | `The checklists test looks for the table, not the word` |
| schedule edit form silent about dropped recipients | fixed: the form lists who a save drops | `Schedules: the edit form says which stored recipients a save drops; …` |
| run-row note in English | fixed: translated when shown | same |

### Still open after round 2

The questions for Jan are in `docs/DECISIONS-2026-12-17.md`, "Open, for Jan": unique names
(UX-11), My-page blocks and a move, three older unescaped flashes, the author of an import
overwrite in History, and the unbounded Project menu in the administrator's bulk menu. Not in
this round by the brief: the rest of UX-30, UX-31, UX-27, and the proposals.

### Found on the way, not part of this round

- **Core's context menu at 400 px.** A submenu opens to the left of the screen edge when the
  menu sits on the right half (`reverse-x`), so at 400 px "Visible → to any users" cannot be
  clicked (S02, both browsers). Core's own issue list does the same, measured with the same
  probe (`round2/core-issue-menu-firefox-400.png`). The bulk Edit form works at 400 px (S03).
- **The Overview tab of a dashboard that was never saved disappears** when its first real tab
  is added, because the default tab is only drawn while nothing is stored. The walk adds a
  block to the default tab first (S09).
- The walk's own check that S09's form is open used the wrong selector; the screenshot shows
  it open.
- On the combined installation in development mode, the first request after a file of any
  plugin changes can answer 500 from `redmine_agile`'s reload (`uninitialized constant
  RedmineAgile::Charts::AgileChart`); the next request is served. The walks ran after a restart.

## Round 3, 2026-12-17

Branch `fix/ux-round3` from `redmine70-migration` `0e8baf8`. Jan's decisions are in
`docs/DECISIONS-2026-12-17.md` ("Round 3"). Walk: `test/walkthrough/round3.mjs` with
`round3_seed.rb`, every scenario through the visible controls (core's scroll arrows at 1024 px,
the menu flyout at 400 px, the avatar menu for My account). Chromium and Firefox at 1366, 1024
and 400 px on both installations; the base walked at 1366 and 400 px for the before pictures.

**Installations.** Both on Redmine `7.0-stable-GEOxyz` `d69b485`, PostgreSQL 16, development
mode, synthetic data (`seed.rb`, `round3_seed.rb`).

- Standalone: this plugin alone, at `d57f420e`.
- Combined: the 44 plugins of `harness/redmine7/kit/plugins.txt` on their `redmine70-migration`
  heads: redmine_view_issue_description 0b8a56b, redmine_extended_api 074518e, redmine_project_workflows 25970ff, redmine_reporter_dashboards d57f420e (this branch), view_customize bcdc8a8, redmine_itil_priority dbd8cce, redmine_description_macros 53073ec, redmine_subtask ae1c8cf, redmine_custom_workflows 36e2e03, issue_recurring 451a597, redmine_more_previews b1f483c, redmine_issue_templates 25dd6ca, redmine_context_menu_actions 817fbf2, redmine_issue_field_visibility 547c87b, redmine_wiki_extensions 043c05e, redmine_parent_child_filters 65c14fa, redmine_mail_digest 68fc6f0, redmine_issue_todo_lists2 024a6e1, redmine_depending_custom_fields fd60b6f, redmine_ai_summary 42aae33, bless_this_redmine_sso 42e91dc, redmine_paste_as_wiki_tables f3c6696, redmine_user_specific_theme ea5cdad, custom_field_sql 73ae2cb, redmine_ldap_sync dba80bc, calendar_events_daily 3cb3f79, redmine_drawio 9e49a33, redmine_stealth 9e8592d, redmine_tint_issues abfc73c, computed_custom_field cd17f20, that_attachments_limit 5d023c9, redmine_impersonate 9764f52, redmine_editauthor 7f65fc4, redmine_issue_view_columns 5c640fd, redmine_inline_edit_issues 7c6de26, redmine_mermaid_macro 1ca5e0f, redmine_contacts 90eb9b4, redmine_contacts_helpdesk 98aa251, redmineup_tags f0eec56, redmine_people 02a6a31, redmine_zenedit 08f5868, redmine_checklists 4c73c8d, redmine_agile 62b4397, redmine_ai_triage 1ca8ffd.
- Base (before): this plugin alone at `0e8baf8`.

`e41cbcbc` (after the walk) changes one refusal sentence that no scenario reaches, and the walk
script itself.

| Step | Role, start | Expected | Standalone | Combined | Base (before) |
|---|---|---|---|---|---|
| U01 | Tab manager, Projects » Harbour | no Settings in the project menu | no Settings, 6 of 6 | 6 of 6 | Settings shown |
| U02, U03 | Tab manager, Project dashboard » Add tab | tab saved and selected | 6 of 6 | 6 of 6 | same |
| U04 | Manager, Settings » Reports and dashboards | templates, schedules, dashboard-tabs line | 6 of 6 | 6 of 6 | same |
| U05 | Reader, same | templates, as before | 6 of 6 | 6 of 6 | same |
| P01, P02 | Admin, Administration » Plugins » Configure | pinned entry listed "Yes (sha384)", URL without hash in the warning, kept after reload | 6 of 6 | 6 of 6 | URL dropped as "not a bare hostname", collapse warning |
| P03 | Manager, New report template with the pinned chart.js 4.4.1 | the report runs it ("Chart.js 4.4.1"), no CDN warning | 6 of 6 | 6 of 6 | refused by the policy |
| P04 | Manager, template with chart.js 4.4.0 (not pinned) | refused naming the URL; CDN warning points to the setting | 6 of 6 | 6 of 6 | refused, old warning text |
| P05, P06 | Admin pins a wrong hash; Manager opens P03's template | "does not match the hash it must have", nothing drawn | 6 of 6 | 6 of 6 | n/a |
| Q01 | Manager, New report template » One document per issue, issue 1 | QR code under the issue | 6 of 6, decodes to the issue URL | 6 of 6 | no QR code |
| N01 | Admin in Dutch, plugin settings | "Vermelding", "Vastgezet op een hash", "Ja (sha384)", "Nee" | 6 of 6 | 6 of 6 | no list |

No JavaScript error and no sideways scroll was recorded on any page. At 400 px the entries list
scrolls in its own box, as core's lists do. Records per browser and width:
`round3/walk-records-{standalone,combined,before-base}.json`; screenshots
`round3/<step>-<installation>-<browser>-<width>.png`.

### Found on the way, not part of this round

- **A Tab manager who adds a tab gets "No data to display"** and cannot fill it: adding blocks
  is `manage_reporter_project_page`. Core-consistent and outside UX-30. Decided by Jan on
  2026-12-17: the empty tab now says who adds blocks (see "Jan's decisions" below).
- **The walk itself** needed core's scroll arrows at 1024 px (Settings sits under the arrow)
  and the avatar menu for My account; both are in `round3.mjs` now.

### Round 3b, after a security review (2026-12-17)

**Superseded in part, see the next section:** P04 and P07 below show the refusal of unpinned
URLs on a pinned host, which was reverted on Jan's answer of 2026-12-17.

The round-3 walk again, plugin at `f47783dc`, Redmine `d69b485` with the same 44 plugins for the
combined installation: Chromium and Firefox at 1366 and 400 px, both installations, 16 steps per
pair, all done, no JavaScript error, no sideways scroll. New step **P07**: with the host listed
as well as the pin, chart.js 4.4.0 on that host is refused with "on a host with a pinned URL
only the pinned URLs are fetched" (`P07-*-r3b.png`). **P04** changed with it: its host holds a
pin, so the refusal now gives that reason instead of "the asset policy does not permit". The
later commits (`85c347d1`, `ec6c5c0c`) change an escaped notice, two notice sentences, docs, a
space in `zh.yml` and tests, none of which these steps show. Records:
`round3/walk-records-{standalone,combined}-r3b.json`.

### Jan's decisions of 2026-12-17, walked

Plugin at `3b2212a1` on both installations (same Redmine and plugin heads as above), Chromium and
Firefox at 1366 and 400 px, 16 steps per pair, all done, no JavaScript error, no sideways scroll.

- **U03**: the Tab manager's new, empty tab reads "This tab has no blocks yet. Blocks are added by
  members whose role may manage project dashboard widgets."
- **P07a**: with `cdn.jsdelivr.net` listed as well as the pinned chart.js 4.4.1, the settings
  page warns that the host line allows every file on that host and the pin protects only its
  exact URL.
- **P07**: chart.js 4.4.0 on that host is admitted by the host line and runs ("Chart.js 4.4.0").
- **P04**: with only the pin listed, the unpinned 4.4.0 is refused by the policy, as in round 3.
- P03, P05, P06, Q01 and N01 are as in round 3.

Screenshots `round3/*-jan.png`, records `round3/walk-records-{standalone,combined}-jan.json`.

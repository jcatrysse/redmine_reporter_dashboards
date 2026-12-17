# Decided in UX round 2, 2026-12-17

Branch `fix/ux-round2`, from `redmine70-migration` `786f952`. Jan was not available; the build
brief asked for the safest, most reversible default on every choice that was his to make, and
for each to be written down here. The ones he should look at are under "Open, for Jan".

## Taken by the specs, not by this round

- **Who may make a template global: administrators only.** `technical-spec.md` §4.1 lists
  "Authoring a template with no project → admin", because Redmine has no role grant outside a
  project; `Template#editable_by?` already answers that way. UX-04's "For all projects" box,
  the bulk menu's "For all projects" and the GUI import's "For all projects" target follow it.
- **Reading a template's history and restoring a version: the template's edit permission.**
  §4.1's "Reading version history, rolling back → the same permission that edits that
  template" (UX-09). Global templates: administrators, from Administration → Reports.
- **Copying a template needs edit rights on the original** (UX-17), because a copy shows its
  body, as an export does (§4.1, "Exporting a bundle → whichever permission shows the content
  in the editor").

## Class B choices, each the narrower one

1. **Moving a template (UX-04).** The template must be editable by the user where it is, and
   the target project must allow them to create templates there (`add_reporter_dashboards_
   templates` with the reports module on). A field added to a request by hand moves nothing
   the form would not: a new template in a project has no project select, and a global
   template moves only when "For all projects" is unticked as the form sends it.
2. **A move into a project where the user may not publish makes the template private**, as
   the edit form already did for any save without `manage_public_…`. A bulk Enabled or Project
   change never touches the visibility otherwise.
3. **A move is refused while something in another project uses the template**: schedules,
   live share links and project dashboard blocks (the last added after the independent
   review). The alternatives were moving those along or cutting them loose; both change other
   people's reports without them asking. Making a template global strands nothing and is
   always allowed. My-page blocks are not counted (see Open).
4. **Bulk changes are all or nothing on permission** (UX-06), as core's bulk issue update:
   every selected row is checked before any is written and one refusal is a 403 for the whole
   request. A row that is allowed but cannot be saved (a blocked move, a name taken in the
   target) is left as it was and named in the message.
5. **"To these roles only" in bulk goes through a bulk edit form**, as core's issue list does
   for what a menu cannot hold; the menu itself offers "to me only" and "to any users".
6. **The project settings tab shows the template list without check boxes**; the bulk menu
   is on Report templates. The tab is a fragment loaded after the page, without core's menu
   script (found by the independent review).
7. **GUI import (UX-10).** The conflict policy is the rake task's, with its default: skip.
   The upload waits in `tmp/imports/reporter_dashboards` under a random name kept in the
   session, with the plan form naming it, so Import applies exactly the file whose plan is on
   screen; an upload nobody imports is removed the next time anybody uploads, after a day.
   New templates are the importer's and private; an overwritten one keeps its author and
   visibility (the rake path's rule).
8. **History stores the template body only** (UX-09): the table `reporter_dashboards_template_
   versions` has no other columns, and adding them would be a migration. A template saved
   before this round keeps its previous body as a version with no author the first time it is
   saved, because nobody knows who wrote it. A restore saves the old body as a new version; no
   version is ever rewritten.
9. **`RRD_VISIBILITY` accepts `private` and `public` only** (UX-35); roles would need role ids
   the task does not have. Private stays the default. An existing copy keeps its visibility.
10. **UX-26: the default tab's name is translated when shown**, not stored empty: a tab title
    must not be blank (model validation), and a stored title that is the default label in any
    of the plugin's languages is shown in the reader's. A typed title is shown as typed.
11. **UX-53: the schedule heading is derived** ("Issue list (Weekly, from 17/12/2026)")
    instead of a name field, which would need a migration.
12. **UX-41: the migration plan no longer asks the administrator to grep the request log.**
    That question was this project's own planning question (whether two features of the old
    plugin were used); the section "what this survey could NOT answer" stays and says so when
    it is empty.
13. **The checklists test (MySQL) matches statements that use the table**, not the word: the
    old assertion failed on MySQL because the test's own INSERT carries the template body
    inline, and that body contains "checklists". A test of the matcher holds both halves.
14. **`zero_reporter`**: the reference in `reporter_project_pages_controller.rb` was a comment
    explaining the importer's marker, not a use of the old plugin; it was reworded, the gate is
    unchanged and has no new allowlist entry.
15. **Locales**: every new key in all twelve locale files, as this repository's CLAUDE.md §10
    asks; the build brief records this as the exception to the appended rule 8 that Jan is
    confirming.

## Open, for Jan

- **UX-11, unique names.** Not added. `BundleImport` deliberately keeps two templates of one
  name from one bundle (its byte-identity requirement), and an installation may already hold
  duplicates, which a validation would make unsavable until renamed. The GUI import no longer
  creates duplicates by default (skip, or rename to "Name (2)"). Should a name be unique per
  project, and what happens to existing duplicates?
- **My-page report blocks and a move.** A block on somebody's My page that uses a template is
  not counted when the template moves; it lives in that user's preferences. Count it, or leave
  it?
- **Unescaped flashes elsewhere.** Core renders a flash as HTML. This round escapes every
  flash it writes; three older ones in `share_links_controller.rb` (lines 111, 194) and
  `reporter_project_tabs_controller.rb` (15, 24) put validation messages there unescaped. They
  carry no user text today as far as read, but should be escaped on principle.
- **History authorship of an import overwrite.** `BundleImport#overwrite` records the old body
  with the importer as author, so History credits the importer with a body they did not write.
- **Administrator's bulk "Project" menu lists every project with the reports module**, with no
  limit; core keeps long choices in the bulk form.

# Round 3, 2026-12-17

Branch `fix/ux-round3`, from `redmine70-migration` `0e8baf8`.

## Decided by Jan, 2026-12-17

The round-2 defaults above, all accepted:

- **UX-11: template names are not unique.** No validation; the GUI import keeps skipping or
  renaming to "Name (2)".
- **My-page report blocks are not counted when a template moves.** They stay in the user's
  preferences.
- **An import overwrite keeps the importer as the author of the recorded version.**
- **The administrator's bulk "Project" menu stays unlimited.**
- **Flashes: escaped in round 3.** The four older ones (`share_links_controller.rb`, both
  refusals of `create`; `reporter_project_tabs_controller.rb`, `create` and `update`) now go
  through `ERB::Util.html_escape`, as round 2's did.

And for this round:

- **UX-30: `manage_reporter_project_tabs` alone no longer opens Project settings.** It lost
  `settings_tab: true`, so it maps neither `projects#settings` nor the remote tab's action.
  The dashboard tabs are added, renamed, reordered and deleted on the dashboard. A role that
  opens the tab through templates, schedules or mail and also holds it still reads the
  dashboard-tabs line there (`SettingsTab::INNER_SECTIONS`).
- **UX-31: reports stay under Settings.** No project menu item for readers. Nothing built.
- **Pinned external scripts**, within `asset_policy`: an allowlist line may be a full https URL
  followed by its `sha256-`/`sha384-`/`sha512-` hash. That URL is allowed under External even
  when its host is not listed, its fetched bytes must have that hash, and a template's own
  `integrity` attribute must match as well; a miss refuses the file and fails the document
  with a message that says the content does not match its hash. Host lines work as before.
  No schema change, no new setting or permission: the pins live in the existing
  `asset_allowlist` text.
- **`| qr_code`**: an inline SVG drawn with `rqrcode` from Redmine's bundle; the escaped text,
  and a degradation, where it cannot be loaded or the text does not fit.

## Class B choices made in this round

1. **A pinned URL allows that one URL, not its host.** Another file on the same host stays
   refused unless the host is listed. A pin does not widen a mode: under Bundled and Redmine a
   third-party pin fetches nothing. A pin alone keeps External from collapsing to Bundled, and
   only External: under Redmine an allowlist of pins only still collapses, and the page says so.
2. **The hash check covers every fetched file whose URL is pinned**, not only scripts, and the
   `integrity` attribute is checked on fetched scripts and stylesheets. A pinned image whose
   bytes changed is never "left out" the way an unreachable image is: it fails the report.
3. **An `integrity` attribute that names no sha256/384/512 hash refuses the file.** A browser
   would ignore it; failing closed is this plugin's rule for a check it cannot make.
4. **A URL listed again with other hashes keeps none of its listings**, however often it
   recurs, and every listing is named in the warning. A URL may carry several hashes on its
   line, as an `integrity` attribute may; base64url and missing padding are accepted, as a
   browser accepts them. A line that holds a URL is split on spaces only, because commas are
   legal in a URL path.
4a. **An element whose `integrity` this process checked is inlined as a plain block**: its
   `integrity` and `crossorigin` are dropped only after the bytes matched, so it carries no
   "embedded in an alternative form" notice. Unchecked, it keeps them in a `data:` URI.
4b. **`| qr_code` is bounded**: 500 characters of text and 100 codes per render (measured: about
   8 ms for a URL's code, 315 ms for a 2 300-character one). Past either, the text is printed.
5. **The QR fallback is the text itself, escaped**, in a `span.rrd-qr-code-unavailable`, so a
   printed report still carries the address; no English placeholder in the document.
6. **UX-27 (drag and drop) is left out.** The dashboard is a grid of rows moved one step at a
   time (`RowLayout.move`, one PATCH per step). Core's sortable pattern (`order_blocks` on My
   page) posts a whole order per column; here it needs a whole-layout endpoint that checks
   the posted blocks against the stored ones, a new action in the permission map's four
   literal lists, the script, and system tests in two browsers. That is the M the audit
   sized, not a small change.

## Round 3b, 2026-12-17

After a security review of round 3, asked by the coordinator:

- **Every message the plugin interpolates into a flash is escaped** (a failed test send of a
  schedule, a snapshot or ad-hoc mail failure without a sentence of its own, a dashboard save
  failure, the preflight's engine list), as round 3 did for the older four. A render failure
  names the template's URLs, and a URL can carry markup.
- **A host line admits every file on its host, a pinned host included** (Jan, 2026-12-17). A
  host line already trusts the whole host, so a variant of a pinned URL (`?v=1`) coming through
  it is no worse than another package from that host; the real risk is an administrator
  believing the pin locks the host. So the settings page warns per pin whose host is also
  listed, the admin guide says it, and the exact pinned URL is always checked against its hash.
  (Built first as "a pinned host admits only its pinned URLs" and reverted on Jan's answer.)
- **`| qr_code` is bounded in bytes** (500), in codes (100) and in time (2 s) per render, and asks
  the render's own deadline before each code. Measured: the cost follows the bytes.
- **Pins outside External are shown as such**: "Only under External" in the list, and the
  collapse warning says pins count only there.
- **An uploaded element whose `integrity` was checked here is rebuilt without `integrity` and
  `crossorigin`.** Unconfirmed on Gotenberg (not available in the build container): the engine
  might otherwise refuse the integrity check on a file it serves under its own path. The rebuilt
  form cannot fail that way.

## Open, for Jan

## Decided by Jan, 2026-12-17 (answers to round 3)

- **External does NOT require pinned scripts.** Host lines keep admitting scripts.
- **A host line admits every file on its host, a pinned host included**; the page warns per
  pin (round 3b, above).
- **The empty tab tells a Tab manager who adds blocks**: members whose role may manage the
  project dashboard widgets. Text only; permissions unchanged.
- **UX-27, drag and drop on the dashboard: not built.**

## Superseded

- **Should External accept only pinned scripts?** Built as NOT enforced: a script on a
  listed host is still fetched without a hash, so existing templates keep working.
  Recommendation: enforce it for scripts (and only scripts) in the next release. A host line
  for a public CDN allows every package that CDN serves, and the pin is what makes the
  library a report runs reviewable. Before switching, the linter's CDN warning already lists
  every unpinned CDN script, so an administrator can pin them first; the switch itself is a
  few lines in `Policy#fetch_allowed?` with `usage` passed in.

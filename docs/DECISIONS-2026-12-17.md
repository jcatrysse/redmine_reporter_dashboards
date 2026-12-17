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

# reporter_dashboards UX review 2026-11/12, Jan's decisions (item by item)

## 1. Navigation / Settings tab
- Templates and Schedules together in the project Settings tab "Reports & dashboards".
- "Sent reports" and "Import a template" as small links, no separate link page.
- No link to the project dashboard from Settings.
- The Settings tab loads remotely (render_tabs remote), keeps Settings fast.

## 2. Report widget
- 2a Title: as today, "<template> (<project> | <query>) (count)" + PDF. (Jan, 2026-12-12)
- 2b Edges: outer box stays core .mypage-box (no CSS, no gate exception). Remove the inner
  frames: iframe border (via attribute in report_frame.rb, not chrome CSS) and the .rrd-card
  borders in the widget view. Resize grip goes too in the widget (frame auto-sizes to content,
  grip only mattered without JS). (Jan, 2026-12-12)
- 2c Font on screen: Noto Sans, Redmine's own files, served by a plugin route with ACAO:* and a
  font-src limited to that path on the request's host; fixed file list, never redirect;
  fallback "Noto Sans", system-ui, sans-serif; Chart.js font family set too. Needs an
  independent security review (sandbox, INV-9). (Jan, 2026-12-12)
- 2d PDF: stays Helvetica/Arial (matches core's FreeSans PDF exports). So a screen variant of
  ReportStylesheet; SvgRenderer FONT_FAMILY unchanged for PDF. (Jan, 2026-12-12)
- 2e Default styling on screen: Redmine's colours and table.list look (#212529 text, links
  #1864ab not underlined, grey table head). Template's own <style> still wins. PDF keeps its
  print style. (Jan, 2026-12-12)
- Not built: a new widget layout (rows of 1-3 with move buttons already exist).

## 3. Yellow boxes
- One rule plugin-wide like core: p.nodata only for l(:label_no_data), p.warning for what the
  reader must know or act on, everything else em.info (grey). Enforced by a grep gate.
  Sent reports: scope line grey, truncation notice stays p.warning, status words Sent/Failed. (Jan, 2026-12-12)
- 3b Schedules scheduler warning (FR-44): stays p.warning for everyone who can open the page, one
  line worded per state; non-admin 'An administrator can check the scheduler.', admin a link to
  Render preflight. Goes along into the Settings tab with the schedules. (Jan, 2026-12-12)

## 4. Unconfigured report widget
- Reader: heading + grey 'Not set up yet.' (no yellow box). Editor: heading + 'Not set up yet.
  Choose a report template under Options.' with the core Options toggle in .contextual; the
  form loads on click (remote), not on every page view. (Jan, 2026-12-12)

## 5. Degradation notes in a report widget
- Moved from a bold block on top to one grey foot line at the bottom of the widget, for every
  reader (some are visibility disclosures). axis_truncated reworded plainly, e.g. '15 issues
  listed, 10 more under "(other)".' (all 12 plugin locales). Template/preview pages keep
  their current display. (Jan, 2026-12-12)

## 6. Scope line in the starters (starters/*.liquid only; Jan's own templates untouched)
- 'Only issues {{ user.name }} can see are counted.' (user = the render actor, always correct in
  scheduled mails too). Same pattern for time entries and versions. (Jan, 2026-12-12)

## 7. Charts side by side
- The template decides, not the plugin: starters (and Jan's 9 rewritten templates) lay chart
  cards out in a responsive grid in their own <style> (3 per row from ~1100px, 2 from ~720px,
  else 1). No plugin-imposed layout. (Jan, 2026-12-12)

## 8. New report template page
- Starter cards in a grid (5, same ?starter= links, no JS); reference sidebar all collapsed with a
  short intro; 'Insert a chart' button (icon-stats) above the editor opening the existing form as
  a core modal; editor ~520px monospace; 'Visible' exactly like core's query form; shorter help
  lines (INV-9 line keeps its statement); clean lint = grey 'No linter findings.' (rake command
  dropped, D4, lint_panel_test :281-285 changes with it). (Jan, 2026-12-12)
- Template show page follows 2b: report without the .box and dark inner frame, as in the widget.

## 9. Admin plugin settings
- One short em.info per field keeping the essential fact; engine table in words (needs a
  service, works offline, not supported); one link to Render preflight; long explanations to
  docs/admin-guide.md. No setting or behaviour changes; capability data stays generated. (Jan, 2026-12-12)

## 10. Role permission labels (locale keys permission_<name>, 12 locales)
- Short labels WITHOUT the warning (Jan chose this over the recommended '(runs code)'):
  View reports / View report schedules / Create report templates / Edit own report templates /
  Edit all report templates / Manage public report templates / Render reports as another user /
  Send reports by e-mail. No permission itself changes. This reverses D3 (technical-spec.md:580,
  INV-9 label requirement): update the spec/ADR text with it; the full warning stays on Render
  preflight, which lists the roles holding an authoring permission. No extra line under the
  fieldset (no core hook). (Jan, 2026-12-12)

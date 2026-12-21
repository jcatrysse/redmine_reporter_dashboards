# Decisions waiting on the curator

Eleven open items, written for a reader who has not been in the code. Each one says what
the situation is, what the choices are, what each choice costs, and which one I would
take. **Nothing here is decided.** A session that picks one by inference is doing the
thing `CLAUDE.md` §11 forbids.

Answer them by editing the **Decision:** line under each item — `Decision: 2` or
`Decision: leave it` is enough. A session can then implement the lot without asking again.

**STATUS 2026-08-13: ALL ELEVEN ARE SETTLED.** The curator answered "follow the
recommendation everywhere except where I say otherwise", overrode #3 to land in 1.0 rather
than 1.1, and resolved #1's conditional with *"niemand gebruikt dat nog"* — so #1 is
option 2, the full withdrawal.

**STATUS 2026-08-14 (later the same day): ALL EIGHT ARE IMPLEMENTED.**

**STATUS 2026-09-16: REOPENED — see Part 4.** The first end-to-end installation added five
items (§Findings M-0). Four were answered the same day; **#16 is open**.
#1 landed as the withdrawal (option 2). `ZERO_REPORTER_MODE=strict` now passes with **0**
non-`[permanent]` entries, which was #1's stated destination.

| | landed | where |
|---|---|---|
| #2 MariaDB grouped sum/avg/distinct | 2026-08-13 | `2c22c74` |
| #3 quoted parameters are literal | 2026-08-14 | `880c783`, `160dc67`, `9122ceb`, `27865db` |
| #4 narrow the diagnostic | 2026-08-14 | `f77dde4`, `27865db` (the page's copy) |
| #5 `[permanent]` on the two comment-only files | 2026-08-14 | `f77dde4` |
| #6 the README's spent-time table | 2026-08-14 | `f77dde4` |
| #7 `<html lang>` from the installation default | 2026-08-14 | `f77dde4`, `ea9c4fb`, `27865db` |
| #8 FR-50 renumbered | 2026-08-14 | `f77dde4` (nine locale headers), `27865db` (the seventeen CODE files it had missed) |
| **#1 withdraw host-plugin renders** | 2026-08-14 | this commit — see *"What #1 owed, and what it cost"* below |

**An independent review of #3-#8 found 1 blocker, 5 majors and 8 minors; all are closed
in `27865db`.** The blocker was #3's own acceptance condition failing on `query_id:` — a
report that rendered complete and read zero, with nothing on the page. Read that commit
message before assuming the decisions landed cleanly.

**#1 was left deliberately, not forgotten.** It is the item this file's own closing
section puts last, it is the only one with an irreversible deletion in it, and S-30's
lesson is that a deletion half-done is worse than one not started. What it needed is
below under "What #1 still owes", and what it turned out to cost is under
"What #1 owed, and what it cost" after it.

Ordered by what it costs you to get it wrong, not by effort.

---

## Part 1 — must be settled before 1.0

### 1. Are reports rendered *by the old plugin* still supported?

**The situation.** This plugin's aggregation tags (`{% sql_aggregate %}`,
`{% version_rollup %}`) are registered with Liquid process-wide, so they work in any
template in the installation — including templates the old `redmine_reporter` plugin
renders itself. Until S-30 those renders got their data through a compatibility layer.
That layer is now deleted, so such a template shows **zeros instead of real numbers**
unless it names a saved query explicitly with `query_id:`.

It is not a data leak — nothing shows figures the reader may not see — and it writes a
warning to the log. But a report that looks finished and reads zero is the worst kind of
wrong, and `technical-spec.md` §7 treats "both plugins installed side by side" as a
supported setup.

We also still ship a small patch (`reporter_report_content_patch.rb`) whose only purpose
is to make *that* render path faster. So today we speed up a path we just stopped
supporting. That is incoherent whichever way you decide — it is the clearest signal that
this needs an answer.

**Options.**

1. **Keep supporting them.** Require such templates to name their query with
   `query_id:` and document it. Small change, mostly README. Keeps §7 honest.
2. **Stop supporting them.** Then finish the job in one go: delete the speed-up patch,
   delete the last piece of old-plugin detection, and fix the README sections that still
   tell authors to put these tags in a Reporter template. This is the only option that
   also empties the remaining coupling list (5 files → 2).
3. **Leave it.** Accept zeros-plus-a-log-line, and say so in the README so nobody spends
   a day debugging it.

**My recommendation: option 2**, *if* you can confirm no customer is running both plugins
with shared templates. The whole point of this project was to stop needing the paid
plugin; half-keeping the bridge costs code, a gate exemption, and exactly this kind of
confusion. If you cannot confirm that, take option 1 — it is cheap and honest. **Do not
take option 3**: it is option 2 without the tidying, and the next person will rediscover
it as a bug.

**Decision: 2** (curator, 2026-08-13). The conditional was resolved by the curator directly:
*"niemand gebruikt dat nog"* — nobody is still running templates on that path. So host-plugin
renders are WITHDRAWN, and the tidy-up is part of the change rather than a follow-up.

**One interaction to handle rather than trip over.** S-30's review fix made `query_id:`
resolve on a context-less render, taking its actor from `TagContext`'s ambient fallback.
With host renders withdrawn there is no context-less render left — `ReportRun` builds a
context for every one — so that path and the ambient fallback become unreachable together.
Remove them in the same change or the deletion is half-done again, which is the exact state
S-30 was created to clean up.

---

### 2. MariaDB gets sums and averages wrong (release blocker)

**The situation.** On MariaDB only, grouping by age with `sum`, `average` or `distinct`
returns wrong numbers once you use more than about four age brackets. MariaDB cuts off
long column labels at 256 characters, and the code reads results back by that label. The
counting path was fixed for this in T-08; the three calculating paths were not.

PostgreSQL and MySQL are unaffected. The plan already labels this a release blocker.

**Options.**

1. **Fix it.** Read the results by position instead of by label, the same way the
   counting path already does. Known shape, known fix, well understood.
2. **Ship 1.0 without MariaDB support** and say so in the README.
3. **Leave it and document the limit** ("do not use more than four age brackets on
   MariaDB").

**My recommendation: option 1.** The fix pattern already exists in this codebase and was
measured to be *faster*, not slower. Option 2 throws away a supported database for one
bug; option 3 is a footgun with a note next to it.

**Decision: 1** (curator, 2026-08-13 — "follow the recommendation").

---

### 3. Quoted values in tags mean the wrong thing

**The situation.** Writing `group_by: "user"` in a tag does not mean the word *user* — it
looks up a variable called `user`, which every report already has, so it silently asks for
`group_by: "Jan Catrysse"`. Two of the four spent-time groupings cannot be written at all
because of this. It fails visibly (an error on the page), so nobody gets wrong numbers.

The fix is small. The risk is not: 23 places read parameters this way, so making quotes
mean "literal text" changes the meaning of every quoted value in every template that
already exists.

**Options.**

1. **Fix it properly** — quotes mean literal text everywhere. Cleanest, but any existing
   template that relies on the current behaviour breaks. Needs an upgrade note.
2. **Fix only the affected groupings** — a small allowlist of parameter names that are
   always literal. Narrow, ugly, safe.
3. **Document it** — tell authors those two groupings are unavailable.

**My recommendation: option 1, but in its own release**, not in 1.0. It is the right
answer and it is a breaking change; bundling a breaking change into the release that also
removes the old dependency makes it impossible to tell which change broke somebody. Ship
1.0 with option 3, do option 1 in 1.1 with a note.

**Decision: 1, NOW — in 1.0** (curator, 2026-08-13, overriding the recommended timing).
The fix itself is what I recommended; only the release it lands in changed. Two things
follow and neither is optional: the change needs an **upgrade note** saying quoted tag
parameters now mean literal text, and it needs a test proving an existing template that
relied on the old behaviour fails **visibly** rather than silently reporting different
numbers. 23 call sites go through `str_param`; that is the blast radius to cover.

---

### 4. One permission is labelled as dangerous but cannot do the dangerous thing

**The situation.** The permission "Manage public report templates" is flagged internally
as *code execution*. It is not: a role holding only that permission is refused when it
tries to create a template. Because of the flag, the new admin diagnostic page warns
"check this was intended" about people who cannot actually write templates — crying wolf,
which is the one thing that page must not do.

**Options.**

1. **Change the flag** — it is not a code-execution permission. Risk: the flag also
   forces "members only" on the permission, so removing it would let an admin grant this
   to non-members. Needs the requirement written by hand instead.
2. **Narrow the diagnostic** — keep the flag, teach the page to report only the three
   permissions that genuinely create templates.

**My recommendation: option 2.** It is a one-line change in one place and touches no
permission contract. Option 1 changes what an installed permission means, which is a
migration and an upgrade note for a cosmetic gain.

**Decision: 2** (curator, 2026-08-13 — "follow the recommendation").

---

## Part 2 — should be settled, but will not stop a release

### 5. Two files still name the old plugin, in comments only

**The situation.** Two files mention the old plugin purely in historical comments (what a
method replaced, what a migration used to couple to). They keep the strict coupling check
red. There is a marker that exempts a file permanently; the rules say only you may hand it
out.

**Options.** 1. Mark both permanent. 2. Reword the comments so the name disappears —
loses the searchable name of the thing that was replaced. 3. Leave it.

**My recommendation: option 1.** The comments are worth keeping; that is exactly what the
permanent marker is for.

**Decision: 1** (curator, 2026-08-13 — "follow the recommendation"). This is the marker the
allowlist header reserves to the curator, so this line is the authority for it.

---

### 6. The README lists eleven spent-time groupings; the code has eight

**The situation.** Three were removed during review because they had nothing to click
through to. The README was not updated.

**Options.** 1. Fix the README. 2. Put the three back.

**My recommendation: option 1.** They were removed for a reason that still holds.

**Decision: 1** (curator, 2026-08-13 — "follow the recommendation").

---

### 7. Reports do not declare their language

**The situation.** The generated HTML and PDF carry no language marker. Screen readers and
hyphenation need it. The blocker is deciding *whose* language a scheduled report speaks:
the person who set up the schedule, each recipient, or the installation default.

**Options.** 1. Installation default. 2. The schedule's owner. 3. Per recipient (most
correct, most work — one render per language).

**My recommendation: option 1** for 1.0. It is one line, it is right for most installs,
and it can be refined later without breaking anything.

**Decision: 1** (curator, 2026-08-13 — "follow the recommendation").

---

### 8. A specification number is used for two different things

**The situation.** "FR-50" refers to the engine-selection screen in nine locale files and
to the generated support matrix in the specification. Purely a documentation mix-up.

**Options.** 1. Renumber the locale headers. 2. Renumber the spec.

**My recommendation: option 1.** The specification is the reference; the comments should
follow it.

**Decision: 1** (curator, 2026-08-13 — "follow the recommendation").

---

## Part 3 — already answered, listed so nobody re-opens them

### 9. Hungarian, Polish and Chinese translations were written by a model

You already said: leave it. Recorded here so it is not raised a third time.

### 10. Three accepted security advisories in the PDF container image

Accepted, with a review date of **2026-09-09**. Nothing to do until then.

### 11. The diagnostic table sorts roles alphabetically

The most alarming row (a built-in role holding code execution) lands wherever the alphabet
puts it, though it carries a warning icon. The table only lists roles that can author, so
it is short by construction. Left alphabetical because that is predictable. Worth a second
look only if a real installation shows a long list.

---

## After you answer

A session can implement all of Part 1 and Part 2 in one pass. Suggested order, because
some answers touch the same files:

1. **#2 (MariaDB)** — self-contained, the release blocker, and settled. Start here.
2. **#3 (quoted parameters)** — now in scope for 1.0 by curator decision, and the only
   breaking change in the set. Do it early, while there is room to react to what it breaks.
3. **#4, #5, #6, #7, #8** — small and independent.
4. **#1 (old-plugin renders, option 2)** — largest blast radius, so last. Deletes the
   speed-up patch, the ambient-actor fallback, the context-less `query_id:` path that
   depends on it, and the last of the old-plugin detection; corrects the README. Strict
   coupling list 5 → 2.

Then: run the full test suite, read CI, bump the version from 0.5.0 to 1.0.

---

## What #1 still owes — scoped 2026-08-14, not started

Written down so the next session does not re-derive it. Every path below was READ, not
guessed; the line numbers are at `ea9c4fb`.

**The five things to delete, and they go together or not at all.**

1. `lib/reporter_report_content_patch.rb` (35 lines) and the `apply_patch(...)` call in
   `RedmineReporterDashboards.apply_reporter_patches` — `lib/redmine_reporter_dashboards.rb:484`.
2. `apply_reporter_patches` itself, and its caller `init.rb:215` plus the `return unless
   reporter` above it.
3. `reporter_present?` / `reset_reporter_presence!`
   (`lib/redmine_reporter_dashboards.rb:342,352`), `ReporterPresence`, and the boot log
   line at `init.rb:180-193`. **Keep the "running standalone" log line or replace it
   deliberately** — an operator who expected the widgets reads it, and deleting it silently
   is the kind of thing this project writes handover entries about.
4. `TagContext`'s ambient-actor fallback (`liquid/tag_context.rb:69-75`, the one
   `User.current` read in the plugin), **and only after proving it is unreachable**.
5. The three non-`[permanent]` rows in `script/gates/zero_reporter.allowlist` — all three
   are the detection. `ZERO_REPORTER_MODE=strict` then goes **3 → 0** (the decision text
   says "5 → 2"; that was written before #5 marked the two comment-only files permanent,
   so the arithmetic moved and the destination did not).

**THE PROOF OBLIGATION, AND IT IS THE WHOLE TASK.** `ScopeBinding.bind` resolves
`query_id:` **before** its nil-context check (`liquid/scope_binding.rb:164-167`) and takes
its actor from `TagContext.actor`. S-30's independent review put that ordering there on
purpose, because moving it withdrew a documented working feature as collateral. So the
deletion is safe **only if no context-less render remains** — which is exactly what
withdrawing host renders is supposed to establish. Establish it by MEASUREMENT before
deleting anything, the way S-30 rebuilt the harness before removing a file: enumerate
every producer of a `Liquid::Context` in the tree and show each one carries a
`RenderContext`. `git grep -n 'Liquid::Template' -- lib app` is the starting point.

**The README corrections.** Sections that tell an author to put `{% sql_aggregate %}` or
`{% version_rollup %}` in a *Reporter* template, and the `query_id:` note that exists to
narrow this case. `rg -n 'Reporter template|redmine_reporter' README.md` finds them.

**And the open question this deletion inherits**, which is NOT part of #1 and should not be
absorbed into it: eighteen README examples still write `from:` on an aggregation tag, and
`from:` has been decorative on every render since T-26a — the owned path returns
`render_context.scope` and never reads it. Keeping it as documentation-of-intent or
stripping it is a separate curator call. **Still open — not absorbed.**

---

## What #1 owed, and what it cost — DONE 2026-08-14

The record, not a task. Read this before "restoring" any of it.

**THE PROOF OBLIGATION WAS DISCHARGED FIRST, AND THEN MADE MECHANICAL.** The measurement, run
before a file was deleted:

| question | answer | how |
|---|---|---|
| how many places construct a `Liquid::Context`? | **1** — `liquid/template_renderer.rb` | `git grep -n 'Liquid::Context' -- lib app` |
| how many call `Liquid::Template.parse`? | **1**, same file — and already **gated** | `script/gates/single_parse.sh`, which fails on a parse outside `liquid/` |
| how many callers does `TemplateRenderer#render` have in `app/` + `lib/`? | **1** — `Reporting::ReportRun#render_section` | `git grep -n 'TemplateRenderer\|render_context:' -- lib app` |
| does that caller always pass a context? | **yes**, unconditionally, built at `report_run.rb:408` from an explicit actor | read `render_section` |

Three greps are a measurement of today, so the third is now Ruby's job:
**`TemplateRenderer#render`'s `render_context:` is a REQUIRED keyword**, type-checked against
`RenderContext` (an explicit `nil` satisfies Ruby and would have sailed through). That is the
same trade #3 took with `TagParams::Value` — guard it mechanically, not by tracing.

**WHAT WAS DELETED** — the five things, all five: `lib/reporter_report_content_patch.rb`;
`apply_reporter_patches` **and** the `apply_patch` helper it was the only caller of;
`reporter_present?` / `reset_reporter_presence!` / `ReporterPresence` (+ its spec);
`Liquid::TagContext` **entirely** (+ its spec) rather than only its fallback; and the three
non-`[permanent]` allowlist rows. Strict went **3 → 0**.

**`TagContext` WENT WHOLE, AND THAT IS A DEVIATION FROM THE SCOPE NOTE ABOVE**, which said to
delete "the ambient-actor fallback". With the fallback gone the module was three one-line
delegations to `RenderContext.from`, and its own header argued for its existence entirely from
the host-render case — a second way to ask a question that now has one answer, which
`CLAUDE.md` §6 rule 6 forbids. The three call sites ask `RenderContext.from` directly.

**THE ONE THING THE SCOPE NOTE DID NOT ANTICIPATE, AND IT IS THE WHOLE DESIGN.** "Delete the
fallback" cannot mean "pass a nil actor instead", and this is measured rather than argued:
`Query.visible` opens with `user = args.shift || User.current` (`app/models/query.rb:385`) and
`Version.visible` with `args.first || User.current` — **checked on all four supported branches,
5.1 / 6.0 / 6.1 / 7.0.** A nil actor does not fail closed; it reads the ambient actor *inside
Redmine core*, where no gate or grep in this plugin can see it. So the fallback is replaced by
an **explicit refusal**, not by a nil:

- `ScopeBinding.bind` returns `NONE` for a context-less render **before** looking at
  `query_id:`. This restores the ordering S-30's independent review had rejected — and the
  review was right at the time: hoisting the check then withdrew a documented working feature
  as collateral. Decision #1 withdraws that feature *on purpose*, so the collateral is now the
  intent. **The README paragraph that documented it is corrected in the same commit.**
- `{% geo_version_map %}` needed its own refusal and is the only tag that did: it resolves no
  scope, so it never met the `scope.nil?` branch the two aggregation tags already had.
- Both refusals log, naming the MECHANISM ("this render was not produced by this plugin's own
  TemplateRenderer") rather than the base plugin — because `zero_reporter.sh` matches that
  plugin's id inside a string as readily as inside a `require`, and getting to 0 was the point.

**WHAT AN INSTALL WITH BOTH PLUGINS LOSES, stated rather than left to be discovered:** that
plugin's own reports keep working; its `report_content` action goes back to materialising Issue
objects (its behaviour before this plugin existed). One of ITS templates using
`{% sql_aggregate %}` / `{% version_rollup %}` / `{% geo_version_map %}` still PARSES — Liquid
tag registration is process-wide and cannot be scoped per renderer — and now resolves nothing,
renders structurally intact with zeros, and logs a warn line per tag. Fails closed, never a
leak. The README says so under a new heading.

**THREE THINGS MEASUREMENT CONTRADICTED, all of them things this session had written down as
true:**

1. A comment claiming the `User.current` stub in `liquid_version_rollup_tag_spec.rb` was still
   load-bearing "because the frozen kernel reads it too". **Mutation refuted it in one run** —
   replacing the body with a `raise` left all 15 examples green. The stub is now an exploding
   control instead, which is what it should have been.
2. Two of the three new `geo_version_map` refusal examples **passed vacuously.** Restoring the
   pre-decision code showed why: with the file's exploding `User.current`, the mutant raised
   *before* `Version.visible`, so `not_to receive(:visible)` was satisfied by the raise and the
   tag's own rescue turned it into the empty map the example expected. 1 of 3 discriminated.
   They now give the ambient read a **usable** answer — what production has — and all 3 fail
   against the old code.
3. The required-keyword type check, written inside `#render`'s body, was **swallowed by that
   method's own `rescue StandardError`** and then died in `failure` on `monotonic_ms - started`
   with `started` still nil — reporting `TypeError: nil can't be coerced into Float` from a line
   that does arithmetic. Found by the two new negative examples on their first run. The guard now
   sits outside the rescued body, in a `#render` that delegates to a private `#render_document`.

**Verified here** (Redmine 7.0-stable, PostgreSQL 16, standalone): see the commit message for
the numbers. **NOT verified here:** MariaDB, the conformance corpus and the starter gallery —
no engines and no MariaDB in this container.

---

## Part 4 — reopened 2026-09-16, after the first installation

The list above was closed on 2026-08-14 and stayed closed. These five come from §Findings
**M-1 … M-11** — the first end-to-end migration rehearsal on a real Redmine. **Four of them were
put to the curator on 2026-09-16 and answered in the same sitting; they are recorded here with
their answers so a later session does not re-ask.** The fifth is open.

### 12. `{% chart %}` has no output binding — canvas, or SVG everywhere?

**The situation.** T-16 built two emitters and a collector, and nothing calls either
(**M-1**). The binding has to be written, and writing it is the moment to confirm which one
each output gets, because the `srcdoc` CSP refuses external scripts today and that decision
also settles `{% mermaid %}` in the browser (**M-2**).

**Options.**

1. **Follow T-16 as specified**, and widen the `srcdoc` CSP by exactly one source. HTML gets
   `<canvas>` + Chart.js, PDF gets inline SVG, Mermaid starts drawing in the browser for free,
   and no spec is amended. The frame stays `sandbox="allow-scripts"` with an opaque origin and
   the CSP already carries `'unsafe-inline'` (INV-9: authoring *is* code execution), so the
   author's privilege does not change.

   **AS IMPLEMENTED THE SOURCE IS NARROWER THAN THIS OPTION PROMISED, AND IT SHOULD BE.** The
   option was written expecting to add the plugin's asset ORIGIN. Measuring the srcdoc showed
   the browser never sees a `/plugin_assets/…` URL at all — `Assets::Resolver` has already
   embedded it, as a `data:` URI whenever the file is too large to restructure — so the source
   that was actually needed is `data:` on `script-src` and `style-src`. No host, no `'self'`,
   no `connect-src`. §Findings **M-2** carries the measurement and the correction.
2. **Server-side SVG on both bindings.** No CSP change, no vendored JavaScript in a browser,
   HTML and PDF identical by construction, drill-through via `<a xlink:href>`. Costs the
   tooltips and legend-toggling, amends T-16, and leaves Mermaid permanently unavailable in the
   browser. `04-risks.md` already names this as the rollback if the two layouts ever diverge.

**Recommendation: 1.** **Decision: 1** *(curator, 2026-09-16; landed the same day, with the
narrower source the measurement asked for.)*

### 13. A global template that no screen can open

**The situation.** Reporter's templates are global; the importer preserves that, correctly; the
templates controller scopes strictly to the project while the widget picker on the same
installation scopes to `[nil, project.id]` (**M-7**). The default outcome of the documented
migration is three templates that render on a dashboard and 404 everywhere else.

**Options.**

1. **Widen the UI** to the scope the picker already uses, mark global templates in the list, and
   require `manage_public_reporter_dashboards_templates` to edit or delete one.

   **AS IMPLEMENTED THE EDIT RULE NEEDED NO NEW CONDITION AT ALL, AND THE EXISTING ONE IS
   STRICTER.** `Template#editable_by?` already answers `false` for a project-less template
   unless the actor is an administrator — *"because Redmine has no role grant outside a
   project, so there is nothing to check a permission against"* (`technical-spec.md` §4.1).
   The `manage_public_…` rule this option proposed could not have been checked either, for
   the same reason. So the change is the scope and the marker; the authorisation was already
   right. Measured: 200 for a member, 403 on edit, 200 on edit for an administrator.
2. **Make the importer choose a project** (`RRD_PROJECT=<id>`). Smaller change, but it moves
   somebody's report into a project it was never in — which the importer's own comment refuses,
   for a reason that still holds — and leaves the global scope unreachable for anyone who
   acquires one another way.
3. Both.

**Recommendation: 1.** **Decision: 1** *(curator, 2026-09-16.)*

### 14. Drill-through on a surface with no saved query

**The situation.** `drill: true` emits URLs only when an `IssueQuery` is in context, so a
dashboard widget has links and the template page, the PDF download, a mailed report and a share
link do not (**M-9**) — while the `aggregate-report` starter promises the PDF unconditionally.

**Options.**

1. **Build the fallback**: with no query, inherit from an unfiltered query over the report's own
   project, so the bucket filter still applies and `base_url` is the project issue list.
2. **Correct the prose** instead, and say that drill-through needs a saved query.

**Recommendation: 1** — a mailed PDF is exactly where a link is worth most, and the scope is
already known (`Reporting::ReportScope` answers it); only the query to inherit from was missing.
**Decision: 1** *(curator, 2026-09-16.)*

### 15. The widget frame's fixed height

**The situation.** `_report.html.erb` argues that auto-sizing is impossible across an opaque
origin. The argument is about the wrong mechanism: `postMessage` crosses it by design, and the
parent authenticates by object identity rather than by origin (**M-5**).

**Decision: auto-grow** *(curator, 2026-09-16 — "widget iframe zou volgens mij wel moeten auto
groeien".)* Implemented in T-44 with `postMessage`, no `allow-same-origin`, and the CSS height
retained as the floor and the no-JavaScript fallback.

### 16. Should the importer be able to publish what it imports? — **OPEN**

**The situation.** `create_copy` sets `VISIBILITY_PRIVATE` and the reason is good: the source
plugin has no visibility model to translate, so the narrow answer is the safe one. The
consequence is that after a textbook migration every user except one administrator sees a pair of
configuration forms where the shared project dashboard used to show a report (**M-8**).

T-46 closes the *documentation* half either way: the run report and `docs/admin-guide.md` will
state it plainly and name the action that widens it. What is open is whether the operator should
also be able to say so up front.

**Options.**

1. **Documentation only.** The default stays private; widening stays a per-template decision made
   in the UI by somebody holding `manage_public_reporter_dashboards_templates`. Nothing new to
   get wrong, and the permission that governs publication keeps governing it.
2. **Add `RRD_VISIBILITY=private|roles|public`**, defaulting to `private`. One flag, and a
   migration of forty templates becomes one command instead of forty clicks. The cost is that a
   rake task gains the power the permission exists to gate — an operator with shell access has it
   anyway, but the audit story gets weaker, and `roles` needs role ids the flag cannot express.
3. Option 2 restricted to `private|public`, dropping the unexpressible middle.

**Recommendation: 1**, with 3 as the fallback if migrating installs turn out to be large enough
that the clicking is the real cost. The rehearsal had three templates; nobody has reported a
number that makes 1 painful, and `technical-spec.md` §4.1 put publication behind a permission on
purpose. **Decision:**

### 17. Who should see a template's lint findings? — **OPEN**

**The situation.** T-48 puts the lint panel on the template's own show page, gated on
`#editable_by?`. An independent review pointed out what that means on the installations M-10 is
about: `#editable_by?` is **administrator-only for a project-less template**, imported templates
are global in the ordinary case, so on a migrated install the findings reach the administrator
who ran the import and nobody else. The problem M-10 names — *"somebody opening a migrated
template saw a complete-looking report with empty chart boxes and nothing said anywhere"* — is
answered for one person per installation.

Not a defect: every stated behaviour is the intended one and the tests assert it. But the stated
design does not deliver what the stated problem asks for, and that is worth a decision rather
than a silent gap.

**Options.**

1. **Leave it.** Findings are authoring feedback; a reader who cannot edit a template cannot act
   on them, and a panel of rule ids above somebody's dashboard is noise. The administrator who
   migrated is the person who can fix it.
2. **Show the panel to anyone holding an authoring permission in the project**, editable or not.
   Wider, and it tells a template author that the global report they are copying from has
   problems. It also shows template internals to somebody with no say over that template.
3. **Show a one-line summary to every viewer** ("2 of 3 charts on this report could not be
   drawn") and the full panel to editors. Answers the reader's actual question without publishing
   rule ids.

**Recommendation: 3**, because the reader's complaint was never "I want the lint output", it was
"nothing said anything". A degradation line is already computed for the run; this is choosing to
show it. **Decision:**

## Part 5 — which project a report is about, 2026-09-18

### 18. Should a report be able to name SEVERAL projects? — **OPEN**

**The situation.** T-52 gives a my-page widget one project. The curator asked whether it should be
"een project of projecten", and chose one project now with the plural recorded rather than closed.

**What already covers part of it.** A saved query can name several projects on its own: a global
`IssueQuery` carries a `project_id` filter (`redmine/app/models/issue_query.rb:799-809`), so "Bouw
and Onderhoud but nothing else" is expressible today by building that query and choosing it in the
widget. What a query cannot do is be reused across widgets that each want a different pair.

**Why it is not free.** Three things assume exactly one project and would each need an answer:

* the drill-through URL — `DrillThrough` builds a project issue-list URL, and with several projects
  there is no single list to link to (the honest answer is probably the global issue list with a
  project filter, which is a different URL shape);
* `reporter_time_entry_visibility_notice` — S-14's notice makes a claim about ONE project's roles,
  and with several it is either several notices or a claim that is no longer true;
* the `project` drop a template can read — `{{ project.name }}` has no meaning for a set.

**Options.**

1. **Leave it at one project**, and point at a saved query for the multi-project case. Nothing new to
   explain, and the capability already exists one layer down.
2. **A multi-select on the widget**, plus an answer for each of the three above. Two to three times
   the size of T-52.
3. **A "project and its subprojects" toggle only**, which is not the same thing but covers the case
   people usually mean by "several projects".

**Recommendation: 1**, revisited once T-52 has been used. The plural is a real want, but every
surface that would have to change is one this plan has already had to correct once, and the saved
query covers the case that exists today. **Decision:**


### 19. May the no-query path follow the subproject setting? — **OPEN, blocked**

**The situation.** Phase 6 makes a project surface bind its saved query the way Redmine's issue list
does, which honours `Setting.display_subprojects_issues?`. The path with NO saved query keeps its
exact-project bound, so one page still has two meanings of "this project": exactly the project
without a query, the project and its subprojects with one (when the setting is on).

The curator asked on 2026-09-18 for one rule everywhere and I recommended it. **That recommendation
was wrong and a red team measured why.** An actor whose role lacks `:view_time_entries` in project 1
sees `COUNT=0` today. Widened, they see `COUNT=1` — a row from project 3, where they are a
non-member and the built-in Non-member role carries the permission — while
`TimeEntryVisibility.state(actor, project)` still answers `:none`, so the page prints *"your role does
not let you see spent time in this project"* above a figure of 1. That is §Findings S-14 rebuilt on
the surface S-14 exists for. A second form: an actor with `time_entries_visibility: 'all'` in one
project and `'own'` in another gets no notice at all and a figure that silently drops somebody else's
row.

**The blocker is the notice, not the scope.** `TimeEntryVisibility.state` is per-project by
construction (`time_entry_visibility.rb:45`) and has four readers. Until it can answer for a set of
projects — there is an unused `state_across_projects` at `:130` that may be the start — this cannot
ship.

**Options.** 1. Leave the asymmetry and document it. 2. Teach the notice to speak about a set of
projects, then widen. 3. Narrow the other way: make the query path exactly-this-project too, which
would disagree with Redmine's issue list and break drill-through agreement.

**Recommendation: 2, as its own task, not folded into Phase 6.** **Decision:**

**UPDATE 2026-09-20 — THE BLOCKER IS GONE; THE DECISION IS NOT TAKEN.** The notice half exists now,
and it was built inside Phase 6 rather than as its own task, which is not what this entry
recommended. It arrived for a different reason: T-51 bounds a query-backed report to the subtree, so
every project surface ALREADY needed a notice that speaks for a set, and an independent review
measured the project dashboard telling a reader nothing while a descendant narrowed them. The set
answer is `TimeEntryVisibility.state_over` — `state_across_projects` is now that method asked about
the actor's memberships — and every surface reads it through
`WidgetReport.time_entry_notice_key`.

That removes the obstacle this entry records. It does **not** widen the no-query path: that is still
exactly-this-project, `reporter_dashboards_report_scope_test.rb` pins it, and choosing option 1, 2 or
3 above remains a curator decision. What has changed is only that option 2 no longer costs a task of
its own.

### 20. May a global template be shared to an unauthenticated URL? — **OPEN**

**The situation.** T-45 made global templates reachable in the templates UI. `SchedulesController` and
`ShareLinksController` still resolve templates with `project_id = @project.id`, so the ordinary
migrated template — global, because the base plugin's table has no project column — can be neither
scheduled nor shared. T-53 fixes the schedules half, which is a pure lookup alignment.

The share half is not, and a red team measured both halves of why.

* `ShareLink.for_template` (`share_link.rb:301`) has no project clause, and `index`, `revoke_all` and
  `find_link` all use it. Today `find_template` pins the template to one project, so "every link for
  this template" is necessarily "every link in this project". For a global template it would become
  every link in every project: `purpose` (free text naming the recipient), creator, public flag, use
  count and last use, readable by anyone holding `share_…` in any one project. `ShareLink` already
  carries `project_id`, so this is one `where` — but it has to be part of whatever ships.
* `Template#visible?` short-circuits the permission gate for a project-less template
  (`template.rb:307`, measured: a global public template is visible to a user with zero memberships
  and to `User.anonymous`). So after a naive widening, any holder of `share_…` in any project could
  mint an unauthenticated public URL rendering any global template. The DATA stays bounded to the
  sharer's project and is rendered as the sharer, so the exposure is the report's content and
  structure, not another project's rows.

**Options.** 1. Schedules only; global templates stay unshareable. 2. Share too, with the
`for_template` scope fixed and the widened publication surface accepted and documented. 3. Share too,
but minting a link for a global template requires an administrator, mirroring how T-45 already
restricts EDITING a global template.

**Recommendation: 1 for now**, because it is the half with no security question at all and it unblocks
the ordinary migration. **Decision:**


### 21. Does a figure's drill-through link return the same rows as the figure? — **OPEN**

**The situation.** Every figure a report prints is a link to the issue list that produced it. Phase 6's
second draft claimed that link is already too wide today and proposed a fix. A red team measured both
halves and both were wrong: today, for a global query carrying its own `project_id` filter on a project
surface, **figure 3 and list 3 agree**; the proposed binding is what made them 3 and 10; and the
proposed repair, built and measured, did not repair it.

**What is actually true.** `DrillThrough` builds its URL from the saved query and never sees the bound
`ReportScope` applies. So whenever that bound narrows anything — which is every project surface, today
— the link is as wide as the query and the figure is narrower. The `project_id`-filter shape happens
to agree by coincidence. `drill_through.rb:45-48` promises every field is checked against
`available_filters`; the check is applied to the bucket descriptor (`:256`) and not to the inherited
filters (`:508`).

**Why it is not a task yet.** `drill_through.rb` is in `Baseline::KERNEL_FILES` and
`spec/golden/baseline_spec.rb:121` asserts it carries no exception at all;
`spec/golden/kernel_exception.rb:40-50` admits exactly one file and one defect and says anything else
is a finding rather than an entry, with `RATCHET = 1`. So a fix inside that file is a curator decision.
A fix outside it — sanitising at `lib/sql_aggregation/liquid_aggregate_tag.rb:452`, which is not a
kernel file, the pattern T-47 established — may be possible and is unexplored.

**Recommendation: measure first, as its own investigation.** The question to answer is "for which
shapes do figure and list disagree today", not "how do we change DrillThrough". **Decision:**

**UPDATE 2026-09-20 — T-52 ADDS A SURFACE, and T-51 widens the gap on an installation that switched
subprojects off.** Measured by an independent review on a project dashboard with a global query:
setting ON, figure 13 against a list of 14; setting OFF, figure 7 against the same list of 14. On
my-page the gap is new rather than wider: before T-52 that widget was unbounded and the two agreed;
with a project chosen, the figure is bounded and `_project_issues_path(widget.query.project, …)`
sends a global query to the GLOBAL list, so figure 13 links to 14 rows.

Nothing in this phase repairs it, because the repair is this entry's decision. What T-52 does is
stop it being silent: `docs/user-guide.md` now says plainly that a drill-through link can be wider
than the figure and that the figure is the number to trust.

### 22. `{% sql_aggregate query_id: N %}` bypasses every project bound — **OPEN**

**MEASURED.** `lib/redmine_reporter_dashboards/liquid/scope_binding.rb:192-224` resolves any
`IssueQuery.visible(actor)` by id from the template body and returns `query.base_scope` with no
project bound of any kind. On one project-2 dashboard, one template:

```
{% sql_aggregate assign_to: a %}            -> 1     (the surface's bound applies)
{% sql_aggregate query_id: 5, assign_to: b %} -> 11   (projects [1,2,3,5])
```

Both agents in the 2026-09-19 audits found this independently. It is pre-existing, it is not a
visibility leak (`Issue.visible(actor)` still applies, so no row appears that the reader may not see),
and it is reachable only by somebody who may author a template — which INV-9 already treats as a
code-execution privilege. But "the surface decides which project a report is about" is not true while
this exists, and Phase 6 says it is.

**Options.** 1. Apply the surface's bound here too — `RenderContext#project` already carries what is
needed since T-47. 2. Refuse a `query_id` belonging to another project, the way Redmine's own
`retrieve_query` does. 3. Document it as an authoring privilege and leave it.

**Recommendation: 1**, as a small task after Phase 6. **Decision:**

### 23. The byte-identity gate skips itself in a git worktree — **OPEN, and it is live**

**MEASURED, in this repository, today.** `spec/golden/baseline_spec.rb:26` and
`spec/golden/kernel_exception_spec.rb:86` guard the reference check with
`File.directory?(File.join(repo_root, '.git'))`. In a git **worktree** `.git` is a FILE, not a
directory, so the guard is false and the check skips. In `/home/user/work/rrd-fix` the golden specs
report `175 examples, 0 failures, 12 pending`; in a real clone of the same commit they report no
pending. The comment directly above that guard says *"a skipped guard looks exactly like a passing
one"*.

Every session in this project has worked in a worktree. G7's reference half has therefore been
reporting green without running, on the branch all the work happens on. CI clones rather than creating
a worktree, so CI is unaffected — which is why nobody saw it.

**Fix:** `File.exist?` rather than `File.directory?`, plus a self-test that the guard can fail.
**Recommendation: do it before the next task that touches a kernel file, and independently of Phase 6.**
**Decision:**

### 24. A my-page report widget's settings cannot be reached once it renders — **ANSWERED 2026-12-21 (Jan)**

**MEASURED on a rendered `/my/page`.** With a resolving widget, `settings[report_by_issues]` appears
nowhere on the page: `app/views/my/blocks/_report_by_issues.erb` renders the settings form only in
its UNRESOLVED branch. So an owner who picked the wrong template, the wrong query or — since T-52 —
the wrong project can only delete the block and start again, and
`UserPreference#clear_unused_block_settings` throws the other two settings away with it.

This is T-26a behaviour rather than T-52's, and T-52 is what made it matter: a template picked once
is rarely wrong, a project bound is a thing people change. T-52 closed the same dead end for the
*unavailable* case (the form renders under the notice) and left this one open.

**Redmine's own answer is on the same page.** `app/views/my/blocks/_issues.erb` renders the block AND
a hidden settings panel, toggled by an Options gear in `.contextual`:

```erb
<div class="contextual">
  <%= link_to_function l(:label_options), "$('#<block>-settings').toggle();", class: 'icon-only icon-settings' %>
</div>
...
<div id="<block>-settings" style="display:none;"> ... form ... </div>
```

**Options.** 1. Adopt core's pattern on both report blocks. 2. Leave it, and say so in the user guide.

**Recommendation: 1**, as its own small task. It is not folded into Phase 6 for one concrete reason:
it changes the chrome of a widget that already renders, on four Redmine branches, and this session
can only execute 5.1 — `link_to_function` is core API whose availability across 5.1 → 7.0 has not
been verified here, and CLAUDE.md §4 says to read that rather than assume it.

**Decision:** the gear on every configured report block, as option 1, but the form is fetched on
click (`ReporterDashboards::MyPageController#report_settings`) instead of rendered hidden, as the
project dashboard does: hidden, it put the query, template and project lists on every view of My page.

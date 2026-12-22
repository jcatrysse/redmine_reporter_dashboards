# User guide

For people who use dashboards and reports. If you write templates, read
[Template authoring](template-authoring.md) next. If you install and configure the plugin,
read the [Administrator guide](admin-guide.md).

- [Where everything lives](#where-everything-lives)
- [Project dashboards](#project-dashboards)
- [Report templates](#report-templates)
- [Reading a report](#reading-a-report)
- [Mailing a report once](#mailing-a-report-once)
- [Scheduled reports](#scheduled-reports)
- [Share links](#share-links)
- [Import and export](#import-and-export)
- [When something goes wrong](#when-something-goes-wrong)

## Where everything lives

**Project → Settings → Reports and dashboards** (called **Reports** when the project has no
dashboard module) is the one place that lists all of it: the
report templates you can see, the schedules with a warning if the scheduler is not running,
and small links to **Sent reports** and **Import a template**. The lists load when you open
the tab, so Project settings itself stays fast. It appears as soon as you hold any one of the
three permissions it covers (viewing reports, viewing schedules, sending reports by mail), so
a role that may only watch schedules run still gets it. In a project without the reports
module there is no such tab. Dashboard tabs are managed on the dashboard itself.

The dashboard itself stays where it is: **Project → Project dashboard** in the project
menu, because it is something you read rather than something you configure.

## Project dashboards

**Project → Project dashboard.** If you do not see the link, the module is off for that
project or your role lacks the permission: ask an administrator.

A dashboard has tabs, and each tab holds widgets arranged in rows.

### Adding and arranging widgets

Press the settings icon to open the configuration panel.

- **Add** a widget from the picker. Each widget has its own settings, an issue query, a
  report template, a row limit, a column list.
- **Change** a report widget with the settings icon in its own corner: another template,
  another query, or the extra lists of a template that has them. **Save** keeps the widget and
  its place; **Cancel** closes the settings without saving. Only those who may manage the
  dashboard see the icon. Report widgets on My page have the same icon.
- **Up / down** moves a widget to the row above or below. If that row is empty it splits
  onto a new line of its own; if not, it joins the widgets already there.
- **Left / right** reorders a widget inside its row.

There is no drag-and-drop. The buttons work the same on every supported Redmine version.

### Available widgets

| Widget | Shows |
|---|---|
| Issues | A filtered issue list from a saved query |
| Report | One of your report templates, rendered in place |
| Activity, Calendar, News, Documents, Time log | The Redmine pages you already know |

A **Report** widget needs a template you are allowed to see. If the picker is empty, either
the project has no templates yet, the **Reports** module is off, or every template there is
private to someone else. The settings form says which.

The report widget has an **Export as PDF** link that renders the same report as a document.

### Which project a report counts

Every list of a report widget, the main list and each extra list, follows one rule:

1. **The list's saved query belongs to a project:** that project, as Redmine's own issue list
   of that query shows it. The widget's project does not narrow it. A query of *Fase 1* on the
   dashboard of *Bouw* counts *Fase 1*.
2. **The query is "For all projects":** the project chosen for that list. Each extra list has
   its own **Project** select for this, *Same as the block* by default. It is hidden while the
   list's query belongs to a project; the settings then say *Project: … (from the query)*.
3. **Nothing chosen for the list:** the widget's project, the dashboard's own project or, on
   your own page, the widget's **Project** setting.
4. **That is empty too:** every project you can see.

Whether a project includes its subprojects is **Redmine's own setting**, not ours:
**Administration → Settings → Issue tracking → Display subprojects issues on main projects
by default**. It is on out of the box, so a report on *Bouw* also counts *Fase 1* and
*Fase 2* unless somebody turned it off. A query that filters on subprojects itself counts the
way Redmine's list of that query does.

Four things worth knowing:

- The setting is named for issues and it narrows a **spent time** report too. That is how
  Redmine itself behaves; it is not something this plugin adds.
- The query's own filters still apply on top.
- A widget with **no** saved query counts the project you are on and not its subprojects,
  whatever the setting says. That is long-standing behaviour and it is on the list to be
  made consistent.
- **On a dashboard or My page widget, a drill-through link follows the list's project.**
  Clicking a number of a "For all projects" query opens Redmine's issue list filtered on the
  projects the figure counts. A link can still be wider than its figure in three cases: a
  widget with **no** saved query links to the project's list, which includes the
  subprojects; a query that filters on the project itself as *mine* or *is not* keeps its own
  filter; and the template's own page, a PDF, mail and share links link as before, to the
  query's list without the report's project. Where the link would be too long for a browser
  (a project with very many subprojects) the number has no link. Until those are closed the
  figure is the number to trust.

The query select offers every query you can see, "For all projects" first, then per project.
On a project dashboard, which every member of the project sees, it offers **no private
queries**, not even your own, and a query visible to some roles only is marked *to these roles
only*: a reader without one of those roles sees that list as not configured. A dashboard widget
saved earlier with a private query no longer uses it: the main list then counts the whole
project, and an extra list shows as not configured until somebody picks another query.

### Report widgets on your own page

**My page → Add → Issue report** (or **Spent time report**) puts the same widget on your
personal page.

It has one extra setting the project dashboard does not need: **Project**. Your own page
belongs to no project, so by default such a widget counts **every project you can see**,
including ones that have nothing to do with each other. Choose a project and it counts only
that one.

Whether the subprojects come along depends on the same thing it depends on everywhere else
in this plugin:

- **with a saved query**, the Redmine setting above decides;
- **without one**, only the project you picked, never its subprojects.

That difference is not new and it is not specific to your page: it is how a report has always
been bounded. It is on the list to be made consistent.

If the project you picked is later closed to you, the block says so and shows no figures. It
does not quietly fall back to counting everything: you asked for one project, and a report
that silently grew because a permission was withdrawn is worse than one that stops.

### Tabs

Create, rename and reorder tabs from the same settings panel. Tabs are per project: they
are not shared between projects, and moving one does not affect anybody else's project.

## Report templates

**Project → Settings → Reports and dashboards → Report templates**, or
**Project → Report templates.**

A report template is a Liquid document that the plugin renders against the project's issues
or time entries. The list shows the templates in this project that you can see: the name, a
one-line description (the whole text on hover), the output, who may see it, and **Sharing**:
*With all projects* for a global template, *Not shared* for one of this project.

### Visibility

Every template has one of three visibilities:

| Visibility | Who can open it |
|---|---|
| **Private** | Only you |
| **Visible to roles** | Members of the project holding one of the roles you pick |
| **Public** | Anyone who can see the project's reports |

Choosing anything wider than private needs the **Manage public report templates**
permission. Without it, the field is fixed at private.

### Where a template lives

A template belongs to one project, or to all of them. On the edit page, the **Project** select
moves it to another project where you may create templates. An administrator also finds **For
all projects** at the top of that select, as on a saved query: a global template is listed in
every project, and choosing a project moves it back into one. A move is
refused while schedules, share links or dashboard blocks in other projects use the template,
because they would stop working; making it global strands nothing.

### Copying one

**Copy**, in the list or on the edit page, opens a new template filled in from the one you
copy, named "(copy)" and private to you; nothing is saved until **Create**. Copying needs the
right to edit the original, because it shows its body.

### Changing several at once

Tick templates in the list (or the box in the header for all of them) and right-click, as in
the issue list. This works on the template list page and on the project settings tab alike. The menu sets **Visible**, **Enabled** and **Project**, and deletes. **Edit**
with several selected opens a form for what a menu cannot hold, such as the roles of *to these
roles only*. Every selected template must be one you may edit, or nothing is changed; a
template that cannot move is named in the message and left where it was.

### Writing one

**New** opens the editor. It offers starters: pick one rather than starting from a blank
page; each is short and demonstrates one thing.

Three things sit under the editor:

- **Preview** renders what is in the box right now, without saving. Use it constantly.
- **The lint panel** flags problems as you go, a tag that will not resolve, an
  interpolation inside a `<script>` that is not escaped, a deprecated tag.
- **The chart form** builds a `{% chart %}` line and inserts it into the editor. It stores
  nothing; the template you save is the template you can read.

### Version history

Every save of a new body is kept as a version. **History**, on the edit page, lists the
versions with who saved each one and when, as a wiki page's history does: pick two and
**View differences**, or **Rollback to this version**, which saves that body as a new version
and keeps every earlier one. A template saved before this history existed keeps its previous
body as the first version the next time it is saved. Who may edit a template may read its
history; nobody else.

## Reading a report

Opening a template renders it. Two things above the report are worth knowing:

**Rendered as.** A report says whose access rights produced its numbers. Normally that is
you. A scheduled report says the identity its schedule was configured with, which may be
someone else.

**The query.** Most templates report on a saved issue query. If the template names one that
has been deleted, you get a message saying so rather than an empty report.

**Trusted template: runs with your rights.** A template somebody trusted runs as you: it can
read and change in Redmine what you may read and change, without asking. It has a green shield
in its heading; point at it, or tap it, to read who trusted it and when. An administrator sees
"Shown here without your rights" and a **Run with my rights** button first, which runs it as them
until the page is reloaded. A red shield with a warning sign says why a report runs locked ("Not
running as trusted").

### Two people, two sets of numbers

The same report shows different numbers to different people, and that is intended.

The *filters*, which issues the report is about, are fixed by whoever built it. The *rows*
those filters match are resolved against the person looking. A private issue you cannot see
is not counted for you and is counted for someone who can. The same applies to hidden
trackers, restricted projects, and custom fields limited to certain roles: their values land
in the no-value bucket for anyone not entitled to them, and the issues are still counted.

This is why a report never says "42 issues" as a fact about the instance. It says "42 issues
you can see".

### PDF

**Export as PDF** on any report. Charts become inline SVG and diagrams become vector
graphics, so both stay sharp at any zoom and remain selectable and searchable. Drill-through
links stay clickable in the PDF.

## Mailing a report once

**Send report by e-mail** on a report's page. This mails the report now; it does not create
a schedule.

```mermaid
flowchart LR
  A["Pick recipients"] --> B["Render once,<br/>as you"]
  B --> C{"Render OK?"}
  C -->|yes| D["Mail to everyone"]
  C -->|no| E["Nobody is mailed.<br/>You see the error."]
```

Five rules, and each is there to stop a specific accident:

- **You can only mail what you can see.** The report is produced with your access rights,
  and the mail says so. If you name issue IDs and one of them is an issue you cannot see,
  nothing is sent at all, the whole request is refused rather than quietly reporting on
  the rest.
- **The sender is this Redmine, and you are in `Reply-To`.** There is no sender field.
- **Recipients must be able to open reports in that project.** You can mail a colleague who
  could open the report themselves, and yourself. If one person in the list is not
  permitted, is locked, or no longer exists, nothing is sent.
- **External addresses are off unless an administrator enabled them** and listed the
  permitted domains.
- **Every send is recorded**: who, when, which template, which issues, which recipients.
  You see your own sends; administrators see all of them for the project.

There is a rate limit, twelve sends an hour per person by default.

If the render fails, nobody is mailed. You get the error and a correlation ID on screen.

## Scheduled reports

**Project → Settings → Reports and dashboards → Report schedules**, or
**Project → Report schedules.**

A schedule mails a report template to a list of Redmine users on a repeating day: daily,
weekly, monthly, quarterly or yearly, counted from its start date.

> **Schedules only run if an administrator has added a cron entry.** Nothing inside Redmine
> wakes the scheduler. If your schedules never arrive, that is the first thing to check:
> see [the administrator guide](admin-guide.md#the-scheduler-needs-cron).

### Rendered as

A schedule has no person pressing a button, so it names the identity it renders as. By
default that is you, the author. Setting it to somebody else needs the **Render reports as
other users** permission, because it means the report is produced with their access rights
rather than yours.

The mail says whose report it is, so a recipient always knows.

### Runs

A schedule's page lists its recent runs: when it fired, how long it took, how many people
received it and how many documents were attached. A failed run records why.

If a run fails, **the schedule's owner is mailed** with the reason and a correlation ID. The
recipients are told nothing: they can do nothing about it, and twenty "your report is
unavailable" notices help nobody.

### Test send

**Test send** on the schedule's page renders and mails the report to you, now, exactly as
the schedule would. It does not count as a run and does not affect the next scheduled date.

## Share links

A share link is a URL that serves one report to whoever holds it.

What it serves is a **snapshot**: a PDF rendered once, as a named person, inside exactly what
that person could see, and then frozen. When somebody opens the link nothing is queried and
no permission is resolved, because there is nothing left to decide.

```mermaid
flowchart TD
  A["Create link"] --> B["Report is rendered once<br/>and frozen"]
  B --> C["URL shown: once"]
  C --> D{"Someone opens it"}
  D -->|"live"| E["Snapshot served,<br/>access logged"]
  D -->|"expired, revoked,<br/>or out of uses"| F["Refused,<br/>attempt logged"]
```

Every link has:

| | |
|---|---|
| **An expiry** | Mandatory. There is no such thing as a link that never expires |
| **Revocation** | One click, effective on the next request. Deleting the template revokes every link to it |
| **An optional use limit** | "This works three times." Two people opening a single-use link at the same moment get one download and one refusal: never two downloads |
| **An access log** | One row per attempt, including refusals, with the time, address and browser |

**The URL is shown once, when you create it.** Only a digest of the token is stored, so
nobody, not an administrator, not someone with a copy of the database, can read an
existing link's URL back out. If you lose it, make a new one and revoke the old one.

**Opening the link moves the reader to an address without the token.** That address works only
in the browser that opened the link, and expiry, revocation and the use limit still apply
every time it is opened. To give the report to someone else, send them the link itself.
Opened in another browser, or after the browser was closed, the address asks the reader to open
the link again. The link needs a browser that accepts cookies: a script or download tool has to
keep the cookie and follow the redirect.

### Private and public links

A link is **private** by default: the holder still has to be signed in to Redmine. Forwarding
the mail one more time does not turn it into a public URL.

A **public** link is a separate decision and a separate permission. It is reachable by anyone
at all, with no account, including on an installation that otherwise requires login.

Both kinds serve a snapshot, so "public" never comes to mean "visibility check skipped".

### Who can do what

| Permission | Allows |
|---|---|
| **Create report share links** | Make a link to a report you can already open |
| **Make report share links public** | Additionally tick "public" |

Revoking is not a permission: a link can be revoked by whoever created it, by the template's
author, and by administrators.

> **One practical warning.** A use limit counts opens, and mail security gateways commonly
> fetch links before the recipient sees them. If you mail a `max_uses: 1` link, the scanner
> may consume it. Use a limit of 2 or more when a link goes through e-mail.

## Import and export

**Export** on a template downloads it as a file. The templates list can export all of them
as one bundle.

**Import**, under the template list, reads such a file back, with one template or several.
It first shows the plan: for each template whether it will be created, overwritten, created
under a new name or skipped, and its linter findings. Choose what happens when a name is
taken (skip, which is the default, a new name, or overwrite) and, as an administrator,
whether the templates go into this project or are for all projects. If you may publish
templates there, you also choose whether the new templates are visible to you only or to any
users; the file never decides. Nothing is written until you press **Import**; the page then
says what was done. New templates are yours; an overwritten template keeps its author and
visibility, and its previous body stays in its history.

This is how you move a report between a test and a production Redmine, and how you keep one
in version control alongside your own code.

## When something goes wrong

A failed report is **always** a visible failure, never a report with holes in it. You get a
diagnostics panel naming what happened and a **correlation ID**.

Quote that ID when you ask for help: it appears in the server log, in the audit row for a
mail send, and in the run row for a schedule, so it ties the three together.

Common cases:

| What you see | Usually means |
|---|---|
| "The query this report uses no longer exists" | The saved query was deleted. Edit the template to point at another |
| A report with zeros in it | You cannot see the issues it covers, or the filters match nothing |
| "Refused: … is not on this server" | The template references an image or stylesheet from another host, and the asset policy forbids fetching it. See [assets](admin-guide.md#where-a-reports-images-and-stylesheets-come-from) |
| A diagram shown as text, marked undrawn | The PDF engine cannot run modern JavaScript. An administrator needs to switch engines |
| A report that is too large | The template exceeded a limit: issue count, output size or execution time. The message names which |

# Administrator guide

Installing, configuring and operating the plugin.

- [Install and upgrade](#install-and-upgrade)
- [Uninstalling](#uninstalling)
- [Modules and permissions](#modules-and-permissions)
- [PDF rendering](#pdf-rendering)
- [Where a report's images and stylesheets come from](#where-a-reports-images-and-stylesheets-come-from)
- [The scheduler needs cron](#the-scheduler-needs-cron)
- [Retention and cleanup](#retention-and-cleanup)
- [E-mail settings](#e-mail-settings)
- [Migrating from `redmine_reporter`](#migrating-from-redmine_reporter)
- [Rake tasks](#rake-tasks)
- [Troubleshooting](#troubleshooting)

## Install and upgrade

```bash
cd {REDMINE_ROOT}/plugins
git clone https://github.com/jcatrysse/redmine_reporter_dashboards.git
cd {REDMINE_ROOT}
bundle install
bundle exec rake redmine:plugins:migrate RAILS_ENV=production
```

Restart Redmine. Upgrading is the same: pull, `bundle install`, migrate, restart.

**Both plugins can be installed at once.** Every table this plugin adds is prefixed
`reporter_dashboards_` and every model is namespaced under `RedmineReporterDashboards::`, so
nothing collides with `redmine_reporter`'s tables or classes. Install this alongside your
existing setup and compare the two before committing to a migration.

### Supported versions

| Redmine | Rails | CI Ruby |
|---|---|---|
| 5.1 | 6.1 | 3.2 |
| 6.0 | 7.1 | 3.3 |
| 6.1 | 7.2 | 3.4 |
| 7.0 | 8.1 | 4.0 |

| Database | |
|---|---|
| PostgreSQL 16 | Tested against a real server in CI |
| MySQL 8.0 | Tested against a real server in CI |
| MariaDB 11 | Tested against a real server in CI, with one limitation below |
| Anything else | Not supported. The aggregation tags log one line and return empty rather than guessing at date formatting |

Supported means: exercised by `.github/workflows/ci.yml` on every push. `requires_redmine`
is set to 5.1 to match this table.

### MariaDB and `group_by: age`

Two things to know if you run MariaDB, both narrow:

- **A measured age axis needs three boundaries or fewer.** `group_by: age` with
  `measure: sum`, `avg` or `distinct` reads its result through a column alias, and MariaDB
  truncates column labels at 256 characters. Past roughly four age boundaries the buckets
  collapse into `(none)`. Plain counts are read by position instead and are correct at any
  boundary count.
- **`ONLY_FULL_GROUP_BY` rejects the age dimension.** It is not in MariaDB's default
  `sql_mode`, so this only bites where a DBA turned it on. The block renders empty with the
  error in the log; nothing returns a 500. Group on something else, or drop
  `ONLY_FULL_GROUP_BY` for that server.

PostgreSQL and MySQL 8 are unaffected by both.

### MySQL and MariaDB: load the time zone tables

Reports count a timestamp on the day it has in the reader's own time zone. MySQL and MariaDB
need their time zone tables for that, and a server can be installed with those tables empty.
Then every report counts in UTC, and the page says so. PostgreSQL needs nothing.

Check it; `NULL` means the tables are empty:

```sql
SELECT CONVERT_TZ('2020-01-01 00:00:00', '+00:00', 'Europe/Brussels');
```

Load them once, as a database administrator on the database server, and restart Redmine, which
remembers the answer:

```bash
mysql_tzinfo_to_sql /usr/share/zoneinfo | mysql -u root -p mysql
```

On MariaDB the same tool can be named `mariadb-tzinfo-to-sql`. The plugin's test suite needs the
tables too: five unit tests fail on MySQL without them.

## Uninstalling

```bash
bundle exec rake redmine:plugins:migrate NAME=redmine_reporter_dashboards VERSION=0 RAILS_ENV=production
```

That removes every table the reporting schema adds: templates, version history, schedules,
runs, recipients, stored documents, share links and their access logs, and what readers saved
in report blocks, with their indexes,
and the plugin's row from `schema_migrations`.

**It leaves `reporter_project_tabs` in place.** That is where your project dashboards live:
their tabs, layout and widget settings. It has no export path, so a rollback that dropped it
would destroy something you could not get back. Reinstalling adopts it again with the
dashboards intact. If you genuinely want it gone, drop it by hand after taking a backup.

The up → down → up cycle is exercised in CI on all four Redmine branches and all three
databases.

## Modules and permissions

There are two modules, because "we want dashboards, not the reporting surface" is a real
answer.

### The project settings tab

**Project → Settings → Reports and dashboards** (**Reports** when the project has only the
reports module).

One tab, covering both modules: the **report templates** list and the **schedules** list
(with the scheduler warning), a small link to **Sent reports**, and one to **Import a
template**. There is deliberately no link to the project dashboard here: the dashboard is a
menu item, this is where things are configured. A project with the dashboards module only has
no such tab: its dashboard is managed on the dashboard itself.

The tab is a **remote tab**, the mechanism core uses for an issue's time-entries and
changesets tabs. Redmine renders every settings tab's content on every visit to Project
settings, so two full lists in a plain tab would be paid for by everyone who opens that page.
Instead Project settings renders an empty container and the lists are fetched when the tab is
opened (`GET /projects/:id/reporter/settings_tab`). That fetch is authorized by the same two
permissions below, and each section still needs its own: nobody gains or loses access. Without
JavaScript the tab link opens the same content as a page of its own.

`manage_reporter_project_tabs` does not open Project settings: the dashboard tabs are added,
renamed, reordered and deleted on the dashboard itself. A role holding it and one of the
permissions below also reads the number of dashboard tabs in this tab.

**Two permissions open it, and each of them therefore also opens the project settings
page:** `view_reporter_dashboards_reports` and `view_reporter_dashboards_schedules`. That is
worth knowing when you read a role: granting one of the two lets that role open the project
settings page, where it sees this tab and nothing else: core's own tabs each require their own
permission. The *Sent reports* link in the tab needs `mail_reporter_dashboards_reports` and
`view_reporter_dashboards_reports`, as the page behind it does.

Both are `read` permissions, so on a **closed** project the tab, and with it Settings, still
opens for them. The content is read-only, which is the point. Whoever holds neither of the two
gets no Settings from this plugin on a closed project.

### Project dashboard

**Project → Settings → Modules → Project dashboard.**

| Permission | Allows |
|---|---|
| `view_reporter_project_page` | View the dashboard |
| `manage_reporter_project_page` | Add and rearrange widgets |
| `manage_reporter_project_tabs` | Create, rename and reorder tabs |

The first visit creates a default tab.

### Redmine's context menu in a report

A report on the project dashboard or on My page can open Redmine's own issue context menu
on a right-click (see the template authoring guide). It is **Redmine's menu for the signed-in
reader**: the same actions as the issue list, offered by Redmine's own controller, so no setting
and no permission here changes it. Delete is not offered on a dashboard, because Redmine only
offers it on the issue list. A reader without edit rights gets the reduced menu. Anonymous
readers, share links, PDFs and the template page get no menu, and the report shows its own.
It needs Redmine's `context_menu.js`, which both pages already load; a theme that removes it
makes every right-click answer "not shown".

Residual risks, stated plainly. A report is code, and it chooses which issue ids and which point
it asks for. The menu is held back from the pointer for half a second after it appears, and a
report can only ask during a click or key press the reader made in it, but a report that
deliberately places an entry such as a status change under a reader's pointer and waits for a
careless click is not impossible; the reader still acts with their own permissions only, and
Redmine's own menu is the one that decides what exists. The report's `shown` answer also tells it
whether Redmine accepted the ids it sent, so a malicious report could probe which issue ids a
reader can see, at a few requests per second and only while the reader keeps clicking in it.
Treat templates from sources you do not trust accordingly.

### Reports

**Project → Settings → Modules → Reports.**

| Permission | Allows |
|---|---|
| `view_reporter_dashboards_reports` | See the templates a project offers, open one, download its PDF |
| `add_reporter_dashboards_templates` | Create a template |
| `edit_own_reporter_dashboards_templates` | Edit and delete the templates you authored |
| `edit_reporter_dashboards_templates` | Edit and delete any template in the project |
| `manage_public_reporter_dashboards_templates` | Give a template a visibility wider than yourself |
| `trust_reporter_dashboards_templates` | Trust a template of the project and revoke that trust (see [Trusted templates](#trusted-templates)) |
| `mail_reporter_dashboards_reports` | Send a report by e-mail |
| `view_reporter_dashboards_schedules` | See schedules and their run history |
| `manage_reporter_dashboards_schedules` | Create and edit schedules |
| `render_reporter_dashboards_reports_as_others` | Set a schedule's render identity to somebody else |
| `share_reporter_dashboards_reports` | Create share links |
| `publish_reporter_dashboards_reports` | Make a share link public |

### Administration → Reports

**Administration → Reports** (administrators only, no permission to grant) shows the plugin
across every project on one page, in four tabs, each paginated and narrowed by one project
filter:

- **Report templates**: project or *Global*, visibility, author, last update, and where each
  is used (project dashboard blocks, schedules, share links that still work). **Global
  templates are created and edited here**, in the same editor as a project template, or from
  any project with **For all projects** chosen in the **Project** select; the preview asks which
  project to take its data from. Choosing a project in that select moves a template into that
  project. A project template opens on its project's page.
- **Report schedules**: recipients, repeat, next and last run, consecutive failures, enabled.
  **Disable** pauses a schedule and **Activate** resumes it (the schedule's own *Enabled*
  setting; a resumed schedule runs from its next occurrence and does not catch up). **Delete**
  removes it with its run history.
- **Sent reports**: every ad-hoc report mail, with its recipient count and how many were
  external addresses. Read only.
- **Share links**: creator, public or not, expiry, opens, state. **Revoke** stops a link, the
  same as on the project page.

With trusted templates switched on, the **Report templates** tab also shows who trusted each
template, when and which saved version, a **Trusted only** filter, and **Revoke trust** per
row.

My-page widgets are not counted under "where used": they live in each user's preferences.

### Two permissions that deserve a second look

**The four authoring permissions execute code.** A template is Liquid that runs on your
server: whoever can write one can make the application do what that template says. Treat
granting one the way you would treat giving somebody a shell. Redmine will not offer these
to the *Anonymous* or *Non-member* role, and they are not permitted in a closed project.

The permission labels on the roles screen are short and carry no warning (*Create report
templates*, *Edit own report templates*, *Edit all report templates*, *Manage public report
templates*). That is a decision of 2026-12-12; the template editor states the warning to the
author, and **Roles and permissions** is where you see who holds these permissions.

**What a template author can do to the people who read the report.** On screen a report runs
in a locked frame (`sandbox="allow-scripts"`, no same-origin, and a Content-Security-Policy that
gives scripts, styles, images and fetches no network access; only fonts load, from the plugin's
own font route). It cannot read Redmine's cookies or call
Redmine as the reader. It **can** send the reader to another site: no sandbox token or CSP
directive stops a frame navigating itself (CSP's `navigate-to` is implemented in no browser), and
the address can carry what the report shows. Measured on 2026-12-12 in Chromium: a script in the
report set the frame's location to an outside host with the page text in the query string, and
that host received it. So whoever holds an authoring permission can collect what each reader of
their report sees. Since 2026-12-12 this is limited to authors: everything a template prints is
HTML-escaped, so a subject, note or custom field value written by a ticket user is shown as text
and cannot run (it could before; see the CHANGELOG). The remaining risk was accepted on that
date; a navigation guard was not built, because it cannot stop the first request.

**`render_reporter_dashboards_reports_as_others` grants access to everything that user can
see.** It lets somebody schedule a report produced with a colleague's access rights and
mailed to themselves. Grant it deliberately.

### Trusted templates

Off by default: **Administration » Plugins**, **Configure** on the row *Redmine Reporter
Dashboards plugin*, tab **Trusted templates**, **Allow trusted templates**, then **Apply**. Off,
there is no trust anywhere in the interface, and trust given earlier is kept but ignored.

**What it does.** On screen, a trusted template's report runs with the reader's own Redmine
session instead of in the locked frame described above. Its scripts can open the Redmine pages
the reader can open, read them, and submit Redmine's forms as the reader, without asking the
reader. Redmine's own permissions still decide: what the reader may not see or change, Redmine
refuses. The report's own requests go to this Redmine only. A template is never trusted for an
anonymous reader.

**An interface, not a report.** A template that was trusted is a screen in Redmine, not a
report: it is not made into a PDF, sent by mail, sent on a schedule or shared by link. Those
actions are not offered for it, and Redmine refuses them when asked anyway, with a line in the
log. This holds from the moment it is trusted, also while the trust is not in force and after a
saved change or a move removed the trust. Schedules and share links made before it was trusted
stay, and are refused when they run or are opened: the schedule's owner gets the failure mail
and the schedule list marks the schedule "Not sent: trusted template"; somebody opening the
share link reads that the report is no longer shared. Only **Revoke trust** by hand makes the
template a report again, and its schedules and share links work again without anything else to
switch on. The **Revoke trust** buttons are shown only while *Allow trusted templates* is on.
While that setting is off the trust is ignored, so the template is a report again until the
setting is turned back on.

**Who may trust.** Administrators, every template. Project members whose role has *Trust report
templates*, the templates of their own project. Global templates, administrators only. The
template's current project counts: once it is moved, members of the project it left may no
longer trust or revoke it. Trust is given on the template's page, or in **Administration »
Reports**. Whoever may trust a template may also revoke its trust.

**What keeps it trusted.** The trust is pinned to the template as it was trusted: its content
and settings, its roles, and the asset settings it loads with (see the security note). Any
saved change removes the trust, also a change by an administrator, whatever the way it is saved:
the editor, the template list's context menu, **Rollback to this version** in its history, an
import over it, or a script run with `rails runner`. Moving the template to another project
always removes it, also with **Stays trusted** ticked. A change written around a save (SQL,
`update_column`, or new roles assigned to a saved template in a script) records no revocation,
but the trust no longer matches the template and is not in force. The template stays an interface until somebody revokes the trust. Somebody who may trust sees a **Stays trusted** box when saving;
ticked, the editor first shows the changes since the trusted version and keeps the trust only
when that person saves again. Every trust, kept trust and revocation is listed under **Trust
history** on the template's **History** page, with who, when and which saved version, the last
100, while the setting is on. That page needs the right to edit the template: a member who may
trust but not edit does not see it. **Trust** on a template's page trusts the template as that page
showed it: if somebody saved it in the meantime, you are asked to look again. Administration »
Reports offers only **Revoke trust**; a global template is trusted from its editor there.
Readers see a green shield in the report's heading; its tooltip says "Trusted template: runs with
your rights", with who trusted it and when.

**Administrators** first get the locked frame and a **Run with my rights** button above the
report ("Shown here without your rights"). It runs that one report trusted for this page visit
only; a reload shows it locked again. An administrator's session is the one that can change
everything in Redmine, users, roles and settings included, so running a template with it is the
administrator's choice each time, not something a project member's trust decides for them.

**Redmine's API and the API key.** Redmine answers its REST API (the `.json` and `.xml`
addresses) by API key, never by the session cookie, so a call that carries only the reader's
session is anonymous. That does not keep a trusted template out of the API: while the REST
API is on, it can read the reader's API key from Redmine's own pages, as the reader can, and
use the API with the reader's rights. Sudo mode asks for the password before the key is shown,
but not in the minutes after the reader logged in or last used a page that asks for it, and
requests to the API itself are never asked for it. Count the API as reachable by a trusted
template, like every page the reader can open. With the REST API off, Redmine answers an API
call as Anonymous: with a 403, or, on a public project while *Authentication required* is off,
with what Anonymous may see.

**Before you click Trust.** A trusted template can do anything the person reading it can do in
Redmine. Check:

- the whole body, scripts included: what each script reads, what it changes (a form it posts, a
  request that is not a plain read), and what it opens;
- every file it loads that is not pinned: attachments and the plugin's own files run with the
  trust;
- that text written by others never goes through `| raw`;
- who will read it: its visibility and roles, the members of its project, and administrators
  who choose **Run with my rights**;
- who wrote it, and whether you would let that person act in the name of all those readers.

**Security note.** Trusting a template gives its content the rights of every person who reads
it. Before you switch this on, know what that means:

- Trust only a template whose content you have read, and only for authors you would let act
  in your name. A project manager who trusts a template gives it the rights of every reader of
  that project, administrators included when they choose Run with my rights.
- For a trusted template the frame is no boundary. A trusted frame can reach the Redmine page
  around it, and browsers warn about exactly this combination. What protects your readers is
  the trust decision and the pinning above, not the sandbox.
- Keep text written by others escaped. Everything a template prints is escaped by default;
  a trusted template that marks issue text or notes as raw HTML would run that text with each
  reader's rights.
- The report's own requests cannot reach other hosts, but through the page around it, by
  navigating or by opening a window, a trusted report can still send what the reader may read
  to another site.
- The trust also covers the **External scripts** settings and this Redmine's own address
  (host name and protocol in Administration » Settings), whose files the Redmine and External
  policies fetch: changing the asset policy, a host, a pin or that address leaves every
  trusted template not in force (Administration » Reports shows "Not in force") until it is
  trusted again.
- Files a trusted report loads: images, stylesheets and fonts from this Redmine itself, under
  its own address, need nothing, though they can change how the report looks without anyone
  trusting it again. Scripts and SVG images fetched from this Redmine's address, and every
  file from another host, need a pin or an `integrity` attribute; without one the report is
  shown untrusted. Attachments and the plugin's own files are read from disk, not fetched,
  and need nothing: a script in an attachment the template loads runs with the trust, so
  look at it before you trust the template.
- When a trust is recorded but not in force, a red shield in the report's heading (on the
  template's own page, under the title) tells a logged-in reader why, in its tooltip: the
  template, its asset settings or this Redmine's address changed without a save that removed
  the trust, whoever trusted it may no longer trust, or it loads a file without a pin. For
  whoever may trust the template the shield is a link to it. After a save removed the trust, or
  with the setting off, there is no shield.
- A trust is in force only while whoever gave it may still trust: a locked account, or a role
  that lost *Trust report templates*, leaves the trust recorded but not in force. So does
  closing the project of a template a project member trusted, because Redmine grants no
  write permission in a closed project; a trust an administrator gave stays in force.
- Keep Redmine's **sudo mode** on (`sudo_mode` in `config/configuration.yml`, on unless it is
  set to false). Redmine then asks for the password again before the API key is shown or
  users, roles or settings are changed, but not in the minutes after logging in or after a
  page that asks for it was last used, and never for a request to the API itself. Outside
  those minutes it stops a trusted template from reading an administrator's key or changing
  settings through the pages; it does not stop what a key already read can do. The settings
  tab warns while sudo mode is off.

### After a fresh install, check who can author

This plugin never grants a permission to a role. But **Administration → Settings → Load the
default configuration** creates a *Manager* role holding every permission it can give,
including a plugin's. On a fresh Redmine that already has this plugin installed, *Manager* may
have come out with the authoring permissions that nobody chose. Check them in **Roles and
permissions**.

**Administration » Reports** warns above the templates, in one line each, about two cases only:

- a built-in role (*Non member*, *Anonymous*) holds a permission to write templates, here or in
  `redmine_reporter`. That lets people who are not members of the project run code on the
  server;
- a role holds `redmine_reporter`'s *manage_report_templates* and none of this plugin's
  permissions to write templates. Those people wrote templates in the old plugin and cannot
  here until you grant one.

A grant outlives the plugin that registered it: nothing in Redmine prunes `roles.permissions`
when a plugin is removed, so the second warning can name a role on an installation where
`redmine_reporter` is long gone.

### Widget settings

Widget settings are validated before they are stored. A value that is not of the expected
shape is dropped rather than saved, with one line in the log naming the widget and the
setting. Widgets contributed by other plugins keep working; their setting names are accepted
as bounded values.

Every configured report block has an Options gear: on a project dashboard for whoever may
manage the dashboard, on My page for its owner. It changes the template and the query in place.

A report template can declare up to five **extra lists** (build H2). The settings of a block
with such a template get one saved-query picker per list, stored as `query_id_<list name>`
(and `proj_id_<list name>` for the list's project) and validated like the main query picker.
After a change to a template without that list the stored values stay but nothing reads them;
a template that declares a list with the same name finds its choice again. A query that is
deleted or that the viewer may not see is treated as not chosen: the list renders empty with a
notice. Migration 013 adds the one nullable column that holds the declarations; it reverses
with the others.

## PDF rendering

**Administration » Plugins » Redmine Reporter Dashboards** has three tabs: **PDF**, **External
scripts** and **Mail**. One Apply saves all three.

The **PDF** tab carries the engine selection and the **Engine check**: the last result of the
preflight for the engine the reports use, its version and when it ran, with **Check again**,
which runs it now. **Details** opens the checks and the result as JSON, for a bug report.
**Engines compared** opens a table generated from `config/capabilities.yml` that says, per
engine, in words, whether it needs a service, whether it works offline, what it needs installed
and what it cannot do.

What the one-line hints on that page leave out:

- **Engine choice.** The selection applies to every report on the installation, unless a
  template names its own engine: a document's own requirement outranks this setting, so
  existing templates render exactly as they did. An engine that needs a service is never
  chosen for you; choosing it here is how it gets chosen. Its address and credential live in
  Redmine's environment, not on this page, because the settings table is neither encrypted nor
  hidden from anyone who can read it.
- **Engines the catalogue cannot describe** (an adapter another plugin registered) are offered
  by id and shown as undescribed. If `config/capabilities.yml` cannot be read, the page says so
  and the selection keeps working.
- **Output limits.** How much a report may print, in MB: **Output limit of a block** for a
  dashboard or My page block and for a preview (default 2, at most 32), and **Output limit of
  a report** for a report page and its PDF (default 16, at most 128). A report over the limit
  is not shown; the reader gets one sentence that names the limit and says an administrator
  can raise it. Raise it when a block must list a large query, for example an interactive
  issue list that filters only the rows it printed. The limits on rendering work rise in the
  same proportion. A value that is not a whole number, or is outside those bounds, is not used:
  the default applies and the page lists the value under a warning.
- **Batch limits.** **Documents per report** bounds a report that makes one document per record
  (default 50, at most 500). Over it the report is refused before anything is made, on the page,
  in a mail and in a schedule alike, and the message names both numbers. **Time limit of a
  report** is for making all PDF documents of one report, in seconds (default 300, from 10 to 3600);
  past it the documents already made are kept and the rest are reported as out of time. Raising
  either one keeps a web worker busy for longer, and a web server or proxy with a shorter
  timeout still ends the request first. The memory limit of one run (128 MB) does not change
  with them.

```mermaid
flowchart LR
  T["Template"] --> S["Visible scope<br/>for the render identity"]
  S --> A["SQL aggregation"]
  A --> L["Liquid render"]
  L --> H["HTML"]
  H --> E["PDF engine"]
  E --> P["PDF"]
```

| Engine | Needs | Notes |
|---|---|---|
| **Chromium (CDP)** | A Chromium or Chrome binary on the Redmine host | The default. Started by the plugin, no service to run |
| **Gotenberg** | A container you deploy and maintain | Network-isolated rendering. Never selected automatically |
| **wkhtmltopdf** | The binary | Migration compatibility only. Cannot run modern JavaScript, so charts and diagrams degrade |

An engine that needs a service is never selected for you. If you want Gotenberg, deploy it,
give the plugin its endpoint, and select it. The plugin does not check that container for known
vulnerabilities: whoever runs Gotenberg keeps it up to date.

### Setting up Gotenberg

1. **Start the service.** `docker-compose.gotenberg.yml` in this plugin is a complete example:
   non-root, read-only, no network access of its own and the login switched on. Give it a user
   name and a password of your own:

   ```bash
   export GOTENBERG_USERNAME=reporter GOTENBERG_PASSWORD='<a long random value>'
   docker compose -f docker-compose.gotenberg.yml up -d
   ```

2. **Tell Redmine where it is**, in the environment of the Redmine process:

   | Variable | Value |
   |---|---|
   | `RRD_GOTENBERG_URL` | The address, for example `http://gotenberg:3000`. There is no default |
   | `RRD_GOTENBERG_USERNAME` | The same user name as the service has |
   | `RRD_GOTENBERG_PASSWORD` | The same password |

   **Set them for cron too.** The scheduled reports run in a process of their own; without the
   variables every schedule fails with *no address is configured*. Restart Redmine afterwards.
3. **Choose `gotenberg`** as the render engine on the PDF tab, press **Apply**, then **Check
   again**. The status line names the version it found.

**Network.** Only Redmine has to reach the service, on its port 3000, and the service has to
reach nothing: a report arrives with its images and scripts included. With Redmine in Docker, put
both on the same network and publish no port. With Redmine outside Docker, publish the port on
`127.0.0.1` only and set `internal: false` on the network; the file says how. Port 3000 is often
in use on a Redmine host, so publish another one there, for example `127.0.0.1:3005:3000`. On
another machine, use `https://` through a reverse proxy: over plain `http://` the password and the
reports are readable on the way. The plugin does not use `HTTP_PROXY` for this address.

**Version.** Gotenberg 8 and 9 both work; the example uses 9.17.0. Version 8 gets no more
releases after 8.40.0, so its built-in browser gets no more security fixes. The flags changed
between the two: a version 9 container does not start with `--pdfengines-disable-routes`, so take
over the `command:` of the example when you upgrade. To see what runs:

```bash
curl -u reporter http://127.0.0.1:3005/version
```

To update, change the image in the compose file, run `docker compose ... pull` and `up -d`, and
press **Check again**.

**The login is required.** The check fails when no user name and password are set, and also when
the service prints without them. `/health` answers without a login, so it proves nothing.

**When Gotenberg is down**, a PDF, a mail and a schedule fail with a message; the plugin does not
switch to another engine by itself. With Chromium installed on the Redmine host as a reserve,
choose `chromium_cdp` on the PDF tab and press **Apply**; that works at once, without a restart.

### Page header and footer, and templates that draw late

Two behaviours of the PDF path that a template author can now rely on:

- **Page header and footer.** Each template has two plain-text fields, printed on every page
  by the engine (`Page {{page}} of {{pages}}` and similar). They need migration 011, so run
  `rake redmine:plugins:migrate NAME=redmine_reporter_dashboards RAILS_ENV=production` after
  upgrading; until then the form does not show the fields and no template prints any.
  They are printed inside the page margin, so a template with very small margins loses them.
- **Waiting for a template's own JavaScript.** A document that loads the readiness shell
  (every `{% chart %}` does, and a template author can load it too) is now printed only after
  it says it has finished drawing, for at most 10 seconds. After that the PDF is printed with
  what exists and carries a `readiness_timeout` degradation. A document without the shell is
  printed as soon as it has loaded, exactly as before, so ordinary reports are no slower.
  If reports with charts now take longer than they did, that is the wait doing its job; the
  slow part is the chart, and the render log line `gave up waiting` names the page that
  never finished.

### The public font route

`GET /reporter_dashboards/fonts/:file` serves the four Noto Sans `.woff2` files that Redmine 7
itself ships in `app/assets/fonts/`, so that the on-screen report frame can be set in the same
typeface as the rest of Redmine. Nothing is copied into the plugin.

- **It is public.** There is no login, no session and no permission check, and that is
  deliberate: the same bytes are already public under `/assets` on every Redmine, including
  one that requires login, and the frame that asks for them is sandboxed and sends no
  cookies.
- **It answers `Access-Control-Allow-Origin: *`.** The report frame is a sandboxed `srcdoc`
  iframe whose origin is opaque, so every font request it makes is a cross-origin request.
  Redmine's own `/assets/*.woff2` carries no such header, which is why a route of its own
  exists. The header is on these four files and on nothing else.
- **It serves only a fixed list.** The file name in the URL is a key into that list; any other
  name is a 404, and the path on disk never comes from the request.
- **Cache:** `public, max-age=31536000` (one year), `X-Content-Type-Options: nosniff`.
- **Behind a reverse proxy,** let this path through unchanged and do not add authentication
  to it or strip the `Access-Control-Allow-Origin` header. If you do, the report still works;
  the text falls back to the next font in the frame's font stack.

### Check that rendering actually works

```bash
bundle exec rake reporter_dashboards:render:preflight RAILS_ENV=production
```

The same diagnostic runs from **Check again** on the PDF tab of the plugin settings, for anyone
without a shell; it checks the engine the reports use, and the rake task checks every installed
engine. Since round 4 there is no Administration menu item for it; an old bookmark to
`/admin/reporter_dashboards/preflight` opens the PDF tab.

It does not look at the filesystem. It renders a real probe document through every installed
engine and reads the result back out of the PDF: does a page break produce a second page, is
the `Page 1 of 2` footer numbered, are backgrounds printed, does an inline image decode to
the colour it was, does JavaScript run, does the readiness shell load.

**The failure this catches is "the container is healthy but every PDF silently loses its
assets".** Nothing is down, the binary is present, the bytes come back, the file opens: and
the reports are missing their images. `File.exist?` answers yes to all of it, and nobody
notices until somebody reads a quarterly report a quarter later.

Three things about the output:

- **A Redmine-hosted image is reported as an expected failure.** Under the default asset
  policy the renderer has no network access, so `<img src="https://your-redmine/…">` cannot
  load. That is its own state and does not make the run red.
- **`poppler-utils` is optional, and its absence is a skip, not a pass.** Without
  `pdfinfo` / `pdftotext` / `pdftoppm` the preflight can only report that bytes came back,
  which is exactly the check that was already passing while every report lost its images. It
  names the package and reports the run as incomplete.
- **Exit codes**, so it can be a deploy step:

  | Code | Meaning |
  |---|---|
  | `0` | Everything that ran passed |
  | `1` | At least one check failed |
  | `2` | Nothing was verified: no engine registered, the id you named does not exist, or every engine needs a service and none is selected |

`RRD_ENGINE=<id>` limits it to one engine. `RRD_FORMAT=json` prints the report as JSON.

## Where a report's images and stylesheets come from

A PDF is produced by handing a document to a rendering engine. Something has to obtain the
images, stylesheets, fonts and scripts that document points at, and there are only three
ways: embed them, send them alongside, or let the engine fetch them. Only the third needs
network access, and by default the plugin does not use it. These settings are on the
**External scripts** tab of the plugin settings.

| Asset policy | Local files | URLs on this Redmine | URLs anywhere else |
|---|---|---|---|
| **Bundled** (default) | Embedded | Mapped back to the file on disk and embedded | **Refused, naming the URL** |
| **Redmine** | Embedded | Read from disk where possible, otherwise fetched | Refused |
| **External** | Embedded | As above | Fetched, from the hosts you list |

The asset settings on the plugin page, in full: the policy says how the images, stylesheets,
fonts and scripts a report references are obtained, and it is a setting of this installation,
never of a template, so a report author cannot widen it by editing a document.

**This Redmine is never listed.** Its own address comes from **Administration » Settings »
General**: the host name and the protocol, the same two settings Redmine uses for links in
mail. Under Redmine and External, a URL on that host and port may be fetched when the host
name is a plain host name and the protocol is https. When the host name is empty or not a
host name (an IPv6 address, for example), or the protocol is http, nothing of this Redmine is
fetched: Redmine then works as Bundled, External fetches only the hosts you list, and the page
says which of the two applies.

**Files of this Redmine are read from disk first, in every mode.** This plugin's own files
(`/plugin_assets/redmine_reporter_dashboards/…`) and the attachment downloads the reader may
see (`/attachments/download/…`) are read from disk. Any other URL of this Redmine (a
thumbnail, an attachment the reader may not see, a file missing from disk) is refused under
Bundled, and under Redmine and External it is fetched anonymously, so it only comes through
when anonymous users may open it. Fetching refuses private and loopback addresses (10.x,
172.16-31.x, 192.168.x, 127.x, ::1 and the like) after the name is resolved. So on a
Redmine whose host name resolves to an internal address, Redmine mode fetches nothing over the
network: such a URL is refused with "resolves to a private, loopback or link-local address",
and only what is on disk is used.

**External hosts** lists the other hosts External may fetch from: one host per line, with no
scheme, port, path or wildcard, or one pinned file per line (see below):

    cdn.example.com
    https://cdn.example.com/lib.js sha384-AbC123...

Only External uses the list; under Bundled and Redmine a saved list is kept and the page says
it is not used. Several hosts on one line may also be separated by commas, semicolons or
spaces. Under
External with an empty list, only this Redmine is fetched from, and when this Redmine cannot
be fetched either, External works as Bundled; the page says so in both cases, so a
half-finished configuration cannot open network access by accident. **Embed assets up to**
is a cost setting, not a limit: above that size an asset travels alongside the document, on
engines that support it. **Refuse assets above** is a hard limit: the report is not produced,
and the failure names the asset. An image that is refused for another reason is never dropped
silently: the notice under the report names it.

**Pinning one file.** A line of External hosts may also be a full `https` URL, a space, and the
hash of the file, in the form a `<script integrity>` attribute uses (`sha256-`, `sha384-` or
`sha512-` and the base64 digest; a comma or colon instead of the space is not read):

    https://cdn.jsdelivr.net/npm/chart.js@4.4.1/dist/chart.umd.min.js sha384-<base64>

Under External that one URL is fetched even when its host is not listed, and only when its
content has exactly that hash: a file that changed at its address is refused and the report
fails with a message naming it, rather than drawing with a library nobody checked. A
template's own `integrity` attribute on a `<script>` or stylesheet is checked the same way.
A host line keeps working as before, and it **allows every file on its host**: a pinned URL on
a host that is also listed protects only that exact URL. Another file there, or the pinned
file spelled differently (`?v=1`), arrives through the host line without a hash check. The
page warns per pin when that is the case; leave the host out of the list if only pinned files
should come from it. The exact pinned URL is always checked against its hash. Pins
count only under External; under Redmine they allow nothing. Below the field, the page lists each entry and whether it is pinned; a URL without a hash, or a hash of the wrong length, is listed under the
warning instead. The template linter's "Library loaded from a CDN" warning is silent for a
URL that is allowed and pinned.

Under **Bundled**, a reference that is not on this server's disk is refused, and what that
costs depends on what it is. A refused **image** is left out of the report (a transparent
pixel takes its place) and a notice under the report names its address, so the rest of the
report is still produced. A refused **stylesheet or script**, or one that sits beside a
refused image, fails the report: you get a failure naming the URL, a correlation ID and the
reason, rather than a report that looks wrong in a way nobody can see.

The renderer is never given credentials, so it cannot fetch anything that needs a login.
**One thing on this Redmine needs no fetch, and works under every policy: an attachment.** A
URL of the form `/attachments/download/<id>/<file>` is not requested at all. It is mapped to
the attachment's file in Redmine's attachment store and embedded, as long as the user the
report is rendered for may see that attachment and the file lies inside the store (a symlink
that leads out of it is refused). An attachment that user may not see is refused like a
missing file, never fetched. Every other address on this Redmine that needs a login, such as
an attachment's thumbnail or its page, cannot be loaded under any policy. To use such an
image, attach it to something the report's readers can see and point at its
`/attachments/download/` address, or embed the image in the template.

Chart.js and Mermaid ship inside the plugin, so charts and diagrams work under the default
policy with no configuration.

## The scheduler needs cron

**This is the one thing to get right at install time.** Nothing inside Redmine wakes the
scheduler: no daemon, no background worker, no timer that starts when the application boots.
A scheduled report is delivered exactly as often as something outside calls the rake task.

```cron
# every morning at 06:00
0 6 * * *  cd /path/to/redmine && RAILS_ENV=production bundle exec rake reporter_dashboards:schedules:run
```

It exits `0` when every schedule either delivered or had nothing to do, and `1` when at least
one failed, so it can be monitored like any other job. An unfinished draft schedule is
reported but does not make the run exit non-zero.

If you are not sure it is running:

```bash
bundle exec rake reporter_dashboards:schedules:status
```

That writes nothing. It reports how many schedules are enabled, when one was last attempted,
and warns when there is work that should already have happened, which is what a missing cron
entry looks like from the inside. Everything works, nothing is red, and no report is ever
sent.

### What a run does

- **A day is claimed before it is rendered.** The claim is an insert against a unique index,
  so two overlapping cron entries produce one delivery and one skip, not two e-mails.
- **A normal run does not backfill.** If the machine was off for three days, switching it
  back on does not mail three reports to everybody. `RRD_CATCH_UP=1` recovers missed days
  deliberately, bounded to the last 7 (`RRD_MAX_CATCHUP_DAYS=n`).
- **One render per occurrence**, not one per recipient. Twenty recipients get the same
  attachment from one render.
- **One failing schedule does not stop the others.** Its status becomes `failed`, its error
  is recorded, the run continues, and the task exits `1`.
- **A schedule whose render identity is locked or deleted fails** rather than falling back to
  somebody else. A report mailed as the wrong person is worse than one that did not arrive.

`RRD_SCHEDULE=<id>` runs a single schedule by hand; it still respects the enabled flag.

### Limits

- Attachments totalling more than **10 MB** are refused before anything is sent, with a
  notice to the schedule's owner.
- A schedule with no active recipient does not render at all; its owner is told.

## Retention and cleanup

Reports, mail audits, template versions and share-link access rows accumulate. Two things
need a cron entry.

Snapshots stop being served the moment they expire, but their bytes stay on disk until
collected:

```bash
# see what would go, and change nothing
RRD_DRY_RUN=1 bundle exec rake reporter_dashboards:documents:purge RAILS_ENV=production

# collect them
bundle exec rake reporter_dashboards:documents:purge RAILS_ENV=production
```

Run it alongside `redmine:attachments:prune`. The rows are kept and stamped, so you can still
answer "a document existed here and was collected on this date": only the bytes go.

### What readers save in report blocks

A report on a dashboard or on *My page* can remember small things for each signed-in reader
(starred rows, a column layout), in `reporter_dashboards_user_states`. There is nothing to
configure and no permission for it: a reader can store values only in a block they can see,
only for themselves, at most 50 keys of 16 KB per block, and at most 60 writes a minute
(counted in the Rails cache; without one, per server process). The rows go when the user, the
block, its tab or its template is deleted, and a reader clears their own with *Reset my saved
layout* under the block. No administration page shows what readers stored. A reader may also
save their own state in a block of a closed project (decided by Jan, 2026-12-14: allowed); the
project's own data stays read-only.

## E-mail settings

**Administration » Plugins » Redmine Reporter Dashboards**, tab **Mail**.

| Setting | Default | |
|---|---|---|
| External addresses | Off | Whether a report may be mailed outside Redmine's user list |
| Permitted domains | Empty | An empty list means no external address is accepted, whatever the checkbox says |
| Rate limit | 12 per hour | Per user. `0` switches ad-hoc mailing off for the whole installation |

Sender addresses are server-controlled. Schedules address Redmine users, and there is no
`from`, `to` or `bcc` field anywhere in the schema to forge.

## Migrating from `redmine_reporter`

Survey first. This writes nothing:

```bash
bundle exec rake reporter_dashboards:migrate_from_reporter:plan RAILS_ENV=production
```

It reads the other plugin's tables and reports how many templates you have by type, how many
schedules exist and how many are enabled, which Liquid accessors and filters your bodies
actually use, and which templates contain something that needs changing, with the line
number and the line.

It is useful before you upgrade, to see the blast radius: templates using Chart.js 2 idioms,
the old `window.status` handshake, wkhtmltopdf's `[page]` footer tokens, a library loaded
from a CDN, or `{{ … }}` inside a `<script>` that is not passed through a `json` filter. That
last one silently kills the whole script block, the chart just disappears.

If `redmine_reporter` is not installed in the database you point it at, it says so rather
than reporting an empty result as a clean bill of health.

Then copy:

```bash
RRD_DRY_RUN=1 bundle exec rake reporter_dashboards:migrate_from_reporter:run RAILS_ENV=production
bundle exec rake reporter_dashboards:migrate_from_reporter:run RAILS_ENV=production
```

`reporter_dashboards:migrate_from_reporter:status` afterwards reports which imported
templates have drifted from their source.

### Report widgets on dashboards and on My page

The run also repoints the report widgets that still hold a `redmine_reporter` template id,
on **both** surfaces: project dashboards, and the *My page* blocks `report_by_issues` and
`report_by_spent_time` (including `__N` instances) in each user's preferences. The plan
(`…:plan`, `RRD_DRY_RUN=1`) lists every one it would change, per project tab and per user,
and writes nothing.

- **Marked widgets are skipped.** A widget saved through this plugin's own settings form
  carries `report_template_origin: rrd` next to `report_template_id`, so a template id of
  ours is never read as a `redmine_reporter` id, however it lines up with a source id. The
  importer writes the same marker after it repoints a widget, which is why a second run
  changes nothing.
- **Unmarked and mapped:** repointed at the copy and marked. **Unmapped:** reported as
  `COULD NOT BE MAPPED` and left alone.
- **Source check.** An issues block is repointed only to an issues template with output
  `combined`; a spent-time block only to a time-entries `combined` template. Anything else is
  reported as `CANNOT SHOW THE COPY` and left untouched (and unmarked, so the next run says
  so again).
- **How My page is marked.** Core's `my#update_page` stores posted block settings verbatim
  and gives a plugin no hook, so the plugin's own My page settings form posts the marker as
  a hidden field. The trade-off: it is client-posted, so a hand-made request can add or drop
  it. That only affects the poster's own block, and the outcome is a block that is left
  alone or repointed once, never anyone else's.

**Upgrade note.** A widget saved through this plugin *before* this version has no marker, and
nothing can tell it apart from an old `redmine_reporter` widget. **My page blocks are newly in
scope of the migration**, so this applies to them too. On an install where widgets were
configured here before upgrading, run the migration **once, right after installing this
version**, and **read the plan output first**: it lists every widget it would repoint, per
project tab and per user, so you can see which ones are not carried-over ones. Protect those
before the real run: open the widget's settings, check the picked template in the picker (it
is preselected by id), and save, which marks it. A widget you do not protect is repointed once
and then marked.

### Only then remove `redmine_reporter`, and mind which of the two removals you do

This plugin never writes to `redmine_reporter`'s tables. It copies out of them into its own
`reporter_dashboards_*` tables, so once the import has run, nothing here reads or needs the
other plugin again: its templates, its schedules, its code and its `redmineup` gem can all
go.

The order is the only thing that matters, and the two ways of removing it are not the same:

| | What it does | When it is safe |
|---|---|---|
| Delete `plugins/redmine_reporter/` and restart | Removes the code. `report_templates` and `report_schedules` stay in the database, untouched | Any time. The import can still run afterwards: it reads tables, not classes |
| `rake redmine:plugins:migrate NAME=redmine_reporter VERSION=0` | **Drops those tables.** The templates are gone | Only after the import has run and you have checked the copies |

**Run the import before `VERSION=0`, not after.** There is no way back from the second
command except a database restore: the source templates exist in exactly one place, and that
is the table it drops. If you run the import against an installation whose tables are already
gone, it tells you so and names the backup as the only recovery: it will not report an empty
result as a clean bill of health.

Downgrading `redmine_reporter` to an older release is the same question in a different shape.
The code you downgrade to is irrelevant to this plugin; what matters is whether the downgrade
runs migrations that drop or reshape those two tables. If it does, import first.

### Then widen the visibility, or the dashboards stay broken for everybody else

**By default every copy is private to the administrator who ran the import.** That is
deliberate, the other plugin has its own visibility vocabulary and this one will not guess at
a translation, and it is the step most easily missed, because nothing looks wrong to the
person who ran it. Run with `RRD_VISIBILITY=public` to create the copies visible to any users
instead; a copy that already exists keeps its visibility.

To every other user, a report widget on a shared project dashboard shows its **settings form**
instead of the report: the widget resolves the template through that viewer's visible scope and
finds nothing. The templates are also absent from their **Reports → Templates** list.

So widen them in one go: **Administration → Reports**, tick the copies, right-click,
**Visible** → *to any users*, or **Edit** for *to these roles only* and the roles. From a
project's template list the same menu needs `manage_public_reporter_dashboards_templates`,
which is the permission this decision belongs to. The run's own output says the same thing and
counts them.

### What is carried, and what is not

| Carried | Not carried |
|---|---|
| Name, description, body | Schedules: recreate them under **Reports → Schedules** |
| Project, or global if it was global | Visibility: see above |
| Page orientation | The other plugin's own PDF settings, which have no counterpart here |

An orientation this importer does not recognise becomes portrait and is reported as a note
rather than applied quietly.

**If you migrated before this was fixed, re-run `migrate_from_reporter:run`.** Early copies came through
portrait with no description whatever the source said, and the run reported them as
`unchanged` because it compared only the body. A re-run now compares the presentation as
well and corrects it: the template's content and its version history are untouched, and the
run's output names each template it corrected.

One limit worth knowing, because it is the other side of that: **description and orientation
are not change-tracked, so a re-run overwrites whatever you set here.** The body is
protected, a copy you have edited is reported as diverged and left alone, and is only
overwritten if you ask for it with `RRD_REWRITE=1`, but the presentation is taken from the
source every time. If you want a report to print landscape and its source says portrait,
change the source, or stop re-running the import for that template.

### What the old accessors answer

`redmine_reporter`'s issue accessors work here under the same names, so a template that uses
them needs no change (restored on 2026-11-25). What changes is **whose view they show**: each
answers for the person the report is rendered for, the viewer, the schedule's recipient, or
anonymous for a share link: never for whoever happens to be signed in.

| In the template | Answers | Left out for that person |
|---|---|---|
| `issue.journals` (`.all`, `.size`, `.first`, `.last`, or loop over it) | the journals with notes, oldest first; each with `notes`, `created_on` (in their time zone), `user`, `private_notes`, `attachments`, `url` | private notes, unless they have "View private notes" or wrote the note |
| `issue.notes` | the same notes, as text | as above |
| `issue.relations_from`, `issue.relations_to` | `relation_type`, `delay`, `issue_from`, `issue_to` | a relation whose other issue they cannot see |
| `issue.tags` | the tag names (redmine_tags) | - |
| `issue.story_points`, `issue.color`, `issue.day_in_state` | redmine_agile's values; `day_in_state` is the last status change they can see, else the creation | - |
| `issue.checklists` | each item's `subject`, `is_done` (also `id_done`), `is_section` (redmine_checklists) | everything, without "View checklists" in the issue's project, or for an issue they may not open |
| `issue.helpdesk_ticket` | the ticket's addresses, date, vote, times in minutes, `contact` and `messages` (redmine_contacts_helpdesk) | the ticket, without "View helpdesk tickets"; the contact, when they cannot see it in Contacts |
| `\| textilize`, `\| textile` | Textile rendered by Redmine's own (sanitising) formatter | - |
| `\| tagged_with: "a, b"` (`"any"`, `"exclude"`) | the issues carrying those tags | - |

Without the plugin an accessor reads, it renders empty (an empty list, or nothing), not an
error. With **redmine_view_issue_description** installed, an issue the person may see in a
list but may not open shows no description, no attachments, no journals and no notes in a
report either, the same rule that plugin applies everywhere else.

With **redmine_issue_field_visibility** installed, a core field that plugin hides from the
person's roles in the issue's project (assignee, estimated time, dates, category, target
version, priority, description) is empty in a report too, under every name for it
(`issue.assignee`, `issue.assigned_to_id`, `issue.total_estimated_hours`, …), and with the due
date hidden `issue.overdue` is false. A custom field
shows only where Redmine itself would show it: for a role that may see it, and only when the
field is enabled for the issue's project and tracker.

The counting tags follow the same rule (decided by Jan on 2026-11-25). For a project in which
a field is hidden from the person the report is rendered for:

- **grouping** by it (`group_by: assignee`, `priority`, `category`, `version`, or
  `age_field: due`) puts every issue of that project in one bucket labelled **Hidden**, and
  that axis carries no drill-down links;
- **summing or counting values** of it (`measure: sum of: estimated_hours`,
  `measure: distinct of: assignee`, …) counts the projects where it is visible only;
- the **flags** counters (`assigned`, `unassigned`, `with_due_date`, `without_due_date`,
  `overdue`, `no_estimate`) and a **completeness** bar for it are computed over the projects
  where it is visible only;
- when the report's **query filters** on it (assignee, target version, category, priority,
  dates, estimated time, description or "Search"), the issues of that project are left out;
- `{% version_rollup %}` leaves out the issues of a project that hides the version, the
  assignee, the estimate or a date;
- spent time grouped by `version` or `category` leaves out the entries of a project that
  hides that field.

Whenever a value was hidden the result says so in `hidden_fields`, and whenever issues were
left out the report's diagnostics say how many projects that concerned. Administrators,
people with nothing hidden, and installations without the plugin get exactly the result they
got before. On MariaDB with `ONLY_FULL_GROUP_BY` switched on (not the default), a grouping
that has to show a Hidden bucket renders empty, the same limit the `age` grouping has there.

Two bounds, both visible in the report's diagnostics when they bite: at most the 500 most
recent journals per issue, and at most 20 000 journal rows per report. `issues.all`
and `time_entries.all`, which templates of the base plugin use, are the same collection as `issues`
and `time_entries`, with the same limits.

### One thing that will not work

**This plugin's tags do not resolve inside a template that `redmine_reporter` renders.** With
Liquid 5.5 or newer they are not even known there. Before Liquid 5.5 (the RedmineUP plugins
require Liquid 4), tag names can only be registered process-wide, so `{% sql_aggregate %}` and friends
*parse* there: and then return zeros and empty lists, with a warning in the log.

The other way round holds on every Liquid version: filters and tags another plugin adds to
Liquid are not available in this plugin's templates, and do not change how Liquid's own
filters behave in them. Before Liquid 5.5 a plugin that replaces one of Liquid's own tags
makes a template using that tag fail with a message that says so, rather than run the
replacement.

That is on purpose. These tags need to know whose visibility the report is for before they
may count anything; issue counts, spent hours and custom-field values are all
visibility-scoped, and getting the viewer wrong is a data leak rather than a cosmetic bug.
This plugin's renderer names that viewer on every render. Another plugin's does not, and the
alternative, falling back to whoever's web request happens to be running, is exactly the
ambient guesswork this design exists to remove.

Move the template into **Reports → Templates** and it works.

## Rake tasks

| Task | Writes | |
|---|---|---|
| `reporter_dashboards:render:preflight` | no | Verify PDF rendering end to end |
| `reporter_dashboards:schedules:run` | yes | Deliver everything due today. **Needs a cron entry** |
| `reporter_dashboards:schedules:status` | no | Is the scheduler actually being invoked? |
| `reporter_dashboards:documents:purge` | yes | Collect expired snapshot bytes. `RRD_DRY_RUN=1` to preview |
| `reporter_dashboards:migrate_from_reporter:plan` | no | Survey the other plugin's data |
| `reporter_dashboards:migrate_from_reporter:run` | yes | Copy its templates in |
| `reporter_dashboards:migrate_from_reporter:status` | no | Which imports have drifted |
| `reporter_dashboards:export:bundle` | no | Write a template bundle to stdout or `RRD_OUT`: the global templates only, `RRD_PROJECT=<identifier>` for one project, `RRD_ALL=1` for every template |
| `reporter_dashboards:import:plan` | no | Say what importing `RRD_FILE` would do. `RRD_PROJECT=<identifier>` or `RRD_GLOBAL=1` is required |
| `reporter_dashboards:import:run` | yes | Import it, into `RRD_PROJECT` or, with `RRD_GLOBAL=1`, as global templates |
| `reporter_dashboards:lint_templates` | no | Lint every template in the installation |

## Troubleshooting

**Scheduled reports never arrive.** Run `reporter_dashboards:schedules:status`. The usual
cause is a missing cron entry: nothing is red, and nothing is sent.

**Every PDF is missing its images.** Run the preflight. Under the default asset policy a
report may only use assets on this server's disk; anything else is refused by design. Either
embed the asset or widen the policy: Redmine for URLs of this Redmine, External and a line in
External hosts for another host.

**Charts and diagrams do not draw in PDFs.** Check which engine is selected. wkhtmltopdf
reports having JavaScript and cannot run any library written in the last several years;
`docs/engine-support-matrix.md` has a **modern JavaScript** row. The fix is to switch
engines, not to change the template.

**A report shows zeros for one person and numbers for another.** That is the visibility
model working. See [Two people, two sets of numbers](user-guide.md#two-people-two-sets-of-numbers).

**A permission appears twice on the roles screen.** Another installed plugin registered the
same permission name. The log says so at start-up and names it. Access checks behave
unpredictably in that state, so it is worth reporting to whichever plugin is newer.

**Something failed and I need to trace it.** Every failure carries a correlation ID. It
appears on screen, in the server log, in the mail audit row and in the schedule run row.

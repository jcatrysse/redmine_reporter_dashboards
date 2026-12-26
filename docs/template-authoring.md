# Template authoring

Writing report templates. A template is a [Liquid](https://shopify.github.io/liquid/)
document that the plugin renders against a project's issues or time entries, as a web page
and as a PDF.

- [The shape of a template](#the-shape-of-a-template)
- [Escaping](#escaping)
- [`{% sql_aggregate %}`: counting in SQL](#-sql_aggregate--counting-in-sql)
- [Drill-through URLs](#drill-through-urls)
- [Links, dialogs and refresh from a report](#links-dialogs-and-refresh-from-a-report)
- [Trusted templates](#trusted-templates)
- [Reporting on spent time](#reporting-on-spent-time)
- [`{% version_rollup %}`: one row per version](#-version_rollup--one-row-per-version)
- [`{% chart %}`: charts](#-chart--charts)
- [`{% mermaid %}`: diagrams](#-mermaid--diagrams)
- [Reading issue data directly](#reading-issue-data-directly)
- [Limits](#limits)
- [Deprecated: `{% geo_version_map %}`](#deprecated--geo_version_map-)

## The shape of a template

Aggregate at the top, render below.

```liquid
{% sql_aggregate from: issues, group_by: status, drill: true, assign_to: by_status %}
{% sql_aggregate from: issues, period: month, periods: 6, assign_to: trend %}

<h1>{{ project.name }}: status</h1>

{% chart id: status, from: by_status, title: "Issues by status" %}
{% chart id: trend, from: trend, type: line, title: "Created and closed" %}

<table>
  {% for bucket in by_status.buckets %}
  <tr><td>{{ bucket.label }}</td><td>{{ bucket.count }}</td></tr>
  {% endfor %}
</table>

Total: {{ by_status.total }}
```

Start from a starter (pick one of the five cards on **New report template**) rather than a
blank page. Press **Preview** as you go: it renders what is in the box without saving.
**Insert a chart** above the editor opens a small form that writes one `{% chart %}` line at the
cursor. Every group in the reference sidebar is closed until you open it.

Two habits the starters show:

- **Name the reader in a scope line.** `{{ user.name }}` is the person the document is rendered
  for, which in a scheduled mail or a share link is not necessarily whoever opens it, so write
  `Only issues {{ user.name }} can see are counted.` rather than "you". Use the same pattern for
  time entries and versions.
- **Lay charts out in your own `<style>`.** The plugin imposes no layout. The chart starter puts
  its cards in a grid inside `@media screen` (three per row from about 1100px, two from about
  720px, otherwise one) and leaves the PDF as one card per row.
- **Set `color` on a heading you put on a coloured background.** The report stylesheet gives
  `h1` to `h4` their own dark colour, so a heading inside your coloured banner stays dark
  however light you made the text around it. `.banner h1 { color: #fff; }` in your `<style>`
  is the whole fix; the colour of the parent is not inherited.

### Why not just loop over issues?

You can, and for a per-issue document you should. But this:

```liquid
{% for issue in issues %}{% if issue.status == "Closed" %}…{% endif %}{% endfor %}
```

loads every issue as an object. Over a few thousand issues it is slow and memory-hungry. The
aggregation tags do the same counting in SQL: no issue objects, a fixed number of queries
regardless of how many issues match, and hand you the result as a Liquid variable.

Rule of thumb: **numbers about issues → aggregation tag. Text about each issue → a loop.**

## Escaping

**Everything you print with `{{ }}` is HTML-escaped.** A subject, a note, a custom field value,
a project or user name is shown as the text that was typed, so `<b>` in a subject appears as
`<b>` on the page and never becomes markup. This is not a setting and cannot be switched off:
anyone who can write in a ticket can put markup in it, and the report is opened by someone else.

What is printed as it is:

| Printed without escaping | Why |
|---|---|
| The text of the template itself | You wrote it |
| `{% capture %}` results | Built from your markup; the values inside were escaped when they were printed |
| `\| escape`, `\| h`, `\| escape_once` | Already escaped, so not escaped twice |
| `\| json`, `\| js` inside `<script>` or `<style>` | Escaped for a script by their own rules. Anywhere else they are HTML-escaped as well, which in an attribute decodes back to the same JSON |
| `\| wiki`, `\| textile`, `\| textilize` | HTML from Redmine's own formatter, which sanitises it as the issue page does |
| `\| qr_code` | An `<svg>` drawn by the plugin; the text only becomes the code and, escaped, its label |
| `\| newline_to_br` | Escapes the text first, then adds the `<br />` |
| `issue.link` | An `<a>` built by the plugin, with the subject escaped; only the text for an issue the reader may not open |
| Tags: `{% chart %}`, `{% mermaid %}`, … | Their own markup |
| Numbers, dates, `true`/`false`, nothing | Nothing to escape |

**How it is decided.** Each value is decided after the whole report has been produced, by
reading the finished page the way the browser will: what came before it (your text, loops,
branches, other values, captures) is exactly what the browser reads too. So `| json` prints
as JSON wherever it really lands inside a `<script>`, including from a `{% capture %}` printed
there. A few constructs the reading does not model stop it: an `<svg>` or `<math>` holding a
`<script>`, `<style>` or `<foreignObject>`, a `<![CDATA[` inside `<svg>`, `<plaintext>`, an end
tag with attributes (`</p class="x">`), and `<!--` followed by `<script` inside a script. After
one of those, every later value prints empty (numbers excepted) and the report says so: the
page fails visibly instead of becoming unsafe.

**`| escape` is now optional.** A value that is already escaped stays escaped once through
`strip`, `upcase`, `downcase`, `capitalize`, `truncate`, `truncatewords` and `newline_to_br`,
so `{{ issue.subject | escape | truncate: 40 }}` shows the same text as before (`truncate` now
counts the characters you see, not the entities). `upcase`, `downcase`, `capitalize`,
`truncate` and `truncatewords` work on text: applied to markup (a capture, `| wiki`) they show
it as text, because cutting or changing the case of a tag is not safe. Other filters
(`replace`, `slice`, `split`, …) return plain text, which is escaped when printed.

**`| raw` prints markup you wrote and keep in a variable:**

```liquid
{% assign badge = "<span class=\"badge\">new</span>" %}
{{ badge | raw }}
```

Use it only on your own markup. On data it reopens exactly the hole escaping closes, and the
editor warns (`html.raw_on_data`). To mix markup with data, capture the markup and print the
data inside it, or append data to captured markup (the data is escaped, the markup is kept):

```liquid
{% capture row %}<td class="subject">{{ issue.subject }}</td>{% endcapture %}
{{ row }}
{% capture open %}<b>{% endcapture %}{{ open | append: issue.subject | append: "</b>" }}
```

A captured value is used as the text you printed into it: `{{ row | size }}`,
`{% if row == "R&D" %}`, `contains`, `{% case %}`, `{% ifchanged %}` and plain filters such as
`replace` and `split` see the values as they were, not escaped. Tag parameters
(`{% chart title: row %}`) get the text as well. `{{ list | join: "<br>" }}` prints the `<br>`
as text; use a `{% for %}` loop.

**Do not `| escape` a value you are going to capture and then cut up.** A capture holds what
was printed into it. `{% capture c %}{{ v | escape }}{% endcapture %}` therefore holds the
escaped text (`R&amp;D`, and `size` counts the entities), and a filter that returns plain text
(`split`, `join`, `replace`, `slice`) hands that text back to be escaped a second time when it
is printed: the reader sees `R&amp;D` where the value says `R&D`. Without the `| escape`,
`{% capture c %}{{ v }}{% endcapture %}` holds the value as it was, and `{{ c | split: "," | join: "|" }}`
prints it escaped once, which is right. Escaping is done once, when a value is printed, so
`| escape` is only ever needed on a value you print yourself and never on one you keep.

`| json` and `| js` of a capture carry that same text, so a capture holding
`<a href="{{ url }}">` gives the link with the address as typed, even where printing the capture
turns that address into `#`. A page script that inserts such JSON as HTML (`innerHTML`) is your
own HTML insertion and is not checked: insert it as text (`textContent`), or print the capture.
`| json` of an escaped value (`| escape`) or of `| wiki` markup carries it as it is, escaped.

**Attributes, links and scripts.** In a quoted attribute, `{{ }}` is right as it is: quotes
are escaped too. Where escaping is not enough, the plugin decides for you when the report is
drawn, and leaves a line in the report's diagnostics when it changed something:

| Where the value lands | What is printed |
|---|---|
| A link or file address: `href`, `src`, `action`, `formaction`, `xlink:href`, `poster`, `srcset`, … | The value, if the address starts with `http:`, `https:`, `mailto:` or is relative (`/path`, `?query`, `#part`). Anything else (`javascript:`, `data:`, …) becomes `#`. Your own literal addresses are never changed. |
| An event handler (`onclick="…"`), and `<script>` | Inside a `'…'` or `"…"` string: the value, escaped for JavaScript. As code: only `\| json`, and numbers. Anything else, or `\| json` inside a `"…"` string, is left out. |
| `srcdoc` | Nothing: its value is a whole page. |
| A tag or attribute name (`<a data-{{ x }}="…">`) | Only letters, digits, `_` and `-`; anything else is left out. |
| After a construct the reading does not model (see above) | Nothing but numbers, for the rest of the report. |
| An unquoted attribute (`class={{ x }}`) | The value with spaces, quotes, `=`, `<`, `>` and backticks encoded, so it stays one value. Quote your attributes anyway. |
| `content` on a `<meta>` (refresh) | The value, unless the address after `url=` would not be allowed in a link; then nothing. |

The address is judged as a whole, the way the browser will read it: what the template wrote
around the value and other values printed into the same attribute count. It is judged on its
first 2 048 characters: an address whose scheme cannot be decided there becomes `#`, and a
`<meta>` `content` longer than that is left out. A tag or attribute name is at most 256 characters.
`tel:`, `sms:`,
`ftp:` and other schemes are not on the list, so `href="tel:{{ phone }}"` gives `tel:#`; print
a phone number as text. A number taken from a custom field is a string, so in a script write
`{{ field | json }}` (a quoted string) or put it inside quotes; written bare as code it is left
out.

So `<a href="{{ b.url }}">`, `<a href="mailto:{{ user.mail }}">`, `<a href="{{ contact.website }}">`
and `onclick="show('{{ issue.subject }}')"` all work as written, and a `javascript:` address
typed into a ticket field cannot run. `| raw` is the explicit exception: whatever it prints is
used as it is, so never apply it to data. The editor also flags a plain value in an event
handler (`html.handler_interpolation`) and an unquoted attribute (`html.unquoted_attribute`).

### Escaping inside `<script>`

If you put a Liquid value inside a `<script>` block, pass it through `json`:

```liquid
<script type="application/json" id="data">{{ by_status.buckets | json }}</script>
```

Without it, a value inside a JavaScript string (`'{{ x }}'`) is escaped for JavaScript and
works, but a value written as code (`var x = {{ value }};`) is left out, because data must
never become code. The lint panel flags both. Numbers print as they are.

The common case is a list built with `join`. It no longer works, and the fix is shorter:

Before (the values are left out, so the chart stays empty):

```text
<script>var created = [{{ stats.created | join: "," }}];</script>
```

After:

```liquid
<script>var created = {{ stats.created | json }};</script>
```

Replace `| join: …` by `| json` and drop the brackets: `json` writes the brackets, quotes
strings and leaves numbers as numbers. When a value is left out, the report names the line
and the expression in its notices, and the editor's lint panel and the migration survey list
the same spot.

You rarely need to: `{% chart %}` emits its own data block.

## `{% sql_aggregate %}`: counting in SQL

Two modes. Give it a `period:` and you get a time series; give it a `group_by:` and you get a
breakdown.

### Time series

```liquid
{% sql_aggregate from: issues, period: month, periods: 6,
   closed_statuses: "Closed;Rejected", assign_to: stats %}

| Month | Created | Closed |
|-------|---------|--------|
{% for i in (0..5) %}| {{ stats.labels[i] }} | {{ stats.created[i] }} | {{ stats.closed[i] }} |
{% endfor %}

Open now: {{ stats.open_now }}, total: {{ stats.total }}
```

| `period` | Default periods | Maximum |
|---|---|---|
| `day` | 30 | 90 |
| `week` | 13 | 52 |
| `month` (default) | 6 | 24 |
| `quarter` | 4 | 12 |
| `year` | 3 | 10 |

**Result keys:** `labels`, `created`, `closed`, `open_at_end`, `open_now`, `total`, `period`,
`periods`.

`open_at_end` is the backlog height: how many issues existed and were not yet closed at the
end of each period. A template cannot compute this itself; a running total of
`created - closed` is wrong for every issue that already existed when the window opened.

`net: true` adds `net` (created minus closed, per period, aligned with `labels`) and `net_label`
(its name in the report's language). It is derived from the two series above, so it has their
scope and visibility and costs no query. It has no drill-through URL: created minus closed is a
number, not a set of issues. Chart it with the chart options below:

```liquid
{% sql_aggregate period: month, periods: 12, net: true, assign_to: flow %}
{% chart id: net, from: flow, y: "created,closed,net", line: net, y_title: "Issues" %}
```

Two caveats on `open_at_end`:

- **A reopened issue counts as open until its last closing.** Redmine records only the most
  recent `closed_on`, so an issue closed in March, reopened in April and closed again in June
  counts as open for every period before June.
- **Time-series points carry no drill-through URL.** The set is "created on or before X *and*
  (still open *or* closed after X)", which a Redmine issue query cannot express. Use
  `group_by: period` if you want a clickable period chart.

### Breakdown

```liquid
{% sql_aggregate from: issues, group_by: assignee, sort: count, limit: 10, assign_to: by_who %}

{% for bucket in by_who.buckets %}
  {{ bucket.label }}: {{ bucket.count }}
{% endfor %}
```

**Result keys:** `buckets` (each with `label` and `count`), `total`, `group_by`. A breakdown
over a custom field or a pseudo-dimension adds `dimension`, `field_name`, `multi_value`,
`truncated`, and per bucket `value` (the raw stored value) and `filter`.

### Dimensions

`group_by`, and the second dimension `split_by`, accept:

| Value | Groups by |
|---|---|
| `status` `priority` `tracker` `category` | The obvious field |
| `assignee` `author` | A user |
| `version` | Target version |
| `cf_<id>` | An issue custom field by numeric id, e.g. `cf_92`. By name instead: `group_by_field: "Department"` (or `cf: "Department"`), see below |
| `period` | Date bucket: see `period` / `periods` / `date_field` |
| `age` | Age bucket: see `age_buckets` / `age_field` |
| `open_closed` | `open` or `closed`, by the status's own *closed* flag: see *Open, closed, on time* |
| `on_time` | Closed issues against their due date: see *Open, closed, on time* |
| `flags` | Scalar governance counters. `group_by` only |
| `completeness` | How much of a field list is filled in: see `fields` |

Custom fields resolve to their **labels**, not their stored values: Redmine stores an
enumeration field as an id, so grouping in Liquid would need a hardcoded id-to-label map.

**Custom field visibility is enforced.** If a field is restricted to certain roles, a viewer
without one of those roles does not see its values: their issues are still counted, but land
in the no-value bucket. A report can therefore be shared without leaking a restricted field.

**So is redmine_issue_field_visibility**, when it is installed. In a project where a core field
is hidden from the report's user, its issues are still counted but land in one bucket labelled
*Hidden* (translated), with no `url`, and a sum, average or distinct count of that field leaves
them out. The result then lists the field in `hidden_fields`, e.g.
`{% if stats.hidden_fields.size > 0 %}Part of this data is hidden from you.{% endif %}`; the
key is absent when nothing was hidden. A saved query that filters on such a field leaves those
projects' issues out, and the report's diagnostics say so. For `group_by: flags`, `total`
still counts every issue while `assigned` + `unassigned` (and the due-date and estimate
counters) cover only the projects where that field is visible. The administrator guide lists
every case.

**A custom field by name.** `group_by_field: "Department"` (short form `cf: "Department"`) names
the field instead of numbering it, so the template survives a move to another install. The
name must be exactly the field's name. It is looked up among the issue custom fields the
report's user may see, so a field that does not exist and a field restricted to other roles
give the same answer: the empty result, as for a bad `cf_<id>`. Given together with `group_by`,
the field name wins. There is no `split_by_field`; use `split_by: cf_<id>` for the second axis.

A dimension that does not exist logs a warning and yields an empty result. It never raises, so
a typo cannot take down a dashboard or a PDF export.

### Parameters

| Parameter | Default | |
|---|---|---|
| `assign_to` | `stats` | Result variable name |
| `from` | `issues` | Liquid variable holding the issues drop |
| `query_id` | - | Aggregate a saved query instead |
| `group_by` | - | Dimension; switches to breakdown mode |
| `split_by` | - | Second dimension; needs `group_by`, produces a crosstab |
| `period` | `month` | `day` / `week` / `month` / `quarter` / `year` |
| `periods` | 30 / 13 / 6 / 4 / 3 | Capped at 90 / 52 / 24 / 12 / 10 |
| `date_field` | `created` | `created`, `closed` or `due`: what `period` buckets on |
| `closed_statuses` | - | Status **names**, `;` or `,` separated. Omit to use the `is_closed` flag |
| `sort` | `count` | `count` (desc), `label` (asc, natural), `position` (field order) |
| `limit` | `0` | Keep the top N; the rest collapses into one `Other` row |
| `other_label` | `Other` | Label of the collapsed row |
| `empty_label` | `(none)` | Label of the no-value row, and of the no-value series in a crosstab |
| `series_empty_label` | `empty_label` | Label of the no-value **series** of a crosstab. Without it the series uses `empty_label`, as before |
| `group_by_field` / `cf` | - | A custom field by name instead of `group_by: cf_<id>` |
| `state` | - | `open` or `closed`: count only issues in a status with that flag (see *Open or closed only*) |
| `closed_within_days` | - | Keep every open issue, and of the closed ones only those closed in the last N days (see *Open or closed only*) |
| `net` | `false` | `true` adds a `net` series (created minus closed) to the time series |
| `label_format` | - | How period labels read, e.g. `"%b %Y"`: see *Period labels* |
| `age_buckets` | `30;60;90;180` | Ascending day boundaries, max 24 |
| `age_field` | `created` | `created`, `updated` or `due` |
| `user_label` | `name` | `name` or `login`, for `assignee` / `author` |
| `fields` | - | Field list for `group_by: completeness`, max 12 |
| `measure` | `count` | `count`, `distinct`, `sum` or `avg` |
| `of` | - | Field the measure applies to |
| `drill` | `false` | `true` adds drill-through URLs |
| `drill_inherit` | `all` | `all` or `filters`: what a drill URL inherits |

An invalid value (`sort: banana`) falls back to the default and logs a warning.

### Quoted or unquoted

This matters and catches people out:

| You write | It means |
|---|---|
| `group_by: "user"` | The **text** `user`: never looked up |
| `group_by: user` | The **Liquid variable** `user`, falling back to the text `user` if no such variable exists |

Write dimensions unquoted, except `user` and `project` on a time-entry report: those are also
the names of variables every report assigns, so quote them.

### Measures

Every bucket is a count of issues unless you say otherwise.

| `measure` | Needs `of:` | |
|---|---|---|
| `count` | no | Issues per bucket. The default |
| `distinct` | yes | How many *different* values |
| `sum` | yes, numeric | Σ of the field |
| `avg` | yes, numeric | Mean, rounded to 2 decimals |

`of:` accepts `author`, `assignee`, `tracker`, `status`, `priority`, `category`, `version`,
`project` and `issue` (`distinct` only), the numeric columns `estimated_hours` and
`done_ratio`, `spent_hours` (`sum` only), and `cf_<id>`.

```liquid
{% sql_aggregate from: issues, group_by: period, period: month, periods: 12,
   measure: distinct, of: author, assign_to: filers %}

{% for b in filers.buckets %}{{ b.label }}: {{ b.count }} different people filed
{% endfor %}
```

### Crosstabs

`split_by` gives a second axis:

```liquid
{% sql_aggregate from: issues, group_by: assignee, split_by: status, assign_to: grid %}

<table>
  <tr><th></th>{% for s in grid.series %}<th>{{ s }}</th>{% endfor %}</tr>
  {% for row in grid.rows %}
  <tr><td>{{ row.label }}</td>{% for n in row.counts %}<td>{{ n }}</td>{% endfor %}</tr>
  {% endfor %}
</table>
```

**Result keys:** `series`, `series_entries`, `rows` (each with `label`, `total`, `counts`,
`cells`).

A crosstab feeds a stacked bar directly:

```liquid
{% sql_aggregate from: issues, group_by: assignee, split_by: priority,
   sort: count, limit: 8, drill: true, assign_to: workload %}

{% chart id: workload, from: workload, type: stacked_bar, orientation: horizontal,
   title: "Open work per person, by priority", x_title: "Issues" %}
```

### Ageing

```liquid
{% sql_aggregate from: issues, group_by: age, age_buckets: "7;30;90",
   age_field: updated, drill: true, assign_to: stale %}

{% chart id: stale, from: stale, title: "Time since last update" %}

{% for b in stale.buckets %}
  {{ b.label }}: {{ b.count }}
{% endfor %}
```

`age_field` picks which date ages: `created`, `updated` or `due`. Untouched-for-90-days is
`age_field: updated`; overdue-by-how-long is `age_field: due`.

### Open, closed, on time

`group_by: open_closed` counts every issue as `open` or `closed` by the **closed flag of its
status** (Redmine's own, so it stays right when a status is renamed). Both buckets always
appear, and a drill link uses Redmine's `open` / `closed` status operators.

`group_by: on_time` answers "was it finished by its due date", per issue:

| Bucket (`value`) | Which issues |
|---|---|
| `on_time` | closed, and the day it was closed (in the report user's time zone) is on or before the due date |
| `late` | closed after the due date |
| `no_due_date` | closed, with no due date, so there is nothing to compare |
| `open_past_due` | not closed, with a due date before **today** (in the report user's time zone). An issue that was closed and **reopened** is open: the status decides, not the stale closing date |
| `open_not_due` | every other open issue: due today or later, **or with no due date at all** (it is not late, and has nothing to be late against) |
| `unknown` | closed with no closing date at all (rows written behind Redmine's back). Appears only when one exists |

The comparison is by **day**, not by time of day: closed at 15:00 on its due date is on time.
"Completed on time per quarter" is one tag, no JavaScript:

```liquid
{% sql_aggregate group_by: period, period: quarter, periods: 4, date_field: closed,
   split_by: on_time, label_format: "Q%q %Y", assign_to: kpi %}
```

`period: quarter` labels are `2026-Q1`; `date_field: due` buckets by due date and counts the
**current period and the ones before it** only (a due date in a later period is not counted, so
the axis never grows). In a `date_field: due` cohort every issue has a due date, so the
*No due date* series is zero by construction and is **left out**; in any other cohort it can be
non-zero and stays. The open buckets used to be one `open` bucket, with the label *open*:
that key is now `open_past_due` / `open_not_due`, with the labels *Open, past due* and *Open, not
yet due* (translated).

**Which `on_time` cells link (`drill: true`).** Only `open_past_due`, as "status open and due
before today", both filters together. Everything else on this axis has **no drill URL**: an
issue query cannot compare two dates of the same issue (on time, late), and *not yet due*
includes issues with no due date, which no single filter says. A link that opened a different
set than the bucket counted would be worse than none. The date in the link is today's, as
counted; it does not move when the link is opened later. Where redmine_issue_field_visibility hides the due date from the reader, an `on_time`
axis puts every issue of that project into one *Hidden* bucket, and a `date_field: due` axis
leaves those projects out and says so in the diagnostics.

On MariaDB with `ONLY_FULL_GROUP_BY` switched on (not its default), `open_closed` and `on_time`
group on a CASE, like `age`, which MariaDB rejects; PostgreSQL and MySQL 8 accept them.

### Open or closed only, and a window on closed issues

`state: open` or `state: closed` counts only issues in a status with (or without) the *closed*
flag, so a saved query that holds both can chart just the open ones per status:

```liquid
{% sql_aggregate from: issues, group_by: status, state: open, drill: true, assign_to: open_by_status %}
```

The count and the drill links agree: a link carries Redmine's own `open` / `closed` status
operator (a status bucket already names its status, so it needs no second one). A `state` that
is neither word is refused: nothing is counted and the editor says why. Anything beyond this
switch (a general `where:` or `exclude:`) is not part of the tag.

`closed_within_days: N` keeps **every open issue** and, of the closed ones, **only those closed
in the last N days**: the report of open issues with their age next to what was finished
recently. N is a whole number from 1 to 36500. A day is a day in the report user's time zone, as for `on_time`: with N = 7
the window starts at 00:00 local time seven days ago. An issue that is closed but has no closing date
is outside every window.

```liquid
{% sql_aggregate from: issues, group_by: open_closed, closed_within_days: 30, drill: true,
   assign_to: recent %}
```

A link has to return what the bucket counted, so with a window it carries the same
restriction, as an absolute date (`closed_on` on or after the cutoff) on the closed side. A
link on the **open** side needs nothing. An element that **spans both sides** (a tracker, an
assignee: "open ones plus the closed ones of the last 30 days" is a union, and an issue query
cannot say a union) has **no URL**, and neither has the whole-report `base_url`. Group by
`status` or `open_closed`, or add `state:`, when the links matter. With `state: open` the window
changes nothing; with `state: closed` it is the only thing that counts.

Both parameters apply to every mode, the time series included.

**Time zones.** Timestamps (created, updated, closed) are counted by the day in the time zone of
the **report user**, the way Redmine groups a timestamp column in its own issue list, and "today" is
that user's today. A link carries plain dates, which Redmine reads in the same zone, so a bar and
its link agree. Three consequences. Counts near midnight can differ from what an earlier version
printed, which counted on the UTC day. Two readers in different zones can see different counts for
the same report (as in Redmine). A **mailed or scheduled** report is counted for the user it is
rendered as, so a recipient in another zone who opens a link can see an edge difference. A user
without a time zone setting counts in UTC. Date columns (the due date, the start date) have no
time and are not converted. If the database cannot convert (MySQL/MariaDB without its time zone
tables) the report counts in UTC and the page says so.

**Status.** A link that needs *open* or *closed* is intersected with the status filter of the
report's own query: a query that allows only *Resolved* gives a closed link with
`status = Resolved`, and a link whose side the query excludes (a closed link under an open-only
query) is left out, because it would be empty. Where a query's status filter is a kind that is not
a set of statuses, the link is left out too.

### Linking a time series

`drill: true` on a time series (no `group_by`) adds `created_urls` and `closed_urls`, one per
period and aligned with `labels`, for the two series an issue query can say exactly:

| Key | The link opens |
|---|---|
| `created_urls[i]` | issues created in that period |
| `closed_urls[i]` | issues closed in that period **and in a closed status now**: a reopened issue keeps its old closing date, so the date alone would link to more than the bar counted |

`open_at_end`, `net` and `open_now` have **no URLs**: "open at the end of March" compares two
dates of one issue with a moment, and "created minus closed" is not a set of issues. With an
explicit `closed_statuses` the closed links are left out (the bar follows those names, a link can
only follow Redmine's own *closed* flag). A chart over the time series reads `<series>_urls`
for each series it draws, so `y: "created,closed"` bars link to the two lists. In a crosstab
the cell links already exist (`cell_urls`).

```liquid
{% sql_aggregate period: month, periods: 6, drill: true, assign_to: flow %}
{% for l in flow.labels %}{% assign i = forloop.index0 %}
  <a href="{{ flow.created_urls[i] }}">{{ flow.created[i] }}</a> created in {{ l }}
{% endfor %}
```

### Period labels

A period axis labels its buckets with raw keys: `2026-01`, `2026-W05`, `2026`. `label_format:`
rewrites what a reader sees, on a time series (`labels`) and on a `period` axis, whether it is
`group_by` or `split_by`:

```liquid
{% sql_aggregate from: issues, group_by: period, period: month, periods: 6,
   label_format: "%b %Y", drill: true, assign_to: flow %}
{% for b in flow.buckets %}
  {{ b.label }}: {{ b.count }}
{% endfor %}
```

That prints `Jan 2026: 12`, `Feb 2026: 9`, and so on.

The date is the **first day** of the period. Directives:

| | | |
|---|---|---|
| `%Y` `%y` | year, 2026 / 26 | |
| `%G` | ISO year | use with `%V` for weeks |
| `%m` | month number, `01`-`12` | |
| `%B` `%b` | month name, full / short | in the language of the report, not always English |
| `%d` `%e` | day of month, `01` / `1` | |
| `%V` | ISO week, `01`-`53` | |
| `%q` | quarter, `1`-`4` | **not a strftime directive**: strftime has none |
| `%%` | a percent sign | |

Anything else must be plain text: letters, digits, spaces and `- _ / . , : ( ) '`, at most 40
characters in all. So `"Q%q %Y"` reads *Q1 2026*, `"Week %V, %G"` reads *Week 05, 2026*.

Only the **label** changes. `value` (the raw key), `filter`, `url`, the counts and the order are
untouched, so a drill-through link still opens exactly the issues the bucket counted. If you
chart the result, the chart shows the new labels.

If the format is not allowed (`%A`, markup, too long), if it would give two periods the same
label (`"%Y"` over months), or if there is no period axis to format, the labels stay as they were
and the report's diagnostics say which of the three it was. Nothing is half-applied. Over spent
time it is not supported, and says so.

### How complete is the data?

`group_by: completeness` counts how many of a named field list each issue has filled in:

```liquid
{% sql_aggregate from: issues, group_by: completeness,
   fields: "assigned_to;due_date;estimated_hours;cf_92", assign_to: filled %}

{% for b in filled.buckets %}
  {{ b.label }}: {{ b.count }} issues
{% endfor %}
```

Useful for a data-quality report: "how many issues have an owner, a date and an estimate".

## Drill-through URLs

`drill: true` turns every bucket, bar, slice, point and crosstab cell into a link to the
Redmine issue list, filtered to exactly the subset that element represents: inside the
report's own query.

```liquid
{% sql_aggregate from: issues, group_by: cf_92, drill: true, assign_to: by_dept %}

{% for b in by_dept.buckets %}
  {% if b.url %}<a href="{{ b.url }}">{{ b.label }}</a>{% else %}{{ b.label }}{% endif %}: {{ b.count }}
{% endfor %}
```

Clicking *Survey* in a Department chart opens the issue list showing the report's own issues,
narrowed to Department = Survey.

**The URL inherits everything**, the report query's filters, columns, grouping, totals and
sort order, plus the dimension filter. URLs are absolute and already percent-encoded; print
them with `{{ b.url }}`, no `escape` filter.

**Keys added by `drill: true`:**

| Key | |
|---|---|
| `.drill_available` | `true` when URLs were emitted |
| `.base_url` | The report query itself, unfiltered |
| `.buckets[].url` | One element URL, or `nil` |
| `.rows[].url` `.series_entries[].url` | Crosstab axes |
| `.cell_urls` | Rows × series, aligned with the matrix |
| `.drill_degraded` | `true` when a URL had to drop its columns to fit the length limit |

A chart picks these up automatically: `drill: true` on the aggregation is all you write.

## Links, dialogs and refresh from a report

On screen a report runs in a locked frame: it cannot open a page, a tab or a pop-up by
itself. Redmine does it for the report, after checking the address. **Ordinary links need
nothing from you**: write `<a href="…">` as in any page, and a drill-through bar or cell
works without any code.

| In the report | What the reader gets |
|---|---|
| `<a href="{{ b.url }}">` | The Redmine page, in the same tab |
| `target="_blank"`, or Ctrl/⌘/Shift/middle click | A new tab |
| `target="_top"`, `_self`, `_parent` | The same tab |
| A chart bar, slice or point with `drill: true` | Its issue list, in a new tab |
| `href="#section"` | Scrolls inside the report |
| `href="mailto:…"` | The reader's mail program |
| `href="javascript:…"` | Nothing, in Chromium: the report runs in a sandboxed frame, where a clicked `javascript:` address does not run (measured in Chromium 158; other browsers not measured). Use `onclick` or a `<script>` block |
| Any other address (another site, `tel:`, `ftp:`, `data:`) | Nothing opens. A yellow line under the report names the site |

**What is opened:** pages of this Redmine only, on the same address, scheme and port the
reader is using, and under Redmine's own path when it runs under one (`/redmine/…`), plus
`mailto:`. Everything else is refused: other sites, `javascript:`, `data:`, addresses with
a user name or password in them, and encoded `/`, `\` or `.` in the path.

**A link opens only while the reader is working in the report**: the report has the
keyboard focus and the reader clicked or pressed a key in the last few seconds. A report
cannot move the page on a timer, and a click elsewhere on the dashboard does not count.
What remains: once the reader has clicked into the report or tabbed into it, the report's
own script can open a Redmine page or a `mailto:` within those few seconds, as a link it
showed could. In PDF output links are ordinary links and none of this applies.

**If a drill-through link is refused on your installation**, check *Administration →
Settings → General → Host name and path* and *Protocol*: drill-through URLs are built from
them, and they must match the address readers use.

### Opening a page yourself

From your own script, ask the page with `postMessage`. Always send an **absolute** URL;
`{{ site.url }}` is the root to build it from. Inside `<script>`, a Liquid value goes through
`json` (see [Escaping inside `<script>`](#escaping-inside-script)), which also adds the quotes.

```liquid
<button type="button" id="open-list">Open the list</button>
<script>
  document.getElementById('open-list').addEventListener('click', function () {
    parent.postMessage({ rrdOpen: {{ query.url | json }}, newTab: true }, '*');
  });
</script>
```

### A Redmine page in a dialog

`rrdDialog` opens a page of this Redmine in Redmine's own dialog, without its menus: any
address a link may point to (the link rules above), not only edit forms. **An issue preview is
exactly that:** `rrdDialog` with `issue.url` opens the issue page in the dialog, and
`{{ issue.url }}/edit` the edit form (the example below). There is no separate preview
message. Close it with the × or Escape. One dialog at a time. When it closes, the report
receives `{ rrdDialogClosed: true }`, which is the moment to refresh after an edit.

`issue.url` is empty for an issue the reader may see but not open
(redmine_view_issue_description): ask `{% if issue.url %}` before building on it.

```liquid
{% for issue in issues %}
  {% if issue.url %}
    <a href="{{ issue.url }}" class="row-edit" data-url="{{ issue.url }}/edit">Edit #{{ issue.id }}</a>
  {% endif %}
{% endfor %}
<script>
  document.addEventListener('click', function (event) {
    var link = event.target.closest('a.row-edit');
    if (!link) { return; }
    event.preventDefault();
    parent.postMessage({ rrdDialog: link.getAttribute('data-url') }, '*');
  });
  window.addEventListener('message', function (event) {
    if (event.data && event.data.rrdDialogClosed) {
      parent.postMessage({ rrdRefresh: true }, '*');
    }
  });
</script>
```

`event.preventDefault()` in your own handler keeps the link from also opening: a click you
have handled on the element or on the document is left alone. (A handler on `window` runs
too late for that.)

### Refreshing the report

`{ rrdRefresh: true }` asks the server for the page again and swaps **this report's** freshly
rendered document into its frame. The page does not reload, and the other reports on it are left
as they are. The server renders the whole page for that request, which is why a page with many
reports costs more, and why a report that has no identity, is not the only one with it on the
page, is no longer on the page, or comes back with any answer other than a normal one, is
**refused** and keeps its old content (the reader reloads the page). Like a
link it needs the reader (a click or key press in the report), or it must come within ten
seconds of this report's own dialog closing, which is the edit-then-refresh flow above. A
refresh on a timer is refused: every refresh is a request to Redmine, and a dashboard left
open would otherwise keep an idle session alive past the administrator's timeout. Limits:
one refresh at a time, then at most one every five seconds, fifty per page view for all
reports on the page together. On the template's preview there is no address to ask, so the document
is run again from what was posted: the same text, run again, not new data.

```liquid
<button type="button" onclick="parent.postMessage({ rrdRefresh: true }, '*')">Refresh</button>
```

### Redmine's context menu

A right-click on issue rows can open **Redmine's own issue context menu**: status, assignee,
priority, edit and the rest, with the same permissions as the issue list. Redmine's script cannot
run inside the report (the frame has no session and no jQuery), so the page shows the menu and
the report only says which issues and where.

```
{ rrdContextMenu: { ids: [12, 15], x: <clientX>, y: <clientY> } }   open the menu
{ rrdContextMenuHide: true }                                        close it
```

The page answers `{ rrdContextMenuResult: { shown: true } }` once the menu is on screen, or
`{ shown: false }` when it will not be shown. Use that to fall back to your own menu, or to the
browser's, so a right-click never does nothing.

What the page does with it, and why you cannot change it:

- **The menu is Redmine's.** Which actions are offered, and for which issues, is decided by
  Redmine for the reader, from the ids. A reader without edit rights gets the reduced menu, and
  ids the reader cannot see are refused by Redmine. Nothing in the report widens that.
- **The address is the page's.** The report sends ids and a point, never a URL.
- **`ids`** are positive whole numbers, repeated ones are dropped, **at most 200**. More than that,
  or anything that is not a whole number, is refused and answered `shown: false`: the menu would
  otherwise offer a bulk action on a set you did not mean.
- **`x`, `y`** are the pointer position in the report (`clientX`, `clientY`). A point outside the
  report is moved to its edge. The page adds the report's position and the page scroll, and
  Redmine's own logic flips the menu near the right and bottom edges.
- **Like a link it needs the reader**: a right-click in the report (focus plus a recent press).
  At most a few menus per second. A message on a timer is refused.
- **Where it is shown:** a signed-in reader, on the project dashboard and on My page. Not on the
  template's own page, the preview, a share link or a PDF, and not for an anonymous reader. There
  the answer is `shown: false`. A page that does not know this message answers nothing at all, so
  fall back after a moment (the snippet waits 1.5 seconds) and not only on `shown: false`.
- **Closing it.** The page closes the menu on a click in the page, on Escape, and on scroll or
  resize. **A click inside the report does not reach the page**, so send `rrdContextMenuHide` on
  your own clicks (and on Escape in the report). After a right-click the page takes the keyboard
  focus, so Escape reaches it; a click in the report takes it back.
- **One menu at a time.** While the page is fetching a menu another request is refused
  (`shown: false`). Only the report that opened a menu can close it with `rrdContextMenuHide`.
- **The menu ignores the pointer for half a second after it appears**, so a click meant for
  something else in your report cannot land on one of its entries. A real right-click is not
  slowed down noticeably.
- **The answer tells a report which ids the reader can see.** `shown: false` can mean that
  Redmine refused the ids (a private issue, a deleted one), so only send ids you rendered, and do not use the answer to probe for others.
- After an action in the menu Redmine returns to this page, as it does from the issue list.
  "Delete" is not offered here: Redmine only shows it on the issue list.

Copy-paste: mark the rows with `data-issue-id`, keep a selection, ask on `contextmenu`.

```liquid
<table>
{% for issue in issues %}
  <tr data-issue-id="{{ issue.id }}"><td>{{ issue.id }}</td><td>{{ issue.subject }}</td></tr>
{% endfor %}
</table>
<script>
  var rows = Array.prototype.slice.call(document.querySelectorAll('tr[data-issue-id]'));
  function selected() {
    return rows.filter(function (r) { return r.classList.contains('selected'); })
               .map(function (r) { return Number(r.getAttribute('data-issue-id')); });
  }
  function hideMenu() { parent.postMessage({ rrdContextMenuHide: true }, '*'); }

  document.addEventListener('click', function (event) {
    hideMenu();                                    // clicks here never reach the page
    var row = event.target.closest('tr[data-issue-id]');
    if (!row) { return; }
    if (!(event.ctrlKey || event.metaKey)) {
      rows.forEach(function (r) { r.classList.remove('selected'); });
    }
    row.classList.toggle('selected');
  });
  document.addEventListener('keydown', function (event) { if (event.key === 'Escape') { hideMenu(); } });

  document.addEventListener('contextmenu', function (event) {
    var row = event.target.closest('tr[data-issue-id]');
    if (!row) { return; }                          // elsewhere: the browser's own menu
    event.preventDefault();
    if (!row.classList.contains('selected')) {     // right-click on an unselected row selects it
      rows.forEach(function (r) { r.classList.remove('selected'); });
      row.classList.add('selected');
    }
    parent.postMessage({ rrdContextMenu: { ids: selected(), x: event.clientX, y: event.clientY } }, '*');
  });

  window.addEventListener('message', function (event) {
    var result = event.data && event.data.rrdContextMenuResult;
    if (result && result.shown === false) {
      // Redmine's menu cannot be shown here: show your own, or nothing.
    }
  });
</script>
```

### Building links with `query` and `site`

`query` is the saved query the report is built on, or empty when there is none or the
reader may not see it. `site` is this Redmine. Use them instead of taking `.base_url` apart.

```liquid
{% if query %}
  <a href="{{ query.url }}">{{ query.name }}</a>
  {% for f in query.filters %}{{ f.field }} {{ f.operator }} {{ f.values | join: ", " }}<br>{% endfor %}
  Sorted by {% for s in query.sort %}{{ s.field }} {{ s.direction }} {% endfor %}
{% endif %}
<a href="{{ site.url }}/projects/{{ project.identifier }}/roadmap">Roadmap</a>
```

A filter or sort on a field the reader may not see is left out of `query.filters` and
`query.sort`. `query.url` opens the list with the query itself, so Redmine applies all of
it for whoever clicks. See [the drop reference](drop-reference.md) for every accessor.

### Which project a new issue goes to: `block_project`

`project` is the template's own project, which a global template does not have. Three other
projects can matter to a report in a dashboard block:

- `block_project` is the project of the block: on a project dashboard the dashboard's project,
  on My page the project chosen in the block's settings. It is empty when the block names no
  project, and outside a block (the report page and its PDF download, mail, schedules, share
  links, the editor's preview). A block's own PDF export keeps it.
- `query.project` is the project the saved query is stored in, empty for a global query.
  `query.url` falls back to the report's project for a global query; `query.project` does not.
- `project.new_issue_url`, on any of them, is Redmine's new-issue form in that project, or
  empty when the reader may not add an issue there or has no tracker to add one with. A query
  can be stored in a project that has no trackers at all; Redmine answers its new-issue form
  with an error page.

A "New issue" button that opens the right form:

```liquid
{% assign new_issue_url = site.url | append: '/issues/new' %}
{% if query.project.new_issue_url %}{% assign new_issue_url = query.project.new_issue_url %}{% endif %}
{% if block_project.new_issue_url %}{% assign new_issue_url = block_project.new_issue_url %}{% endif %}
<a href="{{ new_issue_url }}">New issue</a>
```

The block's project wins, then the query's project, then Redmine's form without a project,
where the reader picks one. `new_issue_url` is looked up once per project per render, so it may
be used inside a loop over issues.

### A report that changes height

A list that grows and shrinks (sorting, filtering, dragging a column wider, opening and
closing a section) is followed: the frame takes the report's height several times a second
and settles on the last one. A report whose height jumps back and forth between two values
several times a second, by itself, is stopped at its current height; so is one that has
changed height 600 times on one page view.

### Remembering things per user

A report on a dashboard can remember small things for the person reading it: a column
layout, starred or pinned rows, favourites. The frame has no cookies and no `localStorage`
(it is a locked frame), so the report asks the page, and the page stores the value in
Redmine's database, for this reader, in this block.

```text
report → page   { rrdState: { op: 'get' | 'set' | 'delete' | 'list', key, value, id } }
page → report   { rrdStateResult: { id, ok, value, error } }
```

- **Where it works:** a report block on a project dashboard or on *My page*, for a signed-in
  reader. **Nowhere else**: a share link, a PDF, a mailed report, the editor's preview, the
  template's own page and an anonymous reader all get `ok: false, error: 'unavailable'`.
  Write the report so it still works then, as the example below does.
- **What is remembered belongs to the block and its template.** Two blocks showing the same
  template remember separately. A block that is pointed at another template starts empty.
  Removing the block, its tab or the template deletes what readers saved there.
- **Keys:** lower case letters, digits, `_`, `.` and `-`, starting with a letter or digit,
  at most 64 characters (`starred`, `cols.widths`). At most 50 keys per reader per block.
- **Values:** anything `JSON.stringify` accepts, at most 16 KB as JSON. A value comes back as
  data; it is never put into the page for you. If you show it, treat it like any other
  untrusted text (`textContent`, not `innerHTML`).
- **Errors** are short codes: `unavailable`, `invalid_key`, `invalid_value`,
  `value_too_large`, `too_many_keys`, `rate_limited`, `timeout`, `failed`,
  `invalid_request`.
- **Rates:** a burst of ten writes per report, then two a second, and 60 writes a
  minute per reader across the installation. Save when something changes, not on a timer.
- The reader can clear everything they saved in a block with **Reset my saved layout**
  under it. Administrators cannot see what readers stored.

Copy this helper into the report's `<script>`. It gives every request an id, matches the
answer to it, and gives up after five seconds:

```html
<script>
  var rrdState = (function () {
    var pending = {};
    var next = 0;
    window.addEventListener('message', function (event) {
      if (event.source !== window.parent) { return; }
      var result = event.data && event.data.rrdStateResult;
      if (!result || !pending[result.id]) { return; }
      var call = pending[result.id];
      delete pending[result.id];
      clearTimeout(call.timer);
      if (result.ok) { call.resolve(result.value); } else { call.reject(new Error(result.error)); }
    });
    function ask(op, key, value) {
      return new Promise(function (resolve, reject) {
        if (window.parent === window) { reject(new Error('unavailable')); return; }
        next += 1;
        var id = 'rrd-' + next;
        var timer = setTimeout(function () { delete pending[id]; reject(new Error('timeout')); }, 5000);
        pending[id] = { resolve: resolve, reject: reject, timer: timer };
        window.parent.postMessage({ rrdState: { op: op, key: key, value: value, id: id } }, '*');
      });
    }
    return {
      get: function (key) { return ask('get', key); },          // the value, or null
      set: function (key, value) { return ask('set', key, value); },
      remove: function (key) { return ask('delete', key); },
      list: function () { return ask('list'); }                   // the keys, sorted
    };
  }());
</script>
```

An example that remembers starred rows:

```liquid
<table>
  <tbody id="rows">
  {% for issue in issues limit: 20 %}
    <tr data-id="{{ issue.id }}">
      <td><button type="button" class="star" aria-pressed="false">&#9733;</button></td>
      <td>#{{ issue.id }} {{ issue.subject }}</td>
    </tr>
  {% endfor %}
  </tbody>
</table>
<p id="note"></p>
<script>
  // ... the rrdState helper from above ...
  var starred = [];
  var saving = true;
  function paint() {
    document.querySelectorAll('#rows tr').forEach(function (row) {
      var on = starred.indexOf(Number(row.getAttribute('data-id'))) !== -1;
      row.querySelector('.star').setAttribute('aria-pressed', on ? 'true' : 'false');
    });
  }
  document.getElementById('rows').addEventListener('click', function (event) {
    var button = event.target.closest('.star');
    if (!button) { return; }
    var id = Number(button.closest('tr').getAttribute('data-id'));
    var at = starred.indexOf(id);
    if (at === -1) { starred.push(id); } else { starred.splice(at, 1); }
    paint();
    if (saving) { rrdState.set('starred', starred).catch(function () {}); }
  });
  rrdState.get('starred').then(function (value) {
    starred = Array.isArray(value) ? value : [];
    paint();
  }).catch(function () {
    saving = false;
    document.getElementById('note').textContent = 'Stars are not saved in this view.';
  });
</script>
```

A complete version, with starred rows moved to the top, is
`docs/template-support-2026-12/h1-user-state/starred-demo.liquid`.

## Trusted templates

On screen a report runs in a locked frame (see
[Links, dialogs and refresh from a report](#links-dialogs-and-refresh-from-a-report)). When an
administrator has switched trusted templates on, an administrator, or a project member whose role
may, can **trust** one template. It stays the same template: the same Liquid, rendered on the
server in the same way. What changes is the frame its output runs in.

| | Untrusted | Trusted |
|---|---|---|
| The frame's `sandbox` | `allow-scripts` | `allow-scripts allow-same-origin allow-popups allow-popups-to-escape-sandbox allow-forms allow-modals allow-downloads` |
| Origin | Opaque (`"null"`) | This Redmine's |
| Session | None: no cookies, no `localStorage` | The reader's own Redmine session |
| Requests, frames, forms, images | None, except the plugin's own fonts (images as `data:` only) | This Redmine only (`connect-src`, `frame-src`, `form-action` and `img-src` are `'self'`) |
| Scripts and stylesheets | Inline | Inline |

A trusted template runs with the rights of **whoever reads it**. Redmine answers what it fetches
as that reader, and a form it posts is a change made by that reader. Redmine's own permissions
still decide what succeeds. The frame is no boundary any more: being same-origin, it can reach
the page around it. That is why somebody other than the author decides to trust it.

A template runs trusted on the template's page, on the project dashboard and on My page, for a
signed-in reader, while the setting is on and the trust is in force. Never in the editor's
preview, and never for an anonymous reader. The reader sees a green shield in its heading that
says "Trusted template: runs with your rights". An **administrator** gets it untrusted, with **Run with my rights** above it,
which runs it trusted for that page visit only: an administrator's session can change
everything in Redmine, so that is their choice each time.

### Which mode a template runs in

There is no Liquid variable for it: the render is the same, only the browser differs. Ask the
browser. An untrusted frame has the opaque origin `"null"`:

```js
var trusted = window.origin !== 'null';
```

Write the template so it works untrusted, and do more when it is trusted. It will be shown
untrusted: to an administrator before **Run with my rights**, and to everybody after a saved
change removed the trust or the setting was turned off. A trust that is still recorded but not in
force gets a red shield in the report's heading that says why ("Not running as trusted: …"): the
asset settings or this Redmine's address changed, whoever trusted it may no longer trust, or it
loads a file without a pin.

The messages to the page, `rrdOpen`, `rrdDialog`, `rrdRefresh`, `rrdContextMenu` and `rrdState`,
work the same in both modes: the page knows a report by its frame, not by its origin. Links,
dialogs, refresh and remembered state need no trusted branch. Keep `rrdState` for what a report
remembers, also when trusted: `localStorage` in a trusted frame is this Redmine's storage, shared
with every page and every trusted template the reader opens.

### An interface, not a report

A template that was trusted is an interface: it is not made into a PDF, sent by mail, sent on a
schedule or shared by link, and its page offers none of these. Each of those runs without the
reader's session and without a frame on a screen, so the part of the template that needs the
trust would not run there. It stays an interface after a saved change or a move removed the
trust; only **Revoke trust** by hand makes it a report again. With the setting off, it is a
report.

### Redmine's REST API

Redmine answers its API (`.json`, `.xml`) by API key, never by the session: a `fetch` of
`/issues/1.json` that carries only the reader's session is answered as Anonymous. A trusted
template can use the API with the reader's own key:

- **Read the key when you need it**, just before the call, from `/my/api_key`, the page Redmine
  shows the key on. Not when the report loads. Redmine creates a key for a reader who has none.
- **Send it only in the `X-Redmine-API-Key` header**, with `credentials: 'omit'`. Never in the
  address (`?key=`): addresses end up in logs and in the browser's history.
- **Never keep it**: not in `rrdState`, not in `localStorage`, not in the page (no attribute,
  no hidden field, no text), not in a variable that outlives the call.
- **Build addresses from `{{ site.url | json }}`.** It is made from *Host name and path* and
  *Protocol* in Administration » Settings » General, and the frame reaches only the host the
  reader uses: when the protocol or the host differs, every request is refused; when only the
  path differs, the requests go to wrong addresses.

Say what happened when it does not work:

| Redmine answers | Why | Show |
|---|---|---|
| `/my/api_key` without the key | Redmine asks for the password first (sudo mode), except in the minutes after the reader logged in or last gave it; or the reader's session ended | Ask the reader to show their API key once under **My account**, then try again |
| 403 | The REST API is off (Administration » Settings » Integrations), or the reader may not see what was asked | That Redmine refused it, without guessing which of the two |
| 401 | The REST API is on and the key is wrong, for example reset in another tab | That the key changed; try again |

A key that does not count, because the REST API is off or the key is wrong, makes the request
Anonymous's. On a public project, while *Authentication required* is off, Redmine then answers
with a 200 and what Anonymous may see, not with a 403 or a 401. A 200 alone does not prove the
reader's key was used.

### Redmine pages on the page

`rrdDialog` (see [A Redmine page in a dialog](#a-redmine-page-in-a-dialog)) works in both modes
and is the way to show a Redmine page without leaving the report. The page in the dialog is a
real Redmine page with the reader's session: saving there is a real edit, with the reader's
rights, whether the template is trusted or not. A trusted template can also show a Redmine page
in an `<iframe>` of its own and post Redmine's forms itself; that too is a change made by the
reader.

### What does not change

- **Liquid runs on the server exactly as untrusted**: the same drops, the same visibility, the
  same escaping, and the same limits: 5 seconds for a block, 30 for a report page, 10 for the
  preview, and by default 2 MB of output for a block and the preview, 16 MB for a report page
  (see [Limits](#limits)).
  Trust only changes what the browser lets the rendered page do.
- **Scripts and stylesheets are inline**, as in every report; a library reaches the page through
  the asset settings, which put it inline. A trusted template that loads a fetched file without
  a pin or an `integrity` attribute is shown untrusted, and the shield in its heading names the file.
  Only images, stylesheets and fonts from this Redmine itself need neither; an SVG image always
  does.
- **Escaping.** `| raw` in a trusted template runs what it prints with the reader's rights. Never
  pass text somebody else wrote through it.

### Example: issue JSON through the API

A list of the query's issues. Trusted, a click shows the issue as the API returns it, read with
the reader's own key; untrusted, the same click opens the issue, as an ordinary link does.

```liquid
<p id="mode"></p>
<ul>
{% for issue in issues limit: 20 %}
  <li><a href="{{ issue.url }}" class="json" data-id="{{ issue.id }}">#{{ issue.id }}</a>
    {{ issue.subject }}</li>
{% endfor %}
</ul>
<pre id="out"></pre>
<script>
  var site = {{ site.url | json }};
  var trusted = window.origin !== 'null';           // untrusted: an opaque origin
  var out = document.getElementById('out');
  document.getElementById('mode').textContent =
    trusted ? 'Click an issue to read it through the API.' : 'Click an issue to open it.';

  function apiKey() {                               // read when needed, never kept
    return fetch(site + '/my/api_key', { credentials: 'same-origin' })
      .then(function (r) { return r.text(); })
      .then(function (html) {
        var pre = new DOMParser().parseFromString(html, 'text/html').querySelector('#content pre');
        if (!pre) { throw new Error('no key'); }  // sudo mode asked for the password
        return pre.textContent.trim();
      });
  }

  document.addEventListener('click', function (event) {
    var link = event.target.closest('a.json');
    if (!trusted || !link) { return; }              // untrusted: an ordinary link
    event.preventDefault();
    apiKey().then(function (key) {
      return fetch(site + '/issues/' + link.getAttribute('data-id') + '.json',
                   { credentials: 'omit', headers: { 'X-Redmine-API-Key': key } });
    }).then(function (r) {
      if (r.status === 403) { throw new Error('Redmine refused: the REST API is off, or you may not see this issue.'); }
      if (!r.ok) { throw new Error('Redmine answered ' + r.status + '.'); }
      return r.json();
    }).then(function (data) {
      out.textContent = JSON.stringify(data.issue, null, 2);
    }, function (error) {
      out.textContent = error.message === 'no key'
        ? 'Show your API key once under My account, then try again.' : error.message;
    });
  });
</script>
```

The key lives only inside one click: it is read, sent in one header and dropped. A reader who
may not see an issue gets Redmine's answer for it, never more.

## Several lists in one report: extra lists

Most reports show one list: `issues`, the block's saved query. When one report has to show
several different lists, for example lessons learned and open risks next to the project's
issues, declare **extra lists** on the template. Each one gets its own saved query, chosen in
the settings of the dashboard block that shows the report.

1. In the template form, open **Extra lists (advanced)** and fill one row per list: a
   **name** (lowercase letters, digits and `_`, starting with a letter, at most 31
   characters) and a **label** (at most 60 characters). At most five lists. Only templates
   about issues can declare them. Tick **Optional** on a list that a block may leave without
   a query: the block then shows no notice for it.
2. In the template, `queries.<name>` is an issues collection, used exactly like `issues`:

```liquid
<h2>Lessons learned ({{ queries.lessons.size }})</h2>
<ul>
  {% for issue in queries.lessons %}<li>#{{ issue.id }} {{ issue.subject }}</li>{% endfor %}
</ul>

{% sql_aggregate query_slot: risks, group_by: status, assign_to: risk_stats %}
<p>Open risks: {{ risk_stats.total }}</p>
```

3. `query_slot: <name>` on `{% sql_aggregate %}` (and `{% version_rollup %}`) counts over the
   list's query instead of the report's own. A chart draws from that result through `from:`.

The rows are the chosen query's filters, in the query's own sort order, and only what the
reader may see, as with `query_id:`. The preview's 50-row bound applies to every list.

**A list with no query is empty, never nil**, so `{% for %}` and `.size` work without a
guard. Why it is empty is said outside the report:

| Where | What the reader sees |
|---|---|
| Dashboard block, list not chosen (or its query deleted or not visible) | *Choose a query for 'Lessons' in this block's settings.* above the report; nothing for an **Optional** list in that state |
| Editor preview | a picker per list next to the Preview button; an unset required list is named in the degradation panel, an unset **Optional** one is not |
| Template page, PDF, schedules, mail, share links | the list is empty, and a degradation says its query is chosen in a dashboard block |

A block's own PDF export uses that block's choices.

A list also answers two things about itself:

| | |
|---|---|
| `queries.<name>.query` | the chosen query, the same drop as `query` (`name`, `url`, `filters`, `sort`, ...). **nil** when no query is chosen, or the reader may not see it |
| `queries.<name>.label` | the label the template gave the list |

`queries[name]` reads a list by a variable, so one loop can draw every list:

```liquid
{% assign names = 'lessons,risks' | split: ',' %}
{% for name in names %}
  {% assign list = queries[name] %}
  {% if list.query == nil %}{% continue %}{% endif %}
  <h3>{{ list.query.name | default: list.label | escape }} ({{ list.size }})</h3>
{% endfor %}
```

The lint panel warns about `queries.<name>`, `queries['<name>']` or `query_slot: <name>` for a
list the template does not declare (it is always empty), and about a declared list the
template never reads. A template that reads `queries[...]` with a variable may read any list,
so it gets no "never reads" warning.

### A multiview: one section per list, remembered per reader

A multiview puts several lists in one block, each in its own section, with tools that work on
all of them: one search box, a refresh button, and per section the reader's own sort and row
count, kept between visits. It is built from the pieces above:

1. **Declare the lists** on the template, for example `first`, `second`, `third`, and tick
   **Optional** on every list a block may leave empty. A dashboard then needs only the queries
   it uses, and shows no notice for the others.
2. **Loop over the names** with `queries[name]`, skip a list whose `.query` is nil, and title
   the section with `.query.name`, falling back to `.label`. Put the block's own `issues` first
   if it belongs in the view. `issues` comes in issue-number order; an extra list comes in its
   query's order, so a section that should open in the block query's order sorts itself from
   `query.sort`.
3. **Give each section a key** for `rrdState`, such as `demo.<name>`, and keep what the reader
   changed (sort, row count, hidden columns) in one value per section. Read every key when the
   report starts; write a key only when its value changed, a moment after the last change,
   never on a timer. When the first read fails with `unavailable` (preview, PDF, share link),
   say once that the layout is not remembered there, and stop writing.
4. **Use the page for what the frame cannot do:** `rrdDialog` to open an issue or the
   new-issue form, `rrdOpen` with `newTab: true` for a search, `rrdRefresh` on a button, and
   `rrdFrameHeight` after anything that changes the height. A refresh replaces the document,
   so text the reader typed is lost unless it is stored first (a short-lived `rrdState` key
   works).

`docs/template-support-2026-12/multiview/multiview-demo.liquid` is a small one: the block's
list plus three optional lists, a shared search, per-section sort and row count remembered
for the reader, issues in the dialog and a refresh button. Its `seed.rb` creates the
synthetic data and the dashboard it runs on.

## Reporting on spent time

A template has a **data source**. Set it to *Spent time* and the same tag with the same bucket
structure reports **hours** instead of issue counts.

```liquid
{% sql_aggregate group_by: activity, assign_to: by_activity %}

{% for bucket in by_activity.buckets %}
- {{ bucket.label }}: {{ bucket.count }} h
{% endfor %}
Total: {{ by_activity.total }} h
```

`bucket.count` carries the measure, which is hours here, the same key an issue report uses,
so a template written against one source reads the other.

**`from:` is not used.** The scope comes from the template's source and the saved query on the
page. Use `query_id:` to point at a saved *spent-time* query.

| On the entry itself | Through the entry's issue |
|---|---|
| `activity` · `"user"` · `"project"` · `issue` | `tracker` · `status` · `version` · `category` |

The four on the right need the entry joined to its issue, which a saved spent-time query
provides. Without one they are refused and the page says so rather than reporting a wrong
number.

`priority`, `author` and `assignee` are not available. `author` is the trap: `author_id` *is*
a spent-time filter and it means **who recorded the entry**, not the issue's author, so a
drill-through built from it would land on a plausible, wrong set of rows.

An hours-by-issue axis names each issue `#42: subject`. **An issue you may not see is named
`#42` and nothing else**, the hours are yours to count, the subject is not yours to read.

A monthly timesheet by person:

```liquid
{% sql_aggregate group_by: "user", split_by: activity, assign_to: sheet %}

<table>
  <tr><th>Person</th>{% for a in sheet.series %}<th>{{ a }}</th>{% endfor %}<th>Total</th></tr>
  {% for row in sheet.rows %}
  <tr>
    <td>{{ row.label }}</td>
    {% for hours in row.counts %}<td>{{ hours }}</td>{% endfor %}
    <td>{{ row.total }}</td>
  </tr>
  {% endfor %}
</table>

Total logged: {{ sheet.total }} h
```

## `{% version_rollup %}`: one row per version

A per-target-version rollup computed in SQL. Use it instead of a nested
`{% for version %}{% for issue %}` loop, which costs `O(versions × issues)`.

```liquid
{% version_rollup from: issues, closed_statuses: "Closed;Rejected",
   cost_fields: "20,21", assign_to: versions %}

{% for v in versions %}
  <h3><a href="{{ v.version.url }}">{{ v.name }}</a></h3>
  {{ v.open }} open / {{ v.closed }} closed · {{ v.spent_hours }} / {{ v.est_hours }} h
{% endfor %}
```

Parameters: `from` (default `issues`), `closed_statuses`, `cost_fields` (numeric custom field
ids to sum), `assign_to` (default `versions`).

One row per version, sorted by name, with a `None` row for issues with no target version:

| Key | |
|---|---|
| `.name` | Version name, or `None` |
| `.version` | The version object with `.url`, `.roadmap_url`, `.issues_url`; `nil` for `None` |
| `.total` `.open` `.closed` | Counts |
| `.open_done_sum` | Σ `done_ratio` over open issues, for a % complete bar |
| `.overdue_open` `.unassigned_open` `.no_estimate` | Flag counts |
| `.est_hours` `.spent_hours` | Σ hours |
| `.start_date` `.due_date` | MIN start / MAX due |
| `.cost` | `{ "<field_id>" => float }` per numeric custom field |
| `.url` | The version's issue list, the same address as `.version.issues_url`; `nil` for `None` |
| `.completed_percent` | 0-100, from **this rollup's issues**: a closed issue counts 100, an open one its done ratio. Not `version.completed_percent`, which reads all of the version's issues whatever the viewer may see |
| `.elapsed_percent` | 0-100: how much of the time from the earliest start date among these issues to the version's own due date (else the latest issue due date) has passed today (in the report user's time zone). `nil` without both dates |
| `.cost_<field_id>` | One flat key per cost field that has a value somewhere (`.cost_20`), `0.0` where this version has none. Absent for a field that was refused (hidden from the viewer, or not a numeric issue field) |

The flat keys exist so a rollup is a chart as it stands, because a template cannot set keys on
a row: `{% chart from: versions, x: name, y: completed_percent %}` draws one bar per version,
and each bar links to that version's issues. They follow the rollup's own visibility: nothing
is read that the aggregation did not.

A release dashboard with a progress bar per version:

```liquid
{% version_rollup from: issues, assign_to: versions %}

{% for v in versions %}
  {% if v.total > 0 %}
    <h3>{{ v.name }}: {{ v.closed }} / {{ v.total }} done</h3>
    <p>
      {{ v.spent_hours }} h spent of {{ v.est_hours }} h estimated
      {% if v.overdue_open > 0 %} · {{ v.overdue_open }} overdue{% endif %}
      {% if v.unassigned_open > 0 %} · {{ v.unassigned_open }} unassigned{% endif %}
    </p>
  {% endif %}
{% endfor %}
```

See [`starters/version-status.liquid`](../starters/version-status.liquid).

## `{% chart %}`: charts

Point it at anything an aggregation tag assigned:

```liquid
{% sql_aggregate from: issues, group_by: status, drill: true, assign_to: by_status %}
{% chart id: status, from: by_status, title: "Issues by status", y_title: "Issues" %}
```

That is the whole chart. No `<canvas>`, no `<script>`, no Chart.js config, no data array.

| Parameter | |
|---|---|
| `id` | Required. Letters, digits, `_`, `-`. It becomes a DOM id; two charts sharing one is refused |
| `from` | The variable holding the result (default `stats`) |
| `type` | `bar` (default), `stacked_bar`, `diverging_stacked_bar`, `line`, `pie`, `doughnut`, `progress` |
| `orientation` | `vertical` (default) or `horizontal` |
| `title` `x_title` `y_title` | Text |
| `width` `height` | Pixels, default 640 × 360 |
| `x` `y` | Which keys to read. For a breakdown, `y` is the bucket key. For a time series, a comma-separated list: `created,closed` by default. For a pie or doughnut from a crosstab, **one series name**: [below](#a-pie-or-doughnut-from-a-crosstab) |
| `labels` | Rename series: `labels: "created=Raised, closed=Done"`: [below](#series-names) |
| `legend` | `true` / `false`. Left alone, it shows when there is more than one series |
| `width` `height` | Pixels, default 640 × 360. A bare name is read from a variable (`height: panel_height`), a quoted value is text. `height: auto` is below |
| `colors` `ramp` | Fixed colours: [below](#colours) |
| `line` `y2` `y2_title` `y2_max` `cumulative` `cumulative_as` `cumulative_label` | Bars with lines, a second axis, running totals: [below](#bars-with-lines-a-second-axis-running-totals) |
| `negate` | Hang a series below the baseline: [below](#negate--one-series-below-the-baseline) |
| `y_max` `legend_position` `center_text` | [below](#axis-maximum-legend-position-centre-text) |

Names in `line`, `y2`, `negate`, `cumulative`, `colors` and `labels` are **series names** (or,
for colours, category labels). Separate several with a comma or a semicolon, and quote the list.
A **quoted** list is literal text; a **bare** word is a variable, falling back to its own spelling
when there is none, so a palette can be kept in one place ([below](#parameters-from-variables)).
`x`, `y` and `from` name keys inside the result and are never looked up as variables.

A parameter that cannot apply, a colour that is not a hex code, `center_text` on a bar chart,
a name that matches no series: is **dropped and reported** (the render's diagnostics list it as
`chart_option_ignored`, naming the option). The chart still draws.

### What a chart can read

| `from:` is | Categories | Series |
|---|---|---|
| a `{% sql_aggregate %}` breakdown | `x` (default `label`) | one, from `y` (default `count`) |
| a crosstab | its rows | one per column. A pie or doughnut draws **one** of them, the first, or the one `y:` names |
| a time series | `labels` | the keys in `y` (default `created,closed`) |
| a **flags** result (`buckets` empty, `stages` present) | the stage `label` | one, `count`, with the stage `url` as the drill link |
| a **`{% version_rollup %}`** list | `x` (default `name`) | one per key in `y` (default `total`) |

```liquid
{% version_rollup from: issues, assign_to: versions %}
{% chart id: perversion, from: versions, type: stacked_bar, y: "open,closed", title: "Per version" %}
```

A value that is not a number (a date, an empty field) is a gap. A row's `url` is the drill
link of every bar on that row. A `{% sql_aggregate %}` result and a `{% version_rollup %}` row
carry one; a template cannot add a key to a row (Liquid cannot set hash keys), so a row
that has no `url` has no link.

### Colours

```liquid
{# a list, by position: the first series, the second series … #}
{% chart id: c, from: flow, y: "created,closed", colors: "#0072B2, #D55E00" %}

{# name=colour pairs, by series name or category label #}
{% chart id: health, from: by_health, colors: "Good=#2E7D32, Warn=#F9A825, Bad=#C62828" %}

{# ordered buckets: light to dark #}
{% chart id: age, from: by_age, ramp: sequential %}
```

- A colour is `#rgb` or `#rrggbb` (the `#` is optional), the same rule as the `hex_color` filter.
  Anything else is dropped and reported: never drawn.
- A **pie or doughnut**, and a **bar chart with one series**, are coloured **per category**: a
  list is by category position and a name is a category label. Categories you do not mention keep
  the palette colour. One colour alone on a one-series bar chart colours the whole series.
- Everywhere else colours are **per series**.
- Explicit colours beat `ramp`, and `ramp` beats the palette. `ramp: sequential` runs one hue from
  light to dark across the categories (or the series, on a multi-series chart), so "older" reads
  as "darker" in greyscale too.
- A bar chart coloured per category has no legend: the categories are named on the axis.
- **The list may be any length.** More colours than items: the extras are unused, with no notice,
  so a palette written for seven categories does not complain in the week there are six. Fewer
  colours than items: the list **repeats** (one notice, `chart_option_ignored`). The built-in
  palette is only reported as wrapped (`chart_palette_wrapped`) when it really repeats, that is
  when an item beyond its seventh colour has no colour of yours.

### Series names

A series has a **key** and a **label**. The key is the stable name a template types: `created`,
`closed`, `open_at_end`, `net`, or for a crosstab the value it grouped on (`on_time`, `late`). The
label is what the legend and the tooltips print.

- The labels of a **time series** are in the reader's language by default: "Created", "Closed",
  "Open at the end of the period", and for `net` the wording `{% sql_aggregate net: true %}` put in
  the result. A crosstab's labels were already translated, so `on_time` and `created` now behave
  alike.
- `labels: "created=Raised, closed=Done"` renames any series of any multi-series chart. The name
  on the left is the key (or the label as printed). A name that matches no series is reported
  (`chart_option_ignored`, option `labels`). `series_label:` still names a chart's single series,
  and `labels:` wins over both it and the translation.
- **`colors:`, `line:`, `y2:`, `negate:` and `cumulative:` match the key**, so
  `colors: "created=#0072B2"` works in every language and after a rename. The label as printed
  matches too, for a template that wrote it. A running total (`cumulative:`) is named after its
  source *as the legend prints it*: "Cumulative Created".
- A comma ends a name, so a label cannot contain one.

```liquid
{% chart id: flow, from: trend, y: "created,closed,open_at_end", line: open_at_end, y2: open_at_end,
         labels: "closed=Resolved", colors: "created=#0072B2, closed=#D55E00" %}
```

### Parameters from variables

`colors`, `line`, `y2`, `negate`, `cumulative` and `labels` follow the rule of every other text
parameter: **quoted is literal, bare is a variable**. The value is checked exactly as a literal
one is, a colour that is not a hex code is dropped and reported, and at most the first 100 items
of a list are read.

```liquid
{% assign palette = "Open=#D55E00, Blocked=#CC79A7, Done=#009E73" %}
{% chart id: a, from: by_state, type: doughnut, colors: palette %}
{% chart id: b, from: by_state_2, type: bar,      colors: palette %}

{# a bare name is still its own spelling when no variable has that name … #}
{% chart id: c, from: trend, y: "created,closed", line: closed %}
{# … and quotes say "never a variable", whatever the template assigned #}
{% chart id: d, from: trend, y: "created,closed", line: "closed" %}
```

### Bars with lines, a second axis, running totals

```liquid
{# weekly flow as bars, the backlog as a line on its own axis #}
{% chart id: flow, from: trend, y: "created,closed,open_at_end",
         line: open_at_end, y2: open_at_end, y_title: "Issues per week", y2_title: "Backlog" %}

{# a Pareto chart: the counts, and their running share on a 0-100 axis #}
{% chart id: pareto, from: causes, cumulative: count, cumulative_as: percent, y2_max: 100,
         y_title: "Issues", y2_title: "Cumulative %" %}
```

- `line: names` draws those series as lines over the bars. `y2: names` puts **line** series on a
  second axis on the right (a bar series named in `y2` stays on the first axis, and is reported).
  The second axis has no gridlines of its own.
- `cumulative: names` **adds** a line with the running total of each named series; the original
  stays. A period with no value carries the total forward. `cumulative_as: percent` makes it a
  share of the series total, and puts it on the second axis. The label is "Cumulative *name*" in
  the reader's language; `cumulative_label:` overrides it when you name exactly one series.
- Lines, a second axis and running totals are drawn on **vertical** bar and line charts. On a
  horizontal chart, a pie or a progress bar they are ignored and reported.
- On a stacked chart each line is its own line: lines are never added together.
- Drill links work on the points of a line as on bars.

### `negate`: one series below the baseline

```liquid
{% chart id: net, from: trend, type: stacked_bar, y: "created,closed", negate: closed %}
```

The named series is drawn as negative values, so a chart of what came in against what went out
hangs the second below the zero line. **Ticks, tooltips, titles and the chart's text description
show the magnitude**, "12", not "-12", in both outputs.

### Axis maximum, legend position, centre text

- `y_max: 100` ends the axis exactly at 100 (and `y2_max` the second axis). It never cuts data
  off: a maximum below the largest value is ignored and reported. It must be a positive number.
- `legend_position: top | bottom | right`. The default is below the chart, beside a pie.
- **A legend that does not fit wraps** onto further rows, on screen and in the PDF alike, and the
  plot gives up the room. With `height: auto` the chart grows by the rows (a fixed `height` keeps
  its size). Only at a hard limit: four rows above or below the chart, or as many as fit beside
  it: are the rest summarised as "+N"; the full names are in the tooltip of the "+N" and the
  chart reports it (`chart_legend_truncated`). A single label wider than a whole row is cut with
  an ellipsis, its full text in the tooltip (`chart_legend_label_shortened`).
- `center_text: "68%"` writes text in the hole of a `doughnut` (40 characters at most; ignored
  and reported on any other type). The size is chosen to fit the hole.

### Axes of counts

When every value on an axis is a whole number, issue counts, the axis steps in whole numbers
only: 0, 1, 2, never 1.5, in the PDF and on screen. A series with a fraction (hours, a percentage
to two places) keeps the usual steps, and so does an axis with a fractional `y_max`.

### A pie or doughnut from a crosstab

A crosstab holds a series per column; a pie draws **one**. The first, unless `y:` names another,
by key or by the label as printed:

```liquid
{% sql_aggregate from: issues, group_by: project, split_by: on_time, assign_to: split %}
{% chart id: late, from: split, type: doughnut, y: late, title: "Late issues per project" %}
```

Categories whose value is 0 (or missing) are **left out** of a pie or doughnut: no slice, and no
legend entry for a slice that is not there. Each remaining slice keeps its own colour and drill
link. A `y:` that names no series refuses the chart, naming the series there are. On any other
chart type a crosstab keeps all of its series and `y:` is not read.

### `height: auto`

`height: auto` sizes a **horizontal** bar chart from its category count, a row per category,
more rows when the bars are grouped: between 160 and 900 pixels. Past 900 the bars get thinner
and the page does not get longer (reported as `chart_height_clamped`). Every other chart type has
no row per category, so `auto` is the default height there. `width` has no `auto`.

### The two outputs

| | On screen | In a PDF |
|---|---|---|
| Element | `<canvas>` + a JSON data block | inline `<svg>` |
| Drawn by | Chart.js 4, bundled | The server, in Ruby |
| JavaScript | yes | none |
| Drill-through | click handler | real links, a PDF chart is clickable |
| Text | canvas pixels + an `aria-label` | selectable, with `<title>` / `<desc>` |

Everything the geometry depends on: value range, ticks, palette, label truncation, plot
rectangle: is computed once on the server and handed to both paths, so the two agree.

### Accessibility

Charts are readable without being seen. Every SVG carries a `<title>` and `<desc>` with the
numbers; every canvas carries the same sentence as an `aria-label`. The palette is the
Okabe-Ito set designed for the three common colour-vision deficiencies, and every fill has a
darker outline so two adjacent bars stay two bars in a greyscale print. Meaning is never
carried by colour alone.

## `{% mermaid %}`: diagrams

```liquid
{% mermaid id: approval %}
graph LR
  A[Submitted] --> B{Approved?}
  B -->|yes| C[Scheduled]
  B -->|no| A
{% endmermaid %}
```

Mermaid 11 ships inside the plugin. In a PDF the diagram is real vector graphics: selectable,
searchable, printable at any size.

**The body is not interpreted.** Mermaid syntax is full of `{`, `}` and `|`, which a template
language would otherwise read as its own markup. Write ordinary Mermaid.

| Parameter | Default | |
|---|---|---|
| `id` | `mermaid` | Identifies the diagram in the page |
| `interpolate` | `false` | Allows `{{ value }}` in the diagram |

With `interpolate: true`, `{{ something }}` is substituted, but `{% if %}` and `{% for %}` are
not run and filters are not applied. Build the text above the tag and interpolate one variable
if you need logic. Substituted values are escaped, because an issue subject is written by
whoever wrote the issue.

**When a diagram cannot be drawn** you get the diagram source, marked as undrawn: never a
blank space. That happens on wkhtmltopdf, which reports having JavaScript and cannot run any
library written in the last several years. The fix is to switch engines, not to change the
template.

A diagram over 16 KB of source is refused rather than spending the render budget on a drawing
nobody can read.

### Other JavaScript libraries

Nothing above is specific to Mermaid. Reference any library like any other asset, and it is
embedded in the document. To make the PDF wait for your drawing code, load the readiness
shell and wrap the drawing in `window.__rd.begin()` and `window.__rd.end()`:

```html
<script src="/plugin_assets/redmine_reporter_dashboards/javascripts/chart_shell.js"></script>
<p id="out"></p>
<script>
  window.__rd.begin();                       // synchronously, while the page is still loading
  setTimeout(function () {                   // your own, possibly late, drawing
    document.getElementById('out').textContent = 'drawn';
    window.__rd.end();                       // the PDF is printed after this
  }, 1500);
</script>
```

What the renderer does with it:

- **A document that loads `chart_shell.js` is waited for**, up to 10 seconds. `{% chart %}`
  loads the shell for you; with your own script you load it yourself, as above.
- **A document that does not load it is printed as soon as the page has loaded.** There is no
  fixed delay and nothing to wait for, so a plain report is not slowed down.
- **Call `begin()` while the page is loading**, not from a timer. Once nothing is pending the
  page counts as ready, and a `begin()` that arrives later reopens the wait only if the
  renderer has not already printed.
- **After 10 seconds the PDF is printed anyway**, with whatever has drawn so far, and the
  report is marked as degraded. Call `window.__rd.fail('reason')` instead of `end()` when your
  drawing gives up, so one broken chart does not hold the others.
- Not every engine can run script. wkhtmltopdf cannot run modern JavaScript; see
  `docs/engine-support-matrix.md`.

## `| qr_code`: QR codes

`{{ issue.url | qr_code }}` prints the text or URL as a QR code, an inline SVG 128 pixels
square; `{{ issue.url | qr_code: 96 }}` sets the size (32 to 1024). The code is drawn on the
Redmine server with `rqrcode`, which Redmine 7 already uses for two-factor authentication, so
nothing is fetched and it works in the browser and in the PDF alike. The "Issue document"
starter puts one under each issue.

The value is data: it becomes the pattern of the code and, escaped, the label a screen reader
reads, never markup. Where `rqrcode` cannot be loaded (an older Redmine), or the text is too
long for a printed QR code (over 500 bytes), or one document draws more than 100 codes or
spends more than 2 seconds on them (a report with one document per issue counts per document), the text itself is printed and the report's notice says why; the
render does not fail. Each code also counts against the report's own time limit.

## Page header and footer (PDF)

The template form has two plain-text fields next to the margins, **Page header** and **Page
footer**. They are printed on every page of the PDF, by the PDF engine, in the page margin.
Use them for what has to be on every page of a formal document: a form title, a document
number, "Page 1 of 2". Do not fake a footer with spacing in the template body; it drifts as
soon as the content changes.

| You write | You get |
|---|---|
| `Page {{page}} of {{pages}}` | one text, centred |
| `Handover form \| {{date}}` | left and right |
| `{{project}} \| {{template}} \| Page {{page}}` | left, centre and right |

Separate the parts with `|`. One part is centred, two are left and right, three are left,
centre and right. A fourth part is refused when you save. An empty part keeps its place, so
`| Page {{page}}` puts the page number on the right and leaves the left empty.

Tokens, in double braces: `{{page}}`, `{{pages}}`, `{{date}}` (the print date, in the
engine's own format), `{{project}}` and `{{template}}` (the project and template names).
Any other `{{...}}` is refused when you save, and the message lists the ones that work. The
text is plain text: `<b>` prints as `<b>`, and a project called `{{page}}` prints as text,
not as a page number.

Things to know:

- The furniture is printed **inside the page margin**. The default margins (15 mm top and
  bottom) leave room for it; with a margin of 0 or a few millimetres it is cut off. Set the
  margin to at least 12 mm on the side that carries text.
- Both fields are at most 255 characters.
- Both fields are part of the template bundle you export and import. A bundle written before
  they existed imports as a template with no header and footer.
- Output is PDF only; the on-screen report has no header or footer.
- An engine that cannot print them still draws the report. The report is marked as degraded
  and names the missing capability (`header`, `footer`), the way it does for any other
  capability. All three shipped engines can print both.

## Reading issue data directly

For a per-issue document, loop:

```liquid
{% for issue in issues %}
  <h2>#{{ issue.id }} {{ issue.subject }}</h2>
  {% if issue.target_version %}
    Version: <a href="{{ issue.target_version.url }}">{{ issue.target_version.name }}</a>
  {% endif %}
  {% assign cost = issue.custom_field_value[20] %}
  {% if cost %}Cost: {{ cost }}{% endif %}
{% endfor %}
```

`issue.target_version` is `nil` when there is none, so guard it. All its URLs are absolute, so
they survive export to PDF.

`issue.custom_field_value[id]` reads a custom field by numeric id, or by name
(`issue.custom_field_value["Department"]`, `{{ issue | custom_field: "Department" }}`,
`{{ issue | custom_field_by_id: 20 }}`).

**A field reads the way a person reads it.** A *user* field prints the person's name (as
Redmine formats it, in the installation's user format), an *enumeration* its label, a *version*
its name, and a field that allows several values gives a list of those. A locked user prints as
Redmine prints it; a user who has been deleted prints blank. The **stored value** (the user's
id, the enumeration's key, the version's id) is one explicit step away, with the same
visibility: `{{ issue | custom_field_raw: "Owner" }}` (name or id), `{{ issue.custom_field_value.raw[20] }}`, or
`cfv.raw` in a loop over `issue.custom_field_values`. `where_custom_field` matches either, so
`where_custom_field: "Owner", "Ann Example"` and `where_custom_field: "Owner", "10"` select the same
issues; `group_by_custom_field` groups by what is read. A field that is text, a number or a date is
not changed. **This changes what an existing template prints** for these three formats: a test
such as `{% if issue.custom_field_value[3] == "10" %}` must read `.raw[3]` now. Names, labels and
version names are shown as Redmine itself shows them in a field's own value: they are not
filtered by whether the viewer may otherwise see that user or version. A name is only shown where the field itself is visible to the report's user.

**Subtasks as a tree.** An issue has `root_id` (the top of its tree), `parent_id` and `depth`
(how many ancestors it has that the report's user may see: 0 for a top-level issue). `root_id` and
`parent_id` are nil when that issue is one the report's user may not see. Redmine's
own list shows subtasks in tree order when it is sorted by **Parent task**, which sorts by root
and then by position in the tree, so a saved query sorted that way gives a template the order,
and `depth` the indent:

```liquid
{% for issue in issues %}
  <div style="margin-left: {{ issue.depth | times: 16 }}px">#{{ issue.id }} {{ issue.subject }}</div>
{% endfor %}
```

`depth` costs two queries for the whole result however many issues it has.

Assign the field ids once at the top of the template. Assign the ids once at the
top of the template rather than repeating literals, so a template moved to another install has
one line to change. For per-version cost totals prefer `{% version_rollup %}`'s `.cost`: it
sums in SQL, where this accessor reads one issue at a time.

A per-issue document with a summary on top:

```liquid
{% sql_aggregate from: issues, group_by: tracker, assign_to: by_tracker %}

<h1>{{ project.name }}: open work</h1>
<p>{{ by_tracker.total }} issues:
{% for b in by_tracker.buckets %}{{ b.count }} {{ b.label }}{% unless forloop.last %}, {% endunless %}{% endfor %}
</p>

{% for issue in issues %}
  <h2>#{{ issue.id }}: {{ issue.subject }}</h2>
  <p>
    {{ issue.tracker }} · {{ issue.status }} · {{ issue.priority }}
    {% if issue.assignee %} · {{ issue.assignee }}{% endif %}
    {% if issue.due_date %} · due {{ issue.due_date }}{% endif %}
  </p>
{% endfor %}
```

Every object and accessor a template can read is listed in
[the drop reference](drop-reference.md), which is generated from the code.

### Descriptions and notes with images

`{{ issue.description | wiki }}` formats the text, but an inline image (`!shot.png!` in
Textile, `![](shot.png)` in Markdown) keeps its bare file name, so the report leaves it out and
says so. Give the filter the issue or the journal the text belongs to, and the image shows the
attachment, as on the issue page:

```liquid
{{ issue.description | wiki: issue }}
{% for journal in issue.journals %}
  {{ journal.notes | wiki: journal }}
{% endfor %}
```

An issue offers its own attachments, a journal those of its issue; the newest attachment with
that name wins, the name compared without case. Only attachments the reader may see are used.
They are embedded in the report under every asset policy. An image on another site stays out
under the **Bundled** policy. Several left-out images are named in one notice.

Embedded images count towards what a report may hold. Past it, a block says the images are too
large; the report page and the failure mail give both sizes.

## What the lint panel catches before you render

The lint panel and `rake reporter_dashboards:lint_templates` read the template without running
it. Four checks stop the faults that only show up when a report renders:

| Finding | What it means | Write instead |
|---|---|---|
| `liquid.parse_error` | The template does not parse the way reports are rendered (strict mode), so the render stops and there is no document. The line is the parser's. | Fix the construct it names |
| `liquid.unknown_filter` | `{{ x \| nl2br }}`: a filter neither Liquid nor this plugin has. A filter another plugin adds to Liquid does not count: reports render with Liquid's standard filters and this plugin's only. Filters are strict, so the whole report fails at that line. | `newline_to_br`; the panel suggests the nearest name |
| `liquid.unknown_accessor` | `issue.assigned_to`: not on the issue drop. It renders as nothing, silently, and every figure built on it is wrong. | `issue.assignee`; the drop reference lists what exists |
| `liquid.contains_reference` | `{% if closed_statuses contains issue.status %}`: `contains` compares with the object itself, and `issue.status` is never equal to a name or an id, so this is false for every issue. | `closed_names contains issue.status.name`, or `closed_ids contains issue.status_id` |

`liquid.unknown_accessor` checks the first accessor after `issue`, `issues`, `project`,
`time_entry` and `time_entries`, and stops checking a name your template assigns itself
(`{% assign issue = … %}`). The first three ask the running system what exists, and say
nothing in a process where it cannot answer; `contains_reference` is a pattern and always runs.

## Limits

Templates are bounded, and hitting a bound is a visible refusal with a correlation ID: never
a report that quietly covers less than it says.

| | |
|---|---|
| Collections | `.all` is the collection itself (`issues.all` = `issues`), so it has the same limits. At most 5 000 records per loop or list filter, and the report says when there were more. `issues.all[0]` is not the first record but the one with id 0: use `issues.first` |
| Crosstab cells | 5 000; past it drill URLs are dropped |
| Breakdown rows | 200, then the rest collapses into `Other` |
| Diagram source | 16 KB |
| Mail attachments | 10 MB total |
| Execution time and output size | Bounded per render; the message names which limit. The output limit is an administrator setting: 2 MB for a block and a preview, 16 MB for a report, by default |

A report reports on issues **or** time entries, never both.

## Deprecated: `{% geo_version_map %}`

It existed because the old issue drop exposed `issue.version` as a name only, with no id,
which made version-filtered URLs impossible to build from a template.

`issue.target_version` and `{% version_rollup %}` answer all of that directly. The tag still
works, logs one deprecation line per process, and the linter flags it. **It is removed in the
next minor version.** Replace it with `issue.target_version`.

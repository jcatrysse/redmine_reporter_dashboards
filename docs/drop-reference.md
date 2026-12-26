# Report template drop reference

<!-- GENERATED: do not edit. Written by `rake reporter_dashboards:drop_reference`
from `lib/redmine_reporter_dashboards/liquid/drop_reference.rb`, whose accessor
names come from the drops themselves at runtime. `script/gates/drop_reference_parity.sh`
fails the build if this file and the code disagree in either direction. -->

## IssueDrop

Reached from: assigned to a per-issue template; one issue of `issues`.

| Accessor | Type | Batch | Snippet | Notes |
|---|---|---|---|---|
| `id` | integer |  | `{{ issue.id }}` |  |
| `subject` | string |  | `{{ issue.subject }}` |  |
| `description` | text | yes | `{{ issue.description }}` | nil for an issue you may see but not open (redmine_view_issue_description) |
| `start_date` | date |  | `{{ issue.start_date }}` |  |
| `due_date` | date |  | `{{ issue.due_date }}` |  |
| `done_ratio` | integer |  | `{{ issue.done_ratio }}` |  |
| `estimated_hours` | decimal |  | `{{ issue.estimated_hours }}` |  |
| `total_estimated_hours` | decimal |  | `{{ issue.total_estimated_hours }}` | this issue and its descendants |
| `spent_hours` | decimal | yes | `{{ issue.spent_hours }}` | only the hours your role may see |
| `total_spent_hours` | decimal |  | `{{ issue.total_spent_hours }}` | this issue and its descendants |
| `created_on` | time |  | `{{ issue.created_on }}` | in the report actor's own time zone |
| `updated_on` | time |  | `{{ issue.updated_on }}` | in the report actor's own time zone |
| `closed_on` | time |  | `{{ issue.closed_on }}` | in the report actor's own time zone |
| `status` | ref |  | `{{ issue.status }}` | prints its name; compares with a string |
| `tracker` | ref |  | `{{ issue.tracker }}` |  |
| `priority` | ref |  | `{{ issue.priority }}` |  |
| `category` | ref |  | `{{ issue.category }}` |  |
| `author` | drop (UserDrop) |  | `{{ issue.author }}` |  |
| `assignee` | drop (UserDrop) |  | `{{ issue.assignee }}` |  |
| `project` | drop (ProjectDrop) |  | `{{ issue.project }}` |  |
| `parent` | drop (IssueDrop) |  | `{{ issue.parent }}` |  |
| `version` | drop (VersionDrop) |  | `{{ issue.version }}` |  |
| `target_version` | drop (VersionDrop) |  | `{{ issue.target_version }}` | the same object as `version` |
| `attachments` | collection (AttachmentDrop) | yes | `{{ issue.attachments }}` | empty for an issue you may not open (redmine_view_issue_description) |
| `time_entries` | collection (TimeEntryDrop) | yes | `{{ issue.time_entries }}` |  |
| `subtasks` | collection (IssueDrop) | yes | `{{ issue.subtasks }}` |  |
| `todolists_with_positions` | drop (TodoListsDrop) | yes | `{{ issue.todolists_with_positions }}` | the to-do lists your role may see; empty without redmine_issue_todo_lists2 |
| `journals` | drop (JournalsDrop) | yes | `{{ issue.journals }}` | the journals with notes you may read, oldest first; at most the 500 most recent |
| `notes` | collection (string) | yes | `{{ issue.notes }}` | the notes of `journals`, oldest first |
| `relations_from` | drop (IssueRelationsDrop) | yes | `{{ issue.relations_from }}` | relations from this issue to an issue you may see |
| `relations_to` | drop (IssueRelationsDrop) | yes | `{{ issue.relations_to }}` | relations from an issue you may see to this issue |
| `tags` | collection (string) | yes | `{{ issue.tags }}` | tag names, alphabetical; empty without redmine_tags |
| `story_points` | integer | yes | `{{ issue.story_points }}` | nil when not set or without redmine_agile |
| `color` | string | yes | `{{ issue.color }}` | the agile colour; nil when not set or without redmine_agile |
| `day_in_state` | time | yes | `{{ issue.day_in_state }}` | when the issue entered its status; nil without redmine_agile |
| `checklists` | collection (checklist item) | yes | `{{ issue.checklists }}` | `subject`, `is_done` (also `id_done`), `is_section`; empty without `view_checklists` or redmine_checklists |
| `helpdesk_ticket` | drop (HelpdeskTicketDrop) | yes | `{{ issue.helpdesk_ticket }}` | nil without `view_helpdesk_tickets` or redmine_contacts_helpdesk |
| `custom_field_values` | lookup (CustomFieldValuesDrop) | yes | `{{ issue.custom_field_values[42] }}` | by field id or by field name |
| `custom_field_value` | lookup (CustomFieldValuesDrop) | yes | `{{ issue.custom_field_value[42] }}` | the same object as `custom_field_values` |
| `status_id` | integer |  | `{{ issue.status_id }}` |  |
| `tracker_id` | integer |  | `{{ issue.tracker_id }}` |  |
| `priority_id` | integer |  | `{{ issue.priority_id }}` |  |
| `category_id` | integer |  | `{{ issue.category_id }}` |  |
| `author_id` | integer |  | `{{ issue.author_id }}` |  |
| `assigned_to_id` | integer |  | `{{ issue.assigned_to_id }}` |  |
| `project_id` | integer |  | `{{ issue.project_id }}` |  |
| `parent_id` | integer | yes | `{{ issue.parent_id }}` | nil when the parent is an issue you may not see |
| `root_id` | integer | yes | `{{ issue.root_id }}` | the top of the issue tree (the issue itself without a parent); nil when that issue is one you may not see |
| `depth` | integer | yes | `{{ issue.depth }}` | ancestors you may see: 0 top level, 1 a subtask, 2 its subtask. Sort the saved query by "Parent task" and indent by it |
| `fixed_version_id` | integer |  | `{{ issue.fixed_version_id }}` |  |
| `closed` | boolean |  | `{{ issue.closed }}` |  |
| `closed?` | boolean |  | `{{ issue.closed? }}` | the same as `closed` |
| `overdue` | boolean |  | `{{ issue.overdue }}` |  |
| `overdue?` | boolean |  | `{{ issue.overdue? }}` | the same as `overdue` |
| `private` | boolean |  | `{{ issue.private }}` |  |
| `is_private?` | boolean |  | `{{ issue.is_private? }}` | the same as `private` |
| `visible` | boolean |  | `{{ issue.visible }}` | to the actor this report is rendered as |
| `visible?` | boolean |  | `{{ issue.visible? }}` | the same as `visible` |
| `url` | url |  | `{{ issue.url }}` | absolute, so it survives a PDF and an e-mail; the `qr_code` filter draws it as a QR code; nil for an issue you may not open (redmine_view_issue_description) |
| `link` | html |  | `{{ issue.link }}` | an `<a>` element; already escaped; only its text for an issue you may not open (redmine_view_issue_description) |

## IssuesDrop

Reached from: assigned to a combined template.

Iterate it with `{% for issue in issues %}`; every accessor above is then available on `issue`, and the loop is what preloads the associations.

| Accessor | Type | Batch | Snippet | Notes |
|---|---|---|---|---|
| `size` | integer |  | `{{ issues.size }}` | counts in SQL; does not load the records |
| `first` | drop (IssueDrop) |  | `{{ issues.first }}` | or `first: 5` for the first five |
| `visible` | collection (IssueDrop) |  | `{{ issues.visible }}` | already the actor's visible scope; kept for readability |
| `all` | collection (IssueDrop) |  | `{{ issues.all }}` | REFUSED and recorded as a degradation: iterate instead |

## TimeEntryDrop

Reached from: assigned to a per-entry template; one entry of `time_entries`.

| Accessor | Type | Batch | Snippet | Notes |
|---|---|---|---|---|
| `id` | integer |  | `{{ time_entry.id }}` |  |
| `spent_on` | date |  | `{{ time_entry.spent_on }}` |  |
| `hours` | decimal |  | `{{ time_entry.hours }}` |  |
| `comments` | string |  | `{{ time_entry.comments }}` |  |
| `user` | drop (UserDrop) |  | `{{ time_entry.user }}` |  |
| `activity` | ref |  | `{{ time_entry.activity }}` |  |
| `activity_id` | integer |  | `{{ time_entry.activity_id }}` |  |
| `project` | drop (ProjectDrop) |  | `{{ time_entry.project }}` |  |
| `project_id` | integer |  | `{{ time_entry.project_id }}` |  |
| `issue_id` | integer |  | `{{ time_entry.issue_id }}` | nil for an entry booked on the project |
| `created_on` | time |  | `{{ time_entry.created_on }}` |  |
| `updated_on` | time |  | `{{ time_entry.updated_on }}` |  |
| `url` | url |  | `{{ time_entry.url }}` |  |

## TimeEntriesDrop

Reached from: assigned to a combined spent-time template.

Iterate it with `{% for time_entry in time_entries %}`.

| Accessor | Type | Batch | Snippet | Notes |
|---|---|---|---|---|
| `size` | integer |  | `{{ time_entries.size }}` | counts in SQL; does not load the records |
| `first` | drop (TimeEntryDrop) |  | `{{ time_entries.first }}` | or `first: 5` for the first five |
| `visible` | collection (TimeEntryDrop) |  | `{{ time_entries.visible }}` | already the actor's visible scope; kept for readability |
| `all` | collection (TimeEntryDrop) |  | `{{ time_entries.all }}` | REFUSED and recorded as a degradation: iterate instead |

## ProjectDrop

Reached from: always assigned: the template's own project; `block_project`, the project of the dashboard block (nil outside a block); `query.project`.

| Accessor | Type | Batch | Snippet | Notes |
|---|---|---|---|---|
| `id` | integer |  | `{{ project.id }}` |  |
| `name` | string |  | `{{ project.name }}` |  |
| `identifier` | string |  | `{{ project.identifier }}` |  |
| `description` | text |  | `{{ project.description }}` |  |
| `status` | integer |  | `{{ project.status }}` | 1 active, 5 closed, 9 archived |
| `url` | url |  | `{{ project.url }}` |  |
| `new_issue_url` | url | yes | `{{ project.new_issue_url }}` | Redmine's new-issue form here; nil when you may not add an issue here or no tracker is open to you |

## QueryDrop

Reached from: assigned when the report is built on a saved query the actor may see; nil otherwise.

| Accessor | Type | Batch | Snippet | Notes |
|---|---|---|---|---|
| `id` | integer |  | `{{ query.id }}` |  |
| `name` | string |  | `{{ query.name }}` |  |
| `url` | url |  | `{{ query.url }}` | the issue or spent-time list of this query, opened with `query_id` |
| `project` | drop (ProjectDrop) |  | `{{ query.project }}` | the project the query is stored in; nil for a global query |
| `filters` | collection (field, operator, values) |  | `{{ query.filters }}` | in the query's order; a filter on a field you cannot see is left out |
| `sort` | collection (field, direction) |  | `{{ query.sort }}` | `direction` is `asc` or `desc`; the same rule |

## QueriesDrop

Reached from: assigned only when the template declares extra lists; `queries.<name>` is the list named `<name>`.

Each `queries.<name>` is an issues collection, used like `issues`: `{% for issue in queries.lessons %}`. A list with no query chosen is empty, never nil. Filled only on a dashboard block and in the editor preview. `queries[name]` reads a list by a variable.

_No accessors of its own._

## ExtraListDrop

Reached from: `queries.<name>` or `queries[name]`: one extra list the template declares.

An issues collection like `issues`, plus `query` and `label`.

| Accessor | Type | Batch | Snippet | Notes |
|---|---|---|---|---|
| `size` | integer |  | `{{ queries.lessons.size }}` | counts in SQL; does not load the records |
| `first` | drop (IssueDrop) |  | `{{ queries.lessons.first }}` | or `first: 5` for the first five |
| `visible` | collection (IssueDrop) |  | `{{ queries.lessons.visible }}` | already the actor's visible scope; kept for readability |
| `all` | collection (IssueDrop) |  | `{{ queries.lessons.all }}` | REFUSED and recorded as a degradation: iterate instead |
| `query` | drop (QueryDrop) |  | `{{ queries.lessons.query }}` | the chosen saved query; nil when none is chosen or you cannot see it |
| `label` | string |  | `{{ queries.lessons.label }}` | the label the template form gives the list |

## SiteDrop

Reached from: always assigned: this Redmine.

| Accessor | Type | Batch | Snippet | Notes |
|---|---|---|---|---|
| `url` | url |  | `{{ site.url }}` | the root every URL a drop prints starts with, without a trailing slash |
| `name` | string |  | `{{ site.name }}` | the application title from Redmine's settings |

## UserDrop

Reached from: always assigned: the actor this report is rendered as.

| Accessor | Type | Batch | Snippet | Notes |
|---|---|---|---|---|
| `id` | integer |  | `{{ user.id }}` |  |
| `login` | string |  | `{{ user.login }}` |  |
| `firstname` | string |  | `{{ user.firstname }}` |  |
| `lastname` | string |  | `{{ user.lastname }}` |  |
| `name` | string |  | `{{ user.name }}` | Redmine's own display order |
| `url` | url |  | `{{ user.url }}` |  |

## VersionDrop

Reached from: `issue.version`, and `{% version_rollup %}`.

| Accessor | Type | Batch | Snippet | Notes |
|---|---|---|---|---|
| `name` | string |  | `{{ version.name }}` | prints its name; compares with a string |
| `description` | text |  | `{{ version.description }}` |  |
| `effective_date` | date |  | `{{ version.effective_date }}` | the due date of the version |
| `status` | string |  | `{{ version.status }}` | open, locked or closed |
| `sharing` | string |  | `{{ version.sharing }}` |  |
| `completed_percent` | decimal |  | `{{ version.completed_percent }}` |  |
| `project` | drop (ProjectDrop) |  | `{{ version.project }}` |  |
| `project_id` | integer |  | `{{ version.project_id }}` |  |
| `project_identifier` | string |  | `{{ version.project_identifier }}` |  |
| `project_name` | string |  | `{{ version.project_name }}` |  |
| `id` | integer |  | `{{ version.id }}` |  |
| `include?` | boolean |  | `{{ version.include? }}` | substring of the name, so `contains` works |
| `url` | url |  | `{{ version.url }}` |  |
| `roadmap_url` | url |  | `{{ version.roadmap_url }}` |  |
| `issues_url` | url |  | `{{ version.issues_url }}` |  |
| `open_issues_url` | url |  | `{{ version.open_issues_url }}` |  |
| `closed_issues_url` | url |  | `{{ version.closed_issues_url }}` |  |
| `time_url` | url |  | `{{ version.time_url }}` | the spent-time report for this version |

## AttachmentDrop

Reached from: `issue.attachments`.

| Accessor | Type | Batch | Snippet | Notes |
|---|---|---|---|---|
| `id` | integer |  | `{{ attachment.id }}` |  |
| `filename` | string |  | `{{ attachment.filename }}` |  |
| `filesize` | integer |  | `{{ attachment.filesize }}` |  |
| `content_type` | string |  | `{{ attachment.content_type }}` |  |
| `description` | string |  | `{{ attachment.description }}` |  |
| `created_on` | time |  | `{{ attachment.created_on }}` |  |
| `author` | drop (UserDrop) |  | `{{ attachment.author }}` |  |
| `url` | url |  | `{{ attachment.url }}` |  |
| `download_url` | url |  | `{{ attachment.download_url }}` | a report can only show it if the asset policy resolves it |

## CustomFieldValueDrop

Reached from: `issue.custom_field_values[42]`.

| Accessor | Type | Batch | Snippet | Notes |
|---|---|---|---|---|
| `id` | integer |  | `{{ field.id }}` |  |
| `name` | string |  | `{{ field.name }}` |  |
| `value` | string |  | `{{ field.value }}` | as a person reads it: a user field is the name, an enumeration the label, a version its name. An array for a multiple-value field |
| `raw` | string |  | `{{ field.raw }}` | what is stored: the user id, the enumeration key, the version id |

## CustomFieldValuesDrop

Reached from: `issue.custom_field_value` (`issue.custom_field_values` is the LIST of fields, each a CustomFieldValueDrop).

A BRACKET LOOKUP rather than a set of accessors: `{{ issue.custom_field_value[42] }}` by field id, or by field name. A field your role may not see resolves to nothing at all: not to a blank value, and not to the field name with an empty cell. The value is what a person reads (a user field prints the name); the stored value is `{{ issue.custom_field_value.raw[42] }}`, same rules.

| Accessor | Type | Batch | Snippet | Notes |
|---|---|---|---|---|
| `raw` | lookup (CustomFieldValuesDrop) |  | `{{ issue.custom_field_value.raw[42] }}` | the same lookup, answering the STORED value: the user id, the enumeration key, the version id |

## TodoListsDrop

Reached from: `issue.todolists_with_positions`.

Iterate `items`: `{% for list in issue.todolists_with_positions.items %}`. Only lists in projects where your role may view to-do lists are listed, ordered by title, and the list is empty when redmine_issue_todo_lists2 is not installed or the issue is outside the report. A title is the author's text: print it as `{{ list.title | escape }}`.

| Accessor | Type | Batch | Snippet | Notes |
|---|---|---|---|---|
| `items` | collection (TodoListDrop) |  | `{{ issue.todolists_with_positions.items }}` | already loaded by `issue.todolists_with_positions` |
| `size` | integer |  | `{{ issue.todolists_with_positions.size }}` |  |
| `first` | drop (TodoListDrop) |  | `{{ issue.todolists_with_positions.first }}` |  |

## TodoListDrop

Reached from: `issue.todolists_with_positions.items`.

| Accessor | Type | Batch | Snippet | Notes |
|---|---|---|---|---|
| `id` | integer |  | `{{ list.id }}` | the to-do list's id |
| `project_id` | integer |  | `{{ list.project_id }}` |  |
| `title` | string |  | `{{ list.title }}` |  |
| `description` | text |  | `{{ list.description }}` |  |
| `last_updated` | time |  | `{{ list.last_updated }}` | in the report actor's own time zone |
| `remove_closed_issues` | boolean |  | `{{ list.remove_closed_issues }}` |  |
| `position` | integer |  | `{{ list.position }}` | the issue's position on this list |
| `url` | url |  | `{{ list.url }}` |  |

## JournalsDrop

Reached from: `issue.journals`.

Already loaded and bounded: at most the 500 most recent journals with notes per issue, oldest first, so `all` is safe here. Only journals you may read: private notes need "View private notes" (or being their author), and an issue you may not open under redmine_view_issue_description has none. A note is author text: print it with `| textilize` or `| wiki`.

| Accessor | Type | Batch | Snippet | Notes |
|---|---|---|---|---|
| `all` | collection (JournalDrop) |  | `{{ issue.journals.all }}` |  |
| `visible` | collection (JournalDrop) |  | `{{ issue.journals.visible }}` | the same as `all` |
| `size` | integer |  | `{{ issue.journals.size }}` |  |
| `first` | drop (JournalDrop) |  | `{{ issue.journals.first }}` |  |
| `last` | drop (JournalDrop) |  | `{{ issue.journals.last }}` | the most recent |
| `empty?` | boolean |  | `{{ issue.journals.empty? }}` |  |

## JournalDrop

Reached from: `issue.journals`.

| Accessor | Type | Batch | Snippet | Notes |
|---|---|---|---|---|
| `id` | integer |  | `{{ journal.id }}` |  |
| `notes` | text |  | `{{ journal.notes }}` |  |
| `created_on` | time |  | `{{ journal.created_on }}` | in the report actor's own time zone |
| `private_notes` | boolean |  | `{{ journal.private_notes }}` |  |
| `user` | drop (UserDrop) |  | `{{ journal.user }}` |  |
| `issue` | drop (IssueDrop) |  | `{{ journal.issue }}` | the issue that lists it |
| `attachments` | collection (AttachmentDrop) | yes | `{{ journal.attachments }}` | the files added with this note |
| `url` | url |  | `{{ journal.url }}` |  |

## IssueRelationsDrop

Reached from: `issue.relations_from`, `issue.relations_to`.

Only relations whose other issue you may see.

| Accessor | Type | Batch | Snippet | Notes |
|---|---|---|---|---|
| `all` | collection (IssueRelationDrop) |  | `{{ issue.relations_from.all }}` |  |
| `visible` | collection (IssueRelationDrop) |  | `{{ issue.relations_from.visible }}` | the same as `all` |
| `size` | integer |  | `{{ issue.relations_from.size }}` |  |
| `first` | drop (IssueRelationDrop) |  | `{{ issue.relations_from.first }}` |  |
| `last` | drop (IssueRelationDrop) |  | `{{ issue.relations_from.last }}` |  |
| `empty?` | boolean |  | `{{ issue.relations_from.empty? }}` |  |

## IssueRelationDrop

Reached from: `issue.relations_from`, `issue.relations_to`.

| Accessor | Type | Batch | Snippet | Notes |
|---|---|---|---|---|
| `id` | integer |  | `{{ relation.id }}` |  |
| `relation_type` | string |  | `{{ relation.relation_type }}` | `relates`, `blocks`, `precedes`, … |
| `delay` | integer |  | `{{ relation.delay }}` | days, for `precedes`/`follows` |
| `issue_from` | drop (IssueDrop) |  | `{{ relation.issue_from }}` |  |
| `issue_to` | drop (IssueDrop) |  | `{{ relation.issue_to }}` |  |

## HelpdeskTicketDrop

Reached from: `issue.helpdesk_ticket` (redmine_contacts_helpdesk).

| Accessor | Type | Batch | Snippet | Notes |
|---|---|---|---|---|
| `id` | integer |  | `{{ ticket.id }}` |  |
| `from_address` | string |  | `{{ ticket.from_address }}` |  |
| `to_address` | string |  | `{{ ticket.to_address }}` |  |
| `cc_address` | string |  | `{{ ticket.cc_address }}` |  |
| `message_id` | string |  | `{{ ticket.message_id }}` |  |
| `is_incoming` | boolean |  | `{{ ticket.is_incoming }}` |  |
| `ticket_date` | time |  | `{{ ticket.ticket_date }}` | in the report actor's own time zone |
| `vote` | integer |  | `{{ ticket.vote }}` |  |
| `vote_comment` | text |  | `{{ ticket.vote_comment }}` |  |
| `reaction_time` | integer |  | `{{ ticket.reaction_time }}` | minutes |
| `first_response_time` | integer |  | `{{ ticket.first_response_time }}` | minutes |
| `resolve_time` | integer |  | `{{ ticket.resolve_time }}` | minutes |
| `contact` | drop (ContactDrop) | yes | `{{ ticket.contact }}` | nil when you may not see the contact |
| `messages` | collection (JournalMessageDrop) | yes | `{{ ticket.messages }}` | the journals carrying a message, oldest first |

## JournalMessageDrop

Reached from: `issue.helpdesk_ticket.messages`.

| Accessor | Type | Batch | Snippet | Notes |
|---|---|---|---|---|
| `id` | integer |  | `{{ message.id }}` |  |
| `notes` | text |  | `{{ message.notes }}` |  |
| `created_on` | time |  | `{{ message.created_on }}` | in the report actor's own time zone |
| `private_notes` | boolean |  | `{{ message.private_notes }}` |  |
| `user` | drop (UserDrop) |  | `{{ message.user }}` |  |
| `is_incoming` | boolean |  | `{{ message.is_incoming }}` |  |
| `to_address` | string |  | `{{ message.to_address }}` |  |
| `cc_address` | string |  | `{{ message.cc_address }}` |  |
| `bcc_address` | string |  | `{{ message.bcc_address }}` |  |
| `message_id` | string |  | `{{ message.message_id }}` |  |

## ContactDrop

Reached from: `issue.helpdesk_ticket.contact` (redmine_contacts).

| Accessor | Type | Batch | Snippet | Notes |
|---|---|---|---|---|
| `id` | integer |  | `{{ contact.id }}` |  |
| `name` | string |  | `{{ contact.name }}` |  |
| `first_name` | string |  | `{{ contact.first_name }}` |  |
| `middle_name` | string |  | `{{ contact.middle_name }}` |  |
| `last_name` | string |  | `{{ contact.last_name }}` |  |
| `company` | string |  | `{{ contact.company }}` |  |
| `job_title` | string |  | `{{ contact.job_title }}` |  |
| `is_company` | boolean |  | `{{ contact.is_company }}` |  |
| `primary_email` | string |  | `{{ contact.primary_email }}` |  |
| `emails` | collection (string) |  | `{{ contact.emails }}` |  |
| `phones` | collection (string) |  | `{{ contact.phones }}` |  |
| `website` | string |  | `{{ contact.website }}` |  |

## NamedRefDrop

Reached from: `issue.status`, `.tracker`, `.priority`, `.category`, `time_entry.activity`.

| Accessor | Type | Batch | Snippet | Notes |
|---|---|---|---|---|
| `id` | integer |  | `{{ status.id }}` |  |
| `name` | string |  | `{{ status.name }}` |  |
| `include?` | boolean |  | `{{ status.include? }}` | substring of the name, so `contains` works |
| `url` | url |  | `{{ status.url }}` | nil where Redmine has no page for it |

## RecordDrop

Reached from: the base of every single-record drop.

| Accessor | Type | Batch | Snippet | Notes |
|---|---|---|---|---|
| `id` | integer |  | `{{ record.id }}` |  |

## ListDrop

Reached from: the base of every already-loaded, bounded list.

Unlike a collection, `all` is answered: the rows are already in memory and their number is bounded.

| Accessor | Type | Batch | Snippet | Notes |
|---|---|---|---|---|
| `all` | collection |  | `{{ list.all }}` |  |
| `visible` | collection |  | `{{ list.visible }}` | the same as `all` |
| `size` | integer |  | `{{ list.size }}` |  |
| `first` | drop |  | `{{ list.first }}` |  |
| `last` | drop |  | `{{ list.last }}` |  |
| `empty?` | boolean |  | `{{ list.empty? }}` |  |

## CollectionDrop

Reached from: the base of every collection drop.

A collection is also indexable by id, `{{ issues[42] }}`, and iterating it is what preloads the associations, which is why `all` is refused.

| Accessor | Type | Batch | Snippet | Notes |
|---|---|---|---|---|
| `size` | integer |  | `{{ issues.size }}` | counts in SQL; does not load the records |
| `first` | drop |  | `{{ issues.first }}` | or `first: 5` for the first five |
| `visible` | collection |  | `{{ issues.visible }}` | already the actor's visible scope; kept for readability |
| `all` | collection |  | `{{ issues.all }}` | REFUSED and recorded as a degradation: iterate instead |

## UsersDrop

Reached from: not assigned by any surface today.

Shipped for completeness; nothing hands one to a template, so this row exists to make its absence from the vocabulary deliberate.

| Accessor | Type | Batch | Snippet | Notes |
|---|---|---|---|---|
| `size` | integer |  | `{{ users.size }}` | counts in SQL; does not load the records |
| `first` | drop (UserDrop) |  | `{{ users.first }}` | or `first: 5` for the first five |
| `visible` | collection (UserDrop) |  | `{{ users.visible }}` | already the actor's visible scope; kept for readability |
| `all` | collection (UserDrop) |  | `{{ users.all }}` | REFUSED and recorded as a degradation: iterate instead |

## ProjectsDrop

Reached from: not assigned by any surface today.

Shipped for completeness; nothing hands one to a template.

| Accessor | Type | Batch | Snippet | Notes |
|---|---|---|---|---|
| `size` | integer |  | `{{ projects.size }}` | counts in SQL; does not load the records |
| `first` | drop (ProjectDrop) |  | `{{ projects.first }}` | or `first: 5` for the first five |
| `visible` | collection (ProjectDrop) |  | `{{ projects.visible }}` | already the actor's visible scope; kept for readability |
| `all` | collection (ProjectDrop) |  | `{{ projects.all }}` | REFUSED and recorded as a degradation: iterate instead |

# frozen_string_literal: true

# Synthetic data for the UX walkthrough (test/walkthrough/README.md). Run in a
# DEVELOPMENT database through `rails runner`, never against a test or production one.
# Idempotent: a second run leaves the data as the first left it.
#
# Users (password WALK_PASSWORD, default Walkthrough1!):
#   admin    administrator
#   manager  role "Report manager": every permission of this plugin plus core's usual
#   beheerder the same role as manager, with Dutch as language (the "words" check)
#   reader   role "Report reader": view issues, the dashboard and the reports, nothing else
#   viewer   core role "Reporter" only: a member WITHOUT any permission of this plugin
#   outsider no membership
# Projects:
#   harbour        "Harbour survey 2026", private, both plugin modules on
#   harbour-north  subproject "North quay", private, ONLY the dashboards module on
#   fleet          "Fleet maintenance", private, both plugin modules on
#   plain          "Office move", private, neither plugin module on
#
# WALK_RESET=1 first deletes everything this plugin stored (templates, dashboard tabs,
# schedules, share links, sent mail, My page report blocks), so that each walk starts
# from the same state. Core data is kept.

# Refused outside development: it resets the password of the existing `admin` account and of
# the walk users to a default that is public in this repository.
abort 'test/walkthrough/seed.rb runs in the development environment only.' unless Rails.env.development?

PASSWORD = ENV.fetch('WALK_PASSWORD', 'Walkthrough1!')
RNG = Random.new(20_261_216)

def walk_user(login, firstname, lastname, admin: false, language: 'en')
  user = User.find_by(login: login) ||
         User.new(login: login, firstname: firstname, lastname: lastname, mail: "#{login}@example.net")
  user.admin = admin
  user.assign_attributes(firstname: firstname, lastname: lastname)
  user.language = language
  user.password = user.password_confirmation = PASSWORD
  user.must_change_passwd = false
  user.status = User::STATUS_ACTIVE
  user.save!
  user
end

if ENV['WALK_RESET'] == '1'
  conn = ActiveRecord::Base.connection
  conn.tables.select { |t| t.start_with?('reporter_dashboards_') || t == 'reporter_project_tabs' }
             .each { |t| conn.execute("DELETE FROM #{conn.quote_table_name(t)}") }
  UserPreference.find_each do |pref|
    layout = pref.my_page_layout
    next unless layout.values.flatten.any? { |b| b.to_s.start_with?('report_by_') }

    pref.my_page_layout = layout.transform_values { |list| list.reject { |b| b.to_s.start_with?('report_by_') } }
    pref.save!
  end
end

Setting.default_language = 'en'
Setting.text_formatting = 'common_mark'
Setting.host_name = '127.0.0.1:3000'

admin = walk_user('admin', 'Ada', 'Admin', admin: true)
User.current = admin
manager  = walk_user('manager', 'Mira', 'Manager')
dutch    = walk_user('beheerder', 'Bram', 'Beheerder', language: 'nl')
reader   = walk_user('reader', 'Ruben', 'Reader')
viewer   = walk_user('viewer', 'Vera', 'Viewer')
_outsider = walk_user('outsider', 'Otto', 'Outsider')
crew = [%w[surveyor1 Sam Surveyor], %w[surveyor2 Lena Hydro], %w[surveyor3 Tom Geo]].map do |l, f, n|
  walk_user(l, f, n)
end

plugin_perms = Redmine::AccessControl.permissions
                                     .select { |p| p.project_module.to_s.start_with?('reporter') }
                                     .map(&:name)
core_manager = Role.find_by(name: 'Manager')&.permissions || []

report_manager = Role.find_by(name: 'Report manager') || Role.new(name: 'Report manager', assignable: true)
report_manager.permissions = (core_manager + plugin_perms).uniq
report_manager.issues_visibility = 'all'
report_manager.save!

report_reader = Role.find_by(name: 'Report reader') || Role.new(name: 'Report reader', assignable: false)
report_reader.permissions = %i[view_issues view_time_entries view_reporter_project_page
                               view_reporter_dashboards_reports]
report_reader.issues_visibility = 'all'
report_reader.save!

core_reporter = Role.find_by!(name: 'Reporter')
developer = Role.find_by!(name: 'Developer')

BOTH = %w[issue_tracking time_tracking news documents files wiki repository boards calendar gantt
          reporter_project_dashboards reporter_dashboards_reports].freeze

def walk_project(identifier, name, modules, parent: nil)
  project = Project.find_by(identifier: identifier) || Project.new(identifier: identifier)
  project.name = name
  project.description = "#{name}. Synthetic data for the UX walkthrough."
  project.is_public = false
  project.enabled_module_names = modules
  project.trackers = Tracker.all
  project.save!
  project.set_parent!(parent) if parent && project.parent_id != parent.id
  project
end

harbour = walk_project('harbour', 'Harbour survey 2026', BOTH)
north   = walk_project('harbour-north', 'North quay', BOTH - %w[reporter_dashboards_reports], parent: harbour)
fleet   = walk_project('fleet', 'Fleet maintenance', BOTH)
plain   = walk_project('plain', 'Office move', BOTH - %w[reporter_project_dashboards reporter_dashboards_reports])
# Each new root project renumbers the nested set (roots sort by name), so the objects above
# hold stale lft/rgt; on a fresh database `north.root` was then nil when its issues were saved.
[harbour, north, fleet, plain].each(&:reload)

def member!(user, project, roles)
  m = Member.find_by(user_id: user.id, project_id: project.id) || Member.new(principal: user, project: project)
  m.role_ids = roles.map(&:id)
  m.save!
end

[harbour, north, fleet, plain].each do |p|
  member!(manager, p, [report_manager])
  member!(dutch, p, [report_manager])
  member!(reader, p, [report_reader])
  member!(viewer, p, [core_reporter])
  crew.each { |u| member!(u, p, [developer]) }
end

# Custom fields
def walk_cf(klass, name, attrs)
  cf = klass.find_by(name: name) || klass.new(name: name)
  cf.assign_attributes(attrs)
  cf.save!
  cf
end
area = walk_cf(IssueCustomField, 'Survey area',
               field_format: 'list', possible_values: ['North quay', 'South quay', 'Basin', 'Lock'],
               is_for_all: true, is_filter: true, tracker_ids: Tracker.pluck(:id))
points = walk_cf(IssueCustomField, 'Effort points',
                 field_format: 'int', is_for_all: true, is_filter: true, tracker_ids: Tracker.pluck(:id))
inspection = walk_cf(IssueCustomField, 'Inspection date',
                     field_format: 'date', is_for_all: true, is_filter: true, tracker_ids: Tracker.pluck(:id))
walk_cf(TimeEntryCustomField, 'Vessel', field_format: 'list',
                                        possible_values: ['RV Tern', 'RV Plover', 'Workboat 3'])

versions = {
  harbour => [['Phase 1 mobilisation', '2026-04-30', 'closed'], ['Phase 2 fieldwork', '2026-09-30', 'open'],
              ['Phase 3 reporting', '2027-01-31', 'open']],
  north => [['North quay soundings', '2026-11-15', 'open']],
  fleet => [['Winter overhaul', '2027-02-28', 'open']]
}
versions.each do |p, list|
  list.each do |name, date, _status|
    v = Version.find_by(project_id: p.id, name: name) || Version.new(project: p, name: name)
    v.effective_date = Date.parse(date)
    v.status = 'open' # closed at the end, once the issues are assigned
    v.save!
  end
end

SUBJECTS = ['Multibeam pass', 'Tide gauge check', 'Sound velocity cast', 'Quay wall inspection',
            'Patch test', 'Data cleaning', 'Chart update', 'Sediment sample', 'Crane certification',
            'Engine service', 'Hull cleaning', 'GNSS base station', 'Safety drill', 'Client review',
            'Draft report', 'Fender survey', 'Dredging check', 'Buoy relocation'].freeze

closed_statuses = IssueStatus.where(is_closed: true).to_a
open_statuses = IssueStatus.where(is_closed: false).to_a
plan = { harbour => 70, north => 20, fleet => 20 }
plan.each do |p, count|
  existing = Issue.where(project_id: p.id).count
  p_versions = Version.where(project_id: p.id).to_a
  (existing...count).each do |i|
    tracker = Tracker.all.to_a[i % Tracker.count]
    created = Date.new(2026, 1, 5) + RNG.rand(0..330)
    issue = Issue.new(project: p, tracker: tracker, author: [manager, *crew][i % 4],
                      subject: "#{SUBJECTS[i % SUBJECTS.size]} #{p.identifier.split('-').last} #{i + 1}",
                      description: "Synthetic issue #{i + 1} for the walkthrough.",
                      priority: IssuePriority.all.to_a[i % IssuePriority.count],
                      assigned_to: [nil, manager, *crew][i % 5],
                      fixed_version: p_versions.any? ? p_versions[i % p_versions.size] : nil,
                      start_date: created, due_date: created + RNG.rand(3..40),
                      estimated_hours: [2, 4, 8, 16, nil][i % 5])
    issue.status = tracker.default_status
    issue.custom_field_values = { area.id => area.possible_values[i % 4], points.id => (i % 8) + 1,
                                  inspection.id => (created + 14).to_s }
    issue.save!
  end
end

activities = TimeEntryActivity.all.to_a
Issue.where(project_id: plan.keys.map(&:id)).order(:id).each_with_index do |issue, i|
  next if TimeEntry.where(issue_id: issue.id).exists?

  (1 + (i % 3)).times do |k|
    TimeEntry.create!(project: issue.project, issue: issue, user: [manager, *crew][(i + k) % 4],
                      author: admin, hours: [0.5, 1, 2, 3.5, 6][(i + k) % 5],
                      spent_on: issue.start_date + k, activity: activities[(i + k) % activities.size],
                      comments: "Synthetic time #{k + 1}")
  end
end

# Status and dates are set in a pass of their own, after every save, so that nothing a
# later save does can move them, and a second run gives the same answer as the first.
# rubocop:disable Style/CombinableLoops -- must run after the time entries above
Issue.where(project_id: plan.keys.map(&:id)).order(:id).each_with_index do |issue, i|
  created = issue.start_date
  target = if created < Date.new(2026, 9, 1) && i.even? then closed_statuses[i % closed_statuses.size]
           else open_statuses[i % open_statuses.size]
           end
  closed_on = target.is_closed? ? created + (i % 45) + 2 : nil
  # rubocop:disable Rails/SkipsModelValidations -- past dates are the point of the seed
  Issue.where(id: issue.id).update_all(status_id: target.id, created_on: created.to_time + 9.hours,
                                       updated_on: (closed_on || created).to_time + 10.hours,
                                       closed_on: closed_on && (closed_on.to_time + 10.hours),
                                       done_ratio: target.is_closed? ? 100 : (i * 7) % 90)
  # rubocop:enable Rails/SkipsModelValidations
end
# rubocop:enable Style/CombinableLoops

# Templates of this plugin, written here rather than through the gallery (the walk does that).
T = RedmineReporterDashboards::Template
def walk_template(name, attrs)
  t = T.find_by(name: name) || T.new(name: name)
  t.assign_attributes(attrs)
  t.save!
  t
end

STATUS_TABLE = <<~'LIQUID'
  {% sql_aggregate from: issues, group_by: status, drill: true, assign_to: by_status %}
  <h1>Open work, {{ project.name }}</h1>
  <table>
    <thead><tr><th>Status</th><th class="rrd-number">Issues</th></tr></thead>
    <tbody>
    {% for bucket in by_status.buckets %}
      <tr><td>{{ bucket.label }}</td><td class="rrd-number">{{ bucket.count }}</td></tr>
    {% endfor %}
    </tbody>
  </table>
LIQUID

ISSUE_LIST = <<~'LIQUID'
  <h1>Issue list, {{ project.name }}</h1>
  <table>
    <thead><tr><th>#</th><th>Subject</th><th>Status</th><th>Assignee</th></tr></thead>
    <tbody>
    {% for issue in issues %}
      <tr><td>{{ issue.id }}</td><td>{{ issue.subject }}</td><td>{{ issue.status }}</td>
          <td>{% if issue.assignee %}{{ issue.assignee.name }}{% endif %}</td></tr>
    {% endfor %}
    </tbody>
  </table>
LIQUID

CHART = <<~'LIQUID'
  {% sql_aggregate from: issues, period: month, periods: 6, assign_to: per_month %}
  <h1>Created and closed, {{ project.name }}</h1>
  <div class="rrd-card">
    {% chart id: trend, from: per_month, type: line, y: "created,closed", title: "Created and closed per month", x_title: "Month" %}
  </div>
LIQUID

SINGLE = <<~'LIQUID'
  <h1>{{ issue.tracker }} #{{ issue.id }}: {{ issue.subject }}</h1>
  <p class="rrd-muted">{{ issue.status }} · {{ issue.priority }}</p>
  <p>{{ issue.description }}</p>
LIQUID

walk_template('Issue list', project: harbour, author: manager, content: ISSUE_LIST, source: 'issues',
                            output: 'combined', visibility: T::VISIBILITY_PUBLIC,
                            description: 'Every issue in the project with its status and assignee')
walk_template('Created and closed per month', project: harbour, author: manager, content: CHART,
                                              source: 'issues', output: 'combined',
                                              visibility: T::VISIBILITY_PRIVATE,
                                              description: 'Line chart of the last six months')
walk_template('Issue sheet', project: harbour, author: manager, content: SINGLE, source: 'issues',
                             output: 'per_record', visibility: T::VISIBILITY_ROLES,
                             roles: [report_manager], description: 'One page per issue')
walk_template('Open work by status', project: nil, author: admin, content: STATUS_TABLE,
                                     source: 'issues', output: 'combined',
                                     visibility: T::VISIBILITY_PUBLIC,
                                     description: 'Global: issue count per status for any project')
walk_template('Fleet open work', project: fleet, author: manager, content: STATUS_TABLE,
                                 source: 'issues', output: 'combined',
                                 visibility: T::VISIBILITY_PUBLIC,
                                 description: 'Status table for the fleet project')

versions.each do |p, list|
  list.each do |name, _date, status|
    Version.where(project_id: p.id, name: name).update_all(status: status) # rubocop:disable Rails/SkipsModelValidations
  end
end

puts "seeded: #{Issue.count} issues, #{TimeEntry.count} time entries, #{T.count} templates"

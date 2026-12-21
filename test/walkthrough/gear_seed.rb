# frozen_string_literal: true

# The data of gear.mjs, on top of seed.rb (run that first). Development only, like seed.rb.
# Synthetic data only. Each run puts the dashboard and the My pages back in the same state.
#
# - templates: a plain chart, one with two extra lists, one with another list name, a
#   spent-time chart, a spent-time table, one that cannot render, one with a long name;
# - queries: of Harbour, of another project, "For all projects", private, visible to roles
#   (one of them held by nobody), with a long name, and two over spent time;
# - Harbour » Project dashboard » "Charts": the plain chart next to a core block, the two
#   lists, spent time, and the report that cannot render;
# - "Old dock", a CLOSED project with the same chart; Harbour without the Support tracker;
#   surveyor3 locked;
# - My page of manager, beheerder and reader: both report blocks and a core block; the
#   spent-time block of beheerder is set to Old dock, which beheerder cannot open.
#
# WALK_THEME sets the theme ('' is Redmine's default).
abort 'gear_seed.rb runs in the development environment only.' unless Rails.env.development?

T = RedmineReporterDashboards::Template
Setting.ui_theme = ENV.fetch('WALK_THEME', '')
admin, manager, dutch, reader = %w[admin manager beheerder reader].map { |login| User.find_by!(login: login) }
User.current = admin
harbour = Project.find_by!(identifier: 'harbour')
fleet = Project.find_by!(identifier: 'fleet')
harbour.trackers = Tracker.where.not(name: 'Support')
User.find_by!(login: 'surveyor3').lock!

dock = Project.find_by(identifier: 'dock') || Project.new(identifier: 'dock', name: 'Old dock', is_public: false)
dock.status = Project::STATUS_ACTIVE
dock.enabled_module_names = harbour.enabled_module_names
dock.save!
if dock.members.empty?
  Member.create!(principal: manager, project: dock, roles: [Role.find_by!(name: 'Report manager')])
end
nobody = Role.find_by(name: 'Report auditor') || Role.create!(name: 'Report auditor')

def gear_template(name, content, attrs = {})
  t = T.find_by(name: name) || T.new(name: name)
  t.update!({ project: Project.find_by!(identifier: 'harbour'), author: User.find_by!(login: 'manager'),
              content: content, source: 'issues', output: 'combined',
              visibility: T::VISIBILITY_PUBLIC }.merge(attrs))
  t
end

BAR = <<~LIQUID
  {% sql_aggregate from: issues, period: month, periods: 12, assign_to: per_month %}
  <div class="rrd-card">
    {% chart id: trend, from: per_month, type: bar, y: "created,closed", title: "Created and closed per month", x_title: "Month" %}
  </div>
LIQUID
LISTS = <<~'LIQUID'
  <h2>Lessons ({{ queries.lessons.size }})</h2>
  <ul>{% for i in queries.lessons limit: 5 %}<li>#{{ i.id }} {{ i.subject }}</li>{% endfor %}</ul>
  <h2>Open risks ({{ queries.risks.size }})</h2>
  <ul>{% for i in queries.risks limit: 5 %}<li>#{{ i.id }} {{ i.subject }}</li>{% endfor %}</ul>
LIQUID
HOURS = <<~LIQUID
  {% sql_aggregate from: time_entries, group_by: activity, measure: hours, assign_to: per_activity %}
  <div class="rrd-card">{% chart id: hours, from: per_activity, type: bar, title: "Hours per activity" %}</div>
LIQUID

bar = gear_template('Bar, created vs closed per month', BAR, project: nil, author: admin)
lists = gear_template('Weekly review', LISTS,
                      extra_lists: [{ 'name' => 'lessons', 'label' => 'Lessons learned' },
                                    { 'name' => 'risks', 'label' => 'Open risks' }])
gear_template('Team meeting', '<h2>To do ({{ queries.todo.size }})</h2>',
              extra_lists: [{ 'name' => 'todo', 'label' => 'To do' }])
hours = gear_template('Hours per activity', HOURS, project: nil, author: admin, source: 'time_entries')
gear_template('Number of time entries', '<h2>{{ time_entries.size }} entries</h2>', source: 'time_entries')
broken = gear_template('Unfinished report', '{% if %}')
gear_template('Monthly overview of all created and closed work orders for the client meeting', BAR)

def gear_query(klass, name, project, user, visibility = Query::VISIBILITY_PUBLIC, roles = [], &block)
  klass.where(name: name).destroy_all
  q = klass.new(name: name, project: project, user: user, visibility: visibility)
  q.roles = roles
  q.filters = {}
  block&.call(q)
  q.save!
  q
end
all = ->(q) { q.add_filter('status_id', '*', ['']) }
harbour_all = gear_query(IssueQuery, 'Harbour, all issues', harbour, admin, &all)
gear_query(IssueQuery, 'Harbour, open issues', harbour, admin) { |q| q.add_filter('status_id', 'o', ['']) }
gear_query(IssueQuery, 'Fleet, all issues', fleet, admin, &all)
everywhere = gear_query(IssueQuery, 'All issues everywhere', nil, admin, &all)
gear_query(IssueQuery, 'My own list', harbour, manager, Query::VISIBILITY_PRIVATE, &all)
gear_query(IssueQuery, 'Management list', harbour, admin, Query::VISIBILITY_ROLES,
           [Role.find_by!(name: 'Report manager'), nobody], &all)
gear_query(IssueQuery, 'Auditors list', harbour, admin, Query::VISIBILITY_ROLES, [nobody], &all)
gear_query(IssueQuery, 'All issues of the harbour survey that the client has to approve before the next phase',
           harbour, admin, &all)
time_all = gear_query(TimeEntryQuery, 'All hours', nil, admin)
gear_query(TimeEntryQuery, 'Hours in Harbour', harbour, admin)

def gear_tab(project, layout, settings)
  project.reporter_project_tabs.destroy_all
  tab = ReporterProjectTab.new(project: project, title: 'Charts', layout: layout)
  settings.each { |block, values| tab.update_block_settings(block, values) }
  tab.save!
end
ours = ->(values) { values.stringify_keys.merge('report_template_origin' => 'rrd') }
gear_tab(harbour,
         [%w[report_by_issues issuesassignedtome], %w[report_by_issues__1 report_by_spent_time], %w[report_by_issues__2]],
         'report_by_issues' => ours.call(report_template_id: bar.id, query_id: harbour_all.id),
         'report_by_issues__1' => ours.call(report_template_id: lists.id, query_id: nil,
                                            query_id_lessons: harbour_all.id, query_id_risks: everywhere.id),
         'report_by_spent_time' => ours.call(report_template_id: hours.id, query_id: time_all.id),
         'report_by_issues__2' => ours.call(report_template_id: broken.id, query_id: nil))
gear_tab(dock, [%w[report_by_issues]], 'report_by_issues' => ours.call(report_template_id: bar.id))
dock.close

[manager, dutch, reader].each do |user|
  pref = user.pref
  pref.my_page_layout = { 'left' => %w[report_by_issues issuesassignedtome], 'right' => %w[report_by_spent_time news] }
  pref.my_page_settings = {}
  pref.update_block_settings('report_by_issues', ours.call(report_template_id: bar.id.to_s, query_id: harbour_all.id.to_s))
  pref.update_block_settings('report_by_spent_time', ours.call(report_template_id: hours.id.to_s, query_id: time_all.id.to_s))
  pref.save!
end
# Set to a project beheerder cannot open.
dutch.pref.update_block_settings('report_by_spent_time', project_id: dock.id.to_s)
dutch.pref.save!
puts 'gear seed done'

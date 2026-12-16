# frozen_string_literal: true

# Stand-in for the data of the old redmine_reporter plugin, for walking
# `rake reporter_dashboards:migrate_from_reporter:plan/run` (test/walkthrough/README.md).
# Development database only. Builds the `report_templates` table with the columns
# `Import::Survey` reads, six synthetic rows, and two old-style report widgets that still
# point at a reporter template id (no origin marker): one on a project dashboard, one on
# the manager's My page. Re-running rebuilds the table and the widgets.

# Refused outside development: it drops and rebuilds `report_templates`, which on a real
# installation is the old plugin's data.
abort 'test/walkthrough/legacy_seed.rb runs in the development environment only.' unless Rails.env.development?

conn = ActiveRecord::Base.connection
conn.drop_table(:report_templates, if_exists: true)
conn.create_table(:report_templates) do |t|
  t.string :type
  t.string :name
  t.integer :project_id
  t.text :content
  t.string :description
  t.integer :orientation
  t.datetime :created_on
  t.datetime :updated_on
end

harbour = Project.find_by!(identifier: 'harbour')
fleet = Project.find_by!(identifier: 'fleet')

rows = [
  [701, 'IssueListReportTemplate', 'Weekly progress (reporter)', harbour.id,
   "<h1>Weekly progress</h1>\n{% for issue in issues %}<p>{{ issue.subject }}: {{ issue.status }}</p>{% endfor %}"],
  [702, 'IssueReportTemplate', 'Inspection sheet (reporter)', harbour.id,
   "<h1>{{ issue.subject }}</h1>\n<p>{{ issue.description }}</p>"],
  [703, 'TimeEntriesReportTemplate', 'Hours per person (reporter)', harbour.id,
   "<h1>Hours</h1>\n{% for entry in time_entries %}<p>{{ entry.user }}: {{ entry.hours }}</p>{% endfor %}"],
  [704, 'IssueListReportTemplate', 'Fleet status (reporter)', fleet.id,
   "<h1>Fleet</h1>\n{% for issue in issues %}<p>{{ issue.subject }}</p>{% endfor %}"],
  [705, 'IssueListReportTemplate', 'Company overview (reporter)', nil,
   "<h1>All projects</h1>\n{% for issue in issues %}<p>{{ issue.project.name }}: {{ issue.subject }}</p>{% endfor %}"],
  [706, 'IssueListReportTemplate', 'Legacy chart (reporter)', harbour.id,
   "<h1>Chart</h1>\n<script>var data = [{% for issue in issues %}{{ issue.id }},{% endfor %}];</script>"]
]
now = Time.utc(2026, 6, 1, 9)
rows.each do |id, type, name, project_id, content|
  conn.insert( # rubocop:disable Rails/SkipsModelValidations -- another plugin's table, no model
    'INSERT INTO report_templates (id, type, name, project_id, content, description, orientation, ' \
    'created_on, updated_on) VALUES (' \
    "#{conn.quote(id)}, #{conn.quote(type)}, #{conn.quote(name)}, #{conn.quote(project_id)}, " \
    "#{conn.quote(content)}, #{conn.quote("Synthetic legacy row #{id}")}, #{conn.quote(id == 706 ? 1 : 0)}, " \
    "#{conn.quote(now)}, #{conn.quote(now)})"
  )
end

# An old-style project dashboard tab whose report widget points at reporter template 704.
tab = ReporterProjectTab.find_by(project_id: fleet.id, title: 'Legacy') ||
      ReporterProjectTab.new(project: fleet, title: 'Legacy')
tab.layout = [['report_by_issues']]
tab.save!
settings = tab.settings.is_a?(Hash) ? tab.settings : {}
settings['report_by_issues'] = { 'report_template_id' => '704' }
tab.update!(settings: settings)

# An old-style My page block of the manager, pointing at reporter template 701.
manager = User.find_by!(login: 'manager')
pref = manager.pref
layout = pref.my_page_layout.dup
layout['top'] = (Array(layout['top']) | ['report_by_issues'])
pref.my_page_layout = layout
pref.update_block_settings('report_by_issues', 'report_template_id' => '701')
pref.save!

puts "legacy: #{conn.select_value('SELECT COUNT(*) FROM report_templates')} reporter rows, " \
     "tab ##{tab.id}, my page of #{manager.login}"

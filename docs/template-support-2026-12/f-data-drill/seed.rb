# frozen_string_literal: true

# SYNTHETIC data for the build F screenshots (docs/template-support-2026-12/f-data-drill).
# Nothing here is from any production template: users, fields, versions, dates and the templates
# below are invented for this evidence.
#
#   (cd redmine && RAILS_ENV=production bundle exec rails runner \
#      ../docs/template-support-2026-12/c-aggregation/seed.rb)   # the 48 demo issues, first
#   (cd redmine && RAILS_ENV=production bundle exec rails runner \
#      ../docs/template-support-2026-12/f-data-drill/seed.rb)
#
# Run AFTER .codex/start_server.sh has seeded its users and e2e-project. Idempotent. LOCAL
# CHECKOUT ONLY.
Template = RedmineReporterDashboards::Template

admin = User.find_by!(login: 'admin')
manager = User.find_by!(login: 'manager')
reporter = User.find_by!(login: 'reporter')
project = Project.find_by!(identifier: 'e2e-project')
User.current = admin
project.enable_module!(:reporter_dashboards_reports)

owner = IssueCustomField.find_by(name: 'Owner') ||
        IssueCustomField.create!(name: 'Owner', field_format: 'user', is_for_all: true, is_filter: true,
                                 visible: true, tracker_ids: Tracker.pluck(:id))
kind = IssueCustomField.find_by(name: 'Kind') ||
       IssueCustomField.create!(name: 'Kind', field_format: 'enumeration', is_for_all: true, is_filter: true,
                                visible: true, tracker_ids: Tracker.pluck(:id))
%w[Survey Repair Inspection].each_with_index do |name, i|
  kind.enumerations.find_by(name: name) || kind.enumerations.create!(name: name, position: i + 1)
end
cost = IssueCustomField.find_by(name: 'Budget') ||
       IssueCustomField.create!(name: 'Budget', field_format: 'int', is_for_all: true, is_filter: true,
                                visible: true, tracker_ids: Tracker.pluck(:id))

versions = [['Release A', 20], ['Release B', 45], ['Release C', 90]].map do |name, ahead|
  Version.find_by(project_id: project.id, name: name) ||
    Version.create!(project: project, name: name, effective_date: Date.today + ahead)
end

demo = Issue.where(project_id: project.id).where('subject LIKE ?', 'Demo issue%').order(:id).to_a
abort 'run c-aggregation/seed.rb first (the 48 demo issues)' if demo.empty?
people = [manager, reporter, admin]
kinds = kind.enumerations.order(:position).to_a
demo.each_with_index do |issue, i|
  Issue.where(id: issue.id).update_all(fixed_version_id: versions[i % 3].id, done_ratio: (i * 7) % 101)
  { owner => people[i % 3].id.to_s, kind => kinds[i % 3].id.to_s, cost => (100 + ((i * 37) % 400)).to_s }.each do |field, value|
    row = CustomValue.find_or_initialize_by(customized_type: 'Issue', customized_id: issue.id, custom_field_id: field.id)
    row.update!(value: value)
  end
end

def demo_template(name, project, author, body)
  tpl = Template.find_by(name: name)
  return tpl.tap { |t| t.update!(content: body) } if tpl

  Template.create!(name: name, project: project, author: author, content: body,
                   visibility: Template::VISIBILITY_PUBLIC)
end

STYLE = '<style>body{font:14px sans-serif} td,th{padding:3px 10px;border-bottom:1px solid #ddd;text-align:left} table{border-collapse:collapse;margin:8px 0}</style>'

FIELDS = <<~LIQUID
  #{STYLE}
  <h2>Custom fields on the default path</h2>
  <table>
    <tr><th>Issue</th><th>Owner</th><th>Kind</th><th>Release</th></tr>
    {% for issue in issues limit: 6 %}
    <tr><td>\#{{ issue.id }}</td><td>[{{ issue | custom_field: "Owner" }}]</td><td>[{{ issue | custom_field: "Kind" }}]</td><td>{{ issue.target_version.name }}</td></tr>
    {% endfor %}
  </table>
  {% assign by_owner = issues | group_by_custom_field: "Owner" %}
  <p>Grouped by Owner: {% for g in by_owner %}{{ g.name }} ({{ g.size }}){% unless forloop.last %}, {% endunless %}{% endfor %}</p>
LIQUID

SERIES = <<~LIQUID
  #{STYLE}
  {% sql_aggregate period: month, periods: 6, drill: true, assign_to: flow %}
  <h2>Created and closed per month</h2>
  <table>
    <tr><th>Month</th><th>Created</th><th>Closed</th></tr>
    {% for l in flow.labels %}{% assign i = forloop.index0 %}
    <tr><td>{{ l }}</td>
      <td>{% if flow.created_urls[i] %}<a href="{{ flow.created_urls[i] }}">{{ flow.created[i] }}</a>{% else %}{{ flow.created[i] }}{% endif %}</td>
      <td>{% if flow.closed_urls[i] %}<a href="{{ flow.closed_urls[i] }}">{{ flow.closed[i] }}</a>{% else %}{{ flow.closed[i] }}{% endif %}</td></tr>
    {% endfor %}
  </table>
LIQUID

WINDOW = <<~LIQUID
  #{STYLE}
  {% sql_aggregate group_by: open_closed, closed_within_days: 30, drill: true, assign_to: recent %}
  {% sql_aggregate group_by: status, state: open, drill: true, assign_to: open_by_status %}
  <h2>Open issues, and what was closed in the last 30 days</h2>
  <table>
    {% for b in recent.buckets %}<tr><td>{% if b.url %}<a href="{{ b.url }}">{{ b.label }}</a>{% else %}{{ b.label }}{% endif %}</td><td>{{ b.count }}</td></tr>{% endfor %}
  </table>
  <h2>Open issues per status (state: open)</h2>
  <table>
    {% for b in open_by_status.buckets %}<tr><td>{% if b.url %}<a href="{{ b.url }}">{{ b.label }}</a>{% else %}{{ b.label }}{% endif %}</td><td>{{ b.count }}</td></tr>{% endfor %}
    <tr><th>Total</th><th>{{ open_by_status.total }}</th></tr>
  </table>
LIQUID

ROLLUP = <<~LIQUID
  #{STYLE}
  {% version_rollup cost_fields: "#{cost.id}", assign_to: rollup %}
  <h2>Done per release</h2>
  {% chart id: done, from: rollup, type: bar, x: name, y: completed_percent, y_max: 100, title: "Completed, percent" %}
  <table>
    <tr><th>Release</th><th>Done %</th><th>Time elapsed %</th><th>Budget</th></tr>
    {% for r in rollup %}<tr><td>{% if r.url %}<a href="{{ r.url }}">{{ r.name }}</a>{% else %}{{ r.name }}{% endif %}</td><td>{{ r.completed_percent }}</td><td>[{{ r.elapsed_percent }}]</td><td>[{{ r.cost_#{cost.id} }}]</td></tr>{% endfor %}
  </table>
LIQUID

demo_template('Build F: custom fields', project, manager, FIELDS)
demo_template('Build F: time series links', project, manager, SERIES)
demo_template('Build F: open and closed window', project, manager, WINDOW)
demo_template('Build F: rollup chart', project, manager, ROLLUP)
puts "seeded: #{demo.length} issues with Owner, Kind, Budget, Release; 4 templates"

# frozen_string_literal: true

# SYNTHETIC data for the build C screenshots (docs/template-support-2026-12/c-aggregation).
# Nothing here is from any production template: the issues, dates and templates below are
# invented, and every number follows from the arithmetic in this file.
#
#   (cd redmine && RAILS_ENV=production bundle exec rails runner \
#      ../docs/template-support-2026-12/c-aggregation/seed.rb)
#
# Run AFTER .codex/start_server.sh has seeded its users and e2e-project. Idempotent: issues
# and templates are found by subject / name first. LOCAL CHECKOUT ONLY.
Template = RedmineReporterDashboards::Template

admin = User.find_by!(login: 'admin')
manager = User.find_by!(login: 'manager')
project = Project.find_by!(identifier: 'e2e-project')
User.current = admin

open_statuses   = IssueStatus.where(is_closed: false).order(:position).to_a
closed_statuses = IssueStatus.where(is_closed: true).order(:position).to_a
abort 'needs at least one open and one closed status' if open_statuses.empty? || closed_statuses.empty?

tracker = project.trackers.first
priority = IssuePriority.default || IssuePriority.first
today = Date.today

# 48 issues over the last 14 months, deterministic. Every third one is still open; one in
# seven has no due date; the rest close 8 days early .. 8 days late, which gives the on-time
# split something to split.
48.times do |i|
  subject = format('Demo issue %02d', i + 1)
  created = (today << (i % 14)) - ((i * 5) % 23)
  due     = i % 7 == 6 ? nil : created + 21 + ((i % 5) * 7)
  closed  = (i % 3) != 0
  closed_day = closed ? [(due || created + 30) + ((i % 5) * 4) - 8, today].min : nil

  issue = Issue.find_by(project_id: project.id, subject: subject)
  unless issue
    issue = Issue.new(project: project, tracker: tracker, subject: subject, author: manager,
                      priority: priority, description: 'Synthetic demo issue.')
    issue.status = closed ? closed_statuses[i % closed_statuses.length] : open_statuses[i % open_statuses.length]
    issue.due_date = due
    issue.save!
  end
  stamp = created.to_time.utc + 9.hours
  # update_all, not update_columns: the dates must land whatever callbacks ran on save, and the
  # script must be able to repair rows an earlier run stamped with today.
  Issue.where(id: issue.id).update_all(created_on: stamp, updated_on: stamp, start_date: created,
                                       due_date: due,
                                       closed_on: closed_day && (closed_day.to_time.utc + 15.hours))
end

def demo_template(name, project, author, body)
  tpl = Template.find_by(name: name)
  return tpl.tap { |t| t.update!(content: body) } if tpl

  Template.create!(name: name, project: project, author: author, content: body,
                   visibility: Template::VISIBILITY_PUBLIC)
end

PERIOD_BODY = <<~LIQUID
  {% sql_aggregate group_by: period, period: month, periods: 8, label_format: "%b %Y",
     drill: true, assign_to: flow %}
  <h2>Issues created per month</h2>
  <table>
    <tr><th>Period</th><th>Created</th></tr>
    {% for b in flow.buckets %}
    <tr><td>{% if b.url %}<a href="{{ b.url }}">{{ b.label }}</a>{% else %}{{ b.label }}{% endif %}</td><td>{{ b.count }}</td></tr>
    {% endfor %}
  </table>
LIQUID

LINT_BODY = <<~LIQUID
  <h2>Lint demo</h2>
  {% assign closed_statuses = "Closed;Rejected" | split: ";" %}
  {% for issue in issues %}
    <p>{{ issue.subject | nl2br }}</p>
    <p>{{ issue.assigned_to.name }}</p>
    {% if closed_statuses contains issue.status %}closed{% endif %}
  {% endfor %}
  {% if issues.size > 1 %}many{% endfor %}
LIQUID

KPI_BODY = <<~LIQUID
  {% sql_aggregate group_by: open_closed, drill: true, assign_to: oc %}
  {% sql_aggregate group_by: period, period: quarter, periods: 4, date_field: closed,
     split_by: on_time, label_format: "Q%q %Y", assign_to: kpi %}
  {% sql_aggregate period: month, periods: 6, net: true, label_format: "%b %Y", assign_to: flow %}
  <h2>Open and closed</h2>
  <table>
    {% for b in oc.buckets %}<tr><td>{% if b.url %}<a href="{{ b.url }}">{{ b.label }}</a>{% else %}{{ b.label }}{% endif %}</td><td>{{ b.count }}</td></tr>{% endfor %}
  </table>
  <h2>Closed per quarter, on time or late</h2>
  <table>
    <tr><th>Quarter</th>{% for s in kpi.series %}<th>{{ s }}</th>{% endfor %}</tr>
    {% for r in kpi.rows %}<tr><td>{{ r.label }}</td>{% for c in r.counts %}<td>{{ c }}</td>{% endfor %}</tr>{% endfor %}
  </table>
  <h2>{{ flow.net_label }}</h2>
  <table>
    {% for l in flow.labels %}<tr><td>{{ l }}</td><td>{{ flow.net[forloop.index0] }}</td></tr>{% endfor %}
  </table>
LIQUID

demo_template('Build C: open, on time, quarter', project, manager, KPI_BODY)
demo_template('Build C: period labels', project, manager, PERIOD_BODY)
demo_template('Build C: lint demo', project, manager, LINT_BODY)
puts "seeded: #{Issue.where(project_id: project.id).where('subject LIKE ?', 'Demo issue%').count} demo issues"

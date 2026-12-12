# frozen_string_literal: true

# Synthetic data for build A's evidence (links, dialogs and refresh from a report). Run AFTER
# .codex/start_server.sh and docs/ux-review-2026-11/mockup/seed.rb:
#
#   (cd redmine && RAILS_ENV=production bundle exec rails runner \
#      ../docs/template-support-2026-12/a-links/seed-links.rb)
#
# Adds one template ("Links demo") and one dashboard tab ("Links") holding it in a report
# widget, on e2e-project. Found by name first, so a second run adds nothing. All data is the
# synthetic data of the UX review seed.
Template = RedmineReporterDashboards::Template

manager = User.find_by!(login: 'manager')
project = Project.find_by!(identifier: 'e2e-project')
User.current = User.find_by!(login: 'admin')
Setting.host_name = ENV.fetch('RRD_HOST_NAME', '127.0.0.1:3000')
Setting.protocol = 'http'

open_q = IssueQuery.find_by!(project_id: project.id, name: 'UX open issues')

body = <<~'LIQUID'
  {% sql_aggregate from: issues, group_by: status, drill: true, assign_to: by_status %}
  <style>
    .demo-grid { display: grid; grid-template-columns: 1fr 1fr; gap: 16px; }
    .demo-links a, .demo-links button { margin-right: 12px; }
  </style>
  <h2>Links from a report</h2>
  <p>Built on the query <a href="{{ query.url }}">{{ query.name }}</a>
     ({{ query.filters.size }} filter{% if query.filters.size != 1 %}s{% endif %}) on {{ site.name }}.</p>
  <div class="demo-grid">
    <div>{% chart id: status, from: by_status, type: bar, title: "Open issues by status" %}</div>
    <table class="list">
      <thead><tr><th>Status</th><th>Issues</th></tr></thead>
      <tbody>
      {% for b in by_status.buckets %}
        <tr><td>{% if b.url %}<a href="{{ b.url }}">{{ b.label }}</a>{% else %}{{ b.label }}{% endif %}</td>
            <td>{{ b.count }}</td></tr>
      {% endfor %}
      </tbody>
    </table>
  </div>
  {% assign first = issues.first %}
  <p class="demo-links">
    <a href="{{ project.url }}" target="_blank">Project overview (new tab)</a>
    <a href="mailto:team@example.net?subject=Open%20work">Mail the team</a>
    <a href="https://www.example.org/">An outside site</a>
    <a href="#demo-end">Jump to the end</a>
  </p>
  <p class="demo-links">
    <button type="button" id="demo-dialog" data-url="{{ first.url }}">Open the first issue in a dialog</button>
    <button type="button" id="demo-refresh">Refresh this report</button>
    <span id="demo-state"></span>
  </p>
  <p id="demo-end">Rendered for {{ user.name }}. Only issues {{ user.name }} can see are counted.</p>
  <script>
    document.getElementById('demo-dialog').addEventListener('click', function () {
      window.parent.postMessage({ rrdDialog: this.getAttribute('data-url') }, '*');
    });
    document.getElementById('demo-refresh').addEventListener('click', function () {
      window.parent.postMessage({ rrdRefresh: true }, '*');
    });
    window.addEventListener('message', function (event) {
      if (event.data && event.data.rrdDialogClosed) {
        document.getElementById('demo-state').textContent = 'Dialog closed.';
      }
    });
  </script>
LIQUID

template = Template.find_by(name: 'Links demo') ||
           Template.create!(name: 'Links demo', project: project, author: manager, content: body,
                            description: 'Drill links, a dialog and a refresh from a report',
                            source: 'issues', output: 'combined',
                            visibility: Template::VISIBILITY_PUBLIC)
template.update!(content: body) unless template.content == body

tab = ReporterProjectTab.find_by(project_id: project.id, title: 'Links')
unless tab
  tab = ReporterProjectTab.new(project: project, title: 'Links')
  tab.layout = [%w[report_by_issues]]
  tab.settings = { 'report_by_issues' => { report_template_id: template.id, query_id: open_q.id } }
  tab.save!
end

puts "Links seed: template #{template.id}, tab #{tab.id}, query #{open_q.id}"

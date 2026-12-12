# frozen_string_literal: true

# Synthetic templates for build D's screenshots. Run against the e2e server's database:
#
#   (cd redmine && RAILS_ENV=production bundle exec rails runner \
#      ../docs/template-support-2026-12/d-pdf/seed-d.rb)
#
# Idempotent: found by name first. LOCAL CHECKOUT ONLY.
Template = RedmineReporterDashboards::Template
admin   = User.find_by!(login: 'admin')
project = Project.find_by!(identifier: 'e2e-project')
User.current = admin

SHELL = '<script src="/plugin_assets/redmine_reporter_dashboards/javascripts/chart_shell.js"></script>'

LATE = <<~HTML
  <h1>Late drawing example</h1>
  <p>The line below is written by the template's own JavaScript, 1.5 seconds after the page has loaded.</p>
  <p id="out" style="font-size:18pt">NOT-YET-DRAWN</p>
  #{SHELL}
  <script>
    window.__rd.begin();
    setTimeout(function () {
      document.getElementById('out').textContent = 'LATE-DRAWN-MARKER';
      window.__rd.end();
    }, 1500);
  </script>
HTML

FORM = <<~HTML
  <h1>Handover form (example)</h1>
  <p>Two pages on purpose, so the footer can say which page it is.</p>
  <div style="height:1100px;border:1px solid #888;padding:8px">Items handed over: 12</div>
  <h2>Second page</h2>
  <p>Signed for receipt: ____________________</p>
HTML

{ 'D example: late drawing' => LATE, 'D example: handover form' => FORM }.each do |name, content|
  Template.find_by(name: name) ||
    Template.create!(project: project, author_id: admin.id, name: name, content: content,
                     source: 'issues', output: 'combined', page_size: 'A4',
                     orientation: 'portrait', enabled: true,
                     visibility: Template::VISIBILITY_PUBLIC)
end
puts Template.where('name LIKE ?', 'D example:%').order(:id).pluck(:id, :name).inspect

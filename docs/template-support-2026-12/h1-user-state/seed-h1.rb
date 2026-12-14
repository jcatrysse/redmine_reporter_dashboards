# frozen_string_literal: true

# Synthetic data for build H1's evidence (per-user state for report blocks). Run AFTER
# .codex/start_server.sh and docs/ux-review-2026-11/mockup/seed.rb:
#
#   (cd redmine && RAILS_ENV=production bundle exec rails runner \
#      ../docs/template-support-2026-12/h1-user-state/seed-h1.rb)
#
# Adds one template ("Starred issues demo") and one dashboard tab ("Starred") holding it in a
# report widget, on e2e-project. Found by name first, so a second run adds nothing. All data
# is the synthetic data of the UX review seed.
Template = RedmineReporterDashboards::Template

manager = User.find_by!(login: 'manager')
project = Project.find_by!(identifier: 'e2e-project')
User.current = User.find_by!(login: 'admin')

body = File.read(File.join(__dir__, 'starred-demo.liquid'))

template = Template.find_by(name: 'Starred issues demo') ||
           Template.create!(name: 'Starred issues demo', project: project, author: manager,
                            content: body, description: 'Star rows; the stars are remembered per reader',
                            source: 'issues', output: 'combined',
                            visibility: Template::VISIBILITY_PUBLIC)
template.update!(content: body) unless template.content == body

tab = ReporterProjectTab.find_by(project_id: project.id, title: 'Starred')
unless tab
  tab = ReporterProjectTab.new(project: project, title: 'Starred')
  tab.layout = [%w[report_by_issues]]
  tab.settings = { 'report_by_issues' => { report_template_id: template.id } }
  tab.save!
end

puts "H1 seed: template #{template.id}, tab #{tab.id}"

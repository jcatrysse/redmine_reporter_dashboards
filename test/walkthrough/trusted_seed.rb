# frozen_string_literal: true

# Trusted templates walk (Jan, 2026-12-18): its own synthetic data, standalone (no other
# seed first). Development only: it resets passwords to the public walk default, turns the
# "Allow trusted templates" setting off, puts the asset policy back to Bundled with an empty
# list and deletes the plugin data of its own project.
#
#   bundle exec rails runner plugins/redmine_reporter_dashboards/test/walkthrough/trusted_seed.rb -e development
#
# With other plugins installed, WALK_EXTRA_PERMISSIONS (comma separated) adds the
# permissions they require for viewing issues to the walk roles.
#
# Needs Redmine's default data (`redmine:load_default_data`): the roles Manager, Developer
# and Reporter, their workflows, the trackers and statuses.
#
# - project "Trust walk" (`trust-walk`), three issues, status New;
# - `trustpm` (Paula Manager): Manager plus "Report trustee" (the plugin's authoring
#   permissions and Trust report templates);
# - `trustreader` (Rita Reader): Developer plus "Report reader" (dashboard and reports): may
#   edit issues;
# - `trustviewer` (Vic Viewer): "Report reader" only: may view issues, not edit them;
# - `trustauthor` (Andy Author): "Report author" (edit report templates, no trust);
# - the probe template (test/system/trusted_template_probe.html), untrusted, on a dashboard
#   tab and on Rita's and Vic's My page;
# - "Script probe", which loads a script from cdn.jsdelivr.net without a pin, untrusted, on a
#   second dashboard tab "Scripts".
abort 'trusted_seed.rb runs in the development environment only.' unless Rails.env.development?

PASSWORD = ENV.fetch('WALK_PASSWORD', 'Walkthrough1!')
Template = RedmineReporterDashboards::Template

def walk_user(login, first, last, language: 'en')
  user = User.find_by(login: login) || User.new(login: login, mail: "#{login}@example.net")
  user.firstname = first
  user.lastname = last
  user.language = language
  user.password = user.password_confirmation = PASSWORD
  user.must_change_passwd = false
  user.status = User::STATUS_ACTIVE
  user.save!
  user
end

def walk_role(name, permissions)
  role = Role.find_by(name: name) || Role.new(name: name, assignable: false)
  role.permissions = permissions + ENV.fetch('WALK_EXTRA_PERMISSIONS', '').split(',').map(&:to_sym)
  role.save!
  role
end

admin = User.find_by!(login: 'admin')
admin.password = admin.password_confirmation = PASSWORD
admin.must_change_passwd = false
admin.language = 'en'
admin.save!

reports = [:view_issues, :view_reporter_project_page, :view_reporter_dashboards_reports]
trustee = walk_role('Report trustee',
                    reports + [:manage_reporter_project_page, :manage_reporter_project_tabs,
                               :add_reporter_dashboards_templates,
                               :edit_reporter_dashboards_templates,
                               :manage_public_reporter_dashboards_templates,
                               :trust_reporter_dashboards_templates])
reader = walk_role('Report reader', reports)
author = walk_role('Report author', reports + [:add_reporter_dashboards_templates,
                                               :edit_reporter_dashboards_templates,
                                               :manage_public_reporter_dashboards_templates])

project = Project.find_by(identifier: 'trust-walk') ||
          Project.new(identifier: 'trust-walk', name: 'Trust walk', is_public: false)
project.enabled_module_names = %w[issue_tracking reporter_project_dashboards reporter_dashboards_reports]
project.trackers = Tracker.all
project.save!

users = {
  walk_user('trustpm', 'Paula', 'Manager') => [Role.find_by!(name: 'Manager'), trustee],
  walk_user('trustreader', 'Rita', 'Reader') => [Role.find_by!(name: 'Developer'), reader],
  walk_user('trustviewer', 'Vic', 'Viewer') => [reader],
  walk_user('trustauthor', 'Andy', 'Author') => [author]
}
users.each do |user, roles|
  member = Member.find_by(user_id: user.id, project_id: project.id) || Member.new(principal: user, project: project)
  member.role_ids = roles.map(&:id)
  member.save!
end

# The plugin data of this project, from an earlier run.
Template.where(project_id: project.id).find_each(&:destroy)
ReporterProjectTab.where(project_id: project.id).destroy_all

bug = Tracker.find_by!(name: 'Bug')
new_status = IssueStatus.find_by!(name: 'New')
issues = ['Pump pressure drifts', 'Gauge shows zero', 'Valve report missing'].map do |subject|
  issue = Issue.find_by(project_id: project.id, subject: subject) ||
          Issue.new(project: project, tracker: bug, subject: subject, author: admin,
                    priority: IssuePriority.default || IssuePriority.first)
  issue.status = new_status
  issue.save!
  issue
end

probe = File.read(File.expand_path('../system/trusted_template_probe.html', __dir__))
            .gsub("'/issues/1'", "'/issues/#{issues.first.id}'")
template = Template.create!(project: project, author: users.keys.first, name: 'Pump probe', source: 'issues',
                            output: 'combined', content: probe, visibility: Template::VISIBILITY_PUBLIC)
RedmineReporterDashboards::TemplateVersion.create!(template_id: template.id, content: template.content,
                                                   author_id: template.author_id)

ReporterProjectTab.create!(project: project, title: 'Pumps', layout: [['report_by_issues']],
                           settings: { 'report_by_issues' => { 'report_template_id' => template.id.to_s } })

script = Template.create!(project: project, author: users.keys.first, name: 'Script probe', source: 'issues',
                          output: 'combined', visibility: Template::VISIBILITY_PUBLIC,
                          content: '<p id="script-probe">Script probe</p>' \
                                   '<script src="https://cdn.jsdelivr.net/npm/canvas-confetti@1.9.3/dist/confetti.browser.min.js"></script>')
ReporterProjectTab.create!(project: project, title: 'Scripts', layout: [['report_by_issues']],
                           settings: { 'report_by_issues' => { 'report_template_id' => script.id.to_s } })

%w[trustreader trustviewer].each do |login|
  pref = User.find_by!(login: login).pref
  pref.my_page_layout = { 'top' => ['report_by_issues'], 'left' => [], 'right' => [] }
  pref.my_page_settings = { 'report_by_issues' => { 'report_template_id' => template.id.to_s } }
  pref.save!
end

settings = (Setting.plugin_redmine_reporter_dashboards || {}).to_h.stringify_keys
Setting.plugin_redmine_reporter_dashboards = settings.merge(RedmineReporterDashboards::Trust::SETTING => '0',
                                                            'asset_policy' => 'bundled', 'asset_allowlist' => '')

puts "trusted_seed: project #{project.identifier}, template #{template.id}, issue #{issues.first.id}"

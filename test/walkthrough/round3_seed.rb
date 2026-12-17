# frozen_string_literal: true

# The round-3 walk's own data, on top of seed.rb (run that first). Development only, like
# seed.rb: it resets a password to the public walk default and the plugin's asset settings.
#
#   bundle exec rails runner plugins/redmine_reporter_dashboards/test/walkthrough/round3_seed.rb -e development
#
# - `tabber` (Tom Tabs), role "Tab manager" in Harbour: view issues, open the dashboard and
#   manage its tabs, nothing else. The role UX-30 is about.
# - the asset policy back to Bundled with an empty allowlist, so the walk sets it through the
#   plugin settings page as an administrator does;
# - no template or dashboard tab left over from an earlier run of this walk.
abort 'round3_seed.rb runs in the development environment only.' unless Rails.env.development?

PASSWORD = ENV.fetch('WALK_PASSWORD', 'Walkthrough1!')

harbour = Project.find_by!(identifier: 'harbour')

tabber = User.find_by(login: 'tabber') ||
         User.new(login: 'tabber', firstname: 'Tom', lastname: 'Tabs', mail: 'tabber@example.net')
tabber.language = 'en'
tabber.password = tabber.password_confirmation = PASSWORD
tabber.must_change_passwd = false
tabber.status = User::STATUS_ACTIVE
tabber.save!

role = Role.find_by(name: 'Tab manager') || Role.new(name: 'Tab manager', assignable: false)
role.permissions = [:view_issues, :view_reporter_project_page, :manage_reporter_project_tabs]
role.save!

member = Member.find_by(user_id: tabber.id, project_id: harbour.id) ||
         Member.new(principal: tabber, project: harbour)
member.role_ids = [role.id]
member.save!

User.find_by!(login: 'admin').update!(language: 'en')

settings = (Setting.plugin_redmine_reporter_dashboards || {}).to_h.stringify_keys
Setting.plugin_redmine_reporter_dashboards = settings.merge('asset_policy' => 'bundled', 'asset_allowlist' => '')

RedmineReporterDashboards::Template.where('name LIKE ?', 'Round 3%').destroy_all
harbour.reporter_project_tabs.where('title LIKE ?', 'Round 3%').destroy_all

puts 'round 3 seeded: tabber (Tab manager), asset policy Bundled, no Round 3 leftovers'

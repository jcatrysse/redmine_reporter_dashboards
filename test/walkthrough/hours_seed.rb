# frozen_string_literal: true

# The data of hours.mjs, on top of seed.rb and gear_seed.rb (run those first). Development
# only, synthetic data only, and the same state after every run.
#
# - role "Own hours": as "Report reader", but its holder sees only their own spent time;
# - timer:  "Own hours" in Harbour, North quay and Fleet;
# - mixed:  "Own hours" in Harbour, "Report reader" in Fleet and in Shed;
# - "Shed", with the time tracking module off and one entry in it;
# - a spent-time report that prints its count and its hours, on My page of admin, reader,
#   timer and mixed and on the dashboards of Harbour and Fleet;
# - "Open water", with hours of outsider, who is a member of nothing, and of reader. It is
#   private, or public with WALK_NON_MEMBER=all, own or off: what Non member sees of its hours.
#   That changes the built-in role for every project; a run without it gives Non member all
#   hours back, as Redmine's default data does.
#
# WALK_THEME sets the theme ('' is Redmine's default), WALK_LANGUAGE the language of the
# users (en, or nl).
abort 'hours_seed.rb runs in the development environment only.' unless Rails.env.development?

T = RedmineReporterDashboards::Template
Setting.ui_theme = ENV.fetch('WALK_THEME', '')
admin, reader = %w[admin reader].map { |login| User.find_by!(login: login) }
User.current = admin
harbour, north, fleet = %w[harbour harbour-north fleet].map { |identifier| Project.find_by!(identifier: identifier) }

full = Role.find_by!(name: 'Report reader')
own = Role.find_by(name: 'Own hours') || Role.new(name: 'Own hours')
own.update!(permissions: full.permissions, issues_visibility: 'all', time_entries_visibility: 'own')

shed = Project.find_by(identifier: 'shed') || Project.new(identifier: 'shed', name: 'Shed', is_public: false)
shed.enabled_module_names = %w[issue_tracking]
shed.save!

password = ENV.fetch('WALK_PASSWORD', 'Walkthrough1!')
timer, mixed = [%w[timer Tina Timer], %w[mixed Milo Mixed]].map do |login, firstname, lastname|
  user = User.find_by(login: login) || User.new(login: login, mail: "#{login}@example.net")
  user.update!(firstname: firstname, lastname: lastname, language: 'en', status: User::STATUS_ACTIVE,
               password: password, password_confirmation: password)
  user
end
{ timer => { harbour => own, north => own, fleet => own },
  mixed => { harbour => own, fleet => full, shed => full } }.each do |user, roles|
  user.members.destroy_all
  roles.each { |project, role| Member.create!(principal: user, project: project.reload, roles: [role]) }
end

TimeEntry.where(user_id: [timer.id, mixed.id]).delete_all
activity = TimeEntryActivity.where(active: true).first
[[timer, harbour, 5], [timer, north, 2], [timer, fleet, 3], [mixed, harbour, 4], [mixed, shed, 1]].each do |user, project, count|
  count.times do |index|
    TimeEntry.new(user: user, author: user, project: project, activity: activity, hours: index + 0.5,
                  spent_on: Date.new(2026, 11, index + 2)).save!(validate: false)
  end
end

non_member = ENV.fetch('WALK_NON_MEMBER', '')
water = Project.find_by(identifier: 'open-water') || Project.new(identifier: 'open-water', name: 'Open water')
water.is_public = non_member != ''
water.enabled_module_names = %w[issue_tracking time_tracking]
water.save!
Role.non_member.tap do |role|
  non_member == 'off' ? role.remove_permission!(:view_time_entries) : role.add_permission!(:view_time_entries)
  role.update!(time_entries_visibility: non_member == 'own' ? 'own' : 'all')
end
outsider = User.find_by!(login: 'outsider')
TimeEntry.where(project_id: water.id).delete_all
{ outsider => 2, reader => 3 }.each do |user, count|
  count.times do |index|
    TimeEntry.new(user: user, author: user, project: water, activity: activity, hours: index + 1,
                  spent_on: Date.new(2026, 12, index + 1)).save!(validate: false)
  end
end

report = T.find_by(name: 'Hours in numbers') || T.new(name: 'Hours in numbers')
report.update!(project: nil, author: admin, source: 'time_entries', output: 'combined', visibility: T::VISIBILITY_PUBLIC,
               content: '{% assign sum = 0 %}{% for t in time_entries %}{% assign sum = sum | plus: t.hours %}{% endfor %}' \
                        '<h2>Entries: {{ time_entries.size }}</h2><p>Hours: {{ sum | round: 2 }}</p>')
everywhere = TimeEntryQuery.find_by!(name: 'All hours')
in_harbour = TimeEntryQuery.find_by!(name: 'Hours in Harbour')
in_fleet = TimeEntryQuery.find_by(name: 'Hours in Fleet') ||
           TimeEntryQuery.create!(name: 'Hours in Fleet', project: fleet, user: admin, visibility: Query::VISIBILITY_PUBLIC)

settings = ->(query) { { 'report_template_id' => report.id, 'query_id' => query.id, 'report_template_origin' => 'rrd' } }
{ harbour => in_harbour, fleet => in_fleet }.each do |project, query|
  project.reporter_project_tabs.destroy_all
  tab = ReporterProjectTab.new(project: project, title: 'Hours', layout: [%w[report_by_spent_time issuesassignedtome]])
  tab.update_block_settings('report_by_spent_time', settings.call(query))
  tab.save!
end
[admin, reader, timer, mixed, outsider].each do |user|
  user.update_column(:language, ENV.fetch('WALK_LANGUAGE', 'en'))
  pref = user.pref
  pref.my_page_layout = { 'left' => %w[report_by_spent_time], 'right' => %w[issuesassignedtome timelog] }
  pref.my_page_settings = {}
  pref.update_block_settings('report_by_spent_time', settings.call(everywhere).symbolize_keys)
  pref.save!
end
puts 'hours seed done'

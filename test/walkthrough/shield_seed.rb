# frozen_string_literal: true

# The data of shield.mjs, on top of trusted_seed.rb (which it runs first). Development only,
# synthetic data only, and the same state after every run.
#
# Three templates of "Trust walk", trusted by the administrator. The first two are blocks of its
# dashboard tab "Shields" and of My page of admin, trustreader and trustpm:
# - "Valve board", trusted;
# - "Gauge board with a name long enough to wrap in a narrow heading", changed after it was
#   trusted, so its trust is not in force;
# - "Pump cards", trusted, with a frame per issue on its own page.
#
# WALK_THEME sets the theme ('' is Redmine's default), WALK_LANGUAGE the language of the users.
abort 'shield_seed.rb runs in the development environment only.' unless Rails.env.development?

load File.expand_path('trusted_seed.rb', __dir__)

Setting.ui_theme = ENV.fetch('WALK_THEME', '')
Setting.plugin_redmine_reporter_dashboards =
  Setting.plugin_redmine_reporter_dashboards.merge(RedmineReporterDashboards::Trust::SETTING => '1')
walk = Project.find_by!(identifier: 'trust-walk')
truster = User.find_by!(login: 'admin')
ReporterProjectTab.where(project_id: walk.id).destroy_all

board = '<div style="text-align:right"><button>Right corner</button></div><p>Issues: {{ issues.size }}</p>'
blocks = {}
[
  ['Valve board', 'combined', board, 'report_by_issues'],
  ['Gauge board with a name long enough to wrap in a narrow heading', 'combined', board, 'report_by_issues__1'],
  ['Pump cards', 'per_record', '<p>{{ issue.subject }}</p>', nil]
].each do |name, output, content, block|
  template = Template.create!(project: walk, author: truster, name: name, source: 'issues', output: output,
                              content: content, visibility: Template::VISIBILITY_PUBLIC)
  template.trust!(truster)
  template.update_column(:content, "#{content}<p>Changed</p>") if name.start_with?('Gauge')
  blocks[block] = { 'report_template_id' => template.id.to_s } if block
end
ReporterProjectTab.create!(project: walk, title: 'Shields', layout: [blocks.keys], settings: blocks)

%w[admin trustreader trustpm].each do |login|
  user = User.find_by!(login: login)
  user.update_column(:language, ENV.fetch('WALK_LANGUAGE', 'en'))
  user.pref.my_page_layout = { 'top' => [], 'left' => [blocks.keys.first], 'right' => [blocks.keys.last] }
  user.pref.my_page_settings = blocks.transform_values { |value| value.merge('project_id' => walk.id.to_s) }
  user.pref.save!
end
puts "shield_seed: #{blocks.keys.join(', ')}"

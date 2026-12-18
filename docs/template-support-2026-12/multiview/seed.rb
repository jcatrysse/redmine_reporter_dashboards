# frozen_string_literal: true

# Synthetic data for multiview-demo.liquid. Run from the Redmine root:
#   bundle exec rails runner plugins/redmine_reporter_dashboards/docs/template-support-2026-12/multiview/seed.rb
# It creates one project with invented issues, three public queries, the template (three
# optional extra lists) and puts a report block on the administrator's My page with two lists
# chosen. Other My page blocks are kept; an existing report_by_issues block is reconfigured.
admin = User.find_by!(login: 'admin')
tracker = Tracker.first
status_new, status_open = IssueStatus.order(:position).first(2)

project = Project.find_by(identifier: 'mv-demo') ||
          Project.create!(name: 'Multiview demo', identifier: 'mv-demo', is_public: false)
project.trackers = [tracker] if project.trackers.empty?
project.enabled_module_names = %w[issue_tracking reporter_dashboards_reports reporter_project_dashboards]
project.save!

if project.issues.empty?
  %w[Alpha Bravo Charlie Delta Echo Foxtrot Golf Hotel India Juliett Kilo Lima].each_with_index do |word, i|
    issue = Issue.new(project: project, tracker: tracker, author: admin, subject: "#{word} task",
                      priority: IssuePriority.default || IssuePriority.first,
                      assigned_to: i.even? ? admin : nil)
    issue.status = i % 3 == 0 ? status_open : status_new
    issue.save!
  end
end

demo_query = lambda do |name, filters, sort|
  IssueQuery.find_by(name: name, project_id: project.id) || begin
    query = IssueQuery.new(name: name, project: project, user: admin, visibility: Query::VISIBILITY_PUBLIC)
    query.filters = {}
    filters.each { |field, (operator, values)| query.add_filter(field, operator, values) }
    query.sort_criteria = sort
    query.save!
    query
  end
end
all_open = demo_query.call('Demo: open', { 'status_id' => ['o', ['']] }, [%w[id desc]])
mine = demo_query.call('Demo: mine', { 'assigned_to_id' => ['=', ['me']] }, [%w[subject asc]])
recent = demo_query.call('Demo: recent', { 'updated_on' => ['>t-', ['7']] }, [%w[updated_on desc]])

templates = RedmineReporterDashboards::Template
template = templates.find_by(name: 'Multiview demo') ||
           templates.new(name: 'Multiview demo', author_id: admin.id,
                         visibility: templates::VISIBILITY_PUBLIC, source: 'issues', output: 'combined')
template.content = File.read(File.join(__dir__, 'multiview-demo.liquid'))
template.extra_lists = %w[first second third].map { |name| { 'name' => name, 'label' => name.capitalize, 'optional' => true } }
template.save!

pref = admin.pref
layout = pref.my_page_layout
layout['top'] = ['report_by_issues'] + (Array(layout['top']) - ['report_by_issues'])
pref.my_page_layout = layout
# Symbol keys, as core stores a block's settings (UserPreference#update_block_settings).
pref.my_page_settings = pref.my_page_settings.merge('report_by_issues' => {
  report_template_id: template.id.to_s, query_id: all_open.id.to_s,
  query_id_first: mine.id.to_s, query_id_second: recent.id.to_s
})
pref.save!
puts "template #{template.id}, queries #{[all_open.id, mine.id, recent.id].join(', ')}"

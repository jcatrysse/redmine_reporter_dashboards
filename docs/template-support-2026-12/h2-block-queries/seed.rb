# frozen_string_literal: true

# SYNTHETIC data for the build H2 screenshots (docs/template-support-2026-12/h2-block-queries).
# Invented subjects only; nothing here comes from a production installation.
#
#   ./.codex/start_server.sh        # the generic e2e seed: users, e2e-project, e2e-private
#   (cd redmine && RAILS_ENV=production bundle exec rails runner \
#      ../docs/template-support-2026-12/h2-block-queries/seed.rb)
#
# Idempotent. LOCAL CHECKOUT ONLY.
Template = RedmineReporterDashboards::Template

admin = User.find_by!(login: 'admin')
project = Project.find_by!(identifier: 'e2e-project')
User.current = admin

tracker = project.trackers.first
def h2_issue(project, tracker, subject, author)
  Issue.find_by(project_id: project.id, subject: subject) ||
    Issue.create!(project: project, tracker: tracker, subject: subject, author: author,
                  priority: IssuePriority.default || IssuePriority.first,
                  status: tracker.default_status)
end

[
  'Lesson: freeze the scope before the kick-off',
  'Lesson: book the test rig two weeks ahead',
  'Lesson: one owner per open action',
  'Risk: supplier delivery may slip a week',
  'Risk: only one person knows the release script'
].each { |subject| h2_issue(project, tracker, subject, admin) }

def h2_query(name, project, subject_contains, author)
  IssueQuery.find_by(name: name, project_id: project.id) || begin
    query = IssueQuery.new(name: name, project: project, user: author,
                           visibility: Query::VISIBILITY_PUBLIC)
    query.filters = {}
    query.add_filter('subject', '~', [subject_contains])
    query.sort_criteria = [%w[subject asc]]
    query.save!
    query
  end
end

lessons = h2_query('Build H2: lessons learned', project, 'Lesson:', admin)
risks = h2_query('Build H2: open risks', project, 'Risk:', admin)

REVIEW_BODY = <<~'LIQUID'
  <h1>{{ project.name }} review</h1>
  <p>{{ issues.size }} issues in the main list.</p>
  <h2>Lessons learned ({{ queries.lessons.size }})</h2>
  <ul>{% for issue in queries.lessons %}<li>#{{ issue.id }} {{ issue.subject }}</li>{% endfor %}</ul>
  <h2>Open risks ({{ queries.risks.size }})</h2>
  <ul>{% for issue in queries.risks %}<li>#{{ issue.id }} {{ issue.subject }}</li>{% endfor %}</ul>
  {% sql_aggregate query_slot: risks, group_by: status, assign_to: risk_stats %}
  <p>Risks by status ({{ risk_stats.total }}): {% for bucket in risk_stats.buckets %}{{ bucket.label }} {{ bucket.count }}{% unless forloop.last %}, {% endunless %}{% endfor %}</p>
LIQUID

review = Template.find_by(name: 'Build H2: project review') ||
         Template.new(name: 'Build H2: project review', project: project, author_id: admin.id,
                      visibility: Template::VISIBILITY_PUBLIC, source: 'issues', output: 'combined')
review.content = REVIEW_BODY
review.extra_lists = [{ 'name' => 'lessons', 'label' => 'Lessons learned' },
                      { 'name' => 'risks', 'label' => 'Open risks' }]
review.save!

plain = Template.find_by(name: 'Build H2: plain status') ||
        Template.create!(name: 'Build H2: plain status', project: project, author_id: admin.id,
                         visibility: Template::VISIBILITY_PUBLIC, source: 'issues',
                         output: 'combined',
                         content: '<h1>{{ project.name }}</h1><p>{{ issues.size }} issues</p>')

# My page: three report blocks — one configured with both lists, one with only the first, so
# the "not configured" notice has something to show, and a fresh one with no settings yet.
pref = admin.pref
layout = { 'top' => %w[report_by_issues report_by_issues__1 report_by_issues__2], 'left' => [],
           'right' => [] }
pref.my_page_layout = layout
pref.my_page_settings = {
  'report_by_issues' => { 'report_template_id' => review.id.to_s,
                          'query_id_lessons' => lessons.id.to_s,
                          'query_id_risks' => risks.id.to_s },
  'report_by_issues__1' => { 'report_template_id' => review.id.to_s,
                             'query_id_lessons' => lessons.id.to_s }
}
pref.save!

# The project dashboard: one tab with a report block on the review template.
tab = ReporterProjectTab.find_or_initialize_by(project: project, title: 'Build H2 review')
tab.layout = [%w[report_by_issues]]
tab.settings = { 'report_by_issues' => { 'report_template_id' => review.id,
                                         'query_id_lessons' => lessons.id,
                                         'query_id_risks' => risks.id } }
tab.save!

puts "Build H2 seed: templates #{review.id} (lists) and #{plain.id} (plain); queries " \
     "#{lessons.id} and #{risks.id}; dashboard tab #{tab.id}"

# frozen_string_literal: true

# The round-4 walk's own data, on top of seed.rb and round3_seed.rb (run those first).
# Development only, like seed.rb. Synthetic data only.
#
#   bundle exec rails runner plugins/redmine_reporter_dashboards/test/walkthrough/round4_seed.rb -e development
#
# - "Round 4 big list": a combined issue list that writes more than the 2 MB a dashboard
#   block may hold, so the block fails on the output limit (point 2);
# - "Round 4 wide list": a combined issue list with fourteen columns, wider than a My page
#   block, to measure the report frame's width there (point 8);
# - My page: admin gets the wide list in the top area, manager the big list;
# - long names and descriptions on two templates, for the list's truncation (point 3);
# - "Office move" with the reports module only, so its settings tab is called "Reports" (point 4);
# - tmp/round4/bundle.json: an export bundle of two synthetic templates, for the import (point 4);
# - "Survey photo" in Harbour, with a drawn PNG attached and named in its description next to
#   three Jira-style images that are not attached, and "Round 4 images", which prints it with
#   `| wiki: issue` (the image is embedded, the other three are one notice);
# - the output limits back at their defaults (the walk changes them through the settings page).
abort 'round4_seed.rb runs in the development environment only.' unless Rails.env.development?

T = RedmineReporterDashboards::Template
harbour = Project.find_by!(identifier: 'harbour')
admin = User.find_by!(login: 'admin')
manager = User.find_by!(login: 'manager')

BIG = <<~'LIQUID'
  {% capture pad %}{% for n in (1..40) %}Lorem ipsum dolor sit amet, consectetur adipiscing. {% endfor %}{% endcapture %}
  <h1>Big list, {{ project.name }}</h1>
  {% for issue in issues %}<section><h2>#{{ issue.id }} {{ issue.subject }}</h2>
  {% for n in (1..30) %}<p>{{ pad }}</p>{% endfor %}</section>
  {% endfor %}
LIQUID

WIDE = <<~LIQUID
  <h1>Wide list, {{ project.name }}</h1>
  <table>
    <thead><tr><th>#</th><th>Tracker</th><th>Status</th><th>Priority</th><th>Subject</th><th>Author</th>
    <th>Assignee</th><th>Created</th><th>Updated</th><th>Start date</th><th>Due date</th>
    <th>Done</th><th>Estimated time</th><th>Description</th></tr></thead>
    <tbody>
    {% for issue in issues %}
      <tr><td>{{ issue.id }}</td><td>{{ issue.tracker }}</td><td>{{ issue.status }}</td><td>{{ issue.priority }}</td>
      <td style="white-space:nowrap">{{ issue.subject }}</td><td style="white-space:nowrap">{{ issue.author }}</td>
      <td style="white-space:nowrap">{% if issue.assignee %}{{ issue.assignee.name }}{% endif %}</td>
      <td style="white-space:nowrap">{{ issue.created_on }}</td><td style="white-space:nowrap">{{ issue.updated_on }}</td>
      <td>{{ issue.start_date }}</td><td>{{ issue.due_date }}</td><td>{{ issue.done_ratio }}</td>
      <td>{{ issue.estimated_hours }}</td><td style="white-space:nowrap">{{ issue.description | truncate: 60 }}</td></tr>
    {% endfor %}
    </tbody>
  </table>
LIQUID

def round4_template(name, attrs)
  t = T.find_by(name: name) || T.new(name: name)
  t.assign_attributes(attrs)
  t.save!
  t
end

big = round4_template('Round 4 big list', project: harbour, author: manager, content: BIG, source: 'issues',
                                          output: 'combined', visibility: T::VISIBILITY_PUBLIC,
                                          description: 'Writes more than a dashboard block may hold')
wide = round4_template('Round 4 wide list', project: harbour, author: manager, content: WIDE, source: 'issues',
                                            output: 'combined', visibility: T::VISIBILITY_PUBLIC,
                                            description: 'Fourteen columns, wider than a My page block')

T.find_by(name: 'Issue list')&.update!(description: 'Every issue in the project with its status and assignee, ' \
                                                    'sorted by id, one row per issue, for the weekly site meeting ' \
                                                    'and the monthly report to the client')

{ admin => wide, manager => big }.each do |user, template|
  pref = user.pref
  layout = pref.my_page_layout.transform_values { |list| list.reject { |b| b.to_s.start_with?('report_by_') } }
  layout['top'] = ['report_by_issues'] + Array(layout['top'])
  pref.my_page_layout = layout
  pref.update_block_settings('report_by_issues', 'report_template_id' => template.id.to_s,
                                                 'project_id' => harbour.id.to_s, 'query_id' => '')
  pref.save!
end

plain = Project.find_by!(identifier: 'plain')
plain.enabled_module_names = (plain.enabled_module_names - ['reporter_project_dashboards']) | ['reporter_dashboards_reports']
plain.save!

T.where('name LIKE ?', 'Round 4 imported%').destroy_all
dir = Rails.root.join('tmp/round4')
FileUtils.mkdir_p(dir)
bundled = ['Round 4 imported one', 'Round 4 imported two'].map do |name|
  T.new(name: name, content: "<h1>#{name}, {{ project.name }}</h1>", source: 'issues', output: 'combined',
        description: 'From the round 4 bundle')
end
File.write(dir.join('bundle.json'),
           RedmineReporterDashboards::Reporting::Bundle.dump(bundled, exported_at: '2026-12-17T00:00:00Z',
                                                                      plugin_version: 'walk'))

settings = (Setting.plugin_redmine_reporter_dashboards || {}).to_h.stringify_keys
Setting.plugin_redmine_reporter_dashboards = settings.slice(*(settings.keys - %w[widget_output_limit_mb report_output_limit_mb]))

# A 24x16 PNG, drawn here: blue with a white stripe.
def round4_png(width, height)
  rows = (0...height).map do |y|
    "\x00".b + (0...width).map { |_x| (6..9).cover?(y) ? "\xFF\xFF\xFF".b : "\x1F\x5F\xA8".b }.join
  end
  chunk = ->(type, data) { [data.bytesize].pack('N') + type + data + [Zlib.crc32(type + data)].pack('N') }
  "\x89PNG\r\n\x1A\n".b + chunk.call('IHDR', [width, height, 8, 2, 0, 0, 0].pack('NNCCCCC')) +
    chunk.call('IDAT', Zlib::Deflate.deflate(rows.join)) + chunk.call('IEND', '')
end

photo = Issue.find_by(project: harbour, subject: 'Survey photo') ||
        Issue.create!(project: harbour, tracker: harbour.trackers.first, author: manager, subject: 'Survey photo',
                      status: IssueStatus.first, priority: IssuePriority.default || IssuePriority.first,
                      start_date: Date.new(2026, 3, 2))
photo.attachments.destroy_all
shot = Attachment.new(file: round4_png(24, 16), author: manager, container: photo, description: 'North quay')
shot.filename = 'survey_shot.png'
shot.content_type = 'image/png'
shot.save!
# In the syntax of the formatter this Redmine uses, as an author would write it there.
image = Setting.text_formatting == 'textile' ? ->(name) { "!#{name}!" } : ->(name) { "![](#{name})" }
photo.update_column(:description, "Survey photo below.\n\n#{image.call('survey_shot.png')}\n\n" +
                                  %w[jira_10001.JPG jira_10002.JPG jira_10003.JPG].map(&image).join(' '))
images = round4_template('Round 4 images', project: harbour, author: manager, source: 'issues', output: 'combined',
                                           visibility: T::VISIBILITY_PUBLIC,
                                           description: 'Issue descriptions with their images',
                                           content: "{% for issue in issues %}{% if issue.attachments.size > 0 %}\n" \
                                                    "<h2>{{ issue.subject }}</h2>{{ issue.description | wiki: issue }}\n" \
                                                    '{% endif %}{% endfor %}')

puts "round 4 seeded: #{images.name} (#{images.id}), issue ##{photo.id} with #{shot.filename}, limits at their defaults"
puts "round 4 seeded: #{big.name} (#{big.id}), #{wide.name} (#{wide.id}), My page blocks for admin and manager"

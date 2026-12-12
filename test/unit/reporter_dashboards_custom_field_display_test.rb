# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

# F1 (2026-12-12): a custom field reads as a person reads it. A user field prints the NAME
# (User#to_s, the configured user format), an enumeration its label, a version its name, a
# `multiple` field an Array of those. The stored value stays reachable on purpose
# (`custom_field_raw`, `.raw`). THE QUESTION IS STILL WHO SEES WHAT: a name appears only
# where the field itself is visible to the actor, and an unentitled viewer gets nothing.
#
# Every example is red on the code before F1: there, `custom_field` answered "10" for a user
# field, `custom_field_raw` did not exist, and `.raw` was an unknown key.
class ReporterDashboardsCustomFieldDisplayTest < ActiveSupport::TestCase
  fixtures :projects, :users, :email_addresses, :roles, :members, :member_roles,
           :enabled_modules, :issues, :issue_statuses, :trackers, :projects_trackers,
           :enumerations, :user_preferences, :versions

  Template = RedmineReporterDashboards::Template
  ReportRun = RedmineReporterDashboards::Reporting::ReportRun

  def setup
    @project = Project.find(1)
    @project.enable_module!(:reporter_dashboards_reports)
    @admin = User.find_by!(login: 'admin')
    @manager = User.find(2)
    @developer = User.find(3)
    User.current = nil

    @user_field = IssueCustomField.create!(name: 'RRD owner', field_format: 'user', is_for_all: true,
                                           visible: true, tracker_ids: [1, 2, 3])
    @users_field = IssueCustomField.create!(name: 'RRD reviewers', field_format: 'user', is_for_all: true,
                                            multiple: true, visible: true, tracker_ids: [1, 2, 3])
    @version_field = IssueCustomField.create!(name: 'RRD release', field_format: 'version', is_for_all: true,
                                              visible: true, tracker_ids: [1, 2, 3])
    @enum_field = IssueCustomField.create!(name: 'RRD kind', field_format: 'enumeration', is_for_all: true,
                                           visible: true, tracker_ids: [1, 2, 3])
    @red = @enum_field.enumerations.create!(name: 'Red tape', position: 1)
    @string_field = IssueCustomField.create!(name: 'RRD note', field_format: 'string', is_for_all: true,
                                             visible: true, tracker_ids: [1, 2, 3])
    @restricted = IssueCustomField.create!(name: 'RRD secret owner', field_format: 'user', is_for_all: true,
                                           visible: false, role_ids: [1], tracker_ids: [1, 2, 3])
    [[1, @user_field, '3'], [1, @users_field, ['2', '3']], [1, @version_field, '2'], [1, @enum_field, @red.id.to_s],
     [1, @string_field, 'plain'], [1, @restricted, '3'], [3, @user_field, '2']].each do |id, field, value|
      Array(value).each do |single|
        CustomValue.create!(customized_type: 'Issue', customized_id: id, custom_field_id: field.id, value: single)
      end
    end
  end

  def teardown
    User.current = nil
  end

  def render(actor, issue_ids, body)
    template = Template.create!(project: @project, author: @admin, name: "cfd-#{SecureRandom.hex(4)}",
                                content: "{% for issue in issues %}#{body}{% endfor %}", source: 'issues',
                                output: 'combined', visibility: Template::VISIBILITY_PUBLIC)
    scope = Issue.visible(actor).where(id: issue_ids).order(:id)
    outcome = ReportRun.new(template: template, actor: actor, scope: scope,
                            guard: RedmineReporterDashboards::Render::BatchGuard.new)
                       .call(pdf: false)
    assert_nil outcome.diagnostic, outcome.diagnostic&.message
    outcome.sections.first.body.strip
  end

  def statements(&block)
    seen = []
    counter = lambda do |_name, _start, _finish, _id, payload|
      seen << payload[:sql] unless payload[:name] == 'SCHEMA' || payload[:cached]
    end
    ActiveSupport::Notifications.subscribed(counter, 'sql.active_record', &block)
    seen
  end

  def test_the_filter_by_name_prints_the_user_name_and_not_the_id
    assert_equal "[#{User.find(3).name}]", render(@manager, [1], '[{{ issue | custom_field: "RRD owner" }}]')
  end

  def test_the_filter_by_id_and_the_bracket_accessor_print_the_name_too
    assert_equal "[#{User.find(3).name}][#{User.find(3).name}]",
                 render(@manager, [1], "[{{ issue | custom_field_by_id: #{@user_field.id} }}]" \
                                       "[{{ issue.custom_field_value[#{@user_field.id}] }}]")
  end

  def test_the_user_format_setting_decides_the_text
    with_settings user_format: :lastname_comma_firstname do
      assert_equal '[Lopper, Dave]', render(@manager, [1], '[{{ issue | custom_field: "RRD owner" }}]')
    end
  end

  def test_version_and_enumeration_print_their_names
    assert_equal "[#{Version.find(2).name}][Red tape]",
                 render(@manager, [1], '[{{ issue | custom_field: "RRD release" }}][{{ issue | custom_field: "RRD kind" }}]')
  end

  def test_a_multi_value_field_is_an_array_of_names
    out = render(@manager, [1], '{% assign r = issue | custom_field: "RRD reviewers" %}[{{ r | size }}][{{ r | join: "|" }}]')
    assert_equal "[2][#{User.find(2).name}|#{User.find(3).name}]", out
  end

  def test_the_raw_value_stays_reachable_by_an_explicit_name
    out = render(@manager, [1], '[{{ issue | custom_field_raw: "RRD owner" }}]' \
                                "[{{ issue | custom_field_raw: #{@version_field.id} }}]" \
                                '[{{ issue.custom_field_value.raw["RRD kind"] }}]' \
                                "[{{ issue.custom_field_value.raw[#{@user_field.id}] }}]" \
                                '{% for cfv in issue.custom_field_values %}{% if cfv.name == "RRD owner" %}' \
                                '[{{ cfv }}|{{ cfv.value }}|{{ cfv.raw }}]{% endif %}{% endfor %}')
    assert_equal "[3][2][#{@red.id}][3][#{User.find(3).name}|#{User.find(3).name}|3]", out
  end

  def test_a_text_field_is_unchanged
    assert_equal '[plain][plain]', render(@manager, [1], '[{{ issue | custom_field: "RRD note" }}][{{ issue | custom_field_raw: "RRD note" }}]')
  end

  def test_a_locked_user_prints_as_redmine_prints_it_and_a_deleted_one_as_blank
    User.find(3).update_columns(status: User::STATUS_LOCKED)
    assert_equal "[#{User.find(3).name}]", render(@manager, [1], '[{{ issue | custom_field: "RRD owner" }}]')
    User.where(id: 3).delete_all
    assert_equal '[][3]', render(@manager, [1], '[{{ issue | custom_field: "RRD owner" }}][{{ issue | custom_field_raw: "RRD owner" }}]')
  end

  def test_a_user_name_is_escaped_like_every_other_value
    User.find(3).update_columns(firstname: '<b>x</b>')
    out = render(@manager, [1], '[{{ issue | custom_field: "RRD owner" }}]')
    assert_includes out, '&lt;b&gt;x&lt;/b&gt;'
    assert_not_includes out, '<b>x</b>'
  end

  def test_a_hidden_field_shows_neither_the_name_nor_the_raw_id_to_an_unentitled_viewer
    source = '[{{ issue | custom_field: "RRD secret owner" }}][{{ issue | custom_field_raw: "RRD secret owner" }}]' \
             "[{{ issue.custom_field_value[#{@restricted.id}] }}][{{ issue.custom_field_value.raw[#{@restricted.id}] }}]"
    assert_equal "[#{User.find(3).name}][3][#{User.find(3).name}][3]", render(@manager, [1], source)
    assert_equal '[][][][]', render(@developer, [1], source)
  end

  def test_grouping_groups_by_the_name_and_still_by_the_same_rows
    template = '{% assign g = issues | group_by_custom_field: "RRD owner" %}' \
               '{% for b in g %}[{{ b.name }}:{{ b.size }}]{% endfor %}'
    rendered = render_scope(@manager, [1, 3], template)
    assert_equal "[#{User.find(3).name}:1][#{User.find(2).name}:1]", rendered
  end

  def test_where_custom_field_matches_the_name_and_the_old_stored_id
    by_name = render_scope(@manager, [1, 3], %({% assign w = issues | where_custom_field: "RRD owner", "#{User.find(3).name}" %}{{ w | size }}))
    by_id = render_scope(@manager, [1, 3], '{% assign w = issues | where_custom_field: "RRD owner", "3" %}{{ w | size }}')
    assert_equal %w[1 1], [by_name, by_id]
  end

  def test_the_query_count_does_not_scale_with_the_issue_count
    body = '[{{ issue | custom_field: "RRD owner" }}]'
    few = statements { render(@manager, [1], body) }.count { |sql| sql.include?('FROM "users"') || sql.include?('FROM `users`') }
    many = statements { render(@manager, [1, 2, 3, 4, 5, 6, 7], body) }.count { |sql| sql.include?('FROM "users"') || sql.include?('FROM `users`') }
    assert_equal few, many
  end

  def render_scope(actor, issue_ids, content)
    template = Template.create!(project: @project, author: @admin, name: "cfd-#{SecureRandom.hex(4)}",
                                content: content, source: 'issues', output: 'combined',
                                visibility: Template::VISIBILITY_PUBLIC)
    scope = Issue.visible(actor).where(id: issue_ids).order(:id)
    outcome = ReportRun.new(template: template, actor: actor, scope: scope,
                            guard: RedmineReporterDashboards::Render::BatchGuard.new).call(pdf: false)
    assert_nil outcome.diagnostic, outcome.diagnostic&.message
    outcome.sections.first.body.strip
  end
end

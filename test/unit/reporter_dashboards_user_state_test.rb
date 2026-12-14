# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

# Build H1 (2026-12-14) — per-user state for report blocks: the model's limits, the server's
# scope decision, and the cleanup that follows a user, a block, a tab or a template.
#
# Every example here fails on e83f926, where neither the table, the model nor
# `UserStateScope` exists (a NameError on the constant, or a missing table).
class ReporterDashboardsUserStateTest < ActiveSupport::TestCase
  fixtures :projects, :users, :roles, :members, :member_roles, :enabled_modules,
           :issues, :issue_statuses, :trackers, :projects_trackers, :enumerations

  State = RedmineReporterDashboards::UserState
  ScopeOf = RedmineReporterDashboards::UserStateScope
  Template = RedmineReporterDashboards::Template

  def setup
    @jsmith = User.find_by!(login: 'jsmith')
    @dlopper = User.find_by!(login: 'dlopper')
    @admin = User.find_by!(login: 'admin')
    @project = Project.find(1)
    @project.enable_module!(:reporter_project_dashboards) unless @project.module_enabled?(:reporter_project_dashboards)
    @project.enable_module!(:reporter_dashboards_reports) unless @project.module_enabled?(:reporter_dashboards_reports)
    Role.find(1).add_permission! :view_reporter_project_page
    Role.find(1).add_permission! :view_reporter_dashboards_reports
    @template = rrd_template
    @tab = ReporterProjectTab.create!(project: @project, title: 'States',
                                      layout: [['report_by_issues']],
                                      settings: { 'report_by_issues' => { 'report_template_id' => @template.id } })
    @scope = ScopeOf::Scope.new(scope_key: ScopeOf.tab_key(@tab.id, 'report_by_issues'),
                                template_id: @template.id)
  end

  # ------------------------------------------------------------------ the key

  def test_a_key_of_64_characters_is_accepted_and_65_is_refused
    assert_nil State.write(@jsmith, @scope, 'a' * 64, '1').last
    assert_equal 'invalid_key', State.write(@jsmith, @scope, 'a' * 65, '1').last
  end

  def test_a_key_must_start_with_a_letter_or_digit_and_be_lower_case
    %w[_lead .lead -lead Upper has\ space sl/ash].each do |key|
      assert_equal 'invalid_key', State.write(@jsmith, @scope, key, '1').last, key
    end
    %w[0 starred cols.widths fav_1 a-b].each do |key|
      assert_nil State.write(@jsmith, @scope, key, '1').last, key
    end
  end

  def test_a_key_with_a_trailing_newline_is_refused
    assert_equal 'invalid_key', State.write(@jsmith, @scope, "starred\n", '1').last
  end

  # ------------------------------------------------------------------ the value

  def test_the_value_must_be_json
    assert_equal 'invalid_value', State.write(@jsmith, @scope, 'k', '{not json').last
    assert_equal 'invalid_value', State.write(@jsmith, @scope, 'k', '').last
    assert_equal 0, State.count
  end

  def test_the_value_is_stored_as_the_parser_re_serialised_it
    row, = State.write(@jsmith, @scope, 'k', %({ "a" : [1, 2,   3] }))

    assert_equal '{"a":[1,2,3]}', row.reload.value
    assert_equal({ 'a' => [1, 2, 3] }, row.parsed_value)
  end

  def test_a_scalar_value_round_trips
    row, = State.write(@jsmith, @scope, 'k', '"<b>text</b>"')

    assert_equal '<b>text</b>', row.reload.parsed_value
  end

  def test_a_value_of_16_kb_is_accepted_and_one_byte_more_is_refused
    at_limit = JSON.generate('x' * (State::MAX_VALUE_BYTES - 2))
    assert_equal State::MAX_VALUE_BYTES, at_limit.bytesize
    assert_nil State.write(@jsmith, @scope, 'big', at_limit).last

    over = JSON.generate('x' * (State::MAX_VALUE_BYTES - 1))
    assert_equal 'value_too_large', State.write(@jsmith, @scope, 'bigger', over).last
  end

  # Whitespace the parser throws away still counts: the limit is on what was SENT.
  def test_padding_does_not_get_a_large_value_past_the_limit
    padded = "#{' ' * State::MAX_VALUE_BYTES}1"
    assert_equal 'value_too_large', State.write(@jsmith, @scope, 'k', padded).last
  end

  # Infinity parses and does not generate (independent review F1: it was a 500).
  def test_a_number_json_cannot_represent_is_an_invalid_value
    %w[1e400 -1e400 [1e999]].each do |raw|
      assert_equal 'invalid_value', State.write(@jsmith, @scope, 'k', raw).last, raw
    end
  end

  # Refused before the parser runs (review F4): a body far over the limit is not parsed.
  def test_an_oversized_value_is_refused_without_being_parsed
    JSON.expects(:parse).never
    assert_equal 'value_too_large', State.write(@jsmith, @scope, 'k', "[#{'1,' * 10_000}1]").last
  end

  # ------------------------------------------------------------------ the count

  def test_50_keys_per_scope_and_the_51st_is_refused
    50.times { |i| assert_nil State.write(@jsmith, @scope, "k#{i}", '1').last }

    assert_equal 'too_many_keys', State.write(@jsmith, @scope, 'k50', '1').last
    # Overwriting an existing key at the limit is not a new key.
    assert_nil State.write(@jsmith, @scope, 'k0', '2').last
    assert_equal 50, State.where(user_id: @jsmith.id).count
  end

  def test_the_count_is_per_user
    50.times { |i| State.write(@jsmith, @scope, "k#{i}", '1') }

    assert_nil State.write(@dlopper, @scope, 'k0', '1').last
  end

  def test_one_key_per_user_scope_and_key_overwrites
    State.write(@jsmith, @scope, 'k', '1')
    State.write(@jsmith, @scope, 'k', '2')

    assert_equal 1, State.count
    assert_equal 2, State.first.parsed_value
  end

  # ------------------------------------------------------------------ the template

  def test_a_block_that_switches_template_does_not_hand_over_its_state
    State.write(@jsmith, @scope, 'starred', '[1]')
    other = rrd_template(name: 'Other')
    switched = ScopeOf::Scope.new(scope_key: @scope.scope_key, template_id: other.id)

    assert_empty State.in_scope(@jsmith, switched).to_a
    State.write(@jsmith, switched, 'starred', '[2]')

    assert_equal [[other.id, [2]]], State.where(user_id: @jsmith.id).map { |r| [r.template_id, r.parsed_value] }
  end

  # ------------------------------------------------------------------ the scope

  def test_a_tab_block_resolves_for_a_member_with_the_permission
    found = ScopeOf.resolve(actor: @jsmith, block: 'report_by_issues', tab_id: @tab.id.to_s)

    assert_equal @scope.scope_key, found.scope_key
    assert_equal @template.id, found.template_id
  end

  def test_anonymous_gets_no_scope
    assert_nil ScopeOf.resolve(actor: User.anonymous, block: 'report_by_issues', tab_id: @tab.id.to_s)
  end

  def test_a_member_without_the_dashboard_permission_gets_no_scope
    Role.find(1).remove_permission! :view_reporter_project_page
    Role.non_member.remove_permission! :view_reporter_project_page

    assert_nil ScopeOf.resolve(actor: @jsmith, block: 'report_by_issues', tab_id: @tab.id.to_s)
  end

  def test_a_block_that_is_not_on_the_tab_gets_no_scope
    assert_nil ScopeOf.resolve(actor: @jsmith, block: 'report_by_issues__1', tab_id: @tab.id.to_s)
  end

  def test_a_block_that_is_not_a_report_gets_no_scope
    @tab.update!(layout: [%w[report_by_issues news]])

    assert_nil ScopeOf.resolve(actor: @jsmith, block: 'news', tab_id: @tab.id.to_s)
  end

  def test_a_block_whose_template_the_actor_cannot_see_gets_no_scope
    @template.update!(visibility: Template::VISIBILITY_PRIVATE, author: @admin)

    assert_nil ScopeOf.resolve(actor: @jsmith, block: 'report_by_issues', tab_id: @tab.id.to_s)
  end

  def test_the_dashboards_module_off_gets_no_scope
    @project.disable_module!(:reporter_project_dashboards)

    assert_nil ScopeOf.resolve(actor: @jsmith, block: 'report_by_issues', tab_id: @tab.id.to_s)
  end

  def test_a_tab_id_that_is_not_a_number_or_does_not_exist_gets_no_scope
    ['1 OR 1=1', '-1', '0', '99999999', "#{@tab.id}x"].each do |id|
      assert_nil ScopeOf.resolve(actor: @jsmith, block: 'report_by_issues', tab_id: id), id
    end
  end

  def test_a_my_page_block_resolves_only_for_its_owner
    configure_my_page(@jsmith)

    found = ScopeOf.resolve(actor: @jsmith, block: 'report_by_issues')
    assert_equal 'my:report_by_issues', found.scope_key
    assert_nil ScopeOf.resolve(actor: @dlopper, block: 'report_by_issues')
  end

  def test_a_my_page_block_that_is_not_on_the_layout_gets_no_scope
    configure_my_page(@jsmith)

    assert_nil ScopeOf.resolve(actor: @jsmith, block: 'report_by_spent_time')
  end

  # ------------------------------------------------------------------ cleanup

  def test_deleting_the_user_deletes_their_rows_only
    State.write(@jsmith, @scope, 'k', '1')
    State.write(@dlopper, @scope, 'k', '1')
    User.current = @admin

    @jsmith.destroy

    assert_equal [@dlopper.id], State.pluck(:user_id)
  end

  def test_removing_the_block_from_the_tab_deletes_its_rows
    State.write(@jsmith, @scope, 'k', '1')
    other_tab = ReporterProjectTab.create!(project: @project, title: 'Keep', layout: [['report_by_issues']],
                                           settings: { 'report_by_issues' => { 'report_template_id' => @template.id } })
    kept = ScopeOf::Scope.new(scope_key: ScopeOf.tab_key(other_tab.id, 'report_by_issues'), template_id: @template.id)
    State.write(@jsmith, kept, 'k', '1')

    @tab.remove_block('report_by_issues')
    @tab.save!

    assert_equal [kept.scope_key], State.pluck(:scope_key)
  end

  def test_pointing_the_block_at_another_template_deletes_the_old_rows
    State.write(@jsmith, @scope, 'k', '1')
    other = rrd_template(name: 'Other')

    @tab.update_block_settings('report_by_issues', report_template_id: other.id)
    @tab.save!

    assert_equal 0, State.count
  end

  def test_deleting_the_tab_deletes_its_rows_and_not_those_of_a_tab_whose_id_starts_the_same
    State.write(@jsmith, @scope, 'k', '1')
    lookalike = ScopeOf::Scope.new(scope_key: "tab:#{@tab.id}0:report_by_issues", template_id: @template.id)
    State.create!(user: @jsmith, scope_key: lookalike.scope_key, template: @template, key: 'k', value: '1')

    @tab.destroy

    assert_equal [lookalike.scope_key], State.pluck(:scope_key)
  end

  def test_clearing_the_template_of_a_block_deletes_its_rows
    State.write(@jsmith, @scope, 'k', '1')

    @tab.update!(settings: { 'report_by_issues' => {} })

    assert_equal 0, State.count
  end

  def test_deleting_the_template_deletes_its_rows
    State.write(@jsmith, @scope, 'k', '1')

    @template.destroy

    assert_equal 0, State.count
  end

  def test_removing_the_block_from_my_page_deletes_its_rows
    configure_my_page(@jsmith)
    mine = ScopeOf.resolve(actor: @jsmith, block: 'report_by_issues')
    State.write(@jsmith, mine, 'k', '1')
    State.write(@jsmith, @scope, 'k', '1')

    pref = @jsmith.reload.pref
    pref.remove_block('report_by_issues')
    pref.save!

    assert_equal [@scope.scope_key], State.pluck(:scope_key)
  end

  private

  def rrd_template(name: 'State report')
    Template.create!(project: @project, author: @admin, name: name,
                     content: '<p>x</p>', source: 'issues', output: 'combined',
                     visibility: Template::VISIBILITY_PUBLIC)
  end

  def configure_my_page(user)
    pref = user.pref
    pref.my_page_layout = { 'left' => ['report_by_issues'], 'right' => [] }
    pref.my_page_settings = { 'report_by_issues' => { report_template_id: @template.id } }
    pref.save!
  end
end

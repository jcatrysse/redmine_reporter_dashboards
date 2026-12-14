# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

# Build H1 (2026-12-14) — the per-user state endpoint and the pages that point at it,
# through real routing and a real session.
#
# Every example fails on e83f926: the routes do not exist there (404 on every request), and
# neither does `data-rrd-state` or the reset link.
class ReporterDashboardsUserStateFlowTest < Redmine::IntegrationTest
  fixtures :projects, :users, :email_addresses, :roles, :members, :member_roles,
           :enabled_modules, :issues, :issue_statuses, :trackers, :projects_trackers,
           :enumerations, :user_preferences

  State = RedmineReporterDashboards::UserState
  Template = RedmineReporterDashboards::Template
  Controller = ReporterDashboards::UserStatesController
  BASE = '/reporter_dashboards/user_state'

  def setup
    @jsmith = User.find_by!(login: 'jsmith')
    @jsmith.update_column(:language, 'en')
    @admin = User.find_by!(login: 'admin')
    @project = Project.find(1)
    @project.enable_module!(:reporter_project_dashboards) unless @project.module_enabled?(:reporter_project_dashboards)
    @project.enable_module!(:reporter_dashboards_reports) unless @project.module_enabled?(:reporter_dashboards_reports)
    Role.find(1).add_permission! :view_issues
    Role.find(1).add_permission! :view_reporter_project_page
    Role.find(1).add_permission! :view_reporter_dashboards_reports
    @template = Template.create!(project: @project, author: @admin, name: 'State report',
                                 content: '<p>x</p>', source: 'issues', output: 'combined',
                                 visibility: Template::VISIBILITY_PUBLIC)
    @tab = ReporterProjectTab.create!(project: @project, title: 'States', layout: [['report_by_issues']],
                                      settings: { 'report_by_issues' => { 'report_template_id' => @template.id } })
    @block = { block: 'report_by_issues', tab: @tab.id }
    Controller::RATE_STORE.clear
    User.current = nil
  end

  # ------------------------------------------------------------------ the round trip

  def test_set_get_list_delete_round_trip_as_the_owner
    log_user('jsmith', 'jsmith')

    put "#{BASE}/value", params: @block.merge(state_key: 'starred', value: '[3,5]')
    assert_equal({ 'ok' => true }, json)

    get "#{BASE}/value", params: @block.merge(state_key: 'starred')
    assert_equal({ 'ok' => true, 'value' => [3, 5] }, json)

    put "#{BASE}/value", params: @block.merge(state_key: 'cols', value: '{"w":[1]}')
    get BASE, params: @block
    assert_equal({ 'ok' => true, 'value' => %w[cols starred] }, json)

    delete "#{BASE}/value", params: @block.merge(state_key: 'starred')
    get "#{BASE}/value", params: @block.merge(state_key: 'starred')
    assert_equal({ 'ok' => true, 'value' => nil }, json)
  end

  def test_the_answer_is_json_and_a_stored_string_is_never_html
    log_user('jsmith', 'jsmith')
    put "#{BASE}/value", params: @block.merge(state_key: 'k', value: JSON.generate('<img src=x onerror=1>'))

    get "#{BASE}/value", params: @block.merge(state_key: 'k')

    assert_equal 'application/json', response.media_type
    assert_equal '<img src=x onerror=1>', json['value']
  end

  def test_an_invalid_value_or_key_is_refused_with_a_code
    log_user('jsmith', 'jsmith')

    put "#{BASE}/value", params: @block.merge(state_key: 'k', value: '{oops')
    assert_response :unprocessable_content
    assert_equal({ 'ok' => false, 'error' => 'invalid_value' }, json)

    put "#{BASE}/value", params: @block.merge(state_key: 'Bad Key', value: '1')
    assert_response :unprocessable_content
    assert_equal 'invalid_key', json['error']

    put "#{BASE}/value", params: @block.merge(state_key: 'k', value: { 'nested' => '1' })
    assert_equal 'invalid_value', json['error']
    assert_equal 0, State.count
  end

  # ------------------------------------------------------------------ who

  def test_anonymous_gets_401_on_every_action_and_nothing_is_stored
    each_action do |verb, path, params|
      send(verb, path, params: params)
      assert_response :unauthorized, "#{verb} #{path}"
      assert_equal 'unavailable', json['error']
    end
    assert_equal 0, State.count
  end

  def test_a_user_who_cannot_see_the_block_gets_404_on_every_action
    Role.find(1).remove_permission! :view_reporter_project_page
    Role.non_member.remove_permission! :view_reporter_project_page
    log_user('jsmith', 'jsmith')

    each_action do |verb, path, params|
      send(verb, path, params: params)
      assert_response :not_found, "#{verb} #{path}"
    end
    assert_equal 0, State.count
  end

  def test_a_user_only_ever_sees_and_resets_their_own_rows
    scope = RedmineReporterDashboards::UserStateScope::Scope.new(
      scope_key: "tab:#{@tab.id}:report_by_issues", template_id: @template.id
    )
    State.write(@admin, scope, 'secret', '"admin only"')
    log_user('jsmith', 'jsmith')

    get "#{BASE}/value", params: @block.merge(state_key: 'secret')
    assert_nil json['value']
    get BASE, params: @block
    assert_equal [], json['value']

    delete BASE, params: @block, headers: { 'Accept' => 'application/json' }
    assert_equal 1, State.where(user_id: @admin.id).count
  end

  # The API key is NOT a way in. `.json` is no route (`format: false`), and `?format=json`,
  # which does switch on core's `api_request?`, meets a controller with no `accept_api_auth`:
  # the key is not read and the request is anonymous (independent review F3).
  def test_an_api_key_does_not_authenticate
    with_settings rest_api_enabled: '1' do
      key = @jsmith.api_key
      get "#{BASE}.json", params: @block.merge(key: key)
      assert_response :not_found

      get BASE, params: @block.merge(key: key), headers: { 'X-Redmine-API-Key' => key }
      assert_response :unauthorized

      get BASE, params: @block.merge(format: 'json', key: key)
      assert_response :unauthorized
    end
  end

  # `?format=json` skips core's CSRF check (`api_request?`), and must not therefore become a
  # write without a token: it also drops the session, so the write is anonymous.
  def test_format_json_does_not_turn_a_session_write_into_one_without_csrf
    log_user('jsmith', 'jsmith')
    with_forgery_protection do
      put "#{BASE}/value", params: @block.merge(format: 'json', state_key: 'k', value: '1')
    end

    assert_response :unauthorized
    assert_equal 0, State.count
  end

  def test_a_refused_write_still_counts_towards_the_rate_limit
    log_user('jsmith', 'jsmith')
    Controller::WRITE_LIMIT.times do
      put "#{BASE}/value", params: { block: 'report_by_issues', tab: 0, state_key: 'k', value: '1' }
      assert_response :not_found
    end

    put "#{BASE}/value", params: @block.merge(state_key: 'k', value: '1')
    assert_response :too_many_requests
  end

  def test_a_value_json_cannot_generate_is_refused_not_a_500
    log_user('jsmith', 'jsmith')
    put "#{BASE}/value", params: @block.merge(state_key: 'k', value: '[1e400]')

    assert_response :unprocessable_content
    assert_equal 'invalid_value', json['error']
  end

  # Review F7, decided by Jan, 2026-12-14: allowed. A closed project is read-only for its
  # data; the reader's own remembered state is not project data.
  def test_a_reader_may_save_their_own_state_in_a_closed_project
    @project.update_column(:status, Project::STATUS_CLOSED)
    log_user('jsmith', 'jsmith')

    put "#{BASE}/value", params: @block.merge(state_key: 'k', value: '1')

    assert_response :success
    assert_equal 1, State.count
  end

  # ------------------------------------------------------------------ CSRF and rate

  def test_a_write_without_the_csrf_token_is_refused
    log_user('jsmith', 'jsmith')
    with_forgery_protection do
      put "#{BASE}/value", params: @block.merge(state_key: 'k', value: '1')
    end

    assert_response 422
    assert_equal 0, State.count
  end

  def test_a_write_with_the_page_token_is_accepted
    log_user('jsmith', 'jsmith')

    with_forgery_protection do
      get "/projects/#{@project.identifier}/reporter", params: { tab: @tab.id }
      token = css_select('meta[name="csrf-token"]').first['content']
      put "#{BASE}/value", params: @block.merge(state_key: 'k', value: '1'),
                           headers: { 'X-CSRF-Token' => token }
    end

    assert_response :success
    assert_equal 1, State.count
  end

  def test_writes_are_limited_per_user_at_the_limit_and_one_past
    log_user('jsmith', 'jsmith')
    Controller::WRITE_LIMIT.times do |i|
      put "#{BASE}/value", params: @block.merge(state_key: 'k', value: i.to_s)
      assert_response :success, "write #{i + 1} of #{Controller::WRITE_LIMIT}"
    end

    put "#{BASE}/value", params: @block.merge(state_key: 'k', value: '1')
    assert_response :too_many_requests
    assert_equal 'rate_limited', json['error']

    # Reads are not limited.
    get "#{BASE}/value", params: @block.merge(state_key: 'k')
    assert_response :success
  end

  # ------------------------------------------------------------------ the pages

  def test_the_dashboard_frame_carries_the_state_url_for_a_logged_in_reader
    log_user('jsmith', 'jsmith')
    get "/projects/#{@project.identifier}/reporter", params: { tab: @tab.id }

    frame = css_select('#reporter-block-report_by_issues iframe.reporter-report-frame').first
    assert frame, 'precondition: the widget renders its frame'
    assert_equal "#{BASE}?block=report_by_issues&tab=#{@tab.id}", frame['data-rrd-state']
  end

  def test_the_dashboard_frame_has_no_state_url_for_an_anonymous_reader
    Role.anonymous.add_permission! :view_issues, :view_reporter_project_page, :view_reporter_dashboards_reports
    get "/projects/#{@project.identifier}/reporter", params: { tab: @tab.id }

    frame = css_select('#reporter-block-report_by_issues iframe.reporter-report-frame').first
    assert frame, 'precondition: the anonymous reader sees the widget'
    assert_nil frame['data-rrd-state']
  end

  def test_the_template_page_frame_has_no_state_url
    log_user('jsmith', 'jsmith')
    get "/projects/#{@project.identifier}/reporter/templates/#{@template.id}"

    assert_response :success
    assert_select 'iframe.reporter-report-frame'
    assert_select 'iframe[data-rrd-state]', 0
  end

  def test_the_reset_link_shows_only_once_the_reader_has_saved_something
    log_user('jsmith', 'jsmith')
    get "/projects/#{@project.identifier}/reporter", params: { tab: @tab.id }
    assert_select '.reporter-user-state-reset', 0

    put "#{BASE}/value", params: @block.merge(state_key: 'starred', value: '[1]')
    get "/projects/#{@project.identifier}/reporter", params: { tab: @tab.id }
    assert_select '.reporter-user-state-reset a[data-method=delete]', text: 'Reset my saved layout'
  end

  def test_the_reset_link_clears_the_block_and_returns_to_the_dashboard
    log_user('jsmith', 'jsmith')
    put "#{BASE}/value", params: @block.merge(state_key: 'starred', value: '[1]')

    delete BASE, params: @block

    assert_redirected_to "/projects/#{@project.identifier}/reporter?tab=#{@tab.id}"
    assert_equal 'Your saved layout for this report was reset.', flash[:notice]
    assert_equal 0, State.count
  end

  def test_the_my_page_block_carries_the_state_url_and_resets_back_to_my_page
    pref = @jsmith.pref
    pref.my_page_layout = { 'left' => ['report_by_issues'], 'right' => [] }
    pref.my_page_settings = { 'report_by_issues' => { report_template_id: @template.id } }
    pref.save!
    log_user('jsmith', 'jsmith')

    get '/my/page'
    frame = css_select('#block-report_by_issues iframe.reporter-report-frame').first
    assert frame, 'precondition: the my-page block renders its frame'
    assert_equal "#{BASE}?block=report_by_issues", frame['data-rrd-state']

    put "#{BASE}/value", params: { block: 'report_by_issues', state_key: 'k', value: '1' }
    assert_response :success
    delete BASE, params: { block: 'report_by_issues' }
    assert_redirected_to '/my/page'
  end

  private

  def json
    JSON.parse(response.body)
  end

  def each_action
    [[:get, BASE, @block],
     [:get, "#{BASE}/value", @block.merge(state_key: 'k')],
     [:put, "#{BASE}/value", @block.merge(state_key: 'k', value: '1')],
     [:delete, "#{BASE}/value", @block.merge(state_key: 'k')],
     [:delete, BASE, @block]].each do |verb, path, params|
      yield verb, path, params
    end
  end

  def with_forgery_protection
    previous = ActionController::Base.allow_forgery_protection
    ActionController::Base.allow_forgery_protection = true
    yield
  ensure
    ActionController::Base.allow_forgery_protection = previous
  end
end

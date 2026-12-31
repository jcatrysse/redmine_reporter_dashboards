# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

class ReporterProjectPagesControllerTest < ActionController::TestCase
  fixtures :projects, :users, :roles, :members, :member_roles, :enabled_modules,
           :issues, :issue_statuses, :trackers, :projects_trackers, :enumerations

  ISSUE_COUNT_MARKER = 'ZZWidgetCount'

  def setup
    @project = Project.find(1)
    Role.find(1).add_permission! :view_issues
    Role.find(1).add_permission! :view_reporter_project_page
    Role.find(1).add_permission! :manage_reporter_project_page
    Role.find(1).add_permission! :manage_reporter_project_tabs

    @project.enable_module!(:reporter_project_dashboards) unless @project.module_enabled?(:reporter_project_dashboards)
    # T-26a — the report widgets render THIS plugin's templates, and `Template.visible`
    # goes through `Project.allowed_to_condition`, which needs BOTH the permission and the
    # module. Without the module even an administrator resolves nothing, and the failure
    # reads like a broken scope rather than a missing precondition.
    @project.enable_module!(:reporter_dashboards_reports)
    Role.find(1).add_permission! :view_reporter_dashboards_reports
    @tab = ReporterProjectTab.create!(project: @project, title: 'Overview')
    @request.session[:user_id] = User.find_by!(login: 'jsmith').id
  end

  def test_show
    get :show, params: { project_id: @project.identifier, tab: @tab.id }
    assert_response :success
  end

  def test_show_renders_tab_order_icons_for_middle_tab
    first_tab = ReporterProjectTab.create!(project: @project, title: 'First')
    middle_tab = ReporterProjectTab.create!(project: @project, title: 'Middle')
    ReporterProjectTab.create!(project: @project, title: 'Last')

    get :show, params: { project_id: @project.identifier, tab: middle_tab.id }
    assert_response :success
    assert_select "a[href*='direction=left']", 1
    assert_select "a[href*='direction=right']", 1
    assert_select 'input[name="reporter_project_tab[title]"][value="Middle"]', 1
  end

  def test_show_renders_a_grey_hint_when_layout_empty
    get :show, params: { project_id: @project.identifier, tab: @tab.id }
    assert_response :success
    assert_select '#reporter-project-page em.info', 1
    assert_select '#reporter-project-page .reporter-row', 0
  end

  # UX-24 — a heading, and an empty tab that tells a manager how to fill it.
  def test_an_empty_tab_has_a_heading_and_tells_a_manager_how_to_fill_it
    get :show, params: { project_id: @project.identifier, tab: @tab.id }

    assert_select '#content > h2', text: I18n.t(:label_reporter_project_page)
    assert_select '#reporter-project-page p > em.info', text: /Add list at the top right/
    assert_select '#reporter-project-page p.nodata', count: 0
  end

  def test_an_empty_tab_says_no_data_to_a_reader
    # A reader holds neither manage permission (the tabs one now has its own sentence, below).
    Role.find(1).remove_permission! :manage_reporter_project_page
    Role.find(1).remove_permission! :manage_reporter_project_tabs

    get :show, params: { project_id: @project.identifier, tab: @tab.id }

    assert_select '#reporter-project-page p.nodata', text: I18n.t(:label_no_data)
  end

  # Blocks that draw nothing for this reader leave no blank page.
  def test_a_tab_whose_blocks_draw_nothing_says_no_data
    Role.find(1).remove_permission! :manage_reporter_project_page
    Role.find(1).remove_permission! :manage_reporter_project_tabs
    Role.find(1).remove_permission! :view_time_entries
    @tab.update!(layout: [['report_by_spent_time__1']])

    get :show, params: { project_id: @project.identifier, tab: @tab.id }

    assert_select '#reporter-project-page p.nodata', text: I18n.t(:label_no_data)
    assert_select '#reporter-project-page .reporter-row', 0
  end

  # Jan, 2026-12-17: a member who may manage the tabs but not the blocks is told who adds them.
  def test_an_empty_tab_tells_a_tab_manager_who_adds_blocks
    Role.find(1).remove_permission! :manage_reporter_project_page

    get :show, params: { project_id: @project.identifier, tab: @tab.id }

    assert_select '#reporter-project-page p > em.info', text: I18n.t(:text_reporter_dashboard_empty_no_blocks)
  end

  # UX-23 — the Issues block without a query: the form open for a manager, nothing for a reader.
  def test_an_issues_block_without_a_query_shows_its_form_open_to_a_manager
    @tab.update!(layout: [['issuequery']])

    get :show, params: { project_id: @project.identifier, tab: @tab.id }

    assert_select '#reporter-block-issuequery #issuequery-settings select[name=?]',
                  'settings[issuequery][query_id]'
    assert_select '#issuequery-settings[style*=none]', 0
  end

  def test_an_issues_block_without_a_query_is_not_drawn_for_a_reader
    @tab.update!(layout: [['issuequery']])
    Role.find(1).remove_permission! :manage_reporter_project_page

    get :show, params: { project_id: @project.identifier, tab: @tab.id }

    assert_select '#reporter-block-issuequery', 0
  end

  # UX-26 — the default tab's name in the reader's language; a typed name as typed.
  def test_the_default_tab_name_is_shown_in_the_readers_language
    User.find_by!(login: 'jsmith').update!(language: 'nl')
    typed = ReporterProjectTab.create!(project: @project, title: 'Budget')

    get :show, params: { project_id: @project.identifier, tab: @tab.id }

    assert_select "#reporter-tab-#{@tab.id}", text: 'Overzicht'
    assert_select "#reporter-tab-#{typed.id}", text: 'Budget'
  end

  # UX-25 — core's My page names these blocks `my.blocks.<name>`; the plugin's words, in
  # every locale it ships.
  def test_my_page_names_the_report_blocks_as_the_dashboard_does
    %w[de en es fr hu it nl pl pt pt-BR ru zh].each do |locale|
      assert_equal I18n.t(:label_reporter_widget_report_by_issues, locale: locale),
                   I18n.t('my.blocks.report_by_issues', locale: locale, default: ''), locale
      assert_equal I18n.t(:label_reporter_widget_report_by_spent_time, locale: locale),
                   I18n.t('my.blocks.report_by_spent_time', locale: locale, default: ''), locale
    end
  end

  def test_show_renders_block_in_a_row
    @tab.update!(layout: [['activity']])

    get :show, params: { project_id: @project.identifier, tab: @tab.id }
    assert_response :success
    assert_select '#reporter-project-page .reporter-row #reporter-block-activity', 1
    assert_select '#reporter-project-page .nodata', 0
  end

  def test_show_renders_move_controls_for_multi_widget_row
    @tab.update!(layout: [['activity', 'news']])

    get :show, params: { project_id: @project.identifier, tab: @tab.id }
    assert_response :success
    # activity (left cell) can move right; news (right cell) can move left.
    assert_select "#reporter-block-activity a[href*='direction=right']", 1
    assert_select "#reporter-block-news a[href*='direction=left']", 1
  end

  def test_show_with_activity_block
    @tab.update!(layout: [['activity']])

    get :show, params: { project_id: @project.identifier, tab: @tab.id }

    assert_response :success
    assert_select '#reporter-block-activity', 1
    assert_select '#activity-settings', 1
  end

  def test_show_with_activity_block_instance_suffix
    @tab.update!(layout: [['activity__2']])

    get :show, params: { project_id: @project.identifier, tab: @tab.id }

    assert_response :success
    assert_select '#reporter-block-activity__2', 1
    assert_select '#activity__2-settings', 1
  end

  def test_show_with_timelog_block_uses_block_variable
    @tab.update!(layout: [['timelog']])

    get :show, params: { project_id: @project.identifier, tab: @tab.id }

    assert_response :success
    assert_select '#reporter-block-timelog', 1
    # Settings div and form field must use the block variable, not the hard-coded string
    assert_select '#timelog-settings', 1
    assert_select 'input[name="settings[timelog][days]"]', 1
  end

  def test_show_with_timelog_block_suffix_uses_block_variable
    @tab.update!(layout: [['timelog__2']])

    get :show, params: { project_id: @project.identifier, tab: @tab.id }

    assert_response :success
    assert_select '#timelog__2-settings', 1
    assert_select 'input[name="settings[timelog__2][days]"]', 1
    # Must NOT render the old hard-coded id
    assert_select '#timelog-settings', 0
  end

  def test_show_with_activity_block_without_manage_permission
    role = Role.find(1)
    role.remove_permission! :manage_reporter_project_page
    @tab.update!(layout: [['activity']])

    get :show, params: { project_id: @project.identifier, tab: @tab.id }

    assert_response :success
    assert_select '#reporter-block-activity', 1
    assert_select '#activity-settings', 0
    assert_select '.icon-only.icon-close', 0
    assert_select '.reporter-move-controls', 0
  ensure
    role.add_permission! :manage_reporter_project_page
  end

  def test_update_page_ignores_malformed_settings
    @tab.update!(layout: [['news']])

    compatible_xhr_request :patch, :update_page, project_id: @project.identifier, tab: @tab.id, settings: 'invalid'

    assert_response :success
    assert_equal({}, @tab.reload.block_settings)
  end

  def test_update_page_ignores_unknown_block_settings
    compatible_xhr_request :patch, :update_page, project_id: @project.identifier, tab: @tab.id,
                                                settings: { unknown: { limit: '50' } }

    assert_response :success
    assert_equal({}, @tab.reload.block_settings)
  end

  # BUILD I — a report widget saved through this controller carries the origin marker, so the
  # reporter migration never reads its id as a redmine_reporter id.
  def test_update_page_marks_a_report_widget_as_saved_here
    @tab.update!(layout: [['report_by_issues']])

    compatible_xhr_request :patch, :update_page, project_id: @project.identifier, tab: @tab.id,
                                                settings: { report_by_issues: { report_template_id: '7' } }

    assert_response :success
    stored = @tab.reload.block_settings('report_by_issues')
    assert_equal 7, stored[:report_template_id]
    assert_equal 'rrd', stored[:report_template_origin]
  end

  def test_update_page_marks_an_instance_of_the_widget_and_a_cleared_template
    @tab.update!(layout: [['report_by_spent_time__1']])

    compatible_xhr_request :patch, :update_page, project_id: @project.identifier, tab: @tab.id,
                                                settings: { report_by_spent_time__1: { report_template_id: '' } }

    stored = @tab.reload.block_settings('report_by_spent_time__1')
    assert_nil stored[:report_template_id]
    assert_equal 'rrd', stored[:report_template_origin]
  end

  # A save that does not name the template must not claim a legacy id as ours, and a posted
  # origin is never trusted: the marker says only what the controller says.
  def test_update_page_does_not_mark_without_a_template_and_ignores_a_posted_origin
    @tab.update!(layout: [['report_by_issues'], ['news']])

    compatible_xhr_request :patch, :update_page, project_id: @project.identifier, tab: @tab.id,
                                                settings: { report_by_issues: { query_id: '1', report_template_origin: 'rrd' },
                                                            news: { limit: '5', report_template_origin: 'rrd' } }

    assert_nil @tab.reload.block_settings('report_by_issues')[:report_template_origin]
    assert_nil @tab.block_settings('news')[:report_template_origin]
  end

  def test_update_page_saves_valid_block_settings
    @tab.update!(layout: [['news']])

    compatible_xhr_request :patch, :update_page, project_id: @project.identifier, tab: @tab.id,
                                                settings: { news: { limit: '10' } }

    assert_response :success
    # Stored as an Integer: BlockSettings types the known numeric settings, and every
    # reader either calls to_i or hands it to find_by.
    assert_equal 10, @tab.reload.block_settings('news')[:limit]
  end

  def test_update_page_drops_a_non_numeric_limit
    @tab.update!(layout: [['news']])

    compatible_xhr_request :patch, :update_page, project_id: @project.identifier, tab: @tab.id,
                                                settings: { news: { limit: 'all of them' } }

    assert_response :success
    assert_equal({}, @tab.reload.block_settings('news'))
  end

  def test_update_page_drops_a_nested_setting
    @tab.update!(layout: [['news']])

    compatible_xhr_request :patch, :update_page, project_id: @project.identifier, tab: @tab.id,
                                                settings: { news: { limit: '10',
                                                                    nested: { deep: { deeper: 'x' } } } }

    assert_response :success
    settings = @tab.reload.block_settings('news')
    assert_equal 10, settings[:limit]
    assert_not settings.key?(:nested)
  end

  # A widget contributed by another plugin cannot have its setting names known here,
  # so an unknown key is kept — as a bounded scalar.
  def test_update_page_keeps_an_unknown_setting_as_a_bounded_scalar
    @tab.update!(layout: [['news']])

    compatible_xhr_request :patch, :update_page, project_id: @project.identifier, tab: @tab.id,
                                                settings: { news: { third_party_key: 'x' * 5_000 } }

    assert_response :success
    value = @tab.reload.block_settings('news')[:third_party_key]
    assert_equal RedmineReporterDashboards::BlockSettings::MAX_VALUE_LENGTH, value.length
  end

  # All four write actions used to ignore what save answered: a rejected write looked
  # exactly like a successful one, and the widget redrew from the in-memory object the
  # user had just changed. The size limit on the settings column is the easiest real
  # rejection to produce.
  #
  # Under a 1 KiB limit rather than the real 64 KiB one: an already-oversized row has to be
  # STORED first, and on MySQL/MariaDB (TEXT holds 65 535 bytes) one over the real limit
  # cannot be, so `update_column` raised ValueTooLong there before the request was made.
  def test_update_page_reports_a_failed_save_and_reloads
    with_settings_limit(1024) do
      @tab.update!(layout: [['news']])
      # Past the settings size limit, written with update_column so it bypasses both the
      # sanitizer (which bounds each value) and the validation. Any further legal change
      # then merges onto an already-oversized column, so save really does fail — no stub.
      @tab.update_column(:settings, { 'news' => { 'note' => 'x' * (ReporterProjectTab::MAX_SETTINGS_BYTES + 1) } })

      compatible_xhr_request :patch, :update_page, project_id: @project.identifier, tab: @tab.id,
                                                  settings: { news: { limit: '5' } }

      assert_response :success
      assert_match 'window.location.reload', @response.body
      assert_match I18n.t(:error_reporter_dashboard_save_failed), flash[:error]
      assert_nil @tab.reload.block_settings('news')[:limit]
    end
  end

  def test_update_page_does_not_reload_on_a_successful_save
    @tab.update!(layout: [['news']])

    compatible_xhr_request :patch, :update_page, project_id: @project.identifier, tab: @tab.id,
                                                settings: { news: { limit: '5' } }

    assert_response :success
    assert_no_match 'window.location.reload', @response.body
    assert_nil flash[:error]
  end

  def test_add_block_reports_a_failed_save
    @tab.update!(layout: [['news']])
    ReporterProjectTab.any_instance.stubs(:save).returns(false)

    post :add_block, params: { project_id: @project.identifier, tab: @tab.id, block: 'activity' }

    assert_response :redirect
    assert_match I18n.t(:error_reporter_dashboard_save_failed), flash[:error]
  end

  # Round 3b: the record's own messages follow the plugin's sentence, as text.
  def test_a_failed_save_shows_the_records_messages_as_text
    @tab.update!(layout: [['news']])
    errors = ActiveModel::Errors.new(@tab)
    errors.add(:base, '<img src=x onerror=alert(1)>')
    ReporterProjectTab.any_instance.stubs(:save).returns(false)
    ReporterProjectTab.any_instance.stubs(:errors).returns(errors)

    post :add_block, params: { project_id: @project.identifier, tab: @tab.id, block: 'activity' }

    assert_includes flash[:error], '&lt;img src=x onerror=alert(1)&gt;'
  end

  def test_remove_block_reports_a_failed_save
    @tab.update!(layout: [['news']])
    ReporterProjectTab.any_instance.stubs(:save).returns(false)

    delete :remove_block, params: { project_id: @project.identifier, tab: @tab.id, block: 'news' }

    assert_response :redirect
    assert_match I18n.t(:error_reporter_dashboard_save_failed), flash[:error]
  end

  def test_move_block_reports_a_failed_save
    @tab.update!(layout: [['news'], ['activity']])
    ReporterProjectTab.any_instance.stubs(:save).returns(false)

    patch :move_block, params: { project_id: @project.identifier, tab: @tab.id,
                                block: 'activity', direction: 'up' }

    assert_response :redirect
    assert_match I18n.t(:error_reporter_dashboard_save_failed), flash[:error]
  end

  # A widget whose partial raises must not take the whole dashboard down with it. The
  # concrete case is Redmine 7.0, where reporter's report template classes cannot be
  # loaded, but the guarantee is general: this plugin's block registry globs OTHER
  # plugins' view directories, so a foreign partial raising is a scenario to survive.
  def test_a_widget_that_raises_does_not_break_the_dashboard
    @tab.update!(layout: [['news'], ['activity']])

    raising_instance_method(ReporterProjectPagesHelper, :render_reporter_project_news_block) do
      get :show, params: { project_id: @project.identifier, tab: @tab.id }
    end

    assert_response :success
    # The rest of the page is intact...
    assert_select '#reporter-block-activity'
    # ...and the broken widget keeps its box, so its close button is still reachable
    # and an administrator can remove it from the layout.
    # UX decision 3 (2026-12-12): a widget that could not render is a real warning, and
    # `p.nodata` is reserved for core's "No data to display". Was `p.nodata`.
    assert_select '#reporter-block-news p.warning', text: I18n.t(:error_reporter_widget_render_failed)
    assert_select '#reporter-block-news .icon-close', 1
  end

  def test_move_block_ignores_absent_block
    @tab.update!(layout: [['news']])

    patch :move_block, params: { project_id: @project.identifier, tab: @tab.id, block: 'activity', direction: 'up' }

    assert_response :redirect
    assert_equal [['news']], @tab.reload.block_rows
  end

  def test_move_block_reorders_within_row
    @tab.update!(layout: [['news', 'activity']])

    patch :move_block, params: { project_id: @project.identifier, tab: @tab.id, block: 'activity', direction: 'left' }

    assert_response :redirect
    assert_equal [['activity', 'news']], @tab.reload.block_rows
  end

  def test_move_block_up_merges_rows
    @tab.update!(layout: [['news'], ['activity']])

    patch :move_block, params: { project_id: @project.identifier, tab: @tab.id, block: 'activity', direction: 'up' }

    assert_response :redirect
    assert_equal [['news', 'activity']], @tab.reload.block_rows
  end

  def test_add_block
    post :add_block, params: { project_id: @project.identifier, tab: @tab.id, block: 'news' }

    assert_response :redirect
    assert_includes @tab.reload.block_rows.flatten, 'news'
  end

  # The page is shared: a removed widget is gone, with its settings, for everyone.
  def test_show_asks_before_removing_a_block
    @tab.update!(layout: [['news']])

    get :show, params: { project_id: @project.identifier, tab: @tab.id }

    assert_response :success
    assert_select "#reporter-block-news a.icon-close[data-method=delete][data-confirm=?]", 'Are you sure?', 1
  end

  def test_remove_block
    @tab.update!(layout: [['news']])

    delete :remove_block, params: { project_id: @project.identifier, tab: @tab.id, block: 'news' }

    assert_response :redirect
    refute_includes @tab.reload.block_rows.flatten, 'news'
  end

  def test_show_requires_dashboard_module
    @project.disable_module!(:reporter_project_dashboards)
    get :show, params: { project_id: @project.identifier, tab: @tab.id }
    assert_response :not_found
  end

  # A GET must not INSERT: a crawler or a monitoring probe used to create rows, the
  # request failed outright against a read-only replica, and two simultaneous first
  # visits each created a "default" tab. The page still looks the same — the unsaved
  # default tab is rendered in the bar — it is simply not persisted.
  def test_show_shows_a_default_tab_without_creating_one
    @project.reporter_project_tabs.destroy_all

    assert_no_difference 'ReporterProjectTab.count' do
      get :show, params: { project_id: @project.identifier }
    end
    assert_response :success
    assert_select '.tabs a.selected', I18n.t(:label_reporter_default_dashboard_tab)
  end

  # The settings box's edit branch needs a persisted record for its update, delete and
  # reorder links, so it is not rendered before the tab exists. The create branch is,
  # which is what keeps "add tab" reachable from an empty dashboard.
  def test_show_without_a_persisted_tab_offers_the_add_tab_form_but_not_the_edit_form
    @project.reporter_project_tabs.destroy_all

    get :show, params: { project_id: @project.identifier }
    assert_response :success
    assert_select '#reporter-dashboard-settings', 0
    assert_select '#reporter-tab-add', 1

    get :show, params: { project_id: @project.identifier, new_tab: '1' }
    assert_response :success
    assert_select '#reporter-dashboard-settings form', 1
  end

  def test_add_block_creates_the_default_tab_when_there_is_none
    @project.reporter_project_tabs.destroy_all

    assert_difference 'ReporterProjectTab.count', 1 do
      post :add_block, params: { project_id: @project.identifier, block: 'news' }
    end
    assert_response :redirect
    tab = @project.reporter_project_tabs.reload.first
    assert_equal I18n.t(:label_reporter_default_dashboard_tab), tab.title
    assert_equal [['news']], tab.block_rows
  end

  def test_update_page_creates_the_default_tab_when_there_is_none
    @project.reporter_project_tabs.destroy_all

    assert_difference 'ReporterProjectTab.count', 1 do
      compatible_xhr_request :patch, :update_page, project_id: @project.identifier,
                                                 settings: { news: { limit: '5' } }
    end
    assert_response :success
  end

  def test_report_pdf_does_not_create_a_tab
    @project.reporter_project_tabs.destroy_all

    assert_no_difference 'ReporterProjectTab.count' do
      get :report_pdf, params: { project_id: @project.identifier, block: 'report_by_issues' }
    end
    assert_response :not_found
  end

  # The count next to an issue widget's title is the number of issues the query
  # matches, not the number of rows the widget shows: a widget limited to 5 rows
  # out of 7 matching issues must still read "(7)".
  # Core's calendar block brings its own heading.
  def test_the_calendar_block_has_one_heading
    @tab.update!(layout: [['calendar']])
    get :show, params: { project_id: @project.identifier, tab: @tab.id }

    assert_response :success
    assert_select '#reporter-block-calendar h3', text: I18n.t(:label_calendar), count: 1
  end

  # The dates redmine_issue_field_visibility hides must not show from the day an issue is on.
  def test_the_calendar_places_an_issue_by_the_dates_the_viewer_may_see
    travel_to(Time.utc(2026, 1, 14, 12, 0)) # a Wednesday: the week does not turn during the test
    @tab.update!(layout: [['calendar']])
    Issue.where(project: @project).update_all(start_date: nil, due_date: nil)
    calendar = Redmine::Helpers::Calendar.new(User.find(2).today, 'en', :week)
    first, last = calendar.startdt, calendar.enddt
    { 'Both' => [first, last], 'Due' => [first - 30, last], 'Start' => [first, last + 30] }.each do |subject, (start, due)|
      Issue.generate!(project: @project, subject: "ZZ#{subject}", start_date: start, due_date: due)
    end

    { [] => { first => %w[Both Start], last => %w[Both Due] },
      %w[due_date] => { first => %w[Both Start], last => [] },
      %w[start_date] => { first => [], last => %w[Both Due] },
      %w[start_date due_date] => { first => [], last => [] } }.each do |hidden, days|
      hiding_fields(hidden) { get :show, params: { project_id: @project.identifier, tab: @tab.id } }
      assert_response :success
      cells = css_select('#reporter-block-calendar ul.cal li.calbody')
      shown = [cells.first, cells.last].map do |cell|
        placed = cell.css('div.issue.starting, div.issue.ending').map(&:text)
        %w[Both Due Start].select { |subject| placed.any? { |text| text.include?("ZZ#{subject}") } }
      end
      assert_equal days.values, shown, hidden.inspect
      # calendar_events_daily also draws the days between two dates the viewer may see.
      assert_select '#reporter-block-calendar div.issue', days.values.flatten.size if hidden.any?
      assert_select '#reporter-block-calendar div.issue.ending', 0 if hidden.include?('due_date')
    end
  end

  def hiding_fields(fields)
    if defined?(RedmineIssueFieldVisibility)
      RedmineIssueFieldVisibility.stubs(:hidden_core_fields).returns(fields)
      return yield
    end

    begin
      rule = Module.new
      rule.define_singleton_method(:hidden_core_fields) { |_user, _project = nil| fields }
      Object.const_set(:RedmineIssueFieldVisibility, rule)
      yield
    ensure
      Object.send(:remove_const, :RedmineIssueFieldVisibility)
    end
  end
  private :hiding_fields

  def test_show_issue_widget_count_is_the_total_not_the_limit
    generate_marked_issues(7)
    show_issue_query_widget(limit: '5')

    assert_response :success
    assert_widget_count 'issuequery', 7
    assert_select '#reporter-block-issuequery table.issues tbody tr.hascontextmenu', 5
  end

  def test_show_issue_widget_count_matches_rows_when_unlimited
    generate_marked_issues(7)
    show_issue_query_widget(limit: '0')

    assert_response :success
    assert_widget_count 'issuequery', 7
    assert_select '#reporter-block-issuequery table.issues tbody tr.hascontextmenu', 7
  end

  def test_show_issue_widget_count_is_zero_without_matching_issues
    show_issue_query_widget(limit: '5')

    assert_response :success
    assert_widget_count 'issuequery', 0
    assert_select '#reporter-block-issuequery table.issues', 0
    assert_select '#reporter-block-issuequery .nodata', 1
  end

  # Grouping is a plugin addition on top of core's my-page widget. Core renders
  # the per-group badges from the *unlimited* counts, so the widget total has to
  # agree with them rather than with the number of rendered rows.
  def test_show_grouped_issue_widget_count_matches_sum_of_group_badges
    generate_marked_issues(7)
    show_issue_query_widget(limit: '5', group_by: 'tracker')

    assert_response :success
    assert_widget_count 'issuequery', 7
    badges = css_select('#reporter-block-issuequery tr.group span.badge-count').map { |span| span.text.to_i }
    assert badges.any?, 'Expected the grouped list to render group badges'
    assert_equal 7, badges.sum
  end

  # The four built-in issue widgets build an unsaved IssueQuery in the helper;
  # issue_count must work there too (and still ignore the row limit, 10 by
  # default). Asserted as ">= what this test created" rather than an exact number,
  # so the fixtures' own assigned issues (and Setting.display_subprojects_issues?)
  # cannot make it brittle.
  def test_show_assigned_to_me_widget_count_is_the_total_not_the_limit
    generate_marked_issues(12, assigned_to: User.find_by!(login: 'jsmith'))
    @tab.update!(layout: [['issuesassignedtome']])

    get :show, params: { project_id: @project.identifier, tab: @tab.id }

    assert_response :success
    assert_operator widget_count('issuesassignedtome'), :>=, 12
    assert_select '#reporter-block-issuesassignedtome table.issues tbody tr.hascontextmenu', 10
  end

  def test_report_pdf_unknown_block_returns_404
    get :report_pdf, params: { project_id: @project.identifier, tab: @tab.id, block: 'not_a_block' }
    assert_response :not_found
  end

  # ---------------------------------------------------------------------------
  # T-26a — THE OWNED REPORT WIDGETS.
  #
  # Everything below used to be about redmine_reporter: whether it was installed,
  # whether its classes loaded, and whether `in_project_and_global` had been asked
  # for the right project. Four of these tests SKIPPED on a standalone run, which
  # is exactly the configuration FR-01 is about. Nothing here needs it now — the
  # lookup is `WidgetReport`/`Template.visible` and the render is `ReportRun` — so
  # the skips are gone rather than rewritten, and this whole section runs on every
  # branch of the matrix.
  # ---------------------------------------------------------------------------

  REPORT_BLOCKS = %w[report_by_issues report_by_spent_time].freeze

  def test_report_pdf_without_a_configured_template_returns_404
    # report_by_issues is a valid block, but the tab names no template. Nothing to
    # export is not an error — the dashboard offers the settings form instead.
    get :report_pdf, params: { project_id: @project.identifier, tab: @tab.id, block: 'report_by_issues' }
    assert_response :not_found
  end

  # THE GAP THIS CLOSES, and it is a gap rather than a port. The base plugin's
  # `in_project_and_global` enforced NO visibility, so a widget — and its PDF export,
  # which is a document leaving the application — could render a template its viewer
  # may not see. The precondition is asserted rather than trusted (HANDOVER §1: a
  # whole round was lost to a fixture role that turned out to be `issues_visibility:
  # all`).
  def test_report_pdf_refuses_a_template_the_viewer_cannot_see
    private_template = rrd_template(visibility: rrd_visibility_private, name: 'Private')
    assert_not RedmineReporterDashboards::Template.visible(User.find_by!(login: 'jsmith'))
                                                  .exists?(private_template.id),
               'precondition: jsmith must not be able to see this template'
    configure_report_widget(private_template)

    get :report_pdf, params: { project_id: @project.identifier, tab: @tab.id, block: 'report_by_issues' }

    assert_response :not_found
  end

  # Kept from the partial this replaces, for the reason its own comment gave: a widget
  # must not render what its settings form refuses to offer, or a project administrator
  # sees a report they cannot change.
  def test_report_pdf_refuses_a_template_belonging_to_another_project
    foreign = rrd_template(project: Project.find(2), name: 'Foreign')
    configure_report_widget(foreign)

    get :report_pdf, params: { project_id: @project.identifier, tab: @tab.id, block: 'report_by_issues' }

    assert_response :not_found
  end

  # A dashboard box is one document, so `per_record` templates are not offered here and
  # not resolved here (`WidgetReport::OUTPUT`). Asserted through the EXPORT as well as
  # the picker, because the export is the half that would otherwise draw N documents and
  # send the first.
  def test_report_pdf_refuses_a_per_record_template
    configure_report_widget(rrd_template(output: 'per_record', name: 'Per record'))

    get :report_pdf, params: { project_id: @project.identifier, tab: @tab.id, block: 'report_by_issues' }

    assert_response :not_found
  end

  def test_report_pdf_for_spent_time_requires_the_time_entries_permission
    Role.find(1).remove_permission! :view_time_entries
    configure_report_widget(rrd_template(source: 'time_entries', name: 'Hours'),
                            block: 'report_by_spent_time')

    get :report_pdf, params: { project_id: @project.identifier, tab: @tab.id,
                               block: 'report_by_spent_time' }

    assert_response :not_found
  end

  # THE EXPORT AND THE WIDGET RESOLVE THROUGH ONE CALL, and the argument that makes them
  # the same report is `pdf: true` — the only one that differs. Asserted on the call
  # rather than on the bytes, because this plugin has already lost a port (`asset_resolver:`,
  # `selected_engine_id:`) by having nothing look at it.
  #
  # The render itself is stubbed here and in the three tests below. That is deliberate:
  # `pdf: true` resolves and STARTS a render engine, which in this container is a real
  # Chromium that refuses to run as root (HANDOVER §3) — so a controller test that let it
  # run would be asserting the environment. What is under test is this controller's own
  # branches, and they are all about the outcome it is handed.
  def test_report_pdf_asks_for_the_pdf_binding_as_the_current_user
    template = rrd_template
    configure_report_widget(template)
    RedmineReporterDashboards::WidgetReport
      .expects(:render)
      .with(has_entries(project: @project, actor: User.find_by!(login: 'jsmith'),
                        block: 'report_by_issues', pdf: true))
      .returns(rrd_widget(template, documents: [rrd_document]))

    get :report_pdf, params: { project_id: @project.identifier, tab: @tab.id, block: 'report_by_issues' }

    assert_response :success
    assert_equal 'application/pdf', response.media_type
    assert_equal '%PDF-1.4 stub', response.body
  end

  def test_report_pdf_names_the_file_after_the_template
    template = rrd_template(name: 'Q3 / hours & costs')
    configure_report_widget(template)
    RedmineReporterDashboards::WidgetReport.stubs(:render)
                                           .returns(rrd_widget(template, documents: [rrd_document]))

    get :report_pdf, params: { project_id: @project.identifier, tab: @tab.id, block: 'report_by_issues' }

    assert_response :success
    assert_match(/filename="Q3_hours_costs\.pdf"/, response.headers['Content-Disposition'])
  end

  # INV-5, at the one entry point that sends bytes: an error is NEVER the document. The
  # base plugin returned the exception message AS the PDF, so a recipient got a file
  # named `.pdf` that was not one.
  def test_report_pdf_reports_a_failure_as_an_error_page_and_sends_no_bytes
    template = rrd_template
    configure_report_widget(template)
    RedmineReporterDashboards::WidgetReport
      .stubs(:render)
      .returns(rrd_widget(template, diagnostic: rrd_diagnostic(origin: :engine,
                                                               code: :engine_crashed)))

    get :report_pdf, params: { project_id: @project.identifier, tab: @tab.id, block: 'report_by_issues' }

    assert_response :internal_server_error
    assert_not_equal 'application/pdf', response.media_type
    # Neither the engine's own words nor the correlation id reach the reader here; the
    # log line carries them and `error_reporter_pdf_generation_failed` is the sentence.
    assert_no_match(/the browser exited/, response.body)
  end

  # 422 AND NOT 500 FOR A REFUSAL — T-15's point, and the same split
  # `TemplatesController#outcome_status` makes. A member pasting a CDN image URL into a
  # template must not page an operator.
  def test_report_pdf_reports_a_refusal_as_422
    template = rrd_template
    configure_report_widget(template)
    RedmineReporterDashboards::WidgetReport
      .stubs(:render)
      .returns(rrd_widget(template, diagnostic: rrd_diagnostic(origin: :assets,
                                                               code: :asset_unresolved)))

    get :report_pdf, params: { project_id: @project.identifier, tab: @tab.id, block: 'report_by_issues' }

    assert_response :unprocessable_entity
  end

  # An empty batch is not a file, and `documents.first.bytes` on one is a NoMethodError —
  # a 500 for a request that merely had nothing to draw.
  def test_report_pdf_with_no_documents_is_404_rather_than_a_500
    template = rrd_template
    configure_report_widget(template)
    RedmineReporterDashboards::WidgetReport.stubs(:render).returns(rrd_widget(template))

    get :report_pdf, params: { project_id: @project.identifier, tab: @tab.id, block: 'report_by_issues' }

    assert_response :not_found
  end

  # --------------------------------------------------------------- the dashboard itself

  # THE WIDGETS ARE ALWAYS OFFERED NOW. They used to leave the picker wherever
  # redmine_reporter was absent, which since T-26a would hide this plugin's own feature
  # from every standalone install — the configuration the project exists to produce.
  def test_report_widgets_are_offered_in_the_picker
    get :show, params: { project_id: @project.identifier, tab: @tab.id }

    assert_response :success
    REPORT_BLOCKS.each do |block|
      assert_select '#reporter-block-select option[value=?]', block, 1
    end
  end

  def test_a_report_widget_can_be_added_to_a_dashboard
    post :add_block, params: { project_id: @project.identifier, tab: @tab.id, block: 'report_by_issues' }

    assert_equal [['report_by_issues']], @tab.reload.block_rows
  end

  # THE END-TO-END CASE, and the one nothing could assert while the render belonged to
  # another plugin: a configured widget renders its report, in its own sandboxed frame,
  # on a Redmine with no base plugin installed at all.
  def test_a_configured_widget_renders_its_report_in_the_sandboxed_frame
    configure_report_widget(rrd_template(name: 'Open work'))

    get :show, params: { project_id: @project.identifier, tab: @tab.id }

    assert_response :success
    assert_select '#reporter-block-report_by_issues h3', /Open work/
    frame = css_select('#reporter-block-report_by_issues iframe.reporter-report-frame--widget').first
    assert frame, 'the report must be rendered inside the opaque-origin frame'
    assert_equal 'allow-scripts', frame['sandbox'],
                 'allow-same-origin would let template JavaScript read the viewer session'
    assert_includes frame['srcdoc'], "ISSUES=#{Issue.visible(User.find_by!(login: 'jsmith'))
                                                     .where(project_id: @project.id).count}"
  end

  # BUILD H3 (2026-12-14) — Redmine's own issue context menu, the server half. The frame
  # carries the URL the parent posts the issue ids to, and the page it came from; the parent
  # reads both and the report cannot. RED on e83f926: neither attribute was written.
  def test_a_dashboard_widget_frame_carries_the_context_menu_url_and_the_way_back
    configure_report_widget(rrd_template(name: 'Open work'))

    get :show, params: { project_id: @project.identifier, tab: @tab.id }

    assert_response :success
    frame = css_select('#reporter-block-report_by_issues iframe.reporter-report-frame--widget').first
    assert_equal '/issues/context_menu', frame['data-rrd-context-menu']
    assert_includes frame['data-rrd-back-url'], "/projects/#{@project.identifier}/reporter"
    assert frame['data-rrd-back-url'].start_with?('/'), 'a path, never an absolute URL'
    assert_not_includes frame['srcdoc'], 'data-rrd-context-menu', 'the report must not hold the URL'
    assert_select '#context-menu, script[src*="context_menu"]', minimum: 1,
                  message: "core's context menu assets must be on a page that shows a report block"
  end

  # An anonymous reader of a public dashboard gets no menu: core's menu needs a user, and
  # "shown: false" lets the report keep its own. RED on e83f926 only by the absence of the
  # attribute on the signed-in page, so this one guards the other direction.
  def test_an_anonymous_reader_gets_no_context_menu_url
    configure_report_widget(rrd_template(name: 'Open work'))
    Role.anonymous.add_permission!(:view_reporter_project_page)
    Role.anonymous.add_permission!(:view_reporter_dashboards_reports)
    Role.anonymous.add_permission!(:view_issues)
    @project.update_column(:is_public, true)
    @request.session[:user_id] = nil

    get :show, params: { project_id: @project.identifier, tab: @tab.id }

    assert_response :success
    frame = css_select('#reporter-block-report_by_issues iframe.reporter-report-frame--widget').first
    assert frame, 'precondition: the anonymous reader sees the report'
    assert_nil frame['data-rrd-context-menu']
    assert_nil frame['data-rrd-back-url']
  end

  # ESCAPE BY DEFAULT (2026-12-12), the project dashboard widget path. RED on a96e0a8.
  include EscapeByDefaultPayload

  def test_escape_by_default_in_a_dashboard_widget
    plant_escape_payload
    configure_report_widget(rrd_template(name: 'Escape', content: EscapeByDefaultPayload::TEMPLATE))

    get :show, params: { project_id: @project.identifier, tab: @tab.id }

    assert_response :success
    frame = css_select('#reporter-block-report_by_issues iframe.reporter-report-frame--widget').first
    assert frame, 'the widget must render its frame'
    assert_payload_is_text(frame['srcdoc'], 'dashboard widget')
  end

  # THE SPENT-TIME WIDGET RENDERS TOO, AND NOTHING ASSERTED IT. The independent review of
  # T-26a mutated its registered partial path to a name that does not exist and the suite
  # stayed green — `render_reporter_project_block_content` rescues `ActionView::MissingTemplate`
  # and returns nil, so the box AND ITS CLOSE BUTTON vanish and the widget cannot be removed.
  # `test_a_report_widget_resolves_from_the_block_registry` only pins the path's PREFIX,
  # which the mutant still matched.
  def test_the_spent_time_widget_renders_its_report_in_the_sandboxed_frame
    Role.find(1).add_permission! :view_time_entries
    configure_report_widget(rrd_template(source: 'time_entries', name: 'Hours',
                                         content: '<p>HOURS={{ time_entries.size }}</p>'),
                            block: 'report_by_spent_time')

    get :show, params: { project_id: @project.identifier, tab: @tab.id }

    assert_response :success
    assert_select '#reporter-block-report_by_spent_time h3', /Hours/
    frame = css_select('#reporter-block-report_by_spent_time iframe.reporter-report-frame--widget').first
    assert frame, 'the spent-time report must render inside the opaque-origin frame'
    assert_includes frame['srcdoc'],
                    "HOURS=#{TimeEntry.visible(User.find_by!(login: 'jsmith'))
                                      .where(project_id: @project.id).count}"
    assert_no_match(/translation missing/i, response.body)
  end

  # A SECOND INSTANCE OF A WIDGET IS A FIRST-CLASS CASE, and it was broken.
  #
  # `ProjectPage.block_options` hands the picker `report_by_issues__1` the moment one
  # instance is placed (`MAX_BLOCK_OCCURS` is 15), and `find_block`, the helper and the
  # controller all strip that suffix — but `WidgetReport.source_for` did not, so the user
  # added the widget, chose a template, saved, and the box rendered the settings form for
  # ever with no message. A regression: the partial this replaced never used `block` to
  # resolve. Found by the independent review of T-26a.
  def test_a_second_instance_of_the_widget_renders_like_the_first
    template = rrd_template(name: 'Instance two')
    @tab.update!(layout: [['report_by_issues'], ['report_by_issues__1']],
                 settings: { 'report_by_issues' => { 'report_template_id' => template.id },
                             'report_by_issues__1' => { 'report_template_id' => template.id } })

    get :show, params: { project_id: @project.identifier, tab: @tab.id }

    assert_response :success
    assert_select '#reporter-block-report_by_issues iframe.reporter-report-frame--widget', 1
    assert_select '#reporter-block-report_by_issues__1 iframe.reporter-report-frame--widget', 1,
                  'the second instance must render its report, not its settings form'
  end

  def test_a_second_instance_exports_its_own_pdf
    template = rrd_template(name: 'Instance two')
    @tab.update!(layout: [['report_by_issues__1']],
                 settings: { 'report_by_issues__1' => { 'report_template_id' => template.id } })
    RedmineReporterDashboards::WidgetReport.stubs(:render)
                                           .returns(rrd_widget(template, documents: [rrd_document]))

    get :report_pdf, params: { project_id: @project.identifier, tab: @tab.id,
                               block: 'report_by_issues__1' }

    assert_response :success
    assert_equal 'application/pdf', response.media_type
  end

  # AT THE LIMIT AND ONE PAST IT (CLAUDE.md Phase 3). The suffix is only a name, so the
  # highest instance a dashboard may hold has to render like any other — and the picker
  # has to stop offering a new one at the cap rather than growing without bound.
  def test_the_highest_placeable_instance_renders_and_the_next_is_refused
    template = rrd_template(name: 'Last instance')
    max = RedmineReporterDashboards::ProjectPage::MAX_BLOCK_OCCURS
    names = ['report_by_issues'] + (1...max).map { |i| "report_by_issues__#{i}" }
    assert_equal max, names.size
    last = names.last
    @tab.update!(layout: names.map { |n| [n] },
                 settings: { last => { 'report_template_id' => template.id } })

    get :show, params: { project_id: @project.identifier, tab: @tab.id }

    assert_response :success
    assert_select "#reporter-block-#{last} iframe.reporter-report-frame--widget", 1
    # One past the cap: the picker offers no further instance...
    assert_select '#reporter-block-select option[value^=?]', 'report_by_issues__', 0
    # ...and add_block refuses one that is asked for anyway.
    post :add_block, params: { project_id: @project.identifier, tab: @tab.id,
                               block: "report_by_issues__#{max}" }
    assert_response :unprocessable_entity
    assert_equal max, @tab.reload.block_rows.flatten.count { |n| n.start_with?('report_by_issues') }
  end

  # INV-9. The body reaches the page as `srcdoc` ATTRIBUTE data, so a template's own
  # markup can never become an element in the DASHBOARD's document — where it would run
  # with the viewer's session. Asserted on the rendered page rather than on the frame
  # module, because that is the surface the claim is about.
  def test_a_script_in_a_template_does_not_become_markup_in_the_dashboard
    configure_report_widget(rrd_template(content: '<script>alert(1)</script>'))

    get :show, params: { project_id: @project.identifier, tab: @tab.id }

    assert_response :success
    assert_select '#reporter-block-report_by_issues script', 0
    assert_includes css_select('#reporter-block-report_by_issues iframe').first['srcdoc'],
                    '<script>alert(1)</script>'
  end

  # A widget whose stored template no longer resolves must fall through to the settings
  # form — FR-46, and the state every dashboard imported from the base plugin starts in,
  # because its `report_template_id` names one of THAT plugin's rows.
  #
  # UX decision 4 (2026-12-12) changed WHERE the form is: the page shows the unconfigured
  # widget with core's Options toggle, and the form arrives when it is clicked. So this now
  # asserts both halves — the toggle on the page, the form from the action it points at.
  # It used to assert the select on the page itself.
  def test_an_unresolvable_stored_template_falls_through_to_the_settings_form
    rrd_template
    @tab.update!(layout: [['report_by_issues']],
                 settings: { 'report_by_issues' => { 'report_template_id' => 999_999 } })

    get :show, params: { project_id: @project.identifier, tab: @tab.id }

    assert_response :success
    assert_select '#reporter-block-report_by_issues .contextual a.icon-settings[data-remote=true][href=?]',
                  report_settings_reporter_project_page_path(@project, tab: @tab.id,
                                                                       block: 'report_by_issues')
    assert_select '#report_by_issues-settings', 1
    assert_select '#report_by_issues-settings select', 0

    get_report_settings('report_by_issues')

    assert_response :success
    assert_includes rendered_settings, 'settings[report_by_issues][report_template_id]'
  end

  # THE PICKER AND THE LOOKUP ARE ONE DEFINITION, asserted through the rendered form: a
  # template the widget would refuse must not be listed as a choice.
  def test_the_settings_form_offers_only_templates_the_widget_can_render
    usable = rrd_template(name: 'Usable')
    rrd_template(name: 'Per record', output: 'per_record')
    rrd_template(name: 'Hours', source: 'time_entries')
    rrd_template(name: 'Private', visibility: rrd_visibility_private)
    @tab.update!(layout: [['report_by_issues']])

    get_report_settings('report_by_issues')

    assert_response :success
    options = settings_fragment
              .css('select[name="settings[report_by_issues][report_template_id]"] option')
              .map(&:text)
    assert_equal ['', usable.name], options
  end

  # The dead end an author meets first: they add the widget, the dropdown is empty, and
  # nothing says why. Both likely reasons — no template written yet, module not enabled —
  # are things the reader can act on.
  def test_an_empty_picker_says_why_rather_than_offering_a_blank_form
    @tab.update!(layout: [['report_by_issues']])

    get_report_settings('report_by_issues')

    assert_response :success
    # Grey `em.info` since UX decision 3 (was `p.nodata`): it explains, it does not warn.
    assert_equal [I18n.t(:text_reporter_widget_no_templates)],
                 settings_fragment.css('em.info').map { |node| node.text.strip }
    assert_empty settings_fragment.css('select')
    assert_no_match(/translation missing/i, response.body)
  end

  # A viewer who cannot manage the dashboard gets the empty state, never the form: the
  # settings form writes to the tab, and offering it to somebody whose POST would be
  # refused is a control that cannot work.
  def test_a_viewer_who_cannot_manage_the_page_sees_no_settings_form
    rrd_template
    @tab.update!(layout: [['report_by_issues']])
    Role.find(1).remove_permission! :manage_reporter_project_page

    get :show, params: { project_id: @project.identifier, tab: @tab.id }

    assert_response :success
    # UX decision 4: the reader sees the widget's name and one grey line — no yellow box,
    # no Options toggle, no container for a form. Was a bare `p.nodata`.
    assert_select '#reporter-block-report_by_issues h3',
                  text: I18n.t(:label_reporter_widget_report_by_issues)
    assert_select '#reporter-block-report_by_issues em.info',
                  text: I18n.t(:text_reporter_widget_not_set_up)
    assert_select '#reporter-block-report_by_issues p.nodata', 0
    assert_select '#reporter-block-report_by_issues a.icon-settings', 0
    assert_select '#report_by_issues-settings', 0
  end

  # INV-5 on the PAGE this time: a template that cannot render must not put its error
  # where the report goes, must not take the dashboard down, and must keep its own box —
  # and therefore its close button — so it can still be removed.
  def test_a_template_that_fails_to_render_degrades_inside_its_own_box
    configure_report_widget(rrd_template(content: '{% if %}', name: 'Broken'))

    get :show, params: { project_id: @project.identifier, tab: @tab.id }

    assert_response :success
    assert_select '#reporter-block-report_by_issues iframe', 0
    assert_select '#reporter-block-report_by_issues p.reporter-report-diagnostic', 1
    assert_select "#reporter-block-report_by_issues a[href*='remove']", 1
    assert_no_match(/translation missing/i, response.body)
  end

  # A template the viewer may not see must not render on their dashboard either — the
  # export half of this is asserted above, and both go through one lookup.
  def test_a_widget_does_not_render_a_template_its_viewer_cannot_see
    configure_report_widget(rrd_template(visibility: rrd_visibility_private, name: 'Private'))

    get :show, params: { project_id: @project.identifier, tab: @tab.id }

    assert_response :success
    assert_select '#reporter-block-report_by_issues h3', text: /Private/, count: 0
    assert_select '#reporter-block-report_by_issues iframe', 0
  end

  # A widget must stay removable whatever it renders — a box that renders as nothing
  # loses its own contextual controls and the dashboard keeps it for ever.
  def test_a_report_widget_can_still_be_removed
    @tab.update!(layout: [['report_by_issues']])

    get :show, params: { project_id: @project.identifier, tab: @tab.id }
    assert_select "#reporter-block-report_by_issues a[href*='remove']", 1

    delete :remove_block, params: { project_id: @project.identifier, tab: @tab.id, block: 'report_by_issues' }

    assert_empty @tab.reload.block_rows.flatten
  end

  # `find_block` has to keep answering for a placed widget, or it renders as nothing and
  # takes its close button with it. No `degraded` key any more: nothing about these two
  # depends on another plugin being there.
  def test_a_report_widget_resolves_from_the_block_registry
    REPORT_BLOCKS.each do |block|
      definition = RedmineReporterDashboards::ProjectPage.find_block(block)

      refute_nil definition, "#{block} must resolve so its box and delete control survive"
      assert_equal block, definition[:name]
      assert_match %r{\Areporter_project_pages/report_blocks/}, definition[:partial]
    end
  end

  # ------------------------------------------------------------------ UX build 2 (2026-12-12)

  # Decision 4, the editor half: the widget's name, the grey line that says where to go, and
  # core's Options toggle — and NOT the form, whose two lookups now run only on click.
  def test_an_unconfigured_widget_shows_an_editor_where_to_go_and_runs_no_lookup
    rrd_template
    @tab.update!(layout: [['report_by_issues']])
    RedmineReporterDashboards::WidgetReport.expects(:templates_for).never
    IssueQuery.expects(:visible).never

    get :show, params: { project_id: @project.identifier, tab: @tab.id }

    assert_response :success
    assert_select '#reporter-block-report_by_issues h3',
                  text: I18n.t(:label_reporter_widget_report_by_issues)
    assert_select '#reporter-block-report_by_issues em.info',
                  text: I18n.t(:text_reporter_widget_not_set_up_editor)
    assert_select '#reporter-block-report_by_issues a.icon-settings[title=?]', I18n.t(:label_options)
    assert_select '#reporter-block-report_by_issues p.nodata', 0
    assert_select '#reporter-block-report_by_issues form', 0
  end

  # The spent-time widget's form lists TIME-ENTRY queries and time-entry templates: the two
  # widgets share one action, and mixing their sources up would offer an issue query to a
  # time report.
  def test_the_spent_time_settings_form_lists_its_own_source
    Role.find(1).add_permission! :view_time_entries
    hours = rrd_template(name: 'Hours', source: 'time_entries')
    rrd_template(name: 'Issues only')
    @tab.update!(layout: [['report_by_spent_time']])

    get_report_settings('report_by_spent_time')

    assert_response :success
    templates = settings_fragment
                .css('select[name="settings[report_by_spent_time][report_template_id]"] option')
                .map(&:text)
    assert_equal ['', hours.name], templates
    queries = settings_fragment
              .css('select[name="settings[report_by_spent_time][query_id]"] option').map(&:text)
    expected = TimeEntryQuery.visible(User.find_by!(login: 'jsmith'))
                             .where(project_id: [nil, @project.id]).sorted.map(&:name)
    assert_equal [''] + expected, queries
  end

  # Jan, 2026-12-21: every configured report widget has the settings gear for an editor, issue
  # and spent-time alike, and drawing it runs no query lookup on the page view.
  def test_a_configured_report_widget_offers_an_editor_the_gear_and_a_reader_nothing
    Role.find(1).add_permission! :view_time_entries
    @tab.update!(layout: [REPORT_BLOCKS])
    # With a query, because the heading then builds its link from it.
    query = IssueQuery.create!(name: 'Gear', project: @project, user: User.find_by!(login: 'admin'),
                               visibility: Query::VISIBILITY_PUBLIC)
    @tab.update_block_settings('report_by_issues', 'report_template_id' => rrd_template.id,
                                                   'query_id' => query.id)
    @tab.update_block_settings('report_by_spent_time',
                               'report_template_id' => rrd_template(source: 'time_entries').id)
    @tab.save!
    RedmineReporterDashboards::WidgetReport.expects(:queries_for).never

    get :show, params: { project_id: @project.identifier, tab: @tab.id }

    assert_response :success
    REPORT_BLOCKS.each do |block|
      assert_select "#reporter-block-#{block} iframe", 1
      assert_select "#reporter-block-#{block} .contextual a.icon-settings[data-remote=true][href=?]",
                    report_settings_reporter_project_page_path(@project, tab: @tab.id, block: block)
      assert_select "#reporter-block-#{block} h3 + ##{block}-settings", 1
    end

    Role.find(1).remove_permission! :manage_reporter_project_page
    get :show, params: { project_id: @project.identifier, tab: @tab.id }

    assert_response :success
    REPORT_BLOCKS.each do |block|
      assert_select "#reporter-block-#{block} iframe", 1
      assert_select "#reporter-block-#{block} .icon-settings", 0
      assert_select "##{block}-settings", 0
    end
  end

  # The form is the EDITOR's: a reader who cannot manage the page gets no query list.
  def test_report_settings_is_refused_without_the_manage_permission
    @tab.update!(layout: [['report_by_issues']])
    Role.find(1).remove_permission! :manage_reporter_project_page

    get_report_settings('report_by_issues')

    assert_response :forbidden
  end

  # Only a REPORT widget that is ON this tab. Each refusal is a 404, so the action cannot
  # list queries and templates for a widget the dashboard does not hold.
  def test_report_settings_answers_404_for_anything_but_a_report_widget_on_this_tab
    @tab.update!(layout: [%w[report_by_issues news]])

    [%w[news on-tab-but-not-a-report], %w[report_by_issues__1 report-but-not-on-tab],
     %w[report_by_issues__x not-a-block], ['', 'blank']].each do |block, why|
      get_report_settings(block)
      assert_response :not_found, "#{why}: #{block.inspect}"
    end
  end

  # The spent-time widget is not rendered at all without `:view_time_entries`; its settings
  # must not be reachable around that either.
  def test_report_settings_for_the_time_widget_needs_view_time_entries
    Role.find(1).remove_permission! :view_time_entries
    @tab.update!(layout: [['report_by_spent_time']])

    get_report_settings('report_by_spent_time')

    assert_response :not_found
  end

  # Decision 5: degradations are ONE grey line UNDER the report, for every reader, and no
  # longer the bold list above it. A reader without the manage permission is the subject,
  # because some of these lines are disclosures about the figures.
  def test_degradations_are_one_grey_foot_line_under_the_report
    template = rrd_template
    configure_report_widget(template)
    Role.find(1).remove_permission! :manage_reporter_project_page
    degradation = RedmineReporterDashboards::Liquid::Diagnostics::Degradation.new(
      code: :aggregation_axis_truncated, detail: 'x',
      data: { group_by: 'issue', kept: 15, folded: 11 }
    )
    section = RedmineReporterDashboards::Reporting::ReportRun::Section.new(
      job: nil, body: '<p>BODY</p>', duration_ms: 1, charts: nil
    )
    widget = rrd_widget(template)
    widget.outcome.sections << section
    widget.outcome.degradations << degradation
    RedmineReporterDashboards::WidgetReport.stubs(:render).returns(widget)

    get :show, params: { project_id: @project.identifier, tab: @tab.id }

    assert_response :success
    line = I18n.t(:text_reporter_degradation_aggregation_axis_truncated,
                  group_by: 'issue', kept: 15, folded: 11)
    assert_select '#reporter-block-report_by_issues em.info.reporter-degradations-line', text: line
    assert_select '#reporter-block-report_by_issues .reporter-degradations', 0
    assert_select '#reporter-block-report_by_issues iframe + em.reporter-degradations-line', 1
  end

  # Decision 3 on the widget: a report that could not be produced is a real warning.
  def test_a_failed_widget_report_is_a_warning_not_a_nodata_box
    template = rrd_template
    configure_report_widget(template)
    widget = rrd_widget(template, diagnostic: rrd_diagnostic(origin: :engine, code: :engine_crashed))
    RedmineReporterDashboards::WidgetReport.stubs(:render).returns(widget)

    get :show, params: { project_id: @project.identifier, tab: @tab.id }

    assert_response :success
    assert_select '#reporter-block-report_by_issues p.warning.reporter-report-diagnostic', 1
    assert_select '#reporter-block-report_by_issues p.nodata', 0
  end

  # Round 4, point 2: a widget over the output limit says why, with a link to the report's
  # own page (where the limits are larger), and keeps the correlation id. RED on d272706.
  def test_a_widget_over_the_output_limit_says_why_and_links_to_the_report_page
    template = rrd_template
    configure_report_widget(template)
    widget = rrd_widget(template, diagnostic: rrd_diagnostic(origin: :template, code: :resource_limit))
    RedmineReporterDashboards::WidgetReport.stubs(:render).returns(widget)

    get :show, params: { project_id: @project.identifier, tab: @tab.id }

    assert_response :success
    assert_select '#reporter-block-report_by_issues p.warning.reporter-report-diagnostic' do |paragraph|
      assert_includes paragraph.text, I18n.t(:text_reporter_failure_too_large_block, limit: '2')
      assert_not_includes paragraph.text, I18n.t(:label_reporter_report_failed_template)
      assert_select 'a[href=?]', "/projects/#{@project.identifier}/reporter/templates/#{template.id}",
                    text: I18n.t(:label_reporter_open_report)
      assert_select 'code', text: 'rrd-test-correlation-id'
    end
  end

  # A failure the reader cannot act on keeps the headline and gets no link.
  def test_a_widget_that_failed_for_another_reason_keeps_the_headline
    template = rrd_template
    configure_report_widget(template)
    widget = rrd_widget(template, diagnostic: rrd_diagnostic(origin: :template, code: :syntax_error))
    RedmineReporterDashboards::WidgetReport.stubs(:render).returns(widget)

    get :show, params: { project_id: @project.identifier, tab: @tab.id }

    assert_response :success
    assert_select '#reporter-block-report_by_issues p.warning.reporter-report-diagnostic',
                  text: /#{Regexp.escape(I18n.t(:label_reporter_report_failed_template))}/
    assert_select '#reporter-block-report_by_issues p.reporter-report-diagnostic a', 0
  end

  # Decisions 2b and 2c on the rendered page: the frame has no border of its own, the
  # sandbox is unchanged, and the policy's `font-src` names THIS request's font directory.
  def test_the_widget_frame_is_borderless_and_names_this_hosts_font_directory
    configure_report_widget(rrd_template)

    get :show, params: { project_id: @project.identifier, tab: @tab.id }

    assert_response :success
    frame = css_select('#reporter-block-report_by_issues iframe').first
    assert_equal '0', frame['frameborder']
    assert_equal 'allow-scripts', frame['sandbox']
    assert_includes frame['srcdoc'], 'font-src http://test.host/reporter_dashboards/fonts/"'
    assert_includes frame['srcdoc'], 'src:url("/reporter_dashboards/fonts/NotoSans-Regular.woff2")'
  end

  # THE ORIGIN IS THE CLIENT'S WORD. Rack takes X-Forwarded-Host and X-Forwarded-Proto from
  # anybody, so a forged one reaches `request.base_url`. It may only reach the POLICY, where
  # it can make the browser refuse the fonts; the `@font-face` rules are paths, so the frame
  # can never be pointed at another host's font file (independent review of build 2).
  def test_a_forged_forwarded_host_cannot_point_the_fonts_at_another_host
    configure_report_widget(rrd_template)
    @request.env['HTTP_X_FORWARDED_HOST'] = 'evil.example:8443'
    @request.env['HTTP_X_FORWARDED_PROTO'] = 'https'

    get :show, params: { project_id: @project.identifier, tab: @tab.id }

    assert_response :success
    srcdoc = css_select('#reporter-block-report_by_issues iframe').first['srcdoc']
    urls = srcdoc.scan(/src:url\("([^"]*)"\)/).flatten
    assert_equal 4, urls.length
    urls.each { |url| assert url.start_with?('/reporter_dashboards/fonts/'), url }
    assert_equal 1, srcdoc.scan('evil.example').length, 'only the policy may carry it'
  end

  # UX-22 — a report block cannot be added by a hand-made request where the reports module
  # is off; one placed before stays, and can still be moved.
  def test_a_report_block_is_refused_where_the_reports_module_is_off
    @project.enabled_modules.where(name: 'reporter_dashboards_reports').destroy_all

    post :add_block, params: { project_id: @project.identifier, tab: @tab.id,
                               block: 'report_by_issues' }

    assert_response :unprocessable_entity
    assert_empty @tab.reload.block_rows.flatten
  end

  def test_a_report_block_placed_before_the_module_went_off_stays
    @tab.update!(layout: [%w[activity report_by_issues]])
    @project.enabled_modules.where(name: 'reporter_dashboards_reports').destroy_all

    patch :move_block, params: { project_id: @project.identifier, tab: @tab.id,
                                 block: 'report_by_issues', direction: 'left' }

    assert_equal %w[report_by_issues activity], @tab.reload.block_rows.flatten
  end

  private

  # UX decision 4: the settings form is fetched over XHR as JavaScript. These read the HTML
  # back out of the `escape_javascript`ed string so it can be asserted as markup.
  def get_report_settings(block)
    get :report_settings, params: { project_id: @project.identifier, tab: @tab.id, block: block },
                          xhr: true, format: :js
  end

  def rendered_settings
    raw = response.body[/\.html\('(.*)'\)\.show\(\);/m, 1]
    assert raw, "expected the form inside the JS answer, got #{response.body.truncate(300)}"
    raw.gsub(/\\(.)/m) { { 'n' => "\n", 'r' => "\r", 't' => "\t" }.fetch(Regexp.last_match(1), Regexp.last_match(1)) }
  end

  def settings_fragment
    Nokogiri::HTML::DocumentFragment.parse(rendered_settings)
  end

  # T-26a helpers. One place that knows what a usable widget template looks like, so the
  # tests above vary the ONE attribute each is about.
  #
  # The author is the administrator on purpose: `visibility: private` then produces a
  # template jsmith genuinely cannot see, rather than one they own.
  def rrd_template(attributes = {})
    RedmineReporterDashboards::Template.create!(
      { project: @project, author: User.find_by!(login: 'admin'),
        name: 'Widget report', content: '<p>ISSUES={{ issues.size }}</p>',
        source: 'issues', output: 'combined',
        visibility: RedmineReporterDashboards::Template::VISIBILITY_PUBLIC }.merge(attributes)
    )
  end

  def rrd_visibility_private
    RedmineReporterDashboards::Template::VISIBILITY_PRIVATE
  end

  def configure_report_widget(template, block: 'report_by_issues')
    @tab.update!(layout: [[block]],
                 settings: { block => { 'report_template_id' => template.id } })
  end

  # A stand-in for what `ReportRun` hands back, built through the real Structs so a change
  # to either shape fails here rather than passing against a double that has drifted.
  def rrd_widget(template, documents: [], diagnostic: nil)
    outcome = RedmineReporterDashboards::Reporting::ReportRun::Outcome.new(
      sections: [], documents: documents, diagnostic: diagnostic, total_count: 1,
      shown_count: 1, truncated: false, duration_ms: 1, degradations: [],
      pdf_attempted: true
    )
    RedmineReporterDashboards::WidgetReport::Widget.new(template: template, query: nil,
                                                        outcome: outcome)
  end

  def rrd_document
    Struct.new(:bytes).new('%PDF-1.4 stub')
  end

  def rrd_diagnostic(origin:, code:)
    RedmineReporterDashboards::Reporting::Diagnostic.new(
      origin: origin, code: code, template_name: 'Widget report',
      message: 'the browser exited while we were waiting for it',
      correlation_id: 'rrd-test-correlation-id'
    )
  end

  # The "(n)" behind a widget title. Asserted on the extracted heading text so a
  # failure shows the rendered title instead of a bare selector count.
  def assert_widget_count(block, expected)
    assert_match(/\(#{expected}\)/, widget_heading(block))
  end

  def widget_count(block)
    heading = widget_heading(block)
    count = heading[/\((\d+)\)/, 1]
    assert count, "Expected widget #{block} to render a count, got #{heading.inspect}"
    count.to_i
  end

  def widget_heading(block)
    heading = css_select("#reporter-block-#{block} h3").first
    assert heading, "Expected widget #{block} to render a heading"
    heading.text.squish
  end

  # Issues tagged with a marker subject, so the count assertions below depend on
  # what the test creates and not on how many issues the fixtures happen to hold.
  def generate_marked_issues(count, attributes = {})
    Array.new(count) do |index|
      Issue.generate!(attributes.merge(project: @project,
                                       subject: "#{ISSUE_COUNT_MARKER} #{index}"))
    end
  end

  # A saved, project-scoped query matching only the marked issues, rendered
  # through the issuequery widget with the given block settings.
  def show_issue_query_widget(settings)
    query = IssueQuery.create!(project: @project,
                               name: 'Marked issues',
                               user: User.find_by!(login: 'jsmith'),
                               filters: { 'subject' => { operator: '~', values: [ISSUE_COUNT_MARKER] } },
                               column_names: %w[tracker status subject])
    @tab.update!(layout: [['issuequery']],
                 settings: { 'issuequery' => settings.merge(query_id: query.id) })

    get :show, params: { project_id: @project.identifier, tab: @tab.id }
  end

  # Make one instance method of a module raise for the duration of the block.
  #
  # Mocha's any_instance lives in Mocha::ClassMethods, which is mixed into Class and
  # not into Module, so `SomeHelper.any_instance` is a NoMethodError. Helper methods
  # are reached through a module, hence swapping the definition by hand.
  def raising_instance_method(mod, name, error = ArgumentError, message = 'boom')
    original = mod.instance_method(name)
    mod.send(:define_method, name) { |*| raise(error, message) }
    yield
  ensure
    mod.send(:define_method, name, original)
  end
end

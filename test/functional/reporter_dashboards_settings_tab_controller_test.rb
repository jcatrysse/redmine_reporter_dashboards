# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

# The project settings tab "Reports and dashboards" as a REMOTE tab (curator decision
# 2026-12-12): Project settings renders an empty container and `SettingsTabController#show`
# is fetched when the tab is opened. FR-44 (the scheduler warning) lives in the schedules
# section of that content, worded per state and per reader (decision 3b).
#
# The rule being held, in one sentence: nobody gains access and nobody loses it. Each section
# needs the permission it has always needed, and the action authorizes on ANY of the four.
class ReporterDashboardsSettingsTabControllerTest < Redmine::ControllerTest
  include Redmine::I18n

  tests ReporterDashboards::SettingsTabController

  fixtures :projects, :users, :roles, :members, :member_roles, :enabled_modules,
           :email_addresses

  Template = RedmineReporterDashboards::Template
  Schedule = RedmineReporterDashboards::Schedule

  ALL = %i[manage_reporter_project_tabs view_reporter_project_page
           view_reporter_dashboards_reports add_reporter_dashboards_templates
           edit_reporter_dashboards_templates view_reporter_dashboards_schedules
           manage_reporter_dashboards_schedules mail_reporter_dashboards_reports].freeze

  def setup
    @project = Project.find(1)
    %i[reporter_dashboards_reports reporter_project_dashboards].each do |name|
      @project.enable_module!(name) unless @project.module_enabled?(name)
    end
    @user = User.find(2)
    @role = Role.find(1)
    @template = Template.create!(project: @project, author_id: @user.id, name: 'Weekly overview',
                                 content: '<p>hi</p>')
    grant(*ALL)
    User.current = nil
    @request.session[:user_id] = @user.id
  end

  def grant(*permissions)
    @role.permissions = permissions
    @role.save!
  end

  def fetch(xhr: true)
    get :show, params: { project_id: @project.id }, xhr: xhr
  end

  # --- the content ---------------------------------------------------------------------

  # Round 4, point 3: the tab offers the boxes and the right-click menu, as the templates page
  # does. The fragment carries core's context menu script and stylesheet itself (there is no
  # head to put them in), and a bulk change returns to the settings tab, not to the fragment.
  # It drew no boxes before, because the script was not there (independent review, round 2).
  def test_the_fragment_draws_bulk_boxes_and_carries_the_context_menu
    fetch

    assert_response :success
    assert_select 'input[name=?]', 'ids[]', minimum: 1
    assert_select 'tr.hascontextmenu', minimum: 1
    assert_select 'form[data-cm-url=?]', "/projects/#{@project.identifier}/reporter/templates/context_menu"
    assert_select 'script[src*=context_menu]', 1
    assert_select 'link[rel=stylesheet][href*=context_menu]', 1
    assert_select 'input[name=back_url][value=?]', "/projects/#{@project.identifier}/settings/reporter_dashboards"
  end

  # The settings page without JavaScript renders the same partial in a full page: the files go
  # in its head there, once, as core's `context_menu` puts them.
  def test_the_page_without_javascript_puts_the_context_menu_in_the_head
    # Another plugin may load the same script on every page, so what this list adds is the
    # difference with the page of a reader, who gets no context menu.
    permissions = @role.permissions
    grant(:view_reporter_dashboards_reports)
    fetch(xhr: false)
    others = css_select('head script[src*=context_menu]').size

    grant(*permissions)
    fetch(xhr: false)

    assert_response :success
    assert_select 'head script[src*=context_menu]', others + 1
    assert_select '#content script[src*=context_menu]', 0
  end

  def test_a_member_with_every_permission_gets_both_lists_and_the_small_links_as_a_bare_fragment
    fetch

    assert_response :success
    # A FRAGMENT: it is fetched into the tab, so no layout around it.
    assert_not_includes response.body, '<html'
    assert_not_includes response.body, '<body'
    assert_select 'h3', text: l(:label_reporter_template_plural)
    assert_select 'h3', text: l(:label_reporter_schedule_plural)
    assert_select 'table.list td a', text: 'Weekly overview'
    assert_select 'a.icon-add', text: l(:label_reporter_template_new)
    assert_select 'a.icon-add', text: l(:label_reporter_schedule_new)
    # "Sent reports" and "Import a template" are small links, not pages of links.
    assert_select "a[href=?]", "/projects/#{@project.identifier}/reporter/mail", text: l(:label_reporter_adhoc_mail_audit)
    assert_select 'a[href$=?]', '#import-template', text: l(:label_reporter_template_import)
  end

  def test_there_is_no_link_to_the_project_dashboard_from_the_tab
    fetch

    assert_response :success
    assert_select "a[href=?]", "/projects/#{@project.identifier}/reporter", count: 0
    assert_select 'a', text: l(:label_reporter_project_page), count: 0
  end

  def test_the_dashboard_tabs_line_stays_for_the_holder_of_manage_tabs_and_is_plain_text
    fetch

    assert_select 'p em.info', text: /#{Regexp.escape(l(:text_reporter_settings_dashboard_tabs, count: @project.reporter_project_tabs.count))}/
  end

  # --- access: unchanged ---------------------------------------------------------------

  def test_a_schedules_only_operator_gets_the_schedules_and_nothing_else
    grant(:view_reporter_dashboards_schedules)

    fetch

    assert_response :success
    assert_select 'h3', text: l(:label_reporter_schedule_plural)
    assert_select 'h3', text: l(:label_reporter_template_plural), count: 0
    assert_select 'table.list td a', text: 'Weekly overview', count: 0
    assert_select 'a', text: l(:label_reporter_adhoc_mail_audit), count: 0
    assert_select 'a.icon-add', count: 0
    assert_select 'p em.info', text: /#{Regexp.escape(l(:text_reporter_settings_dashboard_tabs, count: 0))}/, count: 0
  end

  # UX-30, Jan 2026-12-17: the dashboard tabs are managed on the dashboard, so this permission
  # alone opens neither Project settings nor this tab.
  def test_the_holder_of_manage_tabs_alone_is_refused
    grant(:manage_reporter_project_tabs)

    fetch

    assert_response :forbidden
  end

  def test_a_holder_of_manage_tabs_and_a_section_still_reads_the_dashboard_tabs_line
    grant(:manage_reporter_project_tabs, :view_reporter_dashboards_schedules)

    fetch

    assert_response :success
    assert_select 'h3', text: l(:label_reporter_schedule_plural)
    assert_select 'p em.info', count: 1
  end

  def test_the_import_link_needs_both_authoring_permissions_like_the_import_action
    grant(:view_reporter_dashboards_reports, :add_reporter_dashboards_templates)

    fetch

    assert_select 'a[href$=?]', '#import-template', count: 0
    assert_select 'a.icon-add', text: l(:label_reporter_template_new)
  end

  def test_a_member_without_any_of_the_four_permissions_is_refused
    grant(:view_issues)

    fetch

    assert_response :forbidden
  end

  def test_the_anonymous_visitor_is_refused
    @request.session[:user_id] = nil

    fetch

    # an XHR from a logged-out visitor is answered 401, which core's login handling turns
    # into the login page for a normal request
    assert_response :unauthorized
  end

  def test_a_project_with_both_modules_off_is_refused_even_for_a_permitted_role
    @project.disable_module!(:reporter_dashboards_reports)
    @project.disable_module!(:reporter_project_dashboards)

    fetch

    assert_response :forbidden
  end

  # UX-30 (decided 2026-12-16) REVERSES what this example used to assert: with the reports
  # module off the tab was the dashboard-tabs line alone, a name and a count. There is no
  # tab now, so its content is refused like any section the actor may not see; the
  # dashboard is managed on the dashboard.
  def test_the_reports_module_off_means_no_tab_for_a_holder_of_every_permission
    @project.disable_module!(:reporter_dashboards_reports)

    fetch

    assert_response :forbidden
  end

  def test_a_private_template_of_somebody_else_is_not_listed
    other = Template.create!(project: @project, author_id: User.find(3).id, name: 'Secret layoffs',
                             content: '<p>x</p>', visibility: Template::VISIBILITY_PRIVATE)
    grant(:view_reporter_dashboards_reports)

    fetch

    assert_select 'table.list td a', text: 'Weekly overview'
    assert_select 'table.list td a', text: other.name, count: 0
  end

  def test_a_project_the_actor_is_not_a_member_of_is_refused
    @project = Project.find(2)
    @project.enable_module!(:reporter_dashboards_reports)

    fetch

    assert_response :forbidden
  end

  def test_a_closed_project_still_serves_a_holder_of_a_read_permission
    @project.update_column(:status, Project::STATUS_CLOSED)
    grant(:view_reporter_dashboards_reports)

    fetch

    assert_response :success
    assert_select 'table.list td a', text: 'Weekly overview'
  end

  # An administrator may edit every template, but not in a closed project: the links led to a
  # 403. A global template is edited inside the project it is listed in.
  def test_a_closed_project_offers_an_administrator_no_edit_action
    Template.create!(project: nil, author_id: 1, name: 'Global overview', content: '<p>x</p>',
                     visibility: Template::VISIBILITY_PUBLIC)
    @request.session[:user_id] = 1
    actions = 'table.list a.icon-edit, table.list a.icon-copy, table.list a.icon-del, table.list input[type=checkbox]'

    fetch
    assert_select 'table.list a.icon-edit', count: 2

    @project.close
    fetch
    assert_response :success
    assert_select 'table.list td a', text: 'Global overview'
    assert_select 'table.list td a', text: 'Weekly overview'
    assert_select actions, count: 0
    assert_select '.hascontextmenu', count: 0
  end

  # The mail pages refuse whoever may not read the reports.
  def test_the_sent_reports_link_needs_the_permission_to_read_the_reports
    link = "a[href='/projects/ecookbook/reporter/mail']"

    grant(:view_reporter_dashboards_reports, :mail_reporter_dashboards_reports)
    fetch
    assert_select link, count: 1

    grant(:view_reporter_dashboards_schedules, :mail_reporter_dashboards_reports)
    fetch
    assert_response :success
    assert_select link, count: 0
  end

  def test_a_closed_project_refuses_a_holder_of_non_read_permissions_only_rather_than_serving_nothing
    @project.update_column(:status, Project::STATUS_CLOSED)
    grant(:manage_reporter_project_tabs, :mail_reporter_dashboards_reports)

    fetch

    assert_response :forbidden
  end

  def test_a_non_member_of_a_public_project_is_refused_without_a_grant_to_the_non_member_role
    @request.session[:user_id] = User.find(4).id # not a member of project 1
    Role.non_member.update!(permissions: [:view_issues])

    fetch

    assert_response :forbidden
  end

  # --- no JavaScript -------------------------------------------------------------------

  def test_without_javascript_the_same_content_is_a_page_in_the_layout
    fetch(xhr: false)

    assert_response :success
    assert_includes response.body, '<html'
    assert_select 'h3', text: l(:label_reporter_template_plural)
    assert_select 'table.list td a', text: 'Weekly overview'
  end

  # --- G6: the number of queries does not grow with the number of rows ---------------------

  def test_the_query_count_does_not_grow_with_the_number_of_templates_and_schedules
    queries = lambda do
      count = 0
      counter = lambda do |*, payload|
        next if %w[SCHEMA TRANSACTION].include?(payload[:name]) || payload[:cached]

        count += 1
      end
      ActiveSupport::Notifications.subscribed(counter, 'sql.active_record') { fetch }

      count
    end
    queries.call # warm caches (settings, i18n, plugin lookups)
    few = queries.call

    Schedule.create!(project: @project, template_id: @template.id, author_id: @user.id,
                     repeat: 'weekly', enabled: true, start_date: Date.new(2020, 1, 1))
    queries.call
    few = queries.call

    8.times do |i|
      template = Template.create!(project: @project, author_id: User.find(2 + (i % 2)).id,
                                  name: "T#{i}", content: '<p>x</p>')
      Schedule.create!(project: @project, template_id: template.id,
                       author_id: User.find(2 + (i % 2)).id, repeat: 'weekly', enabled: true,
                       start_date: Date.new(2020, 1, 1))
    end
    many = queries.call

    assert_equal few, many, 'listing templates and schedules must not issue a query per row'
  end

  # --- the scheduler warning (FR-44, decision 3b) ----------------------------------------

  def never_run_schedule
    Schedule.create!(project: @project, template_id: @template.id, author_id: @user.id,
                     repeat: 'weekly', enabled: true, start_date: Date.new(2020, 1, 1))
  end

  def test_the_scheduler_warning_is_one_yellow_line_naming_the_state_and_an_administrator
    never_run_schedule

    fetch

    assert_select 'p.warning', count: 1
    assert_select 'p.warning', text: /#{Regexp.escape(l(:text_reporter_scheduler_never_ran))}/
    assert_select 'p.warning', text: /#{Regexp.escape(l(:text_reporter_schedule_ask_admin))}/
    assert_select 'p.warning a', count: 0
  end

  def test_an_administrator_gets_a_link_to_the_preflight_instead
    never_run_schedule
    @request.session[:user_id] = User.find(1).id

    fetch

    assert_select 'p.warning', text: /#{Regexp.escape(l(:text_reporter_scheduler_never_ran))}/
    assert_select "p.warning a[href='/admin/reporter_dashboards/preflight']", text: l(:label_reporter_preflight)
    assert_select 'p.warning', text: /#{Regexp.escape(l(:text_reporter_schedule_ask_admin))}/, count: 0
  end

  def test_no_schedule_no_warning
    fetch

    assert_select 'p.warning', count: 0
  end
end

# The Project settings page itself: the tab is a REMOTE tab, so the page pays for none of the
# content.
class ReporterDashboardsSettingsTabOnSettingsPageTest < Redmine::ControllerTest
  include Redmine::I18n

  tests ProjectsController

  fixtures :projects, :users, :roles, :members, :member_roles, :enabled_modules,
           :email_addresses

  def setup
    @project = Project.find(1)
    @project.enable_module!(:reporter_dashboards_reports) unless @project.module_enabled?(:reporter_dashboards_reports)
    RedmineReporterDashboards::Template.create!(project: @project, author_id: 2, name: 'Weekly overview',
                                                content: '<p>x</p>')
    role = Role.find(1)
    role.permissions = role.permissions.to_a + %i[view_reporter_dashboards_reports]
    role.save!
    User.current = nil
    @request.session[:user_id] = 2
  end

  def test_the_tab_is_remote_and_the_settings_page_does_not_render_its_content
    get :settings, params: { id: @project.id }

    assert_response :success
    # Round 4, point 4: named after what is on; this project has the reports module only.
    assert_select 'a#tab-reporter_dashboards', text: I18n.t(:project_module_reporter_dashboards_reports)
    assert_select 'a#tab-reporter_dashboards[onclick^=?]', 'getRemoteTab('
    assert_select 'a#tab-reporter_dashboards[href=?]', "/projects/#{@project.identifier}/reporter/settings_tab"
    # The container exists and is EMPTY: nothing of the lists was rendered, so no query ran.
    assert_select '#tab-content-reporter_dashboards', 1
    assert_select '#tab-content-reporter_dashboards *', count: 0
    assert_select 'table.list td a', text: 'Weekly overview', count: 0
  end

  def test_the_tab_says_reports_and_dashboards_when_both_modules_are_on
    @project.enable_module!(:reporter_project_dashboards)

    get :settings, params: { id: @project.id }

    assert_select 'a#tab-reporter_dashboards', text: I18n.t(:label_reporter_settings_tab)
  end

  def test_the_onclick_carries_the_three_strings_as_json_literals
    get :settings, params: { id: @project.id }

    onclick = css_select('a#tab-reporter_dashboards').first['onclick']
    assert_equal 'getRemoteTab("reporter_dashboards", "/projects/ecookbook/reporter/settings_tab", ' \
                 '"/projects/ecookbook/settings/reporter_dashboards"); return false;', onclick
  end

  def test_opening_the_tab_by_url_selects_it
    get :settings, params: { id: @project.id, tab: 'reporter_dashboards' }

    assert_response :success
    assert_select 'a#tab-reporter_dashboards.selected'
  end

  def test_a_role_with_none_of_the_four_permissions_has_no_tab
    role = Role.find(1)
    role.permissions = role.permissions.to_a - %i[view_reporter_dashboards_reports]
    role.save!

    get :settings, params: { id: @project.id }

    assert_response :success
    assert_select 'a#tab-reporter_dashboards', count: 0
  end
end

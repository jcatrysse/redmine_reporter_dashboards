# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

# Who opens Project settings through this plugin, in an open and in a closed project: exactly
# who sees its tab there. Until 2026-12-24 three permissions mapped core's `projects#settings`.
# Redmine asks per action whether a closed project allows it, so the two read permissions among
# them opened a Settings page without a tab for every role that may edit the project.
class ReporterDashboardsSettingsPageAccessTest < Redmine::IntegrationTest
  fixtures :projects, :users, :email_addresses, :roles, :members, :member_roles,
           :enabled_modules, :issues, :issue_statuses, :trackers, :projects_trackers,
           :enumerations

  SETTINGS = { controller: 'projects', action: 'settings' }.freeze

  def setup
    @project = Project.find(1)
    @project.enable_module!(:reporter_dashboards_reports)
  end

  # jsmith, with one role that holds these permissions and nothing else.
  def log_in_with(*permissions)
    role = Role.create!(name: 'Settings visitor', permissions: permissions)
    Member.find_by!(project_id: @project.id, user_id: 2).update!(role_ids: [role.id])
    log_user('jsmith', 'jsmith')
  end

  def assert_settings_with(*tabs)
    get '/projects/ecookbook/settings'
    assert_response :success
    assert_equal tabs, css_select('#content div.tabs a[id^="tab-"]').map { |a| a['id'].delete_prefix('tab-') }
    assert_select '#main-menu a.settings.selected'
  end

  def assert_no_settings
    get '/projects/ecookbook'
    assert_response :success
    assert_select '#main-menu a.settings', count: 0
    get '/projects/ecookbook/settings'
    assert_response :forbidden
  end

  def test_a_read_permission_opens_the_tab_in_an_open_and_a_closed_project
    log_in_with(:view_reporter_dashboards_reports)
    assert_settings_with 'reporter_dashboards'

    @project.close
    assert_settings_with 'reporter_dashboards'
  end

  # `mail_…` is no read permission: no tab in a closed project, and so no Settings either.
  def test_the_mail_permission_alone_opens_the_tab_in_an_open_project_only
    log_in_with(:mail_reporter_dashboards_reports)
    assert_settings_with 'reporter_dashboards'

    @project.close
    assert_no_settings
  end

  def test_a_project_editor_has_no_settings_in_a_closed_project
    log_in_with(:edit_project, :manage_members)
    get '/projects/ecookbook/settings'
    assert_response :success

    @project.close
    assert_no_settings
  end

  def test_the_reports_module_off_leaves_no_settings
    @project.disable_module!(:reporter_dashboards_reports)
    log_in_with(*RedmineReporterDashboards::SettingsTab::SECTIONS.map(&:last))

    assert_no_settings
  end

  # The page and the tab ask the same question for every set of permissions.
  def test_the_page_opens_exactly_where_the_tab_is_shown
    sections = RedmineReporterDashboards::SettingsTab::SECTIONS.map(&:last)
    role = Role.create!(name: 'Settings visitor')
    Member.find_by!(project_id: 1, user_id: 2).update!(role_ids: [role.id])

    [Project::STATUS_ACTIVE, Project::STATUS_CLOSED, Project::STATUS_ARCHIVED].each do |status|
      @project.update_column(:status, status)
      (0..sections.size).flat_map { |size| sections.combination(size).to_a }.each do |held|
        role.update!(permissions: held)
        project = Project.find(1)
        user = User.find(2)
        tab = RedmineReporterDashboards::SettingsTab.tabs(project, user).any?

        assert_equal tab, user.allowed_to?(SETTINGS, project), "status #{status}, holding #{held.inspect}"
      end
    end
  end

  def test_the_condition_of_the_caller_reaches_the_check_of_the_tab
    log_in_with(:view_reporter_dashboards_reports)

    assert User.find(2).allowed_to?(SETTINGS, @project) { true }
    assert_not User.find(2).allowed_to?(SETTINGS, @project) { false }
  end
end

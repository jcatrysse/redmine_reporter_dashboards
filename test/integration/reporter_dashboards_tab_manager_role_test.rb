# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

# UX-30, Jan's decision of 2026-12-17: `manage_reporter_project_tabs` alone no longer opens
# Project settings. The dashboard tabs are managed on the dashboard, where they are; a role that
# opens the settings tab through another permission keeps it.
#
# Through real routing and a real session, because the Settings menu item and the 403 on
# `projects#settings` are core's answers to the permission map, not this plugin's.
class ReporterDashboardsTabManagerRoleTest < Redmine::IntegrationTest
  fixtures :projects, :users, :email_addresses, :roles, :members, :member_roles,
           :enabled_modules, :issues, :issue_statuses, :trackers, :projects_trackers,
           :enumerations

  def setup
    @project = Project.find(1)
    [:reporter_project_dashboards, :reporter_dashboards_reports].each do |name|
      @project.enable_module!(name) unless @project.module_enabled?(name)
    end
    @role = Role.create!(name: 'Tab manager',
                         permissions: [:view_issues, :view_reporter_project_page,
                                       :manage_reporter_project_tabs])
    member = Member.find_by!(project_id: @project.id, user_id: 2) # jsmith
    member.role_ids = [@role.id]
    member.save!
    User.find(2).update_column(:language, 'en')
  end

  def test_the_tab_manager_alone_has_no_settings_and_manages_tabs_on_the_dashboard
    log_user('jsmith', 'jsmith')

    get '/projects/ecookbook/reporter'
    assert_response :success
    assert_select '#main-menu a.settings', count: 0
    assert_select '#reporter-tab-add'

    get '/projects/ecookbook/settings'
    assert_response :forbidden

    post '/projects/ecookbook/reporter/tabs', params: { reporter_project_tab: { title: 'Weekly' } }
    assert_response :redirect
    assert_equal 'Weekly', @project.reporter_project_tabs.order(:id).last.title
  end

  def test_a_role_with_a_section_permission_keeps_the_settings_tab
    @role.add_permission!(:view_reporter_dashboards_reports)
    log_user('jsmith', 'jsmith')

    get '/projects/ecookbook/settings'
    assert_response :success
    assert_select '#tab-reporter_dashboards'
  end
end

# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

# UX-07 / UX-08 — the report entries on issues, and the selection on the report page: who is
# offered an entry, and what a named issue list the reader may not use answers.
class ReporterDashboardsIssueReportsTest < Redmine::IntegrationTest
  fixtures :projects, :users, :roles, :members, :member_roles, :enabled_modules,
           :issues, :issue_statuses, :trackers, :enumerations, :projects_trackers,
           :email_addresses, :workflows

  Template = RedmineReporterDashboards::Template

  def setup
    @project = Project.find(1)
    @project.enable_module!(:reporter_dashboards_reports)
    @role = Role.find(1)
    grant(:view_issues, :view_reporter_dashboards_reports)
    @template = Template.create!(project: @project, author: User.find(2), name: 'Issue sheet',
                                 content: '<p>sheet</p>', source: 'issues',
                                 output: 'per_record', visibility: Template::VISIBILITY_PUBLIC)
    log_user('jsmith', 'jsmith')
  end

  # With redmine_view_issue_description installed, the issue page takes its permission too.
  def grant(*permissions)
    permissions << :view_issue_description if Redmine::AccessControl.permission(:view_issue_description)
    @role.permissions = permissions.map(&:to_s)
    @role.save!
  end

  def report_entry_selector
    "a[href^='/projects/#{@project.identifier}/reporter/templates/#{@template.id}?issue_ids=']"
  end

  # ------------------------------------------------------------------ the entries

  def test_the_issue_page_and_the_context_menu_offer_the_template
    get '/issues/1'
    assert_select "#sidebar #{report_entry_selector}", text: 'Issue sheet'

    get '/issues/context_menu', params: { ids: [1, 2] }
    assert_select "li.folder #{report_entry_selector}[href$='issue_ids=1%2C2']"
  end

  def test_no_entry_without_the_view_permission
    grant(:view_issues)

    get '/issues/1'
    assert_response :success
    assert_select report_entry_selector, count: 0

    get '/issues/context_menu', params: { ids: [1] }
    assert_select report_entry_selector, count: 0
  end

  def test_no_entry_where_the_reports_module_is_off
    @project.enabled_modules.where(name: 'reporter_dashboards_reports').destroy_all

    get '/issues/1'
    assert_select report_entry_selector, count: 0
  end

  # A report runs inside one project's permissions, so a selection across projects is
  # offered nothing rather than a link that refuses.
  def test_no_entry_for_a_selection_across_projects
    Project.find(3).enable_module!(:reporter_dashboards_reports)

    get '/issues/context_menu', params: { ids: [1, 5] }
    assert_response :success
    assert_select report_entry_selector, count: 0
  end

  def test_a_private_template_of_somebody_else_is_not_offered
    @template.update!(visibility: Template::VISIBILITY_PRIVATE, author_id: User.find(1).id)

    get '/issues/1'
    assert_select report_entry_selector, count: 0
  end

  def test_the_issue_list_sidebar_carries_no_entry
    get "/projects/#{@project.identifier}/issues"
    assert_response :success
    assert_select report_entry_selector, count: 0
  end

  # ------------------------------------------------------------------ the selection

  def test_the_named_issues_are_the_report
    get "/projects/#{@project.identifier}/reporter/templates/#{@template.id}",
        params: { issue_ids: '1,2' }

    assert_response :success
    assert_select '#content iframe', 2
    assert_select 'input#issue_ids[value=?]', '1,2'
    assert_select "a.icon-download[href*='issue_ids=1%2C2']"
  end

  # The mail rule: refused as a whole, counted and not listed, and the selection stays on
  # the page so the reader can correct it.
  def test_an_issue_outside_the_readers_scope_refuses_the_report
    get "/projects/#{@project.identifier}/reporter/templates/#{@template.id}",
        params: { issue_ids: '1,999999' }

    assert_response :unprocessable_entity
    assert_select '#reporter-report-diagnostic',
                  text: /not in this report .* so the report was not made/
    assert_select '#content iframe', 0
    assert_select 'form#reporter-report-selection input#issue_ids[value=?]', '1,999999'
  end

  def test_a_malformed_issue_id_refuses_the_report
    get "/projects/#{@project.identifier}/reporter/templates/#{@template.id}",
        params: { issue_ids: '#1' }

    assert_response :unprocessable_entity
    assert_select '#reporter-report-diagnostic', text: /without a # in front of it/
    assert_select '#content iframe', 0
  end

  def test_a_spent_time_report_refuses_an_issue_list_rather_than_reading_entry_ids
    grant(:view_issues, :view_time_entries, :view_reporter_dashboards_reports)
    @template.update!(source: 'time_entries')

    get "/projects/#{@project.identifier}/reporter/templates/#{@template.id}",
        params: { issue_ids: '1' }

    assert_response :unprocessable_entity
    assert_select '#reporter-report-diagnostic', text: /cannot be limited to a list of issues/
    assert_select 'input#issue_ids', 0
  end

  def test_the_pdf_refuses_the_same_way
    get "/projects/#{@project.identifier}/reporter/templates/#{@template.id}/document",
        params: { issue_ids: '999999' }

    assert_response :unprocessable_entity
    assert_not_equal 'application/pdf', response.media_type
  end
end

# frozen_string_literal: true

require File.expand_path('../system_test_case', __dir__)

# UX-07 / UX-08 — a report on the issues the reader chooses. A per-issue template is reached
# from an issue's own page and from the issue list's context menu, and its page offers a saved
# query and an issue list, kept in the download link.
class ReporterDashboardsIssueReportsSystemTest < ReporterDashboardsSystemTestCase
  def setup
    super
    @template = Template.create!(project: @project, author: @author, name: 'Issue sheet',
                                 content: '<p>sheet</p>', source: 'issues',
                                 output: 'per_record',
                                 visibility: Template::VISIBILITY_PUBLIC)
  end

  def test_a_per_issue_template_opens_from_the_issue_page_for_that_issue
    visit issue_path(Issue.find(1))

    within('#sidebar') { click_link 'Issue sheet' }

    assert_selector '#content h2', text: 'Issue sheet'
    assert_equal '1', find_field('issue_ids').value
    assert_selector '#content iframe', count: 1
    assert_no_selector '#reporter-report-diagnostic'
  end

  def test_the_context_menu_opens_the_template_for_the_selected_issues
    visit project_issues_path(@project)
    %w[1 2 3].each { |id| find("tr#issue-#{id} input[type=checkbox]").click }
    find('tr#issue-1 td.updated_on').right_click

    within('#context-menu') do
      find('a.submenu', text: 'Reports').hover
      find('a.reporter-issue-report', text: 'Issue sheet').click
    end

    assert_selector '#content h2', text: 'Issue sheet'
    assert_equal %w[1 2 3], find_field('issue_ids').value.split(',').sort
    assert_selector '#content iframe', count: 3
  end

  def test_a_saved_query_narrows_the_report_and_the_download_keeps_it
    query = IssueQuery.create!(project: @project, user: @author, name: 'Closed ones',
                               visibility: IssueQuery::VISIBILITY_PUBLIC,
                               filters: { 'status_id' => { operator: 'c', values: [''] } })
    # As the author, ambient too: a query's statement reads `User.current`, as in a request.
    User.current = @author
    expected = RedmineReporterDashboards::Reporting::ReportScope
               .build(template: @template, actor: @author, project: @project,
                      query_id: query.id).first.count
    User.current = nil
    assert_operator expected, :>, 1, 'precondition: the query keeps more than one issue'

    visit project_reporter_template_path(@project, @template)
    all_count = all('#content iframe').size
    select 'Closed ones', from: 'query_id'
    click_button 'Apply'

    assert_selector '#content iframe', count: expected
    assert_operator expected, :<, all_count
    assert_selector "a.icon-download[href*='query_id=#{query.id}']"
  end
end

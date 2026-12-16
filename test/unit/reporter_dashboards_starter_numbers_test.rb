# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

# UX-15 — the numbers a starter prints must be the numbers its titles promise. The chart
# starter titled a chart "Open issues by assignee" over an aggregation of every issue, closed
# ones included. This renders the starter's own aggregation line over fixture issues of
# which some are closed.
class ReporterDashboardsStarterNumbersTest < ActiveSupport::TestCase
  fixtures :projects, :users, :email_addresses, :roles, :members, :member_roles,
           :enabled_modules, :issues, :issue_statuses, :trackers, :projects_trackers,
           :enumerations

  Template = RedmineReporterDashboards::Template
  ReportRun = RedmineReporterDashboards::Reporting::ReportRun
  STARTER = File.expand_path('../../starters/chart-report.liquid', __dir__)

  def setup
    @project = Project.find(1)
    @project.enable_module!(:reporter_dashboards_reports)
    @admin = User.find_by!(login: 'admin')
    @scope = Issue.visible(@admin).where(project_id: @project.id)
  end

  def teardown
    User.current = nil
  end

  def render(body)
    template = Template.create!(project: @project, author: @admin, name: 'starter numbers',
                                content: body, source: 'issues', output: 'combined',
                                visibility: Template::VISIBILITY_PUBLIC)
    User.current = @admin
    outcome = ReportRun.new(template: template, actor: @admin, scope: @scope,
                            guard: RedmineReporterDashboards::Render::BatchGuard.new)
                       .call(pdf: false)
    assert_nil outcome.diagnostic, outcome.diagnostic&.message
    CGI.unescapeHTML(outcome.sections.first.body.strip)
  end

  def test_the_open_issues_by_assignee_chart_counts_open_issues_only
    body = File.read(STARTER, encoding: 'UTF-8')
    assert_includes body, 'title: "Open issues by assignee"'
    line = body.lines.find { |l| l.include?('assign_to: by_assignee') }
    assert line, 'the starter no longer aggregates by_assignee'

    open_count = @scope.open.count
    assert_operator open_count, :<, @scope.count, 'precondition: some issues are closed'

    assert_equal "[#{open_count}]", render("#{line}[{{ by_assignee.total }}]").strip
  end
end

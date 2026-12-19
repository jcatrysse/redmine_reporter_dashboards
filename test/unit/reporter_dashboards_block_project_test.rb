# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

# `block_project`, `query.project` and `project.new_issue_url`: where a template's "New issue"
# button may open Redmine's form.
#
# The case that asked for them: a global template in a My page block with a project chosen in
# the block's settings, built on a saved query stored in a project that has no trackers.
# `query.url` names the query's project, so a template that cut `/issues/new` out of it sent
# the reader to "No tracker is associated to this project". Project 1 (ecookbook) is the block's
# project; project 2 (onlinestore) holds the query and loses its trackers. jsmith is a Manager
# in project 1 and a Developer in project 2.
class ReporterDashboardsBlockProjectTest < ActiveSupport::TestCase
  fixtures :projects, :users, :email_addresses, :roles, :members, :member_roles, :enabled_modules,
           :issues, :issue_statuses, :trackers, :enumerations, :projects_trackers, :queries

  Template = RedmineReporterDashboards::Template
  Subject = RedmineReporterDashboards::WidgetReport

  BODY = 'B={{ block_project.identifier }}|{{ block_project.new_issue_url }};' \
         'Q={{ query.project.identifier }}|{{ query.project.new_issue_url }};U={{ query.url }}'

  def setup
    @block = Project.find(1)
    @stored = Project.find(2)
    [@block, @stored].each { |p| p.enable_module!(:reporter_dashboards_reports) }
    Role.find(1).add_permission!(:view_reporter_dashboards_reports)
    Role.find(2).add_permission!(:view_reporter_dashboards_reports)
    @stored.trackers = []
    @admin = User.find_by!(login: 'admin')
    @jsmith = User.find_by!(login: 'jsmith')
    @template = Template.create!(project: nil, author: @admin, name: 'New issue target',
                                 content: BODY, source: 'issues', output: 'combined',
                                 visibility: Template::VISIBILITY_PUBLIC)
    @query = IssueQuery.create!(project: @stored, name: 'Stored in a project without trackers',
                                user: @admin, visibility: IssueQuery::VISIBILITY_PUBLIC, filters: {})
  end

  def teardown
    User.current = nil
  end

  def my_page_body(actor, settings)
    User.current = actor
    widget = Subject.render_for_my_page(actor: actor, block: 'report_by_issues',
                                        settings: settings, logger: Rails.logger)
    widget.outcome.sections.first.body.to_s.strip
  end

  def test_the_block_project_is_offered_and_the_trackerless_query_project_is_not
    with_settings host_name: 'redmine.example.net', protocol: 'https' do
      [@admin, @jsmith].each do |actor|
        body = my_page_body(actor, { report_template_id: @template.id, project_id: @block.id.to_s,
                                     query_id: @query.id.to_s })

        assert_equal 'B=ecookbook|https://redmine.example.net/projects/ecookbook/issues/new;' \
                     'Q=onlinestore|;' \
                     "U=https://redmine.example.net/projects/onlinestore/issues?query_id=#{@query.id}",
                     body, actor.login
      end
    end
  end

  def test_without_a_chosen_project_the_block_project_is_empty
    body = my_page_body(@admin, { report_template_id: @template.id, query_id: @query.id.to_s })

    assert_match(/\AB=\|;Q=onlinestore\|;/, body)
  end

  def test_on_a_project_dashboard_the_block_project_is_the_dashboards
    User.current = @jsmith
    widget = Subject.render(project: @block, actor: @jsmith, block: 'report_by_issues',
                            settings: { report_template_id: @template.id })

    assert_match %r{\AB=ecookbook\|https?://[^|;]+/projects/ecookbook/issues/new;Q=\|;U=\z},
                 widget.outcome.sections.first.body.to_s.strip
  end

  # The query's project is offered once it has a tracker the reader may add issues with, and
  # not to a reader whose roles there may not add issues.
  def test_the_query_project_is_offered_once_it_has_a_tracker_the_reader_may_use
    @stored.trackers = [Tracker.find(1)]
    settings = { report_template_id: @template.id, query_id: @query.id.to_s }

    assert_match %r{;Q=onlinestore\|https?://[^|;]+/projects/onlinestore/issues/new;}, my_page_body(@jsmith, settings)

    Role.find(2).remove_permission!(:add_issues)
    assert_match(/;Q=onlinestore\|;/, my_page_body(User.find(@jsmith.id), settings))
  end

  # A tracker the reader's role may not add issues with is no tracker to them: core answers
  # that form with "no tracker is allowed".
  def test_a_tracker_the_role_may_not_use_does_not_count
    @stored.trackers = [Tracker.find(1)]
    role = Role.find(2)
    role.permissions_all_trackers = role.permissions_all_trackers.merge('add_issues' => '0')
    role.permissions_tracker_ids = role.permissions_tracker_ids.merge('add_issues' => ['2'])
    role.save!

    assert_match(/;Q=onlinestore\|;/, my_page_body(@jsmith, { report_template_id: @template.id,
                                                              query_id: @query.id.to_s }))
  end

  def test_a_global_query_has_no_project
    global = IssueQuery.create!(project: nil, name: 'Global', user: @admin,
                                visibility: IssueQuery::VISIBILITY_PUBLIC, filters: {})

    body = my_page_body(@admin, { report_template_id: @template.id, project_id: @block.id.to_s,
                                  query_id: global.id.to_s })

    assert_match(%r{\AB=ecookbook\|https?://[^|;]+/issues/new;Q=\|;U=https?://[^;/]+/issues\?query_id=#{global.id}\z},
                 body)
  end

  # Asked once per project and render, however many issues name that project.
  def test_new_issue_url_is_asked_once_per_project
    @template.update!(content: '{% for issue in issues %}{{ issue.project.new_issue_url }}{% endfor %}')
    issues_in_block = Issue.visible(@admin).where(project_id: @block.id).count
    assert_operator issues_in_block, :>, 2, 'precondition: several issues in one project'

    Issue.expects(:allowed_target_trackers).once.returns(Tracker.where(id: 1))
    my_page_body(@admin, { report_template_id: @template.id, project_id: @block.id.to_s })
  end
end

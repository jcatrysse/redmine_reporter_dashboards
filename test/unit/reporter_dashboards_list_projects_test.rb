# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

# Build AZ (Jan, 2026-12-21) — one project rule for every list of a report block, and one
# query picker on My page and on the project dashboard:
#
#   1. the list's query has a project   that project (subprojects as Redmine decides)
#   2. "For all projects"               the project chosen for the list
#   3. nothing chosen for the list      the block's project
#   4. no block project either          everything the viewer may see
#
# and a project dashboard, being shared, offers and resolves no private query.
#
# Fixture facts the examples rest on: project 2 is a SIBLING of project 1 (issue 4 is its
# only issue), project 3 is a CHILD of project 1 (issues 5, 13, 14), issue 1 is in
# project 1. Every example but the global-query guard fails on 5a7b97e: a query of
# project 2 on a block of project 1 counted 0 there, `ExtraLists` read no list project, and
# `block_queries` / `queries_for` / `grouped_queries` did not exist.
#
# No `private` section: a test method after one is silently not run (HANDOVER §1).
class ReporterDashboardsListProjectsTest < ActiveSupport::TestCase
  include Redmine::I18n

  fixtures :projects, :users, :email_addresses, :roles, :members, :member_roles,
           :enabled_modules, :issues, :issue_statuses, :trackers, :enumerations,
           :projects_trackers, :queries, :time_entries

  Template = RedmineReporterDashboards::Template
  ExtraLists = RedmineReporterDashboards::ExtraLists
  ReportScope = RedmineReporterDashboards::Reporting::ReportScope
  WidgetReport = RedmineReporterDashboards::WidgetReport
  BlockSettings = RedmineReporterDashboards::BlockSettings

  def setup
    set_language_if_valid 'en'
    @parent = Project.find(1)
    @sibling = Project.find(2)
    @child = Project.find(3)
    [@parent, @sibling, @child].each { |project| project.enable_module!(:reporter_dashboards_reports) }
    @admin = User.find_by!(login: 'admin')
    @jsmith = User.find_by!(login: 'jsmith')
    User.current = @admin
  end

  def teardown
    User.current = nil
  end

  def issue_query(name, ids: nil, project: nil, user: @admin, visibility: Query::VISIBILITY_PUBLIC)
    query = IssueQuery.new(name: name, project: project, user: user, visibility: visibility)
    query.filters = {}
    query.add_filter('status_id', '*', [''])
    query.add_filter('issue_id', '=', [ids.join(',')]) if ids
    query.role_ids = [Role.find(1).id] if visibility == Query::VISIBILITY_ROLES
    query.save!
    query
  end

  def template(content)
    Template.create!(project: nil, author: @admin, name: "AZ #{Template.count}", content: content,
                     source: 'issues', output: 'combined', visibility: Template::VISIBILITY_PUBLIC,
                     extra_lists: [{ 'name' => 'lessons', 'label' => 'Lessons' }])
  end

  def subtree(project)
    ([project.id] + project.descendants.where.not(status: Project::STATUS_ARCHIVED).ids).sort
  end

  def visible_count(project_ids)
    Issue.visible(@admin).where(project_id: project_ids).count
  end

  def slot(query, block_project:, list_project: nil, actor: @admin, shared: false)
    list = ExtraLists::List.new(name: 'lessons', label: 'Lessons')
    projects = list_project.nil? ? nil : { 'lessons' => list_project.to_s }
    ExtraLists.resolve([list], { 'lessons' => query.id.to_s }, actor,
                       project: block_project, projects: projects, shared: shared)['lessons']
  end

  # ------------------------------------------------------------------ ReportScope, rule 1

  def test_a_query_with_a_project_is_bound_to_that_project_not_to_the_blocks
    query = issue_query('Sibling', project: @sibling)

    with_settings(display_subprojects_issues: '1') do
      assert_equal subtree(@sibling), ReportScope.bound_project_ids(project: @parent, query: query).sort
      assert_equal subtree(@sibling), ReportScope.bound_project_ids(project: nil, query: query).sort
      assert_equal subtree(@parent), ReportScope.bound_project_ids(project: @child,
                                                                   query: issue_query('Parent', project: @parent)).sort
    end
    with_settings(display_subprojects_issues: '0') do
      assert_equal [@parent.id], ReportScope.bound_project_ids(project: @child,
                                                               query: issue_query('Parent 2', project: @parent))
    end
  end

  # THE FORMER SILENT ZERO: a query of project 2 on a block of project 1 counted 0 rows.
  def test_a_query_of_another_project_counts_its_own_rows
    query = issue_query('Sibling', project: @sibling)
    expected = visible_count(subtree(@sibling))
    assert_operator expected, :>, 0, 'precondition: project 2 has issues the admin can see'

    scope, resolved = ReportScope.build(template: template('x'), actor: @admin, project: @parent,
                                        query_id: query.id)

    assert_equal query, resolved
    assert_equal expected, scope.count
  end

  def test_a_parent_query_on_a_childs_block_counts_the_parents_subtree
    query = issue_query('Parent', project: @parent)

    with_settings(display_subprojects_issues: '1') do
      scope, = ReportScope.build(template: template('x'), actor: @admin, project: @child,
                                 query_id: query.id)

      assert_equal visible_count(subtree(@parent)), scope.count
      assert_includes scope.distinct.pluck(:project_id), @parent.id
    end
  end

  def test_a_global_query_is_still_bound_to_the_blocks_project
    query = issue_query('Global')

    with_settings(display_subprojects_issues: '1') do
      scope, = ReportScope.build(template: template('x'), actor: @admin, project: @child,
                                 query_id: query.id)

      assert_equal visible_count(subtree(@child)), scope.count
    end
  end

  def test_the_same_rule_holds_for_a_time_entry_query
    query = TimeEntryQuery.new(name: 'Child hours', project: @child, user: @admin,
                               visibility: Query::VISIBILITY_PUBLIC)
    query.filters = {}
    query.save!
    entries = Template.new(project: nil, author: @admin, name: 't', source: 'time_entries')
    expected = TimeEntry.visible(@admin).where(project_id: subtree(@child)).count
    assert_operator expected, :>, 0, 'precondition: project 3 has spent time'

    scope, = ReportScope.build(template: entries, actor: @admin, project: @sibling,
                               query_id: query.id)

    assert_equal expected, scope.count
  end

  # ------------------------------------------------------------------ the shared query set

  def test_a_shared_block_offers_and_resolves_no_private_query
    own = issue_query('Mine', user: @admin, visibility: Query::VISIBILITY_PRIVATE)
    roles = issue_query('Roles', project: @parent, visibility: Query::VISIBILITY_ROLES)
    public_elsewhere = issue_query('Sibling public', project: @sibling)

    shared = ReportScope.block_queries(IssueQuery, @admin, shared: true)
    personal = ReportScope.block_queries(IssueQuery, @admin, shared: false)

    assert_not_includes shared, own
    assert_includes shared, roles
    assert_includes shared, public_elsewhere
    assert_includes personal, own
    _, resolved = ReportScope.build(template: template('x'), actor: @admin, project: @parent,
                                    query_id: own.id, shared: true)
    assert_nil resolved, 'a private query must not resolve on a project dashboard'
  end

  # ------------------------------------------------------------------ ExtraLists, rules 1-4

  def test_a_global_list_query_uses_the_project_chosen_for_the_list
    query = issue_query('Global', ids: [1, 4])

    with_settings(display_subprojects_issues: '1') do
      resolved = slot(query, block_project: @parent, list_project: @sibling.id)

      assert_equal subtree(@sibling), resolved.project_ids.sort
      assert_equal [4], resolved.scope.pluck(:id)
    end
  end

  def test_a_list_query_with_a_project_ignores_the_list_and_block_projects
    query = issue_query('Sibling', ids: [4], project: @sibling)

    resolved = slot(query, block_project: @parent, list_project: @child.id)

    assert_equal subtree(@sibling), resolved.project_ids.sort
    assert_equal [4], resolved.scope.pluck(:id)
  end

  def test_a_list_with_no_project_of_its_own_follows_the_block
    query = issue_query('Global', ids: [1, 4])

    assert_equal [1], slot(query, block_project: @parent).scope.pluck(:id)
    assert_equal [1, 4], slot(query, block_project: nil).scope.order(:id).pluck(:id),
                 'no block project either: everything the viewer may see'
  end

  # FAILS CLOSED: the configurer chose a project this viewer may not use, so the list is not
  # configured for them rather than widened to the block's project or silently emptied.
  def test_a_list_project_the_viewer_may_not_use_leaves_the_list_unconfigured
    query = issue_query('Global', ids: [1, 4])
    @sibling.disable_module!(:reporter_dashboards_reports)

    assert_not slot(query, block_project: @parent, list_project: @sibling.id).configured?
    assert_not slot(query, block_project: @parent, list_project: 'abc').configured?
    assert slot(query, block_project: @parent, list_project: '').configured?
  end

  def test_a_shared_list_does_not_resolve_a_private_query
    query = issue_query('Mine', ids: [1], visibility: Query::VISIBILITY_PRIVATE)

    assert slot(query, block_project: @parent).configured?
    assert_not slot(query, block_project: @parent, shared: true).configured?
  end

  def test_chosen_projects_read_both_key_shapes
    lists = [ExtraLists::List.new(name: 'a', label: 'A'), ExtraLists::List.new(name: 'b', label: 'B')]

    assert_equal({ 'a' => 2, 'b' => '3' },
                 ExtraLists.chosen_projects(lists, { 'proj_id_a' => 2 }.merge(proj_id_b: '3')))
  end

  # The key fits `BlockSettings` for the longest valid name, and cannot collide with the My
  # page block's own `project_id` (a list may be named `id`).
  def test_the_list_project_key_fits_every_valid_list_name
    longest = "a#{'b' * 30}"
    assert_match ExtraLists::NAME_RE, longest

    key = ExtraLists.project_setting_key(longest)
    assert_operator key.length, :<=, BlockSettings::MAX_KEY_LENGTH
    assert_match BlockSettings::KEY_RE, key
    assert_not_equal 'project_id', ExtraLists.project_setting_key('id')
    assert_equal({ key => 7 }, BlockSettings.sanitize({ key => '7' }))
  end

  def test_block_settings_store_a_list_project_as_an_integer_or_drop_it
    assert_equal({ 'proj_id_lessons' => 2, 'proj_id_risks' => nil },
                 BlockSettings.sanitize({ 'proj_id_lessons' => '2', 'proj_id_risks' => '',
                                          'proj_id_ghost' => 'two' }))
  end

  # ------------------------------------------------------------------ WidgetReport

  def test_my_page_counts_the_querys_project_when_the_block_names_another
    report = template('ISSUES={{ issues.size }}')
    query = issue_query('Sibling', project: @sibling)

    widget = WidgetReport.render_for_my_page(
      actor: @admin, block: 'report_by_issues',
      settings: { report_template_id: report.id, project_id: @parent.id.to_s, query_id: query.id.to_s }
    )

    assert_equal @parent, widget.project, 'the block keeps its own project (New ticket uses it)'
    assert_equal subtree(@sibling), widget.project_ids.sort
    assert_equal "ISSUES=#{visible_count(subtree(@sibling))}", widget.outcome.sections.first.body.strip
  end

  def test_a_list_project_set_in_the_block_settings_reaches_the_render
    report = template('L={% for i in queries.lessons %}{{ i.id }},{% endfor %}')
    query = issue_query('Global', ids: [1, 4])
    settings = { 'report_template_id' => report.id, 'query_id_lessons' => query.id,
                 'proj_id_lessons' => @sibling.id }

    widget = WidgetReport.render(project: @parent, actor: @admin, block: 'report_by_issues',
                                 settings: settings)

    assert_equal 'L=4,', widget.outcome.sections.first.body.strip
    assert_empty widget.unset_lists
  end

  def test_a_private_query_resolves_on_my_page_and_not_on_a_project_dashboard
    report = template('ISSUES={{ issues.size }}')
    own = issue_query('Mine', ids: [1], visibility: Query::VISIBILITY_PRIVATE)
    settings = { report_template_id: report.id, query_id: own.id.to_s }

    assert_equal own, WidgetReport.render_for_my_page(actor: @admin, block: 'report_by_issues',
                                                      settings: settings).query
    assert_nil WidgetReport.render(project: @parent, actor: @admin, block: 'report_by_issues',
                                   settings: settings).query
  end

  def test_the_picker_offers_the_set_the_render_resolves
    own = issue_query('Mine', visibility: Query::VISIBILITY_PRIVATE)
    elsewhere = issue_query('Sibling', project: @sibling)

    dashboard = WidgetReport.queries_for(project: @parent, actor: @admin, source: 'issues')
    my_page = WidgetReport.queries_for(project: nil, actor: @admin, source: 'issues')

    assert_includes dashboard, elsewhere, 'a query of another project is offered on a dashboard'
    assert_not_includes dashboard, own
    assert_includes my_page, own
    assert_equal ReportScope.block_queries(IssueQuery, @admin, shared: true).ids.sort, dashboard.ids.sort
    assert_equal TimeEntryQuery, WidgetReport.queries_for(project: nil, actor: @admin,
                                                          source: 'time_entries').klass
  end

  # Rule 1 is what REDMINE's list of the query shows: its own subproject filter counts, not
  # only the setting (independent review of AZ).
  def test_a_querys_own_subproject_filter_decides_its_bound
    any = issue_query('Parent, any subproject', project: @parent)
    any.add_filter('subproject_id', '*', [''])
    any.save!
    none = issue_query('Parent only', project: @parent)
    none.add_filter('subproject_id', '!*', [''])
    none.save!

    with_settings(display_subprojects_issues: '0') do
      assert_equal subtree(@parent), ReportScope.bound_project_ids(project: nil, query: any).sort
    end
    with_settings(display_subprojects_issues: '1') do
      assert_equal [@parent.id], ReportScope.bound_project_ids(project: @child, query: none)
    end
  end

  # Requirement 6: the drill-through link of a query "For all projects" shows the rows its
  # figure counts, so it carries the list's bound as a project filter.
  def test_a_global_query_drills_through_with_its_bound
    global = issue_query('Global')
    drill = ReportScope.drill_query(global, [@child.id, @parent.id])

    assert_equal({ operator: '=', values: [@child.id.to_s, @parent.id.to_s] }, drill.filters['project_id'])
    assert_equal({ operator: '*', values: [''] }, drill.filters['status_id'])
    assert_nil global.reload.filters['project_id'], 'the saved query is never touched'
  end

  def test_a_query_that_needs_no_drill_bound_is_left_as_it_is
    global = issue_query('Global')
    with_project = issue_query('Parent', project: @parent)
    mine = issue_query('Mine')
    mine.add_filter('project_id', '=', ['mine'])
    outside = issue_query('Outside the bound')
    outside.add_filter('project_id', '=', [@sibling.id.to_s])

    assert_same global, ReportScope.drill_query(global, nil), 'no bound: nothing to carry'
    assert_same with_project, ReportScope.drill_query(with_project, [@parent.id])
    assert_same mine, ReportScope.drill_query(mine, [@parent.id]), '"mine" cannot be narrowed in a URL'
    assert_same outside, ReportScope.drill_query(outside, [@parent.id]), 'nothing in common: the figure is 0'
    assert_nil ReportScope.drill_query(nil, [@parent.id])
  end

  def test_a_query_naming_projects_drills_through_with_those_inside_the_bound
    own = issue_query('Own projects')
    own.add_filter('project_id', '=', [@sibling.id.to_s, @child.id.to_s])

    drill = ReportScope.drill_query(own, [@parent.id, @child.id])

    assert_equal({ operator: '=', values: [@child.id.to_s] }, drill.filters['project_id'])
  end

  def test_an_extra_list_drills_through_with_the_project_chosen_for_it
    query = issue_query('Global', ids: [1, 4])

    with_settings(display_subprojects_issues: '1') do
      drill = slot(query, block_project: @parent, list_project: @sibling.id).drill_query

      assert_equal subtree(@sibling).map(&:to_s), drill.filters['project_id'][:values].sort
    end
  end

  def test_the_drill_url_of_a_list_with_a_project_filters_on_that_project
    query = issue_query('Global', ids: [1, 4])
    report = template('{% sql_aggregate query_slot: lessons, group_by: status, drill: true, ' \
                      'assign_to: s %}{{ s.base_url }}')
    settings = { 'report_template_id' => report.id, 'query_id_lessons' => query.id,
                 'proj_id_lessons' => @sibling.id }

    with_settings(display_subprojects_issues: '1') do
      widget = WidgetReport.render(project: @parent, actor: @admin, block: 'report_by_issues',
                                   settings: settings)
      url = CGI.unescape(widget.outcome.sections.first.body.strip)

      assert_match %r{/issues\?}, url
      assert_includes url, 'f[]=project_id'
      assert_includes url, "v[project_id][]=#{@sibling.id}"
      assert_not_includes url, "v[project_id][]=#{@parent.id}"
    end
  end

  def test_the_main_list_of_a_global_query_drills_through_with_the_blocks_project
    query = issue_query('Global', ids: [1, 4])
    report = template('{% sql_aggregate group_by: status, drill: true, assign_to: s %}{{ s.base_url }}')

    with_settings(display_subprojects_issues: '1') do
      widget = WidgetReport.render(project: @child, actor: @admin, block: 'report_by_issues',
                                   settings: { 'report_template_id' => report.id, 'query_id' => query.id })
      url = CGI.unescape(widget.outcome.sections.first.body.strip)

      assert_includes url, "v[project_id][]=#{@child.id}"
      assert_not_includes url, "v[project_id][]=#{@parent.id}"
    end
  end

  def test_queries_are_grouped_for_all_projects_first_then_by_project_in_tree_order
    IssueQuery.delete_all
    child = issue_query('B child', project: @child)
    sibling = issue_query('A sibling', project: @sibling)
    parent = issue_query('Z parent', project: @parent)
    global_b = issue_query('B global')
    global_a = issue_query('A global')

    groups = WidgetReport.grouped_queries(IssueQuery.all)

    assert_equal [nil, @parent, @child, @sibling], groups.map(&:first)
    assert_equal [[global_a, global_b], [parent], [child], [sibling]], groups.map(&:last)
  end
end

# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

# Build A (2026-12-12) — `query` and `site`, the two drops a template builds links with.
#
# Asserted against Redmine's own query fixtures and Redmine's own visibility rules, rendered
# through Liquid (the template is the contract, not the Ruby method), and through ReportRun
# for the assignment. Users: `admin`, `jsmith` (Manager on project 1), `dlopper` (Developer on
# project 1). Query 1 is public on project 1 and filters on two issue custom fields; query 2 is
# dlopper's private query on project 1.
class ReporterDashboardsQueryDropTest < ActiveSupport::TestCase
  fixtures :projects, :users, :email_addresses, :roles, :members, :member_roles, :enabled_modules,
           :issues, :issue_statuses, :trackers, :enumerations, :projects_trackers,
           :queries, :custom_fields, :custom_fields_projects, :custom_fields_trackers

  Drops = RedmineReporterDashboards::Liquid::Drops
  RenderContext = RedmineReporterDashboards::Liquid::RenderContext
  Template = RedmineReporterDashboards::Template
  ReportRun = RedmineReporterDashboards::Reporting::ReportRun

  def setup
    @project = Project.find(1)
    @jsmith = User.find_by!(login: 'jsmith')
    @dlopper = User.find_by!(login: 'dlopper')
    @admin = User.find_by!(login: 'admin')
  end

  def context(actor, project: @project)
    RenderContext.new(actor: actor, project: project)
  end

  def render(source, assigns)
    ::Liquid::Template.parse(source).render!(assigns.transform_keys(&:to_s))
  end

  def drop(query_id, actor)
    Drops::QueryDrop.for(Query.find(query_id), context: context(actor))
  end

  # --- what it says ---

  def test_name_url_filters_and_sort_render_in_a_template
    with_settings host_name: 'redmine.example.net/rm', protocol: 'https' do
      query = drop(1, @jsmith)

      assert_equal 'Multiple custom fields query', render('{{ query.name }}', query: query)
      assert_equal 'https://redmine.example.net/rm/projects/ecookbook/issues?query_id=1',
                   render('{{ query.url }}', query: query)
      assert_equal 'cf_1 = MySQL;status_id o 1;cf_2 = 125;',
                   render('{% for f in query.filters %}{{ f.field }} {{ f.operator }} ' \
                          '{{ f.values | join: "," }};{% endfor %}', query: query)
    end
  end

  def test_sort_is_listed_field_and_direction
    query = Query.find(1)
    query.sort_criteria = [%w[priority desc], %w[id asc]]
    rendered = render('{% for s in query.sort %}{{ s.field }}:{{ s.direction }} {% endfor %}',
                      query: Drops::QueryDrop.for(query, context: context(@jsmith)))

    assert_equal 'priority:desc id:asc ', rendered
  end

  def test_a_time_entry_query_opens_the_spent_time_list
    with_settings host_name: 'redmine.example.net', protocol: 'https' do
      assert_equal 'https://redmine.example.net/projects/ecookbook/time_entries?query_id=10',
                   render('{{ query.url }}', query: drop(10, @admin))
    end
  end

  # A global query is opened inside the project the report is about, which is the list the
  # report's own scope is bounded to.
  def test_a_global_query_opens_in_the_report_project
    with_settings host_name: 'redmine.example.net', protocol: 'https' do
      query = Drops::QueryDrop.for(Query.find(4), context: context(@jsmith))
      assert_equal 'https://redmine.example.net/projects/ecookbook/issues?query_id=4',
                   render('{{ query.url }}', query: query)

      query = Drops::QueryDrop.for(Query.find(4), context: context(@jsmith, project: nil))
      assert_equal 'https://redmine.example.net/issues?query_id=4', render('{{ query.url }}', query: query)
    end
  end

  # --- what it hides (INV-1, INV-3) ---

  def test_no_drop_for_a_query_the_actor_may_not_see
    assert_nil drop(2, @jsmith), "jsmith may not see dlopper's private query"
    assert_not_nil drop(2, @dlopper)
    assert_nil Drops::QueryDrop.for(nil, context: context(@jsmith))
  end

  # The actor decides, never the ambient user: with `User.current` the query's owner, the
  # drop built for somebody else is still refused.
  def test_visibility_is_the_actors_not_the_ambient_users
    User.current = @dlopper
    assert_nil drop(2, @jsmith)
  ensure
    User.current = nil
  end

  def test_a_filter_on_a_custom_field_the_actor_cannot_see_is_left_out
    field = CustomField.find(2)
    field.update!(visible: false, role_ids: [Role.find(2).id]) # Developer only

    fields = ->(actor) { render('{% for f in query.filters %}{{ f.field }} {% endfor %}', query: drop(1, actor)) }

    assert_equal 'cf_1 status_id ', fields.call(@jsmith), 'jsmith is a Manager: cf_2 is hidden from him'
    assert_equal 'cf_1 status_id cf_2 ', fields.call(@dlopper), 'dlopper is a Developer: he may see it'
    assert_equal 'cf_1 status_id cf_2 ', fields.call(@admin)
  end

  def test_a_filter_on_a_custom_field_that_no_longer_exists_is_left_out
    query = Query.find(1)
    query.filters = query.filters.merge('cf_999' => { operator: '=', values: ['x'] })

    rendered = render('{% for f in query.filters %}{{ f.field }} {% endfor %}',
                      query: Drops::QueryDrop.for(query, context: context(@admin)))
    assert_not_includes rendered, 'cf_999'
  end

  def test_a_sort_on_a_hidden_custom_field_is_left_out
    CustomField.find(2).update!(visible: false, role_ids: [Role.find(2).id])
    query = Query.find(1)
    query.sort_criteria = [%w[cf_2 asc], %w[id desc]]

    rendered = render('{% for s in query.sort %}{{ s.field }} {% endfor %}',
                      query: Drops::QueryDrop.for(query, context: context(@jsmith)))
    assert_equal 'id ', rendered
  end

  # Review F-7: the redmine_issue_field_visibility branch. The plugin is not installed here, so
  # its two answers are stubbed: the rule is present, and it hides the assignee from jsmith
  # in project 1. The drop reads it through the render's Batch, as the issue drop does.
  def test_a_filter_or_sort_on_a_core_field_the_plugin_hides_is_left_out
    RedmineReporterDashboards::Liquid::Batch.stubs(:field_visibility_rule?).returns(true)
    RedmineReporterDashboards::Liquid::Batch.any_instance.stubs(:hidden_core_fields).returns(['assigned_to_id'])
    query = Query.find(1)
    query.filters = { 'status_id' => { operator: 'o', values: [''] },
                      'assigned_to_id' => { operator: '=', values: ['me'] },
                      'assigned_to.cf_4' => { operator: '=', values: ['x'] } }
    query.sort_criteria = [%w[assigned_to asc], %w[id desc]]
    drop = Drops::QueryDrop.for(query, context: context(@jsmith))

    assert_equal 'status_id ', render('{% for f in query.filters %}{{ f.field }} {% endfor %}', query: drop)
    assert_equal 'id ', render('{% for s in query.sort %}{{ s.field }} {% endfor %}', query: drop)

    admin = Drops::QueryDrop.for(query, context: context(@admin))
    assert_includes render('{% for f in query.filters %}{{ f.field }} {% endfor %}', query: admin), 'assigned_to_id'
  end

  # A global query with the plugin installed: there is no project to ask, so every hideable
  # field is left out for a non-administrator (fail closed).
  def test_a_global_query_hides_every_hideable_field_when_the_plugin_is_installed
    RedmineReporterDashboards::Liquid::Batch.stubs(:field_visibility_rule?).returns(true)
    query = Query.find(4)
    query.filters = { 'status_id' => { operator: 'o', values: [''] },
                      'due_date' => { operator: '>t+', values: ['2'] } }

    rendered = render('{% for f in query.filters %}{{ f.field }} {% endfor %}',
                      query: Drops::QueryDrop.for(query, context: context(@jsmith)))
    assert_equal 'status_id ', rendered
  end

  # Review F-10: a time-entry query names the issue's columns with an `issue.` prefix.
  def test_a_time_entry_sort_on_a_hidden_issue_field_is_left_out
    RedmineReporterDashboards::Liquid::Batch.stubs(:field_visibility_rule?).returns(true)
    RedmineReporterDashboards::Liquid::Batch.any_instance.stubs(:hidden_core_fields).returns(['category_id'])
    query = Query.find(10)
    query.sort_criteria = [%w[issue.category asc], %w[spent_on desc]]

    rendered = render('{% for s in query.sort %}{{ s.field }} {% endfor %}',
                      query: Drops::QueryDrop.for(query, context: context(@jsmith)))
    assert_equal 'spent_on ', rendered
  end

  # --- site ---

  def test_site_is_the_root_every_drop_url_starts_with
    # With redmine_view_issue_description installed, an issue has no address without its permission.
    if Redmine::AccessControl.permission(:view_issue_description)
      @jsmith.roles_for_project(@project).each { |role| role.add_permission!(:view_issue_description) }
    end
    with_settings host_name: 'redmine.example.net/rm', protocol: 'https', app_title: 'Synthetic Redmine' do
      site = Drops::SiteDrop.new(context: context(@jsmith))

      assert_equal 'https://redmine.example.net/rm', render('{{ site.url }}', site: site)
      assert_equal 'Synthetic Redmine', render('{{ site.name }}', site: site)
      issue_url = render('{{ issue.url }}', issue: Drops::IssueDrop.new(Issue.find(1), context: context(@jsmith)))
      assert issue_url.start_with?(render('{{ site.url }}/', site: site)), issue_url
    end
  end

  def test_site_needs_a_render_context
    assert_raises(ArgumentError) { Drops::SiteDrop.new(context: nil) }
  end

  # --- assigned by the render ---

  def test_a_report_on_a_saved_query_gets_query_and_site
    @project.enable_module!(:reporter_dashboards_reports)
    template = Template.create!(project: @project, author: @jsmith, name: 'links', source: 'issues',
                                output: 'combined', visibility: Template::VISIBILITY_PUBLIC,
                                content: '[{{ query.name }}|{{ site.url }}]')
    with_settings host_name: 'redmine.example.net', protocol: 'https' do
      run = lambda do |query|
        ReportRun.new(template: template, actor: @jsmith, query: query,
                      scope: Issue.visible(@jsmith).where(project_id: @project.id),
                      guard: RedmineReporterDashboards::Render::BatchGuard.new(max_documents: 5))
                 .call(pdf: false).sections.first.body
      end

      assert_includes run.call(Query.find(1)), '[Multiple custom fields query|https://redmine.example.net]'
      assert_includes run.call(nil), '[|https://redmine.example.net]'
      # A query the actor may not see, handed in anyway: the drop refuses it.
      assert_includes run.call(Query.find(2)), '[|https://redmine.example.net]'
    end
  end
end

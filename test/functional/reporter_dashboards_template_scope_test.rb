# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

# UX-04 — where a template lives: "For all projects" for an administrator, a project select on
# edit, and the move checked in the controller for the source and the target project.
class ReporterDashboardsTemplateScopeTest < ActionController::TestCase
  tests ReporterDashboards::TemplatesController

  fixtures :projects, :users, :roles, :members, :member_roles, :enabled_modules,
           :issues, :issue_statuses, :trackers, :enumerations, :projects_trackers

  Template = RedmineReporterDashboards::Template
  Schedule = RedmineReporterDashboards::Schedule

  def setup
    @project = Project.find(1)
    @target = Project.find(2)
    [@project, @target].each { |project| project.enable_module!(:reporter_dashboards_reports) }
    @jsmith = User.find_by!(login: 'jsmith')
    @role = Role.find(1)
    # jsmith is a Developer in project 2 already; the Manager role is what holds the grant.
    membership = Member.find_or_initialize_by(project_id: @target.id, user_id: @jsmith.id)
    membership.role_ids = (membership.role_ids | [@role.id])
    membership.save!
    grant(:view_reporter_dashboards_reports, :add_reporter_dashboards_templates,
          :edit_reporter_dashboards_templates)
    @request.session[:user_id] = @jsmith.id
  end

  def grant(*permissions)
    @role.permissions = ([:view_issues] + permissions).map(&:to_s)
    @role.save!
    User.current = nil
  end

  def as_admin
    @request.session[:user_id] = 1
  end

  def template(attributes = {})
    Template.create!({ project: @project, author: @jsmith, name: 'Scoped',
                       content: '<p>x</p>' }.merge(attributes))
  end

  def form(overrides = {})
    { name: 'Made here', content: '<p>x</p>', output: 'combined' }.merge(overrides)
  end

  # ------------------------------------------------------------------ for all projects

  def test_an_administrator_creates_a_global_template_from_a_project
    as_admin
    post :create, params: { project_id: @project.identifier, template: form, template_for_all: '1' }

    created = Template.find_by!(name: 'Made here')
    assert_nil created.project_id
    assert_redirected_to "/projects/#{@project.identifier}/reporter/templates/#{created.id}"
  end

  def test_a_new_template_stays_in_the_project_when_the_box_is_not_ticked
    as_admin
    post :create, params: { project_id: @project.identifier, template: form, template_for_all: '0' }

    assert_equal @project.id, Template.find_by!(name: 'Made here').project_id
  end

  def test_a_member_may_not_make_a_template_global
    assert_no_difference -> { Template.count } do
      post :create, params: { project_id: @project.identifier, template: form, template_for_all: '1' }
    end
    assert_response :forbidden
  end

  def test_a_member_may_not_make_an_existing_template_global
    record = template
    patch :update, params: { project_id: @project.identifier, id: record.id,
                             template: { name: 'Scoped' }, template_for_all: '1' }

    assert_response :forbidden
    assert_equal @project.id, record.reload.project_id
  end

  # Round 4, point 4: one select says where a template lives. It replaced a "For all
  # projects" box with a greyed project select under it; the rule is the same: only an
  # administrator is offered "For all projects".
  def test_for_all_projects_is_offered_to_an_administrator_only
    get :new, params: { project_id: @project.identifier }
    # A member creating in a project has nothing to choose: it is made here.
    assert_select 'select#template_project_id', count: 0
    assert_select 'input#template_for_all', count: 0

    as_admin
    get :new, params: { project_id: @project.identifier }
    # A new template in a project: here (selected) or for all projects, nothing else.
    assert_select 'select#template_project_id option', count: 2
    assert_select 'select#template_project_id option[value=all]', text: I18n.t(:field_is_for_all)
    assert_select 'select#template_project_id option[selected][value=?]', @project.id.to_s
    assert_select 'input#template_for_all', count: 0
  end

  def test_an_administrator_creates_a_global_template_with_the_select
    as_admin
    post :create, params: { project_id: @project.identifier, template: form(project_id: 'all') }

    assert_nil Template.find_by!(name: 'Made here').project_id
  end

  def test_the_select_on_a_global_template_says_for_all_projects_and_nothing_is_greyed
    as_admin
    record = template(project: nil)

    get :edit, params: { project_id: @project.identifier, id: record.id }

    assert_select 'select#template_project_id option[selected][value=all]'
    assert_select 'select#template_project_id[disabled]', count: 0
    assert_select 'input#template_for_all', count: 0
  end

  def test_an_administrator_moves_a_global_template_into_a_project_and_back
    as_admin
    record = template(project: nil)

    # As the form sends it: the select and `template_for_all=0` beside it.
    patch :update, params: { project_id: @project.identifier, id: record.id, template_for_all: '0',
                             template: { name: 'Scoped', project_id: @target.id } }
    assert_equal @target.id, record.reload.project_id

    patch :update, params: { project_id: @target.identifier, id: record.id, template_for_all: '0',
                             template: { name: 'Scoped', project_id: 'all' } }
    assert_nil record.reload.project_id
  end

  def test_a_member_may_not_choose_for_all_projects_with_the_select
    record = template
    patch :update, params: { project_id: @project.identifier, id: record.id,
                             template: { name: 'Scoped', project_id: 'all' } }

    assert_response :forbidden
    assert_equal @project.id, record.reload.project_id
  end

  # ------------------------------------------------------------------ moving

  def test_a_member_who_may_author_in_both_projects_moves_a_template
    record = template
    get :edit, params: { project_id: @project.identifier, id: record.id }
    assert_select 'select#template_project_id option[value=?]', @target.id.to_s

    patch :update, params: { project_id: @project.identifier, id: record.id,
                             template: { name: 'Scoped', project_id: @target.id } }

    assert_equal @target.id, record.reload.project_id
    assert_redirected_to "/projects/#{@target.identifier}/reporter/templates/#{record.id}"
  end

  def test_a_project_where_the_member_may_not_author_is_neither_offered_nor_accepted
    Member.where(project: @target, user_id: @jsmith.id).destroy_all
    record = template

    get :edit, params: { project_id: @project.identifier, id: record.id }
    assert_select 'select#template_project_id', count: 0

    patch :update, params: { project_id: @project.identifier, id: record.id,
                             template: { name: 'Scoped', project_id: @target.id } }
    assert_response :forbidden
    assert_equal @project.id, record.reload.project_id
  end

  def test_a_project_without_the_reports_module_is_refused
    @target.disable_module!(:reporter_dashboards_reports)
    record = template

    patch :update, params: { project_id: @project.identifier, id: record.id,
                             template: { name: 'Scoped', project_id: @target.id } }

    assert_response :forbidden
    assert_equal @project.id, record.reload.project_id
  end

  def test_a_move_that_would_strand_a_schedule_is_refused_on_the_form
    record = template
    Schedule.create!(project: @project, template_id: record.id, author_id: @jsmith.id,
                     repeat: 'weekly', start_date: Date.new(2026, 1, 1))

    patch :update, params: { project_id: @project.identifier, id: record.id,
                             template: { name: 'Renamed', project_id: @target.id } }

    assert_response :unprocessable_entity
    assert_select '#errorExplanation', text: /1 schedule\(s\), 0 share link\(s\) and 0 dashboard block\(s\)/
    assert_equal [@project.id, 'Scoped'], record.reload.then { |r| [r.project_id, r.name] }
  end

  def test_making_a_scheduled_template_global_strands_nothing
    record = template
    Schedule.create!(project: @project, template_id: record.id, author_id: @jsmith.id,
                     repeat: 'weekly', start_date: Date.new(2026, 1, 1))
    as_admin

    patch :update, params: { project_id: @project.identifier, id: record.id,
                             template: { name: 'Scoped' }, template_for_all: '1' }

    assert_nil record.reload.project_id
  end

  def test_an_edit_without_the_scope_fields_leaves_a_global_template_global
    record = template(project: nil, author: User.find(1))
    as_admin

    patch :update, params: { project_id: @project.identifier, id: record.id,
                             template: { name: 'Still global' } }

    assert_nil record.reload.project_id
    assert_equal 'Still global', record.name
  end

  def test_an_administrator_moves_a_global_template_into_a_project
    record = template(project: nil, author: User.find(1))
    as_admin

    patch :update, params: { project_id: @project.identifier, id: record.id,
                             template: { name: 'Scoped', project_id: @target.id },
                             template_for_all: '0' }

    assert_equal @target.id, record.reload.project_id
  end

  # The target's own rule for a wider visibility applies after a move: without
  # `manage_public_…` there, the template is private to its author.
  def test_a_public_template_moved_by_a_member_without_manage_public_becomes_private
    record = template(visibility: Template::VISIBILITY_PUBLIC)

    patch :update, params: { project_id: @project.identifier, id: record.id,
                             template: { name: 'Scoped', project_id: @target.id,
                                         visibility: Template::VISIBILITY_PUBLIC } }

    assert_equal [@target.id, Template::VISIBILITY_PRIVATE],
                 record.reload.then { |r| [r.project_id, r.visibility] }
  end
end

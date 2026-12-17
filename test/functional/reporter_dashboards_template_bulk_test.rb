# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

# UX-06 — check boxes, the right-click menu and the bulk edit form of a project's template list.
# Every row is checked before any is written; one row the user may not change refuses all.
class ReporterDashboardsTemplateBulkTest < ActionController::TestCase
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
    @dlopper = User.find_by!(login: 'dlopper')
    @role = Role.find(1)
    membership = Member.find_or_initialize_by(project_id: @target.id, user_id: @jsmith.id)
    membership.role_ids = (membership.role_ids | [@role.id])
    membership.save!
    grant(:view_reporter_dashboards_reports, :add_reporter_dashboards_templates,
          :edit_reporter_dashboards_templates, :manage_public_reporter_dashboards_templates)
    @one = Template.create!(project: @project, author: @jsmith, name: 'One', content: '<p>1</p>')
    @two = Template.create!(project: @project, author: @dlopper, name: 'Two', content: '<p>2</p>',
                            visibility: Template::VISIBILITY_PUBLIC)
    @request.session[:user_id] = @jsmith.id
  end

  def grant(*permissions)
    @role.permissions = ([:view_issues] + permissions).map(&:to_s)
    @role.save!
    User.current = nil
  end

  def ids
    [@one.id, @two.id]
  end

  def bulk(template = {}, extra = {})
    post :bulk_update, params: { project_id: @project.identifier, ids: ids, template: template }.merge(extra)
  end

  # ------------------------------------------------------------------ the list and the menu

  def test_the_list_has_a_box_per_editable_row_and_the_menu_url
    get :index, params: { project_id: @project.identifier }

    assert_select "form[data-cm-url='/projects/#{@project.identifier}/reporter/templates/context_menu']"
    assert_select 'tr.hascontextmenu input[name=?]', 'ids[]', count: 2
  end

  def test_a_reader_gets_no_boxes_and_no_menu
    grant(:view_reporter_dashboards_reports)

    get :index, params: { project_id: @project.identifier }
    assert_select 'input[name=?]', 'ids[]', count: 0
    assert_select 'tr.hascontextmenu', count: 0

    get :context_menu, params: { project_id: @project.identifier, ids: ids }
    assert_response :forbidden
  end

  def test_the_menu_offers_visibility_enabled_project_and_delete
    get :context_menu, params: { project_id: @project.identifier, ids: ids }

    assert_response :success
    assert_select 'a[data-method=post][href*=?]', 'template%5Bvisibility%5D=2'
    assert_select 'a[data-method=post][href*=?]', 'template%5Benabled%5D=0'
    assert_select 'a[data-method=post][href*=?]', "template%5Bproject_id%5D=#{@target.id}"
    assert_select 'a[data-method=delete].icon-del'
    # Only an administrator may make templates global.
    assert_select 'a[href*=?]', 'template_for_all', count: 0
  end

  def test_the_menu_offers_only_private_without_manage_public
    grant(:view_reporter_dashboards_reports, :edit_reporter_dashboards_templates)

    get :context_menu, params: { project_id: @project.identifier, ids: ids }

    assert_select 'a[href*=?]', 'template%5Bvisibility%5D=0'
    assert_select 'a[href*=?]', 'template%5Bvisibility%5D=2', count: 0
  end

  # ------------------------------------------------------------------ bulk update

  def test_two_templates_are_made_visible_to_any_users_at_once
    bulk(visibility: Template::VISIBILITY_PUBLIC)

    assert_redirected_to "/projects/#{@project.identifier}/reporter/templates"
    assert_equal [Template::VISIBILITY_PUBLIC] * 2, [@one, @two].map { |t| t.reload.visibility }
  end

  def test_the_bulk_edit_form_sets_roles_on_every_selected_template
    get :bulk_edit, params: { project_id: @project.identifier, ids: ids }
    assert_select 'form#reporter-template-bulk-form input[name=?][value=?]', 'template[role_ids][]', '1'

    bulk(visibility: Template::VISIBILITY_ROLES, role_ids: %w[1 2])

    assert_equal [[1, 2], [1, 2]], [@one, @two].map { |t| t.reload.role_ids.sort }
    assert_equal [Template::VISIBILITY_ROLES] * 2, [@one, @two].map(&:visibility)
  end

  def test_switching_templates_off_leaves_their_visibility_alone
    grant(:view_reporter_dashboards_reports, :edit_reporter_dashboards_templates)

    bulk(enabled: '0')

    assert_equal [false, false], [@one, @two].map { |t| t.reload.enabled }
    assert_equal Template::VISIBILITY_PUBLIC, @two.visibility
  end

  def test_an_enabled_value_outside_the_closed_set_is_refused
    bulk(enabled: 'yes')

    assert_response :forbidden
    assert @one.reload.enabled
  end

  def test_one_row_the_user_may_not_edit_refuses_the_whole_request
    grant(:view_reporter_dashboards_reports, :edit_own_reporter_dashboards_templates)

    bulk(enabled: '0')

    assert_response :forbidden
    assert_equal [true, true], [@one, @two].map { |t| t.reload.enabled }
  end

  def test_a_wider_visibility_without_manage_public_is_refused
    grant(:view_reporter_dashboards_reports, :edit_reporter_dashboards_templates)

    bulk(visibility: Template::VISIBILITY_PUBLIC, enabled: '0')

    assert_response :forbidden
    # Nothing of the request was written, the allowed half (enabled) included.
    assert_equal [true, true], [@one, @two].map { |t| t.reload.enabled }
    assert_equal Template::VISIBILITY_PRIVATE, @one.visibility
  end

  # Independent review — a template's name is anybody's text, and core renders a flash as
  # HTML, so the name of a template that could not move is escaped there.
  def test_a_name_in_the_failure_message_is_escaped
    @two.update!(name: '<img src=x onerror=alert(1)>')
    Schedule.create!(project: @project, template_id: @two.id, author_id: @jsmith.id,
                     repeat: 'weekly', start_date: Date.new(2026, 1, 1))

    bulk(project_id: @target.id)

    assert_includes flash[:error], '&lt;img src=x onerror=alert(1)&gt;'
    assert_not_includes flash[:error], '<img'
  end

  # Independent review — a dashboard block in the project a template leaves blocks the move.
  def test_a_dashboard_block_in_the_project_it_leaves_blocks_a_move
    ReporterProjectTab.create!(project: @project, title: 'Board', layout: [['report_by_issues']],
                               settings: { 'report_by_issues' => { 'report_template_id' => @one.id.to_s } })

    bulk(project_id: @target.id)

    assert_equal @project.id, @one.reload.project_id
    assert_match(/1 dashboard block\(s\)/, flash[:error])
  end

  def test_a_member_may_not_make_templates_global
    bulk({}, template_for_all: '1')

    assert_response :forbidden
    assert_equal [@project.id] * 2, [@one, @two].map { |t| t.reload.project_id }
  end

  def test_a_template_of_another_project_cannot_be_named
    elsewhere = Template.create!(project: @target, author: @jsmith, name: 'Elsewhere', content: 'x')

    post :bulk_update, params: { project_id: @project.identifier, ids: [@one.id, elsewhere.id],
                                 template: { enabled: '0' } }

    assert_response :not_found
    assert @one.reload.enabled
  end

  def test_a_move_moves_what_it_can_and_names_what_it_could_not
    Schedule.create!(project: @project, template_id: @two.id, author_id: @jsmith.id,
                     repeat: 'weekly', start_date: Date.new(2026, 1, 1))

    bulk(project_id: @target.id)

    assert_equal [@target.id, @project.id], [@one, @two].map { |t| t.reload.project_id }
    assert_match(/Failed to save 1 report template\(s\) on 2 selected: Two \(.*1 schedule\(s\)/,
                 flash[:error])
  end

  # ------------------------------------------------------------------ bulk delete

  def test_bulk_delete_removes_the_selection
    assert_difference -> { Template.count }, -2 do
      delete :bulk_destroy, params: { project_id: @project.identifier, ids: ids }
    end
  end

  def test_bulk_delete_refuses_a_selection_with_somebody_elses_template_for_edit_own
    grant(:view_reporter_dashboards_reports, :edit_own_reporter_dashboards_templates)

    assert_no_difference -> { Template.count } do
      delete :bulk_destroy, params: { project_id: @project.identifier, ids: ids }
    end
    assert_response :forbidden
  end
end

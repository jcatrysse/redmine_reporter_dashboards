# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

# UX-09 — the history of a template's body: every save of a new body is a version, the
# history lists them as core's wiki history does, a diff compares two, and a restore saves an
# old body as a new version. Readable by whoever may edit the template, and nobody else.
class ReporterDashboardsTemplateHistoryTest < ActionController::TestCase
  tests ReporterDashboards::TemplatesController

  fixtures :projects, :users, :roles, :members, :member_roles, :enabled_modules,
           :issues, :issue_statuses, :trackers, :enumerations, :projects_trackers

  Template = RedmineReporterDashboards::Template
  TemplateVersion = RedmineReporterDashboards::TemplateVersion

  def setup
    @project = Project.find(1)
    @project.enable_module!(:reporter_dashboards_reports)
    @jsmith = User.find_by!(login: 'jsmith')
    @dlopper = User.find_by!(login: 'dlopper')
    @role = Role.find(1)
    grant(:view_reporter_dashboards_reports, :add_reporter_dashboards_templates,
          :edit_reporter_dashboards_templates)
    @request.session[:user_id] = @jsmith.id
  end

  def grant(*permissions)
    @role.permissions = ([:view_issues] + permissions).map(&:to_s)
    @role.save!
    User.current = nil
  end

  def save_body(template, body)
    patch :update, params: { project_id: @project.identifier, id: template.id,
                             template: { name: template.name, content: body } }
    assert_response :redirect
  end

  def created_through_the_editor(body = '<p>one</p>')
    post :create, params: { project_id: @project.identifier,
                            template: { name: 'Versioned', content: body, output: 'combined' } }
    Template.find_by!(name: 'Versioned')
  end

  # ------------------------------------------------------------------ recording

  def test_every_save_of_a_new_body_is_a_version_and_a_save_without_one_is_not
    template = created_through_the_editor
    assert_equal ['<p>one</p>'], template.versions.map(&:content)

    save_body(template, '<p>two</p>')
    patch :update, params: { project_id: @project.identifier, id: template.id,
                             template: { name: 'Renamed only', content: '<p>two</p>' } }

    assert_equal ['<p>two</p>', '<p>one</p>'], template.reload.versions.map(&:content)
    assert_equal [@jsmith.id] * 2, template.versions.map(&:author_id)
  end

  # A template from before the history existed keeps its old body when first saved.
  def test_the_first_save_of_an_older_template_keeps_the_body_it_had
    template = Template.create!(project: @project, author: @jsmith, name: 'Old', content: '<p>old</p>')
    assert_empty template.versions

    save_body(template, '<p>new</p>')

    assert_equal ['<p>new</p>', '<p>old</p>'], template.reload.versions.map(&:content)
    assert_equal [@jsmith.id, nil], template.versions.map(&:author_id)
  end

  # A refused save writes no version either: one transaction.
  def test_a_rejected_save_records_no_version
    template = created_through_the_editor

    assert_no_difference -> { TemplateVersion.count } do
      patch :update, params: { project_id: @project.identifier, id: template.id,
                               template: { name: '', content: '<p>never saved</p>' } }
    end
    assert_response :unprocessable_entity
  end

  # ------------------------------------------------------------------ the pages

  def test_the_history_lists_the_versions_and_offers_a_diff
    template = created_through_the_editor
    save_body(template, '<p>two</p>')

    get :edit, params: { project_id: @project.identifier, id: template.id }
    assert_select "#content .contextual a.icon-history[href=?]",
                  "/projects/#{@project.identifier}/reporter/templates/#{template.id}/history"

    get :history, params: { project_id: @project.identifier, id: template.id }
    assert_response :success
    assert_select 'table.wiki-page-versions td.id', text: '2'
    assert_select 'table.wiki-page-versions td.id', text: '1'
    assert_select 'input[type=submit][value=?]', 'View differences'
    # The newest is the current body; only the older one can be restored.
    assert_select 'a[data-method=post]', text: 'Rollback to this version', count: 1
    assert_select 'title', text: /History/
  end

  def test_the_diff_marks_what_changed_and_escapes_the_body
    template = created_through_the_editor('<p>one</p> keep')
    save_body(template, '<script>x</script> keep')
    newer, older = template.reload.versions.to_a

    get :diff, params: { project_id: @project.identifier, id: template.id,
                         version: newer.id, version_from: older.id }

    assert_response :success
    assert_select 'pre.text-diff span.diff_in', text: '<script>x</script>'
    assert_select 'pre.text-diff span.diff_out', text: '<p>one</p>'
    assert_select 'pre.text-diff script', count: 0
  end

  # A browser posts CRLF; a body stored with LF differs only in its line ends, which the diff
  # must not mark (seen in the round-2 walk: every line marked after one added line).
  def test_line_ends_alone_are_not_a_difference
    template = created_through_the_editor("<p>one</p>\n  <p>two</p>")
    save_body(template, "<p>one</p>\r\n  <p>two</p>\r\n<p>three</p>")
    newer, older = template.reload.versions.to_a

    get :diff, params: { project_id: @project.identifier, id: template.id,
                         version: newer.id, version_from: older.id }

    assert_select 'pre.text-diff span.diff_in', count: 1, text: '<p>three</p>'
    assert_select 'pre.text-diff span.diff_out', count: 0
  end

  def test_a_version_of_another_template_is_not_found
    template = created_through_the_editor
    other = Template.create!(project: @project, author: @jsmith, name: 'Other', content: 'x')
    foreign = TemplateVersion.create!(template_id: other.id, content: 'secret')

    get :diff, params: { project_id: @project.identifier, id: template.id,
                         version: foreign.id, version_from: 'current' }
    assert_response :not_found

    post :restore, params: { project_id: @project.identifier, id: template.id, version: foreign.id }
    assert_response :not_found
    assert_equal '<p>one</p>', template.reload.content
  end

  # ------------------------------------------------------------------ restore

  def test_a_restore_saves_the_old_body_as_a_new_version_and_rewrites_none
    template = created_through_the_editor
    save_body(template, '<p>two</p>')
    first = template.reload.versions.last
    before = template.versions.map { |v| [v.id, v.content] }

    assert_difference -> { TemplateVersion.count }, 1 do
      post :restore, params: { project_id: @project.identifier, id: template.id, version: first.id }
    end

    assert_redirected_to "/projects/#{@project.identifier}/reporter/templates/#{template.id}/edit"
    assert_equal '<p>one</p>', template.reload.content
    assert_equal '<p>one</p>', template.versions.first.content
    assert_equal before, template.versions.to_a.drop(1).map { |v| [v.id, v.content] }
  end

  # ------------------------------------------------------------------ who

  def test_a_reader_may_not_see_the_history_or_restore
    template = created_through_the_editor
    grant(:view_reporter_dashboards_reports)

    get :history, params: { project_id: @project.identifier, id: template.id }
    assert_response :forbidden
    get :diff, params: { project_id: @project.identifier, id: template.id,
                         version: template.versions.first.id, version_from: 'current' }
    assert_response :forbidden
    post :restore, params: { project_id: @project.identifier, id: template.id,
                             version: template.versions.first.id }
    assert_response :forbidden
  end

  def test_edit_own_may_not_see_the_history_of_somebody_elses_template
    template = Template.create!(project: @project, author: @dlopper, name: 'Theirs', content: 'x',
                                visibility: Template::VISIBILITY_PUBLIC)
    grant(:view_reporter_dashboards_reports, :edit_own_reporter_dashboards_templates)

    get :history, params: { project_id: @project.identifier, id: template.id }

    assert_response :forbidden
  end
end

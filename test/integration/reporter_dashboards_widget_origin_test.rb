# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

# BUILD I — A WIDGET CONFIGURED THROUGH THIS PLUGIN IS NEVER REPOINTED BY THE REPORTER
# MIGRATION.
#
# End to end on both surfaces: the settings are saved the way a browser saves them (the
# project dashboard's PATCH, the my-page form's POST built from the rendered form), THEN the
# importer runs against a source whose template ids collide with ours. On the base commit the
# marker was written by the importer alone, so both widgets were repointed to the reporter
# copies of the same number.
#
# NOT TRANSACTIONAL, for the reason `ReporterDashboardsImportRunnerTest` gives: the stand-in
# `report_templates` is created and dropped here, and DDL commits on MySQL and MariaDB.
class ReporterDashboardsWidgetOriginTest < Redmine::IntegrationTest
  self.use_transactional_tests = false

  fixtures :projects, :users, :roles, :members, :member_roles, :enabled_modules,
           :issues, :issue_statuses, :trackers, :enumerations, :projects_trackers, :queries

  Template = RedmineReporterDashboards::Template
  Runner = RedmineReporterDashboards::Import::Runner
  BLOCK = 'report_by_issues'

  def setup
    @admin = User.find_by!(login: 'admin')
    @project = Project.find(1)
    @admin.update_column(:language, 'en')
    @project.enable_module!(:reporter_dashboards_reports)
    @project.enable_module!(:reporter_project_dashboards)
    Role.find(1).add_permission! :view_reporter_dashboards_reports
    connection.drop_table(:report_templates, if_exists: true)
    connection.create_table(:report_templates) do |t|
      t.string :type
      t.string :name
      t.integer :project_id
      t.text :content
    end
    User.current = nil
    log_user('admin', 'admin')
  end

  def teardown
    User.current = nil
    connection.drop_table(:report_templates, if_exists: true)
    UserPreference.where(user_id: @admin.id).delete_all
    connection.tables
              .select { |name| name.start_with?('reporter_dashboards_') || name == 'reporter_project_tabs' }
              .each { |name| connection.delete("DELETE FROM #{connection.quote_table_name(name)}") }
  end

  def test_a_project_widget_saved_through_the_dashboard_survives_a_colliding_migration
    own = native_template('Ours')
    tab = ReporterProjectTab.create!(project: @project, title: 'Overview', layout: [[BLOCK]])
    seed_source_with_id(own.id)

    patch "/projects/#{@project.identifier}/reporter", params: {
      tab: tab.id, settings: { BLOCK => { report_template_id: own.id } }
    }, xhr: true
    assert_response :success

    2.times { Runner.call(actor: @admin) }

    assert_equal own.id, tab.reload.block_settings(BLOCK)[:report_template_id]
  end

  def test_a_my_page_block_saved_through_the_plugin_form_survives_a_colliding_migration
    own = native_template('Ours')
    seed_source_with_id(own.id)
    pref = @admin.pref
    pref.my_page_layout = { 'top' => [BLOCK] }
    pref.save!

    get '/my/page'
    assert_response :success
    field = css_select("input[type=hidden][name='settings[#{BLOCK}][report_template_origin]']").first
    assert field, 'the my-page settings form must carry the origin marker'

    post '/my/page', params: {
      settings: { BLOCK => { report_template_id: own.id.to_s,
                             report_template_origin: field['value'] } }
    }, xhr: true
    assert_response :success

    2.times { Runner.call(actor: @admin) }

    stored = UserPreference.find_by!(user_id: @admin.id).my_page_settings(BLOCK)
    assert_equal own.id, stored[:report_template_id].to_i
    assert_equal 'rrd', stored[:report_template_origin]
  end

  private

  def connection
    ActiveRecord::Base.connection
  end

  def native_template(name)
    Template.create!(project: @project, author: @admin, name: name, content: '<p>ours</p>',
                     source: 'issues', output: 'combined',
                     visibility: Template::VISIBILITY_PUBLIC)
  end

  # A reporter template whose id EQUALS ours, so the old behaviour has something to repoint to.
  def seed_source_with_id(id)
    connection.insert(
      'INSERT INTO report_templates (id, type, name, project_id, content) VALUES (' \
      "#{connection.quote(id)}, #{connection.quote('IssueListReportTemplate')}, " \
      "#{connection.quote('Reporter')}, #{connection.quote(@project.id)}, " \
      "#{connection.quote('<p>theirs</p>')})"
    )
  end
end

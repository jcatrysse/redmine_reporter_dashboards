# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

# Trusted templates (Jan, 2026-12-18) on the other surfaces: a project dashboard block, a
# my-page block, Administration » Reports and the settings page. Share links, mail, schedules
# and PDF build no screen frame and are not touched; the share-link case is asserted here.
class ReporterDashboardsTrustedTemplatesTest < Redmine::IntegrationTest
  include Redmine::I18n

  fixtures :projects, :users, :email_addresses, :roles, :members, :member_roles,
           :enabled_modules, :issues, :issue_statuses, :trackers, :enumerations,
           :projects_trackers, :queries

  Template = RedmineReporterDashboards::Template
  Trust = RedmineReporterDashboards::Trust
  BLOCK = 'report_by_issues'

  def setup
    @project = Project.find(1)
    @project.enable_module!(:reporter_dashboards_reports)
    @project.enable_module!(:reporter_project_dashboards)
    Role.find(1).add_permission!(:view_issues, :view_reporter_project_page,
                                 :view_reporter_dashboards_reports)
    @admin = User.find(1)
    @jsmith = User.find(2)
    @template = Template.create!(project: @project, author: @admin, name: 'Trusted widget',
                                 content: '<p>ISSUES={{ issues.size }}</p>', source: 'issues',
                                 output: 'combined', visibility: Template::VISIBILITY_PUBLIC)
    @template.trust!(@admin)
    @settings = RedmineReporterDashboards.plugin_settings.merge(Trust::SETTING => '1')
    User.current = nil
  end

  def teardown
    User.current = nil
  end

  # The shield says its whole text in the tooltip and to a screen reader.
  def assert_shield(selector, text, count: 1)
    assert_select "#{selector} .reporter-trust-shield", count do
      assert_select '[title=?][aria-label=?]', text, text, count
    end
  end

  def trusted_text(template = @template)
    l(:text_reporter_trusted_template, name: @admin.name, date: format_date(template.reload.trusted_at))
  end

  def frame_in(selector)
    css_select("#{selector} iframe.reporter-report-frame").first
  end

  def test_a_project_dashboard_block_runs_a_trusted_template_trusted
    tab = ReporterProjectTab.create!(project: @project, title: 'Overview', layout: [[BLOCK]],
                                     settings: { BLOCK => { 'report_template_id' => @template.id } })
    log_user('jsmith', 'jsmith')
    with_settings(plugin_redmine_reporter_dashboards: @settings) do
      get "/projects/#{@project.identifier}/reporter", params: { tab: tab.id }
    end

    assert_response :success
    frame = frame_in("#reporter-block-#{BLOCK}")
    assert_equal Trust::SANDBOX, frame['sandbox']
    assert_shield "#reporter-block-#{BLOCK} h3", trusted_text
    assert_select "#reporter-block-#{BLOCK} h3 span.icon-ok[role=img][tabindex='0']:not([hidden]) use[href$='#icon--shield-check']"
    assert_select '.reporter-trusted-notice', 0
  end

  def test_a_my_page_block_runs_a_trusted_template_trusted
    pref = @jsmith.pref
    pref.my_page_layout = { 'left' => [BLOCK], 'right' => [] }
    pref.my_page_settings = { BLOCK => { report_template_id: @template.id } }
    pref.save!
    log_user('jsmith', 'jsmith')
    with_settings(plugin_redmine_reporter_dashboards: @settings) { get '/my/page' }

    assert_response :success
    assert_equal Trust::SANDBOX, frame_in("#block-#{BLOCK}")['sandbox']
    assert_shield "#block-#{BLOCK} h3", trusted_text
    assert_select '.reporter-trusted-notice', 0
  end

  # The bar with the button stays; the shield is there for the script to show after the run.
  def test_an_administrator_keeps_the_bar_and_gets_a_hidden_shield
    pref = @admin.pref
    pref.my_page_layout = { 'left' => [BLOCK], 'right' => [] }
    pref.my_page_settings = { BLOCK => { report_template_id: @template.id } }
    pref.save!
    log_user('admin', 'admin')
    with_settings(plugin_redmine_reporter_dashboards: @settings) { get '/my/page' }

    offer = l(:text_reporter_trusted_template_offer, name: @admin.name, date: format_date(@template.reload.trusted_at))
    assert_select "#block-#{BLOCK} .reporter-trusted-report p.warning.reporter-trusted-notice",
                  text: "#{offer} #{l(:button_reporter_trusted_run)}"
    assert_select '.reporter-trusted-notice button.reporter-trusted-run', 1
    assert_shield "#block-#{BLOCK} h3", trusted_text
    assert_select '.reporter-trust-shield[hidden]', 1
  end

  def test_the_my_page_block_is_untrusted_with_the_setting_off
    pref = @jsmith.pref
    pref.my_page_layout = { 'left' => [BLOCK], 'right' => [] }
    pref.my_page_settings = { BLOCK => { report_template_id: @template.id } }
    pref.save!
    log_user('jsmith', 'jsmith')
    get '/my/page'

    assert_equal RedmineReporterDashboards::ReportFrame::SANDBOX, frame_in("#block-#{BLOCK}")['sandbox']
    assert_select '.reporter-trusted-notice, .reporter-trust-shield', 0
  end

  # ------------------------------------------------------------------ Administration

  # For a reader who may trust the template the shield is the way to it; for one who may not,
  # it only says why.
  def test_a_project_dashboard_block_says_why_and_links_only_whoever_may_trust
    Role.find(1).add_permission!(Trust::PERMISSION)
    Role.find(2).add_permission!(:view_issues, :view_reporter_project_page, :view_reporter_dashboards_reports)
    tab = ReporterProjectTab.create!(project: @project, title: 'Overview', layout: [[BLOCK]],
                                     settings: { BLOCK => { 'report_template_id' => @template.id } })
    @template.update_column(:content, '<p>changed</p>')
    reason = l(:text_reporter_trust_not_running, reason: l(:text_reporter_trust_lapse_changed))
    heading = "#reporter-block-#{BLOCK} h3"

    log_user('jsmith', 'jsmith')
    with_settings(plugin_redmine_reporter_dashboards: @settings) do
      get "/projects/#{@project.identifier}/reporter", params: { tab: tab.id }
    end
    assert_shield heading, "#{reason} #{l(:label_reporter_trust_lapse_open)}"
    assert_select "#{heading} a.icon-error.reporter-trust-shield[href=?]",
                  "/projects/#{@project.identifier}/reporter/templates/#{@template.id}"

    reset!
    log_user('dlopper', 'foo')
    with_settings(plugin_redmine_reporter_dashboards: @settings) do
      get "/projects/#{@project.identifier}/reporter", params: { tab: tab.id }
    end
    assert_shield heading, reason
    assert_select "#{heading} span.icon-error.reporter-trust-shield[role=img][tabindex='0']", 1
    assert_select "#{heading} a.reporter-trust-shield", 0
  end

  def test_a_my_page_block_of_a_global_template_links_an_administrator_to_its_editor
    global = Template.create!(project: nil, author: @admin, name: 'Global widget',
                              content: '<p>ISSUES={{ issues.size }}</p>', source: 'issues',
                              output: 'combined', visibility: Template::VISIBILITY_PUBLIC)
    global.trust!(@admin)
    global.update_column(:content, '<p>changed</p>')
    pref = @admin.pref
    pref.my_page_layout = { 'left' => [BLOCK], 'right' => [] }
    pref.my_page_settings = { BLOCK => { report_template_id: global.id } }
    pref.save!
    log_user('admin', 'admin')
    with_settings(plugin_redmine_reporter_dashboards: @settings) { get '/my/page' }

    assert_response :success
    assert_select "#block-#{BLOCK} h3 a.reporter-trust-shield[href=?]",
                  "/admin/reporter_dashboards/templates/#{global.id}/edit"
  end

  def test_administration_lists_filters_and_revokes_trusted_templates
    other = Template.create!(project: @project, author: @admin, name: 'Plain', content: '<p>p</p>')
    log_user('admin', 'admin')
    with_settings(plugin_redmine_reporter_dashboards: @settings) do
      get '/admin/reporter_dashboards', params: { tab: 'templates' }
      assert_select "#reporter-admin-template-#{@template.id} td.reporter-template-trusted span.icon-ok.reporter-trust-shield"
      assert_select "#reporter-admin-template-#{other.id} td.reporter-template-trusted", text: ''

      get '/admin/reporter_dashboards', params: { tab: 'templates', trusted: 1 }
      assert_select "#reporter-admin-template-#{@template.id}"
      assert_select "#reporter-admin-template-#{other.id}", 0

      post "/admin/reporter_dashboards/templates/#{@template.id}/revoke_trust"
      assert_response :redirect
    end
    assert_not @template.reload.trust_stored?
    assert_equal 'revoked', @template.trust_events.first.action
  end

  # The Trusted cell (Jan, 2026-12-22): the shield of a report's heading and the date on one
  # line, who, when and which saved version in its tooltip and its accessible name; no link,
  # and Revoke trust is not in the row.
  def test_the_trusted_cell_of_a_trust_in_force_is_the_green_shield_and_the_date
    RedmineReporterDashboards::TemplateVersion.create!(template_id: @template.id, content: @template.content)
    travel_to(Time.utc(2026, 12, 20, 9, 52)) { @template.trust!(@admin) }
    @admin.pref.update!(time_zone: 'Etc/UTC')
    log_user('admin', 'admin')
    with_settings(plugin_redmine_reporter_dashboards: @settings, date_format: '%Y-%m-%d',
                  time_format: '%H:%M') do
      get '/admin/reporter_dashboards', params: { tab: 'templates' }
    end

    row = "#reporter-admin-template-#{@template.id}"
    assert_select "#{row} td.reporter-template-trusted", text: '2026-12-20'
    assert_shield "#{row} td.reporter-template-trusted", 'Trusted by Redmine Admin on 2026-12-20 09:52, version 1'
    assert_select "#{row} span.icon-ok.reporter-trust-shield svg use[href$='#icon--shield-check']", 1
    assert_select "#{row} td.reporter-template-trusted a", 0
    assert_select "#{row} a[href*='revoke_trust']", 0
    assert_select '#content .warning', 0
  end

  def test_the_trusted_cell_says_not_in_force_and_why_in_the_red_shield
    @template.update_column(:content, '<p>changed</p>')
    log_user('admin', 'admin')
    with_settings(plugin_redmine_reporter_dashboards: @settings) do
      get '/admin/reporter_dashboards', params: { tab: 'templates' }
    end

    cell = "#reporter-admin-template-#{@template.id} td.reporter-template-trusted"
    assert_select cell, text: 'Not in force'
    assert_shield cell, 'Not running as trusted: the template, its asset settings or this ' \
                        "Redmine's address changed after it was trusted."
    assert_select "#{cell} span.icon-error.reporter-trust-shield", 1
    assert_select '#content .warning', 0
  end

  def test_the_trusted_cell_names_a_truster_who_may_no_longer_trust
    Role.find(1).add_permission!(Trust::PERMISSION)
    @template.trust!(@jsmith)
    Role.find(1).remove_permission!(Trust::PERMISSION)
    log_user('admin', 'admin')
    with_settings(plugin_redmine_reporter_dashboards: @settings) do
      get '/admin/reporter_dashboards', params: { tab: 'templates' }
    end

    assert_shield "#reporter-admin-template-#{@template.id} td.reporter-template-trusted",
                  'Not running as trusted: John Smith, who trusted it, may no longer trust templates.'
  end

  # A save with changes removes the trust and keeps who gave it: still an interface, not in force.
  def test_the_trusted_cell_of_a_trust_removed_by_a_change_says_not_in_force
    @template.update!(content: '<p>saved with a change</p>')
    assert @template.reload.trust_recorded?, "who trusted it is kept"
    log_user('admin', 'admin')
    with_settings(plugin_redmine_reporter_dashboards: @settings) do
      get '/admin/reporter_dashboards', params: { tab: 'templates' }
    end

    cell = "#reporter-admin-template-#{@template.id} td.reporter-template-trusted"
    assert_select cell, text: 'Not in force'
    assert_select "#{cell} span.icon-error.reporter-trust-shield", 1
  end

  # Revoke trust moved from the row to its context menu: one template, with a recorded trust.
  def test_the_context_menu_offers_revoke_trust_for_one_trusted_template
    plain = Template.create!(project: @project, author: @admin, name: 'Plain', content: '<p>p</p>')
    revoke = "a.icon-cancel[data-method=post][href^='/admin/reporter_dashboards/templates/#{@template.id}/revoke_trust']"
    log_user('admin', 'admin')
    with_settings(plugin_redmine_reporter_dashboards: @settings) do
      get '/admin/reporter_dashboards/templates/context_menu', params: { ids: [@template.id] }
      assert_response :success
      assert_select revoke, text: l(:button_reporter_template_revoke_trust)

      get '/admin/reporter_dashboards/templates/context_menu', params: { ids: [plain.id] }
      assert_select 'a[href*=revoke_trust]', 0

      get '/admin/reporter_dashboards/templates/context_menu', params: { ids: [@template.id, plain.id] }
      assert_select 'a[href*=revoke_trust]', 0
    end

    get '/admin/reporter_dashboards/templates/context_menu', params: { ids: [@template.id] }
    assert_select 'a[href*=revoke_trust]', 0, 'not with the setting off'
  end

  def test_revoke_trust_from_the_context_menu_returns_to_the_list
    log_user('admin', 'admin')
    with_settings(plugin_redmine_reporter_dashboards: @settings) do
      get '/admin/reporter_dashboards/templates/context_menu',
          params: { ids: [@template.id], back_url: '/admin/reporter_dashboards?tab=templates' }
      post css_select('a[href*=revoke_trust]').first['href']
    end

    assert_redirected_to '/admin/reporter_dashboards?tab=templates'
    assert_not @template.reload.trust_recorded?
  end

  # Revoking is the administrator's: someone else gets neither the menu nor the action.
  def test_a_non_administrator_gets_no_revoke_trust
    Role.find(1).add_permission!(Trust::PERMISSION)
    log_user('jsmith', 'jsmith')
    with_settings(plugin_redmine_reporter_dashboards: @settings) do
      get '/admin/reporter_dashboards/templates/context_menu', params: { ids: [@template.id] }
      assert_response :forbidden
      post "/admin/reporter_dashboards/templates/#{@template.id}/revoke_trust"
      assert_response :forbidden
    end

    assert @template.reload.trust_recorded?
  end

  # A project's list has no Trusted column, and its menu no Revoke trust.
  def test_a_projects_template_list_menu_has_no_revoke_trust
    log_user('admin', 'admin')
    with_settings(plugin_redmine_reporter_dashboards: @settings) do
      get "/projects/#{@project.identifier}/reporter/templates/context_menu", params: { ids: [@template.id] }
    end

    assert_response :success
    assert_select 'a[href*=revoke_trust]', 0
  end

  # The list offers Revoke only: trusting needs the template in front of you, so a global
  # template is trusted from its editor, as saved, and a project template from its page.
  def test_administration_trusts_a_global_template_from_its_editor_only
    global = Template.create!(project: nil, author: @admin, name: 'Global', content: '<p>g</p>',
                              visibility: Template::VISIBILITY_PUBLIC)
    log_user('admin', 'admin')
    with_settings(plugin_redmine_reporter_dashboards: @settings) do
      get '/admin/reporter_dashboards', params: { tab: 'templates' }
      assert_select "#reporter-admin-template-#{global.id} a[href*='/trust']", 0

      get "/admin/reporter_dashboards/templates/#{global.id}/edit"
      link = css_select("#content .contextual a[href*='/templates/#{global.id}/trust']").first
      assert link
      post link['href']
      assert_redirected_to "/admin/reporter_dashboards/templates/#{global.id}/edit"
    end
    assert global.reload.trusted?
    assert_equal @admin.id, global.trusted_by_id
  end

  # The editor's form, sent back exactly as the browser would send it untouched, is no
  # change: blank fields the form posts as "" must not count as a change against nil.
  def test_saving_the_editor_untouched_keeps_the_trust
    @template.update_columns(page_header: nil, page_footer: nil, description: nil)
    log_user('admin', 'admin')
    with_settings(plugin_redmine_reporter_dashboards: @settings) do
      get "/projects/#{@project.identifier}/reporter/templates/#{@template.id}/edit"
      form = css_select('form#reporter-template-form').first
      patch form['action'], params: URI.encode_www_form(untouched_fields(form)),
                            headers: { 'CONTENT_TYPE' => 'application/x-www-form-urlencoded' }
      assert_response :redirect
    end
    assert @template.reload.trusted?, 'an untouched save is no change'
    assert_equal %w[trusted], @template.trust_events.map(&:action), 'and records nothing'
  end

  def test_administration_has_no_trust_column_with_the_setting_off
    log_user('admin', 'admin')
    get '/admin/reporter_dashboards', params: { tab: 'templates' }

    assert_select 'td.reporter-template-trusted', 0
    assert_select '#reporter-admin-trusted-filter', 0
  end

  def test_a_non_administrator_cannot_reach_the_admin_trust_actions
    @template.revoke_trust!(@admin)
    log_user('jsmith', 'jsmith')
    with_settings(plugin_redmine_reporter_dashboards: @settings) do
      post "/admin/reporter_dashboards/templates/#{@template.id}/trust"
    end

    assert_response :forbidden
    assert_not @template.reload.trust_stored?
  end

  # ------------------------------------------------------------------ the settings page

  def test_the_settings_page_offers_the_switch_and_warns_when_sudo_mode_is_off
    log_user('admin', 'admin')
    with_settings(plugin_redmine_reporter_dashboards: @settings) do
      get '/settings/plugin/redmine_reporter_dashboards'
    end

    assert_response :success
    assert_select 'input[type=checkbox][name=?][checked=checked]', 'settings[trusted_templates]'
    assert_select 'div.warning', text: l(:text_reporter_trusted_templates_warning)
    assert_select 'div.warning#reporter-trusted-sudo-mode', Redmine::SudoMode.enabled? ? 0 : 1
  end

  # Off, the same warning is the field's grey hint: the page's notice rule keeps a default
  # install free of yellow, and the administrator still reads it before switching it on.
  def test_the_settings_page_gives_the_warning_as_a_hint_while_the_switch_is_off
    log_user('admin', 'admin')
    with_settings(plugin_redmine_reporter_dashboards: @settings.merge('trusted_templates' => '0')) do
      get '/settings/plugin/redmine_reporter_dashboards'
    end

    assert_response :success
    assert_select 'input[type=checkbox][name=?]:not([checked])', 'settings[trusted_templates]'
    # inside the page: another plugin may put a notice of its own above it
    assert_select '#content .warning', count: 0
    assert_select 'p > em.info', text: /#{Regexp.escape(l(:text_reporter_trusted_templates_warning))}/
    assert_select 'em.info #reporter-trusted-sudo-mode', Redmine::SudoMode.enabled? ? 0 : 1
  end

  # ------------------------------------------------------------------ never without a reader

  # Share links, mail, schedules and PDF have no reader session: they serve stored bytes or
  # a PDF and build no screen frame. What keeps it so is that only the three screen surfaces
  # ask `Trust.frame_mode` or `Trust.lapse`, or draw the shields (`ReportFrame.trust_shields`,
  # which asks both); a fourth caller is the review moment this inventory forces.
  def test_only_the_three_screen_surfaces_ask_for_a_trusted_frame
    assert_equal %w[app/helpers/reporter_dashboards/templates_helper.rb
                    app/views/reporter_dashboards/widgets/_my_report.html.erb
                    lib/redmine_reporter_dashboards/report_frame.rb],
                 callers_of('Trust.frame_mode(', 'Trust.lapse(')
    assert_equal %w[app/views/reporter_dashboards/templates/show.html.erb
                    app/views/reporter_dashboards/widgets/_my_report.html.erb
                    app/views/reporter_project_pages/_report.html.erb],
                 callers_of('ReportFrame.trust_shields(')
  end

  private

  def callers_of(*calls)
    root = Redmine::Plugin.find(:redmine_reporter_dashboards).directory
    paths = Dir[File.join(root, '{app,lib}', '**', '*.{rb,erb}')].select do |path|
      File.read(path).match?(Regexp.union(calls))
    end
    paths.map { |path| path.delete_prefix("#{root}/") }.sort
  end

  # The name/value pairs a browser posts for this form when nothing in it was touched.
  def untouched_fields(form)
    form.css('input[name], textarea[name], select[name]').filter_map do |field|
      next if field['type'] == 'submit' || (%w[checkbox radio].include?(field['type']) && !field['checked'])

      [field['name'], untouched_value(field).to_s]
    end
  end

  def untouched_value(field)
    case field.name
    when 'select' then (field.at_css('option[selected]') || field.at_css('option'))&.[]('value')
    when 'textarea' then field.text.delete_prefix("\n")
    else field['value']
    end
  end
end

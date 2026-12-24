# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

# Build G — Administration -> Reports.
#
# What only a functional test can prove here: WHO reaches each action (admin, signed-in
# non-admin, anonymous), that every state change happens on the verb it is routed to and
# nowhere else, that the lists span projects and the filter narrows every one of them, that
# a global template is saved with no project whatever the request says, and that the
# number of statements a page costs does not grow with its rows.
#
# Synthetic data only: Redmine's own fixtures plus rows created here.
class ReporterDashboardsAdminOverviewControllerTest < ActionController::TestCase
  include Redmine::I18n

  tests ReporterDashboards::AdminOverviewController

  fixtures :projects, :users, :email_addresses, :roles, :members, :member_roles,
           :enabled_modules, :issues, :issue_statuses, :trackers, :enumerations,
           :projects_trackers

  Template = RedmineReporterDashboards::Template
  Schedule = RedmineReporterDashboards::Schedule
  ScheduleRecipient = RedmineReporterDashboards::ScheduleRecipient
  ShareLink = RedmineReporterDashboards::ShareLink
  MailSend = RedmineReporterDashboards::MailSend
  Document = RedmineReporterDashboards::Document

  PDF_BYTES = "%PDF-1.4\n#{'0' * 2_000}\n%%EOF"

  class FakeEngine
    def capabilities
      []
    end

    def id
      'fake'
    end

    def render(_request)
      RedmineReporterDashboards::Render::Success.new(bytes: PDF_BYTES, engine: 'fake',
                                                     engine_version: '1.0')
    end
  end

  def setup
    @admin = User.find(1)
    @jsmith = User.find(2)
    @dlopper = User.find(3)
    @ecookbook = Project.find(1)
    @onlinestore = Project.find(2)
    User.current = nil
    set_language_if_valid('en')
  end

  def teardown
    User.current = nil
  end

  # ------------------------------------------------------------------ helpers

  def as_admin
    @request.session[:user_id] = @admin.id
  end

  def as_non_admin
    @request.session[:user_id] = @jsmith.id
  end

  def template!(name, project: nil, author: @jsmith, **attrs)
    Template.create!({ project: project, author_id: author.id, name: name,
                       content: '<p>{{ project.name }}</p>', source: 'issues',
                       output: 'combined' }.merge(attrs))
  end

  def schedule!(template, project:, enabled: true, recipients: [])
    schedule = Schedule.create!(project: project, template: template, author_id: @jsmith.id,
                                repeat: 'weekly', start_date: Date.new(2026, 1, 5),
                                enabled: enabled)
    recipients.each { |user| ScheduleRecipient.create!(schedule: schedule, user: user) }
    schedule
  end

  def link!(template, project:, **attrs)
    document = Document.create!(template_id: template.id, project_id: project&.id,
                                expires_at: 60.days.from_now)
    link, = ShareLink.create_with_token!({ template: template, project: project,
                                          created_by: @jsmith,
                                          scope_kind: ShareLink::SCOPE_SNAPSHOT,
                                          rendered_document_id: document.id,
                                          expires_at: 30.days.from_now }.merge(attrs))
    link
  end

  def mail_send!(project:, name:, recipients: 2, external: 0)
    MailSend.create!(author_id: @jsmith.id, project_id: project.id, template_name: name,
                     status: MailSend::STATUS_SUCCESS, recipients_count: recipients,
                     external_count: external, created_at: Time.zone.parse('2026-12-01 09:00'))
  end

  # One of each kind of row in two projects, plus a global template.
  def seed_two_projects
    @global = template!('Global overview')
    @t1 = template!('Ecookbook weekly', project: @ecookbook)
    @t2 = template!('Onlinestore monthly', project: @onlinestore)
    @s1 = schedule!(@t1, project: @ecookbook, recipients: [@jsmith])
    @s2 = schedule!(@t2, project: @onlinestore, recipients: [@dlopper])
    @l1 = link!(@t1, project: @ecookbook, purpose: 'for the board')
    @l2 = link!(@t2, project: @onlinestore)
    @m1 = mail_send!(project: @ecookbook, name: 'Ecookbook sent')
    @m2 = mail_send!(project: @onlinestore, name: 'Onlinestore sent', external: 1)
  end

  def with_engine(&block)
    RedmineReporterDashboards::Render::Registry.isolated do
      RedmineReporterDashboards::Render::Registry.register(:fake, FakeEngine)
      block.call
    end
  end

  def template_form(overrides = {})
    { name: 'A global one', content: '<p>{{ project.name }}</p>', source: 'issues',
      output: 'combined', page_size: 'A4', orientation: 'portrait', margins: '',
      enabled: '1', visibility: Template::VISIBILITY_PUBLIC.to_s }.merge(overrides)
  end

  # Statements issued while the block runs, transaction bookkeeping and schema reads left out.
  def count_queries(&block)
    count = 0
    counter = lambda do |_name, _start, _finish, _id, payload|
      next if payload[:name] == 'SCHEMA' || payload[:cached]
      next if payload[:sql].match?(/\A\s*(BEGIN|COMMIT|ROLLBACK|SAVEPOINT|RELEASE)/i)

      count += 1
      (@sqls ||= []) << payload[:sql] if ENV['RRD_LOG_SQL']
    end
    ActiveSupport::Notifications.subscribed(counter, 'sql.active_record', &block)
    count
  end

  # ------------------------------------------------------------------ who

  def test_anonymous_is_sent_to_the_login_page
    get :index

    assert_response :redirect
    assert_match(/login/, response.redirect_url)
  end

  def test_anonymous_cannot_change_anything_either
    seed_two_projects
    patch :update_schedule, params: { id: @s1.id, schedule: { enabled: '0' } }

    assert_response :redirect
    assert_match(/login/, response.redirect_url)
    assert @s1.reload.enabled
  end

  # EVERY ACTION, one request each, as a signed-in non-admin: 403, and nothing moved.
  def test_a_signed_in_non_admin_is_refused_every_action_and_nothing_changes
    seed_two_projects
    as_non_admin
    requests = [
      [:get, :index, {}],
      [:get, :new_template, {}],
      [:post, :create_template, { template: template_form }],
      [:get, :edit_template, { id: @global.id }],
      [:patch, :update_template, { id: @global.id, template: { name: 'Renamed' } }],
      [:post, :preview_template, { template: template_form, preview_project_id: @ecookbook.id }],
      [:patch, :update_schedule, { id: @s1.id, schedule: { enabled: '0' } }],
      [:delete, :destroy_schedule, { id: @s1.id }],
      [:post, :revoke_share_link, { id: @l1.id }]
    ]

    assert_no_difference ['Template.count', 'Schedule.count'] do
      requests.each do |verb, action, params|
        send(verb, action, params: params)
        assert_response :forbidden, "#{verb.upcase} #{action} must be 403 for a non-admin"
      end
    end
    assert_equal 'Global overview', @global.reload.name
    assert @s1.reload.enabled
    assert_nil @l1.reload.revoked_at
  end

  def test_the_admin_menu_entry_is_there_with_a_core_icon
    item = Redmine::MenuManager.items(:admin_menu)
                               .detect { |i| i.name == :reporter_dashboards_admin_overview }

    assert item, 'Administration -> Reports is in the administration menu'
    assert_equal l(:label_reporter_admin_overview), item.caption
    # MenuItem anchors a namespaced controller with a leading slash.
    assert_equal 'reporter_dashboards/admin_overview', item.url[:controller].to_s.delete_prefix('/')
    assert_equal 'index', item.url[:action]
    return unless item.respond_to?(:icon)

    assert_equal 'summary', item.icon
    sprite = File.read(Rails.root.join('app/assets/images/icons.svg'))
    assert_includes sprite, %(id="icon--#{item.icon}")
  end

  # The classes of core's own entries: `a.icon` is what gives the icon the colour of a link.
  def test_the_admin_menu_entry_has_the_icon_classes_of_the_entries_of_core
    as_admin
    get :index

    assert_select '#admin-menu a.icon.icon-plugins svg', 1
    assert_select '#admin-menu a.icon.icon-summary.reporter-dashboards-admin-overview svg', 1
  end

  # ------------------------------------------------------------------ the four lists

  def test_the_admin_sees_all_four_lists_across_projects
    seed_two_projects
    as_admin
    get :index

    assert_response :success
    assert_select 'h2', text: l(:label_reporter_admin_overview)
    assert_select '#main-menu', 0, 'no project menu above an administration page'
    assert_select 'div.tabs li a', 4
    %w[templates schedules mail_sends share_links].each do |tab|
      assert_select "#tab-content-#{tab} table.list", 1
    end
    assert_select '#tab-content-templates tbody tr', 3
    assert_select "#reporter-admin-template-#{@global.id} td", text: l(:label_reporter_template_global)
    assert_select "#reporter-admin-template-#{@global.id} a[href=?]",
                  "/admin/reporter_dashboards/templates/#{@global.id}/edit"
    assert_select "#reporter-admin-template-#{@t1.id} a[href=?]",
                  "/projects/ecookbook/reporter/templates/#{@t1.id}"
    assert_select '#tab-content-schedules tbody tr', 2
    assert_select "#reporter-admin-schedule-#{@s2.id} a[href=?]",
                  "/projects/onlinestore/reporter/schedules/#{@s2.id}"
    assert_select '#tab-content-mail_sends tbody tr', 2
    assert_select "#reporter-admin-mail-send-#{@m2.id} td", text: "2 (1 #{l(:label_reporter_adhoc_mail_external)})"
    assert_select '#tab-content-share_links tbody tr', 2
  end

  def test_where_used_counts_blocks_schedules_and_live_links_only
    seed_two_projects
    link!(@t1, project: @ecookbook).revoke!
    ReporterProjectTab.create!(project: @ecookbook, title: 'Overview',
                               layout: [%w[report_by_issues], %w[news]],
                               settings: { 'report_by_issues' => { report_template_id: @t1.id },
                                           'news' => { report_template_id: @t1.id } })
    as_admin
    get :index

    cells = css_select("#reporter-admin-template-#{@t1.id} td").map { |td| td.text.strip }
    # name, project, visibility, author, updated, blocks, schedules, live links
    assert_equal %w[1 1 1], cells.last(3),
                 'one report block (the news block is not one), one schedule, and the ' \
                 'revoked link not counted'
  end

  # Review finding (build G): the used-up link and the block in ANOTHER project's dashboard
  # were counted. The widget would not resolve a project template on a different project's
  # tab, and a spent link is "Used up", not working.
  def test_where_used_skips_used_up_links_and_blocks_that_would_not_resolve
    seed_two_projects
    used_up = link!(@t1, project: @ecookbook, max_uses: 1)
    used_up.update_columns(use_count: 1)
    ReporterProjectTab.create!(project: @onlinestore, title: 'Elsewhere',
                               layout: [%w[report_by_issues]],
                               settings: { 'report_by_issues' => { report_template_id: @t1.id } })
    ReporterProjectTab.create!(project: @onlinestore, title: 'Global here',
                               layout: [%w[report_by_issues]],
                               settings: { 'report_by_issues' => { report_template_id: @global.id } })
    as_admin
    get :index

    t1 = css_select("#reporter-admin-template-#{@t1.id} td").map { |td| td.text.strip }
    assert_equal %w[0 1 1], t1.last(3), 'the cross-project block and the used-up link are not counted'
    global = css_select("#reporter-admin-template-#{@global.id} td").map { |td| td.text.strip }
    assert_equal '1', global[-3], 'a global template resolves on any project dashboard'
  end

  # Review finding (build G): a row whose project was deleted read "Global", and its name
  # linked to the global editor, which 404s for it.
  def test_rows_of_a_deleted_project_are_not_called_global
    seed_two_projects
    [@t2, @s2, @l2, @m2].each { |row| row.update_column(:project_id, 999_999) }
    as_admin
    get :index

    gone = "#{l(:field_project)} #999999"
    assert_select "#reporter-admin-template-#{@t2.id} td em", text: gone
    assert_select "#reporter-admin-template-#{@t2.id} a[href*='/admin/reporter_dashboards/templates']", 0
    assert_select "#reporter-admin-template-#{@t2.id} td.name", text: 'Onlinestore monthly'
    assert_select "#reporter-admin-schedule-#{@s2.id} td em", text: gone
    assert_select "#reporter-admin-share-link-#{@l2.id} td em", text: gone
    assert_select "#reporter-admin-mail-send-#{@m2.id} td em", text: gone
    assert_select "#reporter-admin-template-#{@global.id} td em", text: l(:label_reporter_template_global)
  end

  def test_each_list_has_its_own_empty_state
    as_admin
    get :index

    assert_response :success
    %w[templates schedules mail_sends share_links].each do |tab|
      assert_select "#tab-content-#{tab} p.nodata", text: l(:label_no_data)
      assert_select "#tab-content-#{tab} table.list", 0
    end
  end

  def test_the_project_filter_narrows_every_list
    seed_two_projects
    as_admin
    get :index, params: { project_id: @onlinestore.id }

    assert_response :success
    assert_select '#tab-content-templates tbody tr', 1
    assert_select "#reporter-admin-template-#{@t2.id}"
    assert_select '#tab-content-schedules tbody tr', 1
    assert_select "#reporter-admin-schedule-#{@s2.id}"
    assert_select '#tab-content-mail_sends tbody tr', 1
    assert_select "#reporter-admin-mail-send-#{@m2.id}"
    assert_select '#tab-content-share_links tbody tr', 1
    assert_select "#reporter-admin-share-link-#{@l2.id}"
  end

  def test_an_unknown_project_in_the_filter_is_a_404_not_every_row
    as_admin
    get :index, params: { project_id: 999_999 }

    assert_response :not_found
  end

  def test_each_list_pages_at_the_limit_and_one_past_it
    3.times { |i| template!("T#{i}", project: @ecookbook) }
    as_admin
    with_settings per_page_options: '2,25' do
      get :index, params: { per_page: 2 }
      assert_select '#tab-content-templates tbody tr', 2
      assert_select '#tab-content-templates ul.pages li.next a[href*=?]', 'templates_page=2'
      assert_select '#tab-content-templates ul.pages li.next a[href*=?]', 'tab=templates'

      get :index, params: { per_page: 2, templates_page: 2 }
      assert_select '#tab-content-templates tbody tr', 1
    end
  end

  def test_the_page_costs_the_same_number_of_statements_at_two_rows_and_at_six
    seed_two_projects
    as_admin
    get :index # warm the class-level caches before counting
    small = count_queries { get :index }

    2.times do |i|
      t = template!("More #{i}", project: @ecookbook)
      schedule!(t, project: @ecookbook, recipients: [@jsmith, @dlopper])
      link!(t, project: @ecookbook)
      mail_send!(project: @onlinestore, name: "More #{i}")
    end
    large = count_queries { get :index }

    assert_response :success
    assert_equal small, large, 'no statement per row (FR-48)'
  end

  # ------------------------------------------------------------------ schedules

  def test_pause_and_resume_flip_enabled_and_nothing_else
    seed_two_projects
    as_admin
    others = @s1.attributes.keys - %w[enabled updated_at]
    before = @s1.attributes.slice(*others)

    patch :update_schedule, params: { id: @s1.id, schedule: { enabled: '0' } }
    assert_redirected_to '/admin/reporter_dashboards?tab=schedules'
    refute @s1.reload.enabled
    assert_equal before, @s1.attributes.slice(*others)

    patch :update_schedule, params: { id: @s1.id, schedule: { enabled: '1' } }
    assert @s1.reload.enabled
  end

  def test_pausing_works_on_a_schedule_that_no_longer_validates
    seed_two_projects
    @s1.update_column(:repeat, 'fortnightly') # not in REPEATS
    refute @s1.reload.valid?, 'precondition: the stored row is invalid'
    as_admin

    patch :update_schedule, params: { id: @s1.id, schedule: { enabled: '0' } }
    refute @s1.reload.enabled
  end

  # Review finding (build G): a scalar `schedule=1` was a 500, and Rails' boolean cast read
  # any unknown string as true, so a garbage value resumed a paused schedule.
  def test_pause_accepts_only_a_closed_set_of_values
    seed_two_projects
    @s1.update_column(:enabled, false)
    as_admin

    patch :update_schedule, params: { id: @s1.id, schedule: '1' }
    assert_response :unprocessable_entity
    patch :update_schedule, params: { id: @s1.id, schedule: { enabled: 'yes please' } }
    assert_response :unprocessable_entity
    patch :update_schedule, params: { id: @s1.id }
    assert_response :unprocessable_entity
    refute @s1.reload.enabled, 'nothing was resumed'
  end

  def test_back_url_returns_to_the_same_tab_filter_and_page_and_never_off_site
    seed_two_projects
    as_admin
    back = "/admin/reporter_dashboards?project_id=#{@ecookbook.id}&schedules_page=2&tab=schedules"
    patch :update_schedule, params: { id: @s1.id, schedule: { enabled: '0' }, back_url: back }
    assert_redirected_to back

    patch :update_schedule, params: { id: @s1.id, schedule: { enabled: '1' },
                                      back_url: 'https://evil.example/' }
    assert_redirected_to '/admin/reporter_dashboards?tab=schedules'
  end

  def test_delete_removes_the_schedule_with_its_recipients
    seed_two_projects
    as_admin

    assert_difference -> { Schedule.count } => -1, -> { ScheduleRecipient.count } => -1 do
      delete :destroy_schedule, params: { id: @s1.id }
    end
    assert_nil Schedule.find_by(id: @s1.id)
    assert Schedule.exists?(@s2.id), 'only the one schedule'
  end

  def test_an_unknown_schedule_or_link_is_a_404
    as_admin
    patch :update_schedule, params: { id: 999_999, schedule: { enabled: '0' } }
    assert_response :not_found
    delete :destroy_schedule, params: { id: 999_999 }
    assert_response :not_found
    post :revoke_share_link, params: { id: 999_999 }
    assert_response :not_found
  end

  # ------------------------------------------------------------------ share links

  def test_revoke_revokes_and_leaves_the_same_trail_as_the_project_page
    seed_two_projects
    as_admin
    stamp = Time.zone.parse('2026-12-13 10:00:00')

    travel_to(stamp) { post :revoke_share_link, params: { id: @l2.id } }
    assert_redirected_to '/admin/reporter_dashboards?tab=share_links'
    assert_equal stamp.to_i, @l2.reload.revoked_at.to_i
    assert_equal :revoked, @l2.refusal
    assert_nil @l1.reload.revoked_at, 'only the one link'

    # The trail is `revoked_at`, stamped once: a second revoke must not move it.
    travel_to(stamp + 1.day) { post :revoke_share_link, params: { id: @l2.id } }
    assert_equal stamp.to_i, @l2.reload.revoked_at.to_i
  end

  def test_the_list_never_carries_a_token_or_its_digest
    seed_two_projects
    as_admin
    get :index

    refute_includes response.body, @l1.token_digest
    refute_includes response.body, '/reporter/s/'
  end

  # ------------------------------------------------------------------ global templates

  def test_a_global_template_is_created_with_no_project_whatever_the_request_says
    as_admin

    assert_difference -> { Template.count } => 1 do
      post :create_template, params: { template: template_form(project_id: @ecookbook.id,
                                                               author_id: @jsmith.id) }
    end
    created = Template.order(:id).last
    assert_redirected_to '/admin/reporter_dashboards?tab=templates'
    assert_nil created.project_id
    assert_equal @admin.id, created.author_id
    assert_equal Template::VISIBILITY_PUBLIC, created.visibility
  end

  def test_unticking_for_all_projects_creates_the_template_in_the_chosen_project
    as_admin
    @onlinestore.enable_module!(:reporter_dashboards_reports)

    post :create_template, params: { template: template_form(project_id: @onlinestore.id),
                                     template_for_all: '0' }

    assert_equal @onlinestore.id, Template.order(:id).last.project_id
  end

  # Round 4, point 4: one select, "For all projects" first and chosen for a new template here.
  def test_the_administration_form_offers_for_all_projects_and_the_project
    as_admin
    @onlinestore.enable_module!(:reporter_dashboards_reports)

    get :new_template

    assert_select 'select#template_project_id option[selected][value=all]'
    assert_select 'select#template_project_id option[value=?]', @onlinestore.id.to_s
  end

  # UX-34 — "New report template" is the page's contextual link, at the top right.
  def test_new_report_template_is_the_pages_contextual_link
    as_admin

    get :index, params: { tab: 'schedules' }

    assert_select '#content > .contextual a.icon-add[href=?]', '/admin/reporter_dashboards/templates/new'
  end

  # UX-06 — the boxes and the menu over every template, global and per project.
  def test_the_template_tab_has_a_box_per_row_and_the_menu_url
    template!('Global overview')
    as_admin

    get :index, params: { tab: 'templates' }

    assert_select "form[data-cm-url='/admin/reporter_dashboards/templates/context_menu']"
    assert_select 'tr.hascontextmenu input[name=?]', 'ids[]'
  end

  def test_an_administrator_makes_project_templates_global_in_bulk
    one = template!('One', project: @ecookbook)
    two = template!('Two', project: @ecookbook)
    as_admin

    get :templates_context_menu, params: { ids: [one.id, two.id] }
    assert_select 'a[data-method=post][href*=?]', 'template_for_all=1'

    post :templates_bulk_update, params: { ids: [one.id, two.id], template_for_all: '1' }

    assert_redirected_to '/admin/reporter_dashboards?tab=templates'
    assert_equal [nil, nil], [one.reload.project_id, two.reload.project_id]
  end

  def test_the_bulk_actions_are_for_administrators_only
    one = template!('One', project: @ecookbook)
    as_non_admin

    get :templates_context_menu, params: { ids: [one.id] }
    assert_response :forbidden
    post :templates_bulk_update, params: { ids: [one.id], template: { enabled: '0' } }
    assert_response :forbidden
    assert one.reload.enabled
  end

  # UX-09 — a global template's history, in Administration, as a project template has it.
  def test_a_global_template_has_its_history_and_a_restore_here
    global = template!('Global overview')
    old = RedmineReporterDashboards::TemplateVersion.create!(template_id: global.id,
                                                             content: '<p>older</p>')
    as_admin

    get :edit_template, params: { id: global.id }
    assert_select "a.icon-history[href=?]", "/admin/reporter_dashboards/templates/#{global.id}/history"

    get :template_history, params: { id: global.id }
    assert_response :success
    assert_select 'table.wiki-page-versions'

    post :template_restore, params: { id: global.id, version: old.id }
    assert_redirected_to "/admin/reporter_dashboards/templates/#{global.id}/edit"
    assert_equal '<p>older</p>', global.reload.content

    as_non_admin
    get :template_history, params: { id: global.id }
    assert_response :forbidden
  end

  def test_an_invalid_global_template_re_renders_the_editor
    as_admin

    assert_no_difference -> { Template.count } do
      post :create_template, params: { template: template_form(name: '') }
    end
    assert_response :unprocessable_entity
    assert_select '#reporter-template-form'
    assert_select '#errorExplanation'
  end

  def test_the_new_and_edit_pages_use_the_shared_editor_with_a_preview_project_picker
    global = template!('Global overview')
    as_admin

    get :new_template
    assert_response :success
    assert_select "form#reporter-template-form[action='/admin/reporter_dashboards/templates']"
    assert_select 'select#preview_project_id option', minimum: 2
    assert_select "input[formaction='/admin/reporter_dashboards/templates/preview']"
    assert_select "a[href='/admin/reporter_dashboards?tab=templates']", text: l(:button_cancel)

    get :edit_template, params: { id: global.id }
    assert_response :success
    assert_select "form#reporter-template-form[action='/admin/reporter_dashboards/templates/#{global.id}']"
    assert_select "input[formaction='/admin/reporter_dashboards/templates/#{global.id}/preview']"
  end

  def test_a_global_template_is_updated_and_stays_global
    global = template!('Global overview')
    as_admin

    patch :update_template, params: { id: global.id,
                                       template: template_form(name: 'Renamed', project_id: @ecookbook.id) }
    assert_redirected_to '/admin/reporter_dashboards?tab=templates'
    global.reload
    assert_equal 'Renamed', global.name
    assert_nil global.project_id
    assert_equal @jsmith.id, global.author_id, 'the author is not rewritten by an edit'
  end

  # NO SECOND EDIT FORM for a project template: its id is a 404 here, the same answer as
  # an id that does not exist.
  def test_a_project_template_cannot_be_edited_here
    project_template = template!('Ecookbook weekly', project: @ecookbook)
    as_admin

    get :edit_template, params: { id: project_template.id }
    assert_response :not_found
    patch :update_template, params: { id: project_template.id, template: { name: 'Hijacked' } }
    assert_response :not_found
    post :preview_template, params: { id: project_template.id, preview_project_id: @ecookbook.id }
    assert_response :not_found
    assert_equal 'Ecookbook weekly', project_template.reload.name
  end

  def test_the_preview_needs_a_project_and_says_so
    as_admin

    post :preview_template, params: { template: template_form }
    assert_response :unprocessable_entity
    # Worded as the PREVIEW's missing data source (UX-05), not as a project the template
    # lacks: a global template has none by design.
    assert_select '#errorExplanation', text: /#{Regexp.escape(l(:error_reporter_preview_project_missing))}/
    assert_select '#reporter-template-form'
  end

  def test_the_preview_renders_the_unsaved_body_over_the_chosen_project
    global = template!('Global overview')
    as_admin

    assert_no_difference -> { Template.count } do
      with_engine do
        patch :preview_template, params: { id: global.id, preview_project_id: @onlinestore.id,
                                           template: template_form(content: '<p>UNSAVED {{ project.name }}</p>') }
      end
    end
    assert_response :success
    assert_includes response.body, 'UNSAVED'
    assert_includes response.body, ERB::Util.html_escape(@onlinestore.name)
    assert_select '#main-menu', 0, 'no project menu above an administration page'
    assert_select "form#reporter-template-form[action='/admin/reporter_dashboards/templates/#{global.id}']"
    assert_select "select#preview_project_id option[selected][value='#{@onlinestore.id}']"
    assert_nil global.reload.project_id
    assert_equal '<p>{{ project.name }}</p>', global.content, 'a preview writes nothing'
  end

  # A REJECTED UPDATE WRITES NOTHING, THE ROLE LIST INCLUDED (Jan, 2026-12-14): the same
  # rule as the project editor, through the shared `save_with_visibility`.
  def test_a_rejected_global_update_leaves_the_role_list_as_it_was
    managers = Role.find(1)
    auditors = Role.create!(name: 'Auditors', permissions: [:view_issues])
    global = Template.new(project: nil, author_id: @jsmith.id, name: 'Global overview',
                          content: '<p>x</p>', source: 'issues', output: 'combined',
                          visibility: Template::VISIBILITY_ROLES)
    global.roles = [managers]
    global.save!
    as_admin
    change = { visibility: Template::VISIBILITY_ROLES, role_ids: [auditors.id.to_s] }

    patch :update_template, params: { id: global.id, template: change.merge(name: '') }

    assert_response :unprocessable_entity
    assert_equal [managers.id], global.reload.role_ids
    assert_equal 'Global overview', global.name

    patch :update_template, params: { id: global.id, template: change.merge(name: 'Renamed') }

    assert_redirected_to reporter_dashboards_admin_path(tab: 'templates')
    assert_equal [auditors.id], global.reload.role_ids
  end

  # A GUARD, NOT A REGRESSION TEST: on create nothing is written before the save, so this
  # passed before the fix too. It pins that a rejected create leaves no join row.
  def test_a_rejected_global_create_writes_no_role_rows
    as_admin
    joined = lambda do
      Template.connection.select_value(
        'SELECT COUNT(*) FROM reporter_dashboards_templates_roles'
      ).to_i
    end
    assert_no_difference [-> { Template.count }, joined] do
      post :create_template, params: { template: { name: '', content: '<p>x</p>',
                                                   source: 'issues', output: 'combined',
                                                   visibility: Template::VISIBILITY_ROLES,
                                                   role_ids: ['1'] } }
    end
    assert_response :unprocessable_entity
  end
end

# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

# A trusted template is an interface, not a report (Jan, 2026-12-19): no PDF export, no mail,
# no schedule and no share link of it, on the page and on the server, also for a schedule or
# a share link made before it was trusted. Removing the trust by hand makes it a report again.
class ReporterDashboardsTrustedInterfaceTest < Redmine::IntegrationTest
  include Redmine::I18n

  fixtures :projects, :users, :email_addresses, :roles, :members, :member_roles,
           :enabled_modules, :issues, :issue_statuses, :trackers, :enumerations,
           :projects_trackers

  Template = RedmineReporterDashboards::Template
  Schedule = RedmineReporterDashboards::Schedule
  ShareLink = RedmineReporterDashboards::ShareLink
  MailSend = RedmineReporterDashboards::MailSend
  BLOCK = 'report_by_issues'

  # Records what it is handed, so a test can prove the engine was never asked.
  class RecordingEngine
    class << self
      def bodies
        @bodies ||= []
      end

      attr_writer :bodies
    end

    def id
      :fake
    end

    def version
      '1.0'
    end

    def capabilities
      RedmineReporterDashboards::Render::Capabilities::ALL
    end

    def render(request)
      self.class.bodies << request.body
      RedmineReporterDashboards::Render::Success.new(
        bytes: "%PDF-1.4\n#{'0' * 2_000}\n%%EOF", engine: :fake, engine_version: '1.0',
        page_count: 1, duration_ms: 1
      )
    end
  end

  def setup
    @project = Project.find(1)
    @project.enable_module!(:reporter_dashboards_reports)
    @project.enable_module!(:reporter_project_dashboards)
    role = Role.find(1)
    role.permissions = [:view_issues, :view_reporter_dashboards_reports, :mail_reporter_dashboards_reports,
                        :share_reporter_dashboards_reports, :view_reporter_dashboards_schedules,
                        :manage_reporter_dashboards_schedules, :view_reporter_project_page]
    role.save!
    @admin = User.find(1)
    @jsmith = User.find(2) # Manager in project 1
    @template = Template.create!(project: @project, author: @jsmith, name: 'Board',
                                 content: '<p>ISSUES={{ issues.size }}</p>', source: 'issues',
                                 output: 'combined', visibility: Template::VISIBILITY_PUBLIC)
    RecordingEngine.bodies = []
    ActionMailer::Base.deliveries.clear
    @saved_settings = Setting.plugin_redmine_reporter_dashboards.dup
    trusted_templates(true)
    User.current = nil
  end

  def teardown
    Setting.plugin_redmine_reporter_dashboards = @saved_settings
    User.current = nil
  end

  # A template is an interface only while the setting is on, so every test but the ones about
  # the setting runs with it on.
  def trusted_templates(on)
    Setting.plugin_redmine_reporter_dashboards =
      RedmineReporterDashboards.plugin_settings.merge(RedmineReporterDashboards::Trust::SETTING => on ? '1' : '0')
  end

  def with_engine(&)
    RedmineReporterDashboards::Render::Registry.isolated do
      RedmineReporterDashboards::Render::Registry.register(:fake, RecordingEngine)
      yield
    end
  end

  def path(suffix = '')
    "/projects/#{@project.identifier}/reporter/templates/#{@template.id}#{suffix}"
  end

  def trust
    @template.trust!(@admin)
    @template.reload
  end

  def assert_refused_back_to_the_template
    assert_redirected_to path
    assert_equal l(:text_reporter_template_interface), flash[:error]
  end

  # ------------------------------------------------------------------ the template page

  def test_the_template_page_offers_no_pdf_mail_or_share_link_and_says_why
    trust
    log_user('jsmith', 'jsmith')
    get path

    assert_response :success
    assert_select '#reporter-template-interface', text: l(:text_reporter_template_interface)
    assert_select "a[href^='/projects/#{@project.identifier}/reporter/mail/new']", 0
    assert_select "a[href='#{path('/shares')}']", 0
    assert_select "a[href^='#{path('/document')}']", 0
  end

  def test_after_the_trust_is_removed_by_hand_it_is_a_report_again
    trust
    log_user('admin', 'admin')
    post path('/revoke_trust')
    assert_not @template.reload.interface?

    reset!
    log_user('jsmith', 'jsmith')
    get path
    assert_select '#reporter-template-interface', 0
    assert_select "a[href^='/projects/#{@project.identifier}/reporter/mail/new']"
    assert_select "a[href='#{path('/shares')}']"
    assert_select "a[href^='#{path('/document')}']"

    with_engine { get path('/document') }
    assert_response :success
    assert_equal 'application/pdf', response.media_type
  end

  def test_with_the_setting_off_the_trust_is_ignored_and_it_is_a_report
    trust
    trusted_templates(false)
    assert_not @template.reload.interface?
    log_user('jsmith', 'jsmith')
    get path
    assert_select '#reporter-template-interface', 0
    assert_select "a[href^='/projects/#{@project.identifier}/reporter/mail/new']"
    assert_select "a[href='#{path('/shares')}']"
    assert_select "a[href^='#{path('/document')}']"
    with_engine { get path('/document') }
    assert_equal 'application/pdf', response.media_type

    trusted_templates(true)
    assert @template.reload.interface?, 'the trust was kept, not deleted'
    get path
    assert_select '#reporter-template-interface', text: l(:text_reporter_template_interface)
    assert_select "a[href^='#{path('/document')}']", 0
  end

  def test_with_the_setting_off_a_schedule_of_a_trusted_template_is_accepted
    trust
    trusted_templates(false)
    log_user('jsmith', 'jsmith')
    get "/projects/#{@project.identifier}/reporter/schedules/new"
    assert_select "select[name='schedule[template_id]'] option[value='#{@template.id}']"
    post "/projects/#{@project.identifier}/reporter/schedules",
         params: { schedule: { template_id: @template.id, repeat: 'daily', start_date: '2026-01-01' } }
    schedule = Schedule.find_by!(template_id: @template.id)

    trusted_templates(true)
    get "/projects/#{@project.identifier}/reporter/schedules/#{schedule.id}"
    assert_select '#reporter-schedule-interface', text: l(:text_reporter_template_interface)
    assert_select "a[href$='/schedules/#{schedule.id}/test_send']", 0
  end

  # ------------------------------------------------------------------ crafted requests

  def test_the_pdf_is_refused_without_rendering_and_without_a_failure_document
    trust
    @template.update_columns(failure_document: true) if Template.failure_document_supported?
    log_user('jsmith', 'jsmith')
    with_engine { get path('/document') }

    assert_refused_back_to_the_template
    assert_empty RecordingEngine.bodies
  end

  def test_mail_is_refused_before_anything_is_sent
    trust
    log_user('jsmith', 'jsmith')
    get "/projects/#{@project.identifier}/reporter/mail/new", params: { template_id: @template.id }
    assert_refused_back_to_the_template

    with_engine do
      post "/projects/#{@project.identifier}/reporter/mail",
           params: { template_id: @template.id, recipient_user_ids: [@jsmith.id.to_s] }
    end
    assert_refused_back_to_the_template
    assert_equal 0, MailSend.count
    assert_empty ActionMailer::Base.deliveries
    assert_empty RecordingEngine.bodies
  end

  def test_a_new_share_link_is_refused_and_the_list_says_why
    trust
    log_user('jsmith', 'jsmith')
    get path('/shares/new')
    assert_refused_back_to_the_template

    with_engine { post path('/shares') }
    assert_refused_back_to_the_template
    assert_equal 0, ShareLink.count
    assert_empty RecordingEngine.bodies

    get path('/shares')
    assert_response :success
    assert_select '#reporter-share-links-interface', text: l(:text_reporter_template_interface)
    assert_select "a[href='#{path('/shares/new')}']", 0
  end

  # A link made while it was a report stops serving its stored copy once the template is
  # trusted, spends no use, and serves again after the trust is removed by hand.
  def test_an_existing_share_link_stops_serving_once_the_template_is_trusted
    result = with_engine do
      RedmineReporterDashboards::Reporting::Snapshot.capture(
        template: @template, render_as: @jsmith, project: @project, created_by: @jsmith,
        expires_at: 90.days.from_now
      )
    end
    assert result.ok?, result.message
    link, token = ShareLink.create_with_token!(
      template: @template, project: @project, created_by: @jsmith,
      scope_kind: ShareLink::SCOPE_SNAPSHOT, rendered_document_id: result.document.id,
      render_as_user_id: @jsmith.id, public_link: true, expires_at: 30.days.from_now
    )
    trust

    get "/reporter/s/#{token}"
    assert_response :see_other
    follow_redirect!
    assert_response :unprocessable_entity
    assert_select '#errorExplanation', text: l(:text_reporter_share_interface)
    assert_equal 0, link.reload.use_count

    @template.revoke_trust!(@admin)
    get "/reporter/s/#{token}"
    assert_response :see_other
    follow_redirect!
    assert_response :success
    assert_equal 'application/pdf', response.media_type
  end

  # ------------------------------------------------------------------ the dashboard block

  def test_the_dashboard_block_offers_no_pdf_and_the_export_is_refused
    trust
    tab = ReporterProjectTab.create!(project: @project, title: 'Overview', layout: [[BLOCK]],
                                     settings: { BLOCK => { 'report_template_id' => @template.id } })
    log_user('jsmith', 'jsmith')
    get "/projects/#{@project.identifier}/reporter", params: { tab: tab.id }
    assert_response :success
    assert_select "#reporter-block-#{BLOCK}"
    assert_select "#reporter-block-#{BLOCK} a.reporter-report-pdf", 0

    with_engine do
      get "/projects/#{@project.identifier}/reporter/report_pdf", params: { tab: tab.id, block: BLOCK }
    end
    assert_response :unprocessable_entity
    assert_includes response.body, ERB::Util.html_escape(l(:text_reporter_template_interface))
    assert_empty RecordingEngine.bodies
  end

  # ------------------------------------------------------------------ schedules

  def test_a_trusted_template_is_not_offered_for_a_new_schedule_nor_accepted
    report = Template.create!(project: @project, author: @jsmith, name: 'Weekly',
                              content: '<p>x</p>', visibility: Template::VISIBILITY_PUBLIC)
    trust
    log_user('jsmith', 'jsmith')
    get "/projects/#{@project.identifier}/reporter/schedules/new"
    assert_response :success
    assert_select "select[name='schedule[template_id]'] option[value='#{report.id}']"
    assert_select "select[name='schedule[template_id]'] option[value='#{@template.id}']", 0

    post "/projects/#{@project.identifier}/reporter/schedules",
         params: { schedule: { template_id: @template.id, repeat: 'daily', start_date: '2026-01-01' } }
    assert_response :unprocessable_entity
    assert_includes response.body, ERB::Util.html_escape(l(:text_reporter_template_interface))
    assert_equal 0, Schedule.count
  end

  def test_an_existing_schedule_of_a_trusted_template_is_marked_and_offers_no_test_send
    schedule = Schedule.create!(project: @project, template_id: @template.id,
                                author_id: @jsmith.id, repeat: 'daily',
                                start_date: Date.new(2026, 1, 1))
    trust
    log_user('jsmith', 'jsmith')

    get "/projects/#{@project.identifier}/reporter/schedules"
    assert_response :success
    assert_select 'table.list span.badge', text: l(:label_reporter_template_interface)

    get "/projects/#{@project.identifier}/reporter/schedules/#{schedule.id}"
    assert_response :success
    assert_select '#reporter-schedule-interface', text: l(:text_reporter_template_interface)
    assert_select "a[href$='/schedules/#{schedule.id}/test_send']", 0

    get "/projects/#{@project.identifier}/reporter/schedules/#{schedule.id}/edit"
    assert_response :success
    assert_select "select[name='schedule[template_id]'] option[value='#{@template.id}'][selected]"
  end
end

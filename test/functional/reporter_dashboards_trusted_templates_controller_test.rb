# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

# Trusted templates (Jan, 2026-12-18), on the project's template pages: who may trust and
# revoke, the frame a reader gets, and "Stays trusted" in the editor.
class ReporterDashboardsTrustedTemplatesControllerTest < ActionController::TestCase
  tests ReporterDashboards::TemplatesController

  include Redmine::I18n

  fixtures :projects, :users, :email_addresses, :roles, :members, :member_roles,
           :enabled_modules, :issues, :issue_statuses, :trackers, :enumerations,
           :projects_trackers

  Template = RedmineReporterDashboards::Template
  Trust = RedmineReporterDashboards::Trust
  UNTRUSTED = RedmineReporterDashboards::ReportFrame::SANDBOX

  def setup
    @project = Project.find(1)
    @project.enable_module!(:reporter_dashboards_reports)
    @admin = User.find(1)
    @manager = User.find(2)   # role 1 (Manager) in project 1
    @developer = User.find(3) # role 2 (Developer) in project 1
    Role.find(1).update!(permissions: [:view_issues, :view_reporter_dashboards_reports,
                                       :edit_reporter_dashboards_templates,
                                       :add_reporter_dashboards_templates,
                                       :manage_public_reporter_dashboards_templates])
    Role.find(2).update!(permissions: [:view_issues, :view_reporter_dashboards_reports])
    @template = Template.create!(project: @project, author: @manager, name: 'Report',
                                 content: '<p id="body">hello</p>',
                                 visibility: Template::VISIBILITY_PUBLIC)
  end

  def login_as(user)
    @request.session[:user_id] = user.id
    User.current = nil
  end

  def with_trust(&)
    settings = RedmineReporterDashboards.plugin_settings.merge(Trust::SETTING => '1')
    with_settings(plugin_redmine_reporter_dashboards: settings, &)
  end

  def grant_trust_to_manager
    Role.find(1).add_permission!(Trust::PERMISSION)
  end

  def ids(template = @template)
    { project_id: @project.identifier, id: template.id }
  end

  # What the page that offered "Trust" carried: the digest of the template it showed.
  def seen(template = @template)
    ids(template).merge(digest: template.trust_digest)
  end

  def frame
    css_select('iframe.reporter-report-frame').first
  end

  # The server refuses these pages in a closed project, to an administrator as well.
  def test_a_closed_project_offers_an_administrator_no_edit_or_trust
    login_as(@admin)
    with_trust do
      get :show, params: { project_id: 'ecookbook', id: @template.id }
      assert_select '.contextual a.icon-edit', count: 1
      assert_select '.contextual a.icon-shield-check', count: 1

      @project.close
      get :show, params: { project_id: 'ecookbook', id: @template.id }
      assert_response :success
      assert_select '.contextual a.icon-edit, .contextual a.icon-shield-check, .contextual a.icon-cancel', count: 0
    end
  end

  # The mail and the share pages answer 404 for a global template.
  def test_a_global_template_offers_no_mail_and_no_share_links
    login_as(@admin)
    links = '.contextual a.icon-email, .contextual a.icon-link'

    get :show, params: { project_id: 'ecookbook', id: @template.id }
    assert_select links, count: 2

    @template.update_columns(project_id: nil)
    get :show, params: { project_id: 'ecookbook', id: @template.id }
    assert_response :success
    assert_select links, count: 0
  end

  # ------------------------------------------------------------------ who may trust

  def test_an_administrator_trusts_and_revokes_a_project_template
    login_as(@admin)
    with_trust do
      post :trust, params: seen
      assert_redirected_to "/projects/#{@project.identifier}/reporter/templates/#{@template.id}"
      assert @template.reload.trusted?
      assert_equal @admin.id, @template.trusted_by_id

      post :revoke_trust, params: ids
      assert_not @template.reload.trust_stored?
    end
  end

  def test_a_manager_with_the_permission_trusts_a_template_of_the_project
    grant_trust_to_manager
    login_as(@manager)
    with_trust { post :trust, params: seen }

    assert_response :redirect
    assert @template.reload.trusted?
  end

  def test_a_manager_without_the_permission_is_refused
    login_as(@manager)
    with_trust { post :trust, params: seen }

    assert_response :forbidden
    assert_not @template.reload.trust_stored?
  end

  def test_a_member_with_the_permission_cannot_trust_a_global_template
    grant_trust_to_manager
    global = Template.create!(project: nil, author: @admin, name: 'Global', content: '<p>g</p>',
                              visibility: Template::VISIBILITY_PUBLIC)
    login_as(@manager)
    with_trust { post :trust, params: seen(global) }

    assert_response :forbidden
    assert_not global.reload.trust_stored?
  end

  def test_an_administrator_trusts_a_global_template_from_a_project
    global = Template.create!(project: nil, author: @admin, name: 'Global', content: '<p>g</p>',
                              visibility: Template::VISIBILITY_PUBLIC)
    login_as(@admin)
    with_trust { post :trust, params: seen(global) }

    assert global.reload.trusted?
  end

  def test_with_the_setting_off_nobody_may_trust
    login_as(@admin)
    post :trust, params: seen

    assert_response :forbidden
    assert_not @template.reload.trust_stored?
  end

  def test_a_member_without_the_permission_cannot_revoke
    @template.trust!(@admin)
    login_as(@developer)
    with_trust { post :revoke_trust, params: ids }

    assert_response :forbidden
    assert @template.reload.trusted?
  end

  # A trust whose truster may no longer trust is not in force: readers get the locked frame,
  # and the page offers Trust again to whoever may, rather than claim the template is trusted.
  def test_a_trust_out_of_force_is_offered_again_and_not_run
    grant_trust_to_manager
    @template.trust!(@manager)
    Role.find(1).remove_permission!(Trust::PERMISSION)
    login_as(@developer)
    with_trust { get :show, params: ids }
    assert_equal UNTRUSTED, frame['sandbox']
    assert_select '.reporter-trusted-report', 0
    assert_shield lapse_line(:truster, @manager.name)

    login_as(@admin)
    with_trust do
      get :show, params: ids
      assert_select "a[href=?]", "/projects/#{@project.identifier}/reporter/templates/#{@template.id}/trust?digest=#{@template.trust_digest}"
      post :trust, params: seen
    end
    assert_equal @admin.id, @template.reload.trusted_by_id
  end

  # The trust goes to what the person saw: a template saved again between opening the page
  # and pressing Trust is refused, and the person is told to look again.
  def test_a_template_changed_after_the_page_was_opened_is_not_trusted
    login_as(@admin)
    with_trust do
      digest_seen = @template.trust_digest
      Template.find(@template.id).update!(content: '<p>changed by somebody else</p>')
      post :trust, params: ids.merge(digest: digest_seen)
      assert_redirected_to "/projects/#{@project.identifier}/reporter/templates/#{@template.id}"
      assert_equal l(:error_reporter_template_trust_changed), flash[:error]
      assert_not @template.reload.trust_stored?

      post :trust, params: ids
      assert_not @template.reload.trust_stored?
    end
  end

  def test_trusting_is_a_post
    login_as(@admin)
    with_trust { get :show, params: ids.merge(action: 'trust') }

    assert_not @template.reload.trust_stored?
  end

  # ------------------------------------------------------------------ the page

  def test_the_trust_links_show_only_to_whoever_may_trust
    login_as(@admin)
    with_trust { get :show, params: ids }
    assert_select "a[href=?]", "/projects/#{@project.identifier}/reporter/templates/#{@template.id}/trust?digest=#{@template.trust_digest}"

    login_as(@developer)
    with_trust { get :show, params: ids }
    assert_select "a[href$='/trust']", 0
    assert_select "a[href$='/revoke_trust']", 0
  end

  def test_no_trust_or_revoke_link_with_the_setting_off
    @template.trust!(@admin)
    login_as(@admin)
    get :show, params: ids

    assert_select "a[href$='/trust']", 0
    assert_select "a[href$='/revoke_trust']", 0
  end

  # ------------------------------------------------------------------ the frame a reader gets

  # The one shield, in the line that says the page is an interface: the whole text is its
  # tooltip and its accessible name.
  def assert_shield(text, link: false)
    assert_select '#reporter-template-interface .reporter-trust-shield', 1 do |shields|
      assert_equal [text, text], [shields.first['title'], shields.first['aria-label']]
      assert_equal link ? 'a' : 'span', shields.first.name
    end
    assert_select '.reporter-trust-shield', 1
  end

  def test_a_reader_gets_a_trusted_template_in_the_trusted_frame_with_the_shield
    @template.trust!(@admin)
    login_as(@developer)
    with_trust { get :show, params: ids }

    assert_response :success
    assert_equal Trust::SANDBOX, frame['sandbox']
    assert_equal @template.reload.trusted_digest, frame['data-rrd-trust']
    assert_includes frame['srcdoc'], "connect-src 'self'"
    assert_includes frame['srcdoc'], "form-action 'self'"
    assert_shield l(:text_reporter_trusted_template, name: @admin.name,
                                                     date: format_date(@template.reload.trusted_at))
    assert_select '.reporter-trusted-notice', 0
    assert_select 'button.reporter-trusted-run', 0
  end

  def test_an_administrator_gets_the_untrusted_frame_and_the_offer
    @template.trust!(@admin)
    login_as(@admin)
    with_trust { get :show, params: ids }

    assert_equal UNTRUSTED, frame['sandbox']
    assert_not_includes frame['srcdoc'], "connect-src 'self'"
    assert_equal Trust::SANDBOX, frame['data-rrd-trusted-sandbox']
    assert_includes frame['data-rrd-trusted-srcdoc'], "connect-src 'self'"
    assert_select 'p.warning.reporter-trusted-notice button.reporter-trusted-run', text: l(:button_reporter_trusted_run)
    assert_select '.reporter-trust-shield:not([hidden])', 0
  end

  # The rule "never allow-same-origin" still holds for every untrusted path.
  # Effective trust is the digest matching NOW, not a stored row: content changed past the
  # model (no save callback) leaves a recorded trust that is not in force.
  def test_a_template_whose_recorded_trust_no_longer_matches_keeps_the_sandbox
    @template.trust!(@admin)
    @template.update_column(:content, '<p id="body">changed</p>')
    login_as(@developer)
    with_trust { get :show, params: ids }

    assert_equal UNTRUSTED, frame['sandbox']
    assert_nil frame['data-rrd-trusted-srcdoc']
    assert_nil frame['data-rrd-trust']
    assert_not_includes response.body, 'allow-same-origin'
  end

  def test_with_the_setting_off_a_trusted_template_is_untrusted_for_everyone
    @template.trust!(@admin)
    [@developer, @admin].each do |user|
      login_as(user)
      get :show, params: ids
      assert_equal UNTRUSTED, frame['sandbox']
      assert_not_includes response.body, 'allow-same-origin'
    end
  end

  def test_a_template_changed_after_trust_is_untrusted
    @template.trust!(@admin)
    @template.update_column(:content, '<p>changed</p>')
    login_as(@developer)
    with_trust { get :show, params: ids }

    assert_equal UNTRUSTED, frame['sandbox']
    assert_not_includes response.body, 'allow-same-origin'
  end

  # ------------------------------------------------------------------ why it is not trusted

  def lapse_line(reason, detail = nil)
    l(:text_reporter_trust_not_running, reason: l(:"text_reporter_trust_lapse_#{reason}", detail: detail))
  end

  def test_a_reader_is_told_that_the_template_changed_after_it_was_trusted
    @template.trust!(@admin)
    @template.update_column(:content, '<p id="body">changed</p>')
    login_as(@developer)
    with_trust { get :show, params: ids }

    assert_equal UNTRUSTED, frame['sandbox']
    assert_shield lapse_line(:changed)
  end

  # The name is the truster's own text, and stays text.
  def test_a_reader_is_told_who_trusted_it_may_no_longer_trust
    grant_trust_to_manager
    @manager.update_columns(firstname: '<b>John</b>', status: User::STATUS_LOCKED)
    @template.trust!(@manager)
    login_as(@developer)
    with_trust { get :show, params: ids }

    assert_shield lapse_line(:truster, @manager.reload.name)
    assert_select '#reporter-template-interface b', 0
  end

  # On the template's own page the Trust button is at hand; the shield does not link to it.
  def test_on_the_template_page_itself_the_shield_has_no_link
    @template.trust!(@admin)
    @template.update_column(:content, '<p id="body">changed</p>')
    login_as(@admin)
    with_trust { get :show, params: ids }

    assert_shield lapse_line(:changed)
  end

  def test_no_shield_with_the_setting_off_or_for_a_never_trusted_template
    @template.update_column(:content, '<p id="body">changed</p>')
    login_as(@developer)
    with_trust { get :show, params: ids }
    assert_select '.reporter-trust-shield', 0

    @template.trust!(@admin)
    with_trust { get :show, params: ids }
    assert_select '.reporter-trust-shield.icon-ok', 1
    assert_select '.reporter-trust-shield.icon-error', 0

    @template.update_column(:content, '<p id="body">changed again</p>')
    get :show, params: ids
    assert_select '.reporter-trust-shield', 0
  end

  def test_no_shield_for_an_anonymous_reader
    Role.anonymous.add_permission!(:view_issues, :view_reporter_dashboards_reports)
    @template.trust!(@admin)
    @template.update_column(:content, '<p id="body">changed</p>')
    @request.session[:user_id] = nil
    User.current = nil
    with_trust { get :show, params: ids }

    assert_response :success
    assert_equal UNTRUSTED, frame['sandbox']
    assert_select '.reporter-trust-shield', 0
  end

  # ------------------------------------------------------------------ the editor

  def test_the_editor_of_a_trusted_template_says_that_saving_removes_the_trust
    @template.trust!(@admin)
    login_as(@manager)
    with_trust { get :edit, params: ids }

    assert_select '#reporter-template-trust p.warning', text: l(:text_reporter_template_trust_removed_on_save)
    assert_select 'input[name=stays_trusted][type=checkbox]', 0
  end

  def test_someone_who_may_trust_gets_stays_trusted
    @template.trust!(@admin)
    grant_trust_to_manager
    login_as(@manager)
    with_trust { get :edit, params: ids }

    assert_select '#reporter-template-trust input[name=stays_trusted][type=checkbox]'
  end

  def test_saving_without_stays_trusted_revokes
    @template.trust!(@admin)
    grant_trust_to_manager
    login_as(@manager)
    with_trust { patch :update, params: ids.merge(template: { content: '<p>new</p>' }) }

    assert_response :redirect
    assert_not @template.reload.trust_stored?
  end

  def test_stays_trusted_shows_the_changes_first_and_keeps_the_trust_on_the_second_save
    @template.trust!(@admin)
    grant_trust_to_manager
    login_as(@manager)
    with_trust do
      patch :update, params: ids.merge(stays_trusted: '1', template: { content: '<p>new words</p>' })
      assert_response :success
      assert_equal '<p id="body">hello</p>', @template.reload.content, 'nothing saved yet'
      assert @template.trusted?
      assert_select '#reporter-template-trust p.warning', text: l(:text_reporter_template_trust_changes)
      assert_select '#reporter-template-trust pre.text-diff span.diff_in', text: /new words/
      confirm = css_select('input[name=trust_confirm]').first['value']

      patch :update, params: ids.merge(stays_trusted: '1', trust_confirm: confirm,
                                       template: { content: '<p>new words</p>' })
      assert_response :redirect
    end
    @template.reload
    assert_equal '<p>new words</p>', @template.content
    assert @template.trusted?
    assert_equal @manager.id, @template.trusted_by_id
    assert_equal 'kept', @template.trust_events.first.action
  end

  # The word diff shows nothing for a change of spacing alone, which in a script can change
  # what it does; it is flagged. Every changed text field gets its own diff.
  def test_the_changes_flag_spacing_alone_and_show_every_changed_text_field
    @template.update_columns(content: "<script>return\nx</script>")
    @template.reload.trust!(@admin)
    grant_trust_to_manager
    login_as(@manager)
    with_trust do
      patch :update, params: ids.merge(stays_trusted: '1',
                                       template: { content: '<script>return x</script>',
                                                   description: 'A new description' })
    end

    assert_response :success
    assert_select '#reporter-template-trust pre.text-diff', 2
    assert_select '#reporter-template-trust em.info', text: l(:text_reporter_template_trust_spacing_only), count: 1
    assert_select '#reporter-template-trust pre.text-diff span.diff_in', text: /new description/
    assert @template.reload.trusted?, 'nothing saved yet'
  end

  def test_a_confirmation_for_other_changes_does_not_keep_the_trust
    @template.trust!(@admin)
    grant_trust_to_manager
    login_as(@manager)
    with_trust do
      patch :update, params: ids.merge(stays_trusted: '1', template: { content: '<p>shown</p>' })
      confirm = css_select('input[name=trust_confirm]').first['value']
      patch :update, params: ids.merge(stays_trusted: '1', trust_confirm: confirm,
                                       template: { content: '<p>something else</p>' })
      assert_response :success, 'asked again'
    end
    assert_equal '<p id="body">hello</p>', @template.reload.content
  end

  def test_stays_trusted_from_someone_who_may_not_trust_is_ignored
    @template.trust!(@admin)
    login_as(@manager)
    with_trust do
      patch :update, params: ids.merge(stays_trusted: '1', trust_confirm: 'x' * 64,
                                       template: { content: '<p>new</p>' })
    end

    assert_response :redirect
    assert_not @template.reload.trust_stored?
  end

  def test_the_history_records_trust_and_revocation
    @template.trust!(@admin)
    @template.revoke_trust!(@admin)
    login_as(@manager)
    with_trust { get :history, params: ids }

    assert_select '#reporter-template-trust-history tbody tr', 2
    assert_select '#reporter-template-trust-history td', text: l(:label_reporter_trust_event_trusted)
    assert_select '#reporter-template-trust-history td', text: l(:label_reporter_trust_event_revoked_manual)
  end
end

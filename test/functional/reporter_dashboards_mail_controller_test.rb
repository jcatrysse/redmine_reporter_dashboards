# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

# T-32 / FR-61 — ad-hoc report mail, in the full application.
#
# --- WHY THE LOAD-BEARING HALF OF T-32 IS TESTED HERE AND NOT DB-LESS ---
#
# Every claim FR-61 makes is about something a double cannot fail. "An issue the requester
# cannot see is refused" needs a real private issue, a real `Role#issues_visibility` and a
# real `Issue.visible`; "the sender is server-controlled" needs Redmine's own `Mailer#mail`
# to have run; "every send is audited" needs a row in a database. `spec/reporting/
# mail_policy_spec.rb` covers the decision procedure with no database at all — this file
# covers everything the decision procedure is applied to.
#
# The shape is the one T-25's controller test uses: hold ONE permission, walk every action,
# and assert 403 on what it must not reach. Redmine's `authorize` passes on ANY permission
# mapping an action, so a controller whose permission is deliberately weaker than its
# neighbours (`require: :loggedin`, not `:member`) needs the negative half written down.
class ReporterDashboardsMailControllerTest < Redmine::ControllerTest
  tests ReporterDashboards::MailController

  fixtures :projects, :users, :roles, :members, :member_roles, :enabled_modules,
           :email_addresses, :issues, :issue_statuses, :trackers, :enumerations,
           :projects_trackers

  Template = RedmineReporterDashboards::Template
  MailSend = RedmineReporterDashboards::MailSend
  MailSendRecipient = RedmineReporterDashboards::MailSendRecipient

  def setup
    @project = Project.find(1)
    unless @project.module_enabled?(:reporter_dashboards_reports)
      EnabledModule.create!(project: @project, name: 'reporter_dashboards_reports')
      # RELOAD, AND ITS ABSENCE MADE AN ASSERTION LIE.
      #
      # `module_enabled?` loads and MEMOISES `enabled_modules` — without the row that is
      # about to be created. `User#allowed_to?(perm, project)` then asks that stale object
      # `allows_to?`, gets false, and answers false for everybody. The controller's own
      # `@project` is loaded fresh inside the request and answers TRUE, so the two disagree:
      # the picker (controller side) offered a user the test (stale side) then declared
      # ineligible. The code was right and the test was wrong, which is the harder way round
      # to notice.
      @project.reload
    end
    @requester = User.find(2)
    @colleague = User.find(3)
    @role = Role.find(1)
    @template = Template.create!(project: @project, author_id: @requester.id,
                                 name: 'Weekly', content: '<p>hi</p>')

    # THE COLLEAGUE IS GIVEN THE SAME ROLE AS THE REQUESTER, deliberately and explicitly.
    #
    # S-20's bound is "may this person open a report in THIS project", so the default
    # recipient has to actually hold that permission or every send in this file is refused
    # for a reason none of the tests are about. Redmine's fixtures put user 3 in project 1
    # under a DIFFERENT role, so `grant` — which edits role 1 — did not reach them, and
    # eighteen tests went red the moment the bound landed.
    #
    # Stated as an explicit membership rather than left to the fixture: HANDOVER §1's rule
    # is not to build on what some other test class happened to declare.
    Member.where(project_id: @project.id, user_id: @colleague.id).destroy_all
    Member.create!(project: @project, user: @colleague, roles: [@role])

    # `:view_issues` IS PART OF THE BASELINE, and finding out why cost two red tests.
    # `Reporting::ReportScope` starts from `Issue.visible(actor)`, which is empty for a
    # member whose role holds no `:view_issues` — so a "the requester CAN see this one"
    # fixture silently had nothing in it and the refusal test would have passed whether or
    # not the refusal worked. It is granted here so that the visibility tests below
    # discriminate; the authorization tests re-grant what they mean to hold.
    grant(:view_issues, :view_reporter_dashboards_reports,
          :mail_reporter_dashboards_reports)
    reset_settings
    ActionMailer::Base.deliveries.clear
    User.current = nil
    @request.session[:user_id] = @requester.id
  end

  def teardown
    reset_settings
    User.current = nil
  end

  # `Role#permissions=` does not clear a user's memoised permission set, and a stale one
  # turns a 403 example green for the wrong reason. Same helper, same reason, as T-25's.
  def grant(*permissions)
    @role.permissions = permissions
    @role.save!
    @requester = User.find(@requester.id)
    @colleague = User.find(@colleague.id)
  end

  def reset_settings
    Setting.plugin_redmine_reporter_dashboards = {
      'mail_external_addresses' => false, 'mail_external_domains' => '',
      'mail_rate_limit' => '12', 'mail_rate_window_minutes' => '60'
    }
  end

  def with_settings_for_mail(overrides)
    Setting.plugin_redmine_reporter_dashboards =
      (Setting.plugin_redmine_reporter_dashboards || {}).merge(overrides)
  end

  # An adapter answering a valid-looking PDF. There is no browser here, so without one the
  # SUCCESS path — the only path that puts mail on the wire — would never execute and every
  # assertion in this file would be about a failure. Over `Renderer::MIN_PDF_BYTES`, with
  # the magic bytes and the trailer, because `Render::Renderer` enforces both above it.
  class FakeEngine
    def capabilities
      []
    end

    def id
      'fake'
    end

    def render(_request)
      RedmineReporterDashboards::Render::Success.new(
        bytes: "%PDF-1.4\n#{'0' * 2_000}\n%%EOF", engine: 'fake', engine_version: '1.0'
      )
    end
  end

  def with_engine(&block)
    RedmineReporterDashboards::Render::Registry.isolated do
      RedmineReporterDashboards::Render::Registry.register(:fake, FakeEngine)
      block.call
    end
  end

  def send_params(extra = {})
    { project_id: @project.id, template_id: @template.id,
      recipient_user_ids: [@colleague.id.to_s] }.merge(extra)
  end

  # ------------------------------------------------------------------ authorization

  # THE CONJUNCTION. `mail_…_reports` carries `require: :loggedin` and says nothing about
  # reading; mailing a report is a way of reading it, so the controller additionally
  # requires `view_…_reports`. Redmine's permission model cannot express "and", so if this
  # test goes green with the guard deleted, the guard was never doing anything.
  def test_the_mail_permission_alone_is_refused
    grant(:mail_reporter_dashboards_reports)

    get :new, params: { project_id: @project.id, template_id: @template.id }
    assert_response 403

    post :create, params: send_params
    assert_response 403
    assert_equal 0, MailSend.count
  end

  def test_the_view_permission_alone_is_refused
    grant(:view_reporter_dashboards_reports)

    get :new, params: { project_id: @project.id, template_id: @template.id }
    assert_response 403

    post :create, params: send_params
    assert_response 403
  end

  def test_both_permissions_together_reach_the_form
    get :new, params: { project_id: @project.id, template_id: @template.id }

    assert_response :success
  end

  # UX-60 — the issue ids are picked with core's autocompleter, not only typed.
  def test_the_issue_ids_field_uses_cores_issue_autocompleter
    get :new, params: { project_id: @project.id, template_id: @template.id }

    assert_select 'input#issue_ids'
    assert_includes response.body, "multipleAutocompleteField('issue_ids', '/issues/auto_complete?project_id="
  end

  def test_a_project_without_the_reports_module_404s
    EnabledModule.where(project_id: @project.id,
                        name: 'reporter_dashboards_reports').delete_all

    get :new, params: { project_id: @project.id, template_id: @template.id }
    assert_response 404
  end

  # 404 AND NOT 403 FOR AN INVISIBLE TEMPLATE — a 403 confirms the row exists, and a
  # private template's existence is the thing being protected. Same rule as
  # `TemplatesController#find_template`.
  def test_a_template_this_actor_cannot_see_404s
    private_template = Template.create!(project: @project, author_id: @colleague.id,
                                        name: 'Theirs', content: 'x',
                                        visibility: Template::VISIBILITY_PRIVATE)

    get :new, params: { project_id: @project.id, template_id: private_template.id }
    assert_response 404
  end

  # ------------------------------------------------------------------ the GET sends nothing

  # A GET THAT PUT MAIL ON THE WIRE would be fireable by a crawler, a prefetching proxy or
  # an `<img src>`. The route declares GET for the form and POST for the send; this asserts
  # the form itself has no side effect, which is the half a route cannot state.
  def test_the_compose_form_sends_nothing_and_writes_no_audit_row
    with_engine do
      get :new, params: { project_id: @project.id, template_id: @template.id }
    end

    assert_response :success
    assert_equal 0, ActionMailer::Base.deliveries.length
    assert_equal 0, MailSend.count
  end

  # ------------------------------------------------------------------ visibility

  # THE CLAUSE T-32'S `Accept:` NAMES: "a test asserts an issue the requester cannot see is
  # REFUSED, not silently included".
  #
  # It asserts BOTH failure modes, because they are different defects and only one of them
  # is the base plugin's. Silently INCLUDING it is `Issue.where(id: params[:issue_ids])`
  # with no visibility check. Silently DROPPING it is the plausible-looking fix: the
  # requester asks for a report over two issues, gets one covering one, and nothing says
  # which is missing or why.
  def test_an_issue_the_requester_cannot_see_refuses_the_whole_send
    hidden = issue_the_requester_cannot_see
    visible = Issue.visible(@requester).where(project_id: @project.id).order(:id).first
    assert visible, 'the fixture must give the requester at least one visible issue'

    with_engine do
      post :create, params: send_params(issue_ids: "#{visible.id},#{hidden.id}")
    end

    assert_response :unprocessable_entity
    # REFUSED, not partially fulfilled.
    assert_equal 0, ActionMailer::Base.deliveries.length
    # The audit records the attempt and says it failed — a refused send is still something
    # that happened, and the rate limit counts it.
    send_row = MailSend.order(:id).last
    assert_equal MailSend::STATUS_FAILED, send_row.status
    assert_includes send_row.error.to_s, 'issues_not_visible'
  end

  # ESCAPE BY DEFAULT (2026-12-12), the ad-hoc mail path: the HTML the PDF engine is handed.
  # RED on a96e0a8.
  include EscapeByDefaultPayload

  class RecordingEngine < FakeEngine
    class << self
      attr_accessor :bodies
    end

    def render(request)
      (self.class.bodies ||= []) << request.body
      super
    end
  end

  def test_escape_by_default_in_an_ad_hoc_mail
    plant_escape_payload
    @template.update_columns(content: EscapeByDefaultPayload::TEMPLATE)
    RecordingEngine.bodies = []

    RedmineReporterDashboards::Render::Registry.isolated do
      RedmineReporterDashboards::Render::Registry.register(:fake, RecordingEngine)
      post :create, params: send_params
    end

    assert_response :redirect
    refute_empty ActionMailer::Base.deliveries
    # This template is per-record, so one document per issue; issue 1's carries the payload.
    refute_empty RecordingEngine.bodies
    assert_payload_is_text(RecordingEngine.bodies.join, 'ad-hoc mail')
  end

  def test_naming_only_visible_issues_sends
    visible = Issue.visible(@requester).where(project_id: @project.id).order(:id).first

    with_engine do
      post :create, params: send_params(issue_ids: visible.id.to_s)
    end

    assert_response :redirect
    assert_equal 1, ActionMailer::Base.deliveries.length
  end

  # BLOCKER B1. `ReportScope.build` was called without `on_missing_query:`, so it took the
  # `:ignore` branch: the saved query was dropped, the report was rendered over the WHOLE
  # project scope, mailed, and the audit recorded `success` under the query id it had
  # ignored. `ReportScope#find_query`'s own message is the argument against that default —
  # "the alternative is mailing a different report under the same name" — and this path was
  # the third caller its comment was written to protect (§Findings S-15).
  #
  # Three ids, one rule: a query the requester cannot resolve refuses, and the refusal does
  # not say WHICH of the three reasons applies.
  def test_a_query_id_the_requester_cannot_resolve_refuses_rather_than_widening
    others = IssueQuery.create!(name: 'Theirs', user_id: @colleague.id, project: @project,
                                visibility: Query::VISIBILITY_PRIVATE)
    assert_nil IssueQuery.visible(@requester).find_by(id: others.id),
               'the fixture must give the requester a query it cannot see'

    [others.id.to_s, '999999', 'abc'].each do |query_id|
      ActionMailer::Base.deliveries.clear
      before = MailSend.count

      with_engine { post :create, params: send_params(query_id: query_id) }

      assert_response :unprocessable_entity, "query_id=#{query_id} was not refused"
      assert_equal 0, ActionMailer::Base.deliveries.length,
                   "query_id=#{query_id} mailed a report over a scope nobody asked for"
      row = MailSend.order(:id).last
      assert_equal before + 1, MailSend.count
      assert_equal MailSend::STATUS_FAILED, row.status,
                   "query_id=#{query_id} was audited as a success"
    end
  end

  def test_a_query_the_requester_can_see_still_works
    mine = IssueQuery.create!(name: 'Mine', user_id: @requester.id, project: @project,
                              visibility: Query::VISIBILITY_PRIVATE)

    with_engine { post :create, params: send_params(query_id: mine.id.to_s) }

    assert_response :redirect
    assert_equal 1, ActionMailer::Base.deliveries.length
  end

  # BLOCKER B2. `filter_map { … if id.match?(/\A\d+\z/) }` discarded every non-numeric entry
  # BEFORE the refusal rule was applied — under a 12-line comment explaining why dropping is
  # a defect. The boundary case is the serious one: with `issue_ids=abc` the parsed list came
  # out EMPTY, took the "no set was named" branch, and mailed a report over the requester's
  # ENTIRE visible scope while the flash said "sent to 1 recipient".
  def test_a_malformed_issue_id_refuses_rather_than_being_dropped
    visible = Issue.visible(@requester).where(project_id: @project.id).order(:id).first

    with_engine { post :create, params: send_params(issue_ids: "#{visible.id},abc") }

    assert_response :unprocessable_entity
    assert_equal 0, ActionMailer::Base.deliveries.length
    assert_includes MailSend.order(:id).last.error.to_s, 'issue_ids_malformed'
  end

  # THE BOUNDARY: every id malformed. This is the one that mailed everything.
  def test_only_malformed_issue_ids_do_not_silently_mail_the_whole_scope
    with_engine { post :create, params: send_params(issue_ids: 'abc') }

    assert_response :unprocessable_entity
    assert_equal 0, ActionMailer::Base.deliveries.length
  end

  # `#42` is Redmine's own issue-reference syntax and the field is labelled "Issue IDs", so
  # it is the shape somebody will actually type. Refused, not silently reinterpreted.
  def test_a_hash_prefixed_issue_id_is_refused_with_a_sentence_naming_the_fix
    with_engine { post :create, params: send_params(issue_ids: '#1') }

    assert_response :unprocessable_entity
    assert_equal 0, ActionMailer::Base.deliveries.length
    assert_match(/without a #/, flash.now[:error].to_s)
  end

  # ------------------------------------------------------------------ the refusal is SAID

  # Round 3b: a failure whose code has no sentence of its own falls back to the message,
  # which can quote a URL from the template; the flash shows it as text.
  def test_a_failure_without_a_sentence_of_its_own_is_shown_as_text
    result = stub(ok?: false, code: :round3b_unknown, message: '<img src=x onerror=alert(1)>',
                  diagnostic: nil)
    RedmineReporterDashboards::Reporting::AdhocDelivery.any_instance.stubs(:call).returns(result)

    with_engine { post :create, params: send_params }

    assert_equal '&lt;img src=x onerror=alert(1)&gt;', flash.now[:error]
    assert_not_includes response.body, '<img src=x onerror'
  end

  # MAJOR M1. Only `:render_failed` carried a diagnostic, so every other refusal redrew a
  # blank form with a 422 and no message at all — the reason was computed, written to the
  # audit row, and withheld from the one person standing in front of it. Found by an
  # independent review. Walked over every code the delivery can produce that this suite can
  # reach, because a per-code key is exactly the thing that gets forgotten one at a time.
  def test_every_refusal_tells_the_requester_why
    cases = {
      issues_not_visible: -> { send_params(issue_ids: "#{issue_the_requester_cannot_see.id}") },
      issue_ids_malformed: -> { send_params(issue_ids: 'abc') },
      query_unavailable: -> { send_params(query_id: '999999') },
      no_recipients: -> { send_params(recipient_user_ids: []) }
    }

    cases.each do |code, params|
      with_engine { post :create, params: params.call }

      assert_response :unprocessable_entity, "#{code} did not refuse"
      message = flash.now[:error].to_s
      assert_not message.strip.empty?, "#{code} refused with no message at all"
      # CASE-INSENSITIVE: Rails renders "Translation missing: …" with a capital T, so the
      # lowercase form never matches (measured 2026-08-11 — see E-29).
      assert_no_match(/translation missing/i, message,
                      "#{code} has no locale key")
      assert_not_includes message, code.to_s,
                          "#{code} printed its raw symbol instead of a sentence"
    end
  end

  # ------------------------------------------------------------------ the sender

  # §7b.5: "`From` is server-controlled … the requester's address goes in `Reply-To`."
  #
  # Asserted on the MESSAGE rather than on the mailer's source, because Redmine's
  # `Mailer#mail` merges its `From` with `reverse_merge!` — a caller-supplied header would
  # WIN — so the only thing that proves nothing supplied one is the header that came out.
  def test_the_sender_is_the_installations_and_the_requester_is_in_reply_to
    with_engine do
      post :create, params: send_params
    end

    assert_response :redirect
    mail = ActionMailer::Base.deliveries.last
    assert mail, 'nothing was delivered'
    assert_equal [Setting.mail_from], mail.from
    assert_equal [@requester.mail], mail.reply_to
    assert_equal [@colleague.mail], mail.to
    assert_equal 1, mail.attachments.length
  end

  # --- the attachment is dated in the REQUESTER'S day, not the server's --------------------

  # An independent review's C-03. `attachment_base_name` used a bare `Date.today`, which is
  # the SERVER's day — and this plugin says everywhere else that a date belongs to somebody:
  # `Occurrences` has a comment forbidding `Date.today` outright, and the aggregator's
  # `reference_date` reaches for `Time.zone.today` for exactly this reason.
  #
  # The two tests below are the same instant seen from two zones. 2026-08-14 22:30 UTC is
  # already the 15th in Tokyo and still the 14th in New York, so an implementation reading the
  # server clock cannot satisfy both of them however the CI runner is configured — which is
  # the property that makes this a test and not a coincidence.
  ACROSS_MIDNIGHT = Time.utc(2026, 8, 14, 22, 30)

  def test_the_attachment_is_dated_in_the_requesters_timezone_ahead_of_utc
    set_requester_time_zone('Tokyo')

    travel_to(ACROSS_MIDNIGHT) do
      with_engine { post :create, params: send_params }
    end

    assert_equal '2026-08-15', attachment_date, 'the attachment was dated in the server day'
  end

  def test_the_attachment_is_dated_in_the_requesters_timezone_behind_utc
    set_requester_time_zone('America/New_York')

    travel_to(ACROSS_MIDNIGHT) do
      with_engine { post :create, params: send_params }
    end

    assert_equal '2026-08-14', attachment_date, 'the attachment was dated in the server day'
  end

  # THE ABSENCE OF A PARAMETER IS THE MECHANISM, so it is asserted as an absence. A future
  # edit adding a `from:` to either mailer action has to delete this test to pass.
  def test_no_mailer_action_takes_anything_a_sender_could_travel_in
    %i[adhoc_report adhoc_report_to_address].each do |action|
      names = ReporterDashboardsMailer.instance_method(action).parameters.map(&:last)

      %i[from sender headers reply_to options].each do |forbidden|
        assert_not_includes names, forbidden,
                            "#{action} takes #{forbidden}, which is a channel for a forged sender"
      end
    end
  end

  # ------------------------------------------------------------------ the audit

  def test_a_send_is_audited_with_who_when_which_template_and_which_recipients
    with_engine do
      post :create, params: send_params(issue_ids: '')
    end

    row = MailSend.order(:id).last
    assert row, 'no audit row was written'
    assert_equal @requester.id, row.author_id
    assert_equal @project.id, row.project_id
    assert_equal @template.id, row.template_id
    # THE NAME IS COPIED, not read through the association: a renamed or deleted template
    # must not make the audit describe something other than what was sent.
    assert_equal 'Weekly', row.template_name
    assert_equal MailSend::STATUS_SUCCESS, row.status
    assert_equal 1, row.recipients_count
    assert_equal 0, row.external_count
    assert row.correlation_id.present?
    assert row.finished_at.present?
    assert_equal [@colleague.id], row.recipients.map(&:user_id)
    # A REDMINE RECIPIENT STORES NO ADDRESS. The column exists for the allowlisted external
    # case and the common send must not populate it.
    assert_equal [nil], row.recipients.map(&:address)
  end

  # THE AUDIT OUTLIVES ITS SUBJECT. A template deleted next March must not take the record
  # of what it mailed with it — the same argument T-22 made for documents.
  def test_the_audit_row_survives_its_template_being_deleted
    with_engine { post :create, params: send_params }
    row = MailSend.order(:id).last

    @template.destroy

    row.reload
    assert_equal 'Weekly', row.template_name
    assert_nil row.template_id
  end

  def test_the_audit_list_shows_an_admin_every_row_and_a_member_only_their_own
    with_engine { post :create, params: send_params }
    MailSend.claim(author_id: @colleague.id, project_id: @project.id,
                   template_id: @template.id, template_name: 'Theirs',
                   created_at: Time.now)

    get :index, params: { project_id: @project.id }
    assert_response :success
    assert_equal [@requester.id], assigns(:mail_sends).map(&:author_id).uniq

    @request.session[:user_id] = User.find(1).id
    assert User.find(1).admin?, 'user 1 must be an administrator for this test to mean anything'
    get :index, params: { project_id: @project.id }
    assert_response :success
    assert_equal [@requester.id, @colleague.id].sort,
                 assigns(:mail_sends).map(&:author_id).uniq.sort
  end

  # THE NOTICE RULE (2026-12-12) ON THIS PAGE. The scope line says which list is shown, so it
  # is a hint and grey (`em.info`), never a yellow `nodata` box; the truncation notice is the
  # one thing here the reader must act on and stays `p.warning`; the status column says
  # "Sent" or "Failed" rather than the stored token.
  def test_the_scope_line_is_grey_and_the_status_is_a_word
    with_engine { post :create, params: send_params }
    MailSend.claim(author_id: @requester.id, project_id: @project.id, template_id: @template.id,
                   template_name: 'Broken', created_at: Time.now)
                 .finish(status: MailSend::STATUS_FAILED, error: 'boom')

    get :index, params: { project_id: @project.id }

    assert_response :success
    assert_select 'p > em.info', text: I18n.t(:text_reporter_adhoc_audit_scope_own, locale: 'en')
    assert_select '.nodata', count: 0
    assert_select '.warning', count: 0
    statuses = css_select('table.list tbody tr td:nth-child(5)').map { |td| td.text.strip.split(/\s+/).first }
    assert_includes statuses, I18n.t(:label_reporter_adhoc_mail_status_success, locale: 'en')
    assert_includes statuses, I18n.t(:label_reporter_adhoc_mail_status_failed, locale: 'en')
    assert_not_includes statuses, 'success'
    assert_not_includes statuses, 'failed'
  end

  def test_an_administrator_sees_the_scope_line_for_the_whole_project_in_grey
    @request.session[:user_id] = User.find(1).id

    get :index, params: { project_id: @project.id }

    assert_select 'p > em.info', text: I18n.t(:text_reporter_adhoc_audit_scope_all, locale: 'en')
  end

  def test_a_list_cut_at_the_limit_keeps_its_yellow_warning
    limit = ReporterDashboards::MailController::INDEX_LIMIT
    # AT the limit nothing is cut, so no warning; ONE PAST it the list is truncated.
    (limit + 1).times do
      MailSend.claim(author_id: @requester.id, project_id: @project.id, template_id: @template.id,
                     template_name: 'Bulk', created_at: Time.now)
    end

    get :index, params: { project_id: @project.id }

    assert_select 'p.warning', count: 1,
                               text: I18n.t(:text_reporter_adhoc_audit_truncated, locale: 'en',
                                            shown: limit, total: limit + 1)
  end

  def test_a_list_exactly_at_the_limit_has_no_warning
    limit = ReporterDashboards::MailController::INDEX_LIMIT
    limit.times do
      MailSend.claim(author_id: @requester.id, project_id: @project.id, template_id: @template.id,
                     template_name: 'Bulk', created_at: Time.now)
    end

    get :index, params: { project_id: @project.id }

    assert_select 'p.warning', count: 0
  end

  # A RECIPIENT WHOSE ACCOUNT IS GONE STILL HAS TO RENDER AS SOMETHING.
  #
  # The first version was `link_to_user(recipient.user) || l(:label_user_deleted)`, which was
  # two bugs stacked so that neither was visible: `link_to_user(nil)` returns `""` — truthy —
  # so the `||` never fired and the cell rendered EMPTY, and underneath it
  # `label_user_deleted` existed in neither core nor this plugin, so the guard working would
  # have printed "Translation missing". Found by an independent review.
  #
  # It matters because this is the audit: a row saying a report went to somebody, with an
  # empty space where the somebody should be, is the one cell on the page that must never be
  # blank.
  def test_the_audit_names_a_recipient_whose_account_has_been_deleted
    with_engine { post :create, params: send_params }
    row = MailSend.order(:id).last
    row.recipients.first.update_columns(user_id: 999_999)

    get :index, params: { project_id: @project.id }

    assert_response :success
    # `I18n.t`, NOT `l`. This class does not include `Redmine::I18n`, and §Findings E-21 is
    # two T-33 tests that had been ERRORING since the day they were written for exactly
    # that reason — so the assertion they carried had never run.
    label = I18n.t(:label_reporter_adhoc_mail_user_gone)
    assert_includes @response.body, label
    assert_no_match(/translation missing/i, @response.body)
    assert_not_includes @response.body, 'Translation missing'
  end

  # G6 — THE AUDIT PAGE'S COST MUST NOT SCALE WITH THE NUMBER OF ROWS.
  #
  # `includes(:recipients)` preloaded the recipient ROWS and not the PEOPLE, so the view ran
  # `User.find_by` per row and `recipient.user` per recipient — about 1.5 extra statements
  # per row, measured by an independent review. Bounded by `INDEX_LIMIT`, so never fatal,
  # which is exactly why only a counting assertion catches it: the page always looked fine.
  #
  # Asserted as "the same count for 2 rows and for 12", not as an absolute number, because
  # the absolute number is a property of Redmine's own before_actions and would make this
  # test a tripwire for unrelated core changes.
  def test_the_audit_page_costs_the_same_for_two_rows_and_for_twelve
    # WARM UP FIRST. The first request in a process pays for schema loads and setting
    # lookups the second does not — unwarmed, this measured 29 queries for two rows and 20
    # for twelve, i.e. the warmup rather than the page.
    seed_audit_row
    get :index, params: { project_id: @project.id }

    small = count_queries { get :index, params: { project_id: @project.id } }
    assert_response :success

    10.times { seed_audit_row }
    large = count_queries { get :index, params: { project_id: @project.id } }
    assert_response :success

    assert_equal 11, assigns(:mail_sends).length, 'the fixture must actually have grown'
    assert_equal small, large,
                 "the audit page cost #{small} queries for 2 rows and #{large} for 12"
  end

  # ------------------------------------------------------------------ external addresses

  def test_an_external_address_is_refused_when_the_setting_is_off
    with_engine do
      post :create, params: send_params(recipient_user_ids: [],
                                        recipient_addresses: 'someone@example.com')
    end

    assert_response :unprocessable_entity
    assert_equal 0, ActionMailer::Base.deliveries.length
  end

  # THE DROP IS AS BAD AS THE SEND. Refusing the external address while mailing the
  # Redmine users in the same request would leave the requester believing everybody got it.
  def test_a_refused_external_address_does_not_silently_send_to_the_redmine_users
    with_engine do
      post :create, params: send_params(recipient_addresses: 'someone@example.com')
    end

    assert_response :unprocessable_entity
    assert_equal 0, ActionMailer::Base.deliveries.length
  end

  def test_an_allowlisted_external_address_is_delivered_and_audited_with_the_address
    with_settings_for_mail('mail_external_addresses' => '1',
                           'mail_external_domains' => 'example.com')

    with_engine do
      post :create, params: send_params(recipient_user_ids: [],
                                        recipient_addresses: 'someone@example.com')
    end

    assert_response :redirect
    mail = ActionMailer::Base.deliveries.last
    assert_equal ['someone@example.com'], mail.to
    assert_equal [Setting.mail_from], mail.from

    row = MailSend.order(:id).last
    assert_equal 1, row.external_count
    # THE ADDRESS IS THE POINT OF THE AUDIT. An auditor asking "has anything gone to
    # example.com" is asking exactly this, and a count cannot answer it.
    assert_equal ['someone@example.com'], row.recipients.map(&:address)
  end

  # WHY THIS EXISTS: MUTATION TESTING SAID THE CONTROLLER'S CHECK WAS NOT LOAD-BEARING.
  #
  # Deleting `resolve_recipients`' external checks left the whole file GREEN, because
  # `AdhocDelivery` re-checks the same policy and refuses too — two mechanisms for one
  # property, neither individually killable, which is the shape T-25 deleted rather than
  # kept. Both are worth keeping HERE (the delivery is a separate object with its own
  # callers), so what was missing was the observable that separates them.
  #
  # It is the AUDIT ROW. The controller refuses BEFORE claiming one; the delivery can only
  # refuse after. So a request whose addresses were never permissible must cost nothing —
  # no row, and therefore no quota, which matters because the quota is what a refused
  # requester has to wait out.
  def test_a_disallowed_address_is_refused_before_any_audit_row_is_claimed
    with_engine do
      post :create, params: send_params(recipient_addresses: 'someone@example.com')
    end

    assert_response :unprocessable_entity
    assert_equal 0, MailSend.count,
                 'a request refused before any work must not consume the quota it was refused by'
  end

  def test_an_address_outside_the_allowlist_is_refused_before_any_audit_row_is_claimed
    with_settings_for_mail('mail_external_addresses' => '1',
                           'mail_external_domains' => 'example.com')

    with_engine do
      post :create, params: send_params(recipient_addresses: 'someone@elsewhere.com')
    end

    assert_response :unprocessable_entity
    assert_equal 0, MailSend.count
  end

  # AND THE DELIVERY'S OWN RE-CHECK, driven DIRECTLY — because through the controller it is
  # unreachable (the controller refuses first), so mutation testing proved it dead on that
  # path. It is not decoration: `AdhocDelivery` is a separate object, T-32 is not its only
  # future caller, and HANDOVER §1's rule is that the caller is not the check. This is the
  # test that makes it a live guard rather than a comment.
  def test_the_delivery_refuses_a_disallowed_address_on_its_own
    result = deliver_directly(
      recipient_addresses: ['someone@elsewhere.com'],
      policy: mail_policy_for_test('mail_external_addresses' => '1',
                                   'mail_external_domains' => 'example.com')
    )

    assert_not result.ok?
    assert_equal :external_not_permitted, result.code
    assert_equal [], recording_mailer.sent
  end

  def test_an_address_outside_the_allowlist_is_refused
    with_settings_for_mail('mail_external_addresses' => '1',
                           'mail_external_domains' => 'example.com')

    with_engine do
      post :create, params: send_params(recipient_user_ids: [],
                                        recipient_addresses: 'someone@elsewhere.com')
    end

    assert_response :unprocessable_entity
    assert_equal 0, ActionMailer::Base.deliveries.length
  end

  # ---------------------------------------------------- guards an independent review's
  #                                                       mutations found untested
  #
  # Four survived deletion with the whole suite green. Each is driven at the DELIVERY
  # rather than through the controller, because that is where each lives and three are
  # unreachable from the controller (which refuses first) — which is precisely why they
  # were dead.

  # M9: `MAX_ATTACHMENT_BYTES`. An MTA does not care which button produced the message;
  # without this a 40 MB send is recorded as a success and bounces where nobody reads.
  def test_the_delivery_refuses_an_oversize_attachment
    # THE REGISTRY TAKES THE CLASS AND CALLS `.new` ITSELF (`render/registry.rb`), the same
    # way `FakeEngine` above is registered. Handing it an instance raises `NoMethodError:
    # undefined method 'new'` from inside `ReportRun#with_pdf`, three frames from the cause.
    big = Class.new do
      def capabilities
        []
      end

      def id
        'fake'
      end

      def render(_request)
        RedmineReporterDashboards::Render::Success.new(
          bytes: "%PDF-1.4\n#{'0' * (11 * 1024 * 1024)}\n%%EOF",
          engine: 'fake', engine_version: '1.0'
        )
      end
    end

    result = nil
    RedmineReporterDashboards::Render::Registry.isolated do
      RedmineReporterDashboards::Render::Registry.register(:fake, big)
      result = deliver_directly(recipient_users: [@colleague])
    end

    assert_not result.ok?
    assert_equal :attachments_too_large, result.code
    assert_equal [], recording_mailer.sent
  end

  # N3: THE "nothing survived parsing" BRANCH, which mutation testing showed unreachable
  # from the controller — `named_issue_ids` answers `nil` for a list that cleans away to
  # nothing, so the malformed check always fires first and this branch never ran.
  #
  # It is kept rather than deleted, and tested here rather than through the controller,
  # because it is the branch that decides "an empty list is not the whole scope". That is
  # the boundary the second blocker turned on, and `AdhocDelivery` is a separate object
  # whose contract must not assume its caller filtered. Untested it was a comment.
  def test_the_delivery_refuses_a_list_that_cleans_away_to_nothing
    result = with_engine do
      deliver_directly(recipient_users: [@colleague], issue_ids: ['  ', ''])
    end

    assert_not result.ok?
    assert_equal :issue_ids_malformed, result.code
    assert_equal [], recording_mailer.sent
  end

  # M11: the delivery's own "nobody to send to" guard. Unreachable through the controller,
  # which refuses first — so without this it was a guard no test could fail.
  def test_the_delivery_refuses_when_it_is_given_nobody
    result = with_engine { deliver_directly(recipient_users: [], recipient_addresses: []) }

    assert_not result.ok?
    assert_equal :no_recipients, result.code
  end

  # M12: a locked or address-less account is DROPPED by the delivery, not mailed. Same
  # person `Runner`'s identity check refuses to render as; mailing them their old team's
  # numbers is that leak from the other end.
  def test_the_delivery_drops_a_locked_recipient_rather_than_mailing_them
    @colleague.update_columns(status: User::STATUS_LOCKED)

    result = with_engine { deliver_directly(recipient_users: [User.find(@colleague.id)]) }

    assert_not result.ok?
    assert_equal :no_recipients, result.code
    assert_equal [], recording_mailer.sent
  end

  # M20: the caller's subject actually reaches the message. It survived deletion because
  # nothing asserted the Subject at all — and it is attacker-controlled text on an envelope
  # this installation signs, so both the use and the fallback are worth pinning.
  def test_the_subject_is_the_requesters_when_given_and_the_report_name_otherwise
    with_engine { post :create, params: send_params(subject: 'Monday numbers') }
    assert_equal 'Monday numbers', ActionMailer::Base.deliveries.last.subject

    ActionMailer::Base.deliveries.clear
    with_engine { post :create, params: send_params(subject: '   ') }
    assert_equal 'Report: Weekly', ActionMailer::Base.deliveries.last.subject
  end

  # THE RECIPIENT BOUND — CURATOR DECISION, §Findings S-20, taken 2026-08-08.
  #
  # It used to be every active account in the instance. It is now "may this person open a
  # report in THIS project", asked as `allowed_to?` rather than as a membership lookup:
  # §4.1 answers every who-may-do-what-here question with a role grant, and a
  # `Member.where(...)` would be a second, weaker vocabulary for the same question.
  #
  # Three cases, and the middle one is the whole point — a project MEMBER whose roles do
  # not carry the reports permission is refused, so this is genuinely a permission bound
  # and not a membership bound wearing a permission's name.
  def test_a_recipient_entitled_to_reports_here_is_accepted
    with_engine { post :create, params: send_params }

    assert_response :redirect
    assert_equal [@colleague.mail], ActionMailer::Base.deliveries.last.to
  end

  def test_a_recipient_outside_the_project_is_refused
    outsider = non_member_outsider

    with_engine { post :create, params: send_params(recipient_user_ids: [outsider.id.to_s]) }

    assert_response :unprocessable_entity
    assert_equal 0, ActionMailer::Base.deliveries.length
    assert_equal 0, MailSend.count, 'a refusal before any work must not consume the quota'
  end

  # THE CASE THAT SEPARATES A PERMISSION BOUND FROM A MEMBERSHIP BOUND. `@colleague` stays
  # a member throughout; only what their role may do changes.
  def test_a_member_without_the_reports_permission_is_refused
    reader_less = Role.create!(name: 'Reader-less', permissions: [:view_issues])
    Member.where(project_id: @project.id, user_id: @colleague.id).destroy_all
    Member.create!(project: @project, user: @colleague, roles: [reader_less])
    @colleague = User.find(@colleague.id)
    assert_not @colleague.allowed_to?(:view_reporter_dashboards_reports, @project),
               'the colleague must not be entitled, or this test proves nothing'

    with_engine { post :create, params: send_params }

    assert_response :unprocessable_entity
    assert_equal 0, ActionMailer::Base.deliveries.length
  end

  # M-1: AN ID THAT DOES NOT RESOLVE IS A REFUSAL, NOT A DROP.
  #
  # Found by an independent review: a locked account, a group id and a nonexistent id all
  # vanished from `User.active.where(id: …)`, the send proceeded, and the flash reported one
  # recipient for a request that named several. Locking is how Redmine offboards somebody,
  # so a stale compose form is the ordinary route to this.
  def test_a_locked_recipient_refuses_the_send_rather_than_being_dropped
    @colleague.update_columns(status: User::STATUS_LOCKED)
    other = User.active.where(id: @project.users.map(&:id)).where.not(id: @colleague.id).first
    skip 'the fixture needs a second active member' unless other

    with_engine do
      post :create, params: send_params(recipient_user_ids: [other.id.to_s,
                                                             @colleague.id.to_s])
    end

    assert_response :unprocessable_entity
    assert_equal 0, ActionMailer::Base.deliveries.length,
                 'the resolvable recipient was mailed while the locked one was dropped'
  end

  def test_a_nonexistent_recipient_id_refuses_the_send
    with_engine do
      post :create, params: send_params(recipient_user_ids: [@colleague.id.to_s, '999999'])
    end

    assert_response :unprocessable_entity
    assert_equal 0, ActionMailer::Base.deliveries.length
  end

  # A GROUP is a `Principal` and not a `User`, so it silently fell out of `User.active`.
  def test_a_group_id_refuses_the_send
    group = Group.first || Group.create!(lastname: 'Testers')

    with_engine do
      post :create, params: send_params(recipient_user_ids: [group.id.to_s])
    end

    assert_response :unprocessable_entity
    assert_equal 0, ActionMailer::Base.deliveries.length
  end

  # M-3: THE REQUESTER IS ALWAYS OFFERED, INCLUDING WHEN THEY ARE NOT A MEMBER.
  #
  # §4.1's `require: :loggedin` exists for exactly one flow — a logged-in non-member mailing
  # themselves a report they can already read — and the review measured that flow getting an
  # EMPTY picker with no empty state, because the list was members-only while the check is
  # permission-based.
  def test_the_picker_offers_the_requester_even_when_they_are_not_a_member
    Member.where(project_id: @project.id, user_id: @requester.id).destroy_all
    Role.non_member.update!(permissions: [:view_issues, :view_reporter_dashboards_reports,
                                          :mail_reporter_dashboards_reports])
    @project.update_columns(is_public: true)
    @requester = User.find(@requester.id)

    get :new, params: { project_id: @project.id, template_id: @template.id }

    assert_response :success
    assert_includes @controller.send(:recipient_choices).map(&:id), @requester.id
  end

  # M-2: THE PICKER'S COST MUST NOT SCALE WITH THE MEMBERSHIP.
  #
  # The first version asked `allowed_to?` per member, which the review measured at +2
  # queries each — 130 at 52 members — introduced in the commit whose stated purpose was
  # removing an N+1 one page over.
  def test_the_compose_form_costs_the_same_for_two_members_and_for_twenty
    get :new, params: { project_id: @project.id, template_id: @template.id }

    small = count_queries { get :new, params: { project_id: @project.id, template_id: @template.id } }
    18.times do |n|
      user = User.create!(login: "member#{n}", firstname: 'A', lastname: "Member#{n}",
                          mail: "member#{n}@example.com")
      Member.create!(project: @project, user: user, roles: [@role])
    end

    large = count_queries { get :new, params: { project_id: @project.id, template_id: @template.id } }

    assert_response :success
    assert_equal small, large,
                 "the compose form cost #{small} queries for 2 members and #{large} for 20"
  end

  # MUTATION TESTING FOUND BOTH OF THE NEXT TWO GAPS, and both are the same shape: with
  # every member of the fixture entitled, "filter the ineligible out" and "refuse when any
  # is ineligible" are indistinguishable, and so are "offer the entitled" and "offer
  # everyone". A member who is deliberately NOT entitled is what separates them.

  # P3: refusing ineligible recipients WHOLESALE, not dropping them from the list.
  #
  # Dropping survived deletion because a single ineligible recipient leaves the list empty
  # and falls into `:no_recipients` anyway. The MIXED request is the discriminator — one
  # colleague who may receive and one who may not — and dropping would mail the first while
  # telling the requester the send succeeded.
  def test_one_ineligible_recipient_refuses_the_whole_send
    stranger = member_without_reports_permission

    with_engine do
      post :create, params: send_params(recipient_user_ids: [@colleague.id.to_s,
                                                             stranger.id.to_s])
    end

    assert_response :unprocessable_entity
    assert_equal 0, ActionMailer::Base.deliveries.length,
                 'the eligible recipient was mailed while the ineligible one was dropped'
  end

  # P4: the picker really filters. It survived deletion because every member of the fixture
  # happened to be entitled, so `select` was a no-op and the example could not tell a
  # filtered list from an unfiltered one.
  def test_the_picker_omits_a_member_who_may_not_see_reports
    stranger = member_without_reports_permission

    get :new, params: { project_id: @project.id, template_id: @template.id }

    assert_response :success
    offered = @controller.send(:recipient_choices).map(&:id)
    assert_includes offered, @colleague.id, 'the entitled member must still be offered'
    assert_not_includes offered, stranger.id,
                        'the picker offers a member #create would refuse'
  end

  # AND THE REFUSAL SAYS WHY, as a sentence rather than as a symbol.
  def test_the_recipient_refusal_is_a_sentence
    with_engine do
      post :create, params: send_params(recipient_user_ids: [non_member_outsider.id.to_s])
    end

    message = flash.now[:error].to_s
    assert_not message.strip.empty?
    assert_not_includes message.downcase, 'translation missing'
    assert_not_includes message, 'recipients_not_permitted'
  end

  # THE PICKER AND THE CHECK CANNOT DRIFT, because both go through `may_receive_reports?`.
  # The picker is not the check (HANDOVER §1) — but one that offers what the check refuses
  # is a form answering 422 for no visible reason.
  def test_the_picker_offers_only_recipients_the_check_will_accept
    get :new, params: { project_id: @project.id, template_id: @template.id }

    assert_response :success
    offered = @controller.send(:recipient_choices)
    assert offered.any?, 'the picker must not be empty for this fixture'
    offered.each do |user|
      assert user.allowed_to?(:view_reporter_dashboards_reports, @project),
             "the picker offers #{user.login}, whom #create would refuse"
    end
  end


  # THE COLLAPSE, END TO END. Ticked box, empty allowlist: no external address is accepted.
  def test_an_empty_allowlist_refuses_every_external_address_even_when_enabled
    with_settings_for_mail('mail_external_addresses' => '1', 'mail_external_domains' => '')

    with_engine do
      post :create, params: send_params(recipient_user_ids: [],
                                        recipient_addresses: 'someone@example.com')
    end

    assert_response :unprocessable_entity
    assert_equal 0, ActionMailer::Base.deliveries.length
  end

  # ------------------------------------------------------------------ the rate limit

  def test_the_rate_limit_refuses_once_it_is_reached
    with_settings_for_mail('mail_rate_limit' => '1')

    with_engine { post :create, params: send_params }
    assert_response :redirect
    assert_equal 1, ActionMailer::Base.deliveries.length

    with_engine { post :create, params: send_params }
    assert_response :unprocessable_entity
    assert_equal 1, ActionMailer::Base.deliveries.length
  end

  # THE LIMIT COUNTS ATTEMPTS, NOT SUCCESSES, and this is the example that separates the
  # two. A failing render costs the worker exactly what a working one does, so a limit that
  # only counted completed sends would not bound the cost of a template that fails.
  #
  # THE FAILURE HAS TO BE ONE THAT GOT AS FAR AS RENDERING, and the first version of this
  # test used "no recipients" and went green for the wrong reason — that refusal happens in
  # the controller BEFORE the row is claimed, so it consumed nothing and the second send
  # succeeded. That is the intended split and the test below asserts it directly: a request
  # refused before any work is done must not consume the quota it was refused by, or a
  # rate-limited user can never recover.
  def test_a_render_failure_still_counts_against_the_limit
    with_settings_for_mail('mail_rate_limit' => '1')
    @template.update_columns(source: 'nonsense')

    post :create, params: send_params
    assert_response :unprocessable_entity
    assert_equal 1, MailSend.count, 'a render failure must still be audited'

    @template.update_columns(source: 'issues')
    with_engine { post :create, params: send_params }

    assert_response :unprocessable_entity
    assert_equal 0, ActionMailer::Base.deliveries.length
  end

  # A REFUSED REQUEST MUST NOT CONSUME THE QUOTA IT WAS REFUSED BY, or a rate-limited user
  # can never recover: every attempt would add a row and push the window out.
  def test_a_rate_limited_request_writes_no_audit_row
    with_settings_for_mail('mail_rate_limit' => '1')
    with_engine { post :create, params: send_params }
    before = MailSend.count

    with_engine { post :create, params: send_params }

    assert_equal before, MailSend.count
  end

  def test_a_zero_limit_switches_ad_hoc_mail_off
    with_settings_for_mail('mail_rate_limit' => '0')

    with_engine { post :create, params: send_params }

    assert_response :unprocessable_entity
    assert_equal 0, ActionMailer::Base.deliveries.length
  end

  # ------------------------------------------------------------------ failures

  def test_a_send_with_no_recipient_is_refused_and_mails_nobody
    with_engine do
      post :create, params: send_params(recipient_user_ids: [])
    end

    assert_response :unprocessable_entity
    assert_equal 0, ActionMailer::Base.deliveries.length
  end

  # FR-61's last clause: "a render failure produces a failure notice, never a mail with a
  # broken attachment." Nobody is mailed at all — the requester is standing here and reads
  # the diagnostics panel, which is the notice.
  def test_a_render_failure_mails_nobody_and_shows_the_diagnostic
    @template.update_columns(content: '{% sql_aggregate %}{% endsql_aggregate %}',
                             source: 'nonsense')

    post :create, params: send_params

    assert_response :unprocessable_entity
    assert_equal 0, ActionMailer::Base.deliveries.length
    row = MailSend.order(:id).last
    assert_equal MailSend::STATUS_FAILED, row.status
  end

  private

  # ON `pref`, NOT ON `users`. Redmine keeps the zone in `UserPreference` and `User#time_zone`
  # MEMOISES it, so the row has to be written before the request loads its own copy of the
  # user — which it does, from the database, which is why writing the test's instance is not
  # enough on its own.
  def set_requester_time_zone(zone)
    @requester.pref.update!(time_zone: zone)
    @requester.reload
  end

  # The `YYYY-MM-DD` that `attachment_base_name` put in the filename of the message that was
  # actually delivered. Read off the message rather than off the method, because the filename
  # is what the recipient sees and the method is an implementation detail.
  def attachment_date
    assert_response :redirect
    mail = ActionMailer::Base.deliveries.last
    assert mail, 'nothing was delivered'
    name = mail.attachments.first&.filename.to_s
    assert_match(/-(\d{4}-\d{2}-\d{2})\.pdf\z/, name, "unexpected attachment name #{name.inspect}")

    name[/-(\d{4}-\d{2}-\d{2})\.pdf\z/, 1]
  end

  # A mailer that records instead of sending, so a delivery-level example can assert that
  # NOTHING went out. `ActionMailer::Base.deliveries` cannot distinguish "refused" from
  # "the mailer was never reached", and three of the guards below are about the second.
  def recording_mailer
    @recording_mailer ||= Class.new do
      class << self
        def sent
          @sent ||= []
        end

        def deliver_adhoc_report(*)
          sent << :user
        end

        def deliver_adhoc_report_to_address(*)
          sent << :address
        end
      end
    end
  end

  # Drives `AdhocDelivery` directly, with a claimed audit row and a recording mailer.
  #
  # Several of its guards are UNREACHABLE through the controller, which refuses first — so
  # through the controller they are a second mechanism for a property the first one already
  # holds, and mutation testing showed four of them dead. The delivery is a separate object
  # with its own contract; this is what makes that contract testable.
  def deliver_directly(recipient_users: [], recipient_addresses: [], policy: nil, **rest)
    row = MailSend.claim(author_id: @requester.id, project_id: @project.id,
                         template_id: @template.id, created_at: Time.now)

    RedmineReporterDashboards::Reporting::AdhocDelivery
      .new(mailer: recording_mailer, policy: policy || mail_policy_for_test)
      .call(template: @template, actor: @requester, project: @project, mail_send: row,
            recipient_users: recipient_users, recipient_addresses: recipient_addresses,
            **rest)
  end

  # BRACED, and HANDOVER §1 is why: `from_settings(settings, logger: nil)` declares a
  # keyword parameter, so a trailing BARE hash binds to `logger:` and the method is called
  # with no positional argument at all. It cost T-16 two rounds in two files.
  def mail_policy_for_test(overrides = {})
    RedmineReporterDashboards::Reporting::MailPolicy
      .from_settings({ 'mail_external_addresses' => '0',
                       'mail_external_domains' => '' }.merge(overrides))
  end

  # One audited send with one recipient, without going through the controller — the page is
  # what is being measured, not the send.
  def seed_audit_row
    row = MailSend.claim(author_id: @requester.id, project_id: @project.id,
                         template_id: @template.id, template_name: 'Weekly',
                         created_at: Time.now)
    MailSendRecipient.create!(mail_send_id: row.id, user_id: @colleague.id,
                              created_at: Time.now)
    row
  end

  # Counts SELECTs, ignoring the noise every Rails version emits differently.
  #
  # HANDOVER §1: resolve anything you need into a local BEFORE opening the counter — a `let`
  # or a lazy association dereferenced inside the block is counted as part of the subject.
  def count_queries(&block)
    count = 0
    counter = lambda do |_name, _start, _finish, _id, payload|
      next if %w[CACHE SCHEMA TRANSACTION].include?(payload[:name])

      count += 1
    end
    ActiveSupport::Notifications.subscribed(counter, 'sql.active_record', &block)
    count
  end

  # A MEMBER of this project whose role does not carry the reports permission. The
  # discriminator between a permission bound and a membership bound, and between refusing
  # and filtering — see the two tests above, both of which exist because a mutation
  # survived without it.
  def member_without_reports_permission
    stranger = non_member_outsider
    reader_less = Role.create!(name: 'Reader-less', permissions: [:view_issues])
    Member.create!(project: @project, user: stranger, roles: [reader_less])
    stranger = User.find(stranger.id)
    @project.reload
    assert_not stranger.allowed_to?(:view_reporter_dashboards_reports, @project),
               'the stranger must be a member and still not entitled'
    stranger
  end

  # An active, non-admin account that is NOT entitled to reports here. Asserted rather than
  # assumed: an "outsider" who turns out to be entitled would make every refusal test below
  # pass for the wrong reason — the same trap the invisible-issue helper exists for.
  def non_member_outsider
    outsider = User.active.where(admin: false)
                   .where.not(id: @project.users.map(&:id))
                   .where.not(id: User.anonymous.id).order(:id).first
    assert outsider, 'the fixture set must contain an active non-admin non-member'
    assert_not outsider.allowed_to?(:view_reporter_dashboards_reports, @project),
               "#{outsider.login} is already entitled, so this test proves nothing"
    outsider
  end

  # A PRIVATE issue in THIS project, authored by somebody else.
  #
  # --- WHY IT IS BUILT HERE RATHER THAN PICKED OUT OF THE FIXTURES ---
  #
  # The first version took "an issue in another project" and the assertion below caught it:
  # fixture issue 6 is in a PUBLIC project, so `Issue.visible(@requester)` includes it and
  # the refusal test would have gone green whether or not the refusal worked. That is the
  # "what would still pass if the rule were deleted" question T-23's actor matrix exists
  # to ask, and it is also HANDOVER §1's warning about building a fixture on the ABSENCE of
  # rows — which fixture sets another test class declared is not something this file
  # controls.
  #
  # A private issue with `issues_visibility = 'default'` is invisible by a rule the test
  # sets itself: not author, not assignee, and no `view_private_issues`. The assertion is
  # kept anyway, because a fixture that stops discriminating must fail loudly rather than
  # quietly prove nothing.
  def issue_the_requester_cannot_see
    @role.issues_visibility = 'default'
    @role.save!
    @requester = User.find(@requester.id)

    hidden = Issue.generate!(project: @project, author: User.find(1), is_private: true,
                             subject: 'not for you')

    assert_not Issue.visible(@requester).exists?(hidden.id),
               "issue #{hidden.id} is visible to the requester, so this test proves nothing"
    hidden
  end
end

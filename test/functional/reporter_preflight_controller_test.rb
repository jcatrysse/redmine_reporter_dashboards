# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

# T-14 — the render preflight for an administrator. Since round 4 (point 5) it has no page
# of its own: `run` checks the engine, keeps the result (`PreflightStatus`) and returns to
# the plugin settings' PDF tab, which shows it; `show` sends an old bookmark there. The
# tests of what the tab shows are in `PluginSettingsPreflightTest` below, those of the
# authoring audit (which moved to Administration » Reports) in `AdminOverviewAuthoringAuditTest`.
#
# --- WHAT THIS IS ACTUALLY FOR ---
#
# `Render::Preflight` and `Render::PreflightCommand` have their own specs and they cover
# the checks and the exit codes. Nothing here re-tests those. What only a functional
# test can reach is the part that is about being a Redmine page: WHO may open it, what
# each HTTP verb does, and whether a broken engine produces a diagnostic or a 500.
#
# --- THE ENGINE IS ALWAYS A FAKE HERE ---
#
# The real adapters register themselves at boot, and this suite runs on a CI box with
# no browser. A test that let them through would either launch Chromium in a functional
# test or — worse — pass because it did not. `Registry.isolated` swaps the map and puts
# it back; `reset!` without the restore already caused one random-seed failure in this
# repository, which is why the isolating form exists.
class ReporterPreflightControllerTest < ActionController::TestCase
  tests ReporterPreflightController

  fixtures :projects, :users, :roles, :members, :member_roles, :enabled_modules

  Render = RedmineReporterDashboards::Render

  # An adapter class, because that is what the Registry maps an id to and what the
  # controller news up. It renders nothing: every example here stubs the Preflight or
  # asserts on a failure, so no fake ever has to imitate a browser.
  class StubAdapter
    def id
      :stub
    end

    def version
      'stub-1'
    end

    def capabilities
      Render::Capabilities::ALL
    end

    def render(_request)
      Render::Success.new(bytes: "%PDF-1.4\n#{'x' * 2000}\n%%EOF\n", engine: :stub,
                          engine_version: 'stub-1')
    end
  end

  class UnstartableAdapter
    def initialize
      raise Errno::ENOENT, 'chromium'
    end
  end

  # Counts on the CLASS, because the controller constructs its own instance and the test
  # never sees it.
  class ClosingAdapter < StubAdapter
    class << self
      attr_accessor :shutdowns
    end
    self.shutdowns = 0

    def shutdown
      self.class.shutdowns += 1
    end
  end

  class BrokenShutdownAdapter < StubAdapter
    def shutdown
      raise IOError, 'the browser would not stop'
    end
  end

  PDF_TAB = '/settings/plugin/redmine_reporter_dashboards?tab=pdf'

  def setup
    @admin = User.find_by!(login: 'admin')
    @user = User.find_by!(login: 'jsmith')
    @status_dir = Dir.mktmpdir('rrd-preflight')
    RedmineReporterDashboards::PreflightStatus.stubs(:path).returns(Pathname.new(@status_dir).join('preflight.json'))
  end

  def teardown
    FileUtils.rm_rf(@status_dir)
  end

  # What `run` kept for the status line.
  def recorded
    RedmineReporterDashboards::PreflightStatus.last&.reports
  end

  def with_engine(id, adapter)
    Render::Registry.isolated do
      Render::Registry.register(id, adapter)
      yield
    end
  end

  # ---- authorization, per action (G5) -------------------------------------
  #
  # Both actions, not "the admin layout implies it". An administrator-only diagnostic
  # that starts a subprocess is exactly the action where an inherited check is not good
  # enough.

  # Round 4, point 5: the preflight has no Administration menu item any more.
  def test_the_preflight_has_no_administration_menu_item
    assert_nil Redmine::MenuManager.items(:admin_menu).detect { |i| i.name == :reporter_dashboards_preflight }
  end

  def test_show_redirects_an_anonymous_visitor_to_login
    get :show

    assert_response :redirect
    assert_match(/login/, response.redirect_url)
  end

  def test_show_is_forbidden_for_a_signed_in_non_admin
    @request.session[:user_id] = @user.id
    get :show

    assert_response :forbidden
  end

  def test_run_is_forbidden_for_a_signed_in_non_admin
    @request.session[:user_id] = @user.id
    post :run

    assert_response :forbidden
  end

  def test_run_redirects_an_anonymous_visitor_to_login
    post :run

    assert_response :redirect
    assert_match(/login/, response.redirect_url)
  end

  # A non-admin must not reach the engine even if authorization were to change shape:
  # the observable is that nothing was constructed at all.
  def test_a_non_admin_never_reaches_an_engine
    @request.session[:user_id] = @user.id

    with_engine(:stub, UnstartableAdapter) do
      post :run

      assert_response :forbidden
    end
  end

  # ---- what each verb does ------------------------------------------------

  # An old bookmark lands on the PDF tab, and a GET runs nothing.
  def test_show_sends_an_old_bookmark_to_the_pdf_tab_and_runs_nothing
    @request.session[:user_id] = @admin.id

    with_engine(:stub, UnstartableAdapter) do
      get :show

      assert_redirected_to PDF_TAB
      assert_nil recorded
    end
  end

  def test_post_runs_the_preflight_and_renders_a_row_per_check
    @request.session[:user_id] = @admin.id

    report = Render::Preflight::Report.new(
      engine_id: :stub, engine_version: 'stub-1', duration_ms: 12,
      checks: [Render::Preflight::Check.new(id: :engine, title: 't', state: :pass,
                                            detail: 'ok', duration_ms: 3),
               Render::Preflight::Check.new(id: :footer, title: 't', state: :fail,
                                            detail: 'no page number found', duration_ms: 4)]
    )
    Render::Preflight.any_instance.stubs(:run).returns(report)

    with_engine(:stub, StubAdapter) do
      post :run

      assert_redirected_to PDF_TAB
      assert_equal 1, recorded.length
      assert_equal %w[ok no\ page\ number\ found], recorded.first.checks.map(&:detail)
      assert_equal [:pass, :fail], recorded.first.checks.map(&:state)
    end
  end

  # THE MOST LIKELY REAL RESULT, and it must be a diagnostic rather than an error page.
  # An administrator on a box with no browser learns "the engine could not be started",
  # which is the answer; a 500 tells them the plugin is broken, which is not.
  def test_an_engine_that_cannot_start_is_a_failed_check_not_a_500
    @request.session[:user_id] = @admin.id

    with_engine(:stub, UnstartableAdapter) do
      post :run

      assert_redirected_to PDF_TAB
      assert_equal 1, recorded.length
      assert_equal [:engine], recorded.first.checks.map(&:id)
      assert_equal :fail, recorded.first.checks.first.state
      assert_match(/chromium/, recorded.first.checks.first.detail)
    end
  end

  # A DIAGNOSTIC MUST NOT LEAK THE RESOURCE IT DIAGNOSES. A fresh adapter is constructed
  # per request and the Chromium one owns a process pool that starts a browser. Without
  # the controller's `ensure`, an administrator who clicks the button three times leaves
  # three browsers running for the lifetime of the web worker.
  def test_the_engine_is_shut_down_after_every_run
    @request.session[:user_id] = @admin.id
    ClosingAdapter.shutdowns = 0

    with_engine(:stub, ClosingAdapter) do
      post :run
      assert_redirected_to PDF_TAB
      post :run
      assert_redirected_to PDF_TAB
    end

    assert_equal 2, ClosingAdapter.shutdowns
  end

  # The report is already built by the time shutdown runs. Losing it to a cleanup error
  # would be the worst possible trade — the administrator gets a 500 instead of the
  # answer they asked for.
  def test_a_shutdown_that_raises_does_not_lose_the_report
    @request.session[:user_id] = @admin.id

    with_engine(:stub, BrokenShutdownAdapter) do
      post :run

      assert_redirected_to PDF_TAB
      assert_equal 1, recorded.length
    end
  end

  # ---- the engine selector (§Findings E-27 row 6) -------------------------
  #
  # Before this parameter existed, an engine that needs a service could not be diagnosed
  # from this page at all: the deferral always applied, and its remediation named a rake
  # variable — an instruction the one reader this page exists for has no shell to follow.

  # "Check again" names no engine: it checks the engine the reports use, the saved setting.
  def test_check_again_checks_the_engine_in_use
    @request.session[:user_id] = @admin.id
    original = Setting.send(:plugin_redmine_reporter_dashboards)
    Setting.send(:plugin_redmine_reporter_dashboards=, original.merge('render_engine' => 'stub'))

    suite = mock('suite')
    suite.stubs(:reports).returns([])
    Render::Registry.isolated do
      Render::Registry.register(:stub, StubAdapter)
      Render::Registry.register(:other, StubAdapter)
      Render::PreflightSuite.expects(:new).with { |args| args[:engine_ids] == 'stub' }.returns(suite)

      post :run
    end

    assert_redirected_to PDF_TAB
  ensure
    Setting.send(:plugin_redmine_reporter_dashboards=, original)
  end

  def test_naming_an_engine_runs_only_that_engine
    @request.session[:user_id] = @admin.id
    report = Render::Preflight::Report.new(
      engine_id: :stub, engine_version: 'stub-1', duration_ms: 12,
      checks: [Render::Preflight::Check.new(id: :engine, title: 't', state: :pass,
                                            detail: 'ok', duration_ms: 3)]
    )
    Render::Preflight.any_instance.stubs(:run).returns(report)

    Render::Registry.isolated do
      Render::Registry.register(:stub, StubAdapter)
      Render::Registry.register(:other, StubAdapter)

      post :run, params: { engine: 'stub' }

      assert_redirected_to PDF_TAB
      assert_equal 1, recorded.length
    end
  end

  # The registry lookup is the validation. A hand-crafted POST naming an engine that does
  # not exist — or a value that names nothing at all — must be an error an administrator
  # can read, never a 500 and never a silent run of the default set (the row-8 sin one
  # surface up).
  def test_an_unknown_engine_name_is_an_error_message_not_a_500
    @request.session[:user_id] = @admin.id

    with_engine(:stub, StubAdapter) do
      post :run, params: { engine: 'gotenbrg' }

      assert_redirected_to PDF_TAB
      assert_nil recorded
      assert_equal I18n.t(:text_reporter_preflight_unknown_engine, engines: 'stub'),
                   flash[:error]
    end
  end

  def test_a_blank_but_given_engine_name_is_the_same_error
    @request.session[:user_id] = @admin.id

    with_engine(:stub, StubAdapter) do
      post :run, params: { engine: '  ' }

      assert_redirected_to PDF_TAB
      assert_nil recorded
      assert_not_nil flash[:error]
    end
  end

  # Nothing may be constructed from the parameter: an unknown name must be refused
  # before any adapter is newed up, or the parameter is a way to make the server do
  # work on unvalidated input.
  def test_an_unknown_engine_name_constructs_no_adapter
    @request.session[:user_id] = @admin.id

    with_engine(:stub, UnstartableAdapter) do
      post :run, params: { engine: 'gotenbrg' }

      assert_redirected_to PDF_TAB
      # UnstartableAdapter raises on construction, and a constructed adapter becomes a
      # failed :engine check — so nothing recorded proves nothing ran.
      assert_nil recorded
    end
  end

  # FR-27 — THE INSTALLATION'S SELECTED ENGINE REACHES THE SUITE FROM HERE.
  #
  # `PreflightSuite` may not read a `Setting` (mechanism E5; `render/**` is gated), so the
  # selection arrives as a port that THIS controller fills. A port a caller forgets is the
  # defect an independent review already found once in this plugin (`asset_resolver:`), and
  # its signature is invisible from the outside: the page renders identically either way and
  # only a deferred engine's skip row moves.
  #
  # So the claim is asserted about the CONSTRUCTOR — HANDOVER §1's rule for exactly this
  # shape — and in BOTH directions, because `expects` with a matcher passes against a caller
  # that never constructs one at all.
  def test_the_installations_selected_engine_is_handed_to_the_suite
    @request.session[:user_id] = @admin.id
    original = Setting.send(:plugin_redmine_reporter_dashboards)
    Setting.send(:plugin_redmine_reporter_dashboards=,
                 original.merge('render_engine' => 'chromium_cdp'))

    suite = mock('suite')
    suite.stubs(:reports).returns([])
    Render::PreflightSuite.expects(:new)
                          .with { |args| args[:selected_engine_id] == 'chromium_cdp' }
                          .returns(suite)

    post :run

    assert_redirected_to PDF_TAB
  ensure
    Setting.send(:plugin_redmine_reporter_dashboards=, original)
  end

  def test_no_selection_hands_the_suite_nothing_to_prefer
    @request.session[:user_id] = @admin.id

    suite = mock('suite')
    suite.stubs(:reports).returns([])
    Render::PreflightSuite.expects(:new)
                          .with { |args| args[:selected_engine_id].nil? }
                          .returns(suite)

    post :run

    assert_redirected_to PDF_TAB
  end

  # Not a blank page. "Nothing can render at all" is the most alarming answer this page
  # has, so it has to be the loudest — a green-looking empty page is the failure mode
  # this repository keeps rediscovering.
  def test_no_registered_engine_is_recorded_as_nothing_verified
    @request.session[:user_id] = @admin.id

    Render::Registry.isolated do
      post :run

      assert_redirected_to PDF_TAB
      assert_equal [], recorded
    end
  end

  # ---- I18n (§10) ---------------------------------------------------------

  # The view is keyed on `Check#id`, so a check the render layer gained and the locale
  # files did not would render its English title in a Russian UI. Asserted here rather
  # than trusted, because the fallback is silent by design.
  # READ OFF THE RENDER LAYER, not typed out here. A hand-written list is a list that
  # stops matching the day somebody adds a check, and the symptom is an English title
  # in a Russian UI — which the fallback makes silent by design.
  def test_every_check_id_the_preflight_can_emit_has_a_label
    # DERIVED, and the previous version was not: it hand-wrote
    # `DOCUMENT_CHECKS.keys + %i[engine degradations]` directly under a comment saying not
    # to, and T-34's seven new ids went to the admin page unlabelled while this stayed
    # green. `emittable_check_ids` asks the registry, so an adapter that adds a check adds
    # it here too.
    emitted = Render::PreflightSuite.emittable_check_ids

    assert_equal [], emitted - ReporterPreflightHelper::CHECK_LABELS.keys,
                 'a check the render layer emits has no locale key'
    assert_equal [], ReporterPreflightHelper::CHECK_LABELS.keys - emitted,
                 'a locale key names a check the render layer no longer emits'
  end

  def test_every_state_has_a_label_and_a_distinct_class
    assert_equal Render::Preflight::STATES.sort,
                 ReporterPreflightHelper::STATE_LABELS.keys.sort

    classes = ReporterPreflightHelper::STATE_CLASSES
    assert_equal Render::Preflight::STATES.sort, classes.keys.sort
    # `expected_failure` must not look like `fail`: give them one colour and the
    # failure that matters gets ignored along with the one that does not.
    refute_equal classes[:fail], classes[:expected_failure]
  end

  def test_every_key_the_page_uses_exists_in_every_locale
    keys = ReporterPreflightHelper::CHECK_LABELS.values +
           ReporterPreflightHelper::STATE_LABELS.values +
           [:label_reporter_preflight, :button_reporter_preflight_check_again,
            :text_reporter_preflight_never, :label_reporter_preflight_details,
            :text_reporter_preflight_no_engine, :text_reporter_preflight_ok,
            :text_reporter_preflight_problems, :text_reporter_preflight_incomplete,
            :label_reporter_preflight_engine_version, :label_reporter_preflight_duration,
            :label_reporter_preflight_duration_ms, :label_reporter_preflight_json,
            :text_reporter_preflight_json,
            :label_reporter_preflight_state, :label_reporter_preflight_check,
            :label_reporter_preflight_detail,
            :text_reporter_preflight_unknown_engine]

    SHIPPED_LOCALES.each do |locale|
      ::I18n.with_locale(locale) do
        keys.each do |key|
          value = ::I18n.t(key, default: nil)
          assert value.present?, "#{locale}.yml is missing #{key}"
          refute_match(/translation missing/i, value.to_s)
        end
      end
    end
  end

  # THE NINE VALUES, BY EQUALITY — and the round that reworded them shipped a guard for
  # exactly ONE of them.
  #
  # `test_the_deferral_row_does_not_tell_an_installation_it_chose_nothing` renders one page
  # in one language, and the commit that added it claimed all nine were "pinned by an
  # assertion on the rendered <td>". A review reverted the eight non-English values to their
  # old wording — *"this install has not chosen it"*, false for an installation whose stored
  # selection names an engine that is no longer registered — and measured the whole repository
  # staying green: rspec 2674/0, minitest 921 runs/0, nine gate scripts OK. So eight ninths of
  # the sentence an administrator reads was unguarded by the fix that exists to guard it, which
  # is the same defect one scale up: the test above asserts these keys EXIST, and existence was
  # never the thing that was wrong.
  #
  # EQUALITY AND NOT A MATCHER, for the same reason three English sentences in this change are
  # pinned by equality: a keyword guard passes a rewording of the same falsehood, and these are
  # the values a native reader has not checked yet — so they are the ones most likely to be
  # silently "improved" back. Any deliberate rewording updates this table, which is the point.
  # DERIVED ONCE AND SHARED, because the round that introduced the table below wrote a comment
  # condemning hand-written locale lists sixty lines under one — `%w[de en es hu it pl pt-BR ru
  # zh]`, in the test whose whole promise is "every key the page uses exists in every locale".
  # A review measured the consequence: a tenth locale file carrying ONE key passed that test.
  SHIPPED_LOCALES = Dir[File.expand_path('../../config/locales/*.yml', __dir__)]
                    .map { |f| File.basename(f, '.yml') }.sort.freeze

  DEFERRAL_LABEL = {
    'de' => 'Die Render-Engine benötigt einen Dienst und ist nicht die gewählte Engine ' \
            'dieser Installation',
    'en' => "The render engine needs a service and it is not this installation's selected " \
            'engine',
    'es' => 'El motor de renderizado necesita un servicio y no es el motor elegido de esta ' \
            'instalación',
    'fr' => 'Le moteur de rendu nécessite un service et n\'est pas le moteur retenu pour ' \
            'cette installation',
    'hu' => 'A renderelő motor szolgáltatást igényel, és nem ez a telepítés ' \
            'kiválasztott motorja',
    'it' => 'Il motore di rendering richiede un servizio e non è il motore scelto per ' \
            'questa installazione',
    'nl' => 'De render-engine heeft een dienst nodig en is niet de geselecteerde engine ' \
            'van deze installatie',
    'pl' => 'Silnik renderujący wymaga działania osobnej usługi renderowania i nie ' \
            'jest wybranym silnikiem tej instalacji',
    'pt' => 'O motor de rendição precisa de um serviço e não é o motor selecionado ' \
            'nesta instalação',
    'pt-BR' => 'O mecanismo de renderização precisa de um serviço e não é o mecanismo ' \
               'escolhido desta instalação',
    'ru' => 'Механизму рендеринга нужна служба, и он не является выбранным механизмом ' \
            'этой установки',
    'zh' => '渲染引擎需要一项服务，且不是此安装选择的引擎'
  }.freeze

  # COLLECTED, NOT ABORTED ON THE FIRST. A review reverted all eight non-English values and
  # this loop reported only `de`; the other seven were invisible, so an eight-locale regression
  # would have cost eight edit-run cycles to see.
  def test_the_deferral_label_says_the_same_true_thing_in_every_locale
    wrong = DEFERRAL_LABEL.each_with_object({}) do |(locale, expected), acc|
      actual = ::I18n.with_locale(locale) do
        ::I18n.t(:label_reporter_preflight_check_engine_not_selected)
      end
      acc[locale] = actual unless actual == expected
    end

    assert_equal({}, wrong,
                 'these locales no longer say the deferral is about THIS engine not being ' \
                 'the selected one')
  end

  # AND THE TABLE ABOVE COVERS EVERY LOCALE THE PLUGIN SHIPS, derived rather than typed — a
  # hand-written list is a list that stops matching the day somebody adds a language, which is
  # how eight of nine went unguarded in the first place.
  def test_the_deferral_label_table_covers_every_shipped_locale
    assert_equal SHIPPED_LOCALES, DEFERRAL_LABEL.keys.sort
  end

  # Every key the section renders exists in every locale the plugin ships. An absent key
  # falls back to English silently, which reads as a bug to a Russian administrator and
  # hides the gap from review (CLAUDE.md §10).
  AUDIT_KEYS = %i[
    label_reporter_authoring_audit
    text_reporter_authoring_audit_intro
    text_reporter_authoring_audit_none
    label_reporter_authoring_audit_role
    label_reporter_authoring_audit_base
    label_reporter_authoring_audit_own
    label_reporter_authoring_audit_verdict
    text_reporter_authoring_audit_both
    text_reporter_authoring_audit_only_base
    text_reporter_authoring_audit_only_own
    text_reporter_authoring_audit_builtin
  ].freeze

  def test_every_audit_key_is_translated_in_every_shipped_locale
    missing = []
    SHIPPED_LOCALES.each do |locale|
      AUDIT_KEYS.each do |key|
        value = ::I18n.t(key, locale: locale, default: '')
        missing << "#{locale}.#{key}" if value.to_s.strip.empty?
      end
    end

    assert_equal [], missing, 'these locale keys are missing or empty'
  end

  # AND THE VALUES ARE ACTUALLY TRANSLATED, not the English string pasted in nine times.
  # §10 forbids that explicitly, and a parity check on key PRESENCE cannot see it.
  def test_the_audit_heading_is_not_the_english_string_in_every_locale
    english = ::I18n.t(:label_reporter_authoring_audit, locale: 'en')
    untranslated = (SHIPPED_LOCALES - ['en']).select do |locale|
      ::I18n.t(:label_reporter_authoring_audit, locale: locale) == english
    end

    assert_equal [], untranslated, 'these locales carry the English heading verbatim'
  end
end

# Round 4, point 5: the authoring audit moved from the preflight page to Administration »
# Reports, beside the templates it is about. The same tests, on that page.
class AdminOverviewAuthoringAuditTest < ActionController::TestCase
  tests ReporterDashboards::AdminOverviewController

  fixtures :projects, :users, :roles, :members, :member_roles, :enabled_modules

  def setup
    @admin = User.find_by!(login: 'admin')
  end

  # --- T-27 · THE UPGRADE DIAGNOSTIC ------------------------------------------------
  #
  # `spec/permissions/authoring_audit_spec.rb` owns the RULES and runs without a
  # database. What only a functional test can reach is the half that is about being a
  # Redmine page: that it reads REAL `Role` rows, that it renders on Administration »
  # Reports (where it moved from the preflight page in round 4) and that it is behind
  # `require_admin` like everything else there.
  #
  # These use real roles from the fixtures rather than stubs, because the thing being
  # checked is precisely that `Role#permissions` round-trips through ActiveRecord's
  # serialized column the way the audit expects. A stubbed role would assert nothing
  # about that.

  BASE_AUTHORING = RedmineReporterDashboards::Permissions::AuthoringAudit::BASE_AUTHORING.first

  def test_the_audit_lists_a_role_holding_the_base_plugin_authoring_permission
    @request.session[:user_id] = @admin.id
    role = Role.find(1)
    role.permissions = [BASE_AUTHORING]
    role.save!

    get :index

    assert_response :success
    rows = assigns(:authoring_audit)
    assert_equal [role.name], rows.map(&:role_name)
    assert rows.first.only_base?, 'holds theirs and not ours'
    # The permission NAME is on the page: "Manager holds authoring" is not actionable
    # and the identifier is what an administrator greps for.
    assert_select 'td', text: BASE_AUTHORING.to_s
  end

  # THE `Accept:` CASE: A ROLE THAT HOLDS OURS AND NOT THEIRS.
  #
  # Core's `DefaultData::Loader` grants Manager every setable permission on a fresh
  # install, so this is the shape an install arrives in without anybody choosing it —
  # and this page is the only thing that says so.
  def test_the_audit_lists_a_role_holding_ours_and_not_theirs
    @request.session[:user_id] = @admin.id
    role = Role.find(1)
    role.permissions = [:add_reporter_dashboards_templates]
    role.save!

    get :index

    rows = assigns(:authoring_audit)
    assert_equal [role.name], rows.map(&:role_name)
    assert rows.first.only_own?, 'holds ours and not theirs'
    assert_select 'td', text: 'add_reporter_dashboards_templates'
  end

  # UX-36 — the old plugin's column only where a role still holds its permission.
  def test_the_base_plugin_column_is_shown_only_when_a_role_holds_its_permission
    @request.session[:user_id] = @admin.id
    role = Role.find(1)
    role.permissions = [:add_reporter_dashboards_templates]
    role.save!

    get :index
    assert_select 'th', text: I18n.t(:label_reporter_authoring_audit_base), count: 0

    role.permissions = [:add_reporter_dashboards_templates, BASE_AUTHORING]
    role.save!
    get :index
    assert_select 'th', text: I18n.t(:label_reporter_authoring_audit_base)
  end

  # THE `Accept:` CASE: THE BASE PLUGIN IS ABSENT — "the list is empty, not an error".
  #
  # Absence is not asked of the plugin registry, which is the decision T-27 owed: a
  # grant outlives the plugin that registered it, so the audit reads the permission
  # tables and nothing else. Here no role holds either side, and the page must say so in
  # a sentence rather than render a blank region.
  # DECISION 10 (2026-12-12), D3 REVERSED: the permission LABELS no longer say "executes
  # server-side code", so this page is where the full statement lives. It must say, in words,
  # that the permission to write a template is the permission to run code, and it must list
  # the roles that hold one.
  def test_the_page_states_the_full_authoring_warning_and_lists_the_roles_holding_it
    role = Role.find(1)
    role.add_permission!(:add_reporter_dashboards_templates)
    @request.session[:user_id] = @admin.id

    get :index

    assert_response :success
    assert_select 'p', text: I18n.t(:text_reporter_authoring_audit_intro, locale: 'en')
    assert_match(/permission to run code/, I18n.t(:text_reporter_authoring_audit_intro, locale: 'en'))
    assert_select 'table.list td', text: /#{Regexp.escape(role.name)}/
  end

  def test_the_audit_is_an_empty_sentence_when_no_role_holds_authoring
    @request.session[:user_id] = @admin.id
    Role.all.each do |role|
      role.permissions = [:view_issues]
      role.save!
    end

    get :index

    assert_response :success
    assert_equal [], assigns(:authoring_audit)
    # `locale:` NAMED, not inherited. `I18n.t` with no locale reads whatever the previous
    # request left `I18n.locale` at, so this assertion would depend on test order — the
    # thing CLAUDE.md §6 forbids by name ("set them in the test, do not inherit them").
    # Grey, not yellow: "no role holds one" is the GOOD answer (notice rule, 2026-12-12).
    assert_select 'p em.info',
                  text: I18n.t(:text_reporter_authoring_audit_none, locale: 'en')
    # And no table, so an empty answer cannot be read as a table that failed to fill.
    assert_select 'td', text: BASE_AUTHORING.to_s, count: 0
  end

  # A builtin role CAN hold the base plugin's authoring permission — it is registered
  # with no `require:`, so `setable_permissions` subtracts nothing for Non-member or
  # Anonymous. That is the most alarming row this page can print, and reading
  # `Role.givable` instead of `Role.all` would filter out exactly it.
  def test_the_audit_reaches_builtin_roles
    @request.session[:user_id] = @admin.id
    anonymous = Role.anonymous
    anonymous.permissions = [BASE_AUTHORING]
    anonymous.save!

    get :index

    rows = assigns(:authoring_audit)
    assert_includes rows.map(&:role_name), anonymous.name
    assert rows.find { |row| row.role_name == anonymous.name }.builtin?,
           'an anonymous role holding code execution must be flagged as builtin'
  end

  # Same guard as every other action here. The audit names roles and permissions, which
  # is reconnaissance for anybody deciding what to attack.
  def test_a_non_admin_never_sees_the_audit
    @request.session[:user_id] = users(:users_002).id

    get :index

    assert_response :forbidden
    assert_nil assigns(:authoring_audit)
  end

  # The page shows it under the templates, as a section of its own.
  def test_the_audit_is_on_the_templates_tab
    @request.session[:user_id] = @admin.id

    get :index

    assert_select '#tab-content-templates h3', text: I18n.t(:label_reporter_authoring_audit)
  end
end

# Round 4, point 5: the PDF tab of the plugin settings shows the last preflight and offers
# "Check again". The JSON artefact and the deferral row moved here with it.
class PluginSettingsPreflightTest < ActionController::TestCase
  tests SettingsController

  fixtures :projects, :users, :roles, :members, :member_roles, :enabled_modules

  Render = RedmineReporterDashboards::Render
  Status = RedmineReporterDashboards::PreflightStatus

  def setup
    @admin = User.find_by!(login: 'admin')
    @admin.update_column(:language, 'en')
    @request.session[:user_id] = @admin.id
    @status_dir = Dir.mktmpdir('rrd-preflight')
    Status.stubs(:path).returns(Pathname.new(@status_dir).join('preflight.json'))
  end

  def teardown
    FileUtils.rm_rf(@status_dir)
  end

  def check(id, state, detail)
    Render::Preflight::Check.new(id: id, title: id.to_s, state: state, detail: detail, duration_ms: 3)
  end

  def report(*checks)
    Render::Preflight::Report.new(engine_id: :stub, engine_version: 'stub-1', duration_ms: 9, checks: checks)
  end

  def open_settings
    get :plugin, params: { id: 'redmine_reporter_dashboards', tab: 'pdf' }
    assert_response :success
  end

  def test_the_settings_are_three_tabs
    open_settings

    assert_select 'div.tabs a#tab-pdf', text: I18n.t(:label_reporter_settings_tab_pdf)
    assert_select 'div.tabs a#tab-scripts', text: I18n.t(:label_reporter_settings_tab_scripts)
    assert_select 'div.tabs a#tab-mail', text: I18n.t(:label_reporter_settings_tab_mail)
    assert_select '#tab-content-pdf select#settings_render_engine'
    assert_select '#tab-content-scripts select#settings_asset_policy'
    assert_select '#tab-content-mail input#settings_mail_external_addresses[type=checkbox]'
    # One form, one Apply: every field of every tab is posted, because core replaces the
    # whole settings Hash on Apply.
    assert_select 'form input[type=submit]', 1
  end

  def test_the_engine_comparison_is_collapsed
    open_settings

    assert_select '#tab-content-pdf fieldset.collapsible.collapsed#reporter-engine-comparison table.list'
  end

  # The output limits sit on the PDF tab, with their defaults when nothing is saved.
  def test_the_output_limits_show_their_defaults_and_bounds
    open_settings

    assert_select '#tab-content-pdf input#settings_widget_output_limit_mb[type=number][value="2"][min="1"][max="32"]'
    assert_select '#tab-content-pdf input#settings_report_output_limit_mb[type=number][value="16"][min="1"][max="128"]'
    assert_select '#tab-content-pdf em.info',
                  text: I18n.t(:text_reporter_widget_output_limit_info, default_value: 2, maximum: 32)
  end

  def test_a_refused_output_limit_shows_the_default_and_says_why
    with_settings(plugin_redmine_reporter_dashboards: { 'widget_output_limit_mb' => '500' }) { open_settings }

    assert_select '#settings_widget_output_limit_mb[value="2"]'
    assert_select '#tab-content-pdf div.warning li', text: 'widget_output_limit_mb: "500" (outside 1 to 32; using 2)'
  end

  def test_a_saved_output_limit_comes_back
    with_settings(plugin_redmine_reporter_dashboards: { 'report_output_limit_mb' => '64' }) { open_settings }

    assert_select '#settings_report_output_limit_mb[value="64"]'
    assert_select '#tab-content-pdf div.warning', 0
  end

  def test_never_checked_says_so_and_offers_check_again_as_a_post
    open_settings

    assert_select '#reporter-preflight-status', text: /#{Regexp.escape(I18n.t(:text_reporter_preflight_never))}/
    assert_select '#reporter-preflight-status a#reporter-preflight-run[data-method=post][href=?]',
                  '/admin/reporter_dashboards/preflight'
    assert_select '#reporter-preflight-details', 0
  end

  def test_the_last_result_engine_version_and_time_are_on_the_status_line
    Status.record([report(check(:engine, :pass, 'ok'))], ran_at: Time.utc(2026, 12, 17, 9, 14))

    open_settings

    assert_select '#reporter-preflight-status' do |line|
      assert_includes line.text, I18n.t(:text_reporter_preflight_ok)
      assert_includes line.text, 'stub stub-1'
      assert_includes line.text, '2026'
    end
    assert_select '#reporter-preflight-status span.icon-ok'
  end

  def test_a_failed_check_is_said_on_the_line_and_shown_in_the_details
    Status.record([report(check(:engine, :pass, 'ok'), check(:footer, :fail, 'no page number found'))])

    open_settings

    assert_select '#reporter-preflight-status', text: /#{Regexp.escape(I18n.t(:text_reporter_preflight_problems, count: 1))}/
    assert_select '#reporter-preflight-status span.icon-error'
    assert_select '#reporter-preflight-details.collapsed table.list tbody tr', 2
    assert_select '#reporter-preflight-details td', text: 'no page number found'
  end

  def test_no_engine_says_nothing_can_render
    Status.record([])

    open_settings

    assert_select '#reporter-preflight-status', text: /#{Regexp.escape(I18n.t(:text_reporter_preflight_no_engine))}/
  end

  # Review of round 4: a file that is JSON but not an object answered 500 on the settings page.
  def test_a_result_file_of_the_wrong_shape_reads_as_never_checked
    ['null', '"x"', '[]', '{"ran_at":"2026-12-17T09:14:00Z","reports":[null]}',
     '{"ran_at":"2026-12-17T09:14:00Z","reports":[{"checks":[1]}]}'].each do |body|
      File.write(Status.path, body)

      open_settings

      assert_select '#reporter-preflight-status', { text: /#{Regexp.escape(I18n.t(:text_reporter_preflight_never))}/ }, body
    end
  end

  def test_recording_leaves_no_temporary_file_behind
    Status.record([report(check(:engine, :pass, 'ok'))])

    assert_equal ['preflight.json'], Dir.children(@status_dir)
  end

  # THE ARTEFACT HAS TO BE REACHABLE FROM THE PAGE. The rake user gets it from
  # RRD_FORMAT=json; without this block the administrator without a shell is the one person
  # who cannot paste the report into an issue.
  def test_the_details_carry_the_json_artefact
    Status.record([report(check(:engine, :fail, 'chromium'))])

    open_settings

    assert_select '#reporter-preflight-details pre', text: /"engine": "stub"/
    assert_select '#reporter-preflight-details pre', text: /"state": "fail"/
  end

  # THE SENTENCE AN ADMINISTRATOR ACTUALLY READS, asserted on the rendered row (see the
  # history of `label_reporter_preflight_check_engine_not_selected` in the controller test).
  def test_the_deferral_row_does_not_tell_an_installation_it_chose_nothing
    reports = Render::Registry.isolated do
      Render::Registry.register(:gotenberg, PreflightFakeAdapter)
      Render::PreflightSuite.new(engine_ids: nil, selected_engine_id: nil).reports
    end
    Status.record(reports)

    open_settings

    assert_select '#reporter-preflight-details td', text: /is not this installation's selected engine/
    assert_select '#reporter-preflight-details td', text: /has not chosen/, count: 0
    assert_no_match(/translation missing/i, @response.body)
  end

  # A stand-in under the `:gotenberg` id: `deferred_report` never instantiates it.
  class PreflightFakeAdapter
    def id
      :gotenberg
    end
  end
end

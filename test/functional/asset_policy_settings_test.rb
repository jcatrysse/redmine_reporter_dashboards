# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

# T-33 — the asset-policy settings surface.
#
# --- WHAT THIS IS ACTUALLY FOR ---
#
# `Assets::Policy` has 23 DB-less examples and they cover the three values, the fail-closed
# collapse and FR-15's coercion. Nothing here re-tests those. What only a functional test can
# reach is the part that is about being a Redmine settings page:
#
#   * that the partial's field names ROUND-TRIP. Redmine's settings controller does
#     `Setting.send("plugin_#{id}=", params[:settings])`, so a field named
#     `settings[asset_policy]` reaches `Setting.plugin_redmine_reporter_dashboards['asset_policy']`
#     and any other spelling silently saves nothing. That is not checkable from a spec, and it is
#     the single most likely way this feature ships broken.
#   * that the partial RENDERS at all, on this Redmine branch, with this branch's helpers.
#     `ruby -c` plus an ERB compile — which is all a local run can do here — proves neither.
#   * that only an administrator can reach it, which is Redmine's own guard and therefore exactly
#     the kind of thing that is assumed rather than asserted.
#
# --- WHY IT MATTERS THAT THE DEFAULT IS RESTORED ---
#
# `Setting.plugin_*` is process-global and Redmine caches it. A test that leaves
# `asset_policy: 'external'` behind hands the next test in the process an install with egress
# enabled, and every assertion about the default still passes because each is about one setting at
# a time. HANDOVER §1 records the same shape twice — the registry reset with no restore, and the
# fixture built on the absence of rows. So the value is saved and put back in `teardown`.
class AssetPolicySettingsTest < ActionController::TestCase
  # NOT T-22's, and fixed here because this session is the first to RUN this file.
  #
  # Two of its tests call `l(...)` and the class did not include the module that defines it,
  # so both errored with `NoMethodError: undefined method 'l'` — meaning that since T-33
  # landed, `test_the_partial_uses_locale_keys_and_not_hardcoded_english` has asserted
  # nothing at all. `docs/plan/HANDOVER.md` records that T-33's Minitest half had never been
  # executed anywhere; this is what it was hiding. §Findings E-21.
  include Redmine::I18n

  tests SettingsController

  fixtures :users, :email_addresses, :roles

  PLUGIN_ID = 'redmine_reporter_dashboards'
  Assets = RedmineReporterDashboards::Assets

  def setup
    @original = Setting.send(:"plugin_#{PLUGIN_ID}")
    @request.session[:user_id] = 1 # admin
  end

  def teardown
    Setting.send(:"plugin_#{PLUGIN_ID}=", @original)
  end

  # ------------------------------------------------------------------
  # The plugin is registered with a settings block at all.
  def test_the_plugin_declares_settings_and_a_partial
    plugin = Redmine::Plugin.find(PLUGIN_ID)

    assert plugin.configurable?,
           'the plugin has no settings block, so Administration -> Plugins shows no Configure link'
    assert_equal 'settings/reporter_dashboards', plugin.settings[:partial]
  end

  def test_the_declared_defaults_are_the_documented_ones
    plugin = Redmine::Plugin.find(PLUGIN_ID)
    defaults = plugin.settings[:default]

    assert_equal 'bundled', defaults['asset_policy'],
                 'the default must be the no-egress one (FR-64)'
    assert_equal '', defaults['asset_allowlist']
    assert_equal Assets::Policy::DEFAULT_INLINE_MAX_BYTES.to_s, defaults['inline_max_bytes']
    assert_equal Assets::Policy::DEFAULT_ASSET_MAX_BYTES.to_s, defaults['asset_max_bytes']
  end

  # A fresh install, with nothing ever saved, must read as `:bundled`.
  def test_a_fresh_install_reads_as_bundled
    policy = RedmineReporterDashboards.asset_policy

    assert_equal :bundled, policy.effective_mode
    assert_predicate policy, :bundled?
    refute policy.may_fetch?(:third_party)
  end

  # ------------------------------------------------------------------
  def test_the_partial_renders_for_an_administrator
    get :plugin, params: { id: PLUGIN_ID }

    assert_response :success
    assert_select 'select#settings_asset_policy'
    assert_select 'textarea#settings_asset_allowlist'
    assert_select 'input#settings_inline_max_bytes'
    assert_select 'input#settings_asset_max_bytes'
  end

  def test_the_partial_uses_locale_keys_and_not_hardcoded_english
    get :plugin, params: { id: PLUGIN_ID }

    assert_response :success
    assert_select 'label', text: l(:label_reporter_asset_policy)
    # A missing key renders as "Translation missing: …", which reads as a broken page in
    # every locale but English and is invisible in English.
    # CASE-INSENSITIVE SINCE 2026-08-11, AND A MUTATION RUN IS WHY. This assertion has been vacuous
    # since T-33 shipped it. Rails renders a missing key as
    # **"Translation missing: en.…"** with a capital T (measured on Rails 7.2), so
    # `assert_not_includes response.body, 'translation missing'` never matches and the
    # control is vacuous: deleting a key this page uses left this test GREEN. The regexp is
    # case-insensitive rather than capitalised because the casing is Rails', not ours, and
    # this plugin spans three Rails majors.
    assert_no_match(/translation missing/i, response.body)
  end

  def test_a_non_admin_cannot_reach_it
    @request.session[:user_id] = 2 # jsmith, not an administrator

    get :plugin, params: { id: PLUGIN_ID }

    assert_response :forbidden
  end

  def test_an_anonymous_visitor_cannot_reach_it
    @request.session[:user_id] = nil

    get :plugin, params: { id: PLUGIN_ID }

    assert_response :redirect
  end

  # ------------------------------------------------------------------
  # THE ROUND TRIP. This is the assertion the whole file exists for.
  def test_saving_the_form_reaches_the_policy_the_resolver_reads
    post :plugin, params: {
      id: PLUGIN_ID,
      settings: { 'asset_policy' => 'external',
                  'asset_allowlist' => "cdn.example\nfonts.example",
                  'inline_max_bytes' => '2048',
                  'asset_max_bytes' => '4096' }
    }

    assert_response :redirect

    policy = RedmineReporterDashboards.asset_policy
    assert_equal :external, policy.mode
    assert_equal %w[cdn.example fonts.example], policy.allowlist
    assert_equal 2048, policy.inline_max_bytes
    assert_equal 4096, policy.asset_max_bytes
    assert policy.fetch_allowed?(:third_party, 'cdn.example')
    refute policy.fetch_allowed?(:third_party, 'other.example')
  end

  def test_an_out_of_range_value_is_dropped_rather_than_stored
    post :plugin, params: {
      id: PLUGIN_ID,
      settings: { 'asset_policy' => 'nonsense',
                  'asset_allowlist' => "*.example.com\ncdn.example",
                  'inline_max_bytes' => 'lots' }
    }

    assert_response :redirect

    policy = RedmineReporterDashboards.asset_policy
    assert_equal :bundled, policy.mode, 'an unknown mode must fall back to the safe one'
    assert_equal %w[cdn.example], policy.allowlist, 'a pattern is not a host'
    assert_equal Assets::Policy::DEFAULT_INLINE_MAX_BYTES, policy.inline_max_bytes
    assert_equal 3, policy.dropped.length
  end

  # Over http this Redmine's own URLs cannot be fetched either, so External with an empty list
  # fetches nothing (Jan, 2026-12-18: the own host is no longer listed, so the collapse now needs
  # both, and the page names both).
  def test_the_page_says_so_when_an_empty_allowlist_collapses_the_mode
    with_settings host_name: 'redmine.example', protocol: 'http' do
      show_scripts_tab('external', '')
    end

    # §5.1's fail-closed rule is correct and invisible. An administrator who selected
    # "external" and saved would otherwise see their own choice in the dropdown and conclude
    # egress was on.
    assert_select '#reporter-asset-own-host-http', text: l(:text_reporter_asset_own_host_http_external)
    assert_select '#reporter-asset-external-empty', text: l(:text_reporter_asset_policy_collapsed)
    assert_select '#tab-content-scripts div.warning', 2
  end

  # With a usable own host, External with an empty list still fetches this Redmine and nothing
  # external, and the page says so instead of claiming nothing is fetched.
  def test_external_with_an_empty_list_says_only_this_redmine_is_fetched
    with_settings host_name: 'redmine.example', protocol: 'https' do
      show_scripts_tab('external', '')
    end

    assert_select '#reporter-asset-external-empty', text: l(:text_reporter_asset_external_empty)
    assert_select '#tab-content-scripts div.warning', 1
  end

  # Jan, 2026-12-18: the list holds external hosts only, and its help shows each entry form.
  def test_the_list_is_called_external_hosts_and_shows_an_example_of_each_entry
    User.find(1).update!(language: 'en')
    get :plugin, params: { id: PLUGIN_ID }

    assert_select 'label[for=settings_asset_allowlist]', text: 'External hosts'
    assert_select 'textarea#settings_asset_allowlist + em.info', text: /\AOne host per line; after a full https URL, a space and its hash/
    assert_select 'textarea#settings_asset_allowlist + em.info code', 2
    assert_select 'textarea#settings_asset_allowlist + em.info code', text: 'cdn.example.com'
    assert_select 'textarea#settings_asset_allowlist + em.info code', text: 'https://cdn.example.com/lib.js sha384-AbC123...'
    assert_select 'p', text: /This plugin's own files and attachment downloads are read from disk in every mode/
  end

  def test_the_list_label_and_help_are_dutch_for_a_dutch_administrator
    User.find(1).update!(language: 'nl')
    get :plugin, params: { id: PLUGIN_ID }

    assert_select 'label[for=settings_asset_allowlist]', text: 'Externe hosts'
    assert_select 'textarea#settings_asset_allowlist + em.info', text: /\AEén host per regel; na een volledige https-URL een spatie en zijn hash/
    assert_select 'textarea#settings_asset_allowlist + em.info code', text: 'cdn.example.com'
  end

  # Jan, 2026-12-18: each mode builds on the one before, and the labels say so.
  def test_the_mode_labels_say_each_mode_adds_to_the_one_before
    User.find(1).update!(language: 'en')
    get :plugin, params: { id: PLUGIN_ID }

    assert_select 'select#settings_asset_policy option', count: 3
    assert_select 'select#settings_asset_policy option[value=bundled]', text: 'Bundled: nothing is fetched (default)'
    assert_select 'select#settings_asset_policy option[value=redmine]', text: 'Redmine: also fetch from this Redmine'
    assert_select 'select#settings_asset_policy option[value=external]',
                  text: 'External: also fetch from other listed hosts'
  end

  # Under Bundled a saved list is kept and does nothing, and the page says so. Not with an empty
  # list. Since Jan's decision of 2026-12-18 only External uses the list, so Redmine says it too.
  def test_bundled_with_a_host_says_the_list_is_not_used
    show_scripts_tab('bundled', 'cdn.example')
    assert_select '#reporter-asset-allowlist-unused', text: l(:text_reporter_asset_allowlist_unused)

    show_scripts_tab('bundled', '')
    assert_select '#tab-content-scripts select#settings_asset_policy'
    assert_select '#tab-content-scripts div.warning', 0

    with_settings host_name: 'redmine.example', protocol: 'https' do
      show_scripts_tab('redmine', 'cdn.example')
      assert_select '#reporter-asset-allowlist-unused', text: l(:text_reporter_asset_allowlist_unused_redmine)
    end

    show_scripts_tab('external', 'cdn.example')
    assert_select '#reporter-asset-allowlist-unused', 0
  end

  def test_bundled_with_only_a_pin_says_the_list_is_not_used
    show_scripts_tab('bundled', PIN_LINE)

    assert_select '#reporter-asset-allowlist-unused', text: l(:text_reporter_asset_allowlist_unused)
  end

  # Jan, 2026-12-18: this Redmine's own host is known from its settings and needs no line, so
  # Redmine with an empty list is complete and the page has nothing to warn about. (Before, the
  # page asked to list the host; the list now holds external hosts only.)
  def test_redmine_needs_no_line_for_its_own_host
    with_settings host_name: 'redmine.example/sub', protocol: 'https' do
      show_scripts_tab('redmine', '')
      assert_select '#tab-content-scripts select#settings_asset_policy'
      assert_select '#tab-content-scripts div.warning', 0

      show_scripts_tab('external', 'cdn.example')
      assert_select '#tab-content-scripts div.warning', 0
    end
  end

  # A host name that is empty or not a host name (an IPv6 literal) cannot be fetched from, so
  # Redmine fetches nothing and External only its listed hosts. The notice points at the setting.
  # (Before, an IPv6 literal got no notice at all and an empty host name read as "not listed".)
  def test_an_unknown_own_host_says_nothing_of_this_redmine_is_fetched
    setting = [l(:label_administration), l(:label_settings), l(:label_general), l(:setting_host_name)].join(' » ')
    ['', '[::1]:3000'].each do |host_name|
      with_settings host_name: host_name, protocol: 'https' do
        show_scripts_tab('redmine', '')
        assert_select '#reporter-asset-own-host-missing',
                      text: l(:text_reporter_asset_own_host_missing, setting: setting)
        assert_select '#tab-content-scripts div.warning', 1, host_name

        show_scripts_tab('external', 'cdn.example')
        assert_select '#reporter-asset-own-host-missing',
                      text: l(:text_reporter_asset_own_host_missing_external, setting: setting)
        assert_select '#tab-content-scripts div.warning', 1, host_name
      end
    end
  end

  # Only https is fetched, so over http nothing of this Redmine is fetched, listed or not: Redmine
  # then works as Bundled, and External fetches its listed hosts only. (External said nothing here
  # before; it now depends on the own origin the same way, so it says so too.)
  def test_over_http_the_page_says_nothing_of_this_redmine_is_fetched
    with_settings host_name: 'redmine.example', protocol: 'http' do
      show_scripts_tab('redmine', '')
      assert_select '#reporter-asset-own-host-http', text: l(:text_reporter_asset_own_host_http)
      assert_select '#tab-content-scripts div.warning', 1

      # A saved list adds no notice that would say Redmine fetches from this Redmine.
      show_scripts_tab('redmine', 'cdn.example')
      assert_select '#reporter-asset-own-host-http', text: l(:text_reporter_asset_own_host_http)
      assert_select '#reporter-asset-allowlist-unused', 0
      assert_select '#tab-content-scripts div.warning', 1

      show_scripts_tab('external', 'cdn.example')
      assert_select '#reporter-asset-own-host-http', text: l(:text_reporter_asset_own_host_http_external)
      assert_select '#tab-content-scripts div.warning', 1
    end
  end

  # The bundled mode fetches nothing, so it says nothing about this Redmine's host.
  def test_bundled_says_nothing_about_the_own_host
    with_settings host_name: '', protocol: 'http' do
      show_scripts_tab('bundled', '')
      assert_select '#tab-content-scripts div.warning', 0
    end
  end

  PIN_LINE = 'https://cdn.example/lib.js sha384-' \
             'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA'

  # Round 3: each entry, and whether it is pinned.
  def test_the_page_lists_each_entry_and_whether_it_is_pinned
    Setting.send(:"plugin_#{PLUGIN_ID}=",
                 @original.merge('asset_policy' => 'external', 'asset_allowlist' => "other.example\n#{PIN_LINE}"))

    get :plugin, params: { id: PLUGIN_ID }

    assert_select '#reporter-asset-allowlist-entries tbody tr', 2
    assert_select '#reporter-asset-allowlist-entries td', text: "#{l(:general_text_Yes)} (sha384)"
    assert_select '#reporter-asset-allowlist-entries td', text: l(:general_text_No)
  end

  # Jan, 2026-12-17: a host line admits every file on its host, so a pin there protects only
  # its own URL, and the page says so per pin.
  def test_the_page_warns_when_a_pinned_url_shares_its_host_with_a_host_line
    Setting.send(:"plugin_#{PLUGIN_ID}=",
                 @original.merge('asset_policy' => 'external', 'asset_allowlist' => "cdn.example\n#{PIN_LINE}"))

    get :plugin, params: { id: PLUGIN_ID }

    assert_select '#reporter-asset-pins-exposed li',
                  text: l(:text_reporter_asset_pin_host_listed, url: 'https://cdn.example/lib.js',
                                                                host: 'cdn.example')
  end

  def test_the_page_does_not_warn_outside_external_where_the_pin_does_nothing
    Setting.send(:"plugin_#{PLUGIN_ID}=",
                 @original.merge('asset_policy' => 'redmine', 'asset_allowlist' => "cdn.example\n#{PIN_LINE}"))

    get :plugin, params: { id: PLUGIN_ID }

    assert_select '#reporter-asset-allowlist-entries td', text: l(:text_reporter_asset_pin_inactive)
    assert_select '#reporter-asset-pins-exposed', 0
  end

  def test_the_page_does_not_warn_for_a_pin_whose_host_is_not_listed
    Setting.send(:"plugin_#{PLUGIN_ID}=",
                 @original.merge('asset_policy' => 'external', 'asset_allowlist' => "other.example\n#{PIN_LINE}"))

    get :plugin, params: { id: PLUGIN_ID }

    assert_select '#reporter-asset-pins-exposed', 0
  end

  # Round 3b: outside External a pin allows nothing, and the page does not say "Yes". Since
  # 2026-12-18 the pins no longer decide whether Redmine collapses (its own origin does), so the
  # page says the list is not used rather than that the mode collapsed for want of a host.
  def test_pins_alone_under_redmine_say_they_do_nothing
    with_settings host_name: 'redmine.example', protocol: 'https' do
      show_scripts_tab('redmine', PIN_LINE)
    end

    assert_select '#reporter-asset-allowlist-entries td', text: l(:text_reporter_asset_pin_inactive)
    assert_select '#reporter-asset-allowlist-entries td', text: /#{l(:general_text_Yes)}/, count: 0
    assert_select '#reporter-asset-allowlist-unused', text: l(:text_reporter_asset_allowlist_unused_redmine)
    assert_select '#tab-content-scripts div.warning', 1
  end

  def test_the_page_lists_a_value_it_had_to_drop
    Setting.send(:"plugin_#{PLUGIN_ID}=", @original.merge('inline_max_bytes' => '-1'))

    get :plugin, params: { id: PLUGIN_ID }

    assert_response :success
    assert_select 'div.warning li', text: /inline_max_bytes/
  end

  # A rejected entry must still be in the field, or the operator reloads, sees a tidy list, and
  # never connects it to the warning.
  def test_a_rejected_allowlist_entry_stays_in_the_textarea
    Setting.send(:"plugin_#{PLUGIN_ID}=",
                 @original.merge('asset_policy' => 'external',
                                 'asset_allowlist' => "*.example.com\ncdn.example"))

    get :plugin, params: { id: PLUGIN_ID }

    assert_response :success
    assert_select 'textarea#settings_asset_allowlist', text: /\*\.example\.com/
  end

  # ------------------------------------------------------------------
  # The other two Redmine reads this task added, exercised where `Setting` is real.
  def test_the_asset_origin_comes_from_redmines_own_two_settings
    with_settings host_name: 'redmine.example/sub', protocol: 'https' do
      origin = RedmineReporterDashboards.asset_origin

      assert_equal 'redmine.example', origin.host
      assert_equal 443, origin.port
      assert_equal '/sub', origin.prefix
      assert origin.same?('redmine.example', 443)
      refute origin.same?('other.example', 443)
    end
  end

  def test_the_asset_store_reads_the_plugins_own_vendored_files
    store = RedmineReporterDashboards.asset_store
    path = "#{Assets::BundledAssets::URL_PREFIX}/javascripts/" \
           "#{RedmineReporterDashboards::Charts::CHARTJS_ASSET}"

    found = store.file_for(path, usage: :script)

    assert_not_nil found, 'the vendored Chart.js is not readable through the production store'
    assert_equal 'text/javascript', found.content_type
    assert_equal RedmineReporterDashboards::Charts::CHARTJS_SHA256,
                 Digest::SHA256.hexdigest(found.bytes),
                 'the file the resolver would inline is not the one THIRD_PARTY.md records'
  end

  private

  def show_scripts_tab(mode, allowlist)
    Setting.send(:"plugin_#{PLUGIN_ID}=",
                 @original.merge('asset_policy' => mode, 'asset_allowlist' => allowlist))
    get :plugin, params: { id: PLUGIN_ID }
    assert_response :success
  end
end

# frozen_string_literal: true

require File.expand_path('../system_test_case', __dir__)

# Trusted templates (Jan, 2026-12-18), in a real browser: the acceptance probe
# (`trusted_template_probe.html`) as a trusted template does (a) to (e) as the reader, with
# Redmine's permissions applying; untrusted it does none of it; an administrator gets it
# untrusted first and runs it with "Run with my rights". Chromium here (Selenium); the same
# probe runs in Chromium and Firefox in `test/walkthrough/trusted.mjs`.
class ReporterDashboardsTrustedTemplatesSystemTest < ReporterDashboardsSystemTestCase
  fixtures :workflows

  Trust = RedmineReporterDashboards::Trust
  PROBE = File.read(File.expand_path('trusted_template_probe.html', __dir__))

  def setup
    super
    @role.add_permission!(:view_issues, :add_issues, :edit_issues)
    @reader_role = Role.find(2) # dlopper's role in project 1
    @reader_role.update!(permissions: [:view_issues, :view_reporter_project_page, :view_reporter_dashboards_reports])
    @template = Template.create!(project: @project, author: @author, name: 'Probe', source: 'issues',
                                 output: 'combined', content: PROBE,
                                 visibility: Template::VISIBILITY_PUBLIC)
    @settings = RedmineReporterDashboards.plugin_settings.merge(Trust::SETTING => '1')
    @saved = Setting.plugin_redmine_reporter_dashboards
    Setting.plugin_redmine_reporter_dashboards = @settings
  end

  def teardown
    Setting.plugin_redmine_reporter_dashboards = @saved
    super
  end

  def probe(id)
    within_frame(find('iframe.reporter-report-frame')) { find("#probe-#{id}").text }
  end

  def wait_for(id, message)
    eventually(message) { probe(id) != 'pending' }
    probe(id)
  end

  def open_report
    visit project_reporter_template_path(@project, @template)
    assert_selector 'iframe.reporter-report-frame'
  end

  def switch_to(login, password)
    Capybara.reset_sessions!
    log_user(login, password)
  end

  def my_page_of(user, *blocks)
    user.pref.my_page_layout = { 'top' => blocks, 'left' => [], 'right' => [] }
    user.pref.my_page_settings = blocks.index_with { { report_template_id: @template.id } }
    user.pref.save!
    visit '/my/page'
  end

  def tap_on(selector)
    x, y = page.evaluate_script(<<~JS)
      (function (box) { return [box.left + box.width / 2, box.top + box.height / 2]; })(
        document.querySelector('#{selector}').getBoundingClientRect())
    JS
    browser = page.driver.browser
    browser.execute_cdp('Input.dispatchTouchEvent', type: 'touchStart', touchPoints: [{ x: x, y: y }])
    browser.execute_cdp('Input.dispatchTouchEvent', type: 'touchEnd', touchPoints: [])
  end

  def shield
    find('#reporter-template-interface .reporter-trust-shield')
  end

  def test_a_trusted_template_acts_as_the_reader
    @template.trust!(User.find(1))
    open_report

    assert_match(/runs with your rights/, shield['aria-label'])
    assert_no_selector '.reporter-trusted-notice'
    assert_includes wait_for('a', 'a: the project select'), 'eCookbook'
    assert_equal 'kept', wait_for('b', 'b: localStorage')
    assert_match(/Bug #1/, wait_for('d', 'd: the inner frame'))
    assert_equal 'status Assigned', wait_for('e', 'e: the form post')
    assert_equal 'Assigned', Issue.find(1).status.name

    within_frame(find('iframe.reporter-report-frame')) { click_button 'Open' }
    assert_equal 'opened', probe('c')
    assert_equal 2, page.driver.browser.window_handles.size
  end

  def test_redmine_refuses_a_reader_without_the_rights
    @template.trust!(User.find(1))
    switch_to('dlopper', 'foo')
    open_report

    # Redmine offers the projects where this reader may add issues, and this one is not among them.
    assert_not_includes wait_for('a', 'a: the select as Redmine draws it for this reader').split('|'), 'eCookbook'
    assert_equal 'kept', wait_for('b', 'b: localStorage')
    assert_equal 'status New', wait_for('e', 'e: the post refused by Redmine')
    assert_equal 'New', Issue.find(1).status.name
  end

  # The tooltip is core's, and it opens for the keyboard as it does for the mouse.
  def test_the_shield_shows_its_text_on_focus_and_on_hover
    @template.trust!(User.find(1))
    open_report
    text = shield['aria-label']
    assert_no_selector '.ui-tooltip'

    page.execute_script("document.querySelector('.reporter-trust-shield').focus()")
    assert_selector '.ui-tooltip', text: text
    page.execute_script("document.querySelector('.reporter-trust-shield').blur()")
    assert_no_selector '.ui-tooltip'

    shield.hover
    assert_selector '.ui-tooltip', text: text
  end

  # A My page block is drawn again when its settings are saved, after core bound its tooltips.
  def test_the_shield_of_a_redrawn_block_shows_its_text_on_focus
    @template.trust!(User.find(1))
    block = 'report_by_issues'
    my_page_of(@author, block)
    assert_selector "#block-#{block} h3 .reporter-trust-shield"
    page.execute_script("document.getElementById('block-#{block}').rrdOld = true")
    find("#block-#{block} .reporter-report-options").click
    within("##{block}-options") { click_button 'Save' }
    eventually('the block is drawn again') do
      page.evaluate_script("document.getElementById('block-#{block}').rrdOld === undefined")
    end

    page.execute_script("document.querySelector('.reporter-trust-shield').focus()")
    assert_selector '.ui-tooltip', text: /runs with your rights/
  end

  # The same template, trusted and then saved with a change: the save took the trust away,
  # so the reader gets the locked frame again and the probe reaches nothing.
  def test_the_same_template_untrusted_does_none_of_it
    @template.trust!(User.find(1))
    @template.update!(description: 'changed after trust')
    assert_not @template.reload.trust_stored?
    open_report

    assert_no_selector '.reporter-trust-shield'
    assert_match(/\Ablocked/, wait_for('a', 'a: no request'))
    assert_match(/\Ablocked/, wait_for('b', 'b: no storage'))
    assert_match(/\Ablocked/, wait_for('e', 'e: no request'))
    assert_match(/\Ablocked/, wait_for('d', 'd: no inner Redmine page'))
    within_frame(find('iframe.reporter-report-frame')) { click_button 'Open' }
    assert_equal 'blocked: null', probe('c')
    assert_equal 1, page.driver.browser.window_handles.size
    assert_equal 'New', Issue.find(1).status.name
  end

  def test_an_administrator_runs_it_with_their_rights_only_after_the_click
    @template.trust!(User.find(1))
    switch_to('admin', 'admin')
    open_report

    assert_selector '.reporter-trusted-notice.warning', text: /without your rights/
    assert_no_selector '.reporter-trust-shield'
    assert_match(/\Ablocked/, wait_for('a', 'a: untrusted first'))

    click_button 'Run with my rights'
    assert_match(/runs with your rights/, shield['aria-label'])
    assert_no_selector '.reporter-trusted-notice'
    assert_no_button 'Run with my rights'
    eventually('a: trusted after the click') { probe('a').include?('eCookbook') }
    assert_equal Trust::SANDBOX, find('iframe.reporter-report-frame')['sandbox']

    # For this page visit only: a reload starts untrusted again.
    open_report
    assert_button 'Run with my rights'
    assert_match(/\Ablocked/, wait_for('a', 'a: untrusted after a reload'))
  end

  # A report with a frame per issue has a bar on each, and a frame that does not run keeps it.
  def test_the_shield_appears_with_the_first_frame_an_administrator_runs
    Issue.where(project_id: @project.id).where.not(id: [1, 3]).destroy_all
    @template.update!(output: 'per_record', content: '<p>{{ issue.subject }}</p>')
    @template.trust!(User.find(1))
    switch_to('admin', 'admin')
    open_report

    assert_button 'Run with my rights', count: 2
    first(:button, 'Run with my rights').click
    assert_selector '.reporter-trust-shield', count: 1
    assert_button 'Run with my rights', count: 1
    click_button 'Run with my rights'
    assert_selector '.reporter-trust-shield', count: 1
    assert_no_selector '.reporter-trusted-notice'
  end

  def test_running_one_block_leaves_the_shield_of_another_alone
    @template.trust!(User.find(1))
    switch_to('admin', 'admin')
    my_page_of(User.find(1), 'report_by_issues', 'report_by_issues__1')

    within('#block-report_by_issues__1') { click_button 'Run with my rights' }
    assert_selector '#block-report_by_issues__1 h3 .reporter-trust-shield'
    assert_no_selector '#block-report_by_issues h3 .reporter-trust-shield'
    assert_selector '#block-report_by_issues button.reporter-trusted-run'
  end

  # Without a mouse the text of a shield that is a link would never be seen.
  def test_the_first_tap_on_a_linked_shield_shows_its_text_and_the_second_follows_it
    @template.trust!(User.find(1))
    @template.update_column(:content, '<p>changed</p>')
    switch_to('admin', 'admin')
    my_page_of(User.find(1), 'report_by_issues')

    tap_on('a.reporter-trust-shield')
    assert_selector '.ui-tooltip', text: /Not running as trusted: .* Open the template/
    assert_current_path '/my/page'
    tap_on('a.reporter-trust-shield')
    assert_current_path project_reporter_template_path(@project, @template)
  end

  # The consent was given to the content on screen. A refresh that finds the trust pinned to
  # other content (here kept over a change) draws the page anew, untrusted with the bar again,
  # rather than load the new content into the frame the administrator ran trusted.
  def test_an_administrators_run_does_not_carry_over_to_changed_content_on_refresh
    admin = User.find(1)
    @template.trust!(admin)
    switch_to('admin', 'admin')
    open_report
    click_button 'Run with my rights'
    eventually('a: trusted after the click') { probe('a').include?('eCookbook') }

    @template.reload
    @template.keep_trust_by = admin
    @template.update!(description: 'changed, trust kept')
    assert @template.reload.trusted?
    # A refresh follows a click in the report (the bridge refuses one that does not).
    within_frame(find('iframe.reporter-report-frame')) do
      page.execute_script(<<~JS)
        var b = document.createElement('button'); b.id = 'again'; b.textContent = 'Again';
        b.addEventListener('click', function () { parent.postMessage({ rrdRefresh: true }, '*'); });
        document.body.appendChild(b);
      JS
      click_button 'Again'
    end

    assert_button 'Run with my rights'
    assert_match(/\Ablocked/, wait_for('a', 'a: untrusted after the refresh'))
    assert_equal RedmineReporterDashboards::ReportFrame::SANDBOX, find('iframe.reporter-report-frame')['sandbox']
  end
end

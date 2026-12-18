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

  def test_a_trusted_template_acts_as_the_reader
    @template.trust!(User.find(1))
    open_report

    assert_selector '.reporter-trusted-notice em.info', text: /runs with your rights/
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

  # The same template, trusted and then saved with a change: the save took the trust away,
  # so the reader gets the locked frame again and the probe reaches nothing.
  def test_the_same_template_untrusted_does_none_of_it
    @template.trust!(User.find(1))
    @template.update!(description: 'changed after trust')
    assert_not @template.reload.trust_stored?
    open_report

    assert_no_selector '.reporter-trusted-notice'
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
    assert_match(/\Ablocked/, wait_for('a', 'a: untrusted first'))

    click_button 'Run with my rights'
    assert_selector '.reporter-trusted-notice em.info', text: /runs with your rights/
    assert_no_button 'Run with my rights'
    eventually('a: trusted after the click') { probe('a').include?('eCookbook') }
    assert_equal Trust::SANDBOX, find('iframe.reporter-report-frame')['sandbox']

    # For this page visit only: a reload starts untrusted again.
    open_report
    assert_button 'Run with my rights'
    assert_match(/\Ablocked/, wait_for('a', 'a: untrusted after a reload'))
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

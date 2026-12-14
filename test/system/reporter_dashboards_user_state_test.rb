# frozen_string_literal: true

require File.expand_path('../system_test_case', __dir__)

# Build H1 (2026-12-14) — per-user state, in a real browser: a report remembers a star across
# a reload, the reset link forgets it, and the template page (no block) answers unavailable.
#
# The node spec (`spec/frame_user_state_bridge_spec.rb`) drives the parent half with forged
# messages; this is the one place the whole path runs: the sandboxed frame posts, the page
# calls the endpoint, the row is stored, and a new page load reads it back. CSRF is off in the
# test environment, so the token is proven by the integration test, not here.
#
# Fails on e83f926: nothing answers `rrdState` there, so the report never leaves "waiting".
class ReporterDashboardsUserStateSystemTest < ReporterDashboardsSystemTestCase
  CONTENT = <<~'LIQUID'
    <button type="button" id="star">star</button>
    <span id="state">waiting</span>
    <script>
      var pending = {};
      window.addEventListener('message', function (event) {
        if (event.source !== window.parent) { return; }
        var r = event.data && event.data.rrdStateResult;
        if (!r || !pending[r.id]) { return; }
        var f = pending[r.id]; delete pending[r.id]; f(r);
      });
      function ask(op, key, value, done) {
        var id = 'q' + Math.random();
        pending[id] = done;
        parent.postMessage({ rrdState: { op: op, key: key, value: value, id: id } }, '*');
      }
      var out = document.getElementById('state');
      ask('get', 'starred', null, function (r) {
        out.textContent = r.ok ? 'stars:' + JSON.stringify(r.value) : 'off:' + r.error;
      });
      document.getElementById('star').addEventListener('click', function () {
        ask('set', 'starred', [7], function (r) { out.textContent = r.ok ? 'saved' : 'failed:' + r.error; });
      });
    </script>
  LIQUID

  def setup
    super
    @template = Template.create!(project: @project, author: @author, name: 'Stars', source: 'issues',
                                 output: 'combined', content: CONTENT,
                                 visibility: Template::VISIBILITY_PUBLIC)
    @tab = ReporterProjectTab.create!(project: @project, title: 'Stars', layout: [['report_by_issues']],
                                      settings: { 'report_by_issues' => { 'report_template_id' => @template.id } })
  end

  def report_state
    within_frame(find('iframe.reporter-report-frame')) { find('#state').text }
  end

  def wait_for_state(pattern)
    eventually("the report never showed #{pattern.inspect}") { report_state.match?(pattern) }
  end

  def test_a_star_survives_a_reload_and_the_reset_link_forgets_it
    visit project_reporter_page_path(@project, tab: @tab.id)
    wait_for_state(/\Astars:null\z/)
    assert_no_selector '.reporter-user-state-reset'

    within_frame(find('iframe.reporter-report-frame')) { click_on 'star' }
    wait_for_state(/\Asaved\z/)

    visit project_reporter_page_path(@project, tab: @tab.id)
    wait_for_state(/\Astars:\[7\]\z/)

    accept_confirm { click_on 'Reset my saved layout' }
    assert_selector '#flash_notice', text: 'Your saved layout for this report was reset.'
    wait_for_state(/\Astars:null\z/)
  end

  def test_the_template_page_answers_unavailable
    visit project_reporter_template_path(@project, @template)

    wait_for_state(/\Aoff:unavailable\z/)
    assert_equal 0, RedmineReporterDashboards::UserState.count
  end
end

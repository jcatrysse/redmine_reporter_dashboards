# frozen_string_literal: true

require File.expand_path('../system_test_case', __dir__)

# Build A (2026-12-12) — links out of the report frame, in a real browser.
#
# The frame is `sandbox="allow-scripts"`: before this build a plain link loaded the Redmine
# page INSIDE the small frame (as an anonymous user, because the opaque origin has no
# cookies), `target=_blank`, `target=_top` and `window.open` were refused by the browser, and
# a chart's drill click did nothing. The frame now asks the page, and the page opens what it
# allows. Every click below is a real pointer click: the page refuses a navigation that did
# not follow one, so a click dispatched from script would prove nothing.
#
# The adversarial cases (forged messages, `javascript:`, lookalike hosts, sub-URI escapes,
# floods) are in `spec/frame_link_bridge_spec.rb`, where a message can be forged.
class ReporterDashboardsLinkBridgeSystemTest < ReporterDashboardsSystemTestCase
  CONTENT = <<~'LIQUID'
    {% sql_aggregate from: issues, group_by: status, drill: true, assign_to: by_status %}
    <div style="width: 600px">{% chart id: st, from: by_status, type: bar, title: "By status" %}</div>
    <p id="count">{{ issues.size }}</p>
    <p>{% for b in by_status.buckets %}<a class="bucket" href="{{ b.url }}">{{ b.label }}</a> {% endfor %}</p>
    <p><a id="plain" href="/projects/{{ project.identifier }}/issues">plain</a>
       <a id="blank" href="/projects/{{ project.identifier }}" target="_blank">blank</a>
       <a id="top" href="/projects/{{ project.identifier }}/roadmap" target="_top">top</a>
       <a id="outside" href="https://www.example.org/">outside</a>
       <a id="fragment" href="#end">fragment</a></p>
    <button type="button" id="dialog">dialog</button>
    <button type="button" id="refresh">refresh</button>
    <span id="state"></span>
    <p id="end">end</p>
    <script>
      document.getElementById('dialog').addEventListener('click', function () {
        parent.postMessage({ rrdDialog: {{ site.url | append: '/issues/1' | json }} }, '*');
      });
      document.getElementById('refresh').addEventListener('click', function () {
        parent.postMessage({ rrdRefresh: true }, '*');
      });
      window.addEventListener('message', function (event) {
        if (event.data && event.data.rrdDialogClosed) { document.getElementById('state').textContent = 'closed'; }
      });
    </script>
  LIQUID

  def setup
    super
    server = Capybara.current_session.server
    @settings = { host_name: "#{server.host}:#{server.port}", protocol: 'http' }
    @saved = @settings.keys.index_with { |name| Setting.send(name) }
    @settings.each { |name, value| Setting.send("#{name}=", value) }
    grant_issue_description_where_it_exists

    @template = Template.create!(project: @project, author: @author, name: 'Links', source: 'issues',
                                 output: 'combined', content: CONTENT,
                                 visibility: Template::VISIBILITY_PUBLIC)
    visit project_reporter_template_path(@project, @template)
    within_report { assert_selector '#count' }
  end

  # The dialog shows what Redmine answers for `/issues/1`. With `redmine_view_issue_description`
  # installed that plugin answers 403 to a role without its permission, and no fixture role has
  # it, so the dialog showed "403" and the test, which assumes plain Redmine, failed. Grant it
  # where the permission exists and put it back afterwards; on plain Redmine this does nothing.
  # What the test proves is unchanged: the dialog holds the issue page, not a refusal.
  def grant_issue_description_where_it_exists
    @granted_roles = []
    return unless Redmine::AccessControl.permission(:view_issue_description)

    [Role.find(1), Role.find(2), Role.anonymous, Role.non_member].each do |role|
      next if role.has_permission?(:view_issue_description)

      role.add_permission!(:view_issue_description)
      @granted_roles << role
    end
  end

  def teardown
    @granted_roles&.each { |role| role.remove_permission!(:view_issue_description) }
    @saved&.each { |name, value| Setting.send("#{name}=", value) }
    super
  end

  def frame
    find('iframe.reporter-report-frame')
  end

  def within_report(&)
    within_frame(frame, &)
  end

  # The first bar's centre, relative to the canvas centre (Selenium's click offset), read once
  # Chart.js has finished its first animated draw: the same answer twice in a row.
  BAR_CENTRE = <<~JS
    (function () {
      var canvas = document.querySelector('canvas');
      var chart = canvas && window.Chart && Chart.getChart(canvas);
      if (!chart) { return null; }
      var bar = chart.getDatasetMeta(0).data[0];
      var box = canvas.getBoundingClientRect();
      return { x: Math.round(bar.x - box.width / 2), y: Math.round((bar.y + bar.base) / 2 - box.height / 2) };
    }())
  JS

  def bar_centre
    previous = nil
    point = nil
    eventually('the chart did not settle') do
      point = within_report { evaluate_script(BAR_CENTRE) }
      settled = point && point == previous
      previous = point
      settled
    end
    point
  end

  def test_a_plain_link_opens_the_redmine_page_in_the_page_not_in_the_frame
    within_report { find('#plain').click }

    assert_current_path "/projects/#{@project.identifier}/issues"
    # Signed in: the page, not the frame's cookie-less copy of it.
    assert_selector '#account .user-login', text: "@#{@author.login}", visible: :all
  end

  def test_a_bucket_link_opens_its_drill_through_list
    within_report { first('a.bucket').click }

    assert_current_path %r{\A/projects/#{@project.identifier}/issues\?}
    assert_selector 'table.list.issues'
  end

  def test_a_target_top_link_opens_in_the_page
    within_report { find('#top').click }

    assert_current_path "/projects/#{@project.identifier}/roadmap"
  end

  def test_target_blank_opens_a_new_tab_and_leaves_the_report
    tab = window_opened_by { within_report { find('#blank').click } }

    within_window(tab) { assert_current_path "/projects/#{@project.identifier}" }
    assert_current_path project_reporter_template_path(@project, @template)
  end

  def test_a_control_click_opens_a_new_tab
    tab = window_opened_by { within_report { find('#plain').click(:control) } }

    within_window(tab) { assert_current_path "/projects/#{@project.identifier}/issues" }
  end

  def test_a_chart_drill_click_opens_a_new_tab_on_the_list
    point = bar_centre

    tab = window_opened_by { within_report { find('canvas').click(x: point['x'], y: point['y']) } }

    within_window(tab) do
      assert_current_path %r{\A/projects/#{@project.identifier}/issues\?.*status_id}
      assert_selector 'table.list.issues'
    end
  end

  def test_an_outside_link_is_refused_and_says_so
    within_report { find('#outside').click }

    assert_selector 'p.warning.reporter-link-refused', text: /: https:\/\/www\.example\.org\z/
    assert_current_path project_reporter_template_path(@project, @template)
  end

  def test_a_fragment_link_stays_in_the_frame
    within_report { find('#fragment').click }

    assert_current_path project_reporter_template_path(@project, @template)
    within_report { assert_selector '#count' } # the frame still holds the report
    assert_no_selector 'p.reporter-link-refused'
  end

  def test_the_dialog_opens_a_redmine_page_and_escape_closes_it
    within_report { find('#dialog').click }

    within('.ui-dialog') do
      within_frame(find('iframe.reporter-dialog-frame')) { assert_selector '#content h2', text: /#1/ }
    end
    find('.ui-dialog-titlebar-close').send_keys(:escape)

    assert_no_selector '.ui-dialog', visible: true
    within_report { assert_selector '#state', text: 'closed' }
  end

  # REVIEW F-1, IN THE BROWSER. A report that posts on a timer must not move the page when the
  # reader clicks somewhere ELSE on it: the page's activation is not the report's.
  def test_a_report_posting_on_a_timer_does_not_move_the_page_when_the_reader_clicks_elsewhere
    @template.update!(content: <<~'LIQUID')
      <p id="ticking">ticking</p>
      <script>
        setInterval(function () {
          parent.postMessage({ rrdOpen: {{ site.url | append: '/issues?hijacked=1' | json }} }, '*');
        }, 150);
      </script>
    LIQUID
    visit project_reporter_template_path(@project, @template)
    within_report { assert_selector '#ticking' }

    find('#content h2').click
    find('#header').click
    sleep 1.5 # the timer fires ten times; nothing may follow it

    assert_current_path project_reporter_template_path(@project, @template)
  end

  def test_refresh_renders_the_report_again_from_the_server
    before = within_report { find('#count').text.to_i }
    Issue.create!(project: @project, tracker: @project.trackers.first, author: @author,
                  subject: 'Added after the page loaded', status: IssueStatus.first,
                  priority: IssuePriority.first)

    within_report { find('#refresh').click }

    within_report { assert_selector '#count', text: (before + 1).to_s }
    assert_current_path project_reporter_template_path(@project, @template)
  end
end

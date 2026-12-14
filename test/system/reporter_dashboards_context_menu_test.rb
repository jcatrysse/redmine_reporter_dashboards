# frozen_string_literal: true

require File.expand_path('../system_test_case', __dir__)

# Build H3 (2026-12-14) — Redmine's own issue context menu on a right-click in a report, in a
# real browser. The report cannot run core's `context_menu.js` (opaque origin), so it posts
# `{ rrdContextMenu: { ids, x, y } }` and the PAGE shows `#context-menu`. The adversarial
# cases (a string id, 201 ids, a URL the report chose, a flood) are in
# `spec/frame_context_menu_spec.rb`, where a message can be forged. Every click here is a real
# pointer click: the page refuses a menu that did not follow one.
class ReporterDashboardsContextMenuSystemTest < ReporterDashboardsSystemTestCase
  CONTENT = <<~'LIQUID'
    <table><tbody>
    {% for issue in issues limit: 3 %}
      <tr class="row" data-issue-id="{{ issue.id }}"><td>#{{ issue.id }} {{ issue.subject }}</td></tr>
    {% endfor %}
    </tbody></table>
    <p id="state">idle</p>
    <script>
      var rows = document.querySelectorAll('tr.row');
      document.addEventListener('click', function () {
        parent.postMessage({ rrdContextMenuHide: true }, '*');
      });
      document.addEventListener('contextmenu', function (event) {
        var row = event.target.closest('tr.row');
        if (!row) { return; }
        event.preventDefault();
        var ids = Array.prototype.map.call(rows, function (r) { return Number(r.getAttribute('data-issue-id')); });
        parent.postMessage({ rrdContextMenu: { ids: ids, x: event.clientX, y: event.clientY } }, '*');
      });
      window.addEventListener('message', function (event) {
        var result = event.data && event.data.rrdContextMenuResult;
        if (result) { document.getElementById('state').textContent = result.shown ? 'shown' : 'fallback'; }
      });
    </script>
  LIQUID

  def setup
    super
    @template = Template.create!(project: @project, author: @author, name: 'Menu', source: 'issues',
                                 output: 'combined', content: CONTENT,
                                 visibility: Template::VISIBILITY_PUBLIC)
  end

  def frame
    find('iframe.reporter-report-frame')
  end

  def within_report(&)
    within_frame(frame, &)
  end

  def right_click_first_row
    within_report do
      assert_selector 'tr.row', minimum: 1
      first('tr.row').right_click
    end
  end

  def dashboard_with_the_report
    tab = ReporterProjectTab.create!(project_id: @project.id, title: 'Menu tab')
    tab.update!(layout: [%w[report_by_issues]],
                settings: { 'report_by_issues' => { 'report_template_id' => @template.id } })
    visit project_reporter_page_path(@project, tab: tab.id)
    within_report { assert_selector 'tr.row', minimum: 1 }
  end

  # FR: a right-click on a row shows core's real menu, built from the issue ids, by core's own
  # controller; the report is told it was shown.
  def test_a_right_click_shows_redmines_own_menu_and_the_report_is_told
    dashboard_with_the_report
    right_click_first_row

    assert_selector '#context-menu', visible: :visible
    assert_selector '#context-menu a[href*="/issues/bulk_edit"]'
    within_report { assert_selector '#state', text: 'shown' }
  end

  def test_escape_hides_the_menu
    dashboard_with_the_report
    right_click_first_row
    assert_selector '#context-menu', visible: :visible

    find('body').send_keys(:escape)

    assert_no_selector '#context-menu', visible: :visible
  end

  # Clicks inside the frame never reach the page, which is why the report sends
  # `rrdContextMenuHide` on its own clicks.
  def test_a_click_in_the_report_hides_the_menu
    dashboard_with_the_report
    right_click_first_row
    assert_selector '#context-menu', visible: :visible

    # A point the menu does not cover: the right-click was at the row's centre and the menu opens
    # there, to the right and below. The far right of the row is clear of it, so this does not
    # depend on how long the pointer guard lasts.
    within_report { first('tr.row').click(x: 300, y: 0) }

    assert_no_selector '#context-menu', visible: :visible
  end

  # The template's own page carries no menu URL: the page answers `shown: false` and the report
  # keeps its own menu.
  def test_a_surface_that_cannot_show_it_answers_shown_false
    visit project_reporter_template_path(@project, @template)
    right_click_first_row

    within_report { assert_selector '#state', text: 'fallback' }
    assert_no_selector '#context-menu', visible: :visible
  end
end

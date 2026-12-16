# frozen_string_literal: true

require File.expand_path('../system_test_case', __dir__)

# UX-20 / UX-21 / UX-22 — the dashboard's own controls: reachable at phone width, the settings
# gear drawn only when it opens something, and no report block offered where the reports
# module is off.
class ReporterDashboardsDashboardLayoutSystemTest < ReporterDashboardsSystemTestCase
  def teardown
    page.driver.browser.manage.window.resize_to(1024, 900)
    super
  end

  # UX-21 — at 400 px the tab bar had zero width and the first block was squeezed to one
  # word per line, beside the full-width float of the Add select and the gear.
  def test_at_phone_width_the_tabs_and_the_first_block_keep_their_width
    tab = ReporterProjectTab.create!(project_id: @project.id, title: 'Overview')
    tab.update!(layout: [%w[issuesassignedtome issuesreportedbyme]])
    page.driver.browser.manage.window.resize_to(400, 900)

    visit project_reporter_page_path(@project, tab: tab.id)

    assert_selector '#reporter-tab-add', visible: true
    assert_operator find('#reporter-tab-add').evaluate_script('this.getBoundingClientRect().width'), :>, 0
    first_box = first('#reporter-project-page .mypage-box')
    assert_operator first_box.evaluate_script('this.getBoundingClientRect().width'), :>, 300
  end

  # UX-20 — on a dashboard that was never written to, the gear toggled a settings box that
  # is not rendered, so it did nothing. It is drawn once there is a tab to set up.
  def test_the_settings_gear_is_drawn_only_when_it_opens_the_settings
    visit project_reporter_page_path(@project)
    assert_no_selector '#reporter-dashboard-settings-toggle'
    assert_selector '#reporter-tab-add'

    ReporterProjectTab.create!(project_id: @project.id, title: 'Overview')
    visit project_reporter_page_path(@project)
    find('#reporter-dashboard-settings-toggle').click
    assert_selector '#reporter-dashboard-settings', visible: true
  end

  # UX-22 — in a project with the dashboards module only, the report blocks were offered
  # and, once added, could never be set up. They are left out of Add there.
  def test_report_blocks_are_not_offered_where_the_reports_module_is_off
    @project.enabled_modules.where(name: 'reporter_dashboards_reports').destroy_all
    visit project_reporter_page_path(@project)

    assert_selector '#reporter-block-select option[value=issuesassignedtome]', visible: :all
    assert_no_selector '#reporter-block-select option[value^=report_by_]', visible: :all
  end

  def test_report_blocks_are_offered_where_the_reports_module_is_on
    visit project_reporter_page_path(@project)

    assert_selector '#reporter-block-select option[value=report_by_issues]', visible: :all
  end
end

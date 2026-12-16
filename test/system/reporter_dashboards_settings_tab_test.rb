# frozen_string_literal: true

require File.expand_path('../system_test_case', __dir__)

# UX-30 — with only the dashboards module, Settings carried a "Reports and dashboards" tab
# holding a name and a count. There is no such tab where the reports module is off.
class ReporterDashboardsSettingsTabSystemTest < ReporterDashboardsSystemTestCase
  def test_no_settings_tab_where_the_reports_module_is_off
    @project.enabled_modules.where(name: 'reporter_dashboards_reports').destroy_all

    visit settings_project_path(@project)

    assert_selector '#tab-info'
    assert_no_selector '#tab-reporter_dashboards'
  end

  def test_the_settings_tab_is_there_with_the_reports_module
    visit settings_project_path(@project)

    assert_selector '#tab-reporter_dashboards'
  end
end

# frozen_string_literal: true

require File.expand_path('../system_test_case', __dir__)

# UX-50 — a global template can be scheduled from a project, as the dashboard's report block
# already offers it.
class ReporterDashboardsSchedulesSystemTest < ReporterDashboardsSystemTestCase
  Schedule = RedmineReporterDashboards::Schedule

  def setup
    super
    @role.permissions = (@role.permissions | [:view_reporter_dashboards_schedules,
                                              :manage_reporter_dashboards_schedules])
    @role.save!
    @global = Template.create!(project: nil, author: User.find(1), name: 'Everywhere',
                               content: '<p>g</p>', visibility: Template::VISIBILITY_PUBLIC)
  end

  def test_a_global_template_is_offered_and_a_schedule_with_it_saves
    visit new_project_reporter_schedule_path(@project)

    select 'Everywhere (Global)', from: 'schedule_template_id'
    select 'Weekly', from: 'schedule_repeat'
    assert_difference 'Schedule.count', 1 do
      click_button 'Create'
      assert_selector '.flash.notice'
    end

    schedule = Schedule.order(:id).last
    assert_equal @global.id, schedule.template_id
    assert_selector '#content table.attributes a', text: 'Everywhere'
  end
end

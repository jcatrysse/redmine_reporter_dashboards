# frozen_string_literal: true

require File.expand_path('../system_test_case', __dir__)

# UX-01 / UX-02 — CAN A PERSON GET BACK? Every template, schedule, mail and share-link page
# keeps Settings marked in the project menu (the pages are reached from its tab), carries a
# heading whose first part links to its list, and names itself in the browser title.
class ReporterDashboardsNavigationSystemTest < ReporterDashboardsSystemTestCase
  Schedule = RedmineReporterDashboards::Schedule

  def setup
    super
    @role.permissions = (@role.permissions | [:view_reporter_dashboards_schedules,
                                              :manage_reporter_dashboards_schedules,
                                              :mail_reporter_dashboards_reports])
    @role.save!
    @template = Template.create!(project: @project, author: @author, name: 'Weekly sheet',
                                 content: '<p>body</p>')
    @schedule = Schedule.create!(project: @project, template_id: @template.id,
                                 author_id: @author.id, repeat: 'weekly',
                                 start_date: Date.new(2026, 1, 1))
  end

  def test_a_template_page_links_back_to_the_list_and_keeps_settings_marked
    visit project_reporter_template_path(@project, @template)

    assert_page_chrome(title: /Weekly sheet - Report templates/)
    find('#content h2 a', text: 'Report templates').click
    assert_current_path project_reporter_templates_path(@project)
    assert_page_chrome(title: /\AReport templates - eCookbook/)
  end

  def test_every_template_schedule_mail_and_share_page_has_the_chrome
    {
      edit_project_reporter_template_path(@project, @template) => /Edit - Weekly sheet/,
      new_project_reporter_template_path(@project) => /New report template/,
      project_reporter_schedules_path(@project) => /\AReport schedules/,
      project_reporter_schedule_path(@project, @schedule) => /Weekly sheet \(Weekly, from [^)]+\) - Report schedules/,
      new_project_reporter_schedule_path(@project) => /New schedule/,
      edit_project_reporter_schedule_path(@project, @schedule) => /Edit - Weekly sheet/,
      project_reporter_mail_sends_path(@project) => /\ASent reports/,
      new_project_reporter_mail_path(@project, template_id: @template.id) =>
        /Send report by e-mail - Weekly sheet/,
      project_reporter_template_share_links_path(@project, @template) =>
        /Share links - Weekly sheet/
    }.each do |path, title|
      visit path
      assert_page_chrome(title: title)
    end
  end

  private

  def assert_page_chrome(title:)
    # `visible: :all`: at the test browser's 1024 px the project menu is wider than the
    # window, and Settings, its last item, lies outside it (measured at x=1096).
    assert_selector '#main-menu a.settings.selected', visible: :all
    assert_title title
    assert_selector '#content h2'
  end
end

# frozen_string_literal: true

require File.expand_path('../system_test_case', __dir__)

# Build G — Administration -> Reports, clicked through in a real browser.
#
# The functional suite proves who may reach each action and what each one writes. This
# proves the part only a browser can: that the administration menu leads here, that core's
# tabs switch between the four lists, and that the two state-changing links (revoke, pause)
# are wired through rails-ujs to the right verb with the CSRF token and core's confirmation,
# and land back on the tab they were pressed on.
class ReporterDashboardsAdminOverviewSystemTest < ReporterDashboardsSystemTestCase
  Schedule = RedmineReporterDashboards::Schedule
  Document = RedmineReporterDashboards::Document

  def setup
    super
    @template = Template.create!(project: @project, author: @author, name: 'Weekly board',
                                 content: '<p>body</p>')
    @schedule = Schedule.create!(project: @project, template: @template, author_id: @author.id,
                                 repeat: 'weekly', start_date: Date.new(2026, 1, 5),
                                 enabled: true)
    document = Document.create!(template_id: @template.id, project_id: @project.id,
                                expires_at: 60.days.from_now)
    @link, = ShareLink.create_with_token!(template: @template, project: @project,
                                          created_by: @author,
                                          scope_kind: ShareLink::SCOPE_SNAPSHOT,
                                          rendered_document_id: document.id,
                                          expires_at: 30.days.from_now)
    # The base case signs in as jsmith; this page is an administrator's.
    Capybara.reset_sessions!
    log_user('admin', 'admin')
  end

  def test_an_administrator_revokes_a_link_and_pauses_a_schedule_from_the_overview
    visit '/admin'
    within('#admin-menu') { click_link 'Reports' }
    assert_selector 'h2', text: 'Reports'
    assert_selector '#tab-content-templates', visible: true
    assert_selector "#reporter-admin-template-#{@template.id}", text: 'Weekly board'

    # Share links: revoke, through core's confirmation.
    find('#tab-share_links').click
    within("#reporter-admin-share-link-#{@link.id}") do
      assert_text 'Working'
      accept_confirm { click_link 'Revoke' }
    end
    assert_selector '#flash_notice', text: 'The share link was revoked'
    assert_selector '#tab-content-share_links', visible: true
    within("#reporter-admin-share-link-#{@link.id}") do
      assert_text 'Revoked'
      assert_no_link 'Revoke'
    end
    eventually('the link was not revoked in the database') { @link.reload.revoked_at.present? }

    # Schedules: pause, then resume.
    find('#tab-schedules').click
    within("#reporter-admin-schedule-#{@schedule.id}") { click_link 'Disable' }
    assert_selector '#flash_notice', text: 'Successful update'
    assert_selector '#tab-content-schedules', visible: true
    within("#reporter-admin-schedule-#{@schedule.id}") do
      assert_text 'No'
      assert_link 'Activate'
    end
    eventually('the schedule was not paused in the database') { !@schedule.reload.enabled }

    within("#reporter-admin-schedule-#{@schedule.id}") { click_link 'Activate' }
    within("#reporter-admin-schedule-#{@schedule.id}") { assert_link 'Disable' }
    eventually('the schedule was not resumed in the database') { @schedule.reload.enabled }
  end
end

# frozen_string_literal: true

module ReporterDashboards
  # The CONTENT of the project settings tab "Reports and dashboards" (curator decision
  # 2026-12-12), loaded on demand.
  #
  # `app/views/common/_tabs.html.erb` renders every tab's partial on every request, so a tab
  # holding two lists would be paid for by everybody who came to rename the project. A REMOTE
  # tab (`getRemoteTab`, the mechanism core uses for an issue's time-entries and changesets
  # tabs) renders an empty container and fetches this action when the tab is opened. Project
  # settings stays as fast as it was.
  #
  # --- AUTHORIZATION ---
  #
  # The action is mapped by the same four permissions that open the four sections of the
  # tab (`Permissions::SETTINGS_TAB_CONTROLLER`), and Redmine's `authorize` passes on ANY
  # mapped permission, which is exactly "the actor may see at least one section". What each
  # section then shows is decided per section by `SettingsTab.allowed?`, the same check that
  # decides whether the tab is offered at all. Nobody gains access: the data is the data the
  # section's own page already shows to the same permission.
  #
  # WITHOUT JAVASCRIPT the tab link lands here as a normal request, so the same content is
  # rendered inside the page layout rather than as a bare fragment.
  class SettingsTabController < ApplicationController
    SettingsTab = RedmineReporterDashboards::SettingsTab

    # DECLARED, because Redmine sets `include_all_helpers = false`. The two lists use the
    # helpers of the pages they come from, and the icon shim lives in the dashboard's.
    helper :reporter_project_pages
    helper :'reporter_dashboards/templates'
    helper :'reporter_dashboards/schedules'

    menu_item :settings

    before_action :find_project_by_project_id
    before_action :authorize
    before_action :require_a_section

    def show
      @content = SettingsTab.content(@project, User.current)
      if request.xhr?
        render partial: SettingsTab::PARTIAL, locals: { content: @content }, layout: false
      else
        render :show
      end
    end

    private

    # THE SECOND HALF OF `authorize`. Redmine treats an action as a READ action when ANY permission
    # mapping it is `read: true`, so in a CLOSED project `authorize` passes for a holder of only
    # a non-read permission (`manage_reporter_project_tabs`, `mail_…`), who then has no section.
    # The tab is not offered to them; this makes the URL agree with the tab instead of answering
    # an empty 200.
    def require_a_section
      deny_access if SettingsTab.tab_action(@project, User.current).nil?
    end
  end
end

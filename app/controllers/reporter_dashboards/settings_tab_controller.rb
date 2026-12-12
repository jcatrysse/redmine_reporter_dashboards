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

    def show
      @content = SettingsTab.content(@project, User.current)
      if request.xhr?
        render partial: SettingsTab::PARTIAL, locals: { content: @content }, layout: false
      else
        render :show
      end
    end
  end
end

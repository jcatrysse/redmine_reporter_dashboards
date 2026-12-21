# frozen_string_literal: true

module ReporterDashboards
  # The settings form of a report block on My page, fetched when its owner clicks the gear
  # (Jan, 2026-12-21), as `ReporterProjectPagesController#report_settings` does for a project
  # dashboard. Rendered with the page it cost every view of My page the query, template and
  # project lists, per block, for a form that is opened now and then.
  #
  # A READ. Saving stays core's `my#update_page`, the only write path a my-page block has.
  # Nothing here names a user: the page, the stored settings and the lists offered are the
  # logged-in user's own. Without a login the answer is core's empty 401, and a block that is
  # not a report block on this user's My page is core's plain 404, whatever the reason.
  class MyPageController < ApplicationController
    before_action :require_login

    def report_settings
      # The actor is named here, once, and handed to the view (INV-1).
      @actor = User.current
      @block = params[:block].to_s
      return render_404 unless report_block_on_my_page?

      respond_to do |format|
        format.js
      end
    end

    private

    def report_block_on_my_page?
      RedmineReporterDashboards::WidgetReport.source_for(@block) &&
        RedmineReporterDashboards::UserStateScope.my_page_blocks(@actor.pref).include?(@block) &&
        RedmineReporterDashboards::WidgetReport.block_permitted?(@block, @actor)
    end
  end
end

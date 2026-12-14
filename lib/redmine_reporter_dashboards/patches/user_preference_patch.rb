# frozen_string_literal: true

module RedmineReporterDashboards
  module Patches
    # Build H1 — when a report block leaves somebody's my-page, or is pointed at another
    # template, what that user remembered inside it goes too.
    #
    # Core's `MyController#remove_block` and `#update_page` change the layout and the block
    # settings in `UserPreference#others` and save the preference; there is no hook a plugin
    # can reach in between, so the cleanup follows the save. It runs only when `others`
    # changed, and it is at most two DELETEs on the user's own rows.
    module UserPreferencePatch
      def self.included(base)
        base.class_eval do
          after_save :prune_reporter_dashboards_user_states, if: :saved_change_to_others?
        end
      end

      private

      def prune_reporter_dashboards_user_states
        return if user_id.nil?

        RedmineReporterDashboards::UserState.prune_my_page(user_id, self)
      end
    end
  end
end

unless UserPreference.included_modules.include?(RedmineReporterDashboards::Patches::UserPreferencePatch)
  UserPreference.include RedmineReporterDashboards::Patches::UserPreferencePatch
end

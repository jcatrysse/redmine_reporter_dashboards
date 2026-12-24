# frozen_string_literal: true

module RedmineReporterDashboards
  module Patches
    # Opens Project settings for a user who sees this plugin's tab there.
    #
    # The permissions do not map core's `projects#settings`. Redmine asks per ACTION whether a
    # closed project allows it, and one `read: true` permission mapping the action answers yes
    # for every role: whoever may edit the project then got a Settings page without a tab.
    module ProjectSettingsAccessPatch
      def allowed_to?(action, context, options = {}, &block)
        super || (context.is_a?(Project) && action.is_a?(Hash) &&
                  action[:controller] == 'projects' && action[:action] == 'settings' &&
                  SettingsTab::SECTIONS.any? { |_, permission| allowed_to?(permission, context, options, &block) })
      end
    end
  end
end

User.prepend RedmineReporterDashboards::Patches::ProjectSettingsAccessPatch

# frozen_string_literal: true

module RedmineReporterDashboards
  module Patches
    # Build H1 — a deleted user's remembered report state goes with them. The same shape as
    # `ProjectPatch`: an association with `dependent:` on the core model, which is how core
    # itself attaches a user's dependents (`has_one :preference, dependent: :destroy`).
    # `:delete_all`, because the rows have no callbacks and no dependents of their own.
    module UserPatch
      def self.included(base)
        base.class_eval do
          has_many :reporter_dashboards_user_states,
                   class_name: 'RedmineReporterDashboards::UserState',
                   foreign_key: 'user_id',
                   dependent: :delete_all
        end
      end
    end
  end
end

unless User.included_modules.include?(RedmineReporterDashboards::Patches::UserPatch)
  User.include RedmineReporterDashboards::Patches::UserPatch
end

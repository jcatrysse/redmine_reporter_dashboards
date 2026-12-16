# frozen_string_literal: true

module RedmineReporterDashboards
  # WHO MAY RECEIVE A REPORT FROM A PROJECT, said once for the ad-hoc mail form, the schedule
  # form and the scheduled delivery: only somebody who may view reports in that project. A
  # schedule stores its recipients, so the delivery asks again at send time rather than
  # trusting what was true when the list was saved.
  module ReportRecipients
    PERMISSION = :view_reporter_dashboards_reports

    # The rule itself, asked of Redmine: the role grant in this project, the module, the
    # project's status, and an administrator's bypass, all in `User#allowed_to?`.
    def self.permitted?(user, project)
      return false unless user.is_a?(::User) && project

      user.allowed_to?(PERMISSION, project)
    end

    # The members a form offers: active users whose roles in the project carry the
    # permission, by name. ONE QUERY FOR THE ROLES, NOT ONE PER MEMBER (the mail form's
    # measured N+1: +2 queries per member with `allowed_to?` in the loop). Every user listed
    # satisfies `permitted?`. `admins: true` also lists a member who is an administrator
    # without such a role, as `permitted?` allows: the schedule form, whose list is also the
    # check, must not drop one on the next save. The mail form leaves them out (see its
    # `recipient_choices`).
    def self.choices(project, admins: false)
      return [] unless project&.allows_to?(PERMISSION)

      permitted = ::Role.givable.select { |role| role.allowed_to?(PERMISSION) }
      project.memberships.active.preload(:principal, :roles).to_a
             .select { |member| (member.roles & permitted).any? || (admins && member.principal&.admin?) }
             .map(&:principal)
             .select { |principal| principal.is_a?(::User) && principal.active? }
             .uniq.sort_by { |user| user.name.to_s.downcase }
    end
  end
end

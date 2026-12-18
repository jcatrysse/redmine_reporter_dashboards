# frozen_string_literal: true

module RedmineReporterDashboards
  # One line of a template's trust history: trusted, kept on a save, or revoked, with who did
  # it, the digest it concerned and the body version it was. Written by `Template`, never
  # changed afterwards.
  class TrustEvent < RedmineReporterDashboards::Compat.base_record
    self.table_name = 'reporter_dashboards_trust_events'
    self.record_timestamps = false

    ACTIONS = %w[trusted kept revoked].freeze
    # Why a trust was revoked: somebody revoked it, the template was saved with changes, or it
    # was moved to another project.
    REASONS = %w[manual changed moved].freeze

    belongs_to :template,
               class_name: 'RedmineReporterDashboards::Template',
               inverse_of: :trust_events
    belongs_to :user, optional: true

    validates :action, inclusion: { in: ACTIONS }
    validates :reason, inclusion: { in: REASONS }, allow_nil: true

    before_save { self.created_at ||= Time.zone.now }

    def readonly?
      persisted?
    end
  end
end

# frozen_string_literal: true

module RedmineReporterDashboards
  # WHY A REPORT COULD NOT BE MADE, as one plain sentence that says what happened and what to
  # do, for the failures a reader can do something about (round 4, point 2).
  #
  # The headline (`Diagnostic::ORIGIN_LABEL_KEYS`) says only WHERE it failed: "This template
  # could not be rendered" over a report that was simply larger than a dashboard block may
  # hold left the reader nothing to act on. For these codes the sentence replaces the
  # headline on a block and the message everywhere else, which says the same in English
  # only; every other code keeps both. A limit on embedded images and files is not here: its
  # message already names both sizes and what to do (`ReportRun#run_budget_refusal`).
  #
  # A module, like `DegradationText`, because a My page block cannot reach this plugin's
  # helpers (`include_all_helpers = false`).
  module FailureText
    # `[origin, code] => { block:, page: }`. `block` is for a dashboard or My page block that
    # can link to the report's own page, where the limits are larger; `page` is for every
    # other surface, and for a block that cannot offer that link.
    KEYS = {
      [:template, :resource_limit] => { block: :text_reporter_failure_too_large_block,
                                         page: :text_reporter_failure_too_large },
      [:template, :deadline_exceeded] => { block: :text_reporter_failure_too_slow_block,
                                            page: :text_reporter_failure_too_slow },
      [:engine, :timeout] => { page: :text_reporter_failure_pdf_too_slow },
      [:engine, :readiness_timeout] => { page: :text_reporter_failure_pdf_too_slow }
    }.freeze

    # The locale key for this diagnostic on this surface (`:block` or `:page`), or nil.
    def self.key(diagnostic, surface = :page)
      return nil if diagnostic.nil?

      entry = KEYS[[diagnostic.origin, diagnostic.code.to_s.to_sym]]
      entry && (entry[surface] || entry[:page])
    end
  end
end

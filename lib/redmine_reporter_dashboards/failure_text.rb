# frozen_string_literal: true

module RedmineReporterDashboards
  # WHY A REPORT COULD NOT BE MADE, as one plain sentence that says what happened and what to
  # do, for the failures a reader can do something about (round 4, point 2).
  #
  # The headline (`Diagnostic::ORIGIN_LABEL_KEYS`) says only WHERE it failed: "This template
  # could not be rendered" over a report that was simply larger than a dashboard block may
  # hold left the reader nothing to act on. For these codes the sentence replaces the
  # headline on a block and the message everywhere else, which says the same in English
  # only; every other code keeps both. A limit on embedded images and files has a sentence on a
  # block only: elsewhere its message names both sizes and what to do (`ReportRun#run_budget_refusal`).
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
      [:engine, :readiness_timeout] => { page: :text_reporter_failure_pdf_too_slow },
      # Images embedded past the run's budget, for example from `| wiki: issue`. Only on a block:
      # everywhere else the message names both sizes, which a block has no room to explain.
      [:assets, :resource_limit] => { block: :text_reporter_failure_assets_too_large_block }
    }.freeze

    # The locale key for this diagnostic on this surface (`:block` or `:page`), or nil.
    def self.key(diagnostic, surface = :page)
      return nil if diagnostic.nil?

      entry = KEYS[[diagnostic.origin, diagnostic.code.to_s.to_sym]]
      entry && (entry[surface] || entry[:page])
    end

    # What the sentence interpolates: `limit`, the output limit in megabytes that applied.
    # Read from the failure (`TemplateRenderer` records it); a diagnostic without it, from
    # before the setting existed, gets the limit configured now for that surface.
    def self.options(diagnostic, surface = :page)
      bytes = diagnostic.detail.to_s[/\Aoutput_limit=(\d+)/, 1]&.to_i
      bytes ||= Liquid::OutputLimits.current.bytes(surface == :block ? :widget : :report)
      megabytes = bytes.fdiv(Liquid::OutputLimits::MEGABYTE)
      { limit: (megabytes % 1).zero? ? megabytes.to_i.to_s : format('%.1f', megabytes) }
    end
  end
end

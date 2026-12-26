# frozen_string_literal: true

require File.expand_path('batch_guard', __dir__)

module RedmineReporterDashboards
  module Render
    # THE BATCH LIMITS AN ADMINISTRATOR MAY CHANGE: how many documents one run may make, and
    # how long a whole batch may take. `BatchGuard` enforces them; its refusal tells the reader
    # that an administrator can raise the limit, and this is where.
    #
    # Read from the plugin settings and bounded on the way out, as `Liquid::OutputLimits` is:
    # a blank value means the default, and a non-numeric or out-of-range one falls back to it
    # and is recorded in `dropped` with a log line (FR-15).
    #
    # Raising the document limit does not raise what a run may hold in memory:
    # `ReportRun::MAX_RUN_ASSET_BYTES` stays a constant.
    class BatchLimits
      SETTINGS = {
        max_documents: { key: 'batch_max_documents', minimum: 1, maximum: 500,
                         default: BatchGuard::DEFAULT_MAX_DOCUMENTS },
        timeout_seconds: { key: 'batch_timeout_seconds', minimum: 10, maximum: 3600,
                           default: BatchGuard::DEFAULT_BATCH_TIMEOUT_MS / 1000 }
      }.freeze

      attr_reader :max_documents, :timeout_seconds, :dropped

      def self.from_settings(settings, logger: nil)
        source = settings || {}
        dropped = []
        values = SETTINGS.transform_values do |rule|
          coerce(source.key?(rule[:key]) ? source[rule[:key]] : source[rule[:key].to_sym], rule, dropped)
        end
        dropped.each do |entry|
          next unless logger.respond_to?(:warn)

          logger.warn("[reporter_dashboards] batch limit #{entry[:key]}=#{entry[:value].inspect} " \
                      "dropped: #{entry[:reason]}")
        end
        new(**values, dropped: dropped)
      end

      def self.current(logger: nil)
        settings = RedmineReporterDashboards.respond_to?(:plugin_settings) ? RedmineReporterDashboards.plugin_settings : {}
        from_settings(settings, logger: logger)
      end

      # The guard every caller that makes documents uses.
      def self.guard(logger: nil)
        limits = current(logger: logger)
        BatchGuard.new(max_documents: limits.max_documents,
                       batch_timeout_ms: limits.timeout_seconds * 1000, logger: logger)
      end

      def self.coerce(raw, rule, dropped)
        return rule[:default] if raw.nil? || raw.to_s.strip.empty?

        value = Integer(raw.to_s.strip, 10)
        return value if value.between?(rule[:minimum], rule[:maximum])

        dropped << { key: rule[:key], value: raw,
                     reason: "outside #{rule[:minimum]} to #{rule[:maximum]}; using #{rule[:default]}" }
        rule[:default]
      rescue ArgumentError, TypeError
        dropped << { key: rule[:key], value: raw, reason: "not a whole number; using #{rule[:default]}" }
        rule[:default]
      end
      private_class_method :coerce

      def initialize(max_documents:, timeout_seconds:, dropped: [])
        @max_documents = max_documents
        @timeout_seconds = timeout_seconds
        @dropped = dropped.freeze
        freeze
      end
    end
  end
end

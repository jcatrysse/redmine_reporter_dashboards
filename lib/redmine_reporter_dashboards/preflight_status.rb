# frozen_string_literal: true

require 'fileutils'
require 'json'
require 'tempfile'
require 'time'

module RedmineReporterDashboards
  # THE LAST PREFLIGHT, for the status line on the plugin settings' PDF tab (round 4,
  # point 5). The preflight used to be a page of its own, run from the Administration menu;
  # an administrator now sees the last result where the engine is chosen, and checks again
  # from there.
  #
  # Kept as a JSON file under `tmp/`, as a stored import is (`TemplatesController`): it is a
  # diagnostic, not data, and a lost file only means "not checked yet". Not in the plugin's
  # settings, because core's settings form replaces that whole Hash on every Apply.
  module PreflightStatus
    DIR = %w[tmp reporter_dashboards].freeze
    FILE = 'preflight.json'

    Status = Struct.new(:ran_at, :reports, keyword_init: true) do
      def ok?
        reports.any? && reports.all?(&:ok?)
      end
    end

    module_function

    def path
      Rails.root.join(*DIR, FILE)
    end

    # Writes the reports with the time they were made. Never raises for the file system: a
    # check that ran must not fail because its result could not be kept.
    def record(reports, ran_at: Time.now.utc)
      FileUtils.mkdir_p(path.dirname)
      body = JSON.generate('ran_at' => ran_at.utc.iso8601, 'reports' => reports.map(&:to_h))
      # A new file of its own per write (never a planted one), renamed over the last result.
      Tempfile.create([FILE, '.tmp'], path.dirname) do |file|
        file.write(body)
        file.close
        File.rename(file.path, path)
      end
      true
    rescue SystemCallError, IOError => e
      Rails.logger.warn("[reporter_dashboards] the preflight result could not be kept: #{e.class}: #{e.message}")
      false
    end

    # The last result, or nil when there is none or it cannot be read.
    def last
      return nil unless File.file?(path)

      data = object(JSON.parse(File.read(path)))
      Status.new(ran_at: Time.iso8601(data.fetch('ran_at')),
                 reports: Array(data['reports']).map { |report| report_from(object(report)) })
    rescue SystemCallError, IOError, JSON::ParserError, KeyError, ArgumentError, TypeError => e
      Rails.logger.warn("[reporter_dashboards] the last preflight result could not be read: #{e.class}: #{e.message}")
      nil
    end

    def report_from(hash)
      checks = Array(hash['checks']).map { |check| object(check) }.map do |check|
        Render::Preflight::Check.new(id: check['id'].to_s.to_sym, title: check['title'],
                                     state: check['state'].to_s.to_sym, detail: check['detail'],
                                     duration_ms: check['duration_ms'])
      end
      Render::Preflight::Report.new(engine_id: hash['engine'].to_s, engine_version: hash['engine_version'].to_s,
                                    checks: checks, duration_ms: hash['duration_ms'])
    end

    # A file that is JSON but not the shape `record` writes is as unreadable as one that is not.
    def object(value)
      raise TypeError, "expected an object, got #{value.class}" unless value.is_a?(Hash)

      value
    end
  end
end

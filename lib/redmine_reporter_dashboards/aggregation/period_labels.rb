# frozen_string_literal: true

require 'date'

module RedmineReporterDashboards
  module Aggregation
    # `label_format:` on `{% sql_aggregate %}` — period labels that read "Jan 2026" or
    # "Q1 2026" instead of the raw keys `2026-01` / `2026-Q1`. Build C, 2026-12-12.
    #
    # --- IT RUNS AFTER THE AGGREGATION, AND THAT IS ON PURPOSE ---
    #
    # The kernel keeps producing the raw key (`2026-Q1`) and the drill filter built from it.
    # This module only rewrites what a reader sees: the `label` of each bucket / row /
    # series entry whose `value` is a period key, the `series` and `labels` arrays, and the
    # `cells` hash of a crosstab row (keyed by series label, so it is rebuilt with the new
    # ones). `value`, `filter`, `url`, the counts and the order do not move, so a drill link
    # still lands on exactly the issues the bucket counted.
    #
    # --- THE FORMAT IS A WHITELIST, NOT strftime ---
    #
    # A template author supplies this string, so it is validated, never passed to a formatter
    # that would accept more. Directives (the date is the START of the period):
    #
    #   %Y  year               %y  two-digit year      %G  ISO year (weeks)
    #   %m  month 01-12        %B  month name          %b  abbreviated month name
    #   %d  day 01-31          %e  day 1-31            %V  ISO week 01-53
    #   %q  quarter 1-4 (NOT a strftime directive: strftime has none)     %%  a percent sign
    #
    # Month names come from the render's locale (`date.month_names`), not from `strftime`,
    # which is English only. Everything else must be a plain literal: letters, digits, space
    # and `- _ / . , : ( ) '`. At most MAX_LENGTH characters. Anything else is refused as a
    # whole — the labels stay as they were and the author is told (`aggregation_label_format_
    # invalid`), never a half-applied format.
    module PeriodLabels
      MAX_LENGTH = 40

      DIRECTIVE_RE = /%([YyGmBbdeVq%])/
      LITERAL_RE   = %r{\A[\p{L}\p{N} \-_/.,:()']*\z}

      module_function

      # true when `pattern` is non-blank, short, and made of whitelisted directives and
      # literals only.
      def valid?(pattern)
        text = pattern.to_s
        return false if text.strip.empty? || text.length > MAX_LENGTH

        LITERAL_RE.match?(text.gsub(DIRECTIVE_RE, ''))
      end

      # The first day of the period a raw key names, or nil for anything that is not a key
      # of that period type (the hidden bucket's marker, a stray value).
      def start_date(key, period)
        text = key.to_s
        case period.to_s
        when 'day'
          (m = /\A(\d{4})-(\d{2})-(\d{2})\z/.match(text)) && Date.new(m[1].to_i, m[2].to_i, m[3].to_i)
        when 'week'
          (m = /\A(\d{4})-W(\d{2})\z/.match(text)) && Date.commercial(m[1].to_i, m[2].to_i, 1)
        when 'quarter'
          (m = /\A(\d{4})-Q([1-4])\z/.match(text)) && Date.new(m[1].to_i, ((m[2].to_i - 1) * 3) + 1, 1)
        when 'year'
          (m = /\A(\d{4})\z/.match(text)) && Date.new(m[1].to_i, 1, 1)
        else
          (m = /\A(\d{4})-(\d{2})\z/.match(text)) && Date.new(m[1].to_i, m[2].to_i, 1)
        end
      rescue ArgumentError, RangeError
        nil
      end

      # `pattern` must be `valid?`. `date` is the period start.
      def render(date, pattern)
        pattern.gsub(DIRECTIVE_RE) do
          case Regexp.last_match(1)
          when 'Y' then date.year.to_s
          when 'y' then Kernel.format('%02d', date.year % 100)
          when 'G' then date.cwyear.to_s
          when 'm' then Kernel.format('%02d', date.month)
          when 'B' then month_name(date.month, 'date.month_names', Date::MONTHNAMES)
          when 'b' then month_name(date.month, 'date.abbr_month_names', Date::ABBR_MONTHNAMES)
          when 'd' then Kernel.format('%02d', date.day)
          when 'e' then date.day.to_s
          when 'V' then Kernel.format('%02d', date.cweek)
          when 'q' then (((date.month - 1) / 3) + 1).to_s
          else '%'
          end
        end
      end

      # ----------------------------------------------------------------------------
      # Applying it to a result
      # ----------------------------------------------------------------------------

      # Outcome of `apply`, so the caller can tell the author which of the two things went
      # wrong without this module knowing about diagnostics.
      #   :applied    the labels were rewritten
      #   :invalid    the format is not allowed
      #   :ineffective  valid, but there was no period axis, or two periods would have
      #                 shared one label (a chart cannot tell them apart)
      def apply(result, pattern, period:, group_period:, split_period:, series: false)
        return :invalid unless valid?(pattern)

        applied = false
        if series
          # the time series, which has a `labels` array and no buckets
          return relabel_series_labels(result, pattern, period) ? :applied : :ineffective
        end

        group_map = group_period ? axis_map(entries_of(result, %w[buckets rows]), pattern, period) : nil
        split_map = split_period ? axis_map(entries_of(result, %w[series_entries]), pattern, period) : nil
        return :ineffective if group_map == :collision || split_map == :collision

        applied |= relabel_entries(result, %w[buckets rows], group_map) if group_map
        if split_map
          applied |= relabel_split(result, split_map)
        end
        applied ? :applied : :ineffective
      end

      # { raw key => new label }, :collision when two different keys would read the same,
      # {} when the axis carries no period key.
      def axis_map(entries, pattern, period)
        map = {}
        entries.each do |entry|
          raw = entry['value']
          next if raw.nil? || map.key?(raw)

          date = start_date(raw, period)
          map[raw] = render(date, pattern) if date
        end
        # The labels that stay (Other, the empty bucket) count too: a new label equal to one
        # of them would merge two entries, and `cells` is keyed by label, so a count would vanish.
        kept = entries.reject { |entry| map.key?(entry['value']) }.map { |entry| entry['label'] }
        return :collision if (map.values + kept).uniq.length != map.values.length + kept.uniq.length

        map
      end

      def entries_of(result, keys)
        keys.flat_map { |key| result[key].is_a?(Array) ? result[key] : [] }.select { |entry| entry.is_a?(Hash) }
      end

      def relabel_entries(result, keys, map)
        changed = false
        entries_of(result, keys).each do |entry|
          label = map[entry['value']]
          next if label.nil?

          entry['label'] = label
          changed = true
        end
        changed
      end

      # The split axis is also the key of every row's `cells`, and `series` is the plain list
      # of labels a chart reads, so all three move together.
      def relabel_split(result, map)
        entries = entries_of(result, %w[series_entries])
        return false if map.empty?

        old_labels = entries.map { |entry| entry['label'] }
        entries.each { |entry| (label = map[entry['value']]) && entry['label'] = label }
        new_labels = entries.map { |entry| entry['label'] }
        result['series'] = new_labels if result['series'].is_a?(Array)

        entries_of(result, %w[rows]).each do |row|
          next unless row['cells'].is_a?(Hash)

          row['cells'] = old_labels.each_with_index.each_with_object({}) do |(old, index), cells|
            cells[new_labels[index]] = row['cells'][old]
          end
        end
        true
      end

      def relabel_series_labels(result, pattern, period)
        return false unless result['labels'].is_a?(Array)

        dates  = result['labels'].map { |key| start_date(key, period) }
        return false if dates.empty? || dates.any?(&:nil?)

        labels = dates.map { |date| render(date, pattern) }
        return false if labels.uniq.length != labels.length

        result['labels'] = labels
        true
      end

      # The render's locale first, then English. `I18n::ArgumentError` is what an unavailable
      # locale raises (a process with no translations loaded at all), which is "no names" here
      # and not a reason to lose the report's labels.
      def month_name(month, key, fallback)
        names = begin
          ::I18n.t(key, default: nil)
        rescue ::I18n::ArgumentError
          nil
        end
        name = names.is_a?(Array) ? names[month] : nil
        name.to_s.empty? ? fallback[month] : name.to_s
      end
    end
  end
end

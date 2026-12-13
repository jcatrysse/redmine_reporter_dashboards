# frozen_string_literal: true

require 'date'
require 'delegate'
require_relative 'period_labels'

module RedmineReporterDashboards
  module Aggregation
    # What `{% sql_aggregate %}` does around the aggregation kernel for the parameters
    # production templates asked for on 2026-12-12 (build F): `state:`, `closed_within_days:`,
    # drill URLs for the time series and for the open-past-due bucket, and the two small
    # edits to a finished crosstab (`series_empty_label:`, dropping a series that is zero by
    # construction).
    #
    # They live HERE, not in `QueryAggregator`, because that file is gate G7's frozen
    # kernel. Every one of them narrows the SCOPE before the kernel sees it, builds URLs after
    # the kernel is done, or edits the finished Hash, so the kernel's code, its golden corpus
    # and its exception ledger are untouched.
    #
    # No template text reaches SQL here. `state` is compared against a two-word list, the day
    # count is an Integer, the cutoff a Date the code computed.
    module TemplateOptions
      STATES = %w[open closed].freeze

      # A year of days times a century: far past any reporting window, and a bound that keeps
      # `Date - n` away from the range a database date type accepts.
      MAX_CLOSED_WITHIN_DAYS = 36_500

      # The URL builder plus the report query's own filter on a field. `DrillThrough` is a frozen
      # kernel file (G7), so what Build F needs to know about the query lives here: a link that adds
      # an open/closed status operator REPLACES the query's status filter, so the caller must
      # intersect with it (`Restriction#apply`).
      class QueryAwareBuilder < ::SimpleDelegator
        def initialize(builder, query)
          super(builder)
          @query = query
        end

        # {'operator', 'values'} of the query's filter on `field`, or nil.
        def inherited_filter(field)
          options = (@query.respond_to?(:filters) ? @query.filters : nil).to_h.transform_keys(&:to_s)[field.to_s]
          return nil if options.nil?

          { 'operator' => (options[:operator] || options['operator']).to_s,
            'values' => Array(options[:values] || options['values']).map(&:to_s) }
        end
      end

      module_function

      # Runs the block with `Time.zone` set to the render actor's zone (curator decision
      # 2026-12-13): the kernel buckets timestamps, and computes today and the window starts, in
      # `Time.zone`. THE ACTOR IS AN ARGUMENT, never `User.current`. An actor without a zone
      # counts in UTC, as core's `column::date` does. `Time.use_zone` is Rails' block-scoped setting
      # and restores the previous zone in an `ensure`, on an exception too; it is not state parked
      # on the thread beyond the block, which is what `no_thread_local.sh` forbids.
      #
      # When the database cannot convert (MySQL/MariaDB without the named-zone tables, or
      # ActiveRecord.default_timezone not UTC) the report counts in UTC and says so, rather than
      # have CONVERT_TZ answer NULL and drop rows.
      def with_actor_zone(actor, diagnostics = nil)
        zone = actor_zone(actor)
        if zone && !zone_convertible?(zone)
          diagnostics&.degrade(:aggregation_timezone_unsupported,
                               detail: "this database cannot convert to #{zone.name}; counted in UTC",
                               zone: zone.name)
          Rails.logger.warn("[sql_aggregate] time zone #{zone.name} unsupported by this database — counting in UTC")
          zone = nil
        end
        ::Time.use_zone(zone || 'UTC') { yield }
      end

      # True when the REPORT's counts are in UTC although its user has a zone of their own: the
      # fallback above. A link then has to say its bounds in UTC (`utc_links`), because Redmine
      # reads a plain date in the viewer's zone and the count was not made there.
      def utc_fallback?(actor)
        !actor_zone(actor).nil? && (::Time.zone.nil? || ::Time.zone.name == 'UTC')
      end

      # The kernel's own check (adapter, and MySQL's tables at all) AND, on MySQL/MariaDB, this
      # actor's zone as a SOURCE/DESTINATION PAIR: the named-zone tables can be partial (Brussels
      # converts, Auckland answers NULL), and a NULL bucket drops rows without a word. Cached per
      # pair. Outside the kernel on purpose.
      def zone_convertible?(zone)
        return false unless ::SqlAggregation::QueryAggregator.zone_conversion_supported?

        id = ::ActiveSupport::TimeZone.find_tzinfo(zone.name).identifier
        return true unless mysql_family?

        pair = [::SqlAggregation::QueryAggregator.stored_zone_identifier, id]
        PROBE_LOCK.synchronize do
          PROBE_CACHE.fetch(pair) { PROBE_CACHE[pair] = pair_convertible?(*pair) }
        end
      rescue StandardError
        false
      end

      PROBE_CACHE = {}
      PROBE_LOCK = Mutex.new

      def mysql_family?
        ::ActiveRecord::Base.connection.adapter_name.to_s.match?(/mysql|maria|trilogy/i)
      end

      # Overridable seam: one conversion on the database, non-NULL or not. `source` is a validated
      # identifier or "+00:00"; `destination` a validated IANA id.
      def pair_convertible?(source, destination)
        return false unless ::SqlAggregation::QueryAggregator::ZONE_IDENTIFIER.match?(destination)

        !::ActiveRecord::Base.connection
                             .select_value("SELECT CONVERT_TZ('2020-01-01 00:00:00', '#{source}', '#{destination}')").nil?
      end

      # The actor's own zone when it is not UTC, else nil.
      def actor_zone(actor)
        zone = actor.respond_to?(:time_zone) ? actor.time_zone : nil
        return nil if zone.nil?

        id = ::ActiveSupport::TimeZone.find_tzinfo(zone.name).identifier
        %w[UTC Etc/UTC].include?(id) ? nil : zone
      rescue StandardError
        nil
      end

      # Today in the zone in force (the actor's, inside `with_actor_zone`).
      def local_today
        ::Time.zone ? ::Time.zone.today : ::Time.now.utc.to_date
      end

      # `open` / `closed` (any case, surrounding space ignored), nil for "not given", and
      # :invalid for anything else, which the caller refuses rather than guesses at.
      def parse_state(value)
        text = value.to_s.strip.downcase
        return nil if text.empty?

        STATES.include?(text) ? text : :invalid
      end

      # Midnight, in the zone in force, of the day `days` before `today`: the same clock the period
      # axes and `on_time` bucket `closed_on` on.
      def cutoff_time(today, days)
        day = today - days
        ::Time.zone ? ::Time.zone.local(day.year, day.month, day.day) : Time.utc(day.year, day.month, day.day)
      end

      # `state` narrows to Redmine's own `is_closed` flag on the status, in a SUBQUERY so no
      # join is added to a scope that may already carry its own `issue_statuses` join (the
      # `IssueQuery#base_scope` one, or an aliased one). `closed_days` keeps every open issue
      # and only the closed issues whose `closed_on` is within the window.
      def narrow(scope, state:, closed_days:, today:)
        issues = ::Issue.arel_table
        closed_ids = ::IssueStatus.where(is_closed: true).select(:id)

        case state
        when 'open'   then scope = scope.where(issues[:status_id].not_in(closed_ids.arel))
        when 'closed' then scope = scope.where(issues[:status_id].in(closed_ids.arel))
        end

        if closed_days
          window = issues[:closed_on].gteq(cutoff_time(today, closed_days))
          scope = scope.where(issues[:status_id].not_in(closed_ids.arel).or(window))
        end
        scope
      end

      # The IssueQuery side of the same two options. A drill URL has to return exactly the
      # issues the bucket counted, so each element is given the extra filters that make it
      # so, or NO URL when they cannot be said as filters:
      #
      #   state            adds `status_id o|c`, unless the element already filters on status
      #                    (its own status value is the more specific statement, and the scope
      #                    only held statuses of that state anyway)
      #   closed_within    adds `closed_on >= cutoff` to an element that is on the closed
      #                    side. An element that is on the open side needs nothing. An
      #                    element that spans both, or says nothing about status, would link
      #                    to MORE than it counted ("open, plus the closed ones of the last
      #                    N days" is a union, and a union is not one IssueQuery), so it
      #                    gets no URL. The cutoff is an absolute date, the same UTC day the
      #                    count used.
      #
      # TWO CAVEATS, stated in the authoring guide: Redmine reads a date filter on a timestamp
      # in the VIEWER's time zone, the count in UTC, so the first and last hours of a period can
      # land in the neighbour's list; and a link REPLACES the report query's own status filter
      # (DrillThrough's merge rule), so under a saved query that filters one status the open /
      # closed operator lists more than the count did.
      class Restriction
        attr_reader :state, :closed_days

        # `utc_links: true` writes the window's bound as an exact UTC instant (see `utc_fallback?`).
        def initialize(state:, closed_days:, today:, utc_links: false)
          @utc_links = utc_links
          @state = state
          @closed_days = closed_days
          @cutoff = closed_days ? (today - closed_days) : nil
        end

        def active?
          !@state.nil? || !@closed_days.nil?
        end

        # `descriptors`: the element's own filters ([] for "the whole report"). The filters to
        # hand to the URL builder, or nil when the element cannot be expressed.
        # `narrow: true` intersects an `o`/`c` filter with the query's own status filter even
        # without `state:` / `closed_within_days:` (the time-series closed links, whose `c` is
        # added by this code). Without it an inactive restriction leaves every element as it was.
        def apply(descriptors, inherited_status = nil, narrow: false)
          list = Array(descriptors).compact
          return (narrow ? narrow_statuses(list, inherited_status) : list) unless active?

          status = list.find { |filter| field_of(filter) == 'status_id' }
          element_side = status && side_of(status)
          # An element whose own status contradicts the state (open_past_due under state: closed,
          # the `closed` bucket under state: open) is empty by construction; a link to it would
          # list issues the count excluded.
          return nil if @state && element_side && element_side != @state.to_sym

          out = list.dup
          if @state && status.nil?
            out << { 'field' => 'status_id', 'operator' => (@state == 'closed' ? 'c' : 'o'), 'values' => [''] }
          end
          out << closed_window_filter if @closed_days && (@state ? @state.to_sym : element_side) == :closed
          return nil if @closed_days && ![:open, :closed].include?(@state ? @state.to_sym : element_side)

          narrow_statuses(out, inherited_status)
        end

        private

        # `closed_on >= the cutoff day`, a plain date in the viewer's zone, which is the zone the
        # window was counted in.
        def closed_window_filter
          { 'field' => 'closed_on', 'operator' => '>=',
            'values' => [@utc_links ? TimeSeriesDrill.utc_start(@cutoff) : @cutoff.strftime('%Y-%m-%d')] }
        end

        # An `o` or `c` operator REPLACES the report query's own status filter in the link, so a
        # query restricted to one closed status would list every closed status. Intersect instead:
        # the query's allowed statuses that are on the requested side, as explicit ids, or no URL
        # when that is empty or cannot be said (an operator that is not a set of statuses).
        def narrow_statuses(list, inherited)
          return list if inherited.nil?

          list.each_with_object([]) do |filter, out|
            next out << filter unless field_of(filter) == 'status_id' && %w[o c].include?(operator_of(filter))

            narrowed = narrow_one(operator_of(filter) == 'c', inherited)
            return nil if narrowed.nil?

            out << narrowed
          end
        end

        def narrow_one(want_closed, inherited)
          op = inherited['operator'].to_s
          ids = inherited['values'].map(&:to_i)
          wanted = case op
                   when '*' then return { 'field' => 'status_id', 'operator' => (want_closed ? 'c' : 'o'), 'values' => [''] }
                   when 'o' then return want_closed ? nil : { 'field' => 'status_id', 'operator' => 'o', 'values' => [''] }
                   when 'c' then return want_closed ? { 'field' => 'status_id', 'operator' => 'c', 'values' => [''] } : nil
                   when '=' then ids
                   when '!' then status_flags.keys - ids
                   else return nil
                   end
          allowed = wanted.select { |id| status_flags.key?(id) && status_flags[id] == want_closed }
          allowed.empty? ? nil : { 'field' => 'status_id', 'operator' => '=', 'values' => allowed.map(&:to_s) }
        end

        def side_of(status)
          case operator_of(status)
          when 'c' then :closed
          when 'o' then :open
          when '='
            ids = Array(status['values'] || status[:values]).map(&:to_i)
            return nil if ids.empty? || ids.any? { |id| !status_flags.key?(id) }

            flags = ids.map { |id| status_flags[id] }

            flags.all? ? :closed : (flags.none? ? :open : nil)
          end
        end

        # One query per Restriction, not per element: a crosstab asks for every cell.
        def status_flags
          @status_flags ||= ::IssueStatus.pluck(:id, :is_closed).to_h
        end

        def field_of(filter)
          (filter['field'] || filter[:field]).to_s
        end

        def operator_of(filter)
          (filter['operator'] || filter[:operator]).to_s
        end
      end

      # F2: one URL per period for the series a filter can say exactly.
      #
      #   created    `created_on` within the period
      #   closed     `closed_on` within the period AND `status_id c`: the count takes the
      #              issues in a closed status NOW whose `closed_on` falls in the period, and
      #              `closed_on` survives a reopen, so the date alone would link to more
      #
      # `open_at_end` and `net` are not here: "open at the end of March" compares two dates of
      # one issue against a moment, and "created minus closed" is not a set of issues. They
      # carry no URL, and say so in the docs. Both lists are aligned with `labels`, with nil
      # where a period's URL could not be built.
      module TimeSeriesDrill
        module_function

        def urls(builder, keys, period, restriction, utc_links: false)
          created = []
          closed = []
          keys.each do |key|
            range = bounds(key, period)
            if range.nil?
              created << nil
              closed << nil
              next
            end
            created << url(builder, [range_filter('created_on', range, utc_links)], restriction)
            closed << url(builder, [range_filter('closed_on', range, utc_links),
                                    { 'field' => 'status_id', 'operator' => 'c', 'values' => [''] }], restriction)
          end
          { 'created_urls' => created, 'closed_urls' => closed }
        end

        def url(builder, descriptors, restriction)
          list = restriction.apply(descriptors, builder.inherited_filter('status_id'), narrow: true)
          list.nil? ? nil : builder.url_for(list)
        end

        # Plain dates: Redmine reads a date filter in the viewer's zone, and the counts are now made
        # in the actor's zone, which in an interactive render is the viewer. A mailed or scheduled
        # report is counted for its render-as user; a recipient in another zone may see an edge
        # difference after opening a link.
        def range_filter(field, range, utc_links = false)
          values = if utc_links
                     [utc_start(range.first), "#{range.last.strftime('%Y-%m-%d')}T23:59:59Z"]
                   else
                     [range.first.strftime('%Y-%m-%d'), range.last.strftime('%Y-%m-%d')]
                   end
          { 'field' => field, 'operator' => '><', 'values' => values }
        end

        def utc_start(date)
          "#{date.strftime('%Y-%m-%d')}T00:00:00Z"
        end

        # [first day, last day] of the period a label names, nil for a label that is not one.
        def bounds(key, period)
          first = PeriodLabels.start_date(key, period)
          return nil if first.nil?

          last =
            case period.to_s
            when 'day' then first
            when 'week' then first + 6
            when 'quarter' then (first >> 3) - 1
            when 'year' then Date.new(first.year, 12, 31)
            else first.next_month - 1
            end
          [first, last]
        end
      end

      # The open-past-due bucket of `on_time` is "status open AND due before today", two
      # filters on two fields, which the kernel's one-Hash `filter` cannot carry. The tag
      # asks for them here and stores them as `filters` on the entry; the other `on_time`
      # buckets stay unlinked (the on-time / late split compares two columns of one issue,
      # and "not yet due" includes issues with no due date at all).
      module OnTimeDrill
        PAST_DUE_KEY = 'open_past_due'

        module_function

        def annotate(result, group_by:, split_by:, today:)
          past_due = [
            { 'field' => 'status_id', 'operator' => 'o', 'values' => [''] },
            { 'field' => 'due_date', 'operator' => '<=', 'values' => [(today - 1).strftime('%Y-%m-%d')] }
          ]
          keys = []
          keys.concat(%w[buckets rows]) if on_time?(group_by)
          keys << 'series_entries' if on_time?(split_by)
          keys.each do |key|
            next unless result[key].is_a?(Array)

            result[key].each do |entry|
              entry['filters'] = past_due.map(&:dup) if entry.is_a?(Hash) && entry['value'] == PAST_DUE_KEY
            end
          end
          result
        end

        def on_time?(name)
          name.to_s.strip.casecmp('on_time').zero?
        end
      end

      # Edits to a finished crosstab, by series index. Every parallel structure moves
      # together (`series`, `series_entries`, each row's `counts` and `cells`, `matrix`,
      # `columns`), because a template reads any of them.
      module CrosstabEdit
        module_function

        # F6: the series' own empty bucket gets its own label. The empty bucket is the entry
        # with no stored value (`value` nil, and no `values` list, which only "Other" has).
        def relabel_empty_series(result, label)
          entries = result['series_entries']
          return result unless entries.is_a?(Array) && result['series'].is_a?(Array)

          index = entries.index { |entry| entry.is_a?(Hash) && entry['value'].nil? && !entry.key?('values') }
          return result if index.nil?

          old = result['series'][index]
          return result if old == label

          # A label already taken by another series would merge two columns in `cells`.
          return result if result['series'].each_with_index.any? { |name, i| i != index && name == label }

          result['series'][index] = label
          entries[index]['label'] = label
          Array(result['rows']).each do |row|
            next unless row.is_a?(Hash) && row['cells'].is_a?(Hash)

            row['cells'] = result['series'].each_with_index.to_h { |name, i| [name, Array(row['counts'])[i]] }
          end
          result
        end

        # F5: a series whose every count is zero and which cannot be anything else (the
        # caller decides that). Nothing is dropped when a count is non-zero.
        def drop_empty_series(result, value)
          entries = result['series_entries']
          return result unless entries.is_a?(Array) && result['series'].is_a?(Array)

          index = entries.index { |entry| entry.is_a?(Hash) && entry['value'] == value }
          return result if index.nil?
          return result unless Array(result['rows']).all? { |row| row.is_a?(Hash) && row['counts'].to_a[index].to_f.zero? }

          result['series'].delete_at(index)
          entries.delete_at(index)
          Array(result['rows']).each do |row|
            row['counts'].delete_at(index)
            row['cells'] = result['series'].each_with_index.to_h { |name, i| [name, row['counts'][i]] }
          end
          result['matrix'] = result['rows'].map { |row| row['counts'] } if result['matrix'].is_a?(Array)
          result['columns'].delete_at(index) if result['columns'].is_a?(Array)
          result
        end
      end
    end
  end
end

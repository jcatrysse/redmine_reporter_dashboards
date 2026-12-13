# frozen_string_literal: true

module RedmineReporterDashboards
  module Aggregation
    # Two dimensions production templates used to compute per issue, in Liquid or in
    # JavaScript, because the aggregation had no way to say them (build C, 2026-12-12):
    #
    #   open_closed   every issue is `open` or `closed`, by Redmine's own `is_closed` flag on
    #                 its status. A report that groups by status and sums the closed ones in
    #                 Liquid counts every issue as open the moment a status is renamed.
    #   on_time       what happened to an issue against its due date, for the question
    #                 "how many were completed on time".
    #
    # They live HERE and not in `QueryAggregator` because that file is gate G7's frozen kernel:
    # every code line in it is a declared hunk (`spec/golden/kernel_exception.rb`), and the
    # builders do not need to be there. The kernel carries one hook in `resolve_dimension`
    # that asks this module for a name it does not know; everything below is outside G7.
    #
    # Both builders return a `QueryAggregator::Dimension`, so ordering, zero-filled fixed
    # keys, collapsing, crosstabs, measures, `drill: true` and the field-visibility mask all
    # work on them exactly as on `age` or `period`.
    #
    # --- THE SQL IS A CONSTANT ---
    #
    # No template value reaches either statement. The CASE strings below are literals, the
    # bucket keys are Ruby constants, and the only thing the tag passes in is the dimension
    # NAME, which `resolve` compares against a closed list.
    #
    # --- THE STATUS JOIN ---
    #
    # `joins(:status)` is an ASSOCIATION join: ActiveRecord de-duplicates it against the
    # `IssueQuery#base_scope` one (`joins(:status, :project)`), and aliases its own join when the
    # scope already carries a hand-written join of `issue_statuses`, so either way the CASE below
    # binds to a real `issue_statuses`. Measured on PostgreSQL against a scope with no status join,
    # with one, with a LEFT join and with an aliased string join.
    #
    # --- THE MariaDB LIMITATION, STATED ONCE ---
    #
    # Both axes group on a CASE, like `age`: MariaDB with ONLY_FULL_GROUP_BY switched on
    # does not match a CASE in the select list to the same CASE in GROUP BY. PostgreSQL and
    # MySQL 8 do, and it is not MariaDB's default. See the note on `age_dimension`.
    module TemplateDimensions
      QueryAggregator = ::SqlAggregation::QueryAggregator

      NAMES = %w[open_closed on_time].freeze

      OPEN_CLOSED_KEYS = %w[open closed].freeze

      # Order is the order the axis prints: the good outcome first, the two open buckets last
      # because they are not outcomes yet, and `unknown` is not listed (see ON_TIME_UNKNOWN).
      #
      # F5 (2026-12-12): the one `open` bucket became two, relative to today's UTC day.
      # `open_past_due` is an open issue whose due date is before today; `open_not_due` is every
      # other open issue, including one with no due date at all (it is not late, and it has
      # nothing to be late against).
      ON_TIME_KEYS = %w[on_time late no_due_date open_past_due open_not_due].freeze

      # A CLOSED issue with no `closed_on`. Redmine sets `closed_on` whenever an issue
      # moves into a closed status, so this only exists for rows written behind Redmine's
      # back (a direct SQL import). It cannot be judged on time or late, and putting it in
      # either would invent an answer, so it gets its own bucket — which appears only when
      # such a row exists, like the stray keys of any other fixed axis.
      ON_TIME_UNKNOWN = 'unknown'

      OPEN_CLOSED_SQL = "CASE WHEN issue_statuses.is_closed THEN 'closed' ELSE 'open' END"

      # The comparison is on DATES: `issues.due_date` is a date and `closed_on` a timestamp,
      # so comparing them directly would call an issue closed at 15:00 on its due day late
      # (a date is midnight). CAST(... AS DATE) is the portable spelling on PostgreSQL and
      # MySQL/MariaDB. `closed_on` is stored in UTC, so "the day it was closed" is the UTC
      # day — the same clock the period axis buckets on.
      #
      # The open split compares `due_date` (a DATE) with TODAY'S UTC DAY, which the code computes
      # and quotes as a date literal: no template value is in the statement.
      def self.on_time_sql(today)
        # The DAY it was closed, in the zone in force (the render actor's; curator decision
        # 2026-12-13): a closing at 23:30 UTC is the next day for a viewer east of Greenwich.
        zoned_closed_on = QueryAggregator.zoned_timestamp_sql('issues.closed_on')
        "CASE WHEN issue_statuses.is_closed THEN " \
          "(CASE WHEN issues.closed_on IS NULL THEN '#{ON_TIME_UNKNOWN}' " \
          "WHEN issues.due_date IS NULL THEN 'no_due_date' " \
          "WHEN CAST(#{zoned_closed_on} AS DATE) <= issues.due_date THEN 'on_time' " \
          "ELSE 'late' END) " \
          "WHEN issues.due_date < DATE '#{today.strftime('%Y-%m-%d')}' THEN 'open_past_due' " \
          "ELSE 'open_not_due' END"
      end

      module_function

      # The dimension named `pseudo` (already downcased), or nil when this module does not
      # know the name — which is what lets the kernel carry on to its own "unknown
      # dimension" refusal.
      def resolve(pseudo, name, empty_label: nil)
        case pseudo
        when 'open_closed' then open_closed(name, empty_label: empty_label)
        when 'on_time'     then on_time(name, empty_label: empty_label)
        end
      end

      def open_closed(name, empty_label:)
        QueryAggregator::Dimension.new(
          name: name,
          sql: Arel.sql(OPEN_CLOSED_SQL),
          scope_filter: ->(scope) { scope.joins(:status) },
          fixed_keys: OPEN_CLOSED_KEYS.dup,
          label_map: lambda { |_raws|
            { 'open' => ::I18n.t(:label_open_issues, default: 'open'),
              'closed' => ::I18n.t(:label_closed_issues, default: 'closed') }
          },
          empty_label: empty_label.nil? ? QueryAggregator::DEFAULT_EMPTY_LABEL : empty_label.to_s,
          # Redmine's own status operators, so the link stays right whatever a status is
          # called and whichever statuses an administrator has marked closed.
          filter_field: 'status_id',
          filter_for: lambda { |raws|
            raws = Array(raws).map(&:to_s)
            next nil unless raws.length == 1 && OPEN_CLOSED_KEYS.include?(raws.first)

            { 'field' => 'status_id', 'operator' => raws.first == 'closed' ? 'c' : 'o', 'values' => [''] }
          }
        )
      end
      private_class_method :open_closed

      def on_time(name, empty_label:)
        QueryAggregator::Dimension.new(
          name: name,
          sql: Arel.sql(on_time_sql(Time.zone ? Time.zone.today : Time.now.utc.to_date)),
          scope_filter: ->(scope) { scope.joins(:status) },
          fixed_keys: ON_TIME_KEYS.dup,
          label_map: lambda { |_raws|
            { 'on_time' => ::I18n.t(:label_reporter_aggregation_on_time, default: 'On time'),
              'late' => ::I18n.t(:label_reporter_aggregation_late, default: 'Late'),
              'no_due_date' => ::I18n.t(:label_reporter_aggregation_no_due_date, default: 'No due date'),
              'open_past_due' => ::I18n.t(:label_reporter_aggregation_open_past_due,
                                          default: 'Open, past due'),
              'open_not_due' => ::I18n.t(:label_reporter_aggregation_open_not_due,
                                         default: 'Open, not yet due'),
              ON_TIME_UNKNOWN => ::I18n.t(:label_reporter_aggregation_closed_unknown,
                                          default: 'Closed, closing date unknown') }
          },
          empty_label: empty_label.nil? ? QueryAggregator::DEFAULT_EMPTY_LABEL : empty_label.to_s,
          # `due_date` is the field this axis READS, and that is what the field-visibility
          # mask keys on: where redmine_issue_field_visibility hides the due date from the
          # viewer, every issue of that project lands in one hidden bucket instead of
          # revealing which of them were late. There is deliberately NO drill filter here —
          # IssueQuery cannot compare two columns of one issue, so no URL could return
          # exactly the on-time issues, and a link that returned a different set than the
          # bucket counts would be worse than none. The one bucket a filter CAN say, open
          # and due before today, is two filters, which one Hash cannot carry: the tag adds
          # them (`TemplateOptions::OnTimeDrill`).
          filter_field: 'due_date',
          filter_for: ->(_raws) { nil }
        )
      end
      private_class_method :on_time
    end
  end
end

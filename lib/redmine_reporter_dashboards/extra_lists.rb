# frozen_string_literal: true

require 'json'

module RedmineReporterDashboards
  # Build H2 (Jan, 2026-12-14) — EXTRA LISTS: a template names up to five saved-query slots,
  # and a dashboard block fills each slot with one saved issue query chosen in its settings.
  # In the template, `queries.<name>` is an issues drop for that query, and
  # `{% sql_aggregate query_slot: <name> %}` aggregates over it.
  #
  # This module is the one definition of three things, so the template form, the bundle,
  # the block settings, the render and the linter cannot come to disagree about them:
  #
  #   * what a declared list IS (`List`, `parse`, `errors_for`)
  #   * which BLOCK SETTING carries a list's chosen query (`setting_key`)
  #   * how a chosen query id becomes a SLOT the render can read (`resolve`)
  #
  # --- THE SPECIAL CASE STAYS SPECIAL ---
  #
  # "For 99% of users nothing may change and nothing new may appear" (the brief). A
  # template with no extra lists stores NULL, renders no `queries` variable, draws no
  # extra pickers and exports no extra key. Every branch below that adds something is
  # gated on `lists.any?`.
  module ExtraLists
    MAX_LISTS = 5
    NAME_RE = /\A[a-z][a-z0-9_]{0,30}\z/
    MAX_LABEL = 60

    # THE BLOCK SETTING KEY. Flat, because `BlockSettings` refuses nested hashes on the
    # project dashboard (and that refusal is a control, not an accident). `query_id_` plus
    # a 31-character name is exactly `BlockSettings::MAX_KEY_LENGTH` (40), and the name
    # rule above guarantees the key matches `BlockSettings::KEY_RE`. `BlockSettings` reads
    # this prefix as an integer setting.
    SETTING_PREFIX = 'query_id_'

    List = Struct.new(:name, :label, keyword_init: true) do
      def to_h
        { 'name' => name, 'label' => label }
      end
    end

    # One resolved slot. `query` is nil when the list is not configured here: unset, gone,
    # or not visible to the render actor — the three are deliberately one state, so an id
    # cannot be probed for existence through the notice.
    Slot = Struct.new(:list, :query, keyword_init: true) do
      def name
        list.name
      end

      def label
        list.label
      end

      def configured?
        !query.nil?
      end
    end

    class << self
      # Stored text (or anything the form, the bundle or a spec hands the setter) to an
      # array of `List`. NEVER RAISES: a NULL column, a blank string and unparseable JSON
      # all read as "no lists", because this is called on every render of every template
      # and a broken value must degrade to the 99% case rather than take the report down.
      # Validation is `errors_for`'s job, on save.
      def parse(raw)
        entries = case raw
                  when nil then []
                  when String then decode(raw)
                  when Array then raw
                  when Hash then raw.values
                  else
                    raw.respond_to?(:to_unsafe_h) ? raw.to_unsafe_h.values : []
                  end
        Array(entries).filter_map { |entry| list_from(entry) }
      end

      # The column's text for a list of `List`, or nil for none (so "no lists" is NULL,
      # exactly as on a template saved before migration 013).
      def dump(lists)
        lists = Array(lists)
        return nil if lists.empty?

        JSON.generate(lists.map(&:to_h))
      end

      # Validation messages as `[attribute_key, i18n_key, interpolations]`, so the model
      # translates them in its own I18n context.
      def errors_for(lists)
        errors = []
        if lists.size > MAX_LISTS
          errors << [:error_reporter_extra_lists_too_many, { max: MAX_LISTS }]
        end
        lists.each do |list|
          unless list.name.match?(NAME_RE)
            errors << [:error_reporter_extra_lists_name, { name: list.name.slice(0, 40) }]
          end
          if list.label.empty?
            errors << [:error_reporter_extra_lists_label_blank, { name: list.name.slice(0, 40) }]
          elsif list.label.length > MAX_LABEL
            errors << [:error_reporter_extra_lists_label_long, { name: list.name.slice(0, 40),
                                                                 max: MAX_LABEL }]
          end
        end
        lists.group_by(&:name).each do |name, same|
          errors << [:error_reporter_extra_lists_duplicate, { name: name.slice(0, 40) }] if same.size > 1
        end
        errors.uniq
      end

      def setting_key(name)
        "#{SETTING_PREFIX}#{name}"
      end

      # The chosen query ids for `lists`, read from a block's settings, as
      # `{ name => raw_value }`. Both key shapes, for the same reason `WidgetReport`'s
      # `settings_value` takes both: my-page settings arrive symbol-keyed, the project
      # dashboard's string-keyed.
      def chosen_ids(lists, settings)
        Array(lists).each_with_object({}) do |list, out|
          key = setting_key(list.name)
          out[list.name] = settings && (settings[key] || settings[key.to_sym])
        end
      end

      # `{ name => Slot }` for every declared list. `ids` nil means "this surface has no
      # place to choose queries" (PDF, schedules, mail, share links, the template page), and
      # every slot is then unconfigured.
      #
      # RESOLVED EXACTLY LIKE `query_id:` (`Liquid::ScopeBinding.from_query_id`):
      # `IssueQuery.visible(actor).find_by(id:)`, with the actor explicit (INV-1). A nil
      # actor is refused rather than passed down, because `Query.visible` reads
      # `User.current` when handed none (HANDOVER §1, decision #1).
      def resolve(lists, ids, actor)
        return {} if lists.nil? || lists.empty?

        lists.each_with_object({}) do |list, out|
          raw = ids && (ids[list.name] || ids[list.name.to_sym])
          out[list.name] = Slot.new(list: list, query: visible_query(raw, actor))
        end
      end

      # The issues of a configured slot, in the query's own order — the list a reader sees
      # behind the query's name in Redmine. Built the way `IssueQuery#issues` builds it
      # (sort clause, the joins that sort clause needs, `issues.id DESC` as the tie-break
      # core adds), minus the grouping order, which a template list does not show.
      #
      # `base_scope` is the query's filters over `Issue.visible`, which is the scope the
      # `query_id:` path and the main `issues` list both start from.
      def ordered_scope(query)
        scope = query.base_scope
        order = Array(query.sort_clause).map(&:to_s).reject { |clause| clause.strip.empty? }
        tie = "#{::Issue.table_name}.id DESC"
        order << tie unless order.include?(tie) || order.include?("#{::Issue.table_name}.id ASC")
        joins = query.respond_to?(:joins_for_order_statement) ? query.joins_for_order_statement(order.join(',')) : nil
        scope = scope.joins(joins) unless joins.nil? || joins.empty?
        scope.order(order.map { |clause| Arel.sql(clause.to_s) })
      end

      private

      def visible_query(raw, actor)
        return nil if actor.nil?

        id = raw.to_s.strip
        return nil unless id.match?(/\A\d{1,10}\z/)

        ::IssueQuery.visible(actor).find_by(id: Integer(id, 10))
      end

      def decode(text)
        return [] if text.strip.empty?

        value = JSON.parse(text)
        value.is_a?(Array) ? value : []
      rescue JSON::ParserError
        []
      end

      # A row the form left blank (both fields empty) is not a list: the form always draws
      # five rows, and an author fills as many as they need.
      def list_from(entry)
        entry = entry.to_unsafe_h if entry.respond_to?(:to_unsafe_h)
        return nil unless entry.is_a?(Hash)

        name = (entry['name'] || entry[:name]).to_s.strip
        label = (entry['label'] || entry[:label]).to_s.strip
        return nil if name.empty? && label.empty?

        List.new(name: name, label: label)
      end
    end
  end
end

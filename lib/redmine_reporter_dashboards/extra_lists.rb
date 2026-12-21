# frozen_string_literal: true

require 'json'
require_relative 'reporting/report_scope'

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

    # Names a list may not take (independent review, m2). The template's own variables —
    # `query_slot: project` would read the `project` drop rather than the word — and the two
    # public methods every drop answers, which Liquid would call instead of looking the list
    # up (`queries.to_s`).
    RESERVED_NAMES = %w[issues issue time_entries time_entry project user query queries
                        template site to_s inspect].freeze

    # THE BLOCK SETTING KEY. Flat, because `BlockSettings` refuses nested hashes on the
    # project dashboard (and that refusal is a control, not an accident). `query_id_` plus
    # a 31-character name is exactly `BlockSettings::MAX_KEY_LENGTH` (40), and the name
    # rule above guarantees the key matches `BlockSettings::KEY_RE`. `BlockSettings` reads
    # this prefix as an integer setting.
    SETTING_PREFIX = 'query_id_'

    # The project a list uses when its query is "For all projects" (Jan, 2026-12-21), flat
    # beside the query. `proj_id_` and not `project_id_`: that plus a 31-character name is
    # 42, past `BlockSettings::MAX_KEY_LENGTH`; `proj_id_` gives 39 for every valid name,
    # and unlike `project_` it cannot spell `project_id`, the My page block's own key, for a
    # list named `id`. `BlockSettings` reads this prefix as an integer setting too.
    PROJECT_SETTING_PREFIX = 'proj_id_'

    # `optional` (Jan, 2026-12-18): a list the block may leave empty without a notice
    # above the report. Written to the JSON only when set, so the stored text of every
    # list saved before it is unchanged.
    List = Struct.new(:name, :label, :optional, keyword_init: true) do
      def to_h
        hash = { 'name' => name, 'label' => label }
        hash['optional'] = true if optional
        hash
      end
    end

    # One resolved slot. `query` is nil when the list is not configured here: unset, gone,
    # or not visible to the render actor — the three are deliberately one state, so an id
    # cannot be probed for existence through the notice.
    #
    # `actor` is the run's (independent review of H2, M1/M2): the rows are
    # `Issue.visible(actor)` explicitly. `project_ids` is this list's own bound
    # (`ExtraLists.resolve`, Jan, 2026-12-21). See `#scope`.
    Slot = Struct.new(:list, :query, :actor, :project_ids, keyword_init: true) do
      def name
        list.name
      end

      # The query's rows for THIS run, unordered — what `query_slot:` aggregates over.
      #
      # TWO BOUNDS THE QUERY ALONE DOES NOT CARRY, both found by the independent review:
      #
      #   * THE ACTOR, EXPLICITLY (INV-1). `IssueQuery#base_scope` is `Issue.visible` with no
      #     argument, i.e. whoever `User.current` is. The run actor's own visibility condition
      #     is ANDed on, so the rows are never more than the actor may see, whoever the
      #     ambient user is. (Today every surface that fills a list runs with the viewer as
      #     `User.current`; this makes it true by construction rather than by coincidence.)
      #   * THE REPORT'S PROJECT BOUND. The main list of a project block counts that project
      #     (and its subtree when Redmine includes subprojects); a global saved query picked
      #     for an extra list would otherwise count every project in reach, and the report
      #     would print two different scopes under one heading (§Findings S-14's shape).
      #     `ReportScope.bound_project_ids` is asked for the bound, so the two cannot drift.
      def scope
        return nil if query.nil? || actor.nil?

        relation = query.base_scope.where(::Issue.visible_condition(actor))
        project_ids.nil? ? relation : relation.where(project_id: project_ids)
      end

      # The query `{% sql_aggregate drill: true %}` links from, carrying this list's bound.
      def drill_query
        ::RedmineReporterDashboards::Reporting::ReportScope.drill_query(query, project_ids)
      end

      def label
        list.label
      end

      def configured?
        !query.nil?
      end

      def optional?
        list.optional == true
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
          if RESERVED_NAMES.include?(list.name)
            errors << [:error_reporter_extra_lists_reserved, { name: list.name }]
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

      def project_setting_key(name)
        "#{PROJECT_SETTING_PREFIX}#{name}"
      end

      # The chosen query ids for `lists`, read from a block's settings, as
      # `{ name => raw_value }`. Both key shapes, for the same reason `WidgetReport`'s
      # `settings_value` takes both: my-page settings arrive symbol-keyed, the project
      # dashboard's string-keyed.
      def chosen_ids(lists, settings)
        chosen(lists, settings) { |name| setting_key(name) }
      end

      # The chosen list projects, the same way: `{ name => raw_value }`.
      def chosen_projects(lists, settings)
        chosen(lists, settings) { |name| project_setting_key(name) }
      end

      # `{ name => Slot }` for every declared list. `ids` nil means "this surface has no
      # place to choose queries" (PDF, schedules, mail, share links, the template page), and
      # every slot is then unconfigured.
      #
      # RESOLVED EXACTLY LIKE `query_id:` (`Liquid::ScopeBinding.from_query_id`):
      # `IssueQuery.visible(actor).find_by(id:)`, with the actor explicit (INV-1). A nil
      # actor is refused rather than passed down, because `Query.visible` reads
      # `User.current` when handed none (HANDOVER §1, decision #1).
      #
      # `project:` is the block's project (nil: none, as on a My page block with no project
      # chosen). The bound per slot is `ReportScope.bound_project_ids`, the same call the main
      # list's bound comes from, asked with the project of THIS list (Jan, 2026-12-21):
      #
      #   1. the query has a project       that project (`bound_project_ids` decides)
      #   2. "For all projects"            the project chosen for the list (`projects`)
      #   3. none chosen for the list      the block's project
      #   4. no block project either       nil: everything the actor may see
      #
      # A list project the actor may not use (`WidgetReport.projects_for`, the set its picker
      # offers) leaves the slot unconfigured rather than falling back to the block's project:
      # the configurer asked for that project, and a wider or emptied list under the same
      # label is the wrong answer (fail closed, as `WidgetReport.my_page_project` does).
      #
      # `shared:` is the project dashboard: a private query does not resolve there, because
      # its picker does not offer one (`ReportScope.block_queries`).
      def resolve(lists, ids, actor, project: nil, projects: nil, shared: false)
        return {} if lists.nil? || lists.empty?

        lists.each_with_object({}) do |list, out|
          raw = ids && (ids[list.name] || ids[list.name.to_sym])
          query = visible_query(raw, actor, shared)
          list_project, usable = list_project(query, projects, list.name, actor)
          query = nil unless usable
          bound = query && Reporting::ReportScope.bound_project_ids(project: list_project || project,
                                                                    query: query)
          out[list.name] = Slot.new(list: list, query: query, actor: actor, project_ids: bound)
        end
      end

      # The issues of a configured slot, in the query's own order — the list a reader sees
      # behind the query's name in Redmine. Built the way `IssueQuery#issues` builds it
      # (sort clause, the joins that sort clause needs, `issues.id DESC` as the tie-break
      # core adds), minus the grouping order, which a template list does not show.
      #
      # The rows are `Slot#scope`: the query's filters, the actor's visibility, the report's
      # project bound.
      def ordered_scope(slot)
        query = slot.query
        scope = slot.scope
        order = Array(query.sort_clause).map(&:to_s).reject { |clause| clause.strip.empty? }
        tie = "#{::Issue.table_name}.id DESC"
        order << tie unless order.include?(tie) || order.include?("#{::Issue.table_name}.id ASC")
        joins = query.respond_to?(:joins_for_order_statement) ? query.joins_for_order_statement(order.join(',')) : nil
        scope = scope.joins(joins) unless joins.nil? || joins.empty?
        scope.order(order.map { |clause| Arel.sql(clause.to_s) })
      end

      private

      def visible_query(raw, actor, shared)
        return nil if actor.nil?

        id = raw.to_s.strip
        return nil unless id.match?(/\A\d{1,10}\z/)

        Reporting::ReportScope.block_queries(::IssueQuery, actor, shared: shared)
                              .find_by(id: Integer(id, 10))
      end

      def chosen(lists, settings)
        Array(lists).each_with_object({}) do |list, out|
          key = yield(list.name)
          out[list.name] = settings && (settings[key] || settings[key.to_sym])
        end
      end

      # `[project, usable]` for one list. Only a "For all projects" query reads the list's
      # own project; a query with a project brings its own (rule 1), whatever is stored.
      def list_project(query, projects, name, actor)
        return [nil, true] if query.nil? || query.project

        id = (projects && (projects[name] || projects[name.to_sym])).to_s.strip
        return [nil, true] if id.empty?
        return [nil, false] unless id.match?(/\A\d{1,10}\z/)

        project = WidgetReport.projects_for(actor: actor).find_by(id: Integer(id, 10))
        [project, !project.nil?]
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

        List.new(name: name, label: label, optional: optional_flag?(entry))
      end

      # The form posts "1" for a ticked box, a bundle and the stored JSON carry `true`.
      def optional_flag?(entry)
        value = entry.key?('optional') ? entry['optional'] : entry[:optional]
        [true, '1', 'true'].include?(value)
      end
    end
  end
end

# frozen_string_literal: true

require_relative 'record_drop'
require_relative 'project_drop'
require_relative '../../aggregation/field_visibility'

module RedmineReporterDashboards
  module Liquid
    module Drops
      # BUILD A (2026-12-12) — `query`, THE SAVED QUERY A REPORT IS BUILT ON.
      #
      # Production templates rebuilt the query from `.base_url`: they split the drill
      # URL's query string to find the filters, or cut the path to find the issue list.
      # That is fragile (the string's shape is `DrillThrough`'s, and it drops its columns
      # past the length cap) and it is the reason this drop exists. It answers the same
      # questions in Redmine's own words: the query's name, the list it opens, its filters
      # and its sort.
      #
      # --- WHAT THE ACTOR MAY SEE, AND NOTHING MORE (INV-1, INV-3) ---
      #
      # `.for` builds one only for a query the RENDER ACTOR may see — `Query#visible?` with
      # the actor passed explicitly, never the ambient default (HANDOVER: a nil or absent
      # user argument in Redmine's visibility methods reads `User.current`). The caller
      # already resolved the query through `query_class.visible(actor)`, so this is a second
      # check rather than the first; a drop that trusts its caller is the shape that leaks
      # the day a caller changes.
      #
      # A filter or a sort on a field the actor cannot see is LEFT OUT, not printed:
      #
      #   * a custom field, unless `CustomField#visible_by?(project, actor)` — Redmine's own
      #     rule, with the actor explicit;
      #   * a core field `redmine_issue_field_visibility` hides from the actor in the query's
      #     project, read through the render's Batch as the issue drop and the counting tags
      #     do. With that plugin installed and NO project to ask about (a global query), every
      #     hideable field is left out for a non-administrator: fail closed.
      #
      # The values are the stored ones (`"me"`, an id, a date), exactly what Redmine puts
      # in the list's own URL; nothing is resolved to a name, so nothing is looked up that
      # the actor might not see.
      class QueryDrop < RecordDrop
        # The Redmine list each query class belongs to. A query of any other class (a
        # plugin's) has no list this drop knows, and `url` answers nil for it.
        LISTS = { 'IssueQuery' => 'issues', 'TimeEntryQuery' => 'time_entries' }.freeze

        CUSTOM_FIELD = /(?:\A|\.)cf_(\d+)\z/.freeze

        # The drop for `query`, or nil when there is no query or the actor may not see it.
        def self.for(query, context:)
          return nil if query.nil? || context.nil?
          return nil unless query.respond_to?(:visible?) && query.visible?(context.actor)

          new(query, context: context)
        end

        def name
          record.name.to_s
        end

        # The query's own list, absolute: `/projects/<identifier>/issues?query_id=<id>`,
        # or `/issues?query_id=<id>` for a global query used outside a project. Redmine
        # applies the saved filters, columns and sort itself, for whoever opens it.
        def url
          list = LISTS[record.class.name]
          return nil if list.nil? || record.id.nil?

          project = record.project || render_context.project
          path = project ? "/projects/#{project.identifier}/#{list}" : "/#{list}"
          absolute("#{path}?query_id=#{record.id}")
        end

        # The project the query is stored in, nil for a global query. `url` falls back to the
        # render's project for a global one; this does not, so a template can tell the two
        # apart.
        def project
          stored = record.project
          return nil if stored.nil? || !stored.visible?(actor)

          ProjectDrop.new(stored, context: render_context)
        end

        # [{ 'field' => 'status_id', 'operator' => 'o', 'values' => [''] }, ...] in the
        # query's own order, without the filters on a field the actor cannot see.
        def filters
          @filters ||= (record.filters || {}).filter_map do |field, options|
            next unless visible_field?(field.to_s)

            options ||= {}
            { 'field' => field.to_s,
              'operator' => (options[:operator] || options['operator']).to_s,
              'values' => Array(options[:values] || options['values']).map(&:to_s) }
          end
        end

        # [{ 'field' => 'id', 'direction' => 'desc' }, ...], the same rule.
        def sort
          @sort ||= record.sort_criteria.to_a.filter_map do |field, direction|
            next unless visible_field?(field.to_s)

            { 'field' => field.to_s, 'direction' => direction.to_s }
          end
        end

        def to_s
          name
        end

        private

        # BOTH RULES, NOT THE FIRST THAT APPLIES. `assigned_to.cf_4` is a custom field of the
        # ASSIGNEE: filtering on it says who the assignee is, so it is left out when the
        # custom field is hidden OR the assignee is. The first version returned after the
        # custom-field rule and printed it with the assignee hidden (caught by its own test).
        def visible_field?(field)
          if (match = CUSTOM_FIELD.match(field))
            return false unless custom_field_visible?(match[1].to_i)
          end

          hideable = ::RedmineReporterDashboards::Aggregation::FieldVisibility.filter_field(field) ||
                     sort_field(field)
          hideable.nil? || !hidden_core_fields.include?(hideable)
        end

        # Sort keys are column names (`assigned_to`, `due_date`), not filter names; a time-entry
        # query names the issue's as `issue.category`.
        def sort_field(field)
          field = field.delete_prefix('issue.')
          candidate = field.end_with?('_id') ? field : "#{field}_id"
          hideable = ::RedmineReporterDashboards::Aggregation::FieldVisibility::HIDEABLE_FIELDS
          return candidate if hideable.include?(candidate)

          hideable.include?(field) ? field : nil
        end

        def custom_field_visible?(id)
          @custom_fields ||= {}
          return @custom_fields[id] if @custom_fields.key?(id)

          field = ::CustomField.find_by(id: id)
          @custom_fields[id] = field ? field.visible_by?(record.project, actor) == true : false
        end

        def hidden_core_fields
          @hidden_core_fields ||=
            if !::RedmineReporterDashboards::Liquid::Batch.field_visibility_rule?
              []
            elsif actor.respond_to?(:admin?) && actor.admin?
              []
            elsif record.project.nil?
              ::RedmineReporterDashboards::Aggregation::FieldVisibility::HIDEABLE_FIELDS
            else
              Array(batch.hidden_core_fields(record.project)).map(&:to_s)
            end
        end
      end
    end
  end
end

# frozen_string_literal: true

require_relative 'support'

module RedmineReporterDashboards
  module Liquid
    module Filters
      # `group_by`, `group_by_custom_field`, `where_custom_field` — the three that turn a
      # flat collection into the shape a table or a legend needs — and `tagged_with`.
      #
      # --- `where` AND `sort_natural` ARE NOT HERE, AND THAT IS OQ-C's ANSWER ---
      #
      # §3.6 lists both among the filters to reimplement and asks, in `[OQ-C]`, which of
      # the set Liquid's own `StandardFilters` already provides. Measured on **4.0.4 and
      # 5.13.0**: both are provided by BOTH majors, both behave identically, and both
      # already work on the owned drops — `{{ issues | where: "done_ratio", 50 }}`
      # resolves through `Drop#[]` exactly as Liquid intends, because that is the same
      # boundary `Support.read` uses.
      #
      # So they are INHERITED. Reimplementing them would mean two behaviours to keep in
      # step with each other and with Liquid's documentation, and a divergence would be
      # invisible until a template disagreed with the docs. `spec_liquid/filters_spec.rb`
      # asserts the inherited pair still works on a drop, so "inherited" is a tested
      # claim rather than an assumption about a gem we do not control.
      #
      # `where_custom_field` IS here, because Liquid's `where` reads a PROPERTY and a
      # custom field is not one — it is a lookup through `custom_field_value`.
      module Grouping
        # `[{ "name" => …, "items" => [...], "size" => n }, …]`
        #
        # String keys, because Liquid looks a Hash up by string and a symbol-keyed hash
        # renders blank everywhere while raising nothing — the quietest way for a report
        # to come out empty.
        #
        # ORDER IS FIRST-APPEARANCE, not sorted. A caller that wants alphabetical says
        # so with `| sort`; a caller that grouped a scope the query already ordered would
        # be silently re-sorted by a filter that decided it knew better, and on a report
        # that is a wrong answer rather than a cosmetic one.
        def group_by(input, property = nil)
          buckets = Support.each(input).group_by { |item| Support.label(Support.read(item, property)) }
          buckets.map { |name, items| { 'name' => name, 'items' => items, 'size' => items.length } }
        end

        def group_by_custom_field(input, field)
          buckets = Support.each(input).group_by { |item| Support.label(Support.custom_field_value(item, field)) }
          buckets.map { |name, items| { 'name' => name, 'items' => items, 'size' => items.length } }
        end

        # With a value, the rows whose field equals it. Without one, the rows where the
        # field is filled in at all — which is Liquid's own two-arity `where` convention,
        # kept so an author does not have to learn a second rule.
        #
        # F1 (2026-12-12): the field's value is now what a person reads, so `"Ann Example"`
        # finds a user field. The STORED value still matches too (`"10"` finds the same
        # issues as before), because a template written against the old answer must keep
        # selecting the same rows.
        def where_custom_field(input, field, value = nil)
          Support.each(input).select do |item|
            found = Support.custom_field_value(item, field)
            if value.nil?
              Support.truthy?(found)
            else
              found.to_s == value.to_s || Support.custom_field_raw(item, field).to_s == value.to_s
            end
          end
        end

        # `{{ issues | tagged_with: "urgent, customer" }}` — the items carrying the tags
        # (redmine_tags), the base plugin's filter restored on 2026-11-25. `match` is
        # `all` (default: every tag), `any` (at least one) or `exclude` (none); anything else
        # answers an empty list, as there. Tags are a comma-separated String or an Array.
        #
        # An item's tags are read through `Support.read` — `tags`, as `IssueDrop` names
        # them, or `tag_list`, the base plugin's name, for a Hash. Without redmine_tags an
        # issue has none, so `all` and `any` answer empty and `exclude` answers everything.
        def tagged_with(input, tags, match = 'all')
          wanted = (tags.is_a?(Array) ? tags : tags.to_s.split(',')).map { |tag| tag.to_s.strip }
                                                                    .reject(&:empty?).uniq
          Support.each(input).select do |item|
            have = Array(Support.read(item, 'tags') || Support.read(item, 'tag_list')).map(&:to_s)
            # Not `Array#intersect?`: that is Ruby 3.1, above this plugin's floor.
            missing = wanted - have
            case match.to_s
            when 'all' then missing.empty?
            when 'any' then missing != wanted
            when 'exclude' then missing == wanted
            else false
            end
          end
        end

        # NO `private` SECTION. `NONE`, `label`, `truthy?` and `custom_field_value` live
        # in `Support`, which is not a filter module: Liquid inspects a filter module's
        # private and protected methods too, and `Strainer.add_filter` refuses the whole
        # module when one of those names is already a registered filter. See `colors.rb`
        # for the render that 500'd because of it.
      end
    end
  end
end

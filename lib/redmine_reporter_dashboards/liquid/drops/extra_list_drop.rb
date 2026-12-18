# frozen_string_literal: true

require_relative 'issues_drop'
require_relative 'query_drop'

module RedmineReporterDashboards
  module Liquid
    module Drops
      # `queries.<name>`: the issues of one extra list, plus what a template needs to title
      # it (Jan, 2026-12-18, the multiview). `query` is the chosen saved query as a
      # `QueryDrop` (name, url, filters, sort), nil when none is chosen or the actor may not
      # see it; `label` is the list's label from the template form.
      #
      # Neither name can collide with the collection's own lookup: `issues[42]` reads an
      # integer id, and `query` and `label` are not integers.
      class ExtraListDrop < IssuesDrop
        def initialize(scope, context:, query:, label:)
          @query_record = query
          @label = label.to_s
          super(scope, context: context)
        end

        def query
          return @query if defined?(@query)

          @query = QueryDrop.for(@query_record, context: render_context)
        end

        attr_reader :label
      end
    end
  end
end

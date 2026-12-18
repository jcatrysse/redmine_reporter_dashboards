# frozen_string_literal: true

require_relative 'extra_list_drop'
require_relative '../../extra_lists'

module RedmineReporterDashboards
  module Liquid
    module Drops
      # Build H2 (Jan, 2026-12-14) — `queries`, THE EXTRA LISTS A DASHBOARD BLOCK FILLS.
      #
      # `queries.lessons` is an `ExtraListDrop` (an `IssuesDrop` that also answers `query`
      # and `label`) over the saved query the block's owner chose for the list the template
      # declared as `lessons`. `queries[name]` reads the same list by a variable. Assigned
      # ONLY to a template that declares at least one list (`ReportRun#assigns_for`), so every
      # other template renders exactly as before.
      #
      # --- THE SAME LIST, BUILT THE SAME WAY ---
      #
      # The query was resolved once per run by `ExtraLists.resolve` —
      # `IssueQuery.visible(actor)`, the `query_id:` path's own lookup — and the rows are the
      # query's filters in the query's order (`ExtraLists.ordered_scope`). The row cap is the
      # main list's: `limit` is the run's own (the preview's 50, otherwise none) and the drop
      # layer's collection cap applies on top, recording a visible degradation when it bites.
      #
      # --- AN UNCONFIGURED LIST IS AN EMPTY LIST, NEVER NIL ---
      #
      # Unset, deleted and invisible are one state (an id must not be probeable through the
      # render) and the template gets an EMPTY `IssuesDrop` for it, so `{% for %}`,
      # `.size` and `.first` all behave without the author having to guard against nil. The
      # notice that says WHY it is empty is the caller's (`ReportRun` or the block partial),
      # outside the document.
      #
      # An UNDECLARED name answers nil, like any unknown variable, and the editor's linter
      # names it (`extra_lists.undeclared`).
      class QueriesDrop < ::Liquid::Drop
        def initialize(slots, context:, limit: nil)
          unless context.is_a?(RenderContext)
            raise ArgumentError,
                  'a queries drop needs a RenderContext (INV-1: the actor is explicit, ' \
                  "never ambient User.current). Got #{context.class}"
          end

          @slots = slots || {}
          @render_context = context
          @limit = limit
          @drops = {}
          super()
        end

        def liquid_method_missing(name)
          key = name.to_s
          slot = @slots[key]
          return nil if slot.nil?

          @drops[key] ||= ExtraListDrop.new(scope_for(slot), context: @render_context,
                                                             query: slot.query, label: slot.label)
        end

        def to_s
          "QueriesDrop(#{@slots.keys.join(', ')})"
        end

        def inspect
          to_s
        end

        private

        def scope_for(slot)
          return ::Issue.none unless slot.configured?

          scope = ::RedmineReporterDashboards::ExtraLists.ordered_scope(slot)
          @limit ? scope.limit(@limit) : scope
        end
      end
    end
  end
end

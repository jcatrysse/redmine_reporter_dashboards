# frozen_string_literal: true

require_relative '../compat'

module RedmineReporterDashboards
  module Liquid
    # THIS PLUGIN'S OWN LIQUID ENVIRONMENT: Liquid's standard tags and filters, this plugin's
    # tags, and nothing another plugin registered for the whole process.
    #
    # `Template.register_filter` and `Template.register_tag` write ONE registry per process,
    # and every plugin that parses Liquid reads it. A vendor gem several commercial plugins
    # share registers seven filter modules there when it is required, several under the
    # names of Liquid's own filters (`first`, `sort`, `where`, `concat`, `default`, `round`,
    # `ceil`, `floor`, `modulo`). With those plugins installed, a template here rendered
    # differently from its documentation and from a plain install (build AN, 2026-12-18).
    # So the parse and every render name this environment, never the process-wide one.
    #
    #   Liquid 5.5+   a private `Liquid::Environment`, handed to `Template.parse` and to the
    #                 `Liquid::Context`. Isolated in both directions: this plugin's tags are
    #                 registered only here, so no other plugin's template sees them.
    #   Liquid 4.x,   no Environment. Filters: a strainer class built from Liquid's own base
    #   5.0 .. 5.4    class with `StandardFilters` only, used by `IsolatedContext`. Tags: the
    #                 parser reads `Template.tags` and nothing else, so this plugin's tags are
    #                 still registered there as well (`Compat.register_global_liquid_tag`),
    #                 and `verify_tags!` refuses a parsed template holding any tag that is not
    #                 Liquid's own or this plugin's: a syntax error, as on 5.5+.
    #
    # The filter set is unchanged by this: this plugin's own filters were already added per
    # render (`TemplateRenderer#render`, `filters:`) and never registered globally.
    module IsolatedEnvironment
      @tags = {}.freeze
      @strainers = {}
      @lock = Mutex.new

      # A `Liquid::Context` whose filters are this environment's rather than the process's.
      # Only used where Liquid has no Environment; there `Context#strainer` would build its
      # strainer from the global one, which carries every filter any plugin registered.
      class IsolatedContext < ::Liquid::Context
        def strainer
          @strainer ||= IsolatedEnvironment.strainer_class(@filters).new(self)
        end
      end

      class << self
        # This plugin's tags, name => class. The process-wide registry is not consulted.
        attr_reader :tags

        def register_tag(name, klass)
          @lock.synchronize do
            @tags = @tags.merge(name.to_s => klass).freeze
            @environment = nil
          end
          Compat.register_global_liquid_tag(name.to_s, klass) unless Compat.liquid_environments?
        end

        # The options `Template.parse` needs to parse against this environment.
        def parse_options
          Compat.liquid_environments? ? { environment: environment } : {}
        end

        # Positional, as `Liquid::Context.new` is on both majors.
        def context(environments, registers, rethrow_errors, resource_limits)
          if Compat.liquid_environments?
            ::Liquid::Context.new(environments, {}, registers, rethrow_errors, resource_limits,
                                  {}, environment)
          else
            IsolatedContext.new(environments, {}, registers, rethrow_errors, resource_limits)
          end
        end

        # The strainer class a render with these filter modules uses. The linter asks it, so
        # "is this a filter" has one answer for the editor and the renderer.
        def strainer_class(filters)
          return environment.create_strainer(nil, filters).class if Compat.liquid_environments?

          @lock.synchronize do
            @base_strainer ||= base_strainer
            @strainers[filters] ||= subclass_strainer(@base_strainer, filters)
          end
        end

        # Without an Environment the parser looked every tag up in `Template.tags`, where any
        # plugin can register. A tag node whose class is neither this plugin's for that name
        # nor one of Liquid's own is refused with the error Liquid gives an unknown tag.
        def verify_tags!(template)
          return template if Compat.liquid_environments?

          visitor = ::Liquid::ParseTreeVisitor.for(
            template.root, Hash.new(->(node, _) { verify_tag!(node) })
          )
          visitor.visit
          template
        end

        private

        def environment
          @environment || @lock.synchronize do
            @environment ||= ::Liquid::Environment.build do |env|
              @tags.each { |name, klass| env.register_tag(name, klass) }
            end
          end
        end

        def base_strainer
          subclass_strainer(Class.new(Compat.liquid_strainer_root) { @filter_methods = Set.new },
                            [::Liquid::StandardFilters])
        end

        # Liquid 4 copies the parent's filter names only in its own cache; 5.x copies them in
        # `inherited`, and keeps the reader private.
        def subclass_strainer(base, filters)
          Class.new(base) do
            @filter_methods = base.filter_methods.dup if base.respond_to?(:filter_methods)
            filters.each { |filter| add_filter(filter) }
          end
        end

        def verify_tag!(node)
          return unless node.is_a?(::Liquid::Tag)
          return if @tags[node.tag_name] ? @tags[node.tag_name] == node.class : liquid_own?(node.class)

          error = ::Liquid::SyntaxError.new("Unknown tag '#{node.tag_name}'")
          error.line_number = node.line_number if node.respond_to?(:line_number)
          raise error
        end

        def liquid_own?(klass)
          klass.name.to_s.match?(/\ALiquid::\w+\z/)
        end
      end
    end
  end
end

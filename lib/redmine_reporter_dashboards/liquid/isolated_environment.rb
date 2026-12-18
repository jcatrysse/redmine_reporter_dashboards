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
    #                 Liquid's own or this plugin's: a syntax error, as on 5.5+. Liquid has
    #                 already built such a tag by then (its parse ran); its render never runs.
    #
    # The filter set is unchanged by this: this plugin's own filters were already added per
    # render (`TemplateRenderer#render`, `filters:`) and never registered globally.
    module IsolatedEnvironment
      @tags = {}.freeze
      @strainers = {}
      @lock = Mutex.new

      # Liquid's own tags on the versions without an Environment (4.x, 5.0 .. 5.4), by name.
      # Matched by name and constant, not by a `Liquid::` class-name pattern: another plugin
      # can define its tag inside `module Liquid`.
      CORE_TAGS = {
        'assign' => :Assign, 'break' => :Break, 'capture' => :Capture, 'case' => :Case,
        'comment' => :Comment, 'continue' => :Continue, 'cycle' => :Cycle,
        'decrement' => :Decrement, 'echo' => :Echo, 'for' => :For, 'if' => :If,
        'ifchanged' => :Ifchanged, 'include' => :Include, 'increment' => :Increment,
        'raw' => :Raw, 'render' => :Render, 'tablerow' => :TableRow, 'unless' => :Unless,
        '#' => :InlineComment
      }.freeze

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

          @strainers[filters] || @lock.synchronize do
            @base_strainer ||= base_strainer
            @strainers[filters] ||= subclass_strainer(@base_strainer, filters)
          end
        end

        # Without an Environment the parser looked every tag up in `Template.tags`, where any
        # plugin can register. A tag node whose class is neither this plugin's for that name
        # nor Liquid's own for that name is refused as a syntax error.
        def verify_tags!(template)
          return template if Compat.liquid_environments?

          ::Liquid::ParseTreeVisitor.for(template.root, Hash.new(method(:verify_tag))).visit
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

        # A `ParseTreeVisitor` callback: returns [item, context]. Nothing below Liquid's own
        # `comment` renders, so what Liquid parsed there is not checked: on 5.5+ it is not
        # parsed at all, and a template should not fail on one install and not on another.
        def verify_tag(node, context)
          return [nil, :comment] if context == :comment
          return unless node.is_a?(::Liquid::Tag)

          name = node.tag_name
          expected = @tags[name] || core_tag(name)
          raise tag_error(node, expected) unless expected && node.instance_of?(expected)

          [nil, :comment] if expected.equal?(core_tag('comment'))
        end

        def core_tag(name)
          constant = CORE_TAGS[name]
          ::Liquid.const_get(constant, false) if constant && ::Liquid.const_defined?(constant, false)
        end

        def tag_error(node, expected)
          error = ::Liquid::SyntaxError.new(
            if expected
              "Liquid's tag '#{node.tag_name}' is replaced by another plugin; reports do not " \
                'run the replacement'
            else
              "Unknown tag '#{node.tag_name}'"
            end
          )
          error.line_number = node.line_number if node.respond_to?(:line_number)
          error
        end
      end
    end
  end
end

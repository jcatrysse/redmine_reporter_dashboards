# frozen_string_literal: true

require 'cgi'

module RedmineReporterDashboards
  module Liquid
    # A String that is already HTML: escaped by the engine, produced by a filter whose output
    # is safe by its own rules (`escape`, `json`, `wiki`, ...), or marked by the author with
    # `| raw`. The output pass prints it as it is; everything else it escapes.
    #
    # WHY A CLASS AND NOT A FLAG ON THE STRING. A template cannot construct a Ruby object of
    # this class: Liquid literals are plain Strings, drops return plain Strings, and every
    # String method that builds a new string (`upcase`, `+`, `gsub`, `slice`, ...) returns a
    # plain String since Ruby 3.0. So "safe" survives only identity — the same object passed
    # along by `assign` or `default` — and any transformation of a safe value is text again.
    # A drop member that pretends to be safe is the plugin's own code, never ticket data.
    class SafeHtml < String
      def self.wrap(value)
        return nil if value.nil?
        return value if value.is_a?(SafeHtml)

        new(value.to_s).freeze
      end
    end

    # The output of `| json` and `| js`: text escaped for a SCRIPT, which is not the same as
    # escaped for HTML. Printed as it is inside `<script>`/`<style>` (where the browser decodes
    # no entity, so HTML escaping would corrupt it) and HTML-escaped everywhere else. In an
    # attribute that is exactly right: `data-x="{{ v | json }}"` decodes back to the JSON, and
    # its quotes can no longer end the attribute (independent review, finding E1: as SafeHtml,
    # `title="{{ v | json }}"` let a string value write an `onmouseover`).
    class ScriptSafe < String
      def self.wrap(value)
        return nil if value.nil?

        new(value.to_s).freeze
      end
    end

    # ESCAPE BY DEFAULT (curator decision 2026-12-12): every `{{ }}` output is HTML-escaped
    # unless its value is a `SafeHtml`.
    #
    # --- THE SEAM: THE PARSED TEMPLATE'S OUTPUT NODES, MARKED AT THE SINGLE PARSE SITE ---
    #
    # `Context#global_filter` is the obvious candidate and it is wrong, measured on both
    # majors: Liquid applies it inside `Variable#render`, and `{% assign %}` renders its
    # right-hand side through that same method (`assign.rb`, 4.0.4 and 5.14.1). Escaping there
    # would store `&lt;b&gt;` in every assigned variable, so `| size`, `contains`, `==` and any
    # later filter would operate on entities, and a literal assigned and printed later would be
    # escaped twice.
    #
    # The distinction Liquid does draw is structural: a `Variable` that sits in a block's
    # NODELIST is output, a `Variable` held by a tag (`assign`'s right-hand side) is not.
    # So `mark!` walks the parsed tree once and gives each output node a singleton `render`
    # that escapes what the original returns. Nothing global is patched — another plugin's
    # Liquid renders in the same process are untouched — and the walk runs inside
    # `TemplateRenderer#parse`, the one parse site `script/gates/single_parse.sh` enforces,
    # so every render path (preview, saved report, widget, My page, PDF, delivery, share link)
    # gets it without being able to forget it.
    #
    # The nodes that PRINT a value, on Liquid 4 and 5:
    #   Variable  `{{ x }}`                       render is overridden on both majors
    #   Echo      `{% echo x %}`, `{% liquid %}`  (5 only) its Variable is marked
    #   Cycle     `{% cycle a, "b" %}`            each non-literal value is wrapped
    #   Capture   `{% capture x %}`               its RESULT is marked safe (see below)
    #   Include / Render                          refused: no file system (TemplateRenderer)
    # Everything else prints literal template text, markup a tag built, or a number
    # (`increment`), or is a block whose body is walked.
    #
    # --- WHY A CAPTURE IS SAFE ---
    #
    # A capture's result is the rendered body: literal template text (the author's, trusted
    # under INV-9), output nodes that were escaped on the way in, and tag markup. There is no
    # way for ticket data to reach it unescaped except an explicit `| raw` inside it, which the
    # linter flags. Escaping it again on output would print `<td>` as text in every template
    # that builds rows with `{% capture %}`, a pattern in wide use, for no gain.
    module OutputEscaping
      module_function

      # The output-side escape. Numbers, booleans and nil render exactly as Liquid renders
      # them; an Array is escaped element by element and left for Liquid to join, as it does.
      #
      # `raw_text` is whether the node sits inside a `<script>` or `<style>` element (decided
      # once, at parse time, by `mark!`): only there is a `ScriptSafe` value printed unescaped.
      def value(obj, raw_text: false)
        case obj
        when SafeHtml, nil, true, false, Numeric then obj
        when ScriptSafe then raw_text ? obj : escape(obj)
        when Array then obj.map { |item| value(item, raw_text: raw_text) }
        else escape(stringify(obj))
        end
      end

      def escape(text)
        SafeHtml.new(CGI.escapeHTML(text.to_s)).freeze
      end

      # A value as TEXT again. Used where a safe value is consumed as data rather than
      # printed: `| json` of a captured string, a tag parameter. Without it a capture of
      # `R&D` would reach a chart title or a JSON string as `R&amp;D`.
      def text_of(obj)
        obj.is_a?(SafeHtml) ? CGI.unescapeHTML(obj.to_s) : obj
      end

      # The string Liquid itself would print. Liquid 5 routes this through `Utils.to_s`
      # (BigDecimal as `F`, Hash in its own inspect form); Liquid 4 calls `to_s`. Feature
      # detection, as `TemplateRenderer#build_context` does for the other 4/5 differences.
      def stringify(obj)
        if defined?(::Liquid::Utils) && ::Liquid::Utils.respond_to?(:to_s) &&
           ::Liquid::Utils.method(:to_s).arity != 0
          ::Liquid::Utils.to_s(obj)
        else
          obj.to_s
        end
      end

      # Walks the parsed template once. Returns the template.
      #
      # THE WALK ALSO READS THE LITERAL TEXT, in source order, to know whether each output node
      # sits inside a `<script>` or `<style>` element: `RawText` is fed every literal String the
      # walk passes, and each output node is stamped with the state at that point. A tag body
      # is walked in place, so `<script>{% for %}{{ x | json }}{% endfor %}</script>` is
      # inside. Branches of an `if` are read one after the other, which is the order they
      # appear in; a template that opens `<script>` in one branch and not in another is beyond
      # what any static reading can decide, and errs to "outside" only when it last saw a close.
      def mark!(template)
        visit(template.root, RawText.new)
        template
      end

      # A node is a String (literal text), a Variable (output), a tag, a block, or a
      # BlockBody; the last three expose their children through `nodelist`. A tag that holds
      # a Variable it does NOT print (`assign`) has no nodelist, so the walk never reaches it.
      # A comment's body is never output, so it is neither walked nor read.
      def visit(node, state)
        case node
        when nil then nil
        when String then state.feed(node)
        when ::Liquid::Variable then mark_output(node, state)
        else
          return if comment?(node)

          mark_tag(node, state)
          children = node.respond_to?(:nodelist) ? node.nodelist : nil
          Array(children).each { |child| visit(child, state) }
        end
      end

      def comment?(node)
        node.is_a?(::Liquid::Comment) || (defined?(::Liquid::Doc) && node.is_a?(::Liquid::Doc))
      end

      def mark_output(variable, state)
        variable.extend(EscapedOutput)
        variable.instance_variable_set(:@rrd_raw_text, state.inside?)
      end

      def mark_tag(node, state)
        if defined?(::Liquid::Echo) && node.is_a?(::Liquid::Echo)
          mark_output(node.variable, state)
        elsif node.is_a?(::Liquid::Cycle)
          wrap_cycle(node, state)
        elsif node.is_a?(::Liquid::Capture)
          node.extend(capture_module)
        end
      end

      # Whether the literal text read so far leaves us inside a `<script>` or `<style>`
      # element. Raw-text elements end only at their own end tag, which is what HTML does.
      class RawText
        OPEN = /<(script|style)\b[^>]*>/i

        def initialize
          @closing = nil
        end

        def inside?
          !@closing.nil?
        end

        def feed(text)
          rest = text.to_s
          loop do
            if @closing
              at = rest.downcase.index("</#{@closing}")
              return if at.nil?

              @closing = nil
              rest = rest[(at + 2)..]
            else
              match = OPEN.match(rest)
              return if match.nil?

              @closing = match[1].downcase
              rest = rest[match.end(0)..]
            end
          end
        end
      end

      # `{% cycle x, "b" %}` evaluates each entry with `context.evaluate`, which calls
      # `evaluate(context)` on anything that answers it. A literal is a plain value and stays
      # as written (the author's); a lookup is wrapped so its value is escaped. The cycle's
      # own key was computed from the entries at parse time, before this, so it is unchanged.
      def wrap_cycle(node, state)
        entries = node.instance_variable_get(:@variables)
        unless entries.is_a?(Array)
          raise ::Liquid::SyntaxError, 'cycle: cannot mark this Liquid version\'s cycle for escaping'
        end

        raw_text = state.inside?
        node.instance_variable_set(:@variables, entries.map do |entry|
          entry.respond_to?(:evaluate) ? EscapedExpression.new(entry, raw_text) : entry
        end)
      end

      # Liquid 5 stores the capture in `render_to_output_buffer`; Liquid 4 in `render`. The
      # other method exists on both and means something else on each, so the override is
      # chosen by which one Capture defines itself.
      def capture_module
        if ::Liquid::Capture.instance_methods(false).include?(:render_to_output_buffer)
          SafeCapture5
        else
          SafeCapture4
        end
      end

      def mark_capture(node, context)
        name = node.instance_variable_get(:@to)
        scope = context.scopes.last
        current = scope[name]
        scope[name] = SafeHtml.wrap(current) if current.is_a?(String)
      end

      module EscapedOutput
        def render(context)
          OutputEscaping.value(super, raw_text: @rrd_raw_text == true)
        end
      end

      class EscapedExpression
        def initialize(inner, raw_text)
          @inner = inner
          @raw_text = raw_text
        end

        def evaluate(context)
          OutputEscaping.value(context.evaluate(@inner), raw_text: @raw_text)
        end
      end

      module SafeCapture4
        def render(context)
          result = super
          OutputEscaping.mark_capture(self, context)
          result
        end
      end

      module SafeCapture5
        def render_to_output_buffer(context, output)
          result = super
          OutputEscaping.mark_capture(self, context)
          result
        end
      end
    end
  end
end

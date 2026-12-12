# frozen_string_literal: true

require 'cgi'

require_relative 'html_context'
require_relative 'output_policy'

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

    # What `| raw` returns: markup the AUTHOR asked to print as it is. Safe like any SafeHtml,
    # and additionally exempt from the attribute policy (`OutputPolicy`): an explicit `raw` in
    # an `href` or an unquoted attribute is the author's decision, as the escape itself is.
    class RawHtml < SafeHtml
      def self.wrap(value)
        return nil if value.nil?
        return value if value.is_a?(RawHtml)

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

    # `| json`: a complete JavaScript value (quoted if a string). Belongs in CODE position.
    class ScriptJson < ScriptSafe; end

    # `| js`: the CONTENTS of a JavaScript string literal. Belongs inside quotes.
    class ScriptString < ScriptSafe; end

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
      # THE WALK ALSO READS THE LITERAL TEXT, in source order, through `HtmlContext`, to know
      # whether each output node sits inside a real `<script>` or `<style>` element: only there
      # is a `ScriptSafe` value (`| json`, `| js`) printed raw. Every output node and tag is fed
      # to the tokenizer as one placeholder character, so `<script id="d-{{ id }}">` is still
      # a script tag. FAIL CLOSED wherever the reading cannot be sure, because the wrong answer
      # in one direction is a broken JSON block and in the other an injection:
      #
      #   * each body of a block (`if` branches, a `for` body, `case` arms) is read from a COPY
      #     of the state at the block; if any body ends somewhere else, the text after the
      #     block is read as plain text (`reset!`), never as "still inside a script";
      #   * a `{% capture %}` body is read as plain text from its start and never counts as
      #     inside a script, because it is printed elsewhere; it does not change the outer state;
      #   * a `{% raw %}`-shaped body (Liquid's raw, `{% mermaid %}`) is not markup to the walk;
      #     if it names a script or style tag, the text after it is read as plain text;
      #   * a comment's body is never output, so it is neither walked nor read.
      def mark!(template)
        walk(template.root.nodelist, HtmlContext.new)
        template
      end

      def walk(nodes, html)
        Array(nodes).each { |node| visit(node, html) }
      end

      def visit(node, html)
        case node
        when nil then nil
        when String then html.feed(node)
        when ::Liquid::Variable
          mark_output(node, html)
          html.feed(HtmlContext::PLACEHOLDER)
        else visit_tag(node, html)
        end
      end

      def visit_tag(node, html)
        return if comment?(node)

        mark_tag(node, html)
        if node.is_a?(::Liquid::Raw)
          body = node.instance_variable_get(:@body).to_s
          # Liquid's own `{% raw %}` prints its body as it is: that is literal text and is read
          # as such (review F4). A subclass (`{% mermaid %}`) prints something else built from
          # it: read only as a placeholder, and it taints unless the body is neutral.
          return html.feed(body) if node.instance_of?(::Liquid::Raw)

          html.taint! unless HtmlContext.neutral?(body)
          return html.feed(HtmlContext::PLACEHOLDER)
        end

        bodies = bodies_of(node)
        if bodies.empty?
          html.taint! unless known_tag?(node)
          html.feed(HtmlContext::PLACEHOLDER)
        elsif node.is_a?(::Liquid::Capture)
          bodies.each { |body| walk(body, HtmlContext.new.tap(&:never_raw!)) }
        else
          copies = bodies.map { |body| html.dup.tap { |copy| walk(body, copy) } }
          html.merge_branches!(copies)
        end
      end

      # A block's bodies: Liquid 4 and 5 answer `nodelist` with either the nodes of its one
      # body (`Block`) or one `BlockBody` per branch (`If`, `For`, `Case`).
      def bodies_of(node)
        children = node.respond_to?(:nodelist) ? Array(node.nodelist) : []
        return [] if children.empty?
        return children.map(&:nodelist) if children.all? { |child| child.is_a?(::Liquid::BlockBody) }

        [children]
      end

      # Tags whose output is known not to move the HTML state: Liquid's own (they print nothing,
      # a number or a value marked here) and this plugin's (complete elements or nothing). Any
      # other plugin's tag prints markup nobody here has read, which taints.
      KNOWN_TAG_NAMESPACES = %w[Liquid:: RedmineReporterDashboards:: SqlAggregation::
                                VersionMapping::].freeze

      def known_tag?(node)
        name = node.class.name.to_s
        KNOWN_TAG_NAMESPACES.any? { |prefix| name.start_with?(prefix) }
      end

      # RENDER-TIME TAINT. A safe value (`| raw`, a capture, `| wiki`, `issue.link`) is printed
      # as markup the parse-time reading never saw; it stood there as one placeholder. If that
      # markup is not complete on its own (`{{ "<!--" | raw }}`, a captured `<xmp>`), the rest of
      # this render no longer counts as inside a script. Kept in the render's registers, so it
      # is per render, and set in document order because output is.
      REGISTER_TAINT = :rrd_html_tainted

      #
      # `in_tag`: the output sits inside a start tag (an attribute value). There even complete
      # markup moves the state, because its own quotes end the value; so any safe value with a
      # `<` or a quote taints.
      def note_markup(obj, context, in_tag: false)
        values = obj.is_a?(Array) ? obj.flatten : [obj]
        return unless values.any? do |item|
          next false unless item.is_a?(SafeHtml)

          in_tag ? item.match?(/[<"']/) : (item.include?('<') && !HtmlContext.neutral?(item))
        end

        context.registers[REGISTER_TAINT] = true
      end

      def comment?(node)
        node.is_a?(::Liquid::Comment) || (defined?(::Liquid::Doc) && node.is_a?(::Liquid::Doc))
      end

      def mark_output(variable, html)
        variable.extend(EscapedOutput)
        site = html.site
        html.register_output(site)
        variable.instance_variable_set(:@rrd_site, site)
      end

      def mark_tag(node, html)
        if defined?(::Liquid::Echo) && node.is_a?(::Liquid::Echo)
          mark_output(node.variable, html)
        elsif node.is_a?(::Liquid::Cycle)
          wrap_cycle(node, html)
        elsif node.is_a?(::Liquid::Capture)
          node.extend(capture_module)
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

        # A LITERAL entry is printed exactly as written, and the walk stands the whole tag in as
        # one placeholder: a literal that can open or close a tag, an attribute or a string
        # would move the HTML state behind the tokenizer's back (cross-review of 138969b,
        # `{% cycle '<div title="', '' %}<script>{{ x | json }}`). Such a literal taints.
        # The cycle's own data entries print where the cycle is: the site is taken BEFORE its
        # literals are accounted for, which only affect what comes after.
        site = state.site
        state.register_output(site)

        literals = entries.select { |entry| entry.is_a?(String) }
        state.taint! if literals.any? { |entry| entry.match?(/[<>"'`=&]/) }
        # A non-empty literal also changes the text of the attribute value or script it is in,
        # which nobody can say at parse time (review F4: `onclick="f('{% cycle "'", "'" %}…`).
        if literals.any? { |entry| !entry.empty? }
          state.mark_uncertain!(value: state.in_value?, script: state.raw_text?)
        end
        node.instance_variable_set(:@variables, entries.map do |entry|
          entry.respond_to?(:evaluate) ? EscapedExpression.new(entry, site) : entry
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

      # Prints one output through the policy for the place it was found in (`@rrd_site`, from
      # `mark!`), then notes markup that could move the HTML state (render-time taint).
      def print(obj, site, context)
        # Render-time taint means the same as parse-time taint: nobody can say where this lands.
        site = site.merge(raw_text: false, tainted: true) if context.registers[REGISTER_TAINT]
        OutputPolicy.print(obj, site, context).tap do |printed|
          note_markup(printed, context, in_tag: site[:in_tag] == true) unless site[:raw_text]
        end
      end

      module EscapedOutput
        def render(context)
          OutputEscaping.print(super, @rrd_site || {}, context)
        end
      end

      class EscapedExpression
        def initialize(inner, site)
          @inner = inner
          @site = site
        end

        def evaluate(context)
          OutputEscaping.print(context.evaluate(@inner), @site, context)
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

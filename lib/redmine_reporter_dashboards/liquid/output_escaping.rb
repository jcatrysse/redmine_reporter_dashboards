# frozen_string_literal: true

require 'cgi'

require_relative 'html_context'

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

    # ESCAPE BY DEFAULT (curator decision 2026-12-12), and since the same day CONTEXTUAL: what a
    # printed value becomes depends on where in the finished document it lands.
    #
    # --- TWO PASSES ---
    #
    # 1. RENDER. Every output node (`{{ }}`, `{% echo %}`, a `{% cycle %}` value) prints a TOKEN
    #    instead of its value: `U+E000 <id> U+E001`. The value itself is kept in the render's
    #    registers under <id>. Numbers, booleans and nil print as before: they are safe anywhere.
    #    A token caught in a capture is read as text where the capture is used as data
    #    (`| json` of a capture, a tag parameter) through `text_of(value, context)`. The output
    #    length limit is enforced on the RESOLVED document (`TemplateRenderer`), since Liquid's
    #    own count sees tokens.
    # 2. RESOLVE (`OutputResolver`, called by `TemplateRenderer` on the finished body). The
    #    document is read from the start with `HtmlContext`, exactly as a browser will read it,
    #    and each token is replaced by what `OutputPolicy` allows at that point. The replacement
    #    is read on, so the next decision sees it.
    #
    # --- WHY NOT DECIDE WHILE PARSING ---
    #
    # That was the first design, and four independent review rounds kept finding the same class
    # of hole: a parse-time reading of the template is a GUESS at the document. A loop prints its
    # body several times, a branch prints one of its bodies, a capture prints elsewhere, a value
    # can name a tag or an attribute, earlier values change what a later one is part of. Each fix
    # added state to the guess. Reading the finished document has nothing to guess: the text is
    # the text.
    #
    # --- WHY NOT `Context#global_filter` ---
    #
    # It is applied in `Variable#render`, which `{% assign %}` uses as well (4.0.4 and 5.14.1), so
    # assigned values would be changed too. The output nodes are found by walking the parsed tree
    # at the single parse site (`mark!` in `TemplateRenderer#parse`): a Variable in a block's
    # nodelist is output, one held by a tag (`assign`) is not. Nothing global is patched.
    #
    # --- CAPTURES ---
    #
    # A capture's result is template text plus tokens: marked SafeHtml, and printed as it is,
    # which puts its tokens into the document where the capture is printed. They are resolved
    # there, in the context they actually land in.
    module OutputEscaping
      module_function

      TOKEN_OPEN = "\uE000"
      TOKEN_CLOSE = "\uE001"
      TOKEN = /\uE000(\d+)\uE001/.freeze
      PRIVATE = /[\uE000-\uE001]/.freeze
      REGISTER_OUTPUTS = :rrd_outputs

      # The text-context escape: what an output becomes in ordinary HTML text or a quoted
      # attribute. Numbers, booleans and nil as Liquid prints them; an Array element by element.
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

      # A value as TEXT. A safe value (escaped, a capture) is unescaped, and tokens inside it are
      # replaced by the text of the value they stand for (looked up in `context`'s registers;
      # without a context they are dropped), so `| json`, `| js` and tag parameters see what the
      # reader would read, never `&amp;` or a token.
      def text_of(obj, context = nil)
        return obj unless obj.is_a?(String)

        # A Liquid context, or anything else a caller hands `TagParams.resolve` (a Hash in its
        # specs): only a context has registers, and only a render made tokens.
        outputs = context.respond_to?(:registers) ? context.registers[REGISTER_OUTPUTS] : nil
        lookup = lambda do |match|
          value = outputs && outputs[match[/\d+/].to_i]
          value.nil? ? '' : plain_text(value, context)
        end
        if obj.is_a?(SafeHtml)
          CGI.unescapeHTML(obj.to_s.gsub(TOKEN) { CGI.escapeHTML(lookup.call(Regexp.last_match(0))) })
        else
          obj.to_s.gsub(TOKEN) { lookup.call(Regexp.last_match(0)) }
        end
      end

      # The string Liquid itself would print. Liquid 5 routes this through `Utils.to_s`
      # (BigDecimal as `F`, Hash in its own inspect form); Liquid 4 calls `to_s`.
      def stringify(obj)
        if defined?(::Liquid::Utils) && ::Liquid::Utils.respond_to?(:to_s) &&
           ::Liquid::Utils.method(:to_s).arity != 0
          ::Liquid::Utils.to_s(obj)
        else
          obj.to_s
        end
      end

      # PASS 1: the token for one output, its value kept in the registers.
      def tokenize(obj, context)
        return obj if obj.nil? || obj == true || obj == false || obj.is_a?(Numeric)

        outputs = (context.registers[REGISTER_OUTPUTS] ||= [])
        outputs << obj
        "#{TOKEN_OPEN}#{outputs.length - 1}#{TOKEN_CLOSE}"
      end

      # A value's text, private characters removed. An Array is one value.
      def plain_text(obj, context = nil)
        text =
          case obj
          when Array then obj.flatten.compact.map { |item| plain_text(item, context) }.join
          when String then text_of(obj, context).to_s
          when nil then ''
          else stringify(obj)
          end
        text.gsub(PRIVATE, '')
      end

      # Finds the output nodes. A node is a String (literal text), a Variable (output), a tag, a
      # block, or a BlockBody; the last three expose their children through `nodelist`. A tag that
      # holds a Variable it does NOT print (`assign`) has no nodelist, so the walk never reaches it.
      def mark!(template)
        walk(template.root.nodelist)
        template
      end

      def walk(nodes)
        Array(nodes).each do |node|
          case node
          when ::Liquid::Variable then node.extend(TokenOutput)
          when String, nil then nil
          else
            if defined?(::Liquid::Echo) && node.is_a?(::Liquid::Echo)
              node.variable.extend(TokenOutput)
            elsif node.is_a?(::Liquid::Cycle)
              wrap_cycle(node)
            elsif node.is_a?(::Liquid::Capture)
              node.extend(capture_module)
            end
            walk(children_of(node))
          end
        end
      end

      # A block's children: Liquid 4 and 5 answer `nodelist` with either the nodes of its one
      # body (`Block`) or one `BlockBody` per branch (`If`, `For`, `Case`).
      def children_of(node)
        return [] if node.is_a?(::Liquid::Raw)

        children = node.respond_to?(:nodelist) ? Array(node.nodelist) : []
        children.flat_map { |child| child.is_a?(::Liquid::BlockBody) ? Array(child.nodelist) : [child] }
      end

      # `{% cycle x, "b" %}` evaluates each entry with `context.evaluate`, which calls
      # `evaluate(context)` on anything that answers it. A lookup is wrapped so its value is
      # tokenized; a literal is the author's text and prints as written, which pass 2 reads.
      def wrap_cycle(node)
        entries = node.instance_variable_get(:@variables)
        unless entries.is_a?(Array)
          raise ::Liquid::SyntaxError, 'cycle: cannot mark this Liquid version\'s cycle for escaping'
        end

        node.instance_variable_set(:@variables, entries.map do |entry|
          entry.respond_to?(:evaluate) ? TokenExpression.new(entry) : entry
        end)
      end

      # Liquid 5 stores the capture in `render_to_output_buffer`; Liquid 4 in `render`.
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

      module TokenOutput
        def render(context)
          OutputEscaping.tokenize(super, context)
        end
      end

      class TokenExpression
        def initialize(inner)
          @inner = inner
        end

        def evaluate(context)
          OutputEscaping.tokenize(context.evaluate(@inner), context)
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

require_relative 'output_policy'
require_relative 'output_resolver'

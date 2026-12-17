# frozen_string_literal: true

require 'cgi'
require 'strscan'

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

      # THE TOKEN CHARACTERS NEVER SURVIVE INTO A SAFE VALUE, whichever route made it (`escape`,
      # `issue.link`, `| wiki`, a filter's result): only a capture, whose tokens the engine put
      # there, keeps them (`live_tokens?`). Done in the constructor so that no new route can
      # forget it (independent review, round 4: `s | escape` appended to a capture made a
      # token from ticket data live).
      #
      # `String.new` rather than `to_s` to read a String argument: a capture answers `to_s` with
      # its TEXT (`CaptureText`), and here its markup is wanted.
      def initialize(text = '')
        text = text.is_a?(String) ? String.new(text) : text.to_s
        text = text.gsub(/[\uE000-\uE001]/, '') unless self.class.live_tokens?
        super(text)
      end

      def self.live_tokens?
        false
      end
    end

    # WHAT A CAPTURE IS TO LIQUID ITSELF. Its bytes are markup plus tokens, which is what the
    # output pass needs; but a template also uses a capture as DATA — compares it, takes its
    # `size`, runs `replace` or `split` over it — and those would see the tokens, not the values
    # (independent review, round 5: `{% if c == "x" %}` was always false, `c | size` was the
    # token length, `c | replace: …` printed the token NUMBERS). So a capture answers `to_s`,
    # `size` and `length` with its DATA TEXT: the text Liquid held before escape-by-default,
    # each output as its own string (`OutputEscaping.data_text`). Liquid's filters reach a
    # String through `to_s` (4.0.4) or `Utils.to_s`, which calls `to_s` (5.14.1).
    #
    # This plugin's own code reads the markup with `String.new(capture)`, never `to_s`.
    #
    # The render it belongs to is kept on it (`@liquid_context`), and its texts are memoised in a
    # Hash made before the value is frozen: printing one large capture many times computes its
    # text once (review round 5, B).
    module CaptureText
      def self.included(base)
        base.extend(ClassMethods)
      end

      module ClassMethods
        def live_tokens?
          true
        end

        def build(markup, liquid_context)
          capture = new(markup)
          capture.instance_variable_set(:@liquid_context, liquid_context)
          capture.instance_variable_set(:@memo, {})
          capture.freeze
        end
      end

      attr_reader :liquid_context

      def memo
        @memo || {}
      end

      def to_s
        OutputEscaping.data_text(self)
      end

      def size
        to_s.size
      end

      def length
        size
      end
    end

    # A `{% capture %}` result: template text plus the TOKENS of the outputs inside it. The one
    # kind of value whose tokens are live (resolved where the capture is printed, read as text by
    # `text_of`). Every other value has the token characters stripped on its way in, so ticket
    # data cannot forge a token (independent review, round 3, K1).
    class SafeCapture < SafeHtml
      include CaptureText
    end

    # What `| raw` returns: markup the AUTHOR asked to print as it is. Safe like any SafeHtml,
    # and additionally exempt from the attribute policy (`OutputPolicy`): an explicit `raw` in
    # an `href` or an unquoted attribute is the author's decision, as the escape itself is.
    class RawHtml < SafeHtml
      def self.wrap(value)
        return nil if value.nil?
        return value if value.is_a?(RawHtml)
        return RawCapture.build(String.new(value), value.liquid_context) if value.is_a?(SafeCapture)

        new(OutputEscaping.strip_private(value.to_s)).freeze
      end
    end

    # `| raw` of a capture: still the author's markup, and its tokens stay live.
    class RawCapture < RawHtml
      include CaptureText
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

        new(value.to_s.gsub(/[\uE000-\uE001]/, '')).freeze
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
        SafeHtml.new(CGI.escapeHTML(strip_private(text.to_s))).freeze
      end

      def strip_private(text)
        text.include?(TOKEN_OPEN) || text.include?(TOKEN_CLOSE) ? text.gsub(PRIVATE, '') : text
      end

      # Whose tokens are live: a capture, raw or not.
      def live_tokens?(obj)
        obj.is_a?(SafeCapture) || obj.is_a?(RawCapture)
      end

      # A value as the BROWSER reads it: a safe value (escaped, a capture) is unescaped, and the
      # tokens inside a capture are replaced by the text of the outputs they stand for. The output
      # policy decides on this (a scheme, a name), and tag parameters receive it. Only a capture's
      # tokens are looked up; anywhere else the token characters are data and dropped.
      def text_of(obj, context = nil)
        return obj unless obj.is_a?(String)
        return strip_private(obj.to_s) unless obj.is_a?(SafeHtml)
        return strip_private(CGI.unescapeHTML(String.new(obj))) unless live_tokens?(obj)

        capture_text(obj, :text, context)
      end

      # A value as LIQUID held it before escape-by-default: plain text as it is, a safe value's
      # own string (`| escape` stays escaped, `| wiki` stays markup), a capture's literal text with
      # each output's own string in place of its token. What a capture compares as, measures as,
      # and what `| json` and `| js` carry (independent review B3: `| json` of a captured value
      # carries its text, not entities). Anything not a String is returned as it is.
      def data_text(obj, context = nil)
        return obj unless obj.is_a?(String)
        return strip_private(String.new(obj)) unless live_tokens?(obj)

        capture_text(obj, :data, context)
      end

      # A value's browser text, private characters removed. An Array is one value.
      def plain_text(obj, context = nil)
        case obj
        when Array then obj.flatten.compact.map { |item| plain_text(item, context) }.join
        when String then text_of(obj, context).to_s
        when nil then ''
        else strip_private(stringify(obj))
        end
      end

      # The first `limit` characters of `plain_text`, without building more of it than that for an
      # escaped value: the output policy decides a scheme or a name from a value's start, and
      # unescaping all of a large value for every print was linear per print (review round 5, B).
      # A capture's text is memoised on the capture, so it is built once.
      def text_head(obj, context, limit)
        case obj
        when SafeHtml
          return capture_head(obj, context, limit) if live_tokens?(obj)

          markup = String.new(obj)
          raw = markup[0, limit * 10].to_s
          # A cut inside an unfinished entity (`&#` takes any number of zeros) would hide what it
          # decodes to: then the whole value is read (review round 7).
          raw = markup if raw.length < markup.length && raw.match?(OPEN_ENTITY_END)
          head = strip_private(CGI.unescapeHTML(raw))[0, limit].to_s
          # A head shorter than the limit while there is more is not the start of the text (long
          # entities, stripped characters): then the whole value is read (review round 8).
          head.length < limit && raw.length < markup.length ? text_of(obj, context)[0, limit].to_s : head
        when String
          # Stripped AFTER the cut, U+E000 padding from ticket data emptied the head and hid a
          # `javascript:` behind it (independent review, round 8, F1).
          head = strip_private(obj[0, limit].to_s)
          head.length < limit && obj[limit] ? strip_private(obj)[0, limit].to_s : head
        when Array
          head = +''
          obj.flatten.compact.each do |item|
            head << text_head(item, context, limit - head.length)
            break if head.length >= limit
          end
          head
        when nil then ''
        else strip_private(stringify(obj))[0, limit].to_s
        end
      end

      # A capture's text of one kind, memoised on the capture and, per render, by its markup: a
      # text depends on nothing else, and `c | append: ''` makes a new capture with the same
      # markup each time (review round 6, F2). The table fills bottom-up, so the expansion below
      # never recurses (see `OutputTexts`).
      def capture_text(capture, mode, context = nil)
        memo = capture.memo
        return memo[mode] if memo.key?(mode)

        context ||= capture.liquid_context
        markup = String.new(capture)
        shared = capture_memo(context)
        text = shared&.[]([mode, markup]) || expand(markup, output_texts(context, mode), mode, context)
        shared[[mode, markup]] = text if shared
        memo[mode] = text unless memo.frozen?
        text
      end

      def capture_memo(context)
        return nil unless context.respond_to?(:registers)

        context.registers[:rrd_capture_texts] ||= {}
      end

      # The first `limit` characters of a capture's browser text, built only that far: a decision
      # on a name or an address needs its start, and expanding all of a large capture for each
      # one ran a widget render to 13 s (review round 6, F2). The escaped form is built to ten
      # times the limit (an entity is at most ten characters), then unescaped and cut.
      #
      # It falls back to the whole (memoised, deadline-checked) text when the head cannot be
      # trusted or would cost more than the text: a cut inside an unfinished entity (`&#` takes
      # any number of zeros, so `&#000…106;` hid a `j`), or more than HEAD_TOKENS outputs read
      # without reaching the length (empty outputs add nothing) (review round 7).
      HEAD_TOKENS = 1024
      OPEN_ENTITY_END = /&#?[A-Za-z0-9]*\z/.freeze

      def capture_head(capture, context, limit)
        context ||= capture.liquid_context
        memo = capture.memo
        return memo[:text][0, limit].to_s if memo.key?(:text)

        markup = String.new(capture)
        shared = capture_memo(context)&.[]([:text, markup])
        return shared[0, limit].to_s if shared

        table = output_texts(context, :text)
        want = limit * 10
        head = +''
        count = 0
        tokens = 0
        scanner = StringScanner.new(markup)
        until scanner.eos? || count >= want
          tokens += 1
          return capture_text(capture, :text, context)[0, limit].to_s if tokens > HEAD_TOKENS

          chunk = scanner.scan_until(TOKEN)
          if chunk.nil?
            piece = scanner.rest
            scanner.terminate
          else
            piece = chunk[0, chunk.length - scanner.matched.length]
            piece += CGI.escapeHTML(table ? table.text(scanner[1].to_i)[0, want].to_s : '')
          end
          head << piece
          count += piece.length
        end
        cut = head[0, want].to_s
        more = cut.length < head.length || !scanner.eos?
        result = strip_private(CGI.unescapeHTML(cut))[0, limit].to_s
        # Not the start of the text when cut inside an entity, or shorter than the limit while
        # there is more (stripped characters, long entities): read the whole (review round 8).
        if more && (cut.match?(OPEN_ENTITY_END) || result.length < limit)
          return capture_text(capture, :text, context)[0, limit].to_s
        end

        result
      end

      # Markup with tokens in it, as text of one kind. `table` nil: no render, tokens are dropped.
      # A full expansion is the one cost here that grows with the data, so the render's deadline
      # is checked before each.
      def expand(markup, table, mode, context = nil)
        Budget.from(context).check!('capture text') if context
        expanded = markup.gsub(TOKEN) do
          piece = table ? table.text(Regexp.last_match(1).to_i) : ''
          mode == :text ? CGI.escapeHTML(piece) : piece
        end
        expanded = CGI.unescapeHTML(expanded) if mode == :text
        expanded = strip_private(expanded)
        raise ::Liquid::MemoryError, 'Memory limits exceeded' if expanded.length > text_budget(context)

        expanded
      end

      def output_texts(context, mode = :text)
        return nil unless context.respond_to?(:registers) && context.registers[REGISTER_OUTPUTS]

        context.registers[:"rrd_output_#{mode}"] ||= OutputTexts.new(context, mode)
      end

      # THE TEXT OF EACH OUTPUT, of one kind (`:text`, the browser's; `:data`, Liquid's), computed
      # once per render, bottom-up. A capture only holds tokens of outputs printed BEFORE it, so
      # filling the table in id order needs no recursion: an accumulated capture nests one level
      # per loop row, and following that by recursion hit Ruby's stack (a SystemStackError, past
      # the typed-failure path) on a long loop. A token naming the same or a later id reads as
      # nothing. Each entry is bounded by TEXT_BUDGET, so a capture that doubles itself per row
      # raises `Liquid::MemoryError`, a typed failure.
      TEXT_BUDGET = 16_000_000

      # TEXT_BUDGET, or the render's own output limit where an administrator raised it above
      # that (`OutputLimits`), so a capture the report may print is not refused on its way.
      def text_budget(context)
        limits = context.resource_limits if context.respond_to?(:resource_limits)
        limit = limits.render_length_limit if limits.respond_to?(:render_length_limit)
        [limit.to_i, TEXT_BUDGET].max
      end

      class OutputTexts
        def initialize(context, mode)
          @context = context
          @mode = mode
          @texts = []
        end

        def text(id)
          outputs = @context.registers[REGISTER_OUTPUTS] || []
          return '' if id.negative? || id >= outputs.length

          (@texts.length..id).each { |index| @texts[index] = compute(outputs[index]) }
          @texts[id].to_s
        end

        private

        def compute(value)
          text =
            case value
            when Array then value.flatten.compact.map { |item| compute(item) }.join
            when String then string_text(value)
            when nil then ''
            else OutputEscaping.stringify(value)
            end
          text = OutputEscaping.strip_private(text)
          raise ::Liquid::MemoryError, 'Memory limits exceeded' if text.length > OutputEscaping.text_budget(@context)

          text
        end

        # A capture's tokens all name earlier ids, which are filled by now: `capture_text` finds
        # them in this table without recursing, and memoises the result on the capture.
        def string_text(value)
          return OutputEscaping.capture_text(value, @mode, @context) if OutputEscaping.live_tokens?(value)
          return String.new(value) if @mode == :data || !value.is_a?(SafeHtml)

          CGI.unescapeHTML(String.new(value))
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
      # `source`: the template's output node, so a notice about this output can name the line
      # and the expression an author has to change.
      def tokenize(obj, context, source: nil)
        return obj if obj.nil? || obj == true || obj == false || obj.is_a?(Numeric)

        outputs = (context.registers[REGISTER_OUTPUTS] ||= [])
        outputs << obj
        (context.registers[:rrd_output_sources] ||= [])[outputs.length - 1] = source if source
        "#{TOKEN_OPEN}#{outputs.length - 1}#{TOKEN_CLOSE}"
      end

      # `line 12: {{ x.created | join: "," }}` for the output being decided, or nil.
      def source_label(context)
        return nil unless context.respond_to?(:registers)

        id = context.registers[:rrd_current_output]
        node = id && (context.registers[:rrd_output_sources] || [])[id]
        return nil unless node.respond_to?(:raw)

        expression = "{{ #{node.raw.to_s.strip} }}"
        expression = "#{expression[0, 77]}...}}" if expression.length > 80
        line = node.respond_to?(:line_number) ? node.line_number : nil
        line ? "line #{line}: #{expression}" : expression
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
            elsif node.is_a?(::Liquid::Ifchanged)
              node.extend(ifchanged_module)
            end
            wrap_conditions(node)
            walk(children_of(node))
          end
        end
      end

      # `{% if c == "x" %}`, `contains`, `{% case c %}`: an operand that is a capture is compared
      # as its data text. `"x" == c` is Ruby's String#== on the capture's bytes, which no method on
      # the capture can change, so the operands are wrapped instead (review round 5, E).
      def wrap_conditions(node)
        return unless node.respond_to?(:blocks) && node.blocks.is_a?(Array)

        node.blocks.each do |condition|
          while condition.is_a?(::Liquid::Condition)
            condition.left = DataExpression.new(condition.left) if condition.left.respond_to?(:evaluate)
            condition.right = DataExpression.new(condition.right) if condition.right.respond_to?(:evaluate)
            condition = condition.child_condition
          end
        end
      end

      # The text `ifchanged` compares: every output by its data text. Each print has its own
      # token, so comparing the block's raw output never found two equal (review round 5, D).
      def ifchanged_key(block_output, context)
        expand(String.new(block_output), output_texts(context, :data), :data, context)
      end

      def ifchanged_module
        if ::Liquid::Ifchanged.instance_methods(false).include?(:render_to_output_buffer)
          Ifchanged5
        else
          Ifchanged4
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
        scope[name] = SafeCapture.build(String.new(current), context) if current.is_a?(String) && !current.is_a?(SafeCapture)
      end

      module TokenOutput
        def render(context)
          OutputEscaping.tokenize(super, context, source: self)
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

      class DataExpression
        def initialize(inner)
          @inner = inner
        end

        def evaluate(context)
          value = context.evaluate(@inner)
          OutputEscaping.live_tokens?(value) ? OutputEscaping.data_text(value, context) : value
        end
      end

      # Liquid 5: the block is rendered by `Block`, then compared by its data text.
      module Ifchanged5
        def render_to_output_buffer(context, output)
          block_output = +''
          ::Liquid::Ifchanged.superclass.instance_method(:render_to_output_buffer)
                             .bind_call(self, context, block_output)
          key = OutputEscaping.ifchanged_key(block_output, context)
          if key != context.registers[:rrd_ifchanged]
            context.registers[:rrd_ifchanged] = key
            output << block_output
          end
          output
        end
      end

      # Liquid 4: the same, in `render`.
      module Ifchanged4
        def render(context)
          context.stack do
            block_output = ::Liquid::Ifchanged.superclass.instance_method(:render).bind_call(self, context)
            key = OutputEscaping.ifchanged_key(block_output, context)
            if key == context.registers[:rrd_ifchanged]
              ''
            else
              context.registers[:rrd_ifchanged] = key
              block_output
            end
          end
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

require_relative 'execution_policy'
require_relative 'output_policy'
require_relative 'output_resolver'

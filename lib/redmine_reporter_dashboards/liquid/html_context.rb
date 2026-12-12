# frozen_string_literal: true

module RedmineReporterDashboards
  module Liquid
    # Where in an HTML document the text read so far leaves us: in text, in a tag, in which
    # attribute and how its value is quoted, in a comment, or inside a `<script>`/`<style>`
    # (raw text) or `<textarea>`/`<title>` (RCDATA) element. A small HTML5-shaped tokenizer, fed
    # piece by piece, because a template's literal text arrives in pieces between its `{{ }}`.
    #
    # TWO CALLERS, ONE ANSWER. `OutputEscaping` asks it whether a `| json` sits inside a real
    # `<script>` (only there is it printed raw); `TemplateLinter` asks it whether a `{{ }}` sits
    # in an event handler or an unquoted attribute value. A regexp answered the first question
    # until the independent review of 2026-12-12 fooled it with `<script>` written in a comment,
    # an attribute value, a `<textarea>` and an `<iframe srcdoc>` (finding X1), each of which
    # made `| json` print raw outside a script. A tokenizer does not read those as tags.
    #
    # Pure Ruby, no Liquid: the linter's DB-less specs load it without the gem.
    class HtmlContext
      RAW_TEXT = %w[script style].freeze
      RCDATA   = %w[textarea title].freeze
      # Elements whose content a browser parses some other way than this tokenizer models:
      # the other raw-text elements, and SVG/MathML, where `<script>` does not switch the
      # tokenizer (independent review, third pass). Meeting one TAINTS the rest of the document.
      TAINTING = %w[xmp iframe noembed noframes noscript plaintext svg math].freeze

      # True when `text`, read on its own from plain text, ends in plain text again and met
      # nothing tainting: a complete piece of markup (`<a href="…">x</a>`, a formatter's output)
      # that cannot change where the text around it stands.
      def self.neutral?(text)
        context = new.feed(text)
        context.state == :data && !context.tainted?
      end

      attr_reader :state, :element, :attribute

      def initialize
        @state = :data
        @element = nil   # the raw-text/RCDATA element we are inside, or the tag being read
        @attribute = +''
        @tag = +''
      end

      def initialize_copy(other)
        super
        @attribute = other.attribute.dup
        @tag = @tag.dup
      end

      # Inside a `<script>` or `<style>` element's content (not in its tag). Always false once
      # `never_raw!` was called — a capture body, which is printed somewhere else.
      def raw_text?
        @state == :rawtext && !@never_raw && !@tainted
      end

      # THE FAIL-CLOSED SWITCH. Once the reading has met something it cannot model (see
      # TAINTING, `reset!`, an end tag with attributes, markup it was not shown), it can no
      # longer promise where the browser is, so nothing after that point counts as inside a
      # script. A data block after such a construct is escaped and breaks visibly; the other
      # direction would be an injection. Copies inherit it, and it never clears.
      def taint!
        @tainted = true
      end

      def tainted?
        @tainted == true
      end

      def never_raw!
        @never_raw = true
      end

      # Inside an attribute VALUE, and how it is delimited: '"', "'", :unquoted, or nil.
      def value_quote
        case @state
        when :value_dq then '"'
        when :value_sq then "'"
        when :value_unq, :before_value then :unquoted
        end
      end

      def in_value?
        !value_quote.nil?
      end

      # Inside a start tag: its name, between attributes, or in a value.
      def in_tag?
        %i[tag_open tag attr_name after_attr_name before_value value_dq value_sq
           value_unq].include?(@state)
      end

      # A comparable snapshot, for "did this block change where we are?".
      def signature
        [@state, @element, @attribute, tainted?]
      end

      # Leave whatever we were in for plain text: the fail-closed answer when the walk cannot
      # know (a branch that changed the state, a raw body that names a script tag).
      def reset!
        taint!
        @state = :data
        @element = nil
        @attribute = +''
        @tag = +''
      end

      def feed(text)
        text = text.to_s
        i = 0
        n = text.length
        while i < n
          i = step(text, i, n)
        end
        self
      end

      private

      # One transition from position `i`; returns the next position. Text runs are skipped
      # with `index` rather than walked a character at a time.
      def step(text, i, n)
        case @state
        when :data then data(text, i)
        when :rawtext, :rcdata then text_run(text, i)
        when :comment then comment(text, i)
        when :bogus then until_after(text, i, '>')
        when :end_tag then end_tag(text, i)
        else tag(text[i], i)
        end
      end

      def data(text, i)
        at = text.index('<', i)
        return text.length if at.nil?

        rest = text[(at + 1), 3].to_s
        if rest.start_with?('!--')
          # `<!-->` and `<!--->` are complete (empty) comments to a browser.
          after = text[(at + 4), 2].to_s
          return at + 5 if after.start_with?('>')
          return at + 6 if after == '->'

          @state = :comment
          at + 4
        elsif rest.start_with?('!', '?')
          @state = :bogus
          at + 1
        elsif rest.start_with?('/') && rest[1].to_s.match?(/[A-Za-z]/)
          @state = :end_tag
          at + 2
        elsif rest[0].to_s.match?(/[A-Za-z]/)
          @state = :tag_open
          @tag = +''
          at + 1
        else
          at + 1
        end
      end

      def text_run(text, i)
        closing = "</#{@element}"
        at = text.downcase.index(closing, i)
        return text.length if at.nil?

        after = text[at + closing.length]
        return at + closing.length if after && !after.match?(%r{[\s/>]})

        @state = :end_tag
        @element = nil
        at + closing.length
      end

      # A comment ends at `-->` and, to a browser, also at `--!>`.
      def comment(text, i)
        ends = ['-->', '--!>'].filter_map { |marker| (at = text.index(marker, i)) && [at, marker] }
        return text.length if ends.empty?

        at, marker = ends.min_by(&:first)
        @state = :data
        at + marker.length
      end

      # An end tag's name runs to whitespace, `/` or `>`. Anything after the name is attributes,
      # which a browser reads (quoted `>` included) and this tokenizer does not: taint.
      def end_tag(text, i)
        at = text.index('>', i)
        segment = text[i...(at || text.length)]
        taint! if segment.match?(%r{[\s/][^\s/]})
        return text.length if at.nil?

        @state = :data
        at + 1
      end

      def until_after(text, i, marker)
        at = text.index(marker, i)
        return text.length if at.nil?

        @state = :data
        at + marker.length
      end

      WS = /[ \t\n\r\f]/.freeze

      # Inside a start tag, one character at a time.
      def tag(char, i)
        case @state
        when :tag_open
          # A tag name runs to whitespace, `/` or `>`, whatever else it contains: `<script.x>`
          # is an element called `script.x`, not a script (fourth review pass). NUL becomes
          # U+FFFD in a browser; it is not modelled, so it taints.
          if char == '>' then finish_tag
          elsif char.match?(WS) || char == '/' then @state = :tag
          else
            taint! if char == "\0"
            @tag << char.downcase
          end
        when :tag
          if char == '>' then finish_tag
          elsif !(char.match?(WS) || char == '/') then start_attribute(char)
          end
        when :attr_name
          if char.match?(WS) then @state = :after_attr_name
          elsif char == '/' then @state = :tag
          elsif char == '=' then @state = :before_value
          elsif char == '>' then finish_tag
          else @attribute << char.downcase
          end
        when :after_attr_name
          if char == '=' then @state = :before_value
          elsif char == '>' then finish_tag
          elsif char == '/' then @state = :tag
          elsif !char.match?(WS) then start_attribute(char)
          end
        when :before_value
          if char == '"' then @state = :value_dq
          elsif char == "'" then @state = :value_sq
          elsif char == '>' then finish_tag
          elsif !char.match?(WS) then @state = :value_unq
          end
        when :value_dq then @state = :tag if char == '"'
        when :value_sq then @state = :tag if char == "'"
        when :value_unq
          if char.match?(WS) then @state = :tag
          elsif char == '>' then finish_tag
          end
        end
        i + 1
      end

      def start_attribute(char)
        @state = :attr_name
        @attribute = +char.downcase
      end

      def finish_tag
        @attribute = +''
        taint! if TAINTING.include?(@tag)
        if RAW_TEXT.include?(@tag)
          @state = :rawtext
          @element = @tag
        elsif RCDATA.include?(@tag)
          @state = :rcdata
          @element = @tag
        else
          @state = :data
          @element = nil
        end
      end
    end
  end
end

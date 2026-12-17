# frozen_string_literal: true

require 'cgi'

module RedmineReporterDashboards
  module Liquid
    # A String read by CHARACTER offset in O(1), for `HtmlContext` and `JsLexer`.
    #
    # Both readers step through a piece one character at a time with `text[i]` and
    # `text.index(x, i)`. On a String that is not ASCII-only each of those costs O(i), because
    # Ruby counts characters from the start to find where character `i` is, so one `é` in a
    # 200 KB piece made reading it take 4 s (markup) and 17 s (a script) instead of 0.1 s
    # (round 4, point 1). This view counts once, keeps where each character starts, and answers
    # the few String methods the two readers use with the same values a String gives.
    # An ASCII-only piece is read as the String itself.
    class IndexedText
      def self.wrap(string)
        string.bytesize == string.length ? string : new(string)
      end

      attr_reader :length

      def initialize(string, starts = nil)
        @string = string
        # Searched as bytes: `byteindex` refuses an offset inside what it takes for a character,
        # and in a String with broken UTF-8 it takes a stray continuation byte for part of the
        # character before it, where `each_char` and `[]` read it as a character of its own.
        @bytes = string.b
        @starts = starts || string.each_char.with_object([0]) { |char, all| all << (all.last + char.bytesize) }
        @length = @starts.length - 1
      end

      def to_s
        @string
      end

      def [](start, count = nil)
        return range(start) if start.is_a?(Range)
        return @string[start, count] if start.negative? || (count && count.negative?)

        if count.nil?
          start < @length ? slice(start, 1) : nil
        else
          start <= @length ? slice(start, count) : nil
        end
      end

      def index(needle, offset = 0)
        return @string.index(needle, offset) if offset.negative? || !needle.is_a?(String) ||
                                                 !needle.ascii_only?
        return nil if offset > @length

        found = @bytes.index(needle.b, @starts[offset])
        found && @starts.bsearch_index { |start| start >= found }
      end

      def end_with?(*suffixes)
        @string.end_with?(*suffixes)
      end

      # ASCII only, as a browser compares tag names, so every character keeps its bytes and the
      # table is shared.
      def downcase_ascii
        IndexedText.new(@string.downcase(:ascii), @starts)
      end

      private

      def range(range)
        first = range.begin || 0
        last = if range.end.nil? then @length
               elsif range.exclude_end? then range.end
               else range.end + 1
               end
        return @string[range] if first.negative? || last.negative?
        return nil if first > @length

        slice(first, [last - first, 0].max)
      end

      def slice(start, count)
        stop = [start + count, @length].min
        @string.byteslice(@starts[start], @starts[stop] - @starts[start])
      end
    end

    # Where in an HTML document the text read so far leaves us: in text, in a tag (its name, an
    # attribute name, or a value and how it is quoted), in a comment, inside a raw-text element
    # (`<script>`, `<style>`, `<xmp>`, `<iframe>`, `<noscript>`, …), an RCDATA one (`<textarea>`,
    # `<title>`), or inside SVG/MathML. A small HTML5-shaped tokenizer.
    #
    # It reads the FINISHED document (`OutputResolver`), so every piece of text it is given is
    # text the browser will read, in that order: no branch, loop or capture is guessed at. Where
    # it does not model what a browser does, it TAINTS, permanently, and `OutputPolicy` then
    # prints nothing but numbers. The unmodelled cases, each found by an independent review on
    # 2026-12-12: `plaintext`; a `<script>` or `<style>` inside SVG/MathML; an HTML integration
    # point (`foreignObject`, `desc`, `title` in SVG; `mi`/`mo`/`mn`/`ms`/`mtext`/
    # `annotation-xml` in MathML); `<![CDATA[` in foreign content; an end tag with attributes;
    # `<!--` followed by `<script` inside a script (the double-escaped state); a NUL in a tag name.
    #
    # The template linter reads the TEMPLATE with it as well, for its attribute rules.
    class HtmlContext
      RAW_TEXT  = %w[script style xmp iframe noembed noframes noscript].freeze
      RCDATA    = %w[textarea title].freeze
      FOREIGN   = %w[svg math].freeze
      TAINTING  = %w[plaintext].freeze
      INTEGRATION_POINTS = %w[foreignobject desc title mi mo mn ms mtext annotation-xml].freeze
      # A start tag of one of these leaves SVG/MathML for HTML (the "breakout" list).
      BREAKOUT = %w[b big blockquote body br center code dd div dl dt em embed h1 h2 h3 h4 h5 h6
                    head hr i img li listing menu meta nobr ol p pre ruby s small span strong
                    strike sub sup table tt u ul var].freeze
      PLACEHOLDER = "\u0001"
      WS = /[ \t\n\r\f]/.freeze

      attr_reader :state, :element, :attribute, :tag

      # How many SVG/MathML elements are open. Kept as the elements themselves: an end tag for
      # one that is not open is ignored by the browser (`<math></svg>` stays in MathML), and
      # counting it closed foreign content early, after which `<![CDATA[` read as a bogus
      # comment where the browser reads CDATA text (review of 2f45331..cadbc29, F1).
      def foreign_depth
        @foreign.length
      end

      def initialize
        @state = :data
        @element = nil       # the raw-text/RCDATA element we are inside
        @attribute = +''
        @tag = +''
        @end_name = +''
        start_value
        @js = JsLexer.new    # the current <script> element's JavaScript, read so far
        @script_tail = +''   # its last few characters, for markers cut between pieces
        @script_comment = false
        @foreign = []
        @carry = +''         # the end of the last piece, when it may begin a construct (see `feed`)
        @lowered = nil       # the piece being read, lowercased once for `text_run`
      end

      # Inside a `<script>`/`<style>`/… element's content, untainted.
      def raw_text?
        @state == :rawtext && !tainted?
      end

      def taint!
        @tainted = true
      end

      def tainted?
        @tainted == true
      end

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

      # Naming something: a tag (`<` read, name not finished), an attribute, or an end tag.
      def naming?
        %i[lt tag_open tag attr_name after_attr_name lt_slash end_name].include?(@state)
      end

      def in_tag?
        naming? || in_value?
      end

      # --- THE CURRENT ATTRIBUTE VALUE, DECODED AS IT GROWS ---
      #
      # Each output in a value asks what the value says so far. Decoding all of it on every ask
      # was quadratic: 16 000 outputs in one `href` ran for minutes (independent review, round 5,
      # A). The value is decoded once, piece by piece, as it is asked about: everything up to an
      # `&` that could still become an entity is final; that `&` and what follows it wait for the
      # next piece. An event handler's JavaScript is read on in the same pass (`JsLexer`).
      KNOWN_ENTITY = /&(?:#\d+;|#[xX]\h+;|amp;|lt;|gt;|quot;|apos;)/.freeze
      OPEN_ENTITY = /\A&#?[A-Za-z0-9]{0,40}\z/.freeze

      # The current attribute value as the browser will read it. Builds the whole string: the
      # output policy asks `value_head` instead.
      def value_text
        return '' if @state == :before_value

        sync_value
        @decoded + CGI.unescapeHTML(pending_value)
      end

      # The first `limit` characters of the decoded value, and whether there are more.
      def value_head(limit)
        return ['', false] if @state == :before_value

        sync_value
        head = @decoded[0, limit].to_s
        head += CGI.unescapeHTML(pending_value)[0, limit - head.length].to_s if head.length < limit
        [head, @decoded_length + pending_value.length > limit]
      end

      # True when the value holds an `&` that `CGI.unescapeHTML` does not decode the way a
      # browser does (`&Tab;`, `&quot` without `;`), or one not finished yet.
      def value_uncertain?
        return false if @state == :before_value

        sync_value
        @uncertain || !pending_value.empty?
      end

      # Where an event handler's JavaScript stands (`JsLexer#state`); :unknown for any other value.
      def value_script_state
        return :code if @state == :before_value
        return :unknown if @value_js.nil?

        sync_value
        @value_js.state
      end

      # The last characters of the current raw-text/RCDATA element's content: a value printed
      # right after `</` + letters there could complete the element's end tag (review K2).
      def raw_tail
        @raw_tail.to_s
      end

      # Where the current <script>'s JavaScript stands (`JsLexer#state`).
      def script_state
        @js.state
      end

      # PIECES. The resolver feeds the document piece by piece, and a value is decided between
      # two pieces. A construct the reading recognises by looking ahead — `-->`, `<!--`,
      # `<![CDATA[`, `]]>`, `</script` — can be split by an output, even an empty one: `--{{ e }}>`
      # closes a comment in the browser. The end of a piece that may begin such a construct is
      # CARRIED and read with the next piece, and a value decided while something is carried
      # is refused (`pending?`): carry the state across, or fail closed (OpenAI cross-review on
      # dacbc6f, finding 2).
      def feed(text)
        text = IndexedText.wrap(@carry + text.to_s)
        @carry = +''
        @lowered = nil
        i = 0
        n = text.length
        i = step(text, i) while i < n && @carry.empty?
        self
      end

      # Something read but not yet decidable is waiting for the next piece.
      def pending?
        !@carry.empty?
      end

      # True when `text`, read on its own from plain text, ends in plain text again and met
      # nothing tainting: complete markup.
      def self.neutral?(text)
        context = new.feed(text)
        context.state == :data && !context.tainted? && !context.pending? && context.foreign_depth.zero?
      end

      private

      def step(text, i)
        case @state
        when :data then data(text, i)
        when :rawtext, :rcdata then text_run(text, i)
        when :comment then comment(text, i)
        when :bogus then until_after(text, i, '>')
        when :cdata then until_after(text, i, ']]>')
        when :lt then after_lt(text, i)
        when :lt_slash then after_lt_slash(text, i)
        when :end_name then end_name(text[i], i)
        when :end_tag then end_tag(text, i)
        else tag_char(text[i], i)
        end
      end

      def data(text, i)
        at = text.index('<', i)
        return text.length if at.nil?

        @state = :lt
        at + 1
      end

      def after_lt(text, i)
        char = text[i]
        if char.match?(/[A-Za-z]/)
          @state = :tag_open
          @tag = +''
          i
        elsif char == '/'
          @state = :lt_slash
          i + 1
        elsif char == '!'
          markup_declaration(text, i)
        elsif char == '?'
          @state = :bogus
          i + 1
        else
          @state = :data
          i
        end
      end

      DECLARATION_PREFIXES = ['![CDATA[', '!--->'].freeze

      def markup_declaration(text, i)
        rest = text[i, 8].to_s
        if rest.length < 8 && i + rest.length == text.length &&
           (DECLARATION_PREFIXES.any? { |prefix| prefix.start_with?(rest.upcase) && rest.length < prefix.length })
          return carry(text, i)
        end

        if text[(i + 1), 7].to_s.upcase == '[CDATA['
          # In foreign content a CDATA section ends at `]]>`; in HTML it is a bogus comment.
          taint! if foreign_depth.positive?
          @state = foreign_depth.positive? ? :cdata : :bogus
          return i + 8
        end

        unless text[(i + 1), 2].to_s == '--'
          @state = :bogus
          return i + 1
        end

        after = text[(i + 3), 2].to_s
        @state = :data
        return i + 4 if after.start_with?('>') # `<!-->`
        return i + 5 if after == '->'          # `<!--->`

        @state = :comment
        i + 3
      end

      def after_lt_slash(text, i)
        char = text[i]
        if char.match?(/[A-Za-z]/)
          @state = :end_name
          @end_name = +''
          i
        elsif char == '>'
          @state = :data
          i + 1
        else
          @state = :bogus
          i
        end
      end

      def end_name(char, i)
        unless char.match?(WS) || char == '/' || char == '>'
          @end_name << char.downcase
          return i + 1
        end

        # Closes the innermost open element of that name and everything inside it; an end tag
        # for one that is not open changes nothing, as in the browser.
        if FOREIGN.include?(@end_name) && (at = @foreign.rindex(@end_name))
          @foreign.slice!(at..)
        end
        @state = :end_tag
        i
      end

      def text_run(text, i)
        closing = "</#{@element}"
        lowered = (@lowered ||= text.is_a?(IndexedText) ? text.downcase_ascii : text.downcase(:ascii))
        at = lowered.index(closing, i)
        at = lowered.index(closing, at + 1) while at && text[at + closing.length] &&
                                                   !text[at + closing.length].match?(%r{[\s/>]})
        # The end of the piece may begin the end tag (`</scr`, or all of `</script` without the
        # character that decides it): carried to the next piece rather than read as text.
        held = at.nil? ? partial_suffix(lowered, i, closing) : nil
        held = at if at && text[at + closing.length].nil?
        stop = held || at || text.length
        segment = text[i...stop]
        read_script(segment) if @element == 'script'
        @raw_tail = ((@raw_tail || '') + segment)[-16..] || ((@raw_tail || '') + segment)
        return carry(text, held) if held
        return text.length if at.nil?

        @state = :end_tag
        @element = nil
        at + closing.length
      end

      # `<!--` then `<script` inside a script is the double-escaped state, where `</script>`
      # does not end it. Not modelled: taints. Checked across piece boundaries with a short tail.
      def read_script(segment)
        @js.feed(segment)
        window = (@script_tail + segment).downcase
        @script_comment ||= window.include?('<!--')
        taint! if @script_comment && window.include?('<script')
        @script_tail = window[-8..] || window
      end

      def comment(text, i)
        ends = ['-->', '--!>'].filter_map { |marker| (at = text.index(marker, i)) && [at, marker] }
        if ends.empty?
          held = %w[--! -- -].find { |tail| text.end_with?(tail) && text.length - tail.length >= i }
          return held ? carry(text, text.length - held.length) : text.length
        end

        at, marker = ends.min_by(&:first)
        @state = :data
        at + marker.length
      end

      def end_tag(text, i)
        at = text.index('>', i)
        segment = text[i...(at || text.length)]
        taint! if segment.match?(%r{[^\s/]})
        return text.length if at.nil?

        @state = :data
        at + 1
      end

      def until_after(text, i, marker)
        at = text.index(marker, i)
        if at.nil?
          held = partial_suffix(text, i, marker)
          return held ? carry(text, held) : text.length
        end

        @state = :data
        at + marker.length
      end

      # Keeps `text[from..]` for the next piece; ends this one.
      def carry(text, from)
        @carry = text[from..].to_s
        text.length
      end

      # Where the longest proper prefix of `marker` that ends `text` (at or after `from`) begins.
      def partial_suffix(text, from, marker)
        (marker.length - 1).downto(1) do |length|
          start = text.length - length
          return start if start >= from && text.end_with?(marker[0, length])
        end
        nil
      end

      def tag_char(char, i)
        closing_slash = false
        case @state
        when :tag_open
          if char == '>' then finish_tag
          elsif char.match?(WS) then @state = :tag
          elsif char == '/'
            @state = :tag
            closing_slash = true
          else
            taint! if char == "\0"
            @tag << char.downcase
          end
        when :tag
          if char == '>' then finish_tag
          elsif char == '/' then closing_slash = true
          elsif !char.match?(WS) then start_attribute(char)
          end
        when :attr_name
          if char.match?(WS) then @state = :after_attr_name
          elsif char == '/'
            @state = :tag
            closing_slash = true
          elsif char == '=' then @state = :before_value
          elsif char == '>' then finish_tag
          else @attribute << char.downcase
          end
        when :after_attr_name
          if char == '=' then @state = :before_value
          elsif char == '>' then finish_tag
          elsif char == '/'
            @state = :tag
            closing_slash = true
          elsif !char.match?(WS) then start_attribute(char)
          end
        when :before_value
          start_value
          if char == '"' then @state = :value_dq
          elsif char == "'" then @state = :value_sq
          elsif char == '>' then finish_tag
          elsif !char.match?(WS)
            @state = :value_unq
            @value << char
          end
        when :value_dq then char == '"' ? (@state = :tag) : (@value << char)
        when :value_sq then char == "'" ? (@state = :tag) : (@value << char)
        when :value_unq
          if char.match?(WS) then @state = :tag
          elsif char == '>' then finish_tag
          else @value << char
          end
        end
        @self_closing = closing_slash unless char.match?(WS) || char == '>'
        i + 1
      end

      def start_value
        @value = +''         # the current attribute value, as written (entities not decoded)
        @value_done = 0      # bytes of it decoded into @decoded
        @decoded = +''
        @decoded_length = 0  # `@decoded.length` is O(n) on a multi-byte String
        @uncertain = false
        @value_js = @attribute.to_s.start_with?('on') ? JsLexer.new : nil
      end

      def pending_value
        @value.byteslice(@value_done, @value.bytesize - @value_done).to_s
      end

      def sync_value
        tail = pending_value
        return if tail.empty?

        amp = tail.rindex('&')
        final = amp && tail[amp..].match?(OPEN_ENTITY) ? tail[0, amp] : tail
        return if final.empty?

        decoded = CGI.unescapeHTML(final)
        @uncertain ||= final.gsub(KNOWN_ENTITY, '').include?('&')
        @decoded << decoded
        @decoded_length += decoded.length
        @value_js&.feed(decoded)
        @value_done += final.bytesize
      end

      def start_attribute(char)
        @state = :attr_name
        @attribute = +char.downcase
      end

      def finish_tag
        @attribute = +''
        self_closing = @self_closing == true
        @self_closing = false
        taint! if TAINTING.include?(@tag)
        return foreign_tag(self_closing) if foreign_depth.positive?

        if FOREIGN.include?(@tag)
          @foreign << @tag unless self_closing
          @state = :data
        elsif RAW_TEXT.include?(@tag)
          @state = :rawtext
          @element = @tag
          @raw_tail = +''
          @js = JsLexer.new
          @script_tail = +''
          @script_comment = false
        elsif RCDATA.include?(@tag)
          @state = :rcdata
          @element = @tag
          @raw_tail = +''
        else
          @state = :data
          @element = nil
        end
      end

      def foreign_tag(self_closing)
        @state = :data
        if BREAKOUT.include?(@tag)
          @foreign.clear
          return
        end

        # Inside SVG/MathML a script or style is markup with entities decoded, and an
        # integration point switches back to HTML parsing for its content: not modelled.
        taint! if %w[script style].include?(@tag) || INTEGRATION_POINTS.include?(@tag)
        @foreign << @tag if FOREIGN.include?(@tag) && !self_closing
      end
    end

    # Where a piece of JavaScript source leaves the reader: in code, inside a '…' or "…" string,
    # or somewhere this lexer does not model, which is :unknown and refuses everything but
    # numbers. Small on purpose; every uncertain answer is :unknown.
    #
    # A `/` in code starts a regular expression after an operator, an opening bracket, a comma,
    # a keyword (`return /x/`) or nothing, and is division after a name or a number. After `)`,
    # `]` or `}` it could be either: :unknown. `<!--` starts a line comment, as in a browser.
    #
    # INCREMENTAL, because a script is read piece by piece between its outputs and asked where
    # it stands at each one: re-reading the whole script per output was quadratic (measured: a
    # 40 000-output template took minutes). A piece ending in `/` or a prefix of `<!--` is held
    # until the next piece; asked while holding one, the answer is :unknown.
    class JsLexer
      KEYWORDS = %w[return typeof case in of void delete throw yield await new else do
                    instanceof].freeze
      OPERATORS = '(,=:[!&|?{};+-*%<>~^.'

      def initialize
        @state = :code
        @quote = nil
        @word = +''
        @previous = nil
        @held = +''
      end

      def state
        return :unknown if @state == :unknown || !@held.empty?

        case @state
        when :string then @quote == '"' ? :string_dq : :string_sq
        when :code then :code
        else :unknown
        end
      end

      def feed(source)
        text = IndexedText.wrap(@held + source.to_s)
        @held = +''
        i = 0
        while i < text.length && @state != :unknown
          if needs_next?(text, i)
            @held = text[i..]
            break
          end
          i = step(text, i)
        end
        self
      end

      # A character whose meaning the next piece decides: a lone `/` or a beginning of `<!--` in
      # code, a `\` that escapes the next character in a string or regex, a `*` that may close a
      # block comment. Advancing past it as if the next character were here lost the escape:
      # `"\{{ e }}"` closed the string early (OpenAI cross-review on dacbc6f, finding 3).
      # Only the last three characters of a piece can be held, so only they are measured.
      def needs_next?(text, i)
        last = i == text.length - 1
        case @state
        when :code then text.length - i < 4 && holdable?(text[i..])
        when :string, :regex, :regex_class then last && text[i] == '\\'
        when :block then last && text[i] == '*'
        else false
        end
      end

      # The end of a piece that the next piece decides: a lone `/` (division, regex or comment)
      # or a beginning of `<!--`.
      def holdable?(rest)
        rest == '/' || (rest.length < 4 && rest.start_with?('<') && '<!--'.start_with?(rest))
      end

      private

      def step(text, i)
        char = text[i]
        case @state
        when :code then code(text, i, char)
        when :string
          if char == '\\' then return i + 2
          elsif char == @quote
            @state = :code
            @previous = :name
          elsif char == "\n" || char == "\r" then @state = :unknown
          end
        when :line then @state = :code if char == "\n"
        when :block
          if char == '*' && text[i + 1] == '/'
            @state = :code
            return i + 2
          end
        when :regex
          if char == '\\' then return i + 2
          elsif char == '[' then @state = :regex_class
          elsif char == '/'
            @state = :code
            @previous = :name
          elsif char == "\n" then @state = :unknown
          end
        when :regex_class
          if char == '\\' then return i + 2
          elsif char == ']' then @state = :regex
          elsif char == "\n" then @state = :unknown
          end
        end
        i + 1
      end

      def code(text, i, char)
        if char.match?(/[A-Za-z0-9_$]/)
          @word << char
          return i + 1
        end
        unless @word.empty?
          @previous = KEYWORDS.include?(@word) ? :operator : :name
          @word = +''
        end
        if char == '"' || char == "'"
          @state = :string
          @quote = char
        elsif char == '`' then @state = :unknown
        elsif char == '/' && text[i + 1] == '/' then @state = :line
        elsif char == '/' && text[i + 1] == '*'
          @state = :block
          return i + 2
        elsif char == '/' then slash
        elsif char == '<' && text[i, 4] == '<!--'
          @state = :line
          return i + 4
        elsif ')]}'.include?(char) then @previous = :closer
        elsif OPERATORS.include?(char) then @previous = :operator
        end
        i + 1
      end

      def slash
        return @state = :unknown if @previous == :closer

        if @previous == :name
          @previous = :operator
        else
          @state = :regex
        end
      end
    end

    # The one-shot form, for an event handler's (short) value.
    module JsState
      def self.of(source)
        JsLexer.new.feed(source).state
      end
    end
  end
end

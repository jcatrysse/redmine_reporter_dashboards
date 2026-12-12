# frozen_string_literal: true

require 'cgi'

module RedmineReporterDashboards
  module Liquid
    # Where in an HTML document the text read so far leaves us: in text, in a tag (its name, an
    # attribute name, or a value and how it is quoted), in a comment, inside a raw-text element
    # (`<script>`, `<style>`, `<xmp>`, `<iframe>`, `<noscript>`, …) or an RCDATA one
    # (`<textarea>`, `<title>`), or inside SVG/MathML. A small HTML5-shaped tokenizer, fed piece
    # by piece, because a template's literal text arrives in pieces between its `{{ }}`.
    #
    # TWO CALLERS, ONE ANSWER. `OutputEscaping`/`OutputPolicy` ask where each output lands;
    # `TemplateLinter` asks the same for its attribute rules. Every case it does not model makes
    # it say so rather than guess:
    #
    #   TAINTED     the reading may be wrong about where the browser is (a branch that ended in a
    #               different state, markup it was not shown, a construct it does not model).
    #               Permanent for the rest of the document. `OutputPolicy` prints nothing but
    #               numbers at a tainted site.
    #   UNCERTAIN   the reading knows the element and attribute, but not the text of the current
    #               attribute value or script (a branch or a cycle changed it, or an entity this
    #               decoder does not read). A site that needs that text (a URL, a handler, a
    #               script) refuses; an ordinary attribute does not.
    #
    # Measured against: the independent reviews of 2026-12-12 (four rounds on escaping, one on
    # the output policy) and the cross-review of 138969b. Pure Ruby, no Liquid.
    class HtmlContext
      RAW_TEXT  = %w[script style xmp iframe noembed noframes noscript].freeze
      RCDATA    = %w[textarea title].freeze
      FOREIGN   = %w[svg math].freeze
      # `plaintext` never ends.
      TAINTING  = %w[plaintext].freeze
      PLACEHOLDER = "\u0001"
      WS = /[ \t\n\r\f]/.freeze
      # The references `CGI.unescapeHTML` decodes. Any other `&` in an attribute value is one a
      # browser may decode differently (`&Tab;`, `&quot` without `;`), so the value is uncertain.
      KNOWN_REFERENCE = /&(?:#\d+;|#[xX]\h+;|amp;|lt;|gt;|quot;|apos;)/.freeze

      # True when `text`, read on its own from plain text, ends in plain text again and met
      # nothing tainting: a complete piece of markup that cannot change where the text around it
      # stands.
      def self.neutral?(text)
        context = new.feed(text)
        context.state == :data && !context.tainted? && context.foreign_depth.zero?
      end

      attr_reader :state, :element, :attribute, :foreign_depth

      def initialize
        @state = :data
        @element = nil       # the raw-text/RCDATA element we are inside
        @attribute = +''
        @tag = +''
        @end_name = +''
        @value = +''         # the current attribute value's literal text (outputs as PLACEHOLDER)
        @value_id = 0        # which attribute value this is, for the runtime record of outputs
        @value_sites = []    # outputs in the current value, whose `:suffix` grows as text follows
        @script = +''        # the current <script> element's text so far
        @foreign_depth = 0
        @value_uncertain = false
        @script_uncertain = false
      end

      def initialize_copy(other)
        super
        @attribute = other.attribute.dup
        @tag = @tag.dup
        @end_name = @end_name.dup
        @value = @value.dup
        @value_sites = @value_sites.dup
        @script = @script.dup
      end

      # ----------------------------------------------------------------
      # Questions
      # ----------------------------------------------------------------

      # Inside a `<script>` or `<style>` element's content, untainted, not a capture body.
      def raw_text?
        @state == :rawtext && !@never_raw && !tainted?
      end

      def taint!
        @tainted = true
      end

      def tainted?
        @tainted == true
      end

      def never_raw!
        @never_raw = true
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

      # Inside a tag, a tag about to be named (`<` at the end of a piece), or an end tag's name.
      def in_tag?
        %i[lt lt_slash tag_open tag attr_name after_attr_name before_value value_dq value_sq
           value_unq end_name].include?(@state)
      end

      # What an output printed at this point is (`OutputPolicy`): a frozen Hash.
      def site
        site = { raw_text: raw_text?, in_tag: in_tag?, tainted: tainted?,
                 element: (@state == :rawtext ? @element : nil) }
        if @state == :rawtext && @element == 'script'
          site[:js] = @script_uncertain ? :unknown : JsState.of(@script)
        end
        if in_value?
          prefix_raw = @state == :before_value ? '' : @value
          uncertain = @value_uncertain || prefix_raw.gsub(KNOWN_REFERENCE, '').include?('&')
          site.merge!(attribute: @attribute.dup, quote: value_quote, value_id: @value_id,
                      prefix: CGI.unescapeHTML(prefix_raw), uncertain: uncertain, suffix: +'')
          site[:js] = uncertain ? :unknown : JsState.of(site[:prefix]) if @attribute.start_with?('on')
        end
        site.freeze
      end

      # Called by the walk after `site` for an output: the site's `:suffix` then collects the
      # literal text that follows it in the same attribute value, so a URL is judged composed.
      def register_output(site)
        @value_sites << site if in_value? && site[:suffix]
      end

      def signature
        [@state, @element, @attribute, tainted?, @foreign_depth]
      end

      # What a branch may change without moving the state: the text of the current value or
      # script. Compared separately, because a changed `class="{% if %}a{% endif %}"` is
      # ordinary and only matters to a URL, a handler or a script.
      def texts
        [@value, @script]
      end

      def mark_uncertain!(value: false, script: false)
        @value_uncertain ||= value
        @script_uncertain ||= script
      end

      # After a block (`if` branches, a `for` body, `case` arms), each body read from a COPY of
      # this context. Any body that ends in another state, element, attribute or taint: we no
      # longer know where we are, `reset!` (taints). Otherwise the state holds, and only the
      # TEXT of the current attribute value or script may differ; that makes it uncertain
      # where the text matters:
      #
      #   a handler or a script   the JavaScript ends somewhere else (`JsState.signature`)
      #   a URL attribute         the address had no scheme or path yet, so the branch's text
      #                           could still make one
      #
      # The text after the block is read on as if the block had printed one placeholder.
      def merge_branches!(copies)
        return reset! if copies.any? { |copy| copy.signature != signature }

        if copies.any? { |copy| copy.texts[0] != @value } && value_branch_matters?(copies)
          @value_uncertain = true
        end
        script_sig = JsState.signature(@script)
        @script_uncertain = true if copies.any? { |copy| JsState.signature(copy.texts[1]) != script_sig }
        feed(PLACEHOLDER)
      end

      URL_LIKE = %w[href src action formaction xlink:href poster data cite background longdesc
                    manifest ping icon lowsrc dynsrc codebase srcset imagesrcset to from by
                    values content].freeze

      def value_branch_matters?(copies)
        return false unless in_value?

        if @attribute.start_with?('on')
          before = JsState.signature(CGI.unescapeHTML(@value))
          copies.any? { |copy| JsState.signature(CGI.unescapeHTML(copy.texts[0])) != before }
        else
          URL_LIKE.include?(@attribute) && !scheme_fixed?(CGI.unescapeHTML(@value))
        end
      end

      # The address's scheme can no longer change once a `:`, `/`, `?` or `#` has been read.
      def scheme_fixed?(prefix)
        prefix.delete(PLACEHOLDER).match?(%r{[:/?#]})
      end

      # Leave whatever we were in for plain text: the fail-closed answer when the walk cannot
      # know where it is. Taints.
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
        i = step(text, i) while i < n
        self
      end

      private

      def step(text, i)
        case @state
        when :data then data(text, i)
        when :rawtext, :rcdata then text_run(text, i)
        when :comment then comment(text, i)
        when :bogus then until_after(text, i, '>')
        when :lt then after_lt(text, i)
        when :lt_slash then after_lt_slash(text, i)
        when :end_name then end_name(text[i], i)
        when :end_tag then end_tag(text, i)
        else tag(text[i], i)
        end
      end

      def data(text, i)
        at = text.index('<', i)
        return text.length if at.nil?

        @state = :lt
        at + 1
      end

      # After `<`: a letter opens a tag, `/` an end tag, `!--` a comment, `!` or `?` a bogus
      # comment; anything else (including an output, which arrives as PLACEHOLDER) is text.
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

      def markup_declaration(text, i)
        rest = text[(i + 1), 2].to_s
        taint! if rest.length < 2 # `<!` or `<!-` cut by a piece: not modelled
        return (@state = :bogus) && (i + 1) unless rest == '--'

        after = text[(i + 3), 2].to_s
        @state = :data
        return i + 4 if after.start_with?('>') # `<!-->`
        return i + 5 if after == '->'          # `<!--->`

        @state = :comment
        i + 3
      end

      # After `</`: a letter is an end tag name, `>` is nothing, anything else a bogus comment.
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

        @foreign_depth -= 1 if FOREIGN.include?(@end_name) && @foreign_depth.positive?
        @state = :end_tag
        i
      end

      def text_run(text, i)
        closing = "</#{@element}"
        lowered = text.downcase
        at = lowered.index(closing, i)
        segment = text[i...(at || text.length)]
        if @element == 'script'
          @script << segment
          taint! if segment.include?('<!--') # script-data escaped states are not modelled
        end
        if at.nil?
          # A closing tag cut at the end of a piece: the next piece decides, and it may be an
          # output. Not modelled.
          tail = lowered[i..].to_s
          taint! if (1...closing.length).any? { |k| tail.end_with?(closing[0, k]) }
          return text.length
        end

        after = text[at + closing.length]
        if after.nil?
          taint!
          return text.length
        end
        return at + closing.length unless after.match?(%r{[\s/>]})

        @state = :end_tag
        @element = nil
        at + closing.length
      end

      def comment(text, i)
        ends = ['-->', '--!>'].filter_map { |marker| (at = text.index(marker, i)) && [at, marker] }
        return text.length if ends.empty?

        at, marker = ends.min_by(&:first)
        @state = :data
        at + marker.length
      end

      # The rest of an end tag after its name. Anything but whitespace or `/` before `>` is
      # attributes, which a browser reads (quoted `>` included) and this tokenizer does not.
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
        return text.length if at.nil?

        @state = :data
        at + marker.length
      end

      def tag(char, i)
        case @state
        when :tag_open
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
          start_value
          if char == '"' then @state = :value_dq
          elsif char == "'" then @state = :value_sq
          elsif char == '>' then finish_tag
          elsif !char.match?(WS)
            @state = :value_unq
            value_char(char)
          end
        when :value_dq then char == '"' ? end_value : value_char(char)
        when :value_sq then char == "'" ? end_value : value_char(char)
        when :value_unq
          if char.match?(WS) then end_value
          elsif char == '>'
            end_value
            finish_tag
          else value_char(char)
          end
        end
        i + 1
      end

      def start_value
        @value = +''
        @value_id += 1
        @value_sites = []
        @value_uncertain = false
      end

      def value_char(char)
        @value << char
        @value_sites.last[:suffix] << char if !@value_sites.empty? && char != PLACEHOLDER
      end

      def end_value
        @state = :tag
        @value_sites = []
      end

      def start_attribute(char)
        @state = :attr_name
        @attribute = +char.downcase
      end

      def finish_tag
        @attribute = +''
        taint! if TAINTING.include?(@tag)
        if @foreign_depth.positive?
          # Inside SVG/MathML a `<script>` or `<style>` is parsed as markup with entities
          # decoded, so neither HTML escaping nor the raw-text rules hold there.
          taint! if %w[script style].include?(@tag)
          @foreign_depth += 1 if FOREIGN.include?(@tag)
          @state = :data
          return
        end

        if FOREIGN.include?(@tag)
          @foreign_depth += 1
          @state = :data
        elsif RAW_TEXT.include?(@tag)
          @state = :rawtext
          @element = @tag
          @script = +''
          @script_uncertain = false
        elsif RCDATA.include?(@tag)
          @state = :rcdata
          @element = @tag
        else
          @state = :data
          @element = nil
        end
      end
    end

    # Where a piece of JavaScript source leaves the reader: in code, inside a '…' or "…" string,
    # or somewhere this lexer does not model, which is :unknown and refuses everything but
    # numbers. Small on purpose; every uncertain answer is :unknown.
    #
    # A `/` in code starts a regular expression after an operator, an opening bracket, a comma,
    # a keyword (`return /x/`) or nothing, and is division after a name or a number. After `)`,
    # `]` or `}` it could be either: :unknown (independent review of the output policy, F5).
    module JsState
      KEYWORDS = %w[return typeof case in of void delete throw yield await new else do
                    instanceof].freeze
      OPERATORS = '(,=:[!&|?{};+-*%<>~^.'

      def self.of(source)
        signature(source).first
      end

      # [where it ends, what came before] — `of` is the first half. Two pieces of source with the
      # same signature leave the next character read the same way, including a `/`.
      def self.signature(source)
        state = :code
        quote = nil
        word = +''
        previous = nil # :operator, :name, :closer, or nil (start)
        text = source.to_s
        i = 0
        while i < text.length
          char = text[i]
          case state
          when :code
            if char.match?(/[A-Za-z0-9_$\u0001]/)
              word << char
              i += 1
              next
            end
            unless word.empty?
              previous = KEYWORDS.include?(word) ? :operator : :name
              word = +''
            end
            if char == '"' || char == "'"
              state = :string
              quote = char
            elsif char == '`' then return [:unknown, nil]
            elsif char == '/' && text[i + 1] == '/' then state = :line
            elsif char == '/' && text[i + 1] == '*'
              state = :block
              i += 1
            elsif char == '/'
              return [:unknown, nil] if previous == :closer

              if previous == :name
                previous = :operator
              else
                state = :regex
              end
            elsif char == '<' && text[i, 4] == '<!--' then return [:unknown, nil]
            elsif ')]}'.include?(char) then previous = :closer
            elsif OPERATORS.include?(char) then previous = :operator
            end
          when :string
            if char == '\\' then i += 1
            elsif char == quote
              state = :code
              previous = :name
            elsif char == "\n" || char == "\r" then return [:unknown, nil]
            end
          when :line then state = :code if char == "\n"
          when :block
            if char == '*' && text[i + 1] == '/'
              state = :code
              i += 1
            end
          when :regex
            if char == '\\' then i += 1
            elsif char == '[' then state = :regex_class
            elsif char == '/'
              state = :code
              previous = :name
            elsif char == "\n" then return [:unknown, nil]
            end
          when :regex_class
            if char == '\\' then i += 1
            elsif char == ']' then state = :regex
            elsif char == "\n" then return [:unknown, nil]
            end
          end
          i += 1
        end
        previous = KEYWORDS.include?(word) ? :operator : :name unless word.empty?
        result =
          case state
          when :string then quote == '"' ? :string_dq : :string_sq
          when :code then :code
          else :unknown
          end
        [result, previous]
      end
    end
  end
end

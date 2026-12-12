# frozen_string_literal: true

require 'strscan'

require_relative 'html_context'
require_relative 'output_policy'
require_relative 'execution_policy'

module RedmineReporterDashboards
  module Liquid
    # PASS 2 of contextual escaping (see `OutputEscaping`): reads the finished document from the
    # start, as a browser will, and replaces each output token by what `OutputPolicy` allows
    # where it stands. What it prints is read on, so the next decision sees it; a SafeHtml
    # result (a capture, `| wiki`, `| raw`) is read as the markup it is, including the tokens
    # inside it, which are resolved where they land.
    #
    # A token may occur more than once (a capture printed twice): each occurrence is decided
    # where it lands, so a copy can never be more than what is safe there. A token the render did
    # not issue prints nothing; a stray private character is dropped.
    #
    # BOUNDED (independent review, round 3, K1: ticket data forged tokens and made resolution
    # recurse into itself or expand exponentially, 147 s and 2.6 GB from 2 800 characters).
    # Token characters are stripped from all data on the way in, so only a capture's tokens are
    # live; an id is never expanded inside itself; depth is capped; and the output length limit
    # is applied WHILE resolving, raising `Liquid::MemoryError` as soon as it is passed.
    class OutputResolver
      # The literal text after a token, up to the next token and at most 4096 characters: enough
      # to finish a name or an attribute value.
      SUFFIX = /[^\uE000]{0,4096}/.freeze

      # `limit`: characters of resolved output; `score`: tokens resolved, the class's render score
      # (a capture doubling itself per row passes no Liquid limit, since Liquid sees two tokens
      # per row, and would otherwise resolve millions of tokens before the length limit trips).
      def initialize(context, limit: nil, score: nil)
        @context = context
        @limit = limit
        @score = score
        @resolved = 0
        @active = {}
        @html = HtmlContext.new
        @out = +''
        @count = 0 # characters written; `@out.length` is O(n) on a multi-byte String
      end

      # The table is read HERE, not in `initialize`: `OutputResolver.new(context).resolve(
      # template.render(context))` builds the resolver before the render has filled it.
      def resolve(body)
        @outputs = @context.registers[OutputEscaping::REGISTER_OUTPUTS] || []
        @budget = Budget.from(@context)
        process(body.to_s)
        @out
      end

      private

      # STRINGSCANNER, NOT `match(text, pos)`. The tokens are multi-byte characters, so the
      # document is a multi-byte String, where a character offset costs O(offset): matching from
      # a position, `index` and slicing at every token made 40 000 outputs take a minute
      # (measured). The scanner works on byte offsets.
      #
      # A STACK, NOT RECURSION. A capture printed inside the document is read as markup with its
      # own tokens, and a capture accumulated in a loop nests one level per row: recursion hit
      # Ruby's stack on a long loop. Each frame is a scanner and the id it belongs to; an id that
      # is still on the stack is not expanded again (a capture naming itself).
      def process(text)
        stack = [[StringScanner.new(text), nil]]
        until stack.empty?
          scanner, = stack.last
          if scanner.eos?
            _, id = stack.pop
            @active.delete(id) if id
            next
          end

          chunk = scanner.scan_until(OutputEscaping::TOKEN)
          if chunk.nil?
            literal(scanner.rest)
            scanner.terminate
            next
          end

          token = scanner.matched
          id = scanner[1].to_i
          literal(chunk[0, chunk.length - token.length])
          nested = output(id, scanner.check(SUFFIX).to_s)
          next if nested.nil?

          @active[id] = true
          stack.push([StringScanner.new(nested), id])
        end
      end

      def literal(text)
        text = text.to_s.gsub(OutputEscaping::PRIVATE, '')
        return if text.empty?

        @out << text
        @count += text.length
        if @limit && @count > @limit
          raise ::Liquid::MemoryError, 'Memory limits exceeded'
        end

        @html.feed(text)
      end

      # THE RENDER'S DEADLINE HOLDS HERE AS WELL: resolving is part of rendering (review round 5).
      # A decision costs about the size of its value (a value read whole, stripped, escaped), so
      # the clock is read by WEIGHT, not only by count: before any value over WEIGHT_STEP bytes,
      # and whenever WEIGHT_STEP bytes have passed since the last read; otherwise every 64
      # tokens. Counting tokens alone let 63 values of 3 MB each run 8 times past a widget's
      # deadline (independent review, round 9).
      WEIGHT_STEP = 1_000_000

      def pace(value)
        weight = weight_of(value)
        @weight = (@weight || 0) + weight
        return unless weight > WEIGHT_STEP || @weight > WEIGHT_STEP || (@resolved % 64).zero?

        @weight = 0
        @budget.check!('output')
      end

      def weight_of(value)
        case value
        when String then value.bytesize
        when Array then value.sum { |item| item.is_a?(String) ? item.bytesize : 16 }
        else 16
        end
      end

      # Prints a non-capture result; returns a capture's text for the caller to read on.
      def output(id, suffix)
        # No depth cap: a capture accumulated in a loop nests one level per row, and a cap
        # silently dropped rows (review round 4). `@active` stops self-reference and the
        # streaming length limit stops growth.
        return nil if id >= @outputs.length || @active[id]

        @resolved += 1
        raise ::Liquid::MemoryError, 'Memory limits exceeded' if @score && @resolved > @score
        pace(@outputs[id])

        @context.registers[:rrd_current_output] = id
        printed = OutputPolicy.decide(@outputs[id], @html, suffix, @context)
        # `String.new`: the MARKUP. A capture answers `to_s` with its data text (`CaptureText`).
        return String.new(printed) if OutputEscaping.live_tokens?(printed)

        literal(printed.to_s)
        nil
      end
    end
  end
end

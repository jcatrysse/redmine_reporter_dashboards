# frozen_string_literal: true

require 'strscan'

require_relative 'html_context'
require_relative 'output_policy'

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

      MAX_DEPTH = 32

      def initialize(context, limit: nil)
        @context = context
        @limit = limit
        @active = {}
        @depth = 0
        @html = HtmlContext.new
        @out = +''
        @count = 0 # characters written; `@out.length` is O(n) on a multi-byte String
      end

      # The table is read HERE, not in `initialize`: `OutputResolver.new(context).resolve(
      # template.render(context))` builds the resolver before the render has filled it.
      def resolve(body)
        @outputs = @context.registers[OutputEscaping::REGISTER_OUTPUTS] || []
        process(body.to_s)
        @out
      end

      private

      # STRINGSCANNER, NOT `match(text, pos)`. The tokens are multi-byte characters, so the
      # document is a multi-byte String, where a character offset costs O(offset): matching from
      # a position, `index` and slicing at every token made 40 000 outputs take a minute
      # (measured). The scanner works on byte offsets.
      def process(text)
        scanner = StringScanner.new(text)
        until scanner.eos?
          chunk = scanner.scan_until(OutputEscaping::TOKEN)
          if chunk.nil?
            literal(scanner.rest)
            break
          end

          token = scanner.matched
          id = scanner[1].to_i
          literal(chunk[0, chunk.length - token.length])
          output(id, scanner.check(SUFFIX).to_s)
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

      def output(id, suffix)
        return if id >= @outputs.length || @active[id] || @depth >= MAX_DEPTH

        printed = OutputPolicy.decide(@outputs[id], @html, suffix, @context)
        if OutputEscaping.live_tokens?(printed)
          @active[id] = true
          @depth += 1
          begin
            process(printed.to_s)
          ensure
            @depth -= 1
            @active.delete(id)
          end
        else
          literal(printed.to_s)
        end
      end
    end
  end
end

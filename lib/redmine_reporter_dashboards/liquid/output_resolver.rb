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
    class OutputResolver
      # The literal text after a token, up to the next token and at most 4096 characters: enough
      # to finish a name or an attribute value.
      SUFFIX = /[^]{0,4096}/.freeze

      def initialize(context)
        @context = context
        @html = HtmlContext.new
        @out = +''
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
        @html.feed(text)
      end

      def output(id, suffix)
        return if id >= @outputs.length

        printed = OutputPolicy.decide(@outputs[id], @html, suffix, @context)
        if printed.is_a?(SafeHtml)
          process(printed.to_s)
        else
          literal(printed.to_s)
        end
      end
    end
  end
end

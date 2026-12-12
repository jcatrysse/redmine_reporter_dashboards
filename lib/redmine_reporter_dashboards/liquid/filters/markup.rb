# frozen_string_literal: true

require 'cgi'

require_relative '../output_escaping'

module RedmineReporterDashboards
  module Liquid
    module Filters
      # ESCAPE BY DEFAULT (2026-12-12): every `{{ }}` is HTML-escaped unless its value is
      # `SafeHtml`. This module is the template's side of that rule.
      #
      # `escape`, `h` and `escape_once` SHADOW Liquid's own, and only to mark their result:
      # the bytes are Liquid's (`super`). A template that already escaped renders exactly as
      # before instead of escaping twice — `spec_liquid/fixtures/escape_by_default/` holds a
      # golden rendered on a96e0a8 and the spec compares byte for byte. The three
      # are now optional and harmless.
      #
      # `raw` is the ONE explicit way to print markup held in a variable. The name follows
      # LiquidJS, the Liquid port that has escape-by-default (`outputEscape` with a `raw`
      # filter to opt out), and Twig and Rails, which spell the same opt-out `raw`; Jekyll and
      # Shopify Liquid do not escape by default and so have no such filter. Liquid's
      # `{% raw %}` TAG is unrelated (it stops parsing) and the two do not collide: one is a
      # tag name, the other a filter name. There is deliberately no switch that turns
      # escaping off for a whole template or installation; that would recreate the defect.
      # The linter warns when `raw` is applied to anything but markup the template itself
      # wrote (`TemplateLinter`, rule `html.raw_on_data`).
      #
      # --- STRING FILTERS ON A SAFE VALUE (independent review, B1/B2/B4) ---
      #
      # `{{ s | escape | truncate: 50 }}` is a common shape, and a filter rebuilds its string,
      # which is plain text again and would be escaped a second time. So the filters below keep
      # a SAFE input safe, under one rule each that cannot create markup out of data:
      #
      #   escape, h                   a safe input is returned as it is (Rails' html_escape)
      #   strip lstrip rstrip         remove whitespace only, so markup stays markup
      #   strip_newlines              likewise
      #   upcase downcase capitalize  work on the TEXT and return it escaped (markup becomes
      #   truncate truncatewords      text: see below)
      #   newline_to_br               ESCAPES a plain input first, then adds `<br />`, so
      #                               `{{ issue.description | newline_to_br }}` is safe
      #                               without `raw`
      #   append prepend              safe when either side is safe: the other side is
      #                               escaped first (Rails' safe_join)
      #
      # `replace`, `remove`, `slice` and the rest return plain text, deliberately:
      # `| replace: "&lt;", "<"` on an escaped value would turn data back into markup. On a
      # capture they work on its data text (`CaptureText#to_s`), never on its tokens.
      module Markup
        # An Array is marked element by element, so Liquid still prints the elements
        # rather than the array's inspect form.
        def raw(input)
          return input.map { |item| raw(item) } if input.is_a?(Array)

          RawHtml.wrap(input)
        end

        def escape(input)
          return input if input.is_a?(SafeHtml)

          SafeHtml.wrap(super)
        end

        def h(input)
          return input if input.is_a?(SafeHtml)

          SafeHtml.wrap(super)
        end

        def escape_once(input)
          SafeHtml.wrap(super)
        end

        %i[strip lstrip rstrip strip_newlines].each do |name|
          define_method(name) do |input|
            input.is_a?(SafeHtml) ? Markup.same_kind(@context, input, super(String.new(input))) : super(input)
          end
        end

        # On a SAFE value these work on its TEXT and return escaped text, never markup. Case
        # changes would rewrite tag names and URLs (`<A HREF="/ISSUES/1">`), and a cut inside
        # author markup lets data become attributes: `{% capture c %}{{ s }} <a href="/x">go</a>
        # {% endcapture %}{{ c | truncate: 39 }}` left `<a href="...` open for the next quote
        # (independent review X2, second pass). Escaped text in, the same text out, escaped.
        %i[upcase downcase capitalize truncate truncatewords].each do |name|
          define_method(name) do |input, *args|
            return super(input, *args) unless input.is_a?(SafeHtml)

            OutputEscaping.escape(super(OutputEscaping.text_of(input, @context), *args))
          end
        end

        def newline_to_br(input)
          return super if input.nil?

          Markup.same_kind(@context, input, super(Markup.html(input)))
        end

        def append(input, string)
          return super unless input.is_a?(SafeHtml) || string.is_a?(SafeHtml)

          live = Markup.live?(input, string)
          Markup.same_kind(@context, input, string,
                           Markup.part(input, @context, live) + Markup.part(string, @context, live))
        end

        def prepend(input, string)
          return super unless input.is_a?(SafeHtml) || string.is_a?(SafeHtml)

          live = Markup.live?(input, string)
          Markup.same_kind(@context, input, string,
                           Markup.part(string, @context, live) + Markup.part(input, @context, live))
        end

        # Not a filter: a module method, so the strainer never sees it (see `formatting.rb`
        # on why a filter module carries no private helpers). `String.new` reads a safe value's
        # MARKUP: a capture answers `to_s` with its data text (`CaptureText`).
        def self.html(value)
          value.is_a?(SafeHtml) ? String.new(value) : CGI.escapeHTML(OutputEscaping.strip_private(value.to_s))
        end

        def self.live?(*values)
          values.any? { |value| OutputEscaping.live_tokens?(value) }
        end

        # One side of `append`/`prepend`. When the result is a capture, the other side becomes an
        # OUTPUT of its own (a token), decided where it lands like any `{{ }}`: baked in as
        # escaped text it was markup of the capture, and an unquoted attribute printed
        # `x onmouseover=…` from ticket data as attributes (independent review, round 6, F1).
        def self.part(value, context, live)
          return html(value) unless live && !OutputEscaping.live_tokens?(value)

          OutputEscaping.tokenize(value, context).to_s
        end

        # A capture keeps its tokens live through these filters (they only add whitespace,
        # `<br />` or escaped text around them); any other safe value stays plain SafeHtml.
        def self.same_kind(context, *sources, result)
          live = sources.any? { |source| OutputEscaping.live_tokens?(source) }
          return SafeCapture.build(String.new(result.to_s), context) if live

          SafeHtml.wrap(OutputEscaping.strip_private(result.to_s))
        end
      end
    end
  end
end

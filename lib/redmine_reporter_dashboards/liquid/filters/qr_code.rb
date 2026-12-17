# frozen_string_literal: true

require 'cgi'

module RedmineReporterDashboards
  module Liquid
    module Filters
      # `{{ issue.url | qr_code }}`: a text or URL as an inline SVG QR code (round 3, Jan
      # 2026-12-17). Drawn in this process with `rqrcode`, which Redmine 7 already ships for
      # two-factor authentication, so nothing is fetched: it fits the screen CSP and the PDF
      # renderer's blocked network alike.
      #
      # NOT A FILTER MODULE, like `Escaping`: the filter is `Formatting#qr_code`, and a public
      # helper here would become template surface. The input is DATA: it is only encoded into
      # the code's modules and, escaped, into the `aria-label`; it never reaches the markup.
      module QrCode
        DEFAULT_PIXELS = 128
        MIN_PIXELS = 32
        MAX_PIXELS = 1024

        # The four modules of white around the code that a scanner needs (ISO/IEC 18004).
        QUIET_ZONE = 4

        # BOUNDS (G6), measured with rqrcode 3.2 on Ruby 3.3: a URL's code costs about 8 ms, a
        # 2 300-character one about 315 ms, and nothing else in a render limits how many a loop
        # asks for. 500 characters is past what a printed code can be scanned at; past either
        # bound the text is printed instead.
        MAX_TEXT_LENGTH = 500
        MAX_CODES_PER_RENDER = 100
        REGISTER_KEY = :rrd_qr_codes

        # Counts this render's codes in the Liquid context's registers; false once the bound is
        # reached. A context without registers (a bare test double) is not counted.
        def self.spend(liquid_context)
          registers = liquid_context.respond_to?(:registers) ? liquid_context.registers : nil
          return true if registers.nil?

          spent = registers[REGISTER_KEY].to_i
          return false if spent >= MAX_CODES_PER_RENDER

          registers[REGISTER_KEY] = spent + 1
          true
        end

        # Whether `rqrcode` can be loaded. Asked per call: a `require` that already succeeded
        # is a hash lookup, and an answer kept on this module would be shared state.
        def self.available?
          require 'rqrcode'
          true
        rescue LoadError
          false
        end

        # The size in CSS pixels, bounded; a value that is not a number is the default.
        def self.pixels(size)
          value = Float(size.to_s.strip)
          return DEFAULT_PIXELS unless value.finite?

          value.round.clamp(MIN_PIXELS, MAX_PIXELS)
        rescue ArgumentError, TypeError
          DEFAULT_PIXELS
        end

        # The `<svg>` element, or nil when the text does not fit in a QR code.
        def self.svg(text, pixels)
          return nil if text.length > MAX_TEXT_LENGTH

          code = ::RQRCode::QRCode.new(text, level: :m)
          svg = code.as_svg(use_path: true, viewbox: true, standalone: true, module_size: 1,
                            offset: QUIET_ZONE, color: '000', fill: 'fff')
          svg.sub(/\A<\?xml[^>]*\?>/, '').sub(
            '<svg ',
            %(<svg width="#{pixels}" height="#{pixels}" role="img" aria-label="#{CGI.escapeHTML(text)}" )
          )
        rescue ::RQRCodeCore::QRCodeRunTimeError, ArgumentError
          nil
        end
      end
    end
  end
end

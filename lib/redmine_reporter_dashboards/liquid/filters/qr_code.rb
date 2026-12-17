# frozen_string_literal: true

require 'cgi'

require_relative '../execution_policy'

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

        # BOUNDS (G6), measured with rqrcode 3.2 on Ruby 3.3. The cost follows the BYTES encoded,
        # not the characters: a URL's code takes about 8 ms, 500 bytes about 72 ms (ASCII or
        # four-byte characters alike), 2 000 bytes about 300 ms. So the text is bounded in bytes,
        # and a render may draw at most 100 codes and spend at most 2 s on them; past any bound
        # the text is printed instead. Each code also asks the render's own deadline first
        # (`Liquid::Budget#check!`), as every tag of this plugin does.
        MAX_TEXT_BYTES = 500
        MAX_CODES_PER_RENDER = 100
        MAX_MS_PER_RENDER = 2_000
        REGISTER_KEY = :rrd_qr_codes

        # Why the next code may not be drawn, or nil when it may: :count or :time. Kept in the
        # Liquid context's registers, so it is this render's and nobody else's. A context
        # without registers (a bare test double) is not counted.
        def self.refusal(liquid_context)
          spent = spent(liquid_context)
          return :count if spent[:codes] >= MAX_CODES_PER_RENDER
          return :time if spent[:ms] >= MAX_MS_PER_RENDER

          nil
        end

        # The notice's reason when the text is printed instead of a code, or nil to draw it.
        def self.reason(text, liquid_context)
          return 'rqrcode cannot be loaded in this process, so the text was printed instead' unless available?
          if text.bytesize > MAX_TEXT_BYTES
            return "the text is longer than #{MAX_TEXT_BYTES} bytes, so it was printed instead"
          end

          case refusal(liquid_context)
          when :count then "more than #{MAX_CODES_PER_RENDER} QR codes in one document, so the text was printed"
          when :time then "the QR codes of this document took over #{MAX_MS_PER_RENDER / 1000} s, so the text was printed"
          end
        end

        def self.record(liquid_context, elapsed_ms)
          registers = registers_of(liquid_context)
          return if registers.nil?

          spent = spent(liquid_context)
          registers[REGISTER_KEY] = { codes: spent[:codes] + 1, ms: spent[:ms] + elapsed_ms }
        end

        def self.spent(liquid_context)
          registers = registers_of(liquid_context)
          value = registers && registers[REGISTER_KEY]
          value.is_a?(Hash) ? value : { codes: 0, ms: 0.0 }
        end

        def self.registers_of(liquid_context)
          liquid_context.respond_to?(:registers) ? liquid_context.registers : nil
        end

        # Whether `rqrcode` can be loaded, asked once per process: a `require` that failed is
        # not tried again on every call. The answer cannot change while the process runs.
        def self.available?
          return @available unless @available.nil?

          @available = begin
            require 'rqrcode'
            true
          rescue LoadError
            false
          end
        end

        def self.monotonic_ms
          Process.clock_gettime(Process::CLOCK_MONOTONIC) * 1000.0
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
          return nil if text.bytesize > MAX_TEXT_BYTES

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

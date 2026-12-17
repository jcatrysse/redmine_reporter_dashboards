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
          value = Integer(size.to_s.strip, 10)
          value.clamp(MIN_PIXELS, MAX_PIXELS)
        rescue ArgumentError, TypeError
          DEFAULT_PIXELS
        end

        # The `<svg>` element, or nil when the text does not fit in a QR code.
        def self.svg(text, pixels)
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

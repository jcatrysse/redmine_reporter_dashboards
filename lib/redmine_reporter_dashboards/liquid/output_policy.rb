# frozen_string_literal: true

require 'cgi'

require_relative 'html_context'
require_relative 'filters/escaping'

module RedmineReporterDashboards
  module Liquid
    # WHAT A VALUE MAY BECOME WHERE IT IS PRINTED (curator decision 2026-12-12, after escape by
    # default: "ook automatisch dichtzetten"). HTML escaping is right for text and for a quoted
    # attribute. In four places it is not, and there the engine decides, failing closed:
    #
    #   URL attributes (href, src, action, formaction, xlink:href, poster, srcset, …)
    #     The address is judged as the browser will read it: the attribute's literal text so
    #     far, entity-decoded, plus the printed value, with tabs and line breaks removed and
    #     leading control characters and spaces stripped. A scheme other than http, https or
    #     mailto (javascript:, data:, vbscript:, anything else) is replaced by `#` and recorded
    #     as `url_refused`. A relative address (a path, ?query, #fragment) passes. So does an
    #     author's literal URL: only the printed value is ever replaced.
    #
    #   Event handlers (on…="…")
    #     The browser decodes the attribute and runs it as JavaScript, so the JavaScript is
    #     read (`JsState`) up to the value. In code position only `| json` (a complete value)
    #     is allowed; inside a '…' or "…" string `| js` is allowed and a plain value is
    #     JS-escaped; `| json` inside a "…" string and everything in an unknown position
    #     (a template literal, a comment) is refused: printed empty, `output_refused`.
    #
    #   <script> content
    #     The same JavaScript rules. A number is printed as it is everywhere.
    #
    #   srcdoc
    #     Its decoded value is a whole HTML document: any value is refused.
    #
    # And in an UNQUOTED attribute value, whatever is printed has whitespace, quotes, `=`,
    # `<`, `>` and the backtick encoded, so it cannot end the value and start an attribute.
    #
    # `| raw` (RawHtml) is the author's explicit decision and is exempt from all of this.
    module OutputPolicy
      URL_ATTRIBUTES = %w[href src action formaction xlink:href poster data cite background
                          longdesc manifest ping icon lowsrc dynsrc codebase].freeze
      SRCSET_ATTRIBUTES = %w[srcset imagesrcset].freeze
      MARKUP_ATTRIBUTES = %w[srcdoc].freeze
      SAFE_SCHEMES = %w[http https mailto].freeze
      SCHEME = /\A([A-Za-z][A-Za-z0-9+.\-]*):/.freeze
      UNQUOTED_UNSAFE = /[\s"'=<>`]/.freeze
      REFUSED_URL = '#'

      module_function

      def print(obj, site, context)
        case obj
        when nil, true, false, Numeric then obj
        when Array then obj.map { |item| print(item, site, context) }
        when RawHtml then obj
        else
          printed = place(obj, site, context)
          site[:quote] == :unquoted ? unquoted(printed) : printed
        end
      end

      def place(obj, site, context)
        attribute = site[:attribute]
        if site[:raw_text] then raw_text(obj, site, context)
        elsif attribute.nil? then OutputEscaping.value(obj)
        elsif attribute.start_with?('on') then javascript(obj, site[:js], context, "#{attribute}=")
        elsif MARKUP_ATTRIBUTES.include?(attribute) then refuse(context, attribute)
        elsif URL_ATTRIBUTES.include?(attribute) || SRCSET_ATTRIBUTES.include?(attribute)
          url(obj, site, context)
        else OutputEscaping.value(obj)
        end
      end

      # <script>: JavaScript rules, printed without HTML escaping (entities are not decoded in
      # a script). <style>: as before, `| json`/`| js` raw, everything else HTML-escaped.
      def raw_text(obj, site, context)
        return OutputEscaping.value(obj, raw_text: true) unless site[:element] == 'script'

        javascript(obj, site[:js], context, '<script>', html: false)
      end

      # `html: true` in an attribute: the result is HTML-escaped as well, which the browser
      # undoes before running it, so the JavaScript is exactly what was decided here.
      def javascript(obj, state, context, place, html: true)
        text =
          case state
          when :code then obj.is_a?(ScriptJson) ? obj.to_s : nil
          when :string_sq then obj.is_a?(ScriptSafe) ? obj.to_s : js_escape(obj)
          when :string_dq then obj.is_a?(ScriptJson) ? nil : (obj.is_a?(ScriptSafe) ? obj.to_s : js_escape(obj))
          end
        return refuse(context, place) if text.nil?

        html ? OutputEscaping.escape(text) : ScriptSafe.wrap(text)
      end

      def js_escape(obj)
        Filters::Escaping.js(OutputEscaping.text_of(obj).then { |v| v.is_a?(String) ? v : OutputEscaping.stringify(v) })
      end

      def url(obj, site, context)
        text = OutputEscaping.text_of(obj)
        text = OutputEscaping.stringify(text) unless text.is_a?(String)
        address = site[:prefix].to_s.delete(HtmlContext::PLACEHOLDER) + text.to_s
        candidates = SRCSET_ATTRIBUTES.include?(site[:attribute]) ? srcset_urls(address) : [address]
        return OutputEscaping.escape(text) if candidates.all? { |candidate| safe_url?(candidate) }

        diagnostics(context)&.degrade(:url_refused, detail: "#{site[:attribute]}: refused a scheme",
                                                    attribute: site[:attribute])
        OutputEscaping.escape(REFUSED_URL)
      end

      def srcset_urls(value)
        value.split(',').map { |entry| entry.strip.split(/\s+/).first.to_s }
      end

      # As the URL parser reads it: tab, LF and CR are removed anywhere, C0 controls and
      # spaces are stripped at both ends, and a scheme is letters, digits, +, - and . up to
      # the first colon. No scheme is a relative address.
      def safe_url?(address)
        normalised = address.delete("\t\n\r").gsub(/\A[\u0000- ]+|[\u0000- ]+\z/, '')
        scheme = normalised[SCHEME, 1]
        scheme.nil? || SAFE_SCHEMES.include?(scheme.downcase)
      end

      def refuse(context, place)
        diagnostics(context)&.degrade(:output_refused, detail: "a value printed into #{place} was left out",
                                                       place: place)
        OutputEscaping.escape('')
      end

      def unquoted(printed)
        return printed unless printed.is_a?(String)

        SafeHtml.new(printed.to_s.gsub(UNQUOTED_UNSAFE) { |char| "&##{char.ord};" }).freeze
      end

      def diagnostics(context)
        RenderContext.from(context)&.diagnostics
      end
    end
  end
end

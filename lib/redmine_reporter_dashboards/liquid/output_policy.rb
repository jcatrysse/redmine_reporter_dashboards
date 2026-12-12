# frozen_string_literal: true

require 'cgi'

require_relative 'html_context'
require_relative 'filters/escaping'

module RedmineReporterDashboards
  module Liquid
    # WHAT A VALUE MAY BECOME WHERE IT IS PRINTED (curator decision 2026-12-12, after escape by
    # default: "ook automatisch dichtzetten"). HTML escaping is right for text and for a quoted
    # attribute. Everywhere else the engine decides, failing closed, from the place `mark!`
    # found (`HtmlContext#site`):
    #
    #   tainted              the reading cannot say where the browser is: only numbers print
    #   a tag or attribute   (`<{{ x }}`, `<a {{ x }}>`, `data-{{ x }}=`): only letters, digits,
    #     name position      `_` and `-` print
    #   URL attributes       the address as the browser reads it — the attribute's literal text,
    #     (href, src, …)     entity-decoded, with the values ALREADY PRINTED into it this render
    #                        and the literal text after this one, tabs and line breaks removed,
    #                        controls stripped — must be http, https, mailto or relative;
    #                        otherwise this value becomes `#` (`url_refused`)
    #   event handlers and   read as JavaScript (`JsState`): `| json` in code position, a plain
    #     <script> content   value or `| js` inside a '…'/"…" string (plain values JS-escaped),
    #                        numbers anywhere; anything else printed empty (`output_refused`)
    #   srcdoc               nothing
    #   meta `content`       a `url=` in it is judged as a URL
    #   unquoted values      whitespace, quotes, `=`, `<`, `>`, backtick encoded on top
    #
    # An UNCERTAIN value or script (a branch or a cycle changed its text, an entity the decoder
    # does not read) refuses in the three places that need its text: URL, handler, script.
    #
    # `| raw` (RawHtml) is the author's explicit decision and is exempt from all of this.
    module OutputPolicy
      URL_ATTRIBUTES = %w[href src action formaction xlink:href poster data cite background
                          longdesc manifest ping icon lowsrc dynsrc codebase
                          to from by values].freeze
      SRCSET_ATTRIBUTES = %w[srcset imagesrcset].freeze
      MARKUP_ATTRIBUTES = %w[srcdoc].freeze
      SAFE_SCHEMES = %w[http https mailto].freeze
      SCHEME = /\A([A-Za-z][A-Za-z0-9+.\-]*):/.freeze
      NAME_SAFE = /\A[A-Za-z0-9_-]*\z/.freeze
      UNQUOTED_UNSAFE = /[\s"'=<>`]/.freeze
      REFUSED_URL = '#'
      REGISTER_URLS = :rrd_printed_into_values

      module_function

      def print(obj, site, context)
        case obj
        when nil, true, false, Numeric then obj
        when RawHtml then obj
        when Array
          # One value to Liquid (it joins the elements), so one value here: a multi-value field
          # cannot assemble a scheme from its parts (review F3).
          return obj.map { |item| print(item, site, context) } unless site[:attribute] || site[:tainted] || name_position?(site)

          print(obj.flatten.compact.map { |item| text(item) }.join, site, context)
        else
          printed = place(obj, site, context)
          site[:quote] == :unquoted ? unquoted(printed) : printed
        end
      end

      def name_position?(site)
        site[:in_tag] && site[:attribute].nil?
      end

      def place(obj, site, context)
        attribute = site[:attribute]
        return refuse(context, 'a place this report cannot read safely') if site[:tainted]
        return name(obj, context) if name_position?(site)
        return raw_text(obj, site, context) if site[:raw_text]
        return OutputEscaping.value(obj) if attribute.nil?
        return javascript(obj, site[:js], context, "#{attribute}=") if attribute.start_with?('on')
        return refuse(context, attribute) if MARKUP_ATTRIBUTES.include?(attribute)
        return url(obj, site, context) if url_attribute?(attribute)
        return meta_content(obj, site, context) if attribute == 'content'

        OutputEscaping.value(obj)
      end

      def url_attribute?(attribute)
        URL_ATTRIBUTES.include?(attribute) || SRCSET_ATTRIBUTES.include?(attribute)
      end

      def name(obj, context)
        value = text(obj)
        return refuse(context, 'a tag or attribute name') unless value.match?(NAME_SAFE)

        OutputEscaping.escape(value)
      end

      # <script>: JavaScript rules, printed without HTML escaping (entities are not decoded in
      # a script). <style> and the other raw-text elements: as before.
      def raw_text(obj, site, context)
        return OutputEscaping.value(obj, raw_text: true) unless site[:element] == 'script'

        javascript(obj, site[:js], context, '<script>', html: false)
      end

      # `html: true` in an attribute: the result is HTML-escaped as well, which the browser
      # undoes before running it, so the JavaScript is exactly what was decided here.
      def javascript(obj, state, context, place, html: true)
        code =
          case state
          when :code then obj.is_a?(ScriptJson) ? obj.to_s : nil
          when :string_sq then obj.is_a?(ScriptSafe) ? obj.to_s : js_escape(obj)
          when :string_dq
            if obj.is_a?(ScriptJson) then nil
            elsif obj.is_a?(ScriptSafe) then obj.to_s
            else js_escape(obj)
            end
          end
        return refuse(context, place) if code.nil?

        html ? OutputEscaping.escape(code) : ScriptSafe.wrap(code)
      end

      def js_escape(obj)
        Filters::Escaping.js(text(obj))
      end

      # The address as composed this render: the literal prefix with each earlier output's
      # PLACEHOLDER replaced by what was printed for it (kept in the render's registers per
      # attribute value), this value, and the literal text after it up to the next output.
      def url(obj, site, context)
        return refuse(context, site[:attribute]) if site[:uncertain]

        value = text(obj)
        address = composed(site, context) + value + site[:suffix].to_s
        candidates = SRCSET_ATTRIBUTES.include?(site[:attribute]) ? srcset_urls(address) : [address]
        if candidates.all? { |candidate| safe_url?(candidate) }
          remember(site, context, value)
          return OutputEscaping.escape(value)
        end

        remember(site, context, REFUSED_URL)
        diagnostics(context)&.degrade(:url_refused, detail: "#{site[:attribute]}: refused a scheme",
                                                    attribute: site[:attribute])
        OutputEscaping.escape(REFUSED_URL)
      end

      def composed(site, context)
        printed = (context.registers[REGISTER_URLS] || {})[site[:value_id]] || []
        index = -1
        site[:prefix].to_s.gsub(HtmlContext::PLACEHOLDER) { printed[index += 1] || '' }
      end

      def remember(site, context, value)
        store = (context.registers[REGISTER_URLS] ||= {})
        (store[site[:value_id]] ||= []) << value
      end

      def srcset_urls(value)
        value.split(',').map { |entry| entry.strip.split(/\s+/).first.to_s }
      end

      # `<meta http-equiv="refresh" content="0;url=…">`: the part after `url=` is an address.
      def meta_content(obj, site, context)
        return refuse(context, 'content') if site[:uncertain]

        whole = composed(site, context) + text(obj) + site[:suffix].to_s
        target = whole[/url\s*=\s*['"]?([^'"]*)/i, 1]
        return refuse(context, 'content') if target && !safe_url?(target)

        OutputEscaping.value(obj)
      end

      # As the URL parser reads it: tab, LF and CR are removed anywhere, C0 controls and
      # spaces are stripped at both ends, and a scheme is letters, digits, +, - and . up to
      # the first colon. No scheme is a relative address.
      def safe_url?(address)
        normalised = address.delete("\t\n\r").gsub(/\A[\u0000- ]+|[\u0000- ]+\z/, '')
        scheme = normalised[SCHEME, 1]
        scheme.nil? || SAFE_SCHEMES.include?(scheme.downcase)
      end

      def text(obj)
        value = OutputEscaping.text_of(obj)
        value.is_a?(String) ? value.to_s : OutputEscaping.stringify(value)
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

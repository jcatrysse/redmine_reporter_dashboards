# frozen_string_literal: true

require 'cgi'

require_relative 'html_context'
require_relative 'filters/escaping'

module RedmineReporterDashboards
  module Liquid
    # WHAT A VALUE MAY BECOME WHERE IT IS PRINTED (curator decision 2026-12-12, after escape by
    # default: "ook automatisch dichtzetten"). Asked by `OutputResolver` for each output, with
    # the tokenizer standing exactly where the browser will stand when it reads the value, and
    # the template's literal text that follows it.
    #
    #   tainted              the tokenizer met something it does not model: only numbers print
    #   a name               a tag name, attribute name or end tag name the value helps form: only
    #                        `[A-Za-z0-9_-]`, and the whole name may not be a special element
    #                        (script, style, svg, iframe, …) or a special attribute (on…, a URL
    #                        attribute, srcdoc, style, …)
    #   <script> content     JavaScript (`JsState` of the script so far): `| json` in code, a plain
    #     and event handlers value or `| js` inside a '…'/"…" string (plain values JS-escaped),
    #                        numbers anywhere; anything else is left out (`output_refused`)
    #   URL attributes       the address as the browser reads it — the value so far (earlier
    #     (href, src, …)     outputs included, entity-decoded), this value, and the literal text
    #                        after it up to the end of the value; tabs and line breaks removed,
    #                        controls stripped — must be http, https, mailto or relative;
    #                        otherwise this value becomes `#` (`url_refused`)
    #   srcdoc               nothing
    #   meta `content`       a `url=` in it is judged as a URL
    #   unquoted values      whitespace, quotes, `=`, `<`, `>`, backtick encoded on top
    #   anything else        HTML-escaped (text, an ordinary quoted attribute, <style>, …)
    #
    # A value whose text holds an `&` the decoder does not read the way a browser does makes a
    # URL or a handler refuse. `| raw` (RawHtml) is the author's decision and is exempt.
    module OutputPolicy
      URL_ATTRIBUTES = %w[href src action formaction xlink:href poster data cite background
                          longdesc manifest ping icon lowsrc dynsrc codebase
                          to from by values].freeze
      SRCSET_ATTRIBUTES = %w[srcset imagesrcset].freeze
      MARKUP_ATTRIBUTES = %w[srcdoc].freeze
      SPECIAL_ATTRIBUTES = (URL_ATTRIBUTES + SRCSET_ATTRIBUTES + MARKUP_ATTRIBUTES +
                            %w[style content http-equiv attributename is]).freeze
      SPECIAL_ELEMENTS = (HtmlContext::RAW_TEXT + HtmlContext::RCDATA + HtmlContext::FOREIGN +
                          HtmlContext::TAINTING +
                          %w[object embed base meta link form frame frameset applet param
                             template]).freeze
      SAFE_SCHEMES = %w[http https mailto].freeze
      SCHEME = /\A([A-Za-z][A-Za-z0-9+.\-]*):/.freeze
      NAME_SAFE = /\A[A-Za-z0-9_-]*\z/.freeze
      UNQUOTED_UNSAFE = /[\s"'=<>`]/.freeze
      REFUSED_URL = '#'

      module_function

      # The printed form of `obj` at the point `html` stands, `suffix` being the literal text
      # that follows it. Returns a String; a SafeHtml result is markup the resolver reads on.
      def decide(obj, html, suffix, context)
        return obj if obj.is_a?(RawHtml)

        printed = place(obj, html, suffix, context)
        html.value_quote == :unquoted ? unquoted(printed) : printed
      end

      def place(obj, html, suffix, context)
        return refuse(context, 'a place this report cannot read safely') if html.tainted?
        return name(obj, html, suffix, context) if html.naming?
        # After `</` + letters inside raw text or RCDATA, a value could complete the element's own
        # end tag (`<textarea>a</{{ k }}>`, review round 3, K2). Refused.
        if %i[rawtext rcdata].include?(html.state) && html.raw_tail.match?(%r{</[A-Za-z]*\z})
          return refuse(context, "</#{html.element}")
        end
        return raw_text(obj, html, context) if html.raw_text?
        return text_context(obj) unless html.in_value?

        attribute = html.attribute
        return javascript(obj, handler_state(html), context, "#{attribute}=") if attribute.start_with?('on')
        return refuse(context, attribute) if MARKUP_ATTRIBUTES.include?(attribute)
        return url(obj, html, suffix, context) if url_attribute?(attribute)
        return meta_content(obj, html, suffix, context) if attribute == 'content'

        text_context(obj)
      end

      def text_context(obj)
        return obj.map { |item| text_context(item) }.join.then { |s| SafeHtml.new(s).freeze } if obj.is_a?(Array)

        OutputEscaping.value(obj)
      end

      def url_attribute?(attribute)
        URL_ATTRIBUTES.include?(attribute) || SRCSET_ATTRIBUTES.include?(attribute)
      end

      def handler_state(html)
        html.value_uncertain? ? :unknown : JsState.of(html.value_text)
      end

      # The literal text after the value up to where the current value or name ends.
      def value_rest(html, suffix)
        case html.value_quote
        when '"' then suffix.split('"', 2).first.to_s
        when "'" then suffix.split("'", 2).first.to_s
        else suffix[/\A[^\s>]*/].to_s
        end
      end

      def name(obj, html, suffix, context)
        value = text(obj, context)
        rest = suffix[%r{\A[^\s/>=]*}].to_s
        unless value.match?(NAME_SAFE) && rest.match?(NAME_SAFE)
          return refuse(context, 'a tag or attribute name')
        end

        whole =
          case html.state
          when :tag_open then html.tag + value + rest
          when :attr_name then html.attribute + value + rest
          else value + rest
          end
        whole = whole.downcase
        special = if %i[lt tag_open].include?(html.state)
                    SPECIAL_ELEMENTS.include?(whole)
                  elsif %i[lt_slash end_name].include?(html.state)
                    false
                  else
                    whole.start_with?('on') || SPECIAL_ATTRIBUTES.include?(whole)
                  end
        return refuse(context, 'a tag or attribute name') if special

        OutputEscaping.escape(value)
      end

      # <script>: JavaScript rules, printed without HTML escaping (entities are not decoded in
      # a script). <style> and the other raw-text elements: escaped as text.
      def raw_text(obj, html, context)
        if html.element == 'script'
          return javascript(obj, html.script_state, context, '<script>', html: false)
        end

        return SafeHtml.new(text_context(obj)).freeze if obj.is_a?(Array)

        OutputEscaping.value(obj, raw_text: true)
      end

      # `html: true` in an attribute: the result is HTML-escaped as well, which the browser
      # undoes before running it, so the JavaScript is exactly what was decided here.
      def javascript(obj, state, context, place, html: true)
        code =
          case state
          when :code then obj.is_a?(ScriptJson) ? obj.to_s : nil
          when :string_sq then obj.is_a?(ScriptSafe) ? obj.to_s : js_escape(obj, context)
          when :string_dq
            if obj.is_a?(ScriptJson) then nil
            elsif obj.is_a?(ScriptSafe) then obj.to_s
            else js_escape(obj, context)
            end
          end
        return refuse(context, place) if code.nil?

        html ? OutputEscaping.escape(code) : SafeHtml.new(code).freeze
      end

      def js_escape(obj, context)
        Filters::Escaping.js(text(obj, context))
      end

      def url(obj, html, suffix, context)
        return refuse(context, html.attribute) if html.value_uncertain?

        value = text(obj, context)
        address = html.value_text + value + value_rest(html, suffix)
        candidates = SRCSET_ATTRIBUTES.include?(html.attribute) ? srcset_urls(address) : [address]
        return OutputEscaping.escape(value) if candidates.all? { |candidate| safe_url?(candidate) }

        diagnostics(context)&.degrade(:url_refused, detail: "#{html.attribute}: refused a scheme",
                                                    attribute: html.attribute)
        OutputEscaping.escape(REFUSED_URL)
      end

      def srcset_urls(value)
        value.split(',').map { |entry| entry.strip.split(/\s+/).first.to_s }
      end

      # `<meta http-equiv="refresh" content="0;url=…">`: the part after `url=` is an address.
      def meta_content(obj, html, suffix, context)
        return refuse(context, 'content') if html.value_uncertain?

        whole = html.value_text + text(obj, context) + value_rest(html, suffix)
        target = whole[/url\s*=\s*['"]?([^'"]*)/i, 1]
        return refuse(context, 'content') if target && !safe_url?(target)

        text_context(obj)
      end

      # As the URL parser reads it: tab, LF and CR are removed anywhere, C0 controls and spaces
      # are stripped at both ends, and a scheme is letters, digits, +, - and . up to the first
      # colon. No scheme is a relative address.
      def safe_url?(address)
        normalised = address.delete("\t\n\r").gsub(/\A[\u0000- ]+|[\u0000- ]+\z/, '')
        scheme = normalised[SCHEME, 1]
        scheme.nil? || SAFE_SCHEMES.include?(scheme.downcase)
      end

      # A value as plain text, tokens and private characters removed. An Array is one value.
      def text(obj, context)
        OutputEscaping.plain_text(obj, context)
      end

      def refuse(context, place)
        diagnostics(context)&.degrade(:output_refused, detail: "a value printed into #{place} was left out",
                                                       place: place)
        OutputEscaping.escape('')
      end

      def unquoted(printed)
        SafeHtml.new(printed.to_s.gsub(UNQUOTED_UNSAFE) { |char| "&##{char.ord};" }).freeze
      end

      def diagnostics(context)
        RenderContext.from(context)&.diagnostics
      end
    end
  end
end

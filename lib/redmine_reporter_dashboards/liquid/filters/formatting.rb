# frozen_string_literal: true

require 'cgi'
require 'erb'

require_relative 'support'
require_relative 'qr_code'
require_relative '../output_escaping'

module RedmineReporterDashboards
  module Liquid
    module Filters
      # `currency duration wiki utc` — the four that turn a value into something a
      # reader recognises — and `textile`/`textilize`, the base plugin's Textile filter.
      module Formatting
        THOUSANDS = /(\d)(?=(\d{3})+(?!\d))/.freeze

        # `{{ 1234.5 | currency: "€" }}` -> `€1,234.50`
        #
        # THE SYMBOL IS AN ARGUMENT AND HAS NO DEFAULT, and that is a deliberate refusal
        # rather than an omission. Redmine has no instance currency setting to read, and
        # the gem's version took one off a "container" object this plugin does not have.
        # Inventing a plugin setting for it is a settings decision — a new key, nine
        # locale files, an admin form — and it belongs to whoever needs it, not to a
        # filter that would otherwise guess euros for a Canadian install.
        #
        # So with no argument this formats the number and says nothing about what it
        # measures, which is honest. `precision: 2` because money has two decimal places
        # in the currencies that have decimals at all; an author with yen passes 0.
        def currency(input, symbol = nil, precision = 2)
          number = Support.number(input)
          return nil if number.nil?

          places = Integer(precision)
          # `.round(places)` BEFORE formatting. `format('%.0f', 1234.5)` answers "1234" —
          # printf rounds half to even, so half the amounts in a report would round down
          # and half up with nothing to say which. `Float#round` is half-up, which is what
          # a reader checking a total by hand expects.
          text = format("%.#{places}f", number.round(places))
          whole, fraction = text.split('.')
          grouped = whole.sub('-', '').gsub(THOUSANDS) { "#{Regexp.last_match(1)}," }
          grouped = "-#{grouped}" if number.negative?
          [symbol, [grouped, fraction].compact.join('.')].compact.join
        end

        # Hours as Redmine writes them, which means READING REDMINE'S OWN SETTING rather
        # than choosing a format here. `timespan_format` is `'decimal'` (3.50) or
        # `'minutes'` (3:30), it is an instance-wide preference somebody already set, and
        # a report that disagrees with every other page in the application is a report
        # that looks wrong even when its number is right.
        #
        # Outside Redmine — the drop specs run against the bare Liquid gem — it falls
        # back to decimal, which is the format that needs no locale.
        def duration(input, format_name = nil)
          hours = Support.number(input)
          return nil if hours.nil?

          case format_name || Support.redmine_timespan_format
          when 'minutes' then format('%d:%02d', hours.to_i, ((hours.abs % 1) * 60).round)
          else format('%.2f', hours)
          end
        end

        # Redmine wiki/textile/markdown -> HTML, through Redmine's own formatter, so the
        # markup a report renders is the markup the issue page renders.
        #
        # WHEN THE FORMATTER IS ABSENT THIS DEGRADES VISIBLY. Not silently: returning the
        # raw text would put unrendered `h1.` and `*bold*` into a document, and returning
        # empty would lose a description. So the text is HTML-escaped and passed through,
        # AND a `Degradation(:wiki_unavailable)` is recorded — the reader of the
        # diagnostics is told the formatting was lost (INV-4).
        #
        # SAFE (escape by default, 2026-12-12): the result is HTML from Redmine's own formatter,
        # which escapes or sanitises the text the way the issue page does (measured per
        # formatter, `test/unit/reporter_dashboards_escape_by_default_test.rb`), so it is printed
        # as markup and not escaped a second time.
        #
        # `{{ issue.description | wiki: issue }}` and `{{ journal.notes | wiki: journal }}`: with
        # the issue or journal the text belongs to, an inline image (`!shot.png!`) that names one
        # of its attachments shows that attachment, as on the issue page (`InlineImages`).
        def wiki(input, owner = nil)
          text = input.to_s
          return '' if text.empty?
          unless defined?(::Redmine::WikiFormatting)
            Support.degrade(@context, :wiki_unavailable,
                            'Redmine::WikiFormatting is not available in this process, ' \
                            'so wiki markup was rendered as escaped plain text')
            return SafeHtml.wrap(CGI.escapeHTML(text))
          end

          html = ::Redmine::WikiFormatting.to_html(::Setting.text_formatting, text).to_s
          SafeHtml.wrap(InlineImages.resolve(html, owner))
        end

        # What core's `InlineAttachmentsScrubber` does for `textilizable(issue, ...)`: an `<img>`
        # whose src is a bare image file name that matches an attachment (case-insensitive,
        # the newest first) gets that attachment's download path. An issue offers its own
        # attachments, a journal those of its issue, as core does. The attachments come from the
        # drop, so only those the actor may see; the path is the one the asset layer embeds
        # under every policy. A module, not a method of `Formatting`, so it is not a filter.
        module InlineImages
          IMAGE = /\A[^\/"]+?\.(?:avif|bmp|gif|jpg|jpeg|jpe|png|webp)\z/i

          module_function

          def resolve(html, owner)
            attachments = attachments_of(owner)
            return html if attachments.empty? || !html.include?('<img') || !defined?(::Loofah)

            fragment = ::Loofah.html5_fragment(html)
            fragment.css('img[src]').each { |node| point(node, attachments) }
            fragment.to_s
          end

          def attachments_of(owner)
            owner = owner.issue if defined?(Drops::JournalDrop) && owner.is_a?(Drops::JournalDrop)
            return [] unless defined?(Drops::IssueDrop) && owner.is_a?(Drops::IssueDrop)

            owner.attachments.sort_by { |attachment| [attachment.created_on, attachment.id] }.reverse
          end

          def point(node, attachments)
            return unless IMAGE.match?(node['src'])

            name = CGI.unescape(node['src'])
            return unless name.valid_encoding?

            found = attachments.find { |attachment| name.casecmp?(attachment.filename.to_s) }
            return unless found

            node['src'] = "/attachments/download/#{found.id}/#{ERB::Util.url_encode(found.filename)}"
            description = found.description.to_s.delete('"')
            return if description.strip.empty? || node['alt'].to_s != ''

            node['alt'] = description
            node['title'] = description
          end
        end

        # `{{ journal.notes | textilize }}` — Textile, whatever the configured text
        # formatting, because that is what the base plugin's `textilize` was
        # (`RedCloth3.new(input).to_html`). Restored on 2026-11-25 (Jan, option A) for the
        # templates that carry it.
        #
        # THROUGH REDMINE'S TEXTILE FORMATTER, NOT A BARE RedCloth3. The base plugin's call
        # passed author HTML straight through; Redmine's formatter is the same RedCloth3
        # plus Redmine's HTML escaping and sanitiser. It does NOT resolve `#123`, wiki links
        # or macros: that is `textilizable` in a view, which a template does not have.
        # Where notes are Markdown (`Setting.text_formatting`), `| wiki` is the better
        # filter: it follows the setting.
        def textile(input)
          text = input.to_s
          return '' if text.empty?

          unless defined?(::Redmine::WikiFormatting)
            Support.degrade(@context, :wiki_unavailable,
                            'Redmine::WikiFormatting is not available in this process, ' \
                            'so Textile was rendered as escaped plain text')
            return SafeHtml.wrap(CGI.escapeHTML(text))
          end

          SafeHtml.wrap(::Redmine::WikiFormatting.to_html('textile', text).to_s)
        end

        # `{{ issue.url | qr_code }}`, `{{ issue.url | qr_code: 160 }}`: an inline SVG QR code
        # of the text, `size` CSS pixels square (32 to 1024, default 128). See `QrCode`.
        #
        # DEGRADES VISIBLY, like `wiki`: where `rqrcode` cannot be loaded, or the text is too
        # long for a QR code, the text itself is printed, escaped, and a
        # `Degradation(:qr_code_unavailable)` says why. Never an exception in the render.
        def qr_code(input, size = nil)
          text = input.to_s
          return '' if text.empty?

          reason = QrCode.reason(text, @context)
          if reason.nil?
            Budget.from(@context).check!(:qr_code)
            started = QrCode.monotonic_ms
            svg = QrCode.svg(text, QrCode.pixels(size))
            QrCode.record(@context, QrCode.monotonic_ms - started)
            return SafeHtml.wrap(svg) if svg
          end

          Support.degrade(@context, :qr_code_unavailable,
                          reason || 'the text does not fit in a QR code, so it was printed instead')
          SafeHtml.wrap(%(<span class="rrd-qr-code-unavailable">#{CGI.escapeHTML(text)}</span>))
        end

        # The base plugin's name for the same filter.
        def textilize(input)
          textile(input)
        end

        # UTC, for a chart axis or an ISO timestamp. A report whose x-axis mixes zones
        # because half its values came from a drop and half from a tag is a report with
        # an invisible off-by-one hour in it.
        def utc(input)
          return input if input.nil?
          return input.utc if input.respond_to?(:utc)
          return input.in_time_zone('UTC') if input.respond_to?(:in_time_zone)

          input
        end

        # NO `private` SECTION, AND NOT BY STYLE. `redmine_timespan_format` and `degrade`
        # were private methods here until 2026-08-21; they now live in `Support`, which is
        # not a filter module. `Strainer.add_filter` inspects a filter module's private and
        # protected methods and refuses the whole module when one of those names is already
        # an invokable filter — see `colors.rb`, where a private `shift` did exactly that
        # against the vendor gem's global registration and 500'd every render.
        #
        # `degrade` takes `@context` as an argument for the same reason: reading the Liquid
        # instance variable is what made it want to be a method on this module.
      end
    end
  end
end

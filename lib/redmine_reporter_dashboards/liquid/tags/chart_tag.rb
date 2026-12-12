# frozen_string_literal: true

require_relative '../execution_policy'
require_relative '../render_context'
require_relative '../tag_params'
require_relative '../../charts'

module RedmineReporterDashboards
  module Liquid
    module Tags
      # `{% chart %}` — ONE AUTHORING ACT, AND NO MARKUP.
      #
      # technical-spec.md §6: "The tag **emits no markup**: it appends a `ChartSpec` to
      # `RenderContext#charts` and a placeholder `<div data-rd-chart="v1">`. At the end
      # of the render the **output binding** decides."
      #
      # --- WHY A TAG THAT DRAWS NOTHING IS THE WHOLE DESIGN ---
      #
      # Every chart in this plugin's history has been drawn by the template: the author
      # writes a `<canvas>`, a `<script>`, a Chart.js config, a data array built by
      # string concatenation, a `window.status` handshake and a `responsive: false` that
      # exists only because of one PDF engine. Six things, five of which are facts about
      # the RENDERER and none of which an author should have to know (FR-34, gate G3).
      # And the data array is the escaping defect: measured in
      # `reference/verification-liquid-js-escaping.md`, a value ending in a backslash
      # kills the whole `<script>` block.
      #
      # A tag that emits no markup cannot have any of those problems. It records what
      # was asked for; `ChartjsEmitter` or `SvgRenderer` answers it later, knowing which
      # document is being produced.
      #
      # --- WHAT THE AUTHOR MAY NOT SAY ---
      #
      # `responsive`, `animation`, `devicePixelRatio`, the canvas element, the readiness
      # handshake, the Chart.js version, the tick algorithm. Not "should not" —
      # **cannot**: there is no parameter for any of them, because each is a property of
      # the engine or of the shared layout, and an author who can override one can make
      # the HTML and the PDF disagree. That is what §6 means by emitting `responsive`
      # from the engine's capabilities rather than from the author's choice.
      #
      # --- THE PLACEHOLDER IS EMITTED EVEN WHEN THE CHART IS REFUSED ---
      #
      # A duplicate id or a chart past the per-document cap produces a placeholder
      # carrying `data-rd-chart-refused`, not nothing. INV-4: a reader looking at a gap
      # in a report cannot tell a refused chart from a chart the author never wrote, and
      # the degradation list is downstream of a reader who has already been confused.
      class ChartTag < ::Liquid::Tag

        # `from:` reads a variable the aggregation tags assigned. Those results are
        # String-keyed Hashes (`buckets`, `labels`, `rows`, `matrix`, …), which is what
        # `SeriesReader` knows how to turn into categories and series.
        DEFAULT_FROM = 'stats'

        def initialize(tag_name, markup, tokens)
          super
          @raw_params = TagParams.parse(markup)
        end

        def render(context)
          Budget.from(context).check!('chart')

          render_context = RenderContext.from(context)
          return placeholder(chart_id, refused: 'no_render_context') if render_context.nil?

          spec = build_spec(context)
          recorded = render_context.charts.record(spec)
          publish_degradations(render_context)

          return placeholder(spec.id, refused: 'not_recorded') if recorded.nil?

          placeholder(spec.id)
        rescue ChartSpecError => e
          # An authoring mistake — a bad id, a `from:` that is not a result hash. It is
          # named in the diagnostics and the document keeps rendering; a template with
          # one broken chart out of six is still five charts of report.
          log_and_degrade(context, e)
          placeholder(chart_id_or_fallback, refused: 'invalid')
        rescue StandardError => e
          # NOT `rescue Exception` (CLAUDE.md §5). And the error never becomes the
          # document (INV-5): the placeholder says a chart was refused, it does not
          # print why into the report.
          log_and_degrade(context, e)
          placeholder(chart_id_or_fallback, refused: 'error')
        end

        # Raised for anything the author can fix. Distinct from a bug in here, because
        # the two are read by different people.
        class ChartSpecError < StandardError; end

        private

        # ------------------------------------------------------------------
        # The placeholder
        # ------------------------------------------------------------------

        # The ONLY markup this tag produces. No interpolation of a value into script or
        # attribute position beyond the id, which `ChartSpec` has already restricted to
        # `[A-Za-z][A-Za-z0-9_-]*` — restricted rather than escaped, so there is nothing
        # to get wrong later.
        def placeholder(id, refused: nil)
          attrs = %(data-rd-chart="#{id}")
          attrs += %( data-rd-chart-refused="#{refused}") if refused
          %(<div class="rrd-chart-placeholder" #{attrs}></div>)
        end

        def chart_id
          @raw_params['id'].to_s
        end

        def chart_id_or_fallback
          Charts::ChartSpec::ID_PATTERN.match?(chart_id) ? chart_id : 'chart'
        end

        # ------------------------------------------------------------------
        # Building the spec
        # ------------------------------------------------------------------

        def build_spec(context)
          source = resolve_from(context)
          reader = SeriesReader.new(source, @raw_params, context)

          Charts::ChartSpec.new(
            id: chart_id.empty? ? raise(ChartSpecError, 'a chart needs an id:') : chart_id,
            type: @raw_params.fetch('type', 'bar'),
            orientation: @raw_params.fetch('orientation', 'vertical'),
            categories: reader.categories,
            series: reader.series,
            title: str_param('title', context),
            x_title: str_param('x_title', context),
            y_title: str_param('y_title', context),
            width: size_param('width', Charts::ChartSpec::DEFAULT_WIDTH, context),
            height: size_param('height', Charts::ChartSpec::DEFAULT_HEIGHT, context, auto: true),
            drill_urls: reader.drill_urls,
            legend: bool_param('legend', nil),
            colors: colors_param(context),
            line: names_param('line', context),
            y2: names_param('y2', context),
            negate: names_param('negate', context),
            cumulative: cumulative_names(context),
            cumulative_as: literal_param('cumulative_as'),
            cumulative_labels: cumulative_labels(context, reader),
            labels: labels_param(context),
            more_label: i18n('label_reporter_chart_legend_more', '+%{count}'),
            more_title: i18n('label_reporter_chart_legend_more_title', '%{count} more: %{names}'),
            y_max: str_param('y_max', context),
            y2_max: str_param('y2_max', context),
            y2_title: str_param('y2_title', context),
            legend_position: literal_param('legend_position'),
            center_text: str_param('center_text', context)
          )
        rescue Charts::ChartSpec::InvalidSpec => e
          raise ChartSpecError, e.message
        end

        # `from:` NAMES A KEY, SO QUOTING DOES NOT CHANGE IT — and that is an exception to
        # decision #3's rule worth writing down, because an independent review read it as an
        # oversight and it is not.
        #
        # The rule is "a quoted value is literal text, never looked up". Here the literal
        # text IS the lookup: `from:` says WHICH VARIABLE to chart, so `from: "stats"` and
        # `from: stats` both mean *the variable `stats`*. There is no second reading of
        # `from: "stats"` that quoting could select — "the value of the variable named by the
        # value of the variable `stats`" is not a thing anyone writes.
        #
        # The same holds for `x:`, `y:` and `series_label:` in `SeriesReader`, which name
        # columns inside that result, and for `id:`, which is the chart's own identifier.
        # None of them goes through `TagParams.resolve`, deliberately. The README's
        # "Quoted or unquoted" section says so; if that changes, change both.
        def resolve_from(context)
          name = @raw_params.fetch('from', DEFAULT_FROM).to_s
          value = context[name]
          raise ChartSpecError, "chart from: #{name} resolved to nothing" if value.nil?

          value
        end

        # Every degradation the collector recorded, translated into the Liquid layer's
        # vocabulary. The collector belongs to neither layer and speaks in plain Hashes
        # for that reason; this is the one line that converts, and it is here rather
        # than in the collector so `Diagnostics` stays a Liquid-layer type.
        def publish_degradations(render_context)
          diagnostics = render_context.diagnostics
          return if diagnostics.nil?

          render_context.charts.degradations.each do |entry|
            diagnostics.degrade(entry[:code], detail: entry[:detail], data: entry[:data])
          end
        end

        def log_and_degrade(context, error)
          render_context = RenderContext.from(context)
          render_context&.diagnostics&.degrade(:chart_refused, detail: error.message)
          return unless defined?(::Rails) && ::Rails.respond_to?(:logger) && ::Rails.logger

          ::Rails.logger.warn("[chart] #{error.class}: #{error.message}")
        end

        # ------------------------------------------------------------------
        # Parameters
        # ------------------------------------------------------------------

        # QUOTED MEANS LITERAL, BARE MEANS A VARIABLE — decided once, in `TagParams`.
        #
        # `default: nil` KEEPS THE OLD SPELLING AND IS AN EQUIVALENT MUTANT, which is worth
        # saying so the next reader does not "fix" it either way. Changing it to `''`
        # survives the whole suite, and it is not a coverage gap: `ChartSpec#initialize`
        # runs both through `presence`, and two specs built with `title: nil` and with
        # `title: ''` were CONSTRUCTED and compared — `to_h` equal, both titles nil.
        # `nil` stays because it is what this method answered before.
        def str_param(name, context)
          TagParams.resolve(@raw_params[name], context, default: nil)
        end

        # `width:` and `height:` are resolved like `title:` (B4): quoted is literal text, bare
        # is a variable that falls back to its own spelling, so `height: panel_height` and
        # `height: 420` both work. What comes out is an Integer, `'auto'` for a height that
        # asked for it, or the default — never the raw text, and `ChartSpec` clamps it again.
        def size_param(name, fallback, context, auto: false)
          text = str_param(name, context).to_s.strip
          return fallback if text.empty?
          return Charts::ChartSpec::AUTO if auto && text.casecmp?(Charts::ChartSpec::AUTO)

          Integer(text)
        rescue ArgumentError, TypeError
          fallback
        end

        # A value that names an OPTION rather than carrying data — `legend_position:`,
        # `cumulative_as:`, `ramp:` — and so is read as written, like `type:` and
        # `orientation:`. `ChartSpec` accepts a closed set and drops anything else.
        def literal_param(name)
          raw = @raw_params[name]
          raw.nil? || raw.empty? ? nil : raw.to_s
        end

        # E2. `line:`, `y2:`, `negate:`, `cumulative:`, `colors:` and `labels:` are LISTS OF
        # NAMES, and they follow the rule every other text parameter follows: QUOTED is literal
        # text, BARE is a variable that falls back to its own spelling. So a palette can live in
        # one `{% assign palette = "Open=#D55E00, Done=#009E73" %}` at the top and be written as
        # `colors: palette` in every chart — and `line: "closed"` stays the series `closed` even
        # when the template has a variable of that name. Resolving is the ONLY change: what comes
        # out is split and validated exactly as the literal always was (`ChartSpec` checks every
        # colour and every name), and `x:`, `y:` and `from:`, which name KEYS inside the result,
        # still never go through a lookup (see `resolve_from`).
        #
        # BOUNDED. A variable can hold any amount of text, a literal cannot. Past
        # `MAX_LIST_ITEMS` the rest is dropped with a log line rather than stored (FR-15).
        MAX_LIST_ITEMS = 100

        # A bare name whose variable is not TEXT (a number, a list, a hash) is not a list of names:
        # `line: closed` next to `{% assign closed = stats.closed | last %}` means the series.
        def list_text(name, context)
          raw = @raw_params[name]
          if !raw.nil? && !TagParams.quoted?(raw) && context.respond_to?(:[])
            value = context[raw.to_s]
            return raw.to_s unless value.nil? || value.is_a?(String)
          end
          str_param(name, context).to_s
        end

        def split_list(text)
          items = text.split(/[;,]/, MAX_LIST_ITEMS + 1)
          return items unless items.length > MAX_LIST_ITEMS

          log_warn("[chart] a list parameter had more than #{MAX_LIST_ITEMS} items; only the first #{MAX_LIST_ITEMS} were read")
          items.first(MAX_LIST_ITEMS)
        end

        def names_param(name, context)
          split_list(list_text(name, context)).map(&:strip).reject(&:empty?)
        end

        def cumulative_names(context)
          names_param('cumulative', context)
        end

        # E1. `labels: "created=Created, closed=Done"` — a rename per series, by key.
        def labels_param(context)
          split_list(list_text('labels', context)).each_with_object({}) do |item, out|
            next if item.strip.empty?

            name, text = item.split('=', 2).map(&:strip)
            if name.to_s.empty? || text.to_s.empty?
              log_warn("[chart] labels: #{item.strip[0, 40].inspect} is not name=text and was ignored")
              next
            end
            out[name] = text
          end
        end

        def i18n(key, fallback)
          return fallback unless defined?(::I18n) && ::I18n.respond_to?(:t)

          ::I18n.t(key, default: fallback)
        end

        def log_warn(message)
          return unless defined?(::Rails) && ::Rails.respond_to?(:logger) && ::Rails.logger

          ::Rails.logger.warn(message)
        end

        # B2. The label of each running-total series, in the reader's language: the plugin's
        # own wording through I18n when it is loaded, the author's `cumulative_label:` when
        # there is exactly one series to name, English when neither exists (a render outside
        # Rails). `ChartSpec` only ever sees the finished strings.
        #
        # The running total is named after its source AS THE LEGEND PRINTS IT ("Cumulative
        # Created", not "Cumulative created" beside a bar called "Created"), so the two read as
        # a pair in whatever language and under whatever `labels:` rename.
        def cumulative_labels(context, reader)
          names = cumulative_names(context)
          return {} if names.empty?

          percent = literal_param('cumulative_as').to_s.strip.casecmp?('percent')
          own = names.length == 1 ? str_param('cumulative_label', context) : nil
          renames = labels_param(context)
          names.each_with_object({}) do |name, out|
            shown = reader.series.find { |one| one[:key].to_s == name || one[:label].to_s == name }
            display = shown && (renames[shown[:key].to_s] || renames[shown[:label].to_s] || shown[:label])
            out[name] = own || default_cumulative_label(display || name, percent)
          end
        end

        def default_cumulative_label(name, percent)
          key = percent ? :label_reporter_chart_cumulative_percent : :label_reporter_chart_cumulative
          fallback = percent ? "Cumulative #{name} (%)" : "Cumulative #{name}"
          return fallback unless defined?(::I18n) && ::I18n.respond_to?(:t)

          ::I18n.t(key, name: name, default: fallback)
        end

        # B1. `colors: "#0072B2, #E69F00"` by position, `colors: "Open=#D55E00, Done=#009E73"`
        # by series name or category label, or a mix. Items are split here and NOT checked:
        # `ChartSpec` validates every hex code, so there is one place that decides what a
        # colour is. An empty item keeps its position (`"#0072B2,,#009E73"` skips the second).
        def colors_param(context)
          raw = list_text('colors', context)
          ramp = literal_param('ramp')
          return nil if raw.strip.empty? && ramp.nil?

          list = []
          named = {}
          split_list(raw).each do |item|
            name, value = item.include?('=') ? item.split('=', 2).map(&:strip) : [nil, item.strip]
            if name.nil? then list << value
            elsif !name.empty? then named[name] = value
            end
          end
          list.pop while list.last.to_s.empty? && !list.empty?
          { list: list, named: named, ramp: ramp }
        end

        # nil is a real answer: `ChartSpec` shows the legend when there is more than one
        # series unless the author said otherwise, and "the author said nothing" has to
        # be distinguishable from "the author said false".
        def bool_param(name, fallback)
          raw = @raw_params[name]
          return fallback if raw.nil? || raw.empty?

          %w[true yes 1].include?(raw.downcase)
        end
      end

      # HOW AN AGGREGATION RESULT BECOMES A CHART.
      #
      # `{% sql_aggregate %}` and `{% version_rollup %}` assign String-keyed Hashes, and
      # their shapes differ by mode: a breakdown has `buckets`, a crosstab has `rows`
      # plus `series` plus `matrix`, a time series has `labels` plus named arrays. This
      # reads all three, because the alternative is a template author reshaping data in
      # Liquid — which is the O(rows) loop the aggregator exists to delete.
      #
      # `x:` and `y:` name the KEYS to read, so an author with a shape this does not
      # recognise can still point at two columns.
      class SeriesReader
        def initialize(source, params, context)
          @source = source
          @params = params
          @context = context
        end

        def categories
          @categories ||= resolve[:categories]
        end

        def series
          @series ||= resolve[:series]
        end

        def drill_urls
          @drill_urls ||= resolve[:drill_urls]
        end

        private

        def resolve
          @resolve ||=
            if rollup_rows?
              from_rows
            elsif crosstab?
              from_crosstab
            elsif stages?
              from_stages
            elsif buckets?
              from_buckets
            elsif time_series?
              from_time_series
            else
              raise ChartTag::ChartSpecError,
                    'chart from: cannot be charted. It must be the variable a {% sql_aggregate %} ' \
                    'assigned (buckets, a crosstab, a time series or flag stages) or a ' \
                    '{% version_rollup %} list of rows; an empty or unrelated variable has none of those.'
            end
        end

        def hash
          # A Hash, not anything that answers `[]` — an Integer does (`42['rows']` is a bit
          # read and raises), and a number assigned to the wrong variable must be an empty
          # source that is REFUSED with the message, not an error nobody can read.
          @source.respond_to?(:key?) && @source.respond_to?(:[]) ? @source : {}
        end

        # B3. `{% version_rollup %}` assigns an ARRAY of row Hashes, not a Hash with `rows`.
        def rollup_rows?
          @source.is_a?(Array) && @source.all? { |row| row.is_a?(Hash) }
        end

        # B3. A flags result has no buckets and a funnel in `stages` — `label`, `count`, `url`.
        # Only when the buckets are EMPTY: a breakdown whose `stages` is empty is not one.
        def stages?
          hash['buckets'].is_a?(Array) && hash['buckets'].empty? &&
            hash['stages'].is_a?(Array) && !hash['stages'].empty?
        end

        def crosstab?
          hash['rows'].is_a?(Array) && hash['series'].is_a?(Array)
        end

        def buckets?
          hash['buckets'].is_a?(Array)
        end

        def time_series?
          hash['labels'].is_a?(Array)
        end

        # A crosstab is already a category × series matrix, which is the shape a stacked
        # bar wants. `matrix` is rows × series, so it transposes to series × categories.
        #
        # E1. The series' KEY is the raw value the aggregator grouped on (`on_time`, `late`, a
        # status id) when it recorded one, and the printed name otherwise: `colors: "on_time=…"`
        # then works whatever language the legend is in.
        #
        # E7. A PIE DRAWS ONE SERIES. The first, unless `y:` names another — by key or by the
        # printed name — and then only that one comes out, with its own drill links, so
        # nothing else in the chart (the dataset label, the legend, the empty slices
        # `ChartSpec` drops) can be about a different column.
        def from_crosstab
          rows = hash['rows']
          names = hash['series'].map(&:to_s)
          matrix = hash['matrix'] || rows.map { |row| row['counts'] || [] }
          entries = hash['series_entries'].is_a?(Array) ? hash['series_entries'] : []
          keys = names.each_index.map do |index|
            entry = entries[index]
            raw = entry.is_a?(Hash) ? entry['value'] : nil
            raw.nil? || raw.to_s.empty? ? names[index] : raw.to_s
          end
          chosen = pie? ? [pie_series_index(names, keys)] : names.each_index.to_a
          urls = transpose_cell_urls(hash['cell_urls'], names.length)

          { categories: rows.map { |row| row['label'].to_s },
            series: chosen.map do |index|
              { label: names[index], key: keys[index], values: matrix.map { |row| row[index] } }
            end,
            drill_urls: urls && urls.values_at(*chosen) }
        end

        def pie?
          %w[pie doughnut].include?(@params.fetch('type', 'bar').to_s.downcase)
        end

        # `y:` for a pie is ONE series name. Naming none that exists is an authoring mistake,
        # refused with the names a template could have used, rather than quietly drawing the
        # first column under a title that is about another one.
        def pie_series_index(names, keys)
          wanted = @params['y'].to_s.split(/[;,]/).map(&:strip).reject(&:empty?).first
          return 0 if wanted.nil?

          index = names.each_index.find { |i| keys[i] == wanted || names[i] == wanted }
          return index unless index.nil?

          raise ChartTag::ChartSpecError,
                "chart y: #{wanted[0, 40].inspect} names no series of a pie; the series are " \
                "#{names.first(8).map { |name| name[0, 40] }.join(', ').inspect}"
        end

        # The commonest case by far: one bucket per category, one number each.
        # `value_key` lets a template chart `count`, or a measure the aggregator put in
        # `value`, without reshaping anything.
        def from_buckets
          buckets = hash['buckets']
          value_key = @params.fetch('y', 'count')
          label_key = @params.fetch('x', 'label')

          { categories: buckets.map { |bucket| bucket[label_key].to_s },
            series: [{ label: @params.fetch('series_label', value_key), key: value_key,
                       values: buckets.map { |bucket| bucket[value_key] } }],
            drill_urls: bucket_urls(buckets) }
        end

        # A time series has several parallel arrays and the author picks which. Named
        # rather than "all of them": `total` and `created` on one axis is usually right
        # and `open_now` alongside them usually is not, and guessing produces a chart
        # nobody asked for.
        def from_time_series
          keys = @params.fetch('y', 'created,closed').split(/[;,]/).map(&:strip).reject(&:empty?)
          single_label = @params['series_label'] if keys.length == 1
          { categories: hash['labels'].map(&:to_s),
            series: keys.map do |key|
              { label: single_label || time_series_label(key), key: key, values: Array(hash[key]) }
            end,
            drill_urls: time_series_urls(keys) }
        end

        # `{% sql_aggregate drill: true %}` puts `created_urls` and `closed_urls` beside the series,
        # aligned with `labels` and nil where no exact link exists. A series with none (open_at_end,
        # net) gets an empty row; no chosen key with any means no drill at all.
        def time_series_urls(keys)
          rows = keys.map { |key| hash["#{key}_urls"] }
          return nil if rows.none? { |row| row.is_a?(Array) && row.compact.any? }

          rows.map { |row| row.is_a?(Array) ? row : [] }
        end

        # E1. THE LEGEND OF A TIME SERIES READS IN THE REPORT'S LANGUAGE, not in the aggregator's
        # key names ("open_at_end"). The KEY stays what `colors:`, `line:` and `negate:` match on
        # (`ChartSpec` reads it), so translating the label changes no template. `net` takes the
        # wording the aggregation tag already put in the result (`net_label`), so the two never
        # differ; a key this does not know keeps its own name, and `labels:` renames any of them.
        TIME_SERIES_LABELS = {
          'created' => [:label_reporter_chart_series_created, 'Created'],
          'closed' => [:label_reporter_chart_series_closed, 'Closed'],
          'open_at_end' => [:label_reporter_chart_series_open_at_end, 'Open at the end of the period'],
          'net' => [:label_reporter_aggregation_net, 'Net (created minus closed)']
        }.freeze

        def time_series_label(key)
          known = TIME_SERIES_LABELS[key]
          return key if known.nil?
          return hash['net_label'].to_s if key == 'net' && !hash['net_label'].to_s.empty?
          return known.last unless defined?(::I18n) && ::I18n.respond_to?(:t)

          ::I18n.t(known.first, default: known.last)
        end

        # B3. One category per row (`x:`, default `name`) and one series per key in `y:`.
        # A value that is not a number — a date, a missing field — is a gap, not an error: a
        # rollup row legitimately has no `start_date` and the chart must not refuse for it.
        def from_rows
          rows = @source
          label_key = @params.fetch('x', 'name')
          keys = @params.fetch('y', 'total').split(/[;,]/).map(&:strip).reject(&:empty?)
          keys = ['total'] if keys.empty?
          single_label = @params['series_label'] if keys.length == 1

          { categories: rows.map { |row| row[label_key].to_s },
            series: keys.map do |key|
              { label: single_label || key, key: key, values: rows.map { |row| numeric(row[key]) } }
            end,
            drill_urls: row_urls(rows, keys.length) }
        end

        # B3. The funnel: one bar per stage, its `count`, its drill link when it has one.
        # A stage a field-visibility rule hid arrives with its visible-only count and no
        # URL, and is drawn exactly so — the chart adds no second opinion about it.
        def from_stages
          stages = hash['stages'].select { |stage| stage.is_a?(Hash) }
          value_key = @params.fetch('y', 'count')
          label_key = @params.fetch('x', 'label')
          urls = stages.map { |stage| stage['url'] }

          { categories: stages.map { |stage| stage[label_key].to_s },
            series: [{ label: @params.fetch('series_label', value_key), key: value_key,
                       values: stages.map { |stage| numeric(stage[value_key]) } }],
            drill_urls: urls.compact.empty? ? nil : [urls] }
        end

        def numeric(value)
          return value if value.is_a?(Numeric)
          return nil unless value.is_a?(String) && value.match?(/\A\s*-?\d+(\.\d+)?\s*\z/)

          value.to_f
        end

        # Every series of a rollup chart links to the same place per row: the row's `url`,
        # when the template put one there.
        def row_urls(rows, series_count)
          urls = rows.map { |row| row['url'] }
          return nil if urls.compact.empty?

          Array.new(series_count) { urls }
        end

        def bucket_urls(buckets)
          urls = buckets.map { |bucket| bucket['url'] }
          return nil if urls.compact.empty?

          [urls]
        end

        # `cell_urls` is rows × series; the chart wants series × categories.
        def transpose_cell_urls(cell_urls, series_count)
          return nil if cell_urls.nil? || cell_urls.empty?

          (0...series_count).map { |index| cell_urls.map { |row| row[index] } }
        end
      end
    end
  end
end

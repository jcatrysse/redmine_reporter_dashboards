# frozen_string_literal: true

require_relative 'chart_layout'
require_relative 'palette'
require_relative '../script_safe_json'

module RedmineReporterDashboards
  module Charts
    # THE HTML PATH — a `<canvas>` and a `<script type="application/json">` data block.
    #
    # technical-spec.md §6: "**never** a string-concatenated JS array literal, which is
    # the entire class of the escaping defect".
    #
    # --- WHY THE DATA BLOCK IS THE WHOLE POINT ---
    #
    # `reference/verification-liquid-js-escaping.md` measured what the old idiom costs:
    # a version name ending in a backslash breaks the string it sits in, the `<script>`
    # block dies with a SyntaxError, and the chart, its drill links and every statement
    # after it disappear with no log line. 2 940 payloads, 0 executed — a denial of
    # rendering rather than an XSS, and one payload shape from being both.
    #
    # A data block closes the class rather than an instance of it. There is no JavaScript
    # syntax for a value to break out of: the browser hands the element's text to
    # `JSON.parse`, which either parses or throws where we can see it. The five
    # characters that can still end the ELEMENT (`<`, `>`, `&`, U+2028/9) are escaped by
    # `ScriptSafeJson`, in `\uXXXX` form so the result stays valid JSON.
    #
    # **No value from a template is ever interpolated into executable position.** Not
    # once, not for the id, not for the drill URL. `assets/javascripts/chart_boot.js`
    # reads the block and builds the chart; it is plugin code with no interpolation in
    # it at all.
    #
    # --- CHART.JS IS NOT ALLOWED TO AUTO-SCALE ---
    #
    # Every scale carries an explicit `min`, `max` and tick array from `ChartLayout`, and
    # `chart_boot.js` installs an `afterBuildTicks` that returns exactly those. Left to
    # itself Chart.js picks its own bounds from the data and its own tick count from the
    # canvas size, and a PDF drawn from the same numbers would then disagree with the
    # screen about what the axis says. §6 calls this the mechanism that makes "identical
    # in HTML and PDF" a construction; this is that mechanism's HTML half.
    #
    # --- `responsive` COMES FROM THE OUTPUT BINDING, NOT THE AUTHOR (G3 / FR-34) ---
    #
    # A template must need no engine-specific workaround. Today every shipped example
    # hand-writes `responsive: false` and a fixed canvas because wkhtmltopdf's WebKit
    # fires no resize event and a responsive canvas measures 0 there. That is an engine
    # fact and belongs nowhere near a template, so `{% chart %}` never accepts it and
    # this emitter derives it: a print target gets a fixed canvas, deterministic
    # `devicePixelRatio` and no animation; a screen target gets a responsive one.
    #
    # A formal `:responsive_canvas` capability in `Render::Capabilities` is **not** added,
    # and F-14 is CLOSED (2026-08-06) on the reason rather than on the cost. A capability
    # answers "can the engine do X?" and feeds a negotiation with three outcomes — refuse,
    # degrade-and-record, proceed. Responsiveness has none of them: no engine "cannot do
    # responsive", because every engine draws a fixed page and reflowing is a property of a
    # live browser window. And the `:html` binding — the one where the answer is yes — has
    # **no engine at all**: `{% chart %}` renders into a Redmine page with no
    # `DocumentRequest` and no adapter, so there is nothing to ask. A capability whose value
    # must be known where no engine exists is not a capability.
    #
    # The clause's job (G3/FR-34) is that the AUTHOR cannot set it, and that is now
    # mechanical: `spec/charts/charts_spec.rb` asserts `ChartSpec` has no `responsive`,
    # `animation` or `devicePixelRatio` parameter, so a future field with one of those names
    # breaks a test. If this is ever revisited, the honest shape is an explicit render
    # binding (`:screen` / `:print`) — which is what `output` already is — not a capability.
    class ChartjsEmitter
      OUTPUTS = %i[html pdf].freeze

      # Chart.js 4 type names. The mapping is the 2→4 work package §6 names, done once
      # here instead of in every template: `horizontalBar` is gone and is `bar` plus
      # `indexAxis: 'y'`, and the three stacked families are all `bar` with `stacked`
      # on both scales.
      CHARTJS_TYPES = {
        bar: 'bar', stacked_bar: 'bar', diverging_stacked_bar: 'bar',
        line: 'line', pie: 'pie', doughnut: 'doughnut', progress: 'bar'
      }.freeze

      # The two value-axis ids. `y` is the primary (`x` on a horizontal chart); `y2` is the
      # second axis of a mixed chart and exists on vertical charts only (B2).
      SECONDARY_AXIS = 'y2'

      def initialize(layout, output: :html)
        @layout = layout
        @spec = layout.spec
        @output = OUTPUTS.include?(output.to_sym) ? output.to_sym : :html
      end

      def self.emit(spec_or_layout, output: :html)
        layout = spec_or_layout.is_a?(ChartLayout) ? spec_or_layout : ChartLayout.for(spec_or_layout)
        new(layout, output: output).emit
      end

      def emit
        [%(<div class="rrd-chart-frame" data-rd-chart="#{attr(spec.id)}" style="#{frame_style}">),
         canvas,
         data_block,
         '</div>'].join("\n")
      end

      # THE FRAME IS SIZED, AND THE FALSIFIER IS WHY.
      #
      # With `responsive: true` Chart.js ignores the canvas's width/height ATTRIBUTES and
      # sizes itself to its parent's content box. In an 800px-wide document a chart the
      # layout computed for 640px was drawn 768px wide — the HTML chart and its SVG twin
      # were then literally different sizes, and asking them to agree about a plot
      # rectangle was meaningless. Measured at 21.88% on the right edge, which is what
      # `spec/charts/shared_layout_falsifier_spec.rb` exists to catch.
      #
      # `max-width` rather than `width`, because §9b wants the HTML path responsive down
      # to a phone: below the authored width the chart shrinks, and at or above it the
      # canvas is exactly the size the layout was computed for. An explicit `height` is
      # needed too — `maintainAspectRatio: false` makes Chart.js read the parent's height,
      # and an auto-height div has none to read.
      def frame_style
        "position:relative;width:100%;max-width:#{layout.width}px;height:#{layout.height}px"
      end

      # The payload, before serialisation. Public so a spec can assert the numbers
      # without parsing HTML — and so the falsifier can compare them with the layout
      # directly.
      def config
        out = { 'id' => spec.id,
                'type' => CHARTJS_TYPES.fetch(spec.type),
                'output' => output.to_s,
                'canvas' => { 'width' => layout.width, 'height' => layout.height },
                'data' => data,
                'options' => options,
                'axis' => axis_contract,
                'drill' => drill }
        negated = negated_datasets
        out['negated'] = negated if negated
        summary = layout.legend_summary
        out['legend'] = summary if summary
        centre = center_text
        out['center_text'] = centre if centre
        out
      end

      private

      attr_reader :layout, :spec, :output

      def print?
        output == :pdf
      end

      def canvas
        %(<canvas id="#{attr(canvas_id)}" width="#{layout.width}" height="#{layout.height}" ) +
          %(role="img" aria-label="#{attr(aria_label)}"></canvas>)
      end

      # `data-rd-chart-config` is what `chart_boot.js` selects on. An id would work for
      # one chart and need a registry for several; an attribute selector finds all of
      # them in document order with no shared state.
      def data_block
        %(<script type="application/json" data-rd-chart-config="#{attr(spec.id)}">) +
          ScriptSafeJson.generate(config) +
          '</script>'
      end

      def canvas_id
        "rrd-chart-#{spec.id}"
      end

      # The same sentence the SVG puts in its `<desc>`, so the two paths are equally
      # readable to a screen reader (FR-76). A canvas is a black box to assistive
      # technology; without this the chart is announced as "graphic" and nothing else.
      def aria_label
        return "#{spec.family} chart with no data" if spec.empty?

        summary = spec.series.map do |series|
          "#{series.label}: #{series.values.map { |v| v.nil? ? 'no data' : layout.format_tick(series.shown(v)) }.join(', ')}"
        end
        [spec.title || "#{spec.family} chart",
         "categories: #{spec.categories.join(', ')}", *summary].join('. ')
      end

      # ------------------------------------------------------------------
      # Data
      # ------------------------------------------------------------------

      def data
        return pie_data if spec.family == :pie

        { 'labels' => layout.labels,
          'datasets' => spec.series.each_with_index.map { |series, index| dataset(series, index) } }
      end

      # A pie's colours are per SLICE, not per series — the categories are what the
      # reader is comparing. `ChartLayout#resolve_colors` already keys the palette that
      # way for the pie family, so both paths colour slice 3 the same.
      def pie_data
        { 'labels' => layout.labels,
          'datasets' => [{
            'label' => spec.series.first&.label.to_s,
            'data' => layout.pie_values,
            'backgroundColor' => (0...spec.categories.length).map { |i| layout.color(i) },
            'borderColor' => Palette::BACKGROUND,
            'borderWidth' => 1
          }] }
      end

      def dataset(series, index)
        per_category = spec.per_category?
        base = { 'label' => series.label,
                 'data' => series.values,
                 'backgroundColor' => per_category ? colors_for(:point_color) : layout.color(index),
                 'borderColor' => per_category ? colors_for(:point_stroke) : layout.stroke(index),
                 'borderWidth' => 1 }
        return line_dataset(base, series, index) if series.line?

        base = base.merge('order' => 1) if spec.mixed?
        base
      end

      # One entry per category, for a one-series bar chart coloured per category.
      def colors_for(reader)
        (0...spec.categories.length).map { |category| layout.public_send(reader, 0, category) }
      end

      # B2. A line series, on a line chart or among bars. Among bars it needs its own
      # `type` (the chart's is `bar`), its own axis when it has one, and `order` 0 so it is
      # drawn over the bars. On a stacked chart each line gets a stack of its own — Chart.js
      # would otherwise add several line series onto one another, which is not what a line
      # among stacked bars means.
      def line_dataset(base, series, index)
        out = base.merge('fill' => false, 'tension' => 0, 'pointRadius' => 3)
        # A line is typed per dataset whenever the chart itself is not a line chart — also when
        # EVERY series is a line (`type: bar, line: "A,B"`), which Chart.js would otherwise draw
        # as bars while the SVG draws lines. The axis follows the series, mixed or not.
        out = out.merge('type' => 'line') unless spec.type == :line
        out = out.merge('yAxisID' => SECONDARY_AXIS) if series.y2?
        # Its own stack on EVERY stacked chart, mixed or not: a stacked chart whose series
        # are all lines is not `mixed?`, and its lines would otherwise share the default
        # stack and be added together while the SVG draws them apart.
        out = out.merge('stack' => "rrd-line-#{index}") if spec.stacked?
        return out unless spec.mixed?

        out.merge('order' => 0)
      end

      # Which datasets hold negated values (B5): `chart_boot.js` prints their tooltips as
      # magnitudes, the one thing a tick array cannot do for it.
      def negated_datasets
        indexes = spec.series.each_index.select { |index| spec.series[index].negated }
        indexes.empty? ? nil : indexes
      end

      # B6. The doughnut's centre text: the string and the one font size the layout chose.
      # `chart_boot.js` draws it with `fillText`, which has no markup to break out of.
      def center_text
        centre = layout.center
        return nil if centre.nil?

        { 'text' => centre['text'], 'size' => centre['size'], 'color' => Palette::TEXT,
          'family' => print? ? nil : ChartLayout::SCREEN_FONT_FAMILY }.compact
      end

      # ------------------------------------------------------------------
      # Options
      # ------------------------------------------------------------------

      def options
        base = {
          'responsive' => !print?,
          'maintainAspectRatio' => false,
          # Determinism, and on the print path it is correctness rather than taste: an
          # engine that snapshots mid-animation gets a half-drawn canvas, which is the
          # defect `animation: { duration: 0 }` is hand-written into every shipped
          # example to avoid. The author should never have had to know.
          'animation' => false,
          'devicePixelRatio' => print? ? 1 : nil,
          'layout' => { 'padding' => ChartLayout::PADDING },
          'plugins' => plugins
        }.compact
        if spec.family == :pie
          return base unless spec.type == :doughnut

          # The SVG hole is `DOUGHNUT_HOLE` of the radius; Chart.js's own default is 50%.
          return base.merge('cutout' => "#{(ChartLayout::DOUGHNUT_HOLE * 100).round}%")
        end

        base.merge('indexAxis' => spec.horizontal? ? 'y' : 'x', 'scales' => scales)
      end

      def plugins
        { 'legend' => legend_options,
          # THE TITLE BOX IS PINNED, for the same reason the ticks are.
          #
          # Chart.js's title box is `lineHeight + padding.top + padding.bottom`, and its
          # defaults are 1.2 and 10/10 — so a 14px title reserves 36.8px while
          # `ChartLayout` reserves `ceil(14 × 1.3) = 19`. Measured at 17.8px, 4.94% of the
          # canvas height, by the shared-layout falsifier: the whole plot sat 18px lower
          # in HTML than in its SVG twin.
          #
          # This is not tuning a constant until a number goes green. It is the same
          # mechanism §6 already applies to the axis — hand Chart.js the explicit value
          # rather than let it choose — extended to the one other box that moves the plot.
          # Both sides now compute the height from `LINE_HEIGHT_RATIO`, so changing the
          # type scale moves them together.
          'title' => { 'display' => !spec.title.nil?, 'text' => spec.title.to_s,
                       'padding' => { 'top' => 0, 'bottom' => 0 },
                       'font' => font(ChartLayout::TITLE_FONT,
                                      'lineHeight' => ChartLayout::LINE_HEIGHT_RATIO) },
          'tooltip' => { 'enabled' => !print? } }
      end

      # THE LEGEND'S BOX IS PINNED, like the chart title's and for the same reason.
      #
      # Chart.js sizes a horizontal legend as `rows x (item height + labels.padding) + 10`, and
      # its padding defaults to 10 — 31px for one row of 11px text, where `ChartLayout`
      # reserves `legend_height` (20). Measured by the shared-layout falsifier at 3.9% of the
      # canvas on every vertical chart with a legend, which no earlier fixture had (its one
      # chart had no legend). `maxHeight` is Chart.js's own cap on that box, so the legend
      # takes exactly the room the layout gave it. A legend beside the chart needs no pin: its
      # natural width is within a pixel or two of the layout's reservation.
      def legend_options
        options = { 'display' => spec.legend, 'position' => layout.legend_position.to_s,
                    'labels' => { 'font' => font(ChartLayout::LEGEND_FONT),
                                  'boxWidth' => ChartLayout::LEGEND_SWATCH,
                                  'padding' => ChartLayout::LEGEND_PACK_PADDING } }
        # E4: as tall as the rows the plan wrapped to — one row's height used to clip the second
        # row of a legend that did not fit on one line, and five of seven entries were all a
        # reader saw.
        options['maxHeight'] = layout.legend_block_height unless layout.legend_position == :right
        options
      end

      # The value axis is `y` on a vertical chart and `x` on a horizontal one, and this
      # is the one place that swap happens. Getting it backwards puts the tick array on
      # the category axis, where Chart.js quietly ignores it — a failure that looks like
      # "the ticks did not apply" rather than like a bug.
      def scales
        value_key = spec.horizontal? ? 'x' : 'y'
        category_key = spec.horizontal? ? 'y' : 'x'

        out = { value_key => value_scale, category_key => category_scale }
        out[SECONDARY_AXIS] = secondary_scale if layout.scale2
        out
      end

      def value_scale
        { 'type' => 'linear',
          'min' => layout.scale.min,
          'max' => layout.scale.max,
          'stacked' => spec.stacked?,
          'beginAtZero' => layout.scale.min.zero?,
          'grid' => { 'color' => Palette::GRID },
          'border' => { 'color' => Palette::AXIS },
          'ticks' => { 'font' => font(ChartLayout::TICK_FONT),
                       'color' => Palette::MUTED_TEXT,
                       'autoSkip' => false,
                       'stepSize' => layout.scale.step },
          'title' => axis_title(spec.horizontal? ? spec.x_title : spec.y_title) }
      end

      # B2. Same contract as the primary axis — explicit bounds, explicit ticks — and no grid
      # of its own. Its tick LABELS arrive through `axis.secondary` like the primary's.
      def secondary_scale
        { 'type' => 'linear',
          'position' => 'right',
          'min' => layout.scale2.min,
          'max' => layout.scale2.max,
          'stacked' => false,
          'beginAtZero' => layout.scale2.min.zero?,
          'grid' => { 'display' => false },
          'border' => { 'color' => Palette::AXIS },
          'ticks' => { 'font' => font(ChartLayout::TICK_FONT),
                       'color' => Palette::MUTED_TEXT,
                       'autoSkip' => false,
                       'stepSize' => layout.scale2.step },
          'title' => axis_title(spec.y2_title) }
      end

      def category_scale
        { 'stacked' => spec.stacked?,
          'grid' => { 'display' => false },
          'border' => { 'color' => Palette::AXIS },
          'ticks' => { 'font' => font(ChartLayout::LABEL_FONT),
                       'color' => Palette::TEXT,
                       'autoSkip' => false },
          'title' => axis_title(spec.horizontal? ? spec.y_title : spec.x_title) }
      end

      def axis_title(text)
        # PINNED LIKE THE CHART TITLE: Chart.js's title box is `lineHeight + padding`, 1.2 x
        # the font plus 4 + 4 by default (22px for 12px text); the layout reserves 16.
        { 'display' => !text.nil?, 'text' => text.to_s,
          'padding' => { 'top' => 0, 'bottom' => 0 },
          'font' => font(ChartLayout::AXIS_TITLE_FONT, 'lineHeight' => ChartLayout::LINE_HEIGHT_RATIO) }
      end

      # EVERY FONT CHART.JS DRAWS, sized from the one type scale — and on SCREEN also given
      # Redmine's face (UX decision 2c), so a chart's labels match the report text around it.
      # Not on print: a PDF that falls back to Chart.js (an unfamiliar type, see `Binding`)
      # keeps Chart.js's own default face, exactly as before, and every supported type prints
      # as SVG in `SvgRenderer::FONT_FAMILY` (decision 2d). Chart.js 4 has no single option
      # for the family short of the global `Chart.defaults`, which `chart_boot.js` would have
      # to set from a value it does not have; per font object keeps it in the data block.
      def font(size, extra = {})
        face = { 'size' => size }.merge(extra)
        print? ? face : face.merge('family' => ChartLayout::SCREEN_FONT_FAMILY)
      end

      # THE CONTRACT `chart_boot.js` READS.
      #
      # Chart.js takes a function for `afterBuildTicks` and another for the tick label
      # callback, and a function cannot travel in JSON — which is the whole reason the
      # data block is data and the behaviour is in a shipped file. So the exact tick
      # VALUES and their exact printed LABELS go here as arrays, and the boot script
      # installs the two functions that return them. Chart.js then has nothing left to
      # decide.
      #
      # `plot` travels too, and it is not used for drawing: it is what the shared-layout
      # falsifier compares Chart.js's own `chartArea` against, in the browser, at the
      # size the reader sees.
      def axis_contract
        contract = { 'ticks' => layout.scale.ticks,
                     'tick_labels' => layout.scale.ticks.map { |tick| layout.tick_label(tick, :y) },
                     'min' => layout.scale.min,
                     'max' => layout.scale.max,
                     'value_axis' => spec.horizontal? ? 'x' : 'y',
                     'plot' => layout.plot.to_h }
        return contract unless layout.scale2

        contract.merge('secondary' => { 'ticks' => layout.scale2.ticks,
                                        'tick_labels' => layout.scale2.ticks.map { |tick| layout.tick_label(tick, :y2) },
                                        'min' => layout.scale2.min,
                                        'max' => layout.scale2.max,
                                        'value_axis' => SECONDARY_AXIS })
      end

      # `drill[series_index][category_index]`, matching the SVG's `<a xlink:href>` — the
      # same URLs, reached by a click instead of by a link. `chart_boot.js` uses
      # `getElementsAtEventForMode`, which is the Chart.js 4 spelling of the
      # `getElementAtEvent` every shipped example still calls.
      def drill
        return nil unless spec.drill?

        (0...[spec.series.length, 1].max).map do |series_index|
          (0...spec.categories.length).map { |category_index| spec.drill_url(series_index, category_index) }
        end
      end

      # Attribute values only. The JSON payload never comes through here — it goes
      # through `ScriptSafeJson`, which is a different question with a different answer.
      def attr(value)
        value.to_s.gsub('&', '&amp;').gsub('<', '&lt;').gsub('>', '&gt;').gsub('"', '&quot;')
      end
    end
  end
end

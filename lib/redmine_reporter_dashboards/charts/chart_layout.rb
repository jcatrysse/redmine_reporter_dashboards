# frozen_string_literal: true

require_relative 'chart_spec'
require_relative 'palette'

module RedmineReporterDashboards
  module Charts
    # THE MECHANISM THAT MAKES "IDENTICAL IN HTML AND PDF" A CONSTRUCTION.
    #
    # technical-spec.md §6: "one shared `ChartLayout` computed **server-side in Ruby for
    # both paths** — scales, tick arrays, palette, label truncation. Chart.js is handed
    # explicit bounds and ticks and is **not** allowed to auto-scale."
    #
    # That last clause is the whole design. Chart.js's defaults are excellent and they
    # are also *its own*: it picks its own tick count, its own axis maximum, its own
    # label rotation and its own plot rectangle, all from the font metrics of the
    # browser it happens to be running in. A server-side SVG cannot reproduce any of
    # those decisions, so two paths that both "look right" drift — and the drift is
    # invisible until somebody puts the HTML and the PDF side by side.
    #
    # So neither path decides anything. This object decides, once, and both emitters
    # read it. `ChartjsEmitter` writes the tick array, the min, the max and the padding
    # into the config; `SvgRenderer` draws the same numbers. The falsifier in
    # `spec/charts/shared_layout_falsifier_spec.rb` is what stops that being a claim.
    #
    # --- TEXT IS MEASURED BY A RULE, NOT BY A FONT ---
    #
    # Ruby has no font metrics and the browser will not tell us its own in time to lay
    # out a PDF. So text width is `characters × font_size × CHAR_WIDTH_RATIO` — an
    # approximation, deliberately, and the approximation is the point: it is the SAME
    # approximation on both paths. A layout that measured the real font in the browser
    # and guessed in Ruby would be *more* accurate in HTML and *less* consistent between
    # the two, which is the trade this design refuses.
    #
    # Everything here is integers or two-decimal floats. A layout that emitted
    # `128.33333333333334` would produce SVG goldens that differ by platform rounding,
    # and a golden that cannot be diffed is not a golden.
    class ChartLayout
      # A rectangle. Plain, frozen, and rounded on the way in.
      Box = Struct.new(:x, :y, :width, :height) do
        def right
          (x + width).round(2)
        end

        def bottom
          (y + height).round(2)
        end

        def to_h
          { 'x' => x, 'y' => y, 'width' => width, 'height' => height }
        end
      end

      # One category's slot along the category axis.
      Band = Struct.new(:index, :label, :offset, :size) do
        def center
          (offset + (size / 2.0)).round(2)
        end
      end

      # The value axis: an explicit domain and an explicit tick array, which is exactly
      # what Chart.js has to be handed to stop it choosing its own.
      Scale = Struct.new(:min, :max, :step, :ticks) do
        def span
          (max - min).abs
        end

        def to_h
          { 'min' => min, 'max' => max, 'step' => step, 'ticks' => ticks }
        end
      end

      # --- Type scale. ONE, shared by HTML and PDF (§9b). ---
      TITLE_FONT = 14
      AXIS_TITLE_FONT = 12
      TICK_FONT = 11
      LEGEND_FONT = 11
      LABEL_FONT = 11

      # The face on SCREEN — UX decision 2c. Redmine 7's own Noto Sans, which the report frame
      # loads from `ReporterDashboards::FontsController`; when that file cannot load, the
      # reader's system face rather than Arial. The PDF keeps `SvgRenderer::FONT_FAMILY`
      # (decision 2d), so this is read by the screen stylesheet and by the Chart.js emitter
      # on its `:html` output, and by nothing that prints.
      SCREEN_FONT_FAMILY = '"Noto Sans", system-ui, sans-serif'

      # See the class comment. 0.55 em per character is the usual working figure for a
      # humanist sans at text sizes; it is wrong for `iii` and wrong for `WWW`, equally
      # wrong on both paths, and that is what it is for.
      CHAR_WIDTH_RATIO = 0.55
      LINE_HEIGHT_RATIO = 1.3

      PADDING = 12
      TICK_LENGTH = 4
      TICK_GAP = 4
      LEGEND_SWATCH = 10
      LEGEND_GAP = 6
      LEGEND_ITEM_GAP = 14

      # A category label longer than this is truncated with an ellipsis and the
      # truncation is RECORDED. Not silently shortened: "Infrastructure — Netwo…" and
      # "Infrastructure — Netwe…" are two different projects reading as one, and a
      # reader who is not told cannot know to widen the chart.
      MAX_LABEL_CHARS = 24

      # How many ticks to aim for. Aim, not require: the nice-number step is chosen
      # first and the count follows from it, because ticks at 0/7/14/21 are worse than
      # four ticks at 0/10/20/30.
      TARGET_TICKS = 5

      # Pie charts get a square plot and a legend beside them; a pie whose plot is the
      # full width has its labels in the margin.
      PIE_LEGEND_WIDTH_RATIO = 0.38

      PROGRESS_BAR_HEIGHT = 24

      # The hole of a doughnut as a fraction of its radius. One number, read by the SVG arc
      # and handed to Chart.js as `cutout`, so the two holes are the same size.
      DOUGHNUT_HOLE = 0.55

      # `height: auto` (B4). A horizontal bar chart needs a row per category, so its height
      # is the room the title, axis and legend take plus a slot per category — clamped. The
      # bounds are what protect the render budget and the PDF page: 200 categories at 26 px
      # is a 5 200 px chart, which fits no A4 page and is a longer document to render, so
      # past the bound the bars get thinner (and the clamp is recorded) rather than the page
      # longer. Every other shape has no row per category and keeps the default height.
      AUTO_MIN_HEIGHT = 160
      AUTO_MAX_HEIGHT = 900
      AUTO_SLOT = 26
      AUTO_GROUPED_SLOT_BASE = 10
      AUTO_GROUPED_SLOT_PER_SERIES = 14

      # The doughnut's centre text (B6): never larger than this, never smaller than the
      # floor below which it is a smudge, and fitted to the hole by the same character-width
      # rule as every other label.
      CENTER_FONT_MAX = 22
      CENTER_FONT_MIN = 9
      CENTER_FILL_RATIO = 0.8

      # E4. THE LEGEND, PLANNED. A legend that runs out of width WRAPS onto another row, and one
      # that runs out of rows — `LEGEND_MAX_ROWS`, a hard limit that protects the page — ends in a
      # "+N" whose tooltip holds the full text. Nothing is clipped without a sign.
      #
      # `text` is what is drawn (a label wider than a whole row is cut with an ellipsis), `full`
      # is the whole label for a tooltip, `marker` is the "+N" itself.
      LegendItem = Struct.new(:text, :full, :fill, :stroke, :marker)
      LegendPlan = Struct.new(:rows, :hidden)
      LEGEND_MAX_ROWS = 4

      # Chart.js's own legend padding (`labels.padding`, 10): the gap between two entries and, doubled,
      # the margin a row keeps before it wraps. The plan packs by Chart.js's rule — swatch, half
      # a font size, the text — so the two paths wrap in the same places.
      LEGEND_PACK_PADDING = 10

      attr_reader :spec, :plot, :scale, :scale2, :bands, :colors, :labels, :legend_box,
                  :degradations, :height, :center, :legend_plan

      def initialize(spec)
        @spec = spec
        @degradations = []
        # A pie has no category axis for a label to crowd: its labels are the legend's and the
        # tooltips', and the legend shortens what does not fit on its own terms (E4), with the
        # whole text on hover. Cutting them here at 24 characters showed on screen only.
        @labels = spec.family == :pie ? spec.categories : truncate_labels(spec.categories)
        @colors = resolve_colors
        @scale = build_scale(:y)
        @scale2 = spec.y2? ? build_scale(:y2) : nil
        @legend_plan = build_legend_plan
        @height = resolve_height
        @legend_box = nil
        @plot = build_plot
        @bands = build_bands
        @center = build_center
        note_legend_overflow
        @degradations.freeze
        freeze
      end

      def self.for(spec)
        new(spec)
      end

      def width
        spec.width
      end

      # THE ONE CONVERSION. Both emitters ask this object where a value sits; neither
      # computes it. For a horizontal chart the value axis runs left-to-right, for a
      # vertical one bottom-to-top, and the sign flip is here rather than in two places
      # that could disagree about it.
      def value_to_px(value, axis = :y)
        axis_scale = axis == :y2 && scale2 ? scale2 : scale
        return spec.horizontal? ? plot.x : plot.bottom if axis_scale.span.zero?

        fraction = (value - axis_scale.min) / axis_scale.span.to_f
        if spec.horizontal?
          (plot.x + (fraction * plot.width)).round(2)
        else
          (plot.bottom - (fraction * plot.height)).round(2)
        end
      end

      # The pixel distance a magnitude occupies, for a bar's length. Separate from
      # `value_to_px` because a bar from 0 to 5 and a bar from 10 to 15 are the same
      # length and different positions.
      def length_px(magnitude)
        return 0.0 if scale.span.zero?

        axis = spec.horizontal? ? plot.width : plot.height
        ((magnitude.abs / scale.span.to_f) * axis).round(2)
      end

      def zero_px
        value_to_px(scale.min.negative? && scale.max.positive? ? 0 : scale.min)
      end

      def band(index)
        bands[index]
      end

      def color(index)
        colors[index % colors.length]
      end

      # The colour of one drawn mark. When the colours are per category (a pie, or a
      # one-series bar chart the author coloured) the CATEGORY picks it; otherwise the series.
      def point_color(series_index, category_index)
        color(spec.per_category? ? category_index : series_index)
      end

      def point_stroke(series_index, category_index)
        Palette.stroke(point_color(series_index, category_index))
      end

      # Legend rows: [label, fill, stroke]. Categories where the colours are per category,
      # series everywhere else — decided in one place so the SVG legend and the legend
      # Chart.js builds from the same data cannot name different things.
      def legend_entries
        if spec.per_category?
          spec.categories.each_with_index.map { |label, index| [label, color(index), stroke(index)] }
        else
          entries = spec.series.each_with_index.map { |one, index| [one.label, color(index), stroke(index), one.line?] }
          # LINES FIRST WHEN THERE ARE BARS TOO: Chart.js sorts its legend by the datasets'
          # `order`, and a line is drawn over the bars with a lower one. Same order here, so
          # the two legends read the same left to right.
          entries = entries.partition { |entry| entry.last }.flatten(1) if spec.mixed?
          entries.map { |entry| entry.first(3) }
        end
      end

      # Where the legend sits: what the author asked for, else the family's convention — a
      # pie's beside it, everything else below.
      def legend_position
        spec.legend_position || (spec.family == :pie ? :right : :bottom)
      end

      def stroke(index)
        Palette.stroke(color(index))
      end

      # The cumulative stack for one category: [[series_index, from, to], …] in draw
      # order. Negatives stack downward from zero and positives upward, which is what
      # makes `diverging_stacked_bar` a diverging chart rather than a stacked one with
      # some bars pointing the wrong way.
      def stack(category_index)
        positive = 0.0
        negative = 0.0
        spec.series.each_with_index.filter_map do |series, series_index|
          next if series.line?

          value = series.values[category_index]
          next if value.nil? || value.zero?

          if value.negative?
            from = negative
            negative += value
            [series_index, from, negative]
          else
            from = positive
            positive += value
            [series_index, from, positive]
          end
        end
      end

      # Pie geometry, in the layout for the same reason everything else is: the HTML pie
      # and the SVG pie must agree about where the centre is.
      def pie
        radius = ([plot.width, plot.height].min / 2.0).round(2)
        { 'cx' => (plot.x + (plot.width / 2.0)).round(2),
          'cy' => (plot.y + (plot.height / 2.0)).round(2),
          'radius' => radius,
          'inner_radius' => (spec.type == :doughnut ? (radius * DOUGHNUT_HOLE).round(2) : 0.0) }
      end

      # Every slice as [series_or_category_index, start_fraction, end_fraction]. A pie
      # reads its numbers from the FIRST series across categories — a pie of several
      # series is not a pie — and that decision is recorded rather than assumed.
      def slices
        values = pie_values
        total = values.sum
        return [] if total.zero?

        cursor = 0.0
        values.each_with_index.filter_map do |value, index|
          next if value.zero?

          from = cursor
          cursor += value / total
          [index, from.round(6), cursor.round(6)]
        end
      end

      def pie_values
        return [] if spec.series.empty?

        spec.series.first.values.map { |value| value.nil? ? 0.0 : value.abs }
      end

      # The progress family: one number against a whole. `max` comes from the scale, so
      # `{% chart type: progress %}` with an explicit y_max behaves like every other
      # family rather than having its own bounds rule.
      def progress_fraction
        values = spec.series.first&.values&.compact
        return 0.0 if values.nil? || values.empty? || scale.max.zero?

        (values.first / scale.max.to_f).clamp(0.0, 1.0).round(6)
      end

      def text_width(text, font_size)
        (text.to_s.length * font_size * CHAR_WIDTH_RATIO).round(2)
      end

      # Public because `SvgRenderer` places the x-axis title above the legend and needs
      # the same number this object reserved. A renderer that recomputed it would be a
      # second opinion about the layout, which is the one thing this class exists to
      # prevent.
      def legend_height
        line_height(LEGEND_FONT) + LEGEND_GAP
      end

      # What a legend ABOVE or BELOW the plot reserves: one row, or as many as the plan wraps to.
      def legend_block_height
        legend_height * [legend_plan&.rows&.length || 1, 1].max
      end

      # E5. Where the x-axis title's baseline sits: in the middle of its own band, which ends
      # where the legend (when it is below) begins. It used to sit ON the band's bottom edge, so
      # its descenders ran into the legend's swatches. Chart.js centres the title in its box; this
      # is the same place.
      def x_title_y
        band_bottom = height - PADDING - (spec.legend && legend_position == :bottom ? legend_block_height : 0)
        (band_bottom - (line_height(AXIS_TITLE_FONT) / 2.0) + (AXIS_TITLE_FONT * 0.35)).round(2)
      end

      # The legend beside the chart: [shown items, hidden labels]. A label wider than the column
      # is cut, what does not fit under the last row is summarised.
      def legend_column
        entries = legend_entries
        room = (legend_box.width - LEGEND_SWATCH - LEGEND_GAP).to_f
        shown = legend_overflow.positive? ? entries.first(legend_rows - 1) : entries
        items = shown.map { |label, fill, stroke| LegendItem.new(fit_legend_text(label, room), label, fill, stroke, false) }
        hidden = entries.drop(shown.length).map(&:first)
        items << more_item(hidden) unless hidden.empty?
        [items, hidden]
      end

      # What `chart_boot.js` needs to make Chart.js's own legend say the same: how many real
      # entries to show, the "+N" and its tooltip, and the shortened texts. nil when the legend
      # is untouched, which is nearly always.
      def legend_summary
        return nil unless spec.legend && legend_box
        return nil unless legend_position == :right || legend_plan

        items, hidden = legend_position == :right ? legend_column : [legend_plan.rows.flatten(1), legend_plan.hidden]
        real = items.reject(&:marker)
        shortened = real.reject { |item| item.text == item.full }.to_h { |item| [item.full, item.text] }
        return nil if hidden.empty? && shortened.empty?

        out = { 'shown' => real.length }
        unless hidden.empty?
          more = more_item(hidden)
          out['more'] = more.text
          out['more_title'] = more.full
        end
        out['shortened'] = shortened unless shortened.empty?
        out
      end

      # Where the second axis's title is drawn: just outside its tick labels. Public for the
      # same reason `legend_height` is — the SVG must place it where this reserved room.
      def y2_title_x
        return nil if scale2.nil?

        (plot.right + tick_label_width(scale2) + 3).round(2)
      end

      def to_h
        { 'width' => width, 'height' => height, 'plot' => plot.to_h,
          'scale' => scale.to_h, 'scale2' => scale2&.to_h, 'colors' => colors,
          'labels' => labels, 'legend' => legend_box&.to_h }
      end

      # ------------------------------------------------------------------
      # Construction
      # ------------------------------------------------------------------

      private

      def degrade(code, detail, data = {})
        @degradations << { code: code, detail: detail, data: data }
      end

      # ONE degradation per chart, not one per label: the collector now publishes these, and a
      # chart of 150 long labels would otherwise fill the document's diagnostics budget and push
      # out every later finding. The first label stands for the rest and the count says how many.
      def truncate_labels(categories)
        cut = []
        shortened = categories.map do |label|
          next label if label.length <= MAX_LABEL_CHARS

          cut << label
          "#{label[0, MAX_LABEL_CHARS - 1]}…"
        end
        unless cut.empty?
          degrade(:chart_label_truncated,
                  "#{cut.length} category label(s) are longer than #{MAX_LABEL_CHARS} characters " \
                  "and were shortened, for example #{cut.first.inspect} — widen the chart or shorten the labels",
                  'count' => cut.length)
        end
        shortened.freeze
      end

      # EXPLICIT > RAMP > PALETTE, per position, on whichever axis the colours run — the
      # categories when `spec.per_category?`, the series otherwise. `ChartSpec` has already
      # validated every explicit colour, so nothing here can meet a string that is not a
      # `#RRGGBB`; a layout that re-checked would be a second opinion about the same rule.
      def resolve_colors
        per_category = spec.per_category?
        count = per_category ? spec.categories.length : spec.series.length
        explicit = per_category ? spec.category_colors : spec.series.map(&:color)

        base =
          if spec.type == :progress
            [Palette::PROGRESS_FILL]
          elsif spec.ramp == :sequential
            Palette.sequential(count)
          elsif spec.type == :diverging_stacked_bar && !per_category
            Palette.diverging(count)
          else
            []
          end

        wrapped = 0
        resolved = (0...[count, 1].max).map do |index|
          next explicit[index] if explicit[index]
          next base[index] if base[index]

          wrapped += 1 if Palette.wrapped?(index + 1)
          Palette.series(index)
        end
        note_wrapped(count) if wrapped.positive?
        resolved.freeze
      end

      # E3. Only when the BUILT-IN palette really repeats: an item that an author's colour
      # covers does not wrap, so a pie of nine categories with nine colours says nothing.
      def note_wrapped(count)
        degrade(:chart_palette_wrapped,
                "#{count} series share #{Palette::SERIES.length} colours, so two of them are " \
                'drawn the same — the legend still tells them apart',
                'count' => count)
      end

      # --- The value domain ---
      #
      # A BAR CHART STARTS AT ZERO. Always, and it is not a preference: the length of a
      # bar is the only thing it encodes, so a bar axis that begins at 40 makes 41 look
      # like nothing and 50 look like ten times it. A line encodes position rather than
      # length, so it may begin where its data does.
      def build_scale(axis)
        low, high = domain(axis)
        return Scale.new(0, 1, 1, [0, 1].freeze).freeze if low.nil?

        low = 0 if zero_based?(axis) && low > 0
        high = 0 if zero_based?(axis) && high < 0
        explicit = explicit_max(axis, high)
        whole = whole_numbers?(axis, explicit)
        return degenerate_scale(low, explicit, whole) if (high - low).abs < Float::EPSILON && explicit.nil?

        high = explicit if explicit
        # A fixed top that equals a CONSTANT series (a line of 5, 5 with `y_max: 5`) leaves no
        # span; the axis then runs from zero to the maximum, as the unbounded constant case
        # does (`degenerate_scale`). `y_max` is positive, so zero is below it.
        low = 0 if explicit && (high - low).abs < Float::EPSILON
        raw = (high - low) / TARGET_TICKS.to_f
        step = explicit ? step_dividing(low, explicit, raw, whole) : nice_step(raw, whole)
        min = (low / step).floor * step
        max = explicit || ((high / step).ceil * step)
        Scale.new(round_tick(min), round_tick(max), round_tick(step), ticks(min, max, step)).freeze
      end

      def zero_based?(axis)
        return true if axis == :y2

        %i[bar stacked_bar progress].include?(spec.type)
      end

      # `y_max:` / `y2_max:` (B6) fixes the TOP of the axis. It never cuts data off: a bound
      # below the largest value is dropped with a degradation, because a bar chopped at the
      # axis edge reads as a smaller bar and that is the one thing an axis must not do.
      def explicit_max(axis, high)
        wanted = axis == :y2 ? spec.y2_max : spec.y_max
        return nil if wanted.nil?
        return wanted if wanted >= high

        degrade(:chart_y_max_ignored,
                "#{axis == :y2 ? 'y2_max' : 'y_max'} #{format_tick(wanted)} is below the largest value " \
                "#{format_tick(high)}, so the axis was not cut — raise it or remove it",
                'axis' => axis.to_s)
        nil
      end

      # With a fixed top, prefer a step that lands ON it: 0/25/50/75 for 75, not 0/20/40/60
      # with the axis ending in the air. Among the steps that divide the span evenly, the one
      # nearest the usual tick count; the plain nice step when none does.
      def step_dividing(low, top, raw, whole = false)
        span = top - low
        magnitude = 10.0**Math.log10(raw.positive? ? raw : 1.0).floor
        candidates = [0.1, 1.0, 10.0].flat_map { |scale| NICE_STEPS.map { |step| step * magnitude * scale } }
        fits = candidates.select do |step|
          count = span / step
          step >= raw / 2 && step <= raw * 2 && (count - count.round).abs < 1e-9 && (!whole || step == step.round)
        end
        fits.min_by { |step| (step - raw).abs } || nice_step(raw, whole)
      end

      # E6. EVERY VALUE ON THIS AXIS IS A WHOLE NUMBER — a count of issues — so a tick at 2.5 or
      # 0.5 reads as half an issue. The axis then steps in whole numbers only, on screen and in
      # the PDF alike, because both read these ticks. A stacked bar's axis carries the SUMS, which
      # are whole when the parts are; a fixed top (`y_max`) counts too. Anything with a fraction
      # in it (a percentage to two places, an average) keeps the usual steps.
      def whole_numbers?(axis, explicit)
        return false if explicit && explicit != explicit.round

        on_axis = spec.series.select { |one| one.axis == axis }
        !on_axis.empty? && on_axis.all? { |one| one.values.compact.all? { |value| value == value.round } }
      end

      def domain(axis)
        return [nil, nil] if spec.empty?
        return [0.0, [spec.values.max, 0.0].max] if spec.family == :pie

        on_axis = spec.series.select { |one| one.axis == axis }
        return [nil, nil] if on_axis.all? { |one| one.values.compact.empty? }

        lows = []
        highs = []
        bars = axis == :y && spec.stacked? ? on_axis.reject(&:line?) : []
        unless bars.empty?
          sums = (0...spec.categories.length).map do |index|
            positive = 0.0
            negative = 0.0
            bars.each do |series|
              value = series.values[index]
              next if value.nil?

              value.negative? ? negative += value : positive += value
            end
            [negative, positive]
          end
          lows << (sums.map(&:first).min || 0.0)
          highs << (sums.map(&:last).max || 0.0)
        end
        (on_axis - bars).each do |series|
          lows << series.min
          highs << series.max
        end
        [lows.compact.min, highs.compact.max]
      end

      # A chart whose values are all the same number still needs an axis. Anchoring it
      # at zero with the value at the top is the reading a bar chart already implies,
      # and it beats an axis from 5 to 5 where every bar has zero length.
      def degenerate_scale(value, _explicit = nil, whole = false)
        return Scale.new(0, 1, 1, [0, 1].freeze).freeze if value.zero?

        step = nice_step(value.abs / TARGET_TICKS.to_f, whole)
        bound = (value.abs / step).ceil * step
        if value.negative?
          Scale.new(round_tick(-bound), 0, round_tick(step), ticks(-bound, 0, step)).freeze
        else
          Scale.new(0, round_tick(bound), round_tick(step), ticks(0, bound, step)).freeze
        end
      end

      # 1 / 2 / 2.5 / 5 / 10 × a power of ten. The textbook set, and the reason `2.5` is
      # in it is quarters: an axis of 0/25/50/75/100 is one people read without effort
      # and 0/20/40/60/80/100 is one they count.
      NICE_STEPS = [1.0, 2.0, 2.5, 5.0, 10.0].freeze

      def nice_step(raw, whole = false)
        return 1.0 if raw <= 0 || !raw.finite?
        return whole_step(raw) if whole

        magnitude = 10.0**Math.log10(raw).floor
        normalised = raw / magnitude
        NICE_STEPS.find { |candidate| normalised <= candidate } * magnitude
      end

      # The nice step that is also a whole number, never below 1: 1, 2, 5, 10, 20, 25, 50 …
      # (2.5 is a whole step only from 25 up).
      def whole_step(raw)
        return 1.0 if raw <= 1

        magnitude = 10.0**Math.log10(raw).floor
        candidates = NICE_STEPS.map { |step| step * magnitude }.select { |step| step == step.round }
        candidates.find { |step| raw <= step } || (10 * magnitude)
      end

      def ticks(min, max, step)
        count = (((max - min) / step) + 1e-9).floor
        (0..count).map { |index| round_tick(min + (index * step)) }.freeze
      end

      # Integers stay integers. `0.0` printed on an axis of issue counts is noise, and
      # `10.000000000000002` is the floating-point artefact every tick generator has to
      # answer for.
      def round_tick(value)
        rounded = value.round(6)
        rounded == rounded.to_i ? rounded.to_i : rounded
      end

      # --- The plot rectangle ---
      #
      # Reserve, then subtract. Each reservation is one named quantity so a reader can
      # follow where a pixel went — and so the falsifier can point at the number it
      # disagrees with.
      def build_plot
        top = PADDING + (spec.title ? line_height(TITLE_FONT) : 0)
        bottom = PADDING
        left = PADDING
        right = PADDING

        if spec.family == :pie
          return build_pie_plot(left, top, right, bottom)
        end

        if spec.type == :progress
          return box(left, top, width - left - right, PROGRESS_BAR_HEIGHT)
        end

        top, bottom = cartesian_vertical_reserve
        right_legend = 0
        if spec.legend
          case legend_position
          when :top
            @legend_box = Box.new(PADDING.round(2), top - legend_block_height.to_f, (width - (2 * PADDING)).round(2),
                                  legend_block_height.round(2)).freeze
          when :right
            right_legend = right_legend_width
            @legend_box = Box.new((width - PADDING - right_legend).round(2), top.round(2), right_legend.round(2),
                                  [legend_entries.length * legend_height, height - top - bottom].min.round(2)).freeze
            right += right_legend + LEGEND_ITEM_GAP
          else
            @legend_box = legend_box_for(:bottom, width - (2 * PADDING), height - PADDING - legend_block_height)
          end
        end

        if spec.horizontal?
          left += category_label_width + axis_title_reserve(spec.y_title)
        else
          left += tick_label_width(scale) + axis_title_reserve(spec.y_title)
          right += tick_label_width(scale2) + axis_title_reserve(spec.y2_title) if scale2
        end

        box(left, top, width - left - right, height - top - bottom)
      end

      # What a CARTESIAN chart reserves above and below its plot, independent of the chart's
      # height — which is what lets `height: auto` ask "how tall is everything that is not
      # the plot" before it has a height. Legend at the bottom or the top takes a row;
      # at the right it takes width, not height.
      def cartesian_vertical_reserve
        top = PADDING + (spec.title ? line_height(TITLE_FONT) : 0)
        bottom = PADDING
        if spec.legend
          top += legend_block_height if legend_position == :top
          bottom += legend_block_height if legend_position == :bottom
        end
        bottom += (spec.horizontal? ? tick_label_height : category_label_height) +
                  axis_title_reserve(spec.x_title)
        [top, bottom]
      end

      def right_legend_width
        widest = legend_entries.map { |label, *| text_width(label, LEGEND_FONT) }.max || 0
        # Capped at the share a pie's own legend gets, so one long label cannot take the plot (E4):
        # a label wider than the column is shortened, with its full text in a tooltip.
        [(LEGEND_SWATCH + LEGEND_GAP + widest).ceil, (width * PIE_LEGEND_WIDTH_RATIO).round].min
      end

      # A pie's legend beside it is the family's convention (`PIE_LEGEND_WIDTH_RATIO`); the
      # author may move it above or below.
      def build_pie_plot(left, top, right, bottom)
        legend_width = 0
        if spec.legend
          case legend_position
          when :top
            @legend_box = Box.new(PADDING.round(2), top.round(2), (width - (2 * PADDING)).round(2),
                                  legend_block_height.round(2)).freeze
            top += legend_block_height
          when :bottom
            @legend_box = legend_box_for(:bottom, width - (2 * PADDING), height - PADDING - legend_block_height)
            bottom += legend_block_height
          else
            legend_width = [right_legend_width + LEGEND_ITEM_GAP, (width * PIE_LEGEND_WIDTH_RATIO).round].min
            @legend_box = Box.new((width - PADDING - legend_width).round(2), top.round(2), legend_width.round(2),
                                  (height - top - PADDING).round(2)).freeze
          end
        end
        box(left, top, width - left - right - legend_width, height - top - bottom)
      end

      public

      # How many legend rows fit when the legend is a column. The rest are summarised, with
      # a degradation, rather than drawn off the bottom of the chart.
      def legend_rows
        return legend_entries.length unless legend_position == :right && legend_box

        [(legend_box.height / legend_height).floor, 1].max
      end

      def legend_overflow
        [legend_entries.length - legend_rows, 0].max
      end

      private

      def note_legend_overflow
        return unless spec.legend

        if legend_plan
          unless legend_plan.hidden.empty?
            degrade(:chart_legend_truncated,
                    "the legend has #{legend_entries.length} entries and room for " \
                    "#{legend_entries.length - legend_plan.hidden.length} in #{LEGEND_MAX_ROWS} rows — the rest are " \
                    'summarised as a count with the full text on hover; use fewer categories or a wider chart',
                    'entries' => legend_entries.length)
          end
        elsif legend_box && legend_overflow.positive?
          degrade(:chart_legend_truncated,
                  "the legend has #{legend_entries.length} entries and room for #{legend_rows - 1} " \
                  'beside the chart — the rest are summarised; use legend_position: bottom or fewer categories',
                  'entries' => legend_entries.length)
        end
        note_legend_shortened
      end

      def note_legend_shortened
        items = if legend_plan then legend_plan.rows.flatten(1).reject(&:marker)
                elsif legend_box then legend_column.first.reject(&:marker)
                else []
                end
        cut = items.count { |item| item.text != item.full }
        return if cut.zero?

        degrade(:chart_legend_label_shortened,
                "#{cut} legend label(s) are wider than the legend and were shortened, with the full text on hover — " \
                'shorten the labels or widen the chart',
                'count' => cut)
      end

      # --- E4: the legend plan ----------------------------------------------------------
      def build_legend_plan
        return nil unless spec.legend && %i[top bottom].include?(legend_position)

        entries = legend_entries
        return nil if entries.empty?

        room = width - (2 * PADDING)
        items = entries.map do |label, fill, stroke|
          LegendItem.new(fit_legend_text(label, room - (2 * LEGEND_PACK_PADDING) - legend_chrome), label, fill, stroke, false)
        end
        rows = pack_legend(items, room)
        hidden = []
        if rows.length > LEGEND_MAX_ROWS
          rows, hidden = cap_legend_rows(rows, room)
          marker = more_item(hidden)
          # A marker wider than a row (a long translation) is cut like any other label.
          marker.text = fit_legend_text(marker.text, room - (2 * LEGEND_PACK_PADDING) - legend_chrome)
          rows.last << marker
        end
        LegendPlan.new(rows.map(&:freeze).freeze, hidden.freeze).freeze
      end

      # A swatch and half a font size: what Chart.js puts before every entry's text.
      def legend_chrome
        LEGEND_SWATCH + (LEGEND_FONT / 2.0)
      end

      public

      def legend_item_width(item)
        legend_chrome + text_width(item.text, LEGEND_FONT)
      end

      private

      def pack_legend(items, room)
        rows = [[]]
        line = 0.0
        items.each do |item|
          width_needed = legend_item_width(item)
          if !rows.last.empty? && line + width_needed + (2 * LEGEND_PACK_PADDING) > room
            rows << []
            line = 0.0
          end
          rows.last << item
          line += width_needed + LEGEND_PACK_PADDING
        end
        rows
      end

      # Past the row limit: keep the first rows, and take entries off the end of the last one
      # until the "+N" fits beside what is left. Returns [kept rows, hidden FULL labels].
      def cap_legend_rows(rows, room)
        kept = rows.first(LEGEND_MAX_ROWS).map(&:dup)
        hidden = rows.drop(LEGEND_MAX_ROWS).flatten(1)
        last = kept.last
        loop do
          marker_width = legend_item_width(more_item(hidden.map(&:full)))
          used = last.sum { |item| legend_item_width(item) + LEGEND_PACK_PADDING }
          # The last real entry may go too, leaving a row of the marker alone: an entry cut to
          # nearly a whole row cannot share it with a "+N".
          break if last.empty? || used + marker_width + (2 * LEGEND_PACK_PADDING) <= room

          hidden.unshift(last.pop)
        end
        [kept, hidden.map(&:full)]
      end

      def fit_legend_text(label, room)
        chars = (room / (LEGEND_FONT * CHAR_WIDTH_RATIO)).floor
        return label if label.length <= chars

        "#{label[0, [chars - 1, 1].max]}…"
      end

      # The "+N" and its tooltip, from the reader's own wording (`spec.more_label` / `more_title`).
      # The tooltip holds EVERY hidden label — the point of a tooltip is that nothing is lost —
      # and `ChartSpec::MAX_CATEGORIES` is what bounds it.
      def more_item(hidden_labels)
        count = hidden_labels.length
        names = hidden_labels.join(', ')
        # BLOCK FORM, because the replacement text is DATA: a hidden label containing `\0`, `\1`
        # or `\\` would otherwise be read by `gsub` as a back-reference and rewritten.
        text = spec.more_label.gsub('%{count}') { count.to_s }
        title = spec.more_title.gsub('%{count}') { count.to_s }.gsub('%{names}') { names }
        LegendItem.new(text, title, nil, nil, true)
      end

      # B4. See AUTO_MIN_HEIGHT.
      def resolve_height
        return spec.height unless spec.auto_height?
        # E4. `height: auto` on a shape with no row per category still grows by the rows the
        # legend wrapped to, so wrapping it never costs the plot its room.
        return spec.height + ((legend_plan&.rows&.length || 1) - 1) * legend_height unless auto_height_applies?

        top, bottom = cartesian_vertical_reserve
        bars = spec.series.count { |one| !one.line? }
        slot = spec.stacked? || bars <= 1 ? AUTO_SLOT : AUTO_GROUPED_SLOT_BASE + (bars * AUTO_GROUPED_SLOT_PER_SERIES)
        wanted = top + bottom + (spec.categories.length * slot)
        clamped = wanted.clamp(AUTO_MIN_HEIGHT, AUTO_MAX_HEIGHT)
        if wanted > AUTO_MAX_HEIGHT
          degrade(:chart_height_clamped,
                  "height: auto wanted #{wanted}px for #{spec.categories.length} categories and was " \
                  "held at #{AUTO_MAX_HEIGHT}px — the bars are thinner, the page is not longer",
                  'wanted' => wanted, 'height' => AUTO_MAX_HEIGHT)
        end
        clamped
      end

      def auto_height_applies?
        spec.horizontal? && spec.family != :pie && spec.type != :progress && !spec.categories.empty?
      end

      # B6. The doughnut's centre text, fitted to the hole. One size, shared by both paths;
      # a text too long for the hole at the smallest legible size is cut, and says so.
      def build_center
        return nil unless spec.type == :doughnut && spec.center_text

        geometry = pie
        room = geometry['inner_radius'] * 2 * CENTER_FILL_RATIO
        text = spec.center_text
        size = [CENTER_FONT_MAX, (room / (text.length * CHAR_WIDTH_RATIO)).floor].min
        if size < CENTER_FONT_MIN
          size = CENTER_FONT_MIN
          fits = [(room / (size * CHAR_WIDTH_RATIO)).floor, 1].max
          if text.length > fits
            degrade(:chart_center_text_shortened,
                    "center_text #{text.inspect} does not fit the hole of a doughnut this size and " \
                    'was shortened — make the chart larger or the text shorter',
                    'text' => text)
            text = "#{text[0, [fits - 1, 1].max]}…"
          end
        end
        { 'text' => text, 'size' => size, 'x' => geometry['cx'], 'y' => geometry['cy'] }.freeze
      end

      def box(x, y, w, h)
        Box.new(x.round(2), y.round(2), [w, 1].max.round(2), [h, 1].max.round(2)).freeze
      end

      def legend_box_for(side, box_width, y)
        Box.new(PADDING.round(2),
                y.round(2),
                [box_width, 1].max.round(2),
                (side == :right ? (height - y - PADDING) : legend_block_height).round(2)).freeze
      end

      def line_height(font_size)
        (font_size * LINE_HEIGHT_RATIO).ceil
      end

      def axis_title_reserve(title)
        title ? line_height(AXIS_TITLE_FONT) : 0
      end

      def tick_label_width(axis_scale = scale)
        axis = axis_scale.equal?(scale2) ? :y2 : :y
        widest = axis_scale.ticks.map { |tick| text_width(tick_label(tick, axis), TICK_FONT) }.max || 0
        (widest + TICK_LENGTH + TICK_GAP).ceil
      end

      def tick_label_height
        line_height(TICK_FONT) + TICK_LENGTH + TICK_GAP
      end

      def category_label_width
        widest = labels.map { |label| text_width(label, LABEL_FONT) }.max || 0
        (widest + TICK_LENGTH + TICK_GAP).ceil
      end

      def category_label_height
        line_height(LABEL_FONT) + TICK_LENGTH + TICK_GAP
      end

      public

      # A tick as it is PRINTED — and both paths print it the same way, which matters
      # more than which way. Chart.js is given this array as literal strings so it
      # cannot apply its own number formatting on top.
      def format_tick(value)
        return value.to_s if value.is_a?(Integer)
        return value.to_i.to_s if value == value.to_i

        format('%.2f', value).sub(/0\z/, '')
      end

      # B5. What a tick on `axis` PRINTS. When a series on that axis was negated to hang
      # below the baseline, the ticks below it are magnitudes: "-30" on a "Closed" bar would
      # read as a negative count of closed issues.
      def tick_label(value, axis = :y)
        absolute = spec.series.any? { |one| one.negated && one.axis == axis }
        format_tick(absolute ? value.abs : value)
      end

      private

      # Bands along the category axis. `BAND_PADDING` is the gap either side of a bar
      # group, as a fraction of the band — 0.12 leaves the bars clearly separated
      # without making a two-category chart look like two isolated columns.
      BAND_PADDING = 0.12

      def build_bands
        count = spec.categories.length
        return [].freeze if count.zero?

        axis = spec.horizontal? ? plot.height : plot.width
        origin = spec.horizontal? ? plot.y : plot.x
        size = axis / count.to_f

        labels.each_with_index.map do |label, index|
          Band.new(index, label, (origin + (index * size)).round(2), size.round(2)).freeze
        end.freeze
      end

      public

      # The drawable width of one bar inside its band. Grouped when several BAR series are
      # not stacked; the full band (minus padding) when they are. A line series takes no
      # share of the band — it is drawn through the band's centre.
      def bar_width
        band_size = bands.first&.size || 0
        usable = band_size * (1 - (2 * BAND_PADDING))
        return usable.round(2) if spec.stacked? || bar_series_count <= 1

        (usable / bar_series_count).round(2)
      end

      def bar_offset(series_index)
        band_size = bands.first&.size || 0
        start = band_size * BAND_PADDING
        return start.round(2) if spec.stacked? || bar_series_count <= 1

        (start + (bar_slot(series_index) * bar_width)).round(2)
      end

      def bar_series_count
        spec.series.count { |one| !one.line? }
      end

      # This series' position among the BAR series, so a line in the middle of the list
      # does not leave a hole in the group.
      def bar_slot(series_index)
        spec.series.first(series_index).count { |one| !one.line? }
      end
    end
  end
end

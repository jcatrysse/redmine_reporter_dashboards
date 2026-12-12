# frozen_string_literal: true

require_relative 'palette'

module RedmineReporterDashboards
  module Charts
    # WHAT THE AUTHOR ASKED FOR — validated, frozen, and containing no markup at all.
    #
    # `{% chart %}` emits no `<canvas>`, no `<svg>` and no `<script>`. It records one of
    # these and drops a `<div data-rd-chart="id">` placeholder, and the OUTPUT BINDING
    # decides later what fills it. That is technical-spec.md §6's hybrid split, and the
    # reason it is worth the indirection is the escaping defect: as long as a tag emits
    # markup, some version of that markup interpolates a value into JavaScript, and the
    # `verification-liquid-js-escaping.md` finding comes back. A tag that emits no markup
    # cannot have that bug.
    #
    # --- WHY THIS LIVES IN `charts/` AND NOT IN `render/charts/` ---
    #
    # §1.1's tree puts it under `render/`. Mechanism E3 (`script/gates/layer_purity.sh`)
    # forbids `liquid/**` from naming `…Dashboards::Render`, and §3.5 puts `charts` on
    # `RenderContext`, which IS the Liquid layer — so the tag that has to build one of
    # these could not name it there. The two halves of the spec disagree; the mechanism
    # wins over the directory listing, and `implementation-plan.md` §Findings F-13
    # records it rather than resolving it silently. Nothing else changes: this file names
    # neither layer, so both may name it.
    #
    # --- SIX TYPES, AND THE SEVENTH IS A DEGRADATION ---
    #
    # §6 names six families from measured use. Anything else is not an error — it is
    # `Degradation(:chart_type_unsupported)` plus the Chart.js path, which re-adds
    # `:javascript` as an essential capability. `supported?` is the whole of that
    # decision, asked once here rather than re-derived by each emitter.
    class ChartSpec
      # The six families. `doughnut` is `pie` with a hole, not a seventh family — it
      # shares every scale, label and legend decision, and splitting it would mean two
      # code paths that must agree about all of them.
      TYPES = %i[bar stacked_bar diverging_stacked_bar line pie doughnut progress].freeze
      FAMILIES = %i[bar stacked_bar diverging_stacked_bar line pie progress].freeze

      ORIENTATIONS = %i[vertical horizontal].freeze

      # Bounds. Not style preferences — an unbounded chart is an unbounded document, and
      # `{% chart %}` is reachable from a template an author edits in a browser.
      MAX_SERIES = 24
      MAX_CATEGORIES = 200
      MIN_SIZE = 40
      MAX_SIZE = 4000
      DEFAULT_WIDTH = 640
      DEFAULT_HEIGHT = 360

      # `height: auto` (B4) is resolved by `ChartLayout` from the category count. The spec
      # only records that it was asked for and carries DEFAULT_HEIGHT as the height every
      # other reader sees, so nothing that predates `auto` can meet a non-Integer.
      AUTO = 'auto'

      LEGEND_POSITIONS = %i[top bottom right].freeze
      KINDS = %i[bar line].freeze
      AXES = %i[y y2].freeze
      RAMPS = %i[sequential].freeze
      CUMULATIVE_UNITS = %i[count percent].freeze

      # The legend's overflow marker (E4): "+3", and the tooltip that carries the full text.
      DEFAULT_MORE_LABEL = '+%{count}'
      DEFAULT_MORE_TITLE = '%{count} more: %{names}'

      # A doughnut's centre holds a number or a short word, not a paragraph. Bounded because
      # it is author text that both renderers draw inside a circle.
      MAX_CENTER_TEXT = 40

      # An axis maximum outside these is not a chart: 1e300 prints 300-digit ticks and 1e-300
      # rounds every tick to 0.
      MIN_AXIS_MAX = 1e-6
      MAX_AXIS_MAX = 1e12

      # A DOM id, and it ends up in an attribute selector and in JSON. Restricted rather
      # than escaped: an id is authored, short, and there is no legitimate reason for one
      # to contain a quote. Escaping would work; refusing is simpler to prove.
      ID_PATTERN = /\A[A-Za-z][A-Za-z0-9_-]{0,63}\z/

      class InvalidSpec < ArgumentError; end

      # One series: a name and its numbers, one per category.
      #
      # `values` may contain nil — a category a series has no number for. nil is not 0:
      # "no data" and "zero" are different findings, and a line chart draws a gap for one
      # and a point on the axis for the other.
      class Series
        attr_reader :label, :key, :values, :color, :kind, :axis, :negated

        # `kind` and `axis` (B2): which mark this series is drawn with and which value axis
        # it reads. nil kind means "whatever the chart's type draws", which `ChartSpec`
        # resolves before anything is frozen, so a drawn series always has both.
        # `negated` (B5): `values` are ALREADY negated, and the flag is what tells a tick, a
        # tooltip and a `<title>` to print the magnitude. Carried so a renderer never has to
        # guess which side of a diverging chart a number was authored on.
        #
        # `key` (E1) is the series' STABLE name — `created`, `closed`, `on_time` — which an
        # author's `colors:`, `line:`, `negate:` and `labels:` match on. `label` is what the
        # legend PRINTS and is translated or renamed, so a name typed in a template must not
        # depend on the reader's language. A series with no key of its own is its label.
        def initialize(label:, values:, color: nil, kind: nil, axis: :y, negated: false, key: nil)
          @label = label.to_s
          @key = (key.nil? || key.to_s.empty? ? label : key).to_s
          @values = Array(values).map { |value| value.nil? ? nil : Float(value) }.freeze
          @color = color&.to_s
          @kind = kind&.to_sym
          @axis = (axis || :y).to_sym
          @negated = negated ? true : false
          freeze
        end

        def line?
          kind == :line
        end

        def y2?
          axis == :y2
        end

        def max
          values.compact.max
        end

        def min
          values.compact.min
        end

        # The number a reader is shown for one of this series' values.
        def shown(value)
          return value if value.nil?

          negated ? value.abs : value
        end

        # Does an author's name mean this series? By key, or by the label as printed.
        def named?(name)
          name == key || name == label
        end

        def with(**changes)
          self.class.new(label: label, key: key, values: values, color: color, kind: kind, axis: axis,
                         negated: negated, **changes)
        end

        def to_h
          out = { 'label' => label, 'values' => values, 'color' => color,
                  'kind' => kind&.to_s, 'axis' => axis.to_s, 'negated' => negated }
          out['key'] = key unless key == label
          out
        end
      end

      attr_reader :id, :type, :orientation, :categories, :series, :title, :x_title,
                  :y_title, :width, :height, :drill_urls, :legend, :unsupported_type,
                  :truncated_categories, :truncated_series, :y2_title, :y_max, :y2_max,
                  :legend_position, :center_text, :ramp, :category_colors, :notes,
                  :more_label, :more_title

      # `unsupported_type` is carried rather than raised. A template asking for a radar
      # chart gets a Chart.js radar chart and a recorded degradation; refusing would turn
      # one unfamiliar type into a failed report.
      #
      # THE OPTIONS BELOW `legend:` ARE ALL OPTIONAL AND ALL VALIDATED HERE (B1-B6), not in
      # the tag: a spec built by anything else (an importer, a spec) meets the same rules.
      # An option that cannot apply — `center_text` on a bar, a second axis on a horizontal
      # chart, a colour that is not a hex code — is DROPPED and recorded in `notes`, which the
      # collector turns into a degradation. Never stored, never half-applied, and never an
      # exception: one bad option must not cost the reader the chart (INV-4).
      #
      # `colors`  { list: [hex-or-nil, …], named: { 'Name' => hex }, ramp: :sequential }
      # `line`, `y2`, `negate`, `cumulative`   arrays of SERIES names
      def initialize(id:, type:, categories:, series:, orientation: :vertical,
                     title: nil, x_title: nil, y_title: nil,
                     width: DEFAULT_WIDTH, height: DEFAULT_HEIGHT,
                     drill_urls: nil, legend: nil,
                     colors: nil, line: nil, y2: nil, negate: nil, cumulative: nil,
                     cumulative_as: nil, cumulative_labels: nil,
                     y_max: nil, y2_max: nil, y2_title: nil, legend_position: nil,
                     center_text: nil, labels: nil, more_label: nil, more_title: nil)
        @notes = []
        # The legend's "+N" and its tooltip (E4), as PATTERNS the layout fills: `%{count}` and
        # `%{names}`. The charts layer names no I18n, so the tag hands in the reader's wording.
        @more_label = presence(more_label) || DEFAULT_MORE_LABEL
        @more_title = presence(more_title) || DEFAULT_MORE_TITLE
        @id = validate_id(id)
        @type, @unsupported_type = resolve_type(type)
        @orientation = ORIENTATIONS.include?(orientation.to_s.to_sym) ? orientation.to_s.to_sym : :vertical

        all_categories = Array(categories).map(&:to_s)
        @truncated_categories = all_categories.length > MAX_CATEGORIES
        @categories = all_categories.first(MAX_CATEGORIES).freeze

        all_series = Array(series)
        @truncated_series = all_series.length > MAX_SERIES
        built = all_series.first(MAX_SERIES).map { |one| normalise_series(one) }
        built = apply_labels(built, labels)
        built = add_cumulative(built, names(cumulative), cumulative_as, cumulative_labels)
        built = apply_kinds_and_axes(built, names(line), names(y2))
        built = apply_negation(built, names(negate))
        @truncated_series ||= built.length > MAX_SERIES
        @series = built.first(MAX_SERIES).freeze

        @title = presence(title)
        @x_title = presence(x_title)
        @y_title = presence(y_title)
        @y2_title = y2? ? presence(y2_title) : nil
        @width = clamp_size(width, DEFAULT_WIDTH)
        @auto_height = height.to_s.strip.downcase == AUTO
        @height = @auto_height ? DEFAULT_HEIGHT : clamp_size(height, DEFAULT_HEIGHT)
        @drill_urls = normalise_drill(drill_urls)
        @y_max = positive_number(y_max, 'y_max')
        @y2_max = y2? ? positive_number(y2_max, 'y2_max') : nil
        note('y2_max', 'y2_max has no effect: no series is on the second axis') if @y2_max.nil? && !y2? && !y2_max.to_s.empty?
        @legend_position = resolve_legend_position(legend_position)
        @center_text = resolve_center_text(center_text)
        @series = resolve_colors(colors)
        drop_empty_slices
        @legend = resolve_legend(legend)
        @notes.freeze
        freeze
      end

      # THE QUESTION BOTH EMITTERS ASK. A supported family can be drawn as SVG with no
      # JavaScript; anything else needs Chart.js and therefore needs `:javascript` to be
      # an essential capability for this document.
      def supported?
        unsupported_type.nil?
      end

      # B4. The height the author asked for was `auto`; the layout resolves it.
      def auto_height?
        @auto_height
      end

      # B2. A second value axis exists only when a line series was put on it.
      def y2?
        series.any?(&:y2?)
      end

      # B2. Bars and lines in one chart.
      def mixed?
        series.map(&:kind).uniq.length > 1
      end

      # B1. THE COLOUR AXIS: categories or series? A pie colours its slices; a single-series
      # bar chart colours its bars when the author gave colours (or a ramp) for them, since
      # "Open, Blocked, Done" in one colour each is what that chart is for. Everything else
      # colours series. Decided here, once, so both renderers and the legend agree.
      def per_category?
        return true if family == :pie

        per_category_candidate? && (!ramp.nil? || category_colors.any?)
      end

      def family
        return :pie if type == :doughnut

        type
      end

      def stacked?
        %i[stacked_bar diverging_stacked_bar].include?(type)
      end

      def horizontal?
        orientation == :horizontal
      end

      # A chart with no categories or no numbers is not an error and not a blank canvas
      # either: `SvgRenderer` draws the frame and an "no data" label, so the reader sees
      # a chart that is empty rather than a hole where a chart should be.
      def empty?
        categories.empty? || series.empty? || series.all? { |one| one.values.compact.empty? }
      end

      # Every number, once. Used by the scale, so nil holes never reach it.
      def values
        series.flat_map(&:values).compact
      end

      def drill_url(series_index, category_index)
        return nil if drill_urls.nil?

        row = drill_urls[series_index]
        row && row[category_index]
      end

      def drill?
        !drill_urls.nil?
      end

      def to_h
        { 'id' => id, 'type' => type.to_s, 'orientation' => orientation.to_s,
          'categories' => categories, 'series' => series.map(&:to_h),
          'title' => title, 'x_title' => x_title, 'y_title' => y_title,
          'width' => width, 'height' => auto_height? ? AUTO : height, 'legend' => legend,
          'y_max' => y_max, 'y2_max' => y2_max, 'y2_title' => y2_title,
          'legend_position' => legend_position&.to_s, 'center_text' => center_text,
          'ramp' => ramp&.to_s, 'category_colors' => category_colors }
      end

      private

      # A PIE'S LEGEND KEYS ON CATEGORIES, NOT SERIES, and this defaulted wrongly on its
      # first run: a pie has ONE series, so "show the legend when there is more than one
      # series" hid it, and the chart came out as three unlabelled coloured wedges —
      # meaning carried by colour alone, which is exactly what FR-76 forbids. Caught by
      # rendering one and looking at it.
      #
      # A progress bar has one number and prints it as text, so it needs no legend at
      # all; giving it one would label a single blue bar "blue".
      def default_legend
        return @categories.length > 1 if family == :pie
        return false if @type == :progress
        return false if per_category?

        @series.length > 1
      end

      # ONE CODE, `chart_option_ignored`, told apart by DATA. `Diagnostics` counts two
      # degradations as one when their code and data match and keeps the first one's prose, so
      # a note whose data is only the chart id would swallow every later one: an author with
      # three wrong options would be told about the first. `option` names the parameter and
      # `value` the thing it was given (cut short), so each distinct problem is its own line.
      def note(option, detail, value = nil)
        data = { 'id' => id, 'option' => option.to_s }
        data['value'] = value.to_s[0, 40] unless value.nil?
        @notes << { code: :chart_option_ignored, detail: detail, data: data.freeze }.freeze
      end

      def names(value)
        Array(value).map { |name| name.to_s.strip }.reject(&:empty?).uniq
      end

      # A single-series bar chart is the one place a colour list can mean "one colour per
      # bar" — see `per_category?`.
      def per_category_candidate?
        %i[bar stacked_bar].include?(type) && series.length == 1 && series.first.kind == :bar
      end

      # --- E1 ----------------------------------------------------------------------------
      #
      # `labels: "created=Created, closed=Done"` renames series for the legend and the tooltips.
      # The name on the left is a KEY (or a label as printed), never a translated word; a name
      # that matches no series is recorded, and a rename never changes what `colors:`, `line:` or
      # `negate:` match on, because those read the key.
      def apply_labels(list, renames)
        return list if renames.nil? || renames.empty?

        renames = renames.to_h.each_with_object({}) { |(name, text), out| out[name.to_s.strip] = text.to_s.strip }
        renames.each_key do |name|
          note('labels', "labels: no series is named #{name[0, 40].inspect}", name) if list.none? { |one| one.named?(name) }
        end
        list.map do |one|
          name = renames.keys.find { |candidate| one.named?(candidate) }
          text = name && renames[name]
          text.nil? || text.empty? ? one : one.with(label: text)
        end
      end

      # --- E7 ----------------------------------------------------------------------------
      #
      # A PIE HAS NO SLICE FOR NOTHING. A category whose value is 0 (or missing) draws no
      # slice, and a legend entry for a slice that is not there is a question with no answer —
      # so it goes from the legend too. Done AFTER the colours are resolved, so a positional
      # `colors:` list still means "the Nth category of the data" and one empty category in the
      # middle does not repaint the others.
      def drop_empty_slices
        return unless family == :pie && !series.empty?

        keep = categories.each_index.select do |index|
          value = series.first.values[index]
          !value.nil? && !value.zero?
        end
        return if keep.length == categories.length

        @categories = categories.values_at(*keep).freeze
        @category_colors = category_colors.values_at(*keep).freeze
        @series = series.map { |one| one.with(values: one.values.values_at(*keep)) }.freeze
        @drill_urls = drill_urls&.map { |row| row.values_at(*keep).freeze }&.freeze
      end

      # --- B2 --------------------------------------------------------------------------
      #
      # Mixed kinds and a second axis are drawn on a VERTICAL cartesian chart only. A bar
      # chart on its side with a line across it has no reading convention and Chart.js and
      # the SVG would each invent one, so the options are dropped with a note instead. The
      # same goes for the pie and progress families, which have no axes to put a series on.
      def combinable?
        orientation == :vertical && !%i[pie doughnut progress].include?(type)
      end

      def refuse_combination(option)
        note(option,
             "#{option} was ignored: bars with lines, a second axis and running totals are " \
             'drawn on vertical bar and line charts only')
      end

      def default_kind
        type == :line ? :line : :bar
      end

      # `cumulative: Name` APPENDS a line series holding the running total of `Name`, and
      # leaves `Name` where it is — a Pareto chart is the counts AND their running share.
      # A missing period carries the total forward (a curve does not dip because a week had
      # no data); periods before the first value stay empty. As a percentage the total is the
      # sum of the source, and the line goes on the second axis, because a percentage cannot
      # share an axis with the counts it is a share of.
      def add_cumulative(list, wanted, unit, labels)
        return list if wanted.empty?

        unit = unit.to_s.strip.empty? ? :count : unit.to_s.strip.downcase.to_sym
        unless CUMULATIVE_UNITS.include?(unit)
          note('cumulative_as', "cumulative_as: #{unit.to_s[0, 20].inspect} is not count or percent; using count", unit)
          unit = :count
        end
        unless combinable?
          refuse_combination('cumulative')
          return list
        end

        labels = labels.respond_to?(:to_h) ? labels.to_h.transform_keys(&:to_s) : {}
        derived = wanted.filter_map do |name|
          source = list.find { |one| one.named?(name) }
          if source.nil?
            note('cumulative', "cumulative: no series is named #{name[0, 40].inspect}", name)
            next
          end

          cumulative_series(source, unit, labels[name])
        end
        list + derived
      end

      def cumulative_series(source, unit, label)
        running = 0.0
        started = false
        totals = source.values.map do |value|
          unless value.nil?
            running += value
            started = true
          end
          started ? running : nil
        end
        total = running
        if unit == :percent
          if total.zero?
            note('cumulative_as', "cumulative_as: percent of #{source.label[0, 40].inspect} has no total to divide by", source.label)
            totals = totals.map { nil }
          else
            totals = totals.map { |value| value.nil? ? nil : (value / total * 100).round(2) }
          end
        end
        fallback = unit == :percent ? "Cumulative #{source.label} (%)" : "Cumulative #{source.label}"
        # The KEY is English and built from the source's key, so `y2: "Cumulative created"` keeps
        # working in a language whose running-total label is something else.
        key = unit == :percent ? "Cumulative #{source.key} (%)" : "Cumulative #{source.key}"
        Series.new(label: presence(label) || fallback, key: key, values: totals, kind: :line,
                   axis: unit == :percent ? :y2 : :y)
      end

      def apply_kinds_and_axes(list, line_names, y2_names)
        unknown = (line_names + y2_names).uniq.reject { |name| list.any? { |one| one.named?(name) } }
        unknown.each { |name| note('line/y2', "line:/y2: no series is named #{name[0, 40].inspect}", name) }
        refuse_combination('line/y2') if !combinable? && (line_names + y2_names).any? { |name| list.any? { |one| one.named?(name) } }

        list.map do |one|
          if !combinable?
            next one.with(kind: default_kind, axis: :y)
          end

          kind = one.kind == :line || line_names.any? { |name| one.named?(name) } ? :line : default_kind
          axis = one.y2? || y2_names.any? { |name| one.named?(name) } ? :y2 : :y
          if axis == :y2 && kind != :line
            note('y2', "y2: #{one.label[0, 40].inspect} is a bar series — only lines go on the second axis", one.label)
            axis = :y
          end
          one.with(kind: kind, axis: axis)
        end
      end

      # --- B5 ----------------------------------------------------------------------------
      def apply_negation(list, wanted)
        wanted.reject { |name| list.any? { |one| one.named?(name) } }.each do |name|
          note('negate', "negate: no series is named #{name[0, 40].inspect}", name)
        end
        list.map do |one|
          next one unless wanted.any? { |name| one.named?(name) }

          one.with(values: one.values.map { |value| value.nil? || value.zero? ? value : -value },
                   negated: true)
        end
      end

      # B6. An axis bound is a positive number or it is not applied.
      def positive_number(value, name)
        return nil if value.nil? || value.to_s.strip.empty?

        number = begin
          Float(value)
        rescue ArgumentError, TypeError
          nil
        end
        return number if number && number.finite? && number >= MIN_AXIS_MAX && number <= MAX_AXIS_MAX

        note(name, "#{name}: #{value.to_s[0, 20].inspect} is not a number between #{MIN_AXIS_MAX} and #{MAX_AXIS_MAX.to_i}", value)
        nil
      end

      def resolve_legend_position(value)
        return nil if value.nil? || value.to_s.strip.empty?

        candidate = value.to_s.strip.downcase.to_sym
        return candidate if LEGEND_POSITIONS.include?(candidate)

        note('legend_position',
             "legend_position: #{value.to_s[0, 20].inspect} is not one of #{LEGEND_POSITIONS.join(', ')}", value)
        nil
      end

      def resolve_center_text(value)
        text = presence(value.to_s.gsub(/[[:cntrl:]]/, ' ').strip)
        return nil if text.nil?

        unless type == :doughnut
          note('center_text', 'center_text was ignored: only a doughnut has a centre')
          return nil
        end
        return text if text.length <= MAX_CENTER_TEXT

        note('center_text', "center_text was cut to #{MAX_CENTER_TEXT} characters")
        text[0, MAX_CENTER_TEXT]
      end

      # --- B1 ----------------------------------------------------------------------------
      #
      # EXPLICIT BEATS RAMP BEATS PALETTE. Everything the author wrote is validated through
      # `Palette.normalize_hex`; what does not parse is dropped with a note, never defaulted
      # to black (the `hex_color` filter's rule for the same reason). Names are matched
      # exactly, after trimming, against series labels — and, where the colours are per
      # category, against category labels.
      def resolve_colors(colors)
        @ramp = nil
        @category_colors = Array.new(categories.length).freeze
        return series if colors.nil? || colors.empty?

        @ramp = resolve_ramp(colors[:ramp] || colors['ramp'])
        list = Array(colors[:list] || colors['list']).map { |value| checked_hex(value) }
        named = (colors[:named] || colors['named'] || {}).each_with_object({}) do |(name, value), out|
          hex = checked_hex(value)
          out[name.to_s.strip] = hex if hex
        end

        by_category = family == :pie || per_category_candidate?
        category_colors = Array.new(categories.length)
        series_colors = Array.new(series.length)

        # ONE colour for a one-series bar chart means that series, not "the first bar".
        positional_to_series = per_category_candidate? && family != :pie && list.compact.length == 1 && @ramp.nil?
        target = by_category && !positional_to_series ? category_colors : series_colors
        # E3. MORE COLOURS THAN ITEMS IS NOT A MISTAKE — production data changes, and a palette
        # written for seven categories must not start complaining on the week there are six; the
        # extras are unused, silently. FEWER colours than items CYCLE (not fall back to the
        # built-in palette, which would mix two colour schemes in one chart), with one record.
        # A ramp keeps its own say over the items the list does not name. ONE colour does not repeat
        # (every slice the same colour is no chart): it colours the first item, the rest keep the palette.
        if list.compact.length >= 2 && list.length < target.length && @ramp.nil?
          note('colors', "colors: #{list.length} colours for #{target.length} items; the list repeats", list.length)
          list = Array.new(target.length) { |index| list[index % list.length] }
        end
        list.each_with_index { |hex, index| target[index] = hex if hex && index < target.length }

        named.each do |name, hex|
          matched = false
          if by_category
            categories.each_index.select { |index| categories[index] == name }.each do |index|
              category_colors[index] = hex
              matched = true
            end
          end
          if !matched && family != :pie
            series.each_index.select { |index| series[index].named?(name) }.each do |index|
              series_colors[index] = hex
              matched = true
            end
          end
          note('colors', "colors: #{name[0, 40].inspect} matches no series or category", name) unless matched
        end

        @category_colors = category_colors.freeze
        series.each_with_index.map do |one, index|
          series_colors[index] ? one.with(color: series_colors[index]) : one
        end.freeze
      end

      def checked_hex(value)
        return nil if value.nil? || value.to_s.strip.empty?

        hex = Palette.normalize_hex(value)
        note('colors', "colors: #{value.to_s[0, 20].inspect} is not a #rgb or #rrggbb colour", value) if hex.nil?
        hex
      end

      def resolve_ramp(value)
        return nil if value.nil? || value.to_s.strip.empty?

        candidate = value.to_s.strip.downcase.to_sym
        return candidate if RAMPS.include?(candidate)

        note('ramp', "ramp: #{value.to_s[0, 20].inspect} is not one of #{RAMPS.join(', ')}", value)
        nil
      end

      # A legend on a per-category bar chart would label ONE series, and the categories are
      # already named on the axis — so it is off, and a request for it is noted, not obeyed.
      def resolve_legend(value)
        return default_legend if value.nil?
        if value && per_category? && family != :pie
          note('legend', 'legend was ignored: the bars are coloured per category and labelled on the axis')
          return false
        end

        !!value
      end

      def validate_id(value)
        candidate = value.to_s
        return candidate if ID_PATTERN.match?(candidate)

        raise InvalidSpec,
              "chart id #{value.inspect} must match #{ID_PATTERN.source} — it becomes a DOM " \
              'id and a JSON key, and an id that needs escaping is an id worth refusing'
      end

      # Returns [drawn_type, unsupported_original]. An unknown type still draws — as a
      # bar, which is the least misleading default — and carries the original name so the
      # degradation can say what was asked for.
      def resolve_type(value)
        candidate = value.to_s.downcase.to_sym
        return [candidate, nil] if TYPES.include?(candidate)

        [:bar, candidate]
      end

      def normalise_series(one)
        return one if one.is_a?(Series)
        return Series.new(**symbolize(one)) if one.is_a?(Hash)

        raise InvalidSpec, "a series must be a Series or a Hash, got #{one.class}"
      end

      def symbolize(hash)
        hash.each_with_object({}) { |(key, value), out| out[key.to_sym] = value }
             .slice(:label, :key, :values, :color, :kind, :axis)
      end

      # `drill_urls[series_index][category_index]`, aligned with `series` and
      # `categories`. Ragged input is padded with nil rather than rejected: the
      # aggregator emits a URL per bucket and a chart may have fewer buckets than
      # series slots, and a missing URL means "no link here", never an exception in
      # the middle of a render.
      def normalise_drill(urls)
        return nil if urls.nil?

        Array(urls).map { |row| Array(row).map { |url| presence(url) }.freeze }.freeze
      end

      def presence(value)
        text = value.to_s
        text.empty? ? nil : text
      end

      def clamp_size(value, fallback)
        number = Integer(value)
        return fallback if number <= 0

        number.clamp(MIN_SIZE, MAX_SIZE)
      rescue TypeError, ArgumentError
        fallback
      end
    end
  end
end

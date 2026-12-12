# frozen_string_literal: true

require 'json'
require 'rexml/document'
require_relative '../spec_helper'
require_relative '../../lib/redmine_reporter_dashboards/charts'

# CHART POLISH (build E, 2026-12): series keys and renames, colour-list length, legends that
# wrap, the x-axis title clear of a legend, whole-number axes, and pies without empty slices.
# Each section names the item (E1-E7) and, where it changes the drawing, asserts BOTH renderers
# against the one layout: the SVG and the Chart.js payload.
RSpec.describe 'chart polish' do
  Polish = RedmineReporterDashboards::Charts unless defined?(Polish)

  def build(overrides = {})
    Polish::ChartSpec.new(**{ id: 'p', type: :bar, categories: %w[W01 W02 W03],
                              series: [{ label: 'Created', values: [12, 15, 9] },
                                       { label: 'Closed', values: [8, 12, 13] }] }.merge(overrides))
  end

  def layout_of(spec)
    Polish::ChartLayout.for(spec)
  end

  def svg_of(spec)
    Polish::SvgRenderer.render(spec)
  end

  def payload_of(spec, output: :html)
    Polish::ChartjsEmitter.new(layout_of(spec), output: output).config
  end

  def codes(layout)
    layout.degradations.map { |entry| entry[:code] }
  end

  def seven(overrides = {})
    names = ['Open', 'In progress', 'Waiting for customer', 'Resolved', 'Closed', 'Rejected', 'Duplicate']
    build({ type: :doughnut, categories: names,
            series: [{ label: 'Issues', values: [9, 7, 5, 4, 3, 2, 1] }], legend_position: :bottom }.merge(overrides))
  end

  # ===================================================================================
  # E1 — a series has a stable KEY and a printed LABEL
  # ===================================================================================
  describe 'E1 series keys and labels' do
    it 'matches colors:, line:, negate: on the KEY, whatever the legend says' do
      spec = build(series: [{ label: 'Aangemaakt', key: 'created', values: [3, 4, 5] },
                            { label: 'Gesloten', key: 'closed', values: [1, 2, 3] }],
                   colors: { named: { 'created' => '#112233' } }, line: ['closed'], negate: ['closed'])

      expect(spec.series.map(&:color)).to eq(['#112233', nil])
      expect(spec.series.map(&:kind)).to eq(%i[bar line])
      expect(spec.series.last.negated).to be(true)
      expect(spec.notes).to be_empty
    end

    it 'still matches the label as printed, so an author who typed the label is not broken' do
      spec = build(series: [{ label: 'Aangemaakt', key: 'created', values: [3, 4, 5] }],
                   colors: { named: { 'Aangemaakt' => '#112233' } })

      expect(spec.series.first.color).to eq('#112233')
    end

    it 'renames series with labels:, by key, and keeps the key' do
      spec = build(labels: { 'created' => 'Raised', 'Closed' => 'Done' },
                   series: [{ label: 'Created', key: 'created', values: [3, 4, 5] },
                            { label: 'Closed', values: [1, 2, 3] }])

      expect(spec.series.map(&:label)).to eq(%w[Raised Done])
      expect(spec.series.map(&:key)).to eq(%w[created Closed])
      expect(svg_of(spec)).to include('>Raised</text>', '>Done</text>')
      expect(payload_of(spec)['data']['datasets'].map { |set| set['label'] }).to eq(%w[Raised Done])
    end

    it 'records a rename that names no series, and still draws the chart' do
      spec = build(labels: { 'nope' => 'Whatever' })

      expect(spec.notes.map { |note| note[:data]['option'] }).to eq(['labels'])
      expect(spec.series.map(&:label)).to eq(%w[Created Closed])
    end

    it 'escapes a hostile rename in both outputs' do
      spec = build(labels: { 'Created' => '</text><script>alert(1)</script>' })

      expect(svg_of(spec)).not_to include('<script')
      expect(Polish::ChartjsEmitter.emit(spec)).not_to match(/<script>alert/)
    end

    it 'names a derived running total from its source key, so y2: keeps working in any language' do
      spec = build(series: [{ label: 'Aangemaakt', key: 'created', values: [3, 4, 5] }],
                   cumulative: ['created'], cumulative_labels: { 'created' => 'Aangemaakt cumulatief' },
                   y2: ['Cumulative created'], cumulative_as: 'percent')

      expect(spec.series.last.label).to eq('Aangemaakt cumulatief')
      expect(spec.series.last.key).to eq('Cumulative created (%)')
      expect(spec.series.last.axis).to eq(:y2)
    end
  end

  # ===================================================================================
  # E3 — the colour list may be longer or shorter than the items
  # ===================================================================================
  describe 'E3 colour list length' do
    let(:nine) { (1..9).map { |index| "C#{index}" } }
    let(:nine_colours) { (1..9).map { |index| format('#%02X%02X%02X', index * 20, index * 10, index * 5) } }

    def pie(categories, colours)
      build(type: :pie, categories: categories,
            series: [{ label: 'n', values: Array.new(categories.length) { |index| index + 1 }.map(&:to_f) }],
            colors: { list: colours, named: {} })
    end

    it 'does not call the palette wrapped when every one of nine slices has its own colour' do
      layout = layout_of(pie(nine, nine_colours))

      expect(codes(layout)).not_to include(:chart_palette_wrapped)
      expect(layout.colors).to eq(nine_colours)
    end

    it 'still says so when the built-in palette really wraps' do
      expect(codes(layout_of(pie(nine, [])))).to include(:chart_palette_wrapped)
      # Colours for the first seven only: slices 8 and 9 do wrap onto the built-in palette.
      expect(codes(layout_of(pie(nine, nine_colours.first(8))))).not_to include(:chart_palette_wrapped)
    end

    it 'takes more colours than items without a word, and uses the first ones' do
      spec = pie(%w[a b], %w[#111111 #222222 #333333 #444444])

      expect(spec.notes).to be_empty
      expect(spec.category_colors).to eq(%w[#111111 #222222])
    end

    it 'cycles a shorter list, with ONE record' do
      spec = pie(%w[a b c d e], %w[#111111 #222222])

      expect(spec.category_colors).to eq(%w[#111111 #222222 #111111 #222222 #111111])
      expect(spec.notes.length).to eq(1)
      expect(spec.notes.first[:code]).to eq(:chart_option_ignored)
      expect(spec.notes.first[:detail]).to match(/2 colours for 5 items/)
    end

    it 'cycles series colours too, and the cycle reaches the SVG and the Chart.js payload alike' do
      spec = build(series: (1..3).map { |i| { label: "s#{i}", values: [i, i, i] } }, colors: { list: %w[#111111 #222222] })
      svg = svg_of(spec)

      expect(spec.series.map(&:color)).to eq(%w[#111111 #222222 #111111])
      expect(svg.scan('fill="#111111"').length).to be >= 2
      expect(payload_of(spec)['data']['datasets'].map { |set| set['backgroundColor'] }).to eq(%w[#111111 #222222 #111111])
    end

    it 'does not repeat ONE colour over everything: it colours the first item and the rest keep the palette' do
      spec = build(type: :stacked_bar, series: (1..3).map { |i| { label: "s#{i}", values: [i] } }, colors: { list: %w[#112233] })

      expect(spec.series.map(&:color)).to eq(['#112233', nil, nil])
      expect(spec.notes).to be_empty
    end

    it 'leaves a ramp in charge of the items the list does not name' do
      spec = build(type: :bar, series: [{ label: 'n', values: [1, 2, 3] }], colors: { list: %w[#111111 #222222], ramp: 'sequential' })

      expect(spec.notes).to be_empty
      expect(spec.category_colors).to eq(['#111111', '#222222', nil])
    end
  end

  # ===================================================================================
  # E4 — a legend that does not fit wraps, and says so when it cannot
  # ===================================================================================
  describe 'E4 legends that do not fit' do
    it 'wraps a seven-entry doughnut legend at the bottom onto rows and draws every entry' do
      spec = seven(width: 360)
      layout = layout_of(spec)
      svg = svg_of(spec)

      expect(layout.legend_plan.rows.length).to be > 1
      expect(layout.legend_plan.rows.flatten(1).map(&:full)).to eq(spec.categories)
      spec.categories.each { |name| expect(svg).to include(">#{name}</text>") }
      expect(layout.legend_box.height).to eq(layout.legend_height * layout.legend_plan.rows.length)
    end

    it 'gives Chart.js the room of ALL the rows, not one: five of seven entries was the defect' do
      spec = seven(width: 360)
      layout = layout_of(spec)
      options = payload_of(spec)['options']['plugins']['legend']

      expect(options['maxHeight']).to eq(layout.legend_block_height)
      expect(options['maxHeight']).to be > layout.legend_height
    end

    it 'keeps a legend that fits on ONE row exactly as before' do
      spec = build(legend_position: :bottom)
      layout = layout_of(spec)

      expect(layout.legend_plan.rows.length).to eq(1)
      expect(layout.legend_block_height).to eq(layout.legend_height)
      expect(payload_of(spec)).not_to have_key('legend')
    end

    it 'grows a height: auto chart by the rows the legend wrapped to, and a fixed height keeps its size' do
      narrow = seven(width: 360, height: 'auto')
      fixed = seven(width: 360, height: 360)
      wide = seven(width: 1200, height: 'auto')

      expect(layout_of(narrow).height).to eq(Polish::ChartSpec::DEFAULT_HEIGHT +
                                             ((layout_of(narrow).legend_plan.rows.length - 1) * layout_of(narrow).legend_height))
      expect(layout_of(fixed).height).to eq(360)
      expect(layout_of(wide).height).to eq(Polish::ChartSpec::DEFAULT_HEIGHT)
      expect(svg_of(narrow)).to include(%(height="#{layout_of(narrow).height}"))
    end

    it 'shows "+N" ONLY at the hard limit, with the full text of what is hidden in a tooltip' do
      names = (1..40).map { |index| "Category number #{index}" }
      spec = build(type: :doughnut, categories: names, series: [{ label: 'n', values: names.each_index.map { |i| i + 1 } }],
                   legend_position: :bottom, width: 420)
      layout = layout_of(spec)
      marker = layout.legend_plan.rows.last.last

      expect(layout.legend_plan.rows.length).to eq(Polish::ChartLayout::LEGEND_MAX_ROWS)
      expect(marker.marker).to be(true)
      expect(marker.text).to eq("+#{layout.legend_plan.hidden.length}")
      expect(marker.full).to include(layout.legend_plan.hidden.first, layout.legend_plan.hidden.last)
      expect(svg_of(spec)).to include("<title>#{marker.full}</title>")
      expect(codes(layout)).to include(:chart_legend_truncated)
      expect(payload_of(spec)['legend']).to include('more' => marker.text, 'shown' => names.length - layout.legend_plan.hidden.length)
    end

    it 'prints a hidden label that looks like a back-reference exactly as written' do
      # At the END, because the labels that do not fit are the last ones.
      names = (1..40).map { |index| "Category number #{index}" } + ['\\0 first', '\\1 second', 'tail \\\\ end']
      spec = build(type: :doughnut, categories: names, series: [{ label: 'n', values: names.each_index.map { |i| i + 1 } }],
                   legend_position: :bottom, width: 420)
      marker = layout_of(spec).legend_plan.rows.last.last

      expect(marker.full).to include('\\0 first', '\\1 second', 'tail \\\\ end')
      hidden = layout_of(spec).legend_plan.hidden
      expect(marker.full).to eq("#{hidden.length} more: #{hidden.join(', ')}")
    end

    it 'moves a nearly full-width last entry into the "+N" instead of pushing the marker off the chart' do
      width = 300
      room = width - (2 * Polish::ChartLayout::PADDING)
      short = (1..3).flat_map { |row| ["R#{row}a #{'x' * 40}", "R#{row}b #{'x' * 40}"] }
      huge = 'H' * 200
      names = short + [huge] + (1..6).map { |index| "tail #{index}" }
      spec = build(type: :doughnut, categories: names, series: [{ label: 'n', values: names.each_index.map { |i| i + 1 } }],
                   legend_position: :bottom, width: width)
      layout = layout_of(spec)

      layout.legend_plan.rows.each do |row|
        used = row.sum { |item| layout.legend_item_width(item) + Polish::ChartLayout::LEGEND_PACK_PADDING }
        expect(used + Polish::ChartLayout::LEGEND_PACK_PADDING).to be <= room + 0.01, row.map(&:text).inspect
      end
      expect(layout.legend_plan.hidden).to include(huge)
      expect(layout.legend_plan.rows.last.last.marker).to be(true)
    end

    it 'uses the reader\'s wording for the marker and its tooltip' do
      names = (1..40).map { |index| "Category number #{index}" }
      spec = build(type: :doughnut, categories: names, series: [{ label: 'n', values: names.each_index.map { |i| i + 1 } }],
                   legend_position: :bottom, width: 420, more_label: '(%{count} meer)', more_title: 'nog %{count}: %{names}')
      marker = layout_of(spec).legend_plan.rows.last.last

      expect(marker.text).to match(/\A\(\d+ meer\)\z/)
      expect(marker.full).to start_with('nog ')
    end

    it 'shortens ONE label wider than a whole row, and keeps the whole text in a tooltip' do
      long = 'A very long category name that cannot possibly fit on one legend row of a small chart ' * 2
      spec = build(type: :doughnut, categories: [long, 'b'], series: [{ label: 'n', values: [1, 2] }],
                   legend_position: :bottom, width: 300)
      layout = layout_of(spec)
      item = layout.legend_plan.rows.flatten(1).first

      expect(item.text.length).to be < long.length
      expect(item.text).to end_with('…')
      expect(item.full).to eq(long)
      expect(svg_of(spec)).to include("<title>#{long}</title>")
      expect(codes(layout)).to include(:chart_legend_label_shortened)
      expect(payload_of(spec)['legend']['shortened']).to eq(long => item.text)
    end

    it 'does not cut a pie\'s labels at the axis limit: the legend is the only place they are drawn, and it has its own rule' do
      long = 'Waiting for customer feedback from the other side'
      spec = build(type: :doughnut, categories: [long, 'b'], series: [{ label: 'n', values: [1, 2] }], legend_position: :bottom)
      layout = layout_of(spec)

      expect(layout.labels).to eq([long, 'b'])
      expect(payload_of(spec)['data']['labels']).to eq([long, 'b'])
      expect(codes(layout)).not_to include(:chart_label_truncated)
    end

    it 'never draws a legend entry past the right edge of the chart' do
      spec = seven(width: 360)
      doc = REXML::Document.new(svg_of(spec))
      layout = layout_of(spec)
      right_edge = layout.legend_box.right

      REXML::XPath.match(doc, '//text').each do |node|
        next unless node.attributes['font-size'] == Polish::ChartLayout::LEGEND_FONT.to_s
        next unless node.attributes['y'].to_f >= layout.legend_box.y

        right = node.attributes['x'].to_f + layout.text_width(node.texts.map(&:value).join, Polish::ChartLayout::LEGEND_FONT)
        expect(right).to be <= right_edge + 6, "#{node.texts.first} ends at #{right}, the legend at #{right_edge}"
      end
    end

    it 'ends every row inside the legend box at any width, because the SVG advances as the packer budgeted' do
      [600, 1200].each do |width|
        names = (1..40).map { |index| "aaa#{index}" }
        spec = build(type: :doughnut, categories: names, series: [{ label: 'n', values: names.each_index.map { |i| i + 1 } }],
                     legend_position: :bottom, width: width)
        layout = layout_of(spec)
        doc = REXML::Document.new(svg_of(spec))
        REXML::XPath.match(doc, '//text').each do |node|
          next unless node.attributes['font-size'] == Polish::ChartLayout::LEGEND_FONT.to_s && node.attributes['y'].to_f >= layout.legend_box.y

          text = node.texts.map(&:value).join
          expect(node.attributes['x'].to_f + layout.text_width(text, Polish::ChartLayout::LEGEND_FONT)).to be <= layout.legend_box.right,
                                                                                                    "#{text} at #{width}"
        end
      end
    end

    it 'shortens a long label in a legend BESIDE the chart too, with the full text in a tooltip' do
      long = 'A rather long category name for a legend column ' * 2
      spec = build(type: :pie, categories: [long, 'b', 'c'], series: [{ label: 'n', values: [1, 2, 3] }], legend_position: :right)
      layout = layout_of(spec)
      item = layout.legend_column.first.first

      expect(item.text).to end_with('…')
      expect(layout.legend_box.width).to be <= (spec.width * Polish::ChartLayout::PIE_LEGEND_WIDTH_RATIO).round
      expect(svg_of(spec)).to include("<title>#{long}</title>")
    end
  end

  # ===================================================================================
  # E5 — the x-axis title and a bottom legend never overlap
  # ===================================================================================
  describe 'E5 x-axis title clear of the legend' do
    def title_and_legend(spec)
      doc = REXML::Document.new(svg_of(spec))
      title = REXML::XPath.match(doc, '//text').find { |node| node.texts.map(&:value).join == 'Issues' }
      [title.attributes['y'].to_f, layout_of(spec).legend_box]
    end

    it 'puts the descenders of the title above the first legend row, vertical or horizontal' do
      %i[vertical horizontal].each do |orientation|
        spec = build(type: :stacked_bar, orientation: orientation, x_title: 'Issues', legend_position: :bottom)
        baseline, box = title_and_legend(spec)

        expect(baseline + (Polish::ChartLayout::AXIS_TITLE_FONT * 0.25)).to be < box.y, orientation.to_s
      end
    end

    it 'keeps it clear when the legend wraps to several rows, and the plot never reaches into either' do
      spec = seven(type: :stacked_bar, width: 360, x_title: 'Issues', height: 'auto',
                   categories: %w[a b], series: seven.categories.map { |name| { label: name, values: [3, 4] } })
      baseline, box = title_and_legend(spec)
      layout = layout_of(spec)

      expect(layout.legend_plan.rows.length).to be > 1
      expect(baseline + 3).to be < box.y
      expect(layout.plot.bottom).to be < baseline - Polish::ChartLayout::AXIS_TITLE_FONT * 0.6
    end

    it 'does not move the title when there is no bottom legend' do
      spec = build(x_title: 'Issues', legend_position: :top)
      layout = layout_of(spec)

      expect(layout.x_title_y).to be > layout.plot.bottom
      expect(layout.x_title_y).to be < layout.height - Polish::ChartLayout::PADDING
    end
  end

  # ===================================================================================
  # E6 — an axis of counts has whole-number ticks only
  # ===================================================================================
  describe 'E6 count axes' do
    def ticks(spec)
      layout_of(spec).scale.ticks
    end

    [[1, 2], [2], [0, 1], [3, 1, 2], [12, 4], [7, 9, 4], [13], [1, 1]].each do |values|
      it "uses whole ticks only for the counts #{values.inspect}" do
        spec = build(series: [{ label: 'n', values: values }])

        expect(ticks(spec)).to all(satisfy { |tick| tick == tick.round })
        expect(ticks(spec).last).to be >= values.max
      end
    end

    it 'has whole ticks in the Chart.js contract and its printed labels, which is what the PDF prints too' do
      spec = build(series: [{ label: 'n', values: [2, 1, 2] }])
      axis = payload_of(spec)['axis']

      expect(axis['ticks']).to all(be_a(Integer))
      expect(axis['tick_labels']).to all(match(/\A\d+\z/))
      expect(svg_of(spec)).not_to match(/>\d+\.\d+</)
    end

    it 'holds for a stacked bar, where the axis carries the sums' do
      spec = build(type: :stacked_bar, series: [{ label: 'a', values: [1, 2] }, { label: 'b', values: [1, 0] }])

      expect(ticks(spec)).to all(satisfy { |tick| tick == tick.round })
    end

    it 'keeps the usual steps when a value has a fraction, and for a percentage' do
      spec = build(series: [{ label: 'hours', values: [1.5, 2] }])

      expect(layout_of(spec).scale.step).to eq(0.5)
    end

    it 'keeps whole ticks with a whole y_max, and falls back when y_max itself has a fraction' do
      whole = build(series: [{ label: 'n', values: [1, 2] }], y_max: 5)
      half = build(series: [{ label: 'n', values: [1, 2] }], y_max: 2.5)

      expect(ticks(whole)).to all(satisfy { |tick| tick == tick.round })
      expect(layout_of(whole).scale.max).to eq(5)
      expect(layout_of(half).scale.max).to eq(2.5)
    end

    it 'treats each axis on its own: counts on y, a two-decimal percentage on y2' do
      spec = build(series: [{ label: 'n', values: [3, 1, 2] }], cumulative: ['n'], cumulative_as: 'percent')

      expect(layout_of(spec).scale.ticks).to all(satisfy { |tick| tick == tick.round })
      expect(layout_of(spec).scale2.max).to be >= 100
    end
  end

  # ===================================================================================
  # E7 — a pie has no slice, and no legend entry, for a category of zero
  # ===================================================================================
  describe 'E7 pie without empty slices' do
    let(:pie) do
      build(type: :doughnut, categories: %w[Open Blocked Done Dropped], colors: { list: %w[#111111 #222222 #333333 #444444] },
            series: [{ label: 'n', values: [5, 0, 3, nil] }], drill_urls: [%w[u1 u2 u3 u4]])
    end

    it 'leaves the zero and the missing category out of the categories, the legend and the slices' do
      layout = layout_of(pie)

      expect(pie.categories).to eq(%w[Open Done])
      expect(layout.legend_entries.map(&:first)).to eq(%w[Open Done])
      expect(layout.slices.map(&:first)).to eq([0, 1])
      expect(payload_of(pie)['data']['labels']).to eq(%w[Open Done])
      expect(payload_of(pie)['data']['datasets'].first['data']).to eq([5.0, 3.0])
      expect(svg_of(pie)).not_to include('Blocked', 'Dropped')
    end

    it 'keeps each remaining category\'s OWN colour and drill link, not the colour of its position' do
      expect(pie.category_colors).to eq(%w[#111111 #333333])
      expect(payload_of(pie)['data']['datasets'].first['backgroundColor']).to eq(%w[#111111 #333333])
      expect(payload_of(pie)['drill']).to eq([%w[u1 u3]])
    end

    it 'leaves a bar chart alone: a zero bar is still a bar' do
      spec = build(categories: %w[a b], series: [{ label: 'n', values: [5, 0] }])

      expect(spec.categories).to eq(%w[a b])
    end

    it 'draws an all-zero pie as an empty chart, not as a legend of nothing' do
      spec = build(type: :pie, categories: %w[a b], series: [{ label: 'n', values: [0, 0] }])

      expect(spec.categories).to be_empty
      expect(spec.empty?).to be(true)
      expect(svg_of(spec)).to include('No data')
    end
  end
end

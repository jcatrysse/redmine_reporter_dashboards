# frozen_string_literal: true

require 'json'
require 'rexml/document'
require_relative '../spec_helper'
require_relative '../../lib/redmine_reporter_dashboards/charts'
require_relative '../../lib/redmine_reporter_dashboards/liquid/filters/support'

# CHART OPTIONS (build B, 2026-12): colours, bars with lines on a second axis, cumulative
# series, a computed height, negated series, an axis maximum, a legend position and text in
# a doughnut's hole. Each section names the option it covers (B1-B6) and, for each, the
# failure modes that matter: an author's text reaching a place it must not, an option that
# cannot apply, and a number AT its limit and one past it.
#
# THE TWO PATHS ARE ASSERTED AGAINST ONE ANOTHER where the option changes the drawing: the
# SVG and the Chart.js payload are both built from one spec, and an option that reached only
# one of them is the bug this plugin's shared-layout design exists to prevent. What a browser
# actually draws is `shared_layout_falsifier_spec.rb`'s job.
RSpec.describe 'chart options' do
  Charts = RedmineReporterDashboards::Charts unless defined?(Charts)

  def build(overrides = {})
    Charts::ChartSpec.new(**{ id: 'opt', type: :bar, categories: %w[W01 W02 W03 W04],
                         series: [{ label: 'Created', values: [12, 15, 9, 14] },
                                  { label: 'Closed', values: [8, 12, 13, 12] }] }.merge(overrides))
  end

  def svg_of(spec)
    Charts::SvgRenderer.render(spec)
  end

  def payload_of(spec, output: :html)
    Charts::ChartjsEmitter.new(Charts::ChartLayout.for(spec), output: output).config
  end

  def json_of(payload)
    RedmineReporterDashboards::ScriptSafeJson.generate(payload)
  end

  def codes(spec)
    spec.notes.map { |entry| entry[:code] }
  end

  # ===================================================================================
  # B1 — colours
  # ===================================================================================
  describe 'B1 explicit colours' do
    it 'agrees with the hex_color filter on what a colour is' do
      support = RedmineReporterDashboards::Liquid::Filters::Support
      inputs = ['abc', '#abc', 'AABBCC', '#0072b2', ' #0072B2 ', '#abcd', '#12345', 'red', 'rgb(0,0,0)',
                '#gggggg', '', '#', '0x112233', "#fff\n", '#fff;x']
      inputs.each do |input|
        expected = support.hex_color(input)&.upcase
        expect(Charts::Palette.normalize_hex(input)).to eq(expected), "disagree on #{input.inspect}"
      end
    end

    it 'colours series by position' do
      layout = Charts::ChartLayout.for(build(colors: { list: ['#d55e00', '#009e73'] }))

      expect(layout.colors).to eq(%w[#D55E00 #009E73])
    end

    it 'colours series by name, leaving the rest to the palette' do
      layout = Charts::ChartLayout.for(build(colors: { named: { 'Closed' => '#2e7d32' } }))

      expect(layout.colors).to eq([Charts::Palette.series(0), '#2E7D32'])
    end

    it 'lets a position be skipped with an empty entry' do
      layout = Charts::ChartLayout.for(build(colors: { list: [nil, '#2e7d32'] }))

      expect(layout.colors).to eq([Charts::Palette.series(0), '#2E7D32'])
    end

    it 'gives a single-series bar chart a colour per category when the names are categories' do
      spec = build(categories: %w[Good Warn Bad], series: [{ label: 'Items', values: [41, 17, 6] }],
                   colors: { named: { 'Good' => '#2e7d32', 'Bad' => '#c62828' } })
      layout = Charts::ChartLayout.for(spec)

      expect(spec.per_category?).to be(true)
      expect(layout.colors).to eq(['#2E7D32', Charts::Palette.series(1), '#C62828'])
      expect(svg_of(spec)).to include('fill="#2E7D32"', 'fill="#C62828"')
      expect(payload_of(spec)['data']['datasets'].first['backgroundColor']).to eq(layout.colors)
    end

    it 'treats ONE colour for a single-series bar chart as that series, not as the first bar' do
      spec = build(categories: %w[A B C], series: [{ label: 'Items', values: [1, 2, 3] }],
                   colors: { list: ['#c62828'] })

      expect(spec.per_category?).to be(false)
      expect(Charts::ChartLayout.for(spec).colors).to eq(['#C62828'])
    end

    it 'colours pie slices by category, by position or by name' do
      pie = build(type: :pie, categories: %w[A B C], series: [{ label: 'S', values: [1, 2, 3] }],
                  colors: { list: ['#111111', '#222222'], named: { 'C' => '#333333' } })

      expect(Charts::ChartLayout.for(pie).colors).to eq(%w[#111111 #222222 #333333])
      expect(svg_of(pie)).to include('fill="#333333"')
    end

    it 'draws a sequential ramp, light to dark, across ordered buckets' do
      spec = build(categories: %w[a b c d], series: [{ label: 'S', values: [4, 3, 2, 1] }],
                   colors: { ramp: 'sequential' })
      layout = Charts::ChartLayout.for(spec)

      expect(layout.colors).to eq(Charts::Palette.sequential(4))
      luminance = layout.colors.map { |hex| Charts::Palette.rgb(hex).sum }
      expect(luminance).to eq(luminance.sort.reverse), 'the ramp is not monotonic'
    end

    it 'lets an explicit colour beat the ramp, and the ramp beat the palette' do
      spec = build(categories: %w[a b c], series: [{ label: 'S', values: [3, 2, 1] }],
                   colors: { ramp: 'sequential', list: [nil, '#ff0000', nil] })
      colors = Charts::ChartLayout.for(spec).colors

      expect(colors[1]).to eq('#FF0000')
      expect(colors[0]).to eq(Charts::Palette.sequential(3)[0])
    end

    it 'uses the explicit colour for a progress bar' do
      spec = build(type: :progress, categories: ['c'], series: [{ label: 'p', values: [40] }],
                   colors: { list: ['#2e7d32'] })

      expect(svg_of(spec)).to include('fill="#2E7D32"')
    end

    it 'overrides the diverging palette by name' do
      spec = build(type: :diverging_stacked_bar,
                   series: [{ label: 'No', values: [-5, -2, -3, -1] }, { label: 'Yes', values: [4, 3, 2, 5] }],
                   colors: { named: { 'Yes' => '#2e7d32' } })

      expect(Charts::ChartLayout.for(spec).colors.last).to eq('#2E7D32')
    end

    it 'drops a value that is not a hex colour, records it, and never draws it' do
      hostile = ['red', '"><script>alert(1)</script>', 'url(javascript:x)', '#12', "#fff\"onload=\"x"]
      spec = build(colors: { list: hostile })

      invalid = spec.notes.count { |note| note[:detail].include?('is not a #rgb or #rrggbb colour') }
      expect(invalid).to eq(hostile.length)
      expect(spec.series.map(&:color)).to eq([nil, nil])
      expect(svg_of(spec)).not_to match(/script|javascript|onload|red/i)
      expect(json_of(payload_of(spec))).not_to match(/script|javascript|onload/i)
    end

    it 'records a name that matches nothing, and ignores colours beyond the last item' do
      spec = build(colors: { named: { 'Nope' => '#111111' }, list: %w[#111111 #222222 #333333] })

      expect(spec.notes.map { |note| note[:detail] }).to include(a_string_matching(/Nope.*matches no series/),
                                                                a_string_matching(/3 colours for 2 items/))
    end

    it 'ignores an unknown ramp, with a record' do
      spec = build(colors: { ramp: 'rainbow' })

      expect(spec.ramp).to be_nil
      expect(codes(spec)).to eq([:chart_option_ignored])
    end

    it 'does not offer a legend for bars coloured per category, and says so if asked' do
      spec = build(categories: %w[A B], series: [{ label: 'S', values: [1, 2] }],
                   colors: { list: %w[#111111 #222222] }, legend: true)

      expect(spec.legend).to be(false)
      expect(codes(spec)).to eq([:chart_option_ignored])
    end

    it 'names categories, not the series, in a pie legend coloured by name' do
      spec = build(type: :pie, categories: %w[A B], series: [{ label: 'S', values: [1, 2] }],
                   colors: { named: { 'B' => '#123456' } })

      expect(Charts::ChartLayout.for(spec).legend_entries.map(&:first)).to eq(%w[A B])
    end
  end

  # ===================================================================================
  # B2 — bars with lines, a second axis, running totals
  # ===================================================================================
  describe 'B2 bars with lines on a second axis' do
    let(:mixed) do
      build(series: [{ label: 'Created', values: [12, 15, 9, 14] }, { label: 'Closed', values: [8, 12, 13, 12] },
                     { label: 'Backlog', values: [104, 107, 103, 105] }],
            line: ['Backlog'], y2: ['Backlog'], y2_title: 'Backlog')
    end

    it 'gives each series a kind and an axis' do
      expect(mixed.series.map(&:kind)).to eq(%i[bar bar line])
      expect(mixed.series.map(&:axis)).to eq(%i[y y y2])
      expect(mixed.y2?).to be(true)
      expect(mixed.mixed?).to be(true)
    end

    it 'builds a scale for each axis from the series that sit on it' do
      layout = Charts::ChartLayout.for(mixed)

      expect(layout.scale.max).to eq(15)
      expect(layout.scale2.min).to eq(0)
      expect(layout.scale2.max).to be >= 107
    end

    it 'keeps a line out of the bars stack and gives bars the whole band between them' do
      layout = Charts::ChartLayout.for(mixed.then { |spec| build(type: :stacked_bar, series: spec.series.map(&:to_h).map { |h| h.transform_keys(&:to_sym).slice(:label, :values, :kind, :axis) }) })

      expect(layout.stack(0).map(&:first)).not_to include(2)
      grouped = Charts::ChartLayout.for(mixed)
      expect(grouped.bar_width).to eq((grouped.bands.first.size * 0.76 / 2).round(2))
      expect(grouped.bar_offset(1)).to be > grouped.bar_offset(0)
    end

    it 'draws the line over the bars, on the second axis, with a right-hand axis and labels' do
      svg = svg_of(mixed)
      layout = Charts::ChartLayout.for(mixed)

      expect(svg).to include('<polyline')
      expect(svg.scan('data-rd-series="2"').length).to eq(4), 'one point per category on the line'
      expect(svg).to include(%(text-anchor="start"))
      layout.scale2.ticks.each { |tick| expect(svg).to include(">#{layout.tick_label(tick, :y2)}</text>") }
      expect(svg).to include('rotate(90 ')
      expect(svg.scan('<rect').length).to be >= 1 + 8
    end

    it 'hands Chart.js a second axis with its own explicit ticks, and types the line dataset' do
      payload = payload_of(mixed)
      layout = Charts::ChartLayout.for(mixed)
      line = payload['data']['datasets'].last

      expect(payload['options']['scales']['y2']).to include('position' => 'right', 'min' => layout.scale2.min,
                                                            'max' => layout.scale2.max)
      expect(payload['axis']['secondary']).to include('ticks' => layout.scale2.ticks, 'value_axis' => 'y2')
      expect(line).to include('type' => 'line', 'yAxisID' => 'y2', 'order' => 0)
      expect(payload['data']['datasets'].first).to include('order' => 1)
      expect(payload['data']['datasets'].first).not_to include('type', 'yAxisID')
    end

    it 'gives every line of a stacked chart a stack of its own, so lines are not added together' do
      spec = build(type: :stacked_bar, line: %w[A B],
                   series: [{ label: 'Open', values: [1, 2, 3, 4] }, { label: 'A', values: [1, 1, 1, 1] },
                            { label: 'B', values: [2, 2, 2, 2] }])
      stacks = payload_of(spec)['data']['datasets'].map { |dataset| dataset['stack'] }

      expect(stacks).to eq([nil, 'rrd-line-1', 'rrd-line-2'])
    end

    # REVIEW (a96e0a8, part 3): not mixed, so the early return skipped the stack, and Chart.js
    # added the two lines together on the stacked axis while the SVG drew them apart.
    it 'gives every line its own stack when ALL series of a stacked chart are lines' do
      spec = build(type: :stacked_bar, line: %w[A B],
                   series: [{ label: 'A', values: [10, 10] }, { label: 'B', values: [20, 20] }],
                   categories: %w[W01 W02])
      datasets = payload_of(spec)['data']['datasets']

      expect(spec.mixed?).to be(false)
      expect(datasets.map { |dataset| dataset['stack'] }).to eq(%w[rrd-line-0 rrd-line-1])
      expect(datasets.map { |dataset| dataset['type'] }).to eq(%w[line line])
    end

    it 'does not stack the lines of a chart that is not stacked' do
      spec = build(type: :bar, line: %w[A B], series: [{ label: 'A', values: [1, 2, 3, 4] }, { label: 'B', values: [2, 2, 2, 2] }])

      expect(payload_of(spec)['data']['datasets'].map { |dataset| dataset['stack'] }).to eq([nil, nil])
    end

    it 'puts the lines first in both legends, which is the order Chart.js sorts them into' do
      expect(Charts::ChartLayout.for(mixed).legend_entries.map(&:first)).to eq(%w[Backlog Created Closed])
    end

    it 'leaves a chart without options exactly as it was' do
      plain = build
      expect(plain.series.map(&:kind).uniq).to eq([:bar])
      expect(plain.y2?).to be(false)
      expect(Charts::ChartLayout.for(plain).scale2).to be_nil
      expect(payload_of(plain)['options']['scales'].keys).to eq(%w[y x])
      expect(payload_of(plain)['axis']).not_to have_key('secondary')
    end

    it 'puts a bar series named for the second axis back on the first, with a record' do
      spec = build(y2: ['Created'])

      expect(spec.series.map(&:axis)).to eq(%i[y y])
      expect(codes(spec)).to eq([:chart_option_ignored])
    end

    it 'refuses lines, a second axis and running totals on a horizontal chart' do
      spec = build(orientation: :horizontal, line: ['Closed'], y2: ['Closed'], cumulative: ['Created'])

      expect(spec.series.map(&:kind).uniq).to eq([:bar])
      expect(spec.series.length).to eq(2)
      expect(codes(spec).length).to be >= 2
    end

    it 'refuses them on a pie and a progress bar as well' do
      pie = build(type: :pie, series: [{ label: 'S', values: [1, 2, 3, 4] }], line: ['S'])

      expect(pie.series.first.kind).to eq(:bar)
      expect(codes(pie)).to include(:chart_option_ignored)
    end

    it 'names a series that does not exist, rather than silently doing nothing' do
      spec = build(line: ['Nope'], y2: ['Nope'])

      expect(spec.notes.map { |note| note[:detail] }.join).to include('Nope')
    end

    it 'puts a title on the second axis only when there is a second axis' do
      expect(build(y2_title: 'Right').y2_title).to be_nil
      expect(mixed.y2_title).to eq('Backlog')
    end

    it 'draws drill links on the points of a line, series 2' do
      spec = build(series: [{ label: 'Created', values: [1, 2, 3, 4] }, { label: 'Total', values: [1, 3, 6, 10] }],
                   line: ['Total'], drill_urls: [%w[/a /b /c /d], %w[/e /f /g /h]])

      expect(svg_of(spec)).to include('href="/h"', 'href="/e"', '<circle')
      expect(payload_of(spec)['drill']).to eq([%w[/a /b /c /d], %w[/e /f /g /h]])
    end
  end

  describe 'B2 cumulative series' do
    it 'appends a line holding the running total and keeps the source' do
      spec = build(series: [{ label: 'Count', values: [5, 3, 2, 0] }], cumulative: ['Count'])

      expect(spec.series.map(&:label)).to eq(['Count', 'Cumulative Count'])
      expect(spec.series.last.values).to eq([5.0, 8.0, 10.0, 10.0])
      expect(spec.series.last).to have_attributes(kind: :line, axis: :y)
    end

    it 'as a percentage of the total, on the second axis, ending at 100' do
      spec = build(series: [{ label: 'Count', values: [50, 30, 15, 5] }], cumulative: ['Count'], cumulative_as: 'percent')

      expect(spec.series.last.values).to eq([50.0, 80.0, 95.0, 100.0])
      expect(spec.series.last.axis).to eq(:y2)
      expect(Charts::ChartLayout.for(spec).scale2.max).to eq(100)
    end

    it 'carries the total across a missing period and leaves the periods before the first value empty' do
      spec = build(series: [{ label: 'C', values: [nil, 4, nil, 6] }], cumulative: ['C'])

      expect(spec.series.last.values).to eq([nil, 4.0, 4.0, 10.0])
    end

    it 'has nothing to divide by when the total is zero, and says so' do
      spec = build(series: [{ label: 'C', values: [0, 0, 0, 0] }], cumulative: ['C'], cumulative_as: 'percent')

      expect(spec.series.last.values.compact).to be_empty
      expect(codes(spec)).to include(:chart_option_ignored)
    end

    it 'takes the label the tag translated, and falls back to English' do
      labelled = build(series: [{ label: 'C', values: [1, 2, 3, 4] }], cumulative: ['C'],
                       cumulative_labels: { 'C' => 'Cumulatief C' })

      expect(labelled.series.last.label).to eq('Cumulatief C')
    end

    it 'ignores a unit that is not count or percent' do
      spec = build(series: [{ label: 'C', values: [1, 2, 3, 4] }], cumulative: ['C'], cumulative_as: 'ratio')

      expect(spec.series.last.label).to eq('Cumulative C')
      expect(codes(spec)).to include(:chart_option_ignored)
    end

    it 'never takes the chart past the series cap' do
      many = (1..Charts::ChartSpec::MAX_SERIES).map { |i| { label: "S#{i}", values: [1, 2, 3, 4] } }
      spec = build(series: many, cumulative: ['S1'])

      expect(spec.series.length).to eq(Charts::ChartSpec::MAX_SERIES)
      expect(spec.truncated_series).to be(true)
    end
  end

  # ===================================================================================
  # B4 — height: auto
  # ===================================================================================
  describe 'B4 height auto' do
    def tall(count, extra = {})
      build({ orientation: :horizontal, height: 'auto', categories: (1..count).map { |i| "T#{i}" },
              series: [{ label: 'Open', values: (1..count).map { |i| i } }] }.merge(extra))
    end

    it 'grows with the number of categories' do
      small = Charts::ChartLayout.for(tall(6)).height
      large = Charts::ChartLayout.for(tall(18)).height

      expect(large - small).to eq(12 * Charts::ChartLayout::AUTO_SLOT)
    end

    it 'gives each bar of a grouped chart its own room' do
      grouped = Charts::ChartLayout.for(build(orientation: :horizontal, height: 'auto',
                                         categories: %w[a b c], series: [{ label: 'x', values: [1, 2, 3] },
                                                                         { label: 'y', values: [1, 2, 3] }]))
      single = Charts::ChartLayout.for(tall(3))

      expect(grouped.height).to be > single.height
    end

    it 'is held at the floor, and at the ceiling — the category before the ceiling is untouched, the one past it is recorded' do
      expect(Charts::ChartLayout.for(tall(1)).height).to eq(Charts::ChartLayout::AUTO_MIN_HEIGHT)

      last_free = (1..60).take_while { |count| Charts::ChartLayout.for(tall(count)).degradations.empty? }.last
      at = Charts::ChartLayout.for(tall(last_free))
      past = Charts::ChartLayout.for(tall(last_free + 1))

      expect(at.height).to be <= Charts::ChartLayout::AUTO_MAX_HEIGHT
      expect(past.height).to eq(Charts::ChartLayout::AUTO_MAX_HEIGHT)
      expect(past.degradations.map { |d| d[:code] }).to eq([:chart_height_clamped])
      expect(past.degradations.first[:data]['wanted']).to be > Charts::ChartLayout::AUTO_MAX_HEIGHT
    end

    it 'cannot be made taller than the bound by 200 categories' do
      expect(Charts::ChartLayout.for(tall(200)).height).to eq(Charts::ChartLayout::AUTO_MAX_HEIGHT)
    end

    it 'is the default height for a chart that has no row per category' do
      expect(Charts::ChartLayout.for(build(height: 'auto')).height).to eq(Charts::ChartSpec::DEFAULT_HEIGHT)
      expect(Charts::ChartLayout.for(build(type: :pie, height: 'auto', series: [{ label: 's', values: [1, 2, 3, 4] }])).height)
        .to eq(Charts::ChartSpec::DEFAULT_HEIGHT)
    end

    it 'is accepted case-insensitively and anything else numeric still clamps to the size limits' do
      expect(build(height: ' AUTO ').auto_height?).to be(true)
      expect(build(height: '99999').height).to eq(Charts::ChartSpec::MAX_SIZE)
      expect(build(height: 'tall').height).to eq(Charts::ChartSpec::DEFAULT_HEIGHT)
    end

    it 'is the height both paths draw' do
      spec = tall(14)
      layout = Charts::ChartLayout.for(spec)

      expect(svg_of(spec)).to include(%(height="#{layout.height}"), %(viewBox="0 0 640 #{layout.height}"))
      payload = payload_of(spec)
      expect(payload['canvas']['height']).to eq(layout.height)
      expect(Charts::ChartjsEmitter.emit(spec)).to include("height:#{layout.height}px")
      expect(spec.to_h['height']).to eq('auto')
    end

    it 'keeps the plot inside the chart' do
      layout = Charts::ChartLayout.for(tall(14))

      expect(layout.plot.bottom).to be <= layout.height
      expect(layout.bands.last.offset + layout.bands.last.size).to be <= layout.plot.bottom + 0.01
    end
  end

  # ===================================================================================
  # B5 — negate
  # ===================================================================================
  describe 'B5 negated series' do
    let(:flow) do
      build(type: :stacked_bar, negate: ['Closed'],
            series: [{ label: 'Created', values: [12, 15, 9, 14] }, { label: 'Closed', values: [8, 12, 0, nil] }])
    end

    it 'hangs the series below the baseline and says it was negated' do
      closed = flow.series.last

      expect(closed.values).to eq([-8.0, -12.0, 0.0, nil])
      expect(closed.negated).to be(true)
      expect(closed.values.map { |v| v.to_s }).not_to include('-0.0')
      expect(flow.series.first.negated).to be(false)
    end

    it 'makes the axis span both sides of zero' do
      scale = Charts::ChartLayout.for(flow).scale

      expect(scale.min).to be < 0
      expect(scale.max).to be > 0
    end

    it 'prints the ticks below zero as magnitudes, on both paths' do
      layout = Charts::ChartLayout.for(flow)
      negative = layout.scale.ticks.select(&:negative?)

      expect(negative).not_to be_empty
      negative.each do |tick|
        expect(layout.tick_label(tick)).to eq(layout.format_tick(tick.abs))
        expect(svg_of(flow)).to include(">#{layout.format_tick(tick.abs)}</text>")
      end
      expect(payload_of(flow)['axis']['tick_labels']).to eq(layout.scale.ticks.map { |t| layout.format_tick(t.abs) })
      expect(layout.scale.ticks.map { |t| layout.format_tick(t) }.join).to include('-')
      expect(svg_of(flow)).not_to match(/>-\d+<\/text>/)
    end

    it 'prints magnitudes in the title of the bar, the description and the aria label' do
      svg = svg_of(flow)

      expect(svg).to include('<title>Closed — W01: 8</title>')
      expect(svg).to include('Closed: 8, 12, 0, —')
      expect(svg).not_to include('-8')
      expect(Charts::ChartjsEmitter.emit(flow)).to include('Closed: 8, 12, 0, —')
    end

    it 'tells chart_boot.js which datasets to print as magnitudes' do
      expect(payload_of(flow)['negated']).to eq([1])
      expect(payload_of(build)).not_to have_key('negated')
    end

    it 'leaves a ticks axis alone when the negated series is on the other axis' do
      spec = build(series: [{ label: 'Created', values: [12, 15, 9, 14] }, { label: 'Net', values: [-3, 4, -5, 2] }],
                   line: ['Net'], y2: ['Net'])
      layout = Charts::ChartLayout.for(spec)

      expect(layout.tick_label(-5, :y2)).to eq('-5')
    end

    it 'does not make a series positive that is already negative twice — it negates exactly once' do
      spec = build(negate: ['Closed'], series: [{ label: 'Closed', values: [-4, 4] }], categories: %w[a b])

      expect(spec.series.first.values).to eq([4.0, -4.0])
    end

    it 'names a series that does not exist' do
      expect(build(negate: ['Nope']).notes.map { |n| n[:detail] }.join).to include('Nope')
    end
  end

  # ===================================================================================
  # B6 — y_max, legend_position, center_text
  # ===================================================================================
  describe 'B6 axis maximum' do
    it 'ends the axis exactly at the maximum' do
      scale = Charts::ChartLayout.for(build(y_max: 100)).scale

      expect(scale.max).to eq(100)
    end

    it 'prefers ticks that land on a maximum that is not a multiple of the usual step' do
      scale = Charts::ChartLayout.for(build(y_max: 75, series: [{ label: 'a', values: [10, 20, 30, 40] }])).scale

      expect(scale.max).to eq(75)
      expect(scale.ticks.last).to eq(75)
      expect(scale.ticks).to eq([0, 25, 50, 75])
    end

    it 'keeps a maximum that is not a tick, rather than moving it' do
      scale = Charts::ChartLayout.for(build(y_max: 97, series: [{ label: 'a', values: [10, 20, 30, 40] }])).scale

      expect(scale.max).to eq(97)
      expect(scale.ticks.last).to be <= 97
    end

    it 'accepts a maximum equal to the largest value and refuses one below it, without cutting the data' do
      at = Charts::ChartLayout.for(build(y_max: 15))
      below = Charts::ChartLayout.for(build(y_max: 14))

      expect(at.scale.max).to eq(15)
      expect(at.degradations).to be_empty
      expect(below.scale.max).to be >= 15
      expect(below.degradations.map { |d| d[:code] }).to eq([:chart_y_max_ignored])
    end

    # REVIEW (a96e0a8, part 3): a maximum equal to a CONSTANT line series skipped the
    # degenerate-scale branch, left low == high, and built a zero-span axis.
    it 'gives a constant line a real axis when the maximum equals its value' do
      spec = build(type: :line, y_max: 5, categories: %w[W01 W02], series: [{ label: 'a', values: [5, 5] }])
      scale = Charts::ChartLayout.for(spec).scale

      expect(scale.min).to eq(0)
      expect(scale.max).to eq(5)
      expect(scale.step).to be > 0
      expect(scale.ticks.first).to eq(0)
      expect(scale.ticks.last).to eq(5)
      expect { svg_of(spec) }.not_to raise_error
    end

    it 'keeps a constant line off the bottom edge when the maximum equals its value' do
      spec = build(type: :line, y_max: 5, categories: %w[W01 W02], series: [{ label: 'a', values: [5, 5] }])
      scale = Charts::ChartLayout.for(spec).scale

      expect(scale.max).to eq(5) # the value is the TOP of the axis, not the bottom of a zero span
      expect(scale.min).to be < 5
    end

    it 'bounds the second axis separately' do
      spec = build(series: [{ label: 'a', values: [1, 2, 3, 4] }, { label: 'b', values: [10, 40, 50, 80] }],
                   line: ['b'], y2: ['b'], y2_max: 100)

      expect(Charts::ChartLayout.for(spec).scale2.max).to eq(100)
    end

    it 'drops a bound that is not a positive number, with a record' do
      %w[0 -5 abc 1e999 NaN 1e300 1e-300].each do |bad|
        spec = build(y_max: bad)

        expect(spec.y_max).to be_nil, "accepted #{bad.inspect}"
        expect(codes(spec)).to eq([:chart_option_ignored])
      end
      expect(build(y_max: nil).notes).to be_empty
      expect(build(y_max: '').notes).to be_empty
    end

    it 'puts the maximum in the Chart.js scale as well' do
      payload = payload_of(build(y_max: 100))

      expect(payload['options']['scales']['y']['max']).to eq(100)
      expect(payload['axis']['max']).to eq(100)
    end
  end

  describe 'B6 legend position' do
    %i[top bottom right].each do |position|
      it "puts the legend #{position} in both paths and keeps the plot out of its way" do
        spec = build(legend_position: position.to_s)
        layout = Charts::ChartLayout.for(spec)
        box = layout.legend_box

        expect(payload_of(spec)['options']['plugins']['legend']['position']).to eq(position.to_s)
        overlaps = box.x < layout.plot.right && box.right > layout.plot.x &&
                   box.y < layout.plot.bottom && box.bottom > layout.plot.y
        expect(overlaps).to be(false), "the #{position} legend overlaps the plot"
        expect(box.right).to be <= layout.width
        expect(box.bottom).to be <= layout.height
        expect(svg_of(spec)).to include('>Created</text>', '>Closed</text>')
      end
    end

    it 'keeps the old default: below a cartesian chart, beside a pie' do
      expect(Charts::ChartLayout.for(build).legend_position).to eq(:bottom)
      expect(Charts::ChartLayout.for(build(type: :pie, series: [{ label: 's', values: [1, 2, 3, 4] }])).legend_position).to eq(:right)
    end

    it 'ignores a position that is not one of the three, with a record' do
      spec = build(legend_position: 'diagonal')

      expect(spec.legend_position).to be_nil
      expect(codes(spec)).to eq([:chart_option_ignored])
    end

    it 'moves a pie legend above or below it' do
      %w[top bottom].each do |position|
        spec = build(type: :pie, series: [{ label: 's', values: [1, 2, 3, 4] }], legend_position: position)
        layout = Charts::ChartLayout.for(spec)

        expect(layout.plot.width).to be > 400
        expect(payload_of(spec)['options']['plugins']['legend']['position']).to eq(position)
      end
    end

    it 'puts no legend anywhere when there is none' do
      spec = build(legend: false, legend_position: 'right')

      expect(Charts::ChartLayout.for(spec).legend_box).to be_nil
    end

    it 'summarises the rows that do not fit beside the chart rather than drawing them off it' do
      many = (1..30).map { |i| "Cat #{i}" }
      spec = build(type: :pie, categories: many, series: [{ label: 's', values: many.each_index.map { |i| i + 1 } }])
      layout = Charts::ChartLayout.for(spec)

      expect(layout.legend_overflow).to be_positive
      expect(layout.degradations.map { |d| d[:code] }).to include(:chart_legend_truncated)
      expect(svg_of(spec)).to include(">+#{layout.legend_overflow + 1}</text>")
    end
  end

  describe 'B6 centre text' do
    let(:ring) { build(type: :doughnut, categories: %w[Done Open], series: [{ label: 'S', values: [68, 32] }], center_text: '68%') }

    it 'is drawn in the hole, in both paths, with one size' do
      layout = Charts::ChartLayout.for(ring)
      centre = layout.center

      expect(svg_of(ring)).to include(%(font-size="#{centre['size']}" font-weight="bold"), '>68%</text>')
      expect(payload_of(ring)['center_text']).to include('text' => '68%', 'size' => centre['size'])
      expect(payload_of(ring)['options']['cutout']).to eq('55%')
    end

    it 'escapes it like any author text' do
      spec = build(type: :doughnut, categories: %w[a b], series: [{ label: 'S', values: [1, 2] }],
                   center_text: %(<b>"&'x</b>))
      svg = svg_of(spec)

      expect(svg).to include('&lt;b&gt;&quot;&amp;&apos;x&lt;/b&gt;')
      expect(svg).not_to include('<b>')
      expect { REXML::Document.new(svg) }.not_to raise_error
      expect(json_of(payload_of(spec))).not_to include('<b>')
    end

    it 'shrinks to fit the hole, and shortens text that cannot fit at the smallest size' do
      short = Charts::ChartLayout.for(build(type: :doughnut, categories: %w[a b], series: [{ label: 'S', values: [1, 2] }], center_text: '68%')).center
      long_fit = Charts::ChartLayout.for(build(type: :doughnut, categories: %w[a b], series: [{ label: 'S', values: [1, 2] }],
                                          center_text: 'About a hundred')).center
      too_long = Charts::ChartLayout.for(build(type: :doughnut, categories: %w[a b], series: [{ label: 'S', values: [1, 2] }],
                                          center_text: 'x' * 40))

      expect(short['size']).to eq(Charts::ChartLayout::CENTER_FONT_MAX)
      expect(long_fit['size']).to be < short['size']
      expect(too_long.center['text']).to end_with('…')
      expect(too_long.center['size']).to eq(Charts::ChartLayout::CENTER_FONT_MIN)
      expect(too_long.degradations.map { |d| d[:code] }).to eq([:chart_center_text_shortened])
    end

    it 'is cut at the limit and one past it is recorded' do
      at = build(type: :doughnut, categories: %w[a b], series: [{ label: 'S', values: [1, 2] }], center_text: 'y' * Charts::ChartSpec::MAX_CENTER_TEXT)
      past = build(type: :doughnut, categories: %w[a b], series: [{ label: 'S', values: [1, 2] }], center_text: 'y' * (Charts::ChartSpec::MAX_CENTER_TEXT + 1))

      expect(at.notes).to be_empty
      expect(past.center_text.length).to eq(Charts::ChartSpec::MAX_CENTER_TEXT)
      expect(codes(past)).to eq([:chart_option_ignored])
    end

    it 'is ignored on anything but a doughnut, with a record' do
      %i[pie bar line].each do |type|
        spec = build(type: type, center_text: 'x')

        expect(spec.center_text).to be_nil
        expect(codes(spec)).to eq([:chart_option_ignored])
      end
    end

    it 'flattens control characters, so a newline cannot break a line of markup' do
      spec = build(type: :doughnut, categories: %w[a b], series: [{ label: 'S', values: [1, 2] }], center_text: "a\nb\tc")

      expect(spec.center_text).to eq('a b c')
    end
  end

  # ===================================================================================
  # What no option may do
  # ===================================================================================
  describe 'every option together' do
    let(:everything) do
      build(type: :bar, title: 'T', y_title: 'Y', y2_title: 'Y2', y_max: 100, y2_max: 100, legend_position: 'top',
            series: [{ label: 'Count', values: [50, 30, 15, 5] }, { label: 'Net', values: [-3, 4, -5, 2] }],
            line: ['Net'], cumulative: ['Count'], cumulative_as: 'percent', negate: ['Net'],
            colors: { named: { 'Count' => '#0072b2' }, list: [nil, '#d55e00'] })
    end

    it 'draws well-formed SVG, twice the same' do
      expect { REXML::Document.new(svg_of(everything)) }.not_to raise_error
      expect(svg_of(everything)).to eq(svg_of(everything))
    end

    it 'serialises a Chart.js payload that is valid JSON with no raw markup in it' do
      json = json_of(payload_of(everything))

      expect { JSON.parse(json) }.not_to raise_error
      expect(json).not_to match(/[<>]/)
    end

    it 'is frozen, which is what makes a spec safe to share between two renderers' do
      expect(everything).to be_frozen
      expect(everything.notes).to be_frozen
      expect(everything.series).to all(be_frozen)
      expect(everything.category_colors).to be_frozen
    end
  end

  # A tiny shim so the specs above can say what they mean: the emitter's own escaper.
  module ScriptSafeJsonProbe
    def self.generate(object)
      RedmineReporterDashboards::ScriptSafeJson.generate(object)
    end
  end

  # Found by the independent review: the second axis and "all lines" cases the first
  # drafts only covered for bar + line.
  describe 'lines without bars' do
    it 'sends the second axis to Chart.js on a line chart too' do
      spec = build(type: :line, series: [{ label: 'V', values: [1, 2, 3, 4] }], cumulative: ['V'], cumulative_as: 'percent')
      sets = payload_of(spec)['data']['datasets']

      expect(sets.map { |d| d['yAxisID'] }).to eq([nil, 'y2'])
      expect(svg_of(spec)).to include('text-anchor="start"')
    end

    it 'draws a bar chart whose series are all lines as lines in both paths' do
      spec = build(type: :bar, line: %w[Created Closed])
      sets = payload_of(spec)['data']['datasets']

      expect(sets.map { |d| d['type'] }).to eq(%w[line line])
      expect(svg_of(spec).scan('<polyline').length).to eq(2)
    end
  end

  describe 'review findings' do
    it 'caps a right-hand legend at the room the chart has' do
      many = (1..24).map { |i| { label: "S#{i}", values: [1, 2, 3, 4] } }
      layout = Charts::ChartLayout.for(build(series: many, legend_position: 'right'))

      expect(layout.legend_box.bottom).to be <= layout.height
      expect(layout.legend_overflow).to be_positive
    end

    it 'reports truncated labels once per chart, however many' do
      labels = (1..150).map { |i| "A very long category label number #{i}" }
      layout = Charts::ChartLayout.for(build(categories: labels, series: [{ label: 's', values: Array.new(150, 1) }]))

      expect(layout.degradations.map { |d| d[:code] }).to eq([:chart_label_truncated])
      expect(layout.degradations.first[:data]['count']).to eq(150)
    end
  end
end

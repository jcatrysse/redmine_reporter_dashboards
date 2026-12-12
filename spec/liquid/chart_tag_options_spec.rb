# frozen_string_literal: true

require 'date'
require 'logger'
require 'active_support'
require_relative '../spec_helper'

unless defined?(Rails)
  module Rails
    def self.logger
      @logger ||= Logger.new(File::NULL)
    end
  end
end

require_relative '../../lib/redmine_reporter_dashboards/liquid/tags/chart_tag'

# `{% chart %}` OPTIONS (build B, 2026-12), from the author's side: the MARKUP, through the
# real tag, to what it recorded. `spec/charts/chart_options_spec.rb` covers what the layers
# do with an option; this covers the one place text arrives — what the tag reads, what it
# refuses to read as a variable, and what a hostile value does on its way in.
RSpec.describe RedmineReporterDashboards::Liquid::Tags::ChartTag, 'options' do
  RRD = RedmineReporterDashboards unless defined?(RRD)

  let(:render_context) { RRD::Liquid::RenderContext.new(actor: Object.new) }

  def context(assigns)
    registers = { RRD::Liquid::RenderContext::REGISTER_KEY => render_context }
    Liquid::Context.new({}, assigns, registers)
  end

  def render(markup, assigns)
    described_class.new('chart', markup, []).render(context(assigns))
  end

  def recorded(id = 'c')
    render_context.charts[id]
  end

  def degradation_codes
    render_context.diagnostics.to_a.map { |entry| entry['code'] }
  end

  let(:trend) do
    { 'labels' => %w[W1 W2 W3 W4], 'created' => [5, 3, 4, 8], 'closed' => [2, 6, 4, 3],
      'open_at_end' => [40, 37, 37, 42] }
  end

  # -------------------------------------------------------------------------------------
  # B3 — charts from version_rollup rows and from flags stages
  # -------------------------------------------------------------------------------------
  describe 'B3 a version_rollup list' do
    let(:rollup) do
      [{ 'name' => 'v1', 'open' => 4, 'closed' => 31, 'total' => 35, 'start_date' => Date.new(2026, 1, 5), 'url' => 'https://r/v1' },
       { 'name' => 'v2', 'open' => 12, 'closed' => 20, 'total' => 32, 'start_date' => nil, 'url' => 'https://r/v2' }]
    end

    it 'reads the rows: a category per row from x: (default name) and a series per key of y:' do
      render('id: c, from: rows, y: "open,closed"', { 'rows' => rollup })

      expect(recorded.categories).to eq(%w[v1 v2])
      expect(recorded.series.map(&:label)).to eq(%w[open closed])
      expect(recorded.series.map(&:values)).to eq([[4.0, 12.0], [31.0, 20.0]])
    end

    it 'takes another label key, a single y, a series label, and total by default' do
      render('id: c, from: rows, x: name, series_label: "Items"', { 'rows' => rollup })

      expect(recorded.series.map(&:label)).to eq(['Items'])
      expect(recorded.series.first.values).to eq([35.0, 32.0])
    end

    it 'carries the url of each row to every series, so a click on either goes there' do
      render('id: c, from: rows, y: "open,closed"', { 'rows' => rollup })

      expect(recorded.drill_url(0, 1)).to eq('https://r/v2')
      expect(recorded.drill_url(1, 0)).to eq('https://r/v1')
    end

    it 'has no drill when no row has a url' do
      render('id: c, from: rows', { 'rows' => rollup.map { |row| row.reject { |k, _| k == 'url' } } })

      expect(recorded.drill?).to be(false)
    end

    it 'turns a date, a missing value or text into a gap, not a failure' do
      render('id: c, from: rows, y: start_date', { 'rows' => rollup })
      expect(recorded.series.first.values).to eq([nil, nil])

      render('id: d, from: rows, y: nope', { 'rows' => rollup })
      expect(recorded('d').series.first.values).to eq([nil, nil])
    end

    it 'draws an empty rollup as an empty chart rather than refusing it' do
      html = render('id: c, from: rows', { 'rows' => [] })

      expect(html).not_to include('refused')
      expect(recorded).to be_empty
    end

    it 'does not take an Array of something that is not rows' do
      html = render('id: c, from: rows', { 'rows' => [1, 2, 3] })

      expect(html).to include('data-rd-chart-refused="invalid"')
    end
  end

  describe 'B3 flags stages' do
    let(:flags) do
      { 'buckets' => [],
        'stages' => [{ 'key' => 'total', 'label' => 'All', 'count' => 120, 'url' => 'https://r/all' },
                     { 'key' => 'overdue', 'label' => 'Overdue', 'count' => 19, 'url' => nil, 'hidden' => true }] }
    end

    it 'reads the funnel when the buckets are empty: label, count and url' do
      render('id: c, from: flags', { 'flags' => flags })

      expect(recorded.categories).to eq(%w[All Overdue])
      expect(recorded.series.first.values).to eq([120.0, 19.0])
      expect(recorded.drill_url(0, 0)).to eq('https://r/all')
      expect(recorded.drill_url(0, 1)).to be_nil
    end

    it 'draws a stage a visibility rule hid with the count it left, and no link' do
      render('id: c, from: flags', { 'flags' => flags })

      expect(recorded.series.first.values.last).to eq(19.0)
    end

    it 'still prefers real buckets over stages' do
      both = flags.merge('buckets' => [{ 'label' => 'x', 'count' => 1 }])
      render('id: c, from: flags', { 'flags' => both })

      expect(recorded.categories).to eq(['x'])
    end

    it 'leaves a breakdown with no buckets and no stages as an empty chart' do
      render('id: c, from: stats', { 'stats' => { 'buckets' => [], 'stages' => [] } })

      expect(recorded).to be_empty
    end
  end

  describe 'B3 the message for something that cannot be charted' do
    it 'names what a chart can read, without claiming a rollup is not an aggregation result' do
      render('id: c, from: stats', { 'stats' => { 'nothing' => 1 } })
      detail = render_context.diagnostics.to_a.find { |entry| entry['code'] == 'chart_refused' }['detail']

      expect(detail).to include('version_rollup', 'sql_aggregate', 'flag stages')
      expect(detail).not_to include('is not an aggregation result')
    end

    it 'refuses a string and a number the same way' do
      expect(render('id: c, from: s', { 's' => 'text' })).to include('refused="invalid"')
      expect(render('id: d, from: s', { 's' => 42 })).to include('refused="invalid"')
    end
  end

  # -------------------------------------------------------------------------------------
  # B1 — colors: reaches the spec as data, and nowhere as markup
  # -------------------------------------------------------------------------------------
  describe 'B1 colors' do
    let(:health) { { 'buckets' => [{ 'label' => 'Good', 'count' => 4 }, { 'label' => 'Bad', 'count' => 1 }] } }

    it 'reads a list by position' do
      render('id: c, from: stats, y: "created,closed", colors: "#0072B2, #E69F00"', { 'stats' => trend })

      expect(recorded.series.map(&:color)).to eq(%w[#0072B2 #E69F00])
    end

    it 'reads name=#hex pairs and colours the matching category' do
      render('id: c, from: stats, colors: "Good=#2e7d32, Bad=#c62828"', { 'stats' => health })

      expect(recorded.category_colors).to eq(%w[#2E7D32 #C62828])
    end

    it 'mixes a position and a name, and keeps a skipped position' do
      render('id: c, from: stats, y: "created,closed,open_at_end", colors: ",#111111, closed=#222222"', { 'stats' => trend })

      expect(recorded.series.map(&:color)).to eq([nil, '#222222', nil])
    end

    it 'reads ramp: sequential' do
      render('id: c, from: stats, ramp: sequential', { 'stats' => health })

      expect(recorded.ramp).to eq(:sequential)
      expect(recorded.per_category?).to be(true)
    end

    it 'never looks a colour up as a variable' do
      render('id: c, from: stats, colors: "#111111"', { 'stats' => health, '#111111' => '#ff0000' })

      expect(recorded.series.first.color).to eq('#111111')
    end

    it 'drops every hostile value and says so, and the chart still draws' do
      hostile = %(colors: "<script>alert(1)</script>, javascript:x, ';}body{x:y, \\\\")
      html = render("id: c, from: stats, #{hostile}", { 'stats' => health })

      expect(html).not_to include('refused')
      expect(recorded.series.map(&:color)).to eq([nil])
      expect(degradation_codes).to include('chart_option_ignored')
      svg = RRD::Charts::SvgRenderer.render(recorded)
      json = RRD::ScriptSafeJson.generate(RRD::Charts::ChartjsEmitter.new(RRD::Charts::ChartLayout.for(recorded)).config)
      [svg, json].each { |text| expect(text).not_to match(/alert|javascript|body\{/) }
    end

    it 'has no colours at all when the parameter is empty' do
      render('id: c, from: stats, colors: ""', { 'stats' => health })

      expect(recorded.series.map(&:color)).to eq([nil])
      expect(recorded.notes).to be_empty
    end
  end

  # -------------------------------------------------------------------------------------
  # B2, B5, B6 through the tag
  # -------------------------------------------------------------------------------------
  describe 'B2 lines, second axis, cumulative' do
    it 'reads line:, y2:, y2_title: and y2_max:' do
      render('id: c, from: stats, y: "created,open_at_end", line: open_at_end, y2: open_at_end, y2_title: "Backlog", y2_max: 100',
             { 'stats' => trend })

      expect(recorded.series.map(&:kind)).to eq(%i[bar line])
      expect(recorded.series.map(&:axis)).to eq(%i[y y2])
      expect(recorded.y2_title).to eq('Backlog')
      expect(recorded.y2_max).to eq(100.0)
    end

    # E2 changed the rule for these lists from "never a variable" to the one every other text
    # parameter follows: QUOTED is literal text, BARE is a variable that falls back to its own
    # spelling. The old example is kept with the quotes it now needs, and the new behaviour has its
    # own examples in the E2 block below.
    it 'keeps a QUOTED series name literal even when the template has a variable of that name' do
      render('id: c, from: stats, y: "created,closed", line: "closed"', { 'stats' => trend, 'closed' => 'created' })

      expect(recorded.series.map(&:kind)).to eq(%i[bar line])
    end

    it 'adds a running total, as a percentage on the second axis' do
      render('id: c, from: stats, y: created, cumulative: created, cumulative_as: percent', { 'stats' => trend })

      expect(recorded.series.map(&:label)).to eq(['Created', 'Cumulative Created (%)'])
      expect(recorded.series.last.values.last).to eq(100.0)
      expect(recorded.series.last.axis).to eq(:y2)
    end

    it 'names the running total with the author\'s cumulative_label when there is exactly one' do
      render('id: c, from: stats, y: created, cumulative: created, cumulative_label: "Running"', { 'stats' => trend })

      expect(recorded.series.last.label).to eq('Running')
    end

    it 'does not apply one cumulative_label to two series' do
      render('id: c, from: stats, y: "created,closed", cumulative: "created,closed", cumulative_label: "Running"',
             { 'stats' => trend })

      expect(recorded.series.map(&:label)).to eq(['Created', 'Closed', 'Cumulative Created', 'Cumulative Closed'])
    end

    it 'uses the plugin\'s own wording through I18n when it is loaded, in the reader\'s language' do
      fake = Module.new do
        # `name:` is optional since E1: the series legends are looked up through I18n too, and
        # those lookups carry only a key and a default.
        def self.t(key, default:, name: nil)
          name.nil? ? default : "#{key}|#{name}|#{default}"
        end
      end
      stub_const('I18n', fake)
      render('id: c, from: stats, y: created, cumulative: created', { 'stats' => trend })

      expect(recorded.series.last.label).to eq('label_reporter_chart_cumulative|Created|Cumulative Created')
    end
  end

  describe 'B5 negate' do
    it 'reads negate: as series names' do
      render('id: c, from: stats, type: stacked_bar, y: "created,closed", negate: closed', { 'stats' => trend })

      expect(recorded.series.last.values).to eq([-2.0, -6.0, -4.0, -3.0])
      expect(recorded.series.last.negated).to be(true)
    end
  end

  describe 'B6 y_max, legend_position, center_text' do
    it 'reads them, with y_max resolvable from a variable' do
      render('id: c, from: stats, y_max: ceiling, legend_position: top', { 'stats' => trend, 'ceiling' => 50 })

      expect(recorded.y_max).to eq(50.0)
      expect(recorded.legend_position).to eq(:top)
    end

    it 'reads center_text as text, quoted or from a variable' do
      render('id: c, from: stats, type: doughnut, y: created, center_text: "68%"', { 'stats' => trend })
      expect(recorded.center_text).to eq('68%')

      render('id: d, from: stats, type: doughnut, y: created, center_text: pct', { 'stats' => trend, 'pct' => '12 open' })
      expect(recorded('d').center_text).to eq('12 open')
    end
  end

  # -------------------------------------------------------------------------------------
  # B4 — width and height, from a variable; height: auto
  # -------------------------------------------------------------------------------------
  describe 'B4 width and height' do
    let(:stats) { { 'buckets' => [{ 'label' => 'a', 'count' => 1 }, { 'label' => 'b', 'count' => 2 }] } }

    it 'reads a literal, as before' do
      render('id: c, from: stats, width: 500, height: 300', { 'stats' => stats })

      expect([recorded.width, recorded.height]).to eq([500, 300])
    end

    it 'resolves a bare name from a variable and a quoted one as text' do
      render('id: c, from: stats, width: panel, height: "250"', { 'stats' => stats, 'panel' => 480 })

      expect([recorded.width, recorded.height]).to eq([480, 250])
    end

    it 'falls back to the default for text that is not a number, and for a variable that is nil' do
      render('id: c, from: stats, width: wide, height: tall', { 'stats' => stats, 'wide' => 'very', 'tall' => nil })

      expect([recorded.width, recorded.height]).to eq([640, 360])
    end

    it 'accepts auto, from a literal or a variable, for the height only' do
      render('id: c, from: stats, orientation: horizontal, height: auto', { 'stats' => stats })
      expect(recorded.auto_height?).to be(true)

      render('id: d, from: stats, height: h', { 'stats' => stats, 'h' => 'auto' })
      expect(recorded('d').auto_height?).to be(true)

      render('id: e, from: stats, width: auto', { 'stats' => stats })
      expect(recorded('e').width).to eq(640)
    end

    it 'clamps at the size limits, at the limit and one past it' do
      render("id: c, from: stats, width: #{RRD::Charts::ChartSpec::MAX_SIZE}, height: #{RRD::Charts::ChartSpec::MAX_SIZE + 1}",
             { 'stats' => stats })

      expect([recorded.width, recorded.height]).to eq([4000, 4000])
    end
  end

  # -------------------------------------------------------------------------------------
  # The collector turns what the options dropped into degradations an author can read
  # -------------------------------------------------------------------------------------
  describe 'what was not applied is published' do
    it 'publishes the options ChartSpec dropped, naming the chart' do
      render('id: c, from: stats, type: pie, center_text: x, y2_max: -3, legend_position: sideways', { 'stats' => { 'buckets' => [{ 'label' => 'a', 'count' => 1 }] } })
      entries = render_context.diagnostics.to_a.select { |entry| entry['code'] == 'chart_option_ignored' }

      expect(entries.length).to eq(3)
      expect(entries.map { |entry| entry['detail'] }.join).to include('center_text', 'legend_position', 'y2_max')
      # `data` is nested one level by `ChartTag#publish_degradations`, which is how every chart degradation has always arrived.
      expect(entries.map { |entry| entry['data']['data']['option'] }).to match_array(%w[center_text y2_max legend_position])
    end

    it 'publishes what only the layout can know' do
      render('id: c, from: stats, y_max: 1', { 'stats' => trend.merge('labels' => %w[a b c d]) })

      expect(degradation_codes).to include('chart_y_max_ignored')
    end

    it 'publishes nothing for a chart without options' do
      render('id: c, from: stats', { 'stats' => { 'buckets' => [{ 'label' => 'a', 'count' => 1 }] } })

      expect(degradation_codes).to be_empty
    end
  end
end

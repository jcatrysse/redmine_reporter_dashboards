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

# CHART POLISH (build E, 2026-12) from the author's side: the markup, through the real tag.
# E1 series names, E2 parameters from variables, E7 which series a pie draws.
RSpec.describe RedmineReporterDashboards::Liquid::Tags::ChartTag, 'polish' do
  RRDP = RedmineReporterDashboards unless defined?(RRDP)

  let(:render_context) { RRDP::Liquid::RenderContext.new(actor: Object.new) }

  def context(assigns)
    registers = { RRDP::Liquid::RenderContext::REGISTER_KEY => render_context }
    Liquid::Context.new({}, assigns, registers)
  end

  def render(markup, assigns)
    described_class.new('chart', markup, []).render(context(assigns))
  end

  def recorded(id = 'c')
    render_context.charts[id]
  end

  def codes
    render_context.diagnostics.to_a.map { |entry| entry['code'] }
  end

  let(:trend) do
    { 'labels' => %w[W1 W2 W3 W4], 'created' => [5, 3, 4, 8], 'closed' => [2, 6, 4, 3],
      'open_at_end' => [40, 37, 37, 42], 'net' => [3, -3, 0, 5] }
  end

  # A reader whose language is not English: the plugin's own lookups answer in Dutch.
  def dutch
    words = { label_reporter_chart_series_created: 'Aangemaakt', label_reporter_chart_series_closed: 'Gesloten',
              label_reporter_chart_series_open_at_end: 'Open aan het einde', label_reporter_aggregation_net: 'Saldo' }
    fake = Module.new
    fake.define_singleton_method(:t) { |key, default: nil, name: nil| words[key] || (name ? "#{name} cumulatief" : default) }
    stub_const('I18n', fake)
  end

  # ===================================================================================
  # E1
  # ===================================================================================
  describe 'E1 series names' do
    it 'prints a time series in the reader\'s words, not the aggregator\'s keys' do
      dutch
      render('id: c, from: stats, y: "created,closed,open_at_end,net"', { 'stats' => trend })

      expect(recorded.series.map(&:label)).to eq(['Aangemaakt', 'Gesloten', 'Open aan het einde', 'Saldo'])
      expect(recorded.series.map(&:key)).to eq(%w[created closed open_at_end net])
    end

    it 'prints English words when nothing translates, never the raw key "open_at_end"' do
      render('id: c, from: stats, y: "created,closed,open_at_end,net"', { 'stats' => trend })

      expect(recorded.series.map(&:label)).to eq(['Created', 'Closed', 'Open at the end of the period', 'Net (created minus closed)'])
    end

    it 'takes the net wording the aggregation tag put in the result, so the two never differ' do
      render('id: c, from: stats, y: net', { 'stats' => trend.merge('net_label' => 'Balance') })

      expect(recorded.series.first.label).to eq('Balance')
    end

    it 'leaves a key it does not know as it is' do
      render('id: c, from: stats, y: "created,open_now"', { 'stats' => trend.merge('open_now' => 7) })

      expect(recorded.series.map(&:label)).to eq(%w[Created open_now])
    end

    it 'matches colors:, line: and negate: on the KEY in a language where the label differs' do
      dutch
      render('id: c, from: stats, y: "created,closed", colors: "created=#112233", line: closed, negate: closed',
             { 'stats' => trend })

      expect(recorded.series.map(&:color)).to eq(['#112233', nil])
      expect(recorded.series.map(&:kind)).to eq(%i[bar line])
      expect(recorded.series.last.negated).to be(true)
      expect(recorded.notes).to be_empty
    end

    it 'renames any series of a multi-series chart with labels:' do
      render('id: c, from: stats, y: "created,closed", labels: "created=Raised, closed=Done"', { 'stats' => trend })

      expect(recorded.series.map(&:label)).to eq(%w[Raised Done])
      expect(recorded.series.map(&:key)).to eq(%w[created closed])
    end

    it 'lets labels: beat the translation, and colors: still match the key' do
      dutch
      render('id: c, from: stats, y: "created,closed", labels: "created=Raised", colors: "created=#112233"', { 'stats' => trend })

      expect(recorded.series.map(&:label)).to eq(%w[Raised Gesloten])
      expect(recorded.series.first.color).to eq('#112233')
    end

    it 'renames a crosstab series and a rollup series too, and records a name that matches nothing' do
      crosstab = { 'rows' => [{ 'label' => 'a', 'counts' => [1, 2] }], 'series' => ['On time', 'Late'],
                   'series_entries' => [{ 'value' => 'on_time' }, { 'value' => 'late' }] }
      render('id: c, from: stats, labels: "on_time=Punctual, nope=X"', { 'stats' => crosstab })

      expect(recorded.series.map(&:label)).to eq(['Punctual', 'Late'])
      expect(recorded.notes.map { |note| note[:data]['option'] }).to eq(['labels'])
    end

    it 'keys a crosstab series on the raw value it grouped on, so on_time is as matchable as created' do
      crosstab = { 'rows' => [{ 'label' => 'a', 'counts' => [1, 2] }], 'series' => ['Op tijd', 'Te laat'],
                   'series_entries' => [{ 'value' => 'on_time' }, { 'value' => 'late' }] }
      render('id: c, from: stats, colors: "on_time=#00AA00, late=#CC0000"', { 'stats' => crosstab })

      expect(recorded.series.map(&:color)).to eq(%w[#00AA00 #CC0000])
      expect(recorded.series.map(&:label)).to eq(['Op tijd', 'Te laat'])
    end

    it 'names a running total after the legend\'s name of its source' do
      dutch
      render('id: c, from: stats, y: created, cumulative: created', { 'stats' => trend })

      expect(recorded.series.last.label).to eq('Aangemaakt cumulatief')
    end

    it 'applies series_label: to a single-series time series' do
      render('id: c, from: stats, y: created, series_label: "Raised"', { 'stats' => trend })

      expect(recorded.series.first.label).to eq('Raised')
    end
  end

  describe 'drill links on a time series (F2)' do
    it 'takes created_urls and closed_urls as the drill links of those series, nil for keys with none' do
      urls = trend.merge('created_urls' => ['u1', nil, 'u3', 'u4'], 'closed_urls' => %w[v1 v2 v3 v4])
      render('id: c, from: stats, y: "created,closed,open_at_end"', { 'stats' => urls })

      expect(recorded.drill_urls).to eq([['u1', nil, 'u3', 'u4'], %w[v1 v2 v3 v4], []])
    end

    it 'has no drill links when no chosen key has any' do
      render('id: c, from: stats, y: "created,open_at_end"', { 'stats' => trend })

      expect(recorded.drill_urls).to be_nil
    end
  end

  # ===================================================================================
  # E2
  # ===================================================================================
  describe 'E2 string-list parameters from variables' do
    it 'reads colors: from a bare variable, so a palette can live in one assign' do
      render('id: c, from: stats, y: "created,closed", colors: palette',
             { 'stats' => trend, 'palette' => 'created=#112233, closed=#445566' })

      expect(recorded.series.map(&:color)).to eq(%w[#112233 #445566])
    end

    it 'reads a positional palette from a variable' do
      render('id: c, from: stats, y: "created,closed", colors: palette', { 'stats' => trend, 'palette' => '#112233, #445566' })

      expect(recorded.series.map(&:color)).to eq(%w[#112233 #445566])
    end

    it 'reads negate:, line:, y2: and labels: from variables' do
      render('id: c, from: stats, y: "created,closed", negate: down, line: lines, y2: second, labels: names',
             { 'stats' => trend, 'down' => 'closed', 'lines' => 'closed', 'second' => 'closed', 'names' => 'closed=Done' })

      expect(recorded.series.last.negated).to be(true)
      expect(recorded.series.last.kind).to eq(:line)
      expect(recorded.series.last.axis).to eq(:y2)
      expect(recorded.series.last.label).to eq('Done')
    end

    it 'reads cumulative: from a variable' do
      render('id: c, from: stats, y: created, cumulative: running', { 'stats' => trend, 'running' => 'created' })

      expect(recorded.series.length).to eq(2)
    end

    it 'falls back to the spelling when the variable is not set, which is what a bare series name needs' do
      render('id: c, from: stats, y: "created,closed", line: closed', { 'stats' => trend })

      expect(recorded.series.map(&:kind)).to eq(%i[bar line])
    end

    it 'reads a bare name as the series when its variable is a number or a list, not as text' do
      render('id: c, from: stats, y: "created,closed", line: closed', { 'stats' => trend, 'closed' => 5 })
      render('id: d, from: stats, y: "created,closed", line: closed', { 'stats' => trend, 'closed' => ['created'] })

      expect(recorded.series.map(&:kind)).to eq(%i[bar line])
      expect(recorded('d').series.map(&:kind)).to eq(%i[bar line])
    end

    it 'records a labels: item that is not name=text instead of dropping it silently' do
      expect(Rails.logger).to receive(:warn).with(/not name=text/)
      render('id: c, from: stats, y: "created,closed", labels: "created=A, B"', { 'stats' => trend })

      expect(recorded.series.first.label).to eq('A')
    end

    it 'keeps a QUOTED list literal, even when a variable of that name exists' do
      render('id: c, from: stats, y: "created,closed", colors: "palette"', { 'stats' => trend, 'palette' => '#112233' })

      expect(recorded.series.map(&:color)).to eq([nil, nil])
      expect(recorded.notes.map { |note| note[:data]['option'] }).to eq(['colors'])
    end

    it 'validates a resolved colour exactly like a literal one: a bad hex is dropped and recorded' do
      render('id: c, from: stats, y: "created,closed", colors: palette',
             { 'stats' => trend, 'palette' => 'created=red, closed=url(javascript:alert(1)), ,#12' })

      expect(recorded.series.map(&:color)).to eq([nil, nil])
      expect(recorded.notes.length).to be >= 2
      expect(JSON.generate(recorded.to_h)).not_to match(/javascript|alert/)
    end

    it 'bounds a list that arrived in a variable: past 100 items the rest is dropped' do
      palette = (1..150).map { |index| "n#{index}=#112233" }.join(',')
      render('id: c, from: stats, y: created, colors: palette', { 'stats' => trend, 'palette' => palette })

      # 100 read, none of them a series: one record per name, not 150.
      expect(recorded.notes.length).to eq(100)
    end

    it 'still reads x:, y: and from: as KEYS, never as variables' do
      render('id: c, from: stats, y: "created,closed"', { 'stats' => trend, 'created' => 'closed' })

      expect(recorded.series.map(&:key)).to eq(%w[created closed])
    end
  end

  # ===================================================================================
  # E7
  # ===================================================================================
  describe 'E7 a pie from a crosstab' do
    let(:crosstab) do
      { 'rows' => [{ 'label' => 'Alpha', 'counts' => [4, 0, 2] }, { 'label' => 'Beta', 'counts' => [0, 0, 5] },
                   { 'label' => 'Gamma', 'counts' => [3, 0, 0] }],
        'series' => %w[Open Closed Late],
        'series_entries' => [{ 'value' => 'open' }, { 'value' => 'closed' }, { 'value' => 'late' }],
        'matrix' => [[4, 0, 2], [0, 0, 5], [3, 0, 0]],
        'cell_urls' => [%w[a0 a1 a2], %w[b0 b1 b2], %w[c0 c1 c2]] }
    end

    it 'draws the first series by default, without the categories that are 0 in it' do
      render('id: c, from: stats, type: pie', { 'stats' => crosstab })

      expect(recorded.series.map(&:label)).to eq(['Open'])
      expect(recorded.categories).to eq(%w[Alpha Gamma])
      expect(recorded.series.first.values).to eq([4.0, 3.0])
    end

    it 'lets the template choose the series with y:, by key or by printed name' do
      render('id: c, from: stats, type: doughnut, y: late', { 'stats' => crosstab })
      render('id: d, from: stats, type: doughnut, y: Late', { 'stats' => crosstab })

      expect(recorded.series.map(&:label)).to eq(['Late'])
      expect(recorded.categories).to eq(%w[Alpha Beta])
      expect(recorded('d').categories).to eq(%w[Alpha Beta])
    end

    it 'takes the drill links of the CHOSEN series, aligned with what is left' do
      render('id: c, from: stats, type: pie, y: late', { 'stats' => crosstab })

      expect(recorded.drill_urls).to eq([%w[a2 b2]])
    end

    it 'refuses a y: that names no series, naming the ones there are, instead of drawing the first' do
      out = render('id: c, from: stats, type: pie, y: nope', { 'stats' => crosstab })

      expect(out).to include('data-rd-chart-refused="invalid"')
      expect(render_context.diagnostics.to_a.map { |entry| entry['detail'].to_s }.join).to match(/nope.*Open/)
    end

    it 'leaves a stacked bar from the same crosstab with all its series, y: or not' do
      render('id: c, from: stats, type: stacked_bar, y: late', { 'stats' => crosstab })

      expect(recorded.series.map(&:label)).to eq(%w[Open Closed Late])
    end

    it 'draws a pie from a crosstab with the second series, in the legend as well as the slices' do
      render('id: c, from: stats, type: pie, y: late', { 'stats' => crosstab })
      layout = RRDP::Charts::ChartLayout.for(recorded)

      expect(layout.legend_entries.map(&:first)).to eq(%w[Alpha Beta])
      expect(layout.slices.length).to eq(2)
    end
  end
end

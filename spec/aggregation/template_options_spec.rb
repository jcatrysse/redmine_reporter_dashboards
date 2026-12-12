# frozen_string_literal: true

require 'logger'
require 'active_support'
require 'active_support/time'
require 'i18n'
require_relative '../spec_helper'

unless defined?(Arel)
  module Arel
    def self.sql(string)
      string
    end
  end
end
module Rails; end unless defined?(Rails)
Rails.define_singleton_method(:logger) { @logger ||= Logger.new(File::NULL) } unless Rails.respond_to?(:logger)

require_relative '../../lib/redmine_reporter_dashboards/aggregation/query_aggregator'
require_relative '../../lib/redmine_reporter_dashboards/aggregation/template_options'

# Build F. The pieces that are pure: the state word, the cutoff, the drill restriction rule, the
# period bounds behind the time-series URLs, and the two edits to a finished crosstab. What they do
# to a real scope and a real query string is proved against Redmine in
# test/unit/reporter_dashboards_aggregate_options_test.rb, including the round trip of every URL.
RSpec.describe RedmineReporterDashboards::Aggregation::TemplateOptions do
  let(:today) { Date.new(2026, 12, 12) }

  describe '.parse_state' do
    it 'reads open and closed in any case, nil for nothing, and :invalid for the rest' do
      expect(described_class.parse_state(' Open ')).to eq('open')
      expect(described_class.parse_state('CLOSED')).to eq('closed')
      expect(described_class.parse_state('')).to be_nil
      expect(described_class.parse_state(nil)).to be_nil
      expect(described_class.parse_state('all')).to eq(:invalid)
      expect(described_class.parse_state('open;closed')).to eq(:invalid)
    end
  end

  describe '.cutoff_time' do
    it 'is the UTC midnight N days before today' do
      expect(described_class.cutoff_time(today, 7)).to eq(Time.utc(2026, 12, 5))
      expect(described_class.cutoff_time(today, 0)).to eq(Time.utc(2026, 12, 12))
    end
  end

  describe 'Restriction' do
    def restriction(state: nil, days: nil)
      described_class::Restriction.new(state: state, closed_days: days, today: today)
    end

    let(:status_c) { { 'field' => 'status_id', 'operator' => 'c', 'values' => [''] } }
    let(:status_o) { { 'field' => 'status_id', 'operator' => 'o', 'values' => [''] } }
    let(:tracker)  { { 'field' => 'tracker_id', 'operator' => '=', 'values' => ['1'] } }

    it 'leaves every element exactly as it was when nothing is set' do
      expect(restriction.apply([tracker])).to eq([tracker])
      expect(restriction.apply([])).to eq([])
      expect(restriction.apply([nil, tracker])).to eq([tracker])
    end

    it 'adds the state to an element that says nothing about status, and not to one that does' do
      expect(restriction(state: 'closed').apply([tracker]))
        .to eq([tracker, { 'field' => 'status_id', 'operator' => 'c', 'values' => [''] }])
      expect(restriction(state: 'open').apply([status_o])).to eq([status_o])
    end

    it 'adds the cutoff on the closed side and nothing on the open side' do
      expect(restriction(days: 5).apply([status_c]))
        .to eq([status_c, { 'field' => 'closed_on', 'operator' => '>=', 'values' => ['2026-12-07T00:00:00Z'] }])
      expect(restriction(days: 5).apply([status_o])).to eq([status_o])
    end

    it 'gives no URL to an element that spans both sides or says nothing about status' do
      expect(restriction(days: 5).apply([tracker])).to be_nil
      expect(restriction(days: 5).apply([])).to be_nil
    end

    it 'treats every element as closed under state: closed, and as open under state: open' do
      expect(restriction(state: 'closed', days: 5).apply([tracker]).map { |f| f['field'] })
        .to eq(%w[tracker_id status_id closed_on])
      expect(restriction(state: 'open', days: 5).apply([tracker]).map { |f| f['field'] })
        .to eq(%w[tracker_id status_id])
    end

    it 'gives no URL to an element whose own status contradicts the state' do
      expect(restriction(state: 'closed').apply([status_o])).to be_nil
      expect(restriction(state: 'open').apply([status_c])).to be_nil
      expect(restriction(state: 'open').apply([status_o])).to eq([status_o])
    end

    it 'is not fooled by an unfinished status filter: the limit is N days, not N + 1' do
      expect(restriction(days: 1).apply([status_c]).last['values']).to eq(['2026-12-11T00:00:00Z'])
    end
  end

  describe "Restriction against the report query's own status filter" do
    def restriction(state: nil, days: nil)
      described_class::Restriction.new(state: state, closed_days: days, today: today)
    end
    let(:status_c) { { 'field' => 'status_id', 'operator' => 'c', 'values' => [''] } }
    let(:status_o) { { 'field' => 'status_id', 'operator' => 'o', 'values' => [''] } }

    before do
      flags = { 1 => false, 2 => false, 3 => false, 5 => true, 6 => true }
      stub_const('IssueStatus', Class.new { define_singleton_method(:pluck) { |*| flags.to_a } })
    end

    def narrowed(filter, inherited, **opts)
      restriction(**opts).apply([filter], inherited, narrow: true)
    end

    it "turns a closed link into the query's closed statuses, as explicit ids" do
      expect(narrowed(status_c, { 'operator' => '=', 'values' => %w[3 5] }))
        .to eq([{ 'field' => 'status_id', 'operator' => '=', 'values' => ['5'] }])
      expect(narrowed(status_c, { 'operator' => '!', 'values' => ['5'] }))
        .to eq([{ 'field' => 'status_id', 'operator' => '=', 'values' => ['6'] }])
    end

    it 'leaves the link out when the query excludes that side or the filter is not a status set' do
      expect(narrowed(status_c, { 'operator' => 'o', 'values' => [''] })).to be_nil
      expect(narrowed(status_o, { 'operator' => 'c', 'values' => [''] })).to be_nil
      expect(narrowed(status_c, { 'operator' => '=', 'values' => ['3'] })).to be_nil
      expect(narrowed(status_c, { 'operator' => 'ev', 'values' => [''] })).to be_nil
    end

    it 'keeps the plain operator when the query allows everything or says the same side' do
      expect(narrowed(status_c, { 'operator' => '*', 'values' => [''] })).to eq([status_c])
      expect(narrowed(status_o, { 'operator' => 'o', 'values' => [''] })).to eq([status_o])
      expect(narrowed(status_c, nil)).to eq([status_c])
    end

    it 'recognises an explicitly OPEN status: false is a flag, not a missing value' do
      expect(restriction(days: 5).apply([{ 'field' => 'status_id', 'operator' => '=', 'values' => ['1'] }]).length).to eq(1)
      closed = restriction(days: 5).apply([{ 'field' => 'status_id', 'operator' => '=', 'values' => ['5'] }])
      expect(closed.map { |f| f['field'] }).to eq(%w[status_id closed_on])
    end

    it 'does not change an element when nothing is restricted and narrowing is not asked for' do
      expect(restriction.apply([status_c], { 'operator' => 'o', 'values' => [''] })).to eq([status_c])
    end
  end

  describe 'TimeSeriesDrill.bounds' do
    subject(:bounds) { described_class::TimeSeriesDrill }

    it 'spans each period type from its first day to its last' do
      expect(bounds.bounds('2026-02', 'month')).to eq([Date.new(2026, 2, 1), Date.new(2026, 2, 28)])
      expect(bounds.bounds('2028-02', 'month')).to eq([Date.new(2028, 2, 1), Date.new(2028, 2, 29)])
      expect(bounds.bounds('2026-Q4', 'quarter')).to eq([Date.new(2026, 10, 1), Date.new(2026, 12, 31)])
      expect(bounds.bounds('2026', 'year')).to eq([Date.new(2026, 1, 1), Date.new(2026, 12, 31)])
      expect(bounds.bounds('2026-W53', 'week')).to eq([Date.new(2026, 12, 28), Date.new(2027, 1, 3)])
      expect(bounds.bounds('2026-12-12', 'day')).to eq([Date.new(2026, 12, 12), Date.new(2026, 12, 12)])
    end

    it 'agrees with the kernel for every key the kernel can label' do
      { 'day' => %w[2026-02-28 2028-02-29], 'week' => %w[2026-W01 2026-W53 2027-W01],
        'month' => %w[2026-12 2026-02], 'quarter' => %w[2026-Q1 2026-Q4], 'year' => %w[2026] }.each do |period, keys|
        keys.each do |key|
          kernel = SqlAggregation::QueryAggregator.send(:period_bucket_range, key, period)
          expect(bounds.bounds(key, period)).to eq(kernel), "#{period} #{key}"
        end
      end
    end

    it 'answers nil for a label that is not of that period type' do
      expect(bounds.bounds('2026-12', 'week')).to be_nil
      expect(bounds.bounds('nonsense', 'month')).to be_nil
      expect(bounds.bounds('2026-13', 'month')).to be_nil
    end
  end

  describe 'CrosstabEdit' do
    def crosstab
      { 'series' => ['A', '(none)', 'No due date'],
        'series_entries' => [{ 'label' => 'A', 'value' => 'a' }, { 'label' => '(none)', 'value' => nil },
                             { 'label' => 'No due date', 'value' => 'no_due_date' }],
        'rows' => [{ 'label' => 'r1', 'counts' => [1, 2, 0], 'cells' => { 'A' => 1, '(none)' => 2, 'No due date' => 0 } },
                   { 'label' => 'r2', 'counts' => [3, 4, 0], 'cells' => { 'A' => 3, '(none)' => 4, 'No due date' => 0 } }],
        'matrix' => [[1, 2, 0], [3, 4, 0]], 'columns' => [4, 6, 0] }
    end

    it 'gives the empty series its own label everywhere a template can read it' do
      result = described_class::CrosstabEdit.relabel_empty_series(crosstab, 'Unassigned')

      expect(result['series']).to eq(['A', 'Unassigned', 'No due date'])
      expect(result['series_entries'][1]['label']).to eq('Unassigned')
      expect(result['rows'].map { |r| r['cells'] }).to eq([{ 'A' => 1, 'Unassigned' => 2, 'No due date' => 0 },
                                                           { 'A' => 3, 'Unassigned' => 4, 'No due date' => 0 }])
      expect(result['rows'].map { |r| r['counts'] }).to eq([[1, 2, 0], [3, 4, 0]])
    end

    it 'does not merge two columns when the new label is already a series label' do
      result = described_class::CrosstabEdit.relabel_empty_series(crosstab, 'A')

      expect(result['series']).to eq(['A', '(none)', 'No due date'])
    end

    it 'leaves a crosstab without an empty series, and a non-crosstab, alone' do
      plain = crosstab.tap { |c| c['series_entries'][1]['value'] = 'x' }
      expect(described_class::CrosstabEdit.relabel_empty_series(plain, 'U')['series']).to eq(['A', '(none)', 'No due date'])
      expect(described_class::CrosstabEdit.relabel_empty_series({ 'buckets' => [] }, 'U')).to eq('buckets' => [])
    end

    it 'drops an all-zero series from every parallel structure' do
      result = described_class::CrosstabEdit.drop_empty_series(crosstab, 'no_due_date')

      expect(result['series']).to eq(['A', '(none)'])
      expect(result['series_entries'].length).to eq(2)
      expect(result['rows'].map { |r| r['counts'] }).to eq([[1, 2], [3, 4]])
      expect(result['rows'].first['cells']).to eq('A' => 1, '(none)' => 2)
      expect(result['matrix']).to eq([[1, 2], [3, 4]])
      expect(result['columns']).to eq([4, 6])
    end

    it 'keeps a fractional column: 0.4 is not zero' do
      data = crosstab.tap { |c| c['rows'][0]['counts'][2] = 0.4 }

      expect(described_class::CrosstabEdit.drop_empty_series(data, 'no_due_date')['series'].length).to eq(3)
    end

    it 'drops nothing when the series is not zero: a non-zero count is never discarded' do
      data = crosstab.tap { |c| c['rows'][0]['counts'][2] = 1 }
      result = described_class::CrosstabEdit.drop_empty_series(data, 'no_due_date')

      expect(result['series'].length).to eq(3)
      expect(result['rows'][0]['counts']).to eq([1, 2, 1])
    end
  end
end

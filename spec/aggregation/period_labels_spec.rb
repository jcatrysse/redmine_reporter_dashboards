# frozen_string_literal: true

require 'i18n'
require_relative '../spec_helper'
require_relative '../../lib/redmine_reporter_dashboards/aggregation/period_labels'

# `label_format:` (build C). The result is rewritten AFTER the aggregation, so the properties
# that matter are what does NOT move: the counts, the raw `value`, the drill `filter`, the
# order. Each example that rewrites a label also asserts those.
RSpec.describe RedmineReporterDashboards::Aggregation::PeriodLabels do
  def apply(result, pattern, period: 'month', group: true, split: false, series: false)
    described_class.apply(result, pattern, period: period, group_period: group,
                                           split_period: split, series: series)
  end

  def bucket(raw, count, label: raw)
    { 'label' => label, 'count' => count, 'value' => raw,
      'filter' => { 'field' => 'created_on', 'operator' => '><', 'values' => %w[a b] } }
  end

  describe '.valid?' do
    ['%b %Y', 'Q%q %Y', '%Y-%m', 'Week %V, %G', '%e %B', '%d/%m/%y', '(%Y)', "d'%y", '100%%'].each do |ok|
      it "accepts #{ok.inspect}" do
        expect(described_class.valid?(ok)).to be(true)
      end
    end

    # Each of these is something strftime would ACCEPT, or markup, or a directive outside
    # the whitelist: the format is validated, never handed to a formatter that knows more.
    ['', '   ', '%Z', '%s', '%-d', '%^b', '%A', '%c', '%x', '%', '%Y%', '<b>%Y</b>', '%Y"', "%Y\n",
     '%Y;', '%Y&amp;', '#{x}', '{{ x }}', '%Y' * 21].each do |bad|
      it "refuses #{bad.inspect}" do
        expect(described_class.valid?(bad)).to be(false)
      end
    end

    it 'allows exactly MAX_LENGTH characters and refuses one more' do
      at = 'a' * described_class::MAX_LENGTH

      expect(described_class.valid?(at)).to be(true)
      expect(described_class.valid?("#{at}a")).to be(false)
    end

    it 'refuses nil' do
      expect(described_class.valid?(nil)).to be(false)
    end
  end

  describe '.start_date' do
    {
      ['2026-05-30', 'day'] => Date.new(2026, 5, 30), ['2026-W22', 'week'] => Date.new(2026, 5, 25),
      ['2026-05', 'month'] => Date.new(2026, 5, 1), ['2026-Q3', 'quarter'] => Date.new(2026, 7, 1),
      ['2026', 'year'] => Date.new(2026, 1, 1),
      # ISO week 1 of 2026 starts in 2025 — the label is the ISO year, not the calendar one.
      ['2026-W01', 'week'] => Date.new(2025, 12, 29)
    }.each do |(key, period), date|
      it "reads #{key} as a #{period}" do
        expect(described_class.start_date(key, period)).to eq(date)
      end
    end

    it 'answers nil for a key that is not of that period, rather than raising' do
      expect(described_class.start_date('2026-13', 'month')).to be_nil
      expect(described_class.start_date('2026-Q5', 'quarter')).to be_nil
      expect(described_class.start_date('2026-W54', 'week')).to be_nil
      expect(described_class.start_date('__rrd_hidden__', 'month')).to be_nil
      expect(described_class.start_date('2026-05', 'quarter')).to be_nil
      expect(described_class.start_date(nil, 'month')).to be_nil
    end
  end

  describe '.render' do
    let(:date) { Date.new(2026, 2, 3) }

    it 'spells every directive' do
      expect(described_class.render(date, '%Y|%y|%G|%m|%d|%e|%V|%q|%%'))
        .to eq('2026|26|2026|02|03|3|06|1|%')
    end

    it 'takes the quarter from the month, at the edges' do
      quarters = (1..12).map { |m| described_class.render(Date.new(2026, m, 1), '%q') }

      expect(quarters).to eq(%w[1 1 1 2 2 2 3 3 3 4 4 4])
    end

    it 'uses the English month names without a locale' do
      expect(described_class.render(date, '%B %b')).to eq('February Feb')
    end

    # A private backend, restored afterwards: translations stored on the shared one also
    # change `I18n.available_locales`, and an example that leaves only :xx available makes
    # the NEXT example's `locale = :en` raise.
    it 'uses the locale\'s month names when it has them' do
      saved = I18n.backend
      begin
        I18n.backend = I18n::Backend::Simple.new
        I18n.config.clear_available_locales_set
        I18n.backend.store_translations(:en, date: {})
        I18n.backend.store_translations(
          :xx, date: { month_names: [nil] + %w[uno dos tres quatro cinco seis siete ocho nueve diez once doce],
                       abbr_month_names: [nil] + %w[u d t q c s si o n di on do] }
        )
        I18n.with_locale(:xx) do
          expect(described_class.render(date, '%B %b')).to eq('dos d')
        end
      ensure
        I18n.backend = saved
        I18n.config.clear_available_locales_set
      end
    end

    it 'does not run a format through anything that could interpret it twice' do
      expect(described_class.render(date, 'Q%q %Y (%%q)')).to eq('Q1 2026 (%q)')
    end
  end

  describe '.apply' do
    describe 'a breakdown over a period axis' do
      let(:result) do
        { 'buckets' => [bucket('2026-01', 3), bucket('2026-02', 0), bucket('2026-03', 5)],
          'total' => 8, 'group_by' => 'period' }
      end

      it 'rewrites the labels and nothing else' do
        before = Marshal.load(Marshal.dump(result))

        expect(apply(result, '%b %Y')).to eq(:applied)

        expect(result['buckets'].map { |b| b['label'] }).to eq(['Jan 2026', 'Feb 2026', 'Mar 2026'])
        [result, before].each { |chart| chart['buckets'].each { |b| b.delete('label') } }
        expect(result['buckets']).to eq(before['buckets'])
        expect(result['total']).to eq(8)
      end

      it 'reads quarters' do
        quarters = { 'buckets' => [bucket('2026-Q1', 1), bucket('2026-Q2', 2)] }

        apply(quarters, 'Q%q %Y', period: 'quarter')

        expect(quarters['buckets'].map { |b| b['label'] }).to eq(['Q1 2026', 'Q2 2026'])
      end

      it 'leaves the Other, the empty and the hidden bucket alone — they hold no period key' do
        mixed = { 'buckets' => [bucket('2026-01', 3),
                                { 'label' => 'Other', 'count' => 1, 'value' => nil },
                                { 'label' => '(none)', 'count' => 2, 'value' => nil }] }

        expect(apply(mixed, '%b %Y')).to eq(:applied)
        expect(mixed['buckets'].map { |b| b['label'] }).to eq(['Jan 2026', 'Other', '(none)'])
      end

      it 'refuses when two periods would read the same, and changes nothing' do
        before = Marshal.load(Marshal.dump(result))

        expect(apply(result, '%Y')).to eq(:ineffective)
        expect(result).to eq(before)
      end

      it 'refuses a label that equals one it keeps, instead of merging two entries (review B2)' do
        mixed = { 'buckets' => [bucket('2026-01', 3), { 'label' => 'Other', 'count' => 1, 'value' => nil }] }
        before = Marshal.load(Marshal.dump(mixed))

        expect(apply(mixed, 'Other')).to eq(:ineffective)
        expect(mixed).to eq(before)
      end

      it 'refuses the same collision on the split axis, where cells are keyed by label' do
        result = { 'series' => %w[2026-01 Other],
                   'series_entries' => [bucket('2026-01', 0), { 'label' => 'Other', 'value' => nil }],
                   'rows' => [{ 'label' => 'Bug', 'value' => '1', 'counts' => [3, 4],
                                'cells' => { '2026-01' => 3, 'Other' => 4 } }] }
        before = Marshal.load(Marshal.dump(result))

        expect(apply(result, 'Other', group: false, split: true)).to eq(:ineffective)
        expect(result).to eq(before)
      end

      it 'refuses an invalid format, and changes nothing' do
        before = Marshal.load(Marshal.dump(result))

        expect(apply(result, '%A')).to eq(:invalid)
        expect(result).to eq(before)
      end

      it 'is ineffective when no axis is a period, and changes nothing' do
        before = Marshal.load(Marshal.dump(result))

        expect(apply(result, '%b %Y', group: false)).to eq(:ineffective)
        expect(result).to eq(before)
      end

      it 'is ineffective when the axis holds no period key at all' do
        other = { 'buckets' => [bucket('Bug', 3)] }

        expect(apply(other, '%b %Y')).to eq(:ineffective)
      end
    end

    describe 'a crosstab' do
      def crosstab
        entries = [bucket('2026-01', 0, label: '2026-01'), bucket('2026-02', 0, label: '2026-02')]
        { 'series' => %w[2026-01 2026-02], 'series_entries' => entries,
          'rows' => [{ 'label' => 'Bug', 'value' => '1', 'total' => 3, 'counts' => [1, 2],
                       'cells' => { '2026-01' => 1, '2026-02' => 2 } },
                     { 'label' => 'Task', 'value' => '2', 'total' => 4, 'counts' => [4, 0],
                       'cells' => { '2026-01' => 4, '2026-02' => 0 } }],
          'matrix' => [[1, 2], [4, 0]],
          'buckets' => [{ 'label' => 'Bug', 'count' => 3, 'value' => '1' }] }
      end

      it 'moves the series, the entries and the cells together when the SPLIT axis is the period' do
        result = crosstab

        expect(apply(result, '%b', group: false, split: true)).to eq(:applied)

        expect(result['series']).to eq(%w[Jan Feb])
        expect(result['series_entries'].map { |e| e['label'] }).to eq(%w[Jan Feb])
        expect(result['rows'].map { |r| r['cells'] }).to eq([{ 'Jan' => 1, 'Feb' => 2 }, { 'Jan' => 4, 'Feb' => 0 }])
        expect(result['rows'].map { |r| r['counts'] }).to eq([[1, 2], [4, 0]])
        expect(result['matrix']).to eq([[1, 2], [4, 0]])
        expect(result['rows'].map { |r| r['label'] }).to eq(%w[Bug Task])
      end

      it 'keeps the drill filters of the series entries' do
        result = crosstab

        apply(result, '%b', group: false, split: true)

        expect(result['series_entries'].map { |e| e['filter']['field'] }).to eq(%w[created_on created_on])
        expect(result['series_entries'].map { |e| e['value'] }).to eq(%w[2026-01 2026-02])
      end

      it 'rewrites the rows and the plain buckets when the GROUP axis is the period' do
        rows = [bucket('2026-01', 3), bucket('2026-02', 4)].map { |b| b.merge('total' => b['count'], 'cells' => {}) }
        result = { 'rows' => rows, 'buckets' => [bucket('2026-01', 3), bucket('2026-02', 4)],
                   'series' => %w[a b], 'series_entries' => [{ 'label' => 'a', 'value' => 'a' }] }

        expect(apply(result, '%b %Y')).to eq(:applied)

        expect(result['rows'].map { |r| r['label'] }).to eq(['Jan 2026', 'Feb 2026'])
        expect(result['buckets'].map { |r| r['label'] }).to eq(['Jan 2026', 'Feb 2026'])
        expect(result['series']).to eq(%w[a b])
      end
    end

    describe 'the time series' do
      it 'rewrites the labels array and leaves the aligned arrays alone' do
        result = { 'labels' => %w[2026-01 2026-02], 'created' => [1, 2], 'closed' => [0, 1] }

        expect(apply(result, '%b %Y', series: true)).to eq(:applied)

        expect(result['labels']).to eq(['Jan 2026', 'Feb 2026'])
        expect(result['created']).to eq([1, 2])
        expect(result['closed']).to eq([0, 1])
      end

      it 'is ineffective when the labels collide' do
        result = { 'labels' => %w[2026-01 2026-02] }

        expect(apply(result, '%Y', series: true)).to eq(:ineffective)
        expect(result['labels']).to eq(%w[2026-01 2026-02])
      end

      it 'is ineffective for labels that are not keys of the period' do
        result = { 'labels' => %w[2026-01 2026-02] }

        expect(apply(result, '%b', period: 'year', series: true)).to eq(:ineffective)
      end
    end
  end
end

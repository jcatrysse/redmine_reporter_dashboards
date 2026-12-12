# frozen_string_literal: true
#
# `label_format:` against REAL period keys. `spec/aggregation/period_labels_spec.rb` feeds the
# formatter keys it was told about; the claim that matters is that the keys the DATABASE
# produces (TO_CHAR on PostgreSQL, DATE_FORMAT on MySQL/MariaDB) are the ones it parses, for
# every period type, across the ISO-year turn the 400-day sweep is built to contain.

require_relative 'adapter_helper'
require_relative '../../lib/redmine_reporter_dashboards/aggregation/period_labels'

if !RrdAdapterHarness.configured?
  RSpec.describe RedmineReporterDashboards::Aggregation::PeriodLabels do
    it 'is skipped without a database URL' do
      skip RrdAdapterHarness.skip_reason
    end
  end
else
  RSpec.describe RedmineReporterDashboards::Aggregation::PeriodLabels, 'over database period keys' do
    H = RrdAdapterHarness unless defined?(H)
    let(:sweep) { H.base_scope.where(project_id: H::PROJECT_SWEEP) }
    labels = described_class

    { 'day' => 30, 'week' => 52, 'month' => 24, 'year' => 10 }.each do |period, periods|
      it "reads every #{period} key the database produced, to the day that bucket starts on" do
        result = SqlAggregation::QueryAggregator.dimension_breakdown(sweep, group_by: 'period',
                                                                            period: period, periods: periods)
        raws = result['buckets'].map { |bucket| bucket['value'] }
        starts = raws.map { |raw| labels.start_date(raw, period) }

        expect(raws.length).to eq(periods)
        expect(starts).to all(be_a(Date))
        # a start date is the first day of ITS OWN bucket: the key it formats back to is the key
        expect(starts.map { |date| H.ruby_label(date, period) }).to eq(raws)
        expect(starts).to eq(starts.sort)
      end
    end

    it 'rewrites a live month axis and leaves every count, value and filter where they were' do
      result = SqlAggregation::QueryAggregator.dimension_breakdown(sweep, group_by: 'period',
                                                                          period: 'month', periods: 12)
      before = Marshal.load(Marshal.dump(result))

      outcome = labels.apply(result, '%b %Y', period: 'month', group_period: true, split_period: false)

      expect(outcome).to eq(:applied)
      expect(result['buckets'].map { |b| b['label'] }).to eq(
        before['buckets'].map { |b| labels.render(labels.start_date(b['value'], 'month'), '%b %Y') }
      )
      %w[count value filter].each do |key|
        expect(result['buckets'].map { |b| b[key] }).to eq(before['buckets'].map { |b| b[key] })
      end
      expect(result['total']).to eq(before['total'])
    end

    it 'moves the columns of a live crosstab with the series, so cell counts keep their column' do
      result = SqlAggregation::QueryAggregator.dimension_breakdown(sweep, group_by: 'tracker', split_by: 'period',
                                                                          period: 'month', periods: 6)
      before = Marshal.load(Marshal.dump(result))

      expect(labels.apply(result, '%b %Y', period: 'month', group_period: false, split_period: true))
        .to eq(:applied)

      expect(result['rows'].map { |row| row['counts'] }).to eq(before['rows'].map { |row| row['counts'] })
      result['rows'].each_with_index do |row, i|
        expect(row['cells'].keys).to eq(result['series'])
        expect(row['cells'].values).to eq(before['rows'][i]['counts'])
      end
      expect(result['series'].length).to eq(6)
      expect(result['series'].uniq.length).to eq(6)
    end
  end
end

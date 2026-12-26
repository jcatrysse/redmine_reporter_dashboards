# frozen_string_literal: true
#
# BUILD C on a real engine: open_closed, on_time, quarter and the due-date period, run through
# `dimension_breakdown` against PostgreSQL or MySQL/MariaDB. The fixture is its own project and
# its own rows (ids from 91_000), removed afterwards, so no other spec's counts move.

require_relative 'adapter_helper'

if !RrdAdapterHarness.configured?
  RSpec.describe 'build C dimensions' do
    it 'is skipped without a database URL' do
      skip RrdAdapterHarness.skip_reason
    end
  end
else
  # After the harness has loaded the aggregator: without a database URL there is none.
  require_relative '../../lib/redmine_reporter_dashboards/aggregation/template_dimensions'

  RSpec.describe SqlAggregation::QueryAggregator, 'build C dimensions against a real database' do
    project_id = 9101
    first_id   = 91_000

    # Dates are relative to the harness clock, in the middle of the current quarter's
    # predecessor so every case sits inside a 4-quarter window whatever day this runs.
    def row(id, status, due, closed_on)
      stamp = (Time.zone.today - 60).to_time.utc + 9 * 3600
      { id: id, project_id: 9101, tracker_id: 1, status_id: status, priority_id: 2, category_id: nil,
        fixed_version_id: nil, author_id: RrdAdapterHarness::ACTORS[:manager], assigned_to_id: nil, parent_id: nil,
        done_ratio: 0, subject: "build c #{id}", description: nil, estimated_hours: nil,
        start_date: nil, due_date: due, created_on: stamp, updated_on: stamp, closed_on: closed_on }
    end

    before(:all) do
      ::Project.insert_all!([{ id: 9101, name: 'Build C', status: 1 }])
      t = Time.zone.today
      at = ->(d, hour) { (t + d).to_time.utc + hour * 3600 }
      ::Issue.insert_all!([
        row(91_001, RrdAdapterHarness::STATUS_NEW, t + 5, nil),                                   # open, due later
        row(91_002, RrdAdapterHarness::STATUS_IN_PROGRESS, nil, nil),                             # open, no due date
        row(91_003, RrdAdapterHarness::STATUS_CLOSED, t - 30, at.call(-30, 23)),                  # closed 23:00 ON its due day
        row(91_004, RrdAdapterHarness::STATUS_CLOSED, t - 30, at.call(-35, 8)),                   # closed 5 days early
        row(91_005, RrdAdapterHarness::STATUS_CLOSED, t - 30, at.call(-29, 0.5)),                 # closed 00:30 the day AFTER
        row(91_006, RrdAdapterHarness::STATUS_CLOSED, nil, at.call(-20, 9)),                      # closed, no due date
        row(91_007, RrdAdapterHarness::STATUS_REJECTED, t - 10, nil),                             # closed status, no closing date
        row(91_008, RrdAdapterHarness::STATUS_NEW, t - 40, at.call(-45, 9))                       # REOPENED: stale closed_on
      ])
    end

    after(:all) do
      ::Issue.where(project_id: 9101).delete_all
      ::Project.where(id: 9101).delete_all
    end

    let(:scope)    { RrdAdapterHarness.base_scope.where(project_id: 9101) }
    let(:no_join)  { ::Issue.where(project_id: 9101) }

    def counts(result)
      result['buckets'].to_h { |b| [b['value'] || b['label'], b['count']] }
    end

    describe 'open_closed' do
      it 'counts by the status flag, both buckets always present' do
        result = described_class.dimension_breakdown(scope, group_by: 'open_closed')

        expect(counts(result)).to eq('open' => 3, 'closed' => 5)
        expect(result['total']).to eq(8)
        expect(result['buckets'].map { |b| b['filter'] }).to eq(
          [{ 'field' => 'status_id', 'operator' => 'o', 'values' => [''] },
           { 'field' => 'status_id', 'operator' => 'c', 'values' => [''] }]
        )
      end

      it 'does not name issue_statuses twice: it works on a scope WITHOUT the status join, and with one' do
        expect(counts(described_class.dimension_breakdown(no_join, group_by: 'open_closed')))
          .to eq('open' => 3, 'closed' => 5)
        expect(counts(described_class.dimension_breakdown(no_join.joins(:status), group_by: 'open_closed')))
          .to eq('open' => 3, 'closed' => 5)
      end

      it 'counts issues, not joined rows, next to a second dimension' do
        result = described_class.dimension_breakdown(scope, group_by: 'open_closed', split_by: 'tracker')

        expect(result['total']).to eq(8)
        expect(result['rows'].map { |r| r['total'] }).to eq([3, 5])
      end
    end

    describe 'on_time' do
      it 'splits closed issues by DAY against the due date, and lets the status decide what is open' do
        result = described_class.dimension_breakdown(scope, group_by: 'on_time')

        # F5 (build F): the open bucket is two. 91_008 is REOPENED (stale closed_on) and due 40
        # days ago, so it is open and past due; the other two are due later or not at all.
        expect(counts(result)).to eq('on_time' => 2, 'late' => 1, 'no_due_date' => 1, 'open_past_due' => 1,
                                     'open_not_due' => 2, 'unknown' => 1)
        # 23:00 on the due day is on time; 00:30 the next day is late; a reopened issue is open.
      end

      it 'has no drill filter on any bucket' do
        result = described_class.dimension_breakdown(scope, group_by: 'on_time')

        expect(result['buckets'].map { |b| b['filter'] }.compact).to eq([])
      end

      it 'works without the status join on the incoming scope' do
        expect(counts(described_class.dimension_breakdown(no_join, group_by: 'on_time'))['on_time']).to eq(2)
      end

      it 'puts every issue of a project that hides the due date into ONE hidden bucket' do
        result = described_class.dimension_breakdown(scope, group_by: 'on_time',
                                                            hidden: { 'due_date' => [9101] }, hidden_label: 'Hidden')

        hidden = result['buckets'].find { |b| b['label'] == 'Hidden' }
        expect(hidden['count']).to eq(8)
        expect(result['buckets'].reject { |b| b['label'] == 'Hidden' }.sum { |b| b['count'] }).to eq(0)
        expect(result['hidden_fields']).to eq(['due_date'])
      end

      it 'is the KPI in one call: completed on time per closing quarter, as a crosstab' do
        result = described_class.dimension_breakdown(scope, group_by: 'period', period: 'quarter', periods: 4,
                                                            date_field: 'closed', split_by: 'on_time')
        series = result['series']
        on_time_total = result['rows'].sum { |row| row['cells'][series.find { |s| s == 'On time' }].to_i }

        expect(on_time_total).to eq(2)
        expect(result['rows'].map { |row| row['label'] }.length).to eq(4)
      end
    end

    describe 'quarter periods' do
      it 'buckets exactly as Ruby labels each date, on this engine' do
        result = described_class.dimension_breakdown(RrdAdapterHarness.base_scope.where(project_id: RrdAdapterHarness::PROJECT_SWEEP),
                                                     group_by: 'period', period: 'quarter', periods: 12)
        expected = RrdAdapterHarness.sweep_dates.group_by { |d| "#{d.year}-Q#{((d.month - 1) / 3) + 1}" }.transform_values(&:size)

        expect(result['buckets'].map { |b| b['value'] }).to eq(described_class.build_labels(12, 'quarter'))
        result['buckets'].each do |b|
          expect(b['count']).to eq(expected.fetch(b['value'], 0)), "quarter #{b['value']}"
        end
      end

      it 'carries a drill filter that spans exactly the quarter' do
        result = described_class.dimension_breakdown(RrdAdapterHarness.base_scope.where(project_id: RrdAdapterHarness::PROJECT_SWEEP),
                                                     group_by: 'period', period: 'quarter', periods: 4)
        filter = result['buckets'].first['filter']
        first, last = described_class.send(:period_bucket_range, result['buckets'].first['value'], 'quarter')

        expect(filter).to eq('field' => 'created_on', 'operator' => '><',
                             'values' => [first.strftime('%Y-%m-%d'), last.strftime('%Y-%m-%d')])
      end

      it 'works on the legacy time series too' do
        result = described_class.aggregate(RrdAdapterHarness.base_scope.where(project_id: RrdAdapterHarness::PROJECT_SWEEP),
                                           period: 'quarter', periods: 8)

        expect(result['labels']).to eq(described_class.build_labels(8, 'quarter'))
        expect(result['created'].sum).to be > 0
      end
    end

    describe 'the due-date period' do
      it 'buckets by due date, stops at the end of the current period, and drills on due_date' do
        result = described_class.dimension_breakdown(scope, group_by: 'period', period: 'quarter', periods: 4,
                                                            date_field: 'due')
        current = described_class.build_labels(1, 'quarter').first
        # the one issue due in 5 days sits in the current quarter or the next, never a stray bucket
        values = result['buckets'].map { |b| b['value'] }

        expect(values).to eq(described_class.build_labels(4, 'quarter'))
        expect(values.last).to eq(current)
        expect(result['buckets'].first['filter']['field']).to eq('due_date')
        expect(result['buckets'].sum { |b| b['count'] }).to be <= 6
      end

      it 'leaves issues without a due date out of the axis rather than in a bucket' do
        result = described_class.dimension_breakdown(scope, group_by: 'period', period: 'year', periods: 3,
                                                            date_field: 'due')

        expect(result['buckets'].sum { |b| b['count'] }).to be <= 6
      end
    end

    it 'counts the same issues however many dimensions are asked for (no row multiplication)' do
      one = described_class.dimension_breakdown(scope, group_by: 'on_time')['total']
      two = described_class.dimension_breakdown(scope, group_by: 'on_time', split_by: 'open_closed')['total']

      expect(two).to eq(one)
    end
  end
end

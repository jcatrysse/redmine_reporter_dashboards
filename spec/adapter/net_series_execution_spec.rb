# frozen_string_literal: true
#
# `net: true` over a REAL time series (build C, C7): the derived series is created minus closed
# of what the database counted, period by period, on whatever engine runs this.

require_relative 'adapter_helper'

if !RrdAdapterHarness.configured?
  RSpec.describe 'net series' do
    it 'is skipped without a database URL' do
      skip RrdAdapterHarness.skip_reason
    end
  end
else
  # After the harness has loaded the aggregator: without a database URL there is none.
  require_relative '../../lib/sql_aggregation/liquid_aggregate_tag'

  RSpec.describe SqlAggregation::LiquidAggregateTag, 'net: true over database counts' do
    let(:harness) { RrdAdapterHarness }
    let(:main) { harness.base_scope.where(project_id: harness::PROJECT_MAIN) }
    let(:tag) { described_class.new('sql_aggregate', 'period: month, periods: 12, net: true', []) }
    let(:ctx) { Liquid::Context.new }

    it 'is created minus closed for every period, aligned with the labels' do
      result = SqlAggregation::QueryAggregator.aggregate(main, period: 'month', periods: 12)
      tag.send(:add_net_series, result, ctx)

      expect(result['net'].length).to eq(result['labels'].length)
      expect(result['net']).to eq(result['created'].zip(result['closed']).map { |c, k| c - k })
      # the fixture closes at least one issue, so the series is not trivially all created
      expect(result["closed"].sum).to be > 0
      expect(result['net'].sum).to eq(result['created'].sum - result['closed'].sum)
    end
  end
end

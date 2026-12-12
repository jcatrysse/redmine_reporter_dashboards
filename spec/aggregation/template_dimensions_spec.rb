# frozen_string_literal: true

require 'logger'
require 'active_support'
require 'active_support/time'
require 'active_support/testing/time_helpers'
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
require_relative '../../lib/redmine_reporter_dashboards/aggregation/template_dimensions'

# Build C. The two dimensions the kernel asks this module for. The SQL itself is proved on a
# real engine (spec/adapter/template_dimensions_execution_spec.rb); here: the shape, the
# drill filters, and that nothing a template says reaches a statement.
RSpec.describe RedmineReporterDashboards::Aggregation::TemplateDimensions do
  let(:open_closed) { described_class.resolve('open_closed', 'open_closed') }
  let(:on_time)     { described_class.resolve('on_time', 'on_time') }
  include ActiveSupport::Testing::TimeHelpers
  around { |example| travel_to(Time.utc(2026, 12, 12, 12)) { example.run } }

  it 'answers nil for a name it does not know, so the kernel can refuse it' do
    expect(described_class.resolve('status', 'status')).to be_nil
    expect(described_class.resolve('on_time; drop table issues', 'x')).to be_nil
  end

  it 'is the kernel\'s own resolver that reaches it, and an unknown name is still refused' do
    expect(SqlAggregation::QueryAggregator.send(:resolve_dimension, 'On_Time', suffix: 'g')).not_to be_nil
    expect(SqlAggregation::QueryAggregator.send(:resolve_dimension, 'wibble', suffix: 'g')).to be_nil
  end

  describe 'open_closed' do
    it 'always lists both buckets, open first' do
      expect(open_closed.fixed_keys).to eq(%w[open closed])
    end

    it 'joins the status through the association, so it is de-duplicated with the query\'s own' do
      scope = Class.new { attr_reader :joined; def joins(*a); @joined = a; self; end }.new

      open_closed.scope_filter.call(scope)

      expect(scope.joined).to eq([:status])
    end

    it 'drills through Redmine\'s own status operators' do
      expect(open_closed.filter_for.call(['open'])).to eq('field' => 'status_id', 'operator' => 'o', 'values' => [''])
      expect(open_closed.filter_for.call(['closed'])).to eq('field' => 'status_id', 'operator' => 'c', 'values' => [''])
      expect(open_closed.filter_for.call(%w[open closed])).to be_nil
      expect(open_closed.filter_for.call(['nonsense'])).to be_nil
    end

    it 'labels from Redmine\'s own open/closed keys' do
      allow(::I18n).to receive(:t).with(:label_open_issues, anything).and_return('open')
      allow(::I18n).to receive(:t).with(:label_closed_issues, anything).and_return('gesloten')

      expect(open_closed.label_map.call(%w[open closed])).to eq('open' => 'open', 'closed' => 'gesloten')
    end

    it 'is a constant statement: no placeholder, no template text' do
      expect(open_closed.sql.to_s).to eq("CASE WHEN issue_statuses.is_closed THEN 'closed' ELSE 'open' END")
    end
  end

  describe 'on_time' do
    it 'lists the outcomes in reading order, with the unknown one only when it exists' do
      expect(on_time.fixed_keys).to eq(%w[on_time late no_due_date open_past_due open_not_due])
      expect(on_time.label_map.call([]).keys).to include('unknown')
    end

    it 'compares DAYS, and lets the status decide what is open' do
      sql = on_time.sql.to_s

      expect(sql).to include('CAST(issues.closed_on AS DATE) <= issues.due_date')
      expect(sql).to start_with('CASE WHEN issue_statuses.is_closed THEN')
      # F5: the open bucket is split by today's UTC day, a date literal the code computed.
      expect(sql).to include("WHEN issues.due_date < DATE '2026-12-12' THEN 'open_past_due'")
      expect(sql).to end_with("ELSE 'open_not_due' END")
    end

    it 'has no drill filter, but names due_date so the visibility mask applies' do
      expect(on_time.filter_for.call(['late'])).to be_nil
      expect(on_time.filter_field).to eq('due_date')
    end
  end
end

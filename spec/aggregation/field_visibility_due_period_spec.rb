# frozen_string_literal: true

require 'logger'
require 'active_support'
require_relative '../spec_helper'
module Rails; end unless defined?(Rails)
Rails.define_singleton_method(:logger) { @logger ||= Logger.new(File::NULL) } unless Rails.respond_to?(:logger)
require_relative '../../lib/redmine_reporter_dashboards/aggregation/field_visibility'

RSpec.describe RedmineReporterDashboards::Aggregation::FieldVisibility, '.apply_due_period_rule' do
  let(:scope) { double('scope') }
  let(:diagnostics) { double('diagnostics', degrade: nil) }
  let(:hidden) { { 'due_date' => [3, 5], 'assigned_to_id' => [3] } }

  def rule(group_by: 'period', split_by: nil, date_field: 'due', hidden: self.hidden)
    described_class.apply_due_period_rule(scope, hidden, diagnostics, group_by: group_by, split_by: split_by,
                                                                       date_field: date_field, tag: 'sql_aggregate')
  end

  it 'leaves out the projects that hide the due date, tells the author, and keeps the other fields masked' do
    left = double('left')
    allow(scope).to receive_message_chain(:where, :not).and_return(left)
    expect(diagnostics).to receive(:degrade).with(:aggregation_hidden_filter, hash_including(fields: 'due_date', projects: 2))

    result_scope, remaining = rule

    expect(result_scope).to equal(left)
    expect(remaining).to eq('assigned_to_id' => [3])
  end

  it 'does nothing for any other date field, or when no axis is a period' do
    expect(rule(date_field: 'created')).to eq([scope, hidden])
    expect(rule(date_field: 'closed')).to eq([scope, hidden])
    expect(rule(group_by: 'status')).to eq([scope, hidden])
  end

  it 'does nothing when the due date is not hidden anywhere' do
    expect(rule(hidden: { 'assigned_to_id' => [3] })).to eq([scope, { 'assigned_to_id' => [3] }])
  end

  it 'applies when the period is the split axis' do
    allow(scope).to receive_message_chain(:where, :not).and_return(:left)

    expect(rule(group_by: 'tracker', split_by: 'Period').first).to eq(:left)
  end
end

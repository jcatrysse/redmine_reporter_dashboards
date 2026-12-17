# frozen_string_literal: true

require_relative 'spec_helper'
require_relative '../lib/redmine_reporter_dashboards/failure_text'
require_relative '../lib/redmine_reporter_dashboards/reporting/diagnostic'
require_relative '../lib/redmine_reporter_dashboards/liquid/execution_policy'

# Round 4, point 2: which failures get a plain sentence, and which one on which surface.
RSpec.describe RedmineReporterDashboards::FailureText do
  def diagnostic(origin, code)
    RedmineReporterDashboards::Reporting::Diagnostic.new(origin: origin, code: code, message: 'm',
                                                         correlation_id: 'c')
  end

  it 'tells a block over the output limit to narrow the query or open the report page' do
    expect(described_class.key(diagnostic(:template, :resource_limit), :block))
      .to eq(:text_reporter_failure_too_large_block)
  end

  it 'leaves the report page out everywhere else' do
    expect(described_class.key(diagnostic(:template, :resource_limit), :page))
      .to eq(:text_reporter_failure_too_large)
    expect(described_class.key(diagnostic(:template, :resource_limit)))
      .to eq(:text_reporter_failure_too_large)
  end

  it 'has a sentence for a render past its deadline, per surface' do
    expect(described_class.key(diagnostic(:template, :deadline_exceeded), :block))
      .to eq(:text_reporter_failure_too_slow_block)
    expect(described_class.key(diagnostic(:template, :deadline_exceeded), :page))
      .to eq(:text_reporter_failure_too_slow)
  end

  it 'gives an engine limit its page sentence on a block too, since no block makes a PDF' do
    expect(described_class.key(diagnostic(:engine, :timeout), :block)).to eq(:text_reporter_failure_pdf_too_slow)
    expect(described_class.key(diagnostic(:engine, :readiness_timeout))).to eq(:text_reporter_failure_pdf_too_slow)
  end

  describe 'the limit the sentence names' do
    def limited(detail)
      RedmineReporterDashboards::Reporting::Diagnostic.new(origin: :template, code: :resource_limit, message: 'm',
                                                           correlation_id: 'c', detail: detail)
    end

    it 'is read from the failure, in megabytes' do
      expect(described_class.options(limited('output_limit=8000000 Liquid::MemoryError: x'))).to eq(limit: '8')
      expect(described_class.options(limited('output_limit=2500000 Liquid::MemoryError: x'))).to eq(limit: '2.5')
    end

    it 'falls back to the limit configured now for the surface' do
      expect(described_class.options(limited('Liquid::MemoryError: x'), :block)).to eq(limit: '2')
      expect(described_class.options(limited(nil), :page)).to eq(limit: '16')
      expect(described_class.options(limited([{ 'output_limit' => 1 }]), :page)).to eq(limit: '16')
    end

    it 'is in every locale, so no translation prints a bare placeholder' do
      Dir[File.expand_path('../config/locales/*.yml', __dir__)].each do |file|
        text = File.read(file, encoding: 'UTF-8')
        %w[text_reporter_failure_too_large_block text_reporter_failure_too_large].each do |key|
          expect(text[/^  #{key}: .*$/]).to include('%{limit}'), "#{key} in #{File.basename(file)}"
        end
      end
    end
  end

  it 'tells a block that its images are too large, and leaves the page its message with both sizes' do
    expect(described_class.key(diagnostic(:assets, :resource_limit), :block)).to eq(:text_reporter_failure_assets_too_large_block)
    expect(described_class.key(diagnostic(:assets, :resource_limit), :page)).to be_nil
  end

  it 'has nothing to add for a failure the reader cannot act on' do
    expect(described_class.key(diagnostic(:template, :syntax_error), :block)).to be_nil
    expect(described_class.key(diagnostic(:engine, :engine_crashed))).to be_nil
    expect(described_class.key(diagnostic(:batch, :resource_limit))).to be_nil
    expect(described_class.key(diagnostic(:assets, :resource_limit))).to be_nil
    expect(described_class.key(diagnostic(:assets, :asset_unresolved), :block)).to be_nil
    expect(described_class.key(nil)).to be_nil
  end

  it 'names only keys that exist in every locale file' do
    keys = described_class::KEYS.values.flat_map(&:values).uniq
    Dir[File.expand_path('../config/locales/*.yml', __dir__)].each do |file|
      text = File.read(file, encoding: 'UTF-8')
      keys.each { |key| expect(text).to match(/^  #{key}: /), "#{key} missing in #{File.basename(file)}" }
    end
  end
end

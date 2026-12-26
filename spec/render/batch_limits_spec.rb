# frozen_string_literal: true

require_relative '../spec_helper'
require_relative '../../lib/redmine_reporter_dashboards/render/batch_limits'

module RedmineReporterDashboards
  module Render
    RSpec.describe BatchLimits do
      def limits(settings, logger = nil)
        described_class.from_settings(settings, logger: logger)
      end

      it 'defaults to what the guard enforces on its own: 50 documents and 300 seconds' do
        [nil, {}, { 'batch_max_documents' => ' ', 'batch_timeout_seconds' => '' }].each do |settings|
          expect([limits(settings).max_documents, limits(settings).timeout_seconds]).to eq([50, 300])
          expect(limits(settings).dropped).to be_empty
        end
      end

      it 'takes a value at either bound, with string or symbol keys' do
        expect(limits('batch_max_documents' => '500').max_documents).to eq(500)
        expect(limits(batch_max_documents: '1').max_documents).to eq(1)
        expect(limits('batch_timeout_seconds' => ' 3600 ').timeout_seconds).to eq(3600)
        expect(limits('batch_timeout_seconds' => '10').timeout_seconds).to eq(10)
      end

      it 'falls back to the default one past either bound, and records why' do
        over = limits('batch_max_documents' => '501', 'batch_timeout_seconds' => '9')

        expect([over.max_documents, over.timeout_seconds]).to eq([50, 300])
        expect(over.dropped).to match([hash_including(reason: 'outside 1 to 500; using 50'),
                                       hash_including(reason: 'outside 10 to 3600; using 300')])
        expect(limits('batch_max_documents' => '0').max_documents).to eq(50)
        expect(limits('batch_timeout_seconds' => '3601').timeout_seconds).to eq(300)
      end

      it 'refuses what is not a whole number and logs it' do
        logger = double('logger')
        expect(logger).to receive(:warn).with(/batch_max_documents="many" dropped: not a whole number; using 50/)

        expect(limits({ 'batch_max_documents' => 'many' }, logger).max_documents).to eq(50)
      end

      it 'hands both limits to the guard, the time in milliseconds' do
        allow(described_class).to receive(:current)
          .and_return(limits('batch_max_documents' => '120', 'batch_timeout_seconds' => '60'))

        guard = described_class.guard

        expect([guard.max_documents, guard.batch_timeout_ms]).to eq([120, 60_000])
      end

      # A caller that built its own guard would keep the default whatever the setting says.
      it 'is the only place in the plugin that builds a guard' do
        root = File.expand_path('../..', __dir__)
        builders = Dir[File.join(root, '{app,lib}/**/*.{rb,rake,erb}')].select do |file|
          File.read(file, encoding: 'UTF-8').include?('BatchGuard.new(')
        end

        expect(builders.map { |file| File.basename(file) }).to eq(['batch_limits.rb'])
      end
    end
  end
end

# frozen_string_literal: true

require 'stringio'
require_relative '../lib/redmine_reporter_dashboards/liquid/template_renderer'

# Where this plugin's tags are registered, against the REAL Liquid gem (build AN, 2026-12-18;
# before it, `Compat.register_liquid_tag` and Redmine 7 migration work item 5).
#
# What has to hold: a tag registered here is the tag this plugin's renderer finds, on every
# Liquid this suite runs against (4.x and 5.x in CI); no deprecation is printed while
# registering; and where Liquid has environments, no other plugin's template sees the tag.
module RedmineReporterDashboards
  module Liquid
    RSpec.describe IsolatedEnvironment do
      let(:probe) do
        Class.new(::Liquid::Tag) do
          def render(_context)
            'probe-rendered'
          end
        end
      end

      def capture_stderr
        old = $stderr
        $stderr = StringIO.new
        yield
        $stderr.string
      ensure
        $stderr = old
      end

      def render(source)
        TemplateRenderer.new(policy: ExecutionPolicy.widget)
                        .render(source, render_context: RenderContext.new(actor: Object.new))
      end

      it 'registers a tag that this plugin\'s renderer then resolves' do
        described_class.register_tag('rrd_iso_probe', probe)

        result = render('a{% rrd_iso_probe %}b')

        expect(result).to be_success
        expect(result.body).to eq('aprobe-renderedb')
      end

      # Liquid warns ONCE PER PROCESS (`Liquid::Deprecations.warned`), and other spec_liquid
      # files call Template.register_tag first, so the set is cleared for the example.
      it 'says nothing on stderr while registering, where Template.register_tag warns on 5.5+' do
        ::Liquid::Deprecations.warned.clear if defined?(::Liquid::Deprecations)

        out = capture_stderr { described_class.register_tag('rrd_iso_quiet', probe) }

        expect(out).not_to include('DEPRECATION')
      end

      it 'answers filters from Liquid and the modules it is given, not from the global strainer' do
        foreign = Module.new do
          def rrd_iso_foreign(input)
            input
          end
        end
        ::Liquid::Template.register_filter(foreign)

        strainer = described_class.strainer_class(Filters.modules)

        expect(strainer.invokable?('upcase')).to be(true)
        expect(strainer.invokable?('json')).to be(true)
        expect(strainer.invokable?('rrd_iso_foreign')).to be(false)
      end

      if RedmineReporterDashboards::Compat.liquid_environments?
        it 'keeps the tag out of the registry every other template parses with (Liquid 5.5+)' do
          expect(::Liquid::Template).not_to receive(:register_tag)

          described_class.register_tag('rrd_iso_private', probe)

          expect(::Liquid::Environment.default.tags['rrd_iso_private']).to be_nil
          expect { ::Liquid::Template.parse('{% rrd_iso_private %}') }
            .to raise_error(::Liquid::SyntaxError, /Unknown tag 'rrd_iso_private'/)
        end
      else
        it 'also registers it with Template.register_tag, the only registry the parser reads ' \
           '(4.x, 5.0-5.4)' do
          described_class.register_tag('rrd_iso_global', probe)

          expect(::Liquid::Template.tags['rrd_iso_global']).to eq(probe)
        end
      end
    end
  end
end

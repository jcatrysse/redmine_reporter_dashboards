# frozen_string_literal: true

# What a capture holds when `| escape` is used inside it (build F, F10, 2026-12-12), measured
# before the authoring guide said anything. The guide's rule is "escape once, when a value is
# printed, and never on a value you keep": the examples below are that rule, asserted on bytes.
#
# They discriminate between the two readings. A capture that held the plain text would print
# `R&amp;D` for `{{ c | split ... | join ... }}` in both cases, and one that escaped a split
# result only once would not print `&amp;amp;` in the first example.

require 'liquid'
require 'json'

require_relative 'support/drop_fakes'
require_relative '../lib/redmine_reporter_dashboards/liquid/drops'
require_relative '../lib/redmine_reporter_dashboards/liquid/template_renderer'

module RedmineReporterDashboards
  module Liquid
    RSpec.describe 'a capture and | escape' do
      before do
        skip 'run with the real gem: rspec -r liquid spec_liquid' unless defined?(::Liquid::VERSION)
      end

      VALUE = 'R&D <b> "x", y'
      ONCE  = 'R&amp;D &lt;b&gt; &quot;x&quot;'

      let(:renderer) { TemplateRenderer.new(policy: ExecutionPolicy.report) }

      def render(source)
        result = renderer.render(source, render_context: RenderContext.new(actor: Object.new),
                                         assigns: { 'v' => VALUE })
        raise "render failed: #{result.to_h}" if result.failure?

        result.body
      end

      it 'prints a capture of an escaped value once escaped' do
        expect(render('{% capture c %}{{ v | escape }}{% endcapture %}[{{ c }}]'))
          .to eq("[#{ONCE}, y]")
      end

      it 'holds the ESCAPED text, so a plain-text filter over it is escaped again when printed' do
        out = render('{% capture c %}{{ v | escape }}{% endcapture %}[{{ c | split: "," | join: "|" }}]')

        expect(out).to eq("[#{ONCE.gsub('&', '&amp;')}| y]")
        expect(out).to include('&amp;amp;D')
      end

      it 'counts the entities in its size and equals the escaped text, not the value' do
        out = render('{% capture c %}{{ v | escape }}{% endcapture %}[{{ c | size }}][{% if c == v %}plain{% else %}escaped{% endif %}]')

        expect(out).to eq("[#{"#{ONCE}, y".length}][escaped]")
      end

      it 'is right without the | escape: the capture holds the value, printed escaped once' do
        out = render('{% capture c %}{{ v }}{% endcapture %}[{{ c | split: "," | join: "|" }}][{% if c == v %}plain{% else %}escaped{% endif %}]')

        expect(out).to eq("[#{ONCE}| y][plain]")
        expect(out).not_to include('&amp;amp;')
      end
    end
  end
end

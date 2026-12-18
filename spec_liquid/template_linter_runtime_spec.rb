# frozen_string_literal: true

# See `execution_policy_spec.rb`'s header: the real gem, its own rspec invocation.
require 'liquid'

require_relative '../lib/redmine_reporter_dashboards/template_linter'
require_relative '../lib/redmine_reporter_dashboards/liquid/template_renderer'

# BUILD C. The three linter rules that ask the runtime (`liquid.parse_error`,
# `liquid.unknown_filter`, `liquid.unknown_accessor`), answered by the REAL Liquid and the
# REAL drop reference. `spec/template_linter_spec.rb` drives the same rules through an
# injected `Knowledge` because it loads a stub Liquid; what this file adds is the proof that
# the knowledge the linter gathers for itself is the knowledge the renderer acts on — the
# only thing that makes "the lint says it breaks" mean "it breaks".
module RedmineReporterDashboards
  RSpec.describe TemplateLinter, 'against the real runtime' do
    before do
      skip 'run with the real gem: rspec -r liquid spec_liquid' unless defined?(::Liquid::VERSION)
    end

    def findings(body, rule)
      described_class.lint(body).select { |finding| finding.rule == rule }
    end

    describe 'the knowledge it gathers' do
      subject(:knowledge) { described_class.runtime_knowledge }

      it 'knows Liquid\'s filters and this plugin\'s, and not nl2br' do
        expect(knowledge.filter?('upcase')).to be(true)
        expect(knowledge.filter?('newline_to_br')).to be(true)
        expect(knowledge.filter?('json')).to be(true)
        expect(knowledge.filter?('nl2br')).to be(false)
      end

      it 'knows the accessors of the drops it checks, from the drop reference' do
        expect(knowledge.accessors_of('issue')).to include('subject', 'assignee', 'status', 'closed?')
        expect(knowledge.accessors_of('issue')).not_to include('assigned_to')
        expect(knowledge.accessors.keys).to match_array(described_class::CHECKED_DROP_VARIABLES)
      end
    end

    describe 'liquid.unknown_filter' do
      it 'flags nl2br, which the renderer would refuse' do
        found = findings("a\n{{ issue.subject | nl2br }}", 'liquid.unknown_filter')

        expect(found.map(&:line)).to eq([2])
        expect(found.first.message).to include('Use `newline_to_br`')
      end

      it 'is consistent with the renderer: what it flags fails, what it passes renders' do
        renderer = Liquid::TemplateRenderer.new(policy: Liquid::ExecutionPolicy.preview)
        context  = Liquid::RenderContext.new(actor: Object.new)

        bad  = renderer.render('{{ x | nl2br }}', render_context: context, assigns: { 'x' => 'a' })
        good = renderer.render('{{ x | newline_to_br }}', render_context: context, assigns: { 'x' => 'a' })

        expect(bad).to be_failure
        expect(good).to be_success
        expect(findings('{{ x | nl2br }}', 'liquid.unknown_filter').length).to eq(1)
        expect(findings('{{ x | newline_to_br }}', 'liquid.unknown_filter')).to eq([])
      end

      # Build AN: what another plugin registers process-wide is not a filter here, because
      # the renderer does not see it either (`Liquid::IsolatedEnvironment`).
      it 'flags a filter only another plugin registered globally, which the renderer refuses' do
        foreign = Module.new do
          def rrd_lint_foreign(input)
            input
          end
        end
        ::Liquid::Template.register_filter(foreign)
        renderer = Liquid::TemplateRenderer.new(policy: Liquid::ExecutionPolicy.preview)
        context  = Liquid::RenderContext.new(actor: Object.new)

        expect(renderer.render('{{ "a" | rrd_lint_foreign }}', render_context: context)).to be_failure
        expect(findings('{{ x | rrd_lint_foreign }}', 'liquid.unknown_filter').length).to eq(1)
      end

      it 'does not flag every filter the plugin ships' do
        names = Liquid::Filters::OWNED.keys - Liquid::Filters::REMOVED.keys
        body  = names.map { |name| "{{ x | #{name} }}" }.join("\n")

        expect(findings(body, 'liquid.unknown_filter')).to eq([])
      end
    end

    describe 'liquid.unknown_accessor' do
      it 'flags issue.assigned_to and names issue.assignee' do
        found = findings("{{ issue.assigned_to.name }}\n{{ issue.assignee.name }}", 'liquid.unknown_accessor')

        expect(found.map(&:line)).to eq([1])
        expect(found.first.message).to include('Use `issue.assignee`')
      end

      it 'accepts every accessor the issue drop declares' do
        names = Liquid::DropReference.sections.find { |section| section.variable == 'issue' }
                                     .accessors.map(&:name)
        body = names.map { |name| "{{ issue.#{name} }}" }.join("\n")

        expect(findings(body, 'liquid.unknown_accessor')).to eq([])
      end
    end

    describe 'liquid.parse_error' do
      it 'reports a strict-parse failure with the line the parser gave' do
        found = findings("<p>ok</p>\n<p>ok</p>\n{% if issue.subject == %}x{% endif %}", 'liquid.parse_error')

        expect(found.length).to eq(1)
        expect(found.first.line).to eq(3)
        expect(found.first.message).to include('is not a valid expression')
      end

      it 'reports an unclosed block at the line it was opened' do
        found = findings("a\nb\n{% if x %}\nc", 'liquid.parse_error')

        expect(found.map(&:line)).to eq([4])
      end

      it 'reports a body nested too deep for Liquid instead of raising (review B1)' do
        body  = ('{% if a %}' * 200) + ('{% endif %}' * 200)
        found = nil

        expect { found = findings(body, 'liquid.parse_error') }.not_to raise_error
        expect(found.length).to eq(1)
        expect(found.first.message).to include('Nesting too deep')
      end

      it 'says nothing for a template that parses' do
        expect(findings("{% for issue in issues %}{{ issue.subject }}{% endfor %}", 'liquid.parse_error')).to eq([])
      end
    end

    describe 'the renderer\'s own syntax failure, which the linter reuses' do
      let(:renderer) { Liquid::TemplateRenderer.new(policy: Liquid::ExecutionPolicy.preview) }

      it 'carries the line, which a Liquid 5 syntax error has only when asked for it' do
        failure = renderer.syntax_failure("a\n\n{{ x | }}")

        expect(failure).not_to be_nil
        expect(failure.code).to eq(:syntax_error)
        expect(failure.line).to eq(3)
      end

      it 'answers nil for a template that parses' do
        expect(renderer.syntax_failure('{{ x }}')).to be_nil
      end
    end
  end
end

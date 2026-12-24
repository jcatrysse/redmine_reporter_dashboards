# frozen_string_literal: true

require_relative '../spec_helper'
require_relative '../../lib/redmine_reporter_dashboards/reporting/report_run'
require_relative '../../lib/redmine_reporter_dashboards/assets'
require_relative '../../lib/redmine_reporter_dashboards/render/engines/chromium_cdp'
require_relative '../../lib/redmine_reporter_dashboards/render/pdf_inspector'

# BUILD D (D1 and D2), THROUGH THE PRODUCTION PATH AND A REAL BROWSER.
#
# `spec/conformance/F-09`..`F-13` prove the ENGINE honours a readiness request. They cannot
# see whether `ReportRun` makes one: they build their own `DocumentRequest`. Until this
# build it did not, so a template that drew with its own JavaScript was printed at `load`,
# before it had drawn, and nothing anywhere failed.
#
# So this goes through `ReportRun#call(pdf: true)` with the real Chromium adapter, and
# asserts on the TEXT OF THE PDF rather than on a request object. Behind `RRD_CONFORMANCE=1`
# because it needs a browser (the same arrangement as `chromium_containment_spec.rb`).
module ProductionReadinessSpecSupport
  SHELL = '<script src="/plugin_assets/redmine_reporter_dashboards/javascripts/chart_shell.js"></script>'

  # `begin()` runs while the document is still parsing and `end()` 1.5 s later: the draw
  # is late, which is the whole subject. `load` fires long before it.
  def self.late_document(shell: true)
    '<!DOCTYPE html><html><body><p id="out">NOT-YET-DRAWN</p>' \
      "#{shell ? SHELL : '<script>window.__rd = { begin: function () {}, end: function () {} };</script>'}" \
      '<script>window.__rd.begin();' \
      'setTimeout(function () {' \
      "document.getElementById('out').textContent = 'LATE-DRAWN-MARKER';" \
      'window.__rd.end(); }, 1500);</script></body></html>'
  end

  Template = Struct.new(:id, :name, :content, :source, :output, :orientation, :page_size,
                        :margins, :project, :engine_hint, :page_header, :page_footer,
                        keyword_init: true) do
    def engine_hint_or_nil
      engine_hint
    end

    def page_header_furniture(values = {})
      RedmineReporterDashboards::Render::PageFurniture.parse(page_header, values: values)
    end

    def page_footer_furniture(values = {})
      RedmineReporterDashboards::Render::PageFurniture.parse(page_footer, values: values)
    end
  end

  Scope = Struct.new(:size) do
    def count
      size
    end

    def limit(_value)
      self
    end

    def to_a
      [Struct.new(:id).new(1)]
    end

    def limit_value
      nil
    end

    def to_sql
      'SELECT 1'
    end
  end

  class Renderer
    def initialize(body)
      @body = body
    end

    def render(_source, **_kwargs)
      RedmineReporterDashboards::Liquid::TemplateRenderer::Document.new(
        body: @body, duration_ms: 1, output_class: :report
      )
    end
  end

  def self.run(body, **template_attrs)
    template = Template.new(id: 1, name: 'Receipt', content: 'x', source: 'issues',
                            output: 'combined', orientation: 'portrait', page_size: 'A4',
                            margins: nil, project: nil, **template_attrs)
    RedmineReporterDashboards::Reporting::ReportRun.new(
      template: template, actor: Object.new, scope: Scope.new(1),
      guard: RedmineReporterDashboards::Render::BatchGuard.new(max_documents: 5),
      template_renderer: Renderer.new(body), engine_preference: nil,
      engine: RedmineReporterDashboards::Render::Engines::ChromiumCdp,
      asset_resolver: lambda do |engine_capabilities:|
        RedmineReporterDashboards::Assets::Resolver.new(
          policy: RedmineReporterDashboards::Assets::Policy.bundled,
          local_store: RedmineReporterDashboards::Assets::LocalStore.new(
            roots: RedmineReporterDashboards::Assets::BundledAssets.roots, mappers: []
          ),
          engine_capabilities: engine_capabilities,
          origin: RedmineReporterDashboards::Assets::Origin.new, fetcher: nil
        )
      end
    ).call(pdf: true)
  end
end

RSpec.describe 'the production render path against a real Chromium' do
  before(:all) do
    skip 'needs a real browser; the render-smoke job is where this runs' unless
      ENV['RRD_CONFORMANCE'] == '1'
  end

  inspector = RedmineReporterDashboards::Render::PdfInspector

  # D1. The marker exists only after a 1.5 s timer. Red on the old code: no readiness was
  # requested, Chromium answered `:not_requested`, and the PDF said NOT-YET-DRAWN.
  it 'prints a template that draws late AFTER it has drawn' do
    outcome = ProductionReadinessSpecSupport.run(ProductionReadinessSpecSupport.late_document)

    expect(outcome.diagnostic).to be_nil, outcome.diagnostic.inspect
    text = inspector.flat_text(outcome.documents.first.bytes)
    expect(text).to include('LATE-DRAWN-MARKER')
    expect(text).not_to include('NOT-YET-DRAWN')
  end

  # The cost side of the same decision: a document that never loads the shell must not be
  # asked to answer, or every plain report would wait out the 10 s timeout.
  it 'does not make a document without the shell wait for an answer it cannot give' do
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    outcome = ProductionReadinessSpecSupport.run(
      '<!DOCTYPE html><html><body><p>Server-side report</p></body></html>'
    )
    elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started

    expect(outcome.diagnostic).to be_nil
    expect(outcome.degradations.map { |d| d.capability.to_sym }).not_to include(:readiness_timeout)
    expect(elapsed).to be < 8
  end

  # D2. "Page 1 of 2" needs two pages: the body is taller than one A4.
  it 'prints the template header and footer on every page' do
    body = '<!DOCTYPE html><html><body>' \
           '<div style="height:1500px">first</div><div>second page</div></body></html>'
    outcome = ProductionReadinessSpecSupport.run(
      body, page_header: 'Handover form | {{template}}', page_footer: 'Page {{page}} of {{pages}}'
    )

    expect(outcome.diagnostic).to be_nil, outcome.diagnostic.inspect
    bytes = outcome.documents.first.bytes
    expect(inspector.page_count(bytes)).to eq(2)
    expect(inspector.flat_text(bytes, page: 1)).to include('Page 1 of 2', 'Handover form', 'Receipt')
    expect(inspector.flat_text(bytes, page: 2)).to include('Page 2 of 2')
  end
end

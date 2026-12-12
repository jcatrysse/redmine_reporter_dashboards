# frozen_string_literal: true

# Renders the build-E scenarios through the REAL `{% chart %}` tag and the real emitters into
# static pages, one for the screen path (Chart.js canvas) and one for the PDF path (inline SVG).
# Synthetic data only. Usage:
#
#   BUNDLE_GEMFILE=redmine/Gemfile bundle exec ruby render.rb <plugin root> <output dir>
#
# `capture.mjs` then screenshots the pages. Run it once against the commit before build E and
# once against this one; parameters the old tag does not know are simply ignored, which is
# what an author got.
require 'json'
require 'logger'
require 'date'
require 'active_support'
require 'i18n'
require 'liquid'

root, out = ARGV
abort 'usage: render.rb <plugin root> <output dir>' unless root && out
module Rails; def self.logger = (@logger ||= Logger.new(File::NULL)); end unless defined?(Rails)
require File.join(root, 'lib/redmine_reporter_dashboards/liquid/tags/chart_tag')
RRD = RedmineReporterDashboards

I18n.enforce_available_locales = false
I18n.load_path += Dir[File.join(root, 'config/locales/{en,nl}.yml')]

weeks = %w[W01 W02 W03 W04 W05 W06 W07 W08]
FLOW = { 'labels' => weeks, 'created' => [5, 3, 4, 8, 6, 2, 7, 4], 'closed' => [2, 6, 4, 3, 5, 2, 6, 5],
         'open_at_end' => [40, 37, 37, 42, 43, 43, 44, 43], 'net' => [3, -3, 0, 5, 1, 0, 1, -1] }.freeze
STATUS_LONG = %w[New In\ progress Waiting\ for\ customer\ feedback Resolved Closed Rejected Duplicate].freeze
CROSS = { 'rows' => [['Alpha', [4, 0, 2]], ['Beta', [0, 0, 5]], ['Gamma', [3, 0, 0]], ['Delta', [6, 0, 1]], ['Epsilon', [0, 0, 0]]]
            .map { |label, counts| { 'label' => label, 'counts' => counts } },
          'series' => ['Open', 'Closed', 'Late'],
          'series_entries' => [{ 'value' => 'open' }, { 'value' => 'closed' }, { 'value' => 'late' }],
          'matrix' => [[4, 0, 2], [0, 0, 5], [3, 0, 0], [6, 0, 1], [0, 0, 0]] }.freeze

def buckets(names, values)
  { 'buckets' => names.each_with_index.map { |name, index| { 'label' => name, 'count' => values[index] } } }
end

SCENARIOS = {
  'e1-series-names-nl' => { locale: :nl, assigns: { 'stats' => FLOW },
                            markup: 'id: s, from: stats, y: "created,closed,open_at_end", line: open_at_end, y2: open_at_end, ' \
                                    'title: "Flow per week", width: 640' },
  'e1-labels-rename' => { assigns: { 'stats' => FLOW, 'palette' => 'created=#0072B2, closed=#D55E00' },
                          markup: 'id: s, from: stats, y: "created,closed", colors: palette, ' \
                                  'labels: "created=Raised, closed=Resolved", title: "Raised and resolved"' },
  'e3-colors-cycle' => { assigns: { 'b' => buckets(%w[One Two Three Four Five Six], [6, 5, 4, 3, 2, 1]) },
                         markup: 'id: s, from: b, type: doughnut, colors: "#1B9E77, #D95F02, #7570B3", width: 520' },
  'e4-legend-wraps' => { assigns: { 'b' => buckets(STATUS_LONG, [9, 7, 5, 4, 3, 2, 1]) },
                         markup: 'id: s, from: b, type: doughnut, legend_position: bottom, width: 460, height: auto, title: "By status"' },
  'e4-legend-hard-limit' => { assigns: { 'b' => buckets((1..30).map { |i| "Category number #{i}" }, (1..30).to_a) },
                              markup: 'id: s, from: b, type: doughnut, legend_position: bottom, width: 560, height: auto' },
  'e5-xtitle-legend' => { assigns: { 'x' => { 'rows' => %w[Alpha Beta Gamma].each_with_index.map { |n, i| { 'label' => n, 'counts' => [3 + i, 5 - i, 2, 4] } },
                                              'series' => ['Waiting for customer', 'In progress', 'Resolved this month', 'Rejected'] } },
                          markup: 'id: s, from: x, type: stacked_bar, orientation: horizontal, x_title: "Issues per team (open, by priority)", ' \
                                  'legend_position: bottom, width: 640, height: auto' },
  'e6-count-axes' => { assigns: { 'b' => buckets(%w[Alpha Beta Gamma Delta], [1, 2, 2, 1]) },
                       markup: 'id: s, from: b, title: "Issues per team", width: 480' },
  'e7-pie-crosstab' => { assigns: { 'x' => CROSS },
                         markup: 'id: s, from: x, type: doughnut, y: late, title: "Late issues per team", width: 520' }
}.freeze

def page(title, body, extra_head = '')
  "<!doctype html><html lang=\"en\"><head><meta charset=\"utf-8\"><title>#{title}</title>#{extra_head}" \
  "<style>body{margin:16px;background:#fff;color:#212529;font:13px \"Noto Sans\",system-ui,sans-serif}" \
  ".card{display:inline-block;padding:8px}</style></head><body><div class=\"card\" id=\"card\">#{body}</div></body></html>"
end

Dir.mkdir(out) unless Dir.exist?(out)
diagnostics = {}
SCENARIOS.each do |name, scenario|
  I18n.locale = scenario[:locale] || :en
  render_context = RRD::Liquid::RenderContext.new(actor: Object.new)
  context = Liquid::Context.new({}, scenario[:assigns], { RRD::Liquid::RenderContext::REGISTER_KEY => render_context })
  RRD::Liquid::Tags::ChartTag.send(:new, 'chart', scenario[:markup], Liquid::ParseContext.new).render(context)
  spec = render_context.charts['s']
  next diagnostics[name] = ['(chart refused)'] if spec.nil?

  layout = RRD::Charts::ChartLayout.for(spec)
  screen = RRD::Charts::ChartjsEmitter.emit(layout, output: :html)
  libs = "<script src=\"file://#{File.join(root, 'assets/javascripts/vendor/chart.umd.js')}\"></script>" \
         "<script src=\"file://#{File.join(root, 'assets/javascripts/chart_boot.js')}\"></script>"
  File.write(File.join(out, "#{name}-screen.html"), page(name, screen) .sub('</body>', "#{libs}</body>"))
  File.write(File.join(out, "#{name}-pdf.html"),
             page(name, RRD::Charts::SvgRenderer.render(layout), '<style>@page{size:A4 landscape;margin:10mm}</style>'))
  diagnostics[name] = render_context.diagnostics.to_a.map { |entry| "#{entry['code']}: #{entry['detail']}" }
end
File.write(File.join(out, 'diagnostics.json'), JSON.pretty_generate(diagnostics))
puts "wrote #{SCENARIOS.length} scenarios to #{out}"

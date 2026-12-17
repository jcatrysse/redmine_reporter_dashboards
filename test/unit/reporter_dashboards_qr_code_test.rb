# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

# `| qr_code` (round 3, Jan 2026-12-17) through the real renderer of a booted Redmine 7, where
# `rqrcode` comes from Redmine's own bundle. The SVG is printed as markup, not escaped a second
# time, and a hostile text adds no element and no attribute to it.
class ReporterDashboardsQrCodeTest < ActiveSupport::TestCase
  fixtures :users

  Liquid = RedmineReporterDashboards::Liquid

  def render(source, assigns)
    renderer = Liquid::TemplateRenderer.new(policy: Liquid::ExecutionPolicy.report)
    result = renderer.render(source, render_context: Liquid::RenderContext.new(actor: User.find(2)),
                                     assigns: assigns)
    assert result.success?, "render failed: #{result.respond_to?(:to_h) ? result.to_h : result}"
    result.body
  end

  def test_rqrcode_comes_from_redmines_bundle
    assert Liquid::Filters::QrCode.available?
  end

  def test_the_code_is_printed_as_one_svg_element
    html = render('<p>{{ issue_url | qr_code: 96 }}</p>', 'issue_url' => 'https://redmine.example/issues/7')
    svg = Nokogiri::HTML::DocumentFragment.parse(html).css('p > svg')

    assert_equal 1, svg.length, html
    assert_equal %w[96 96 img https://redmine.example/issues/7],
                 %w[width height role aria-label].map { |name| svg.first[name] }
  end

  def test_a_hostile_text_adds_no_element_and_no_attribute
    html = render('{{ x | qr_code }}', 'x' => '"><svg onload=alert(1)><script>alert(2)</script>')
    doc = Nokogiri::HTML::DocumentFragment.parse(html)

    assert_equal %w[path rect svg], doc.css('*').map(&:name).uniq.sort, html
    assert_empty doc.css('*').flat_map { |node| node.attribute_nodes.map(&:name) }
                    .select { |name| name.start_with?('on') }
    assert_equal '"><svg onload=alert(1)><script>alert(2)</script>', doc.at_css('svg')['aria-label']
  end
end

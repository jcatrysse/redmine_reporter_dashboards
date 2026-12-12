# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

# ESCAPE BY DEFAULT (curator decision 2026-12-12) — the half that needs a booted Redmine.
#
# `| wiki`, `| textile` and `| textilize` are marked SAFE: their output is printed as markup and
# not escaped again. That is only right if Redmine's own formatter escapes or sanitises the text
# the way the issue page does, so it is MEASURED here, per formatter this Redmine registers
# (`Redmine::WikiFormatting.format_names`), rather than assumed. The assertion is on the parsed
# result: no element a ticket author did not get from the formatter's own vocabulary, no event
# handler attribute, no `javascript:` link.
class ReporterDashboardsEscapeByDefaultTest < ActiveSupport::TestCase
  include EscapeByDefaultPayload

  Liquid = RedmineReporterDashboards::Liquid

  HOSTILE = [
    EscapeByDefaultPayload::PAYLOAD,
    '<script>alert(1)</script>',
    '"><svg onload=alert(1)>',
    '<a href="javascript:alert(1)">x</a>',
    '"click":javascript:alert(1)',
    '[click](javascript:alert(1))',
    '<p style="background:url(javascript:alert(1))" onclick="alert(1)">x</p>'
  ].freeze

  def render(source, assigns)
    renderer = Liquid::TemplateRenderer.new(policy: Liquid::ExecutionPolicy.report)
    result = renderer.render(source, render_context: Liquid::RenderContext.new(actor: User.find(2)),
                                     assigns: assigns)
    assert result.success?, "render failed: #{result.respond_to?(:to_h) ? result.to_h : result}"
    result.body
  end

  def assert_sanitised(html, where)
    doc = Nokogiri::HTML::DocumentFragment.parse(html)
    # `img` is NOT in this list: CommonMark's sanitiser keeps `<img src>` (Markdown has images)
    # and strips its handler, measured here on Redmine 7.0. The handler check below is what
    # matters; the image's address is the frame's CSP's business (`img-src data:`).
    assert_empty doc.css('script, svg, iframe, object, embed, math'), "#{where}: #{html}"
    handlers = doc.css('*').flat_map { |node| node.attribute_nodes.map(&:name) }
                  .select { |name| name.downcase.start_with?('on') }
    assert_empty handlers, "#{where}: an event handler survived: #{html}"
    links = doc.css('[href], [src]').map { |node| (node['href'] || node['src']).to_s.strip.downcase }
    assert(links.none? { |href| href.start_with?('javascript:') }, "#{where}: #{html}")
  end

  def test_every_registered_formatter_sanitises_what_wiki_prints
    # Plus '' — "no formatting", which Redmine answers with its NullFormatter.
    formats = Redmine::WikiFormatting.format_names.to_a + ['']
    assert_includes formats, 'textile', 'precondition: the formatter list must be the real one'

    formats.each do |format|
      with_settings(text_formatting: format) do
        HOSTILE.each do |text|
          assert_sanitised(render('{{ x | wiki }}', 'x' => text), "wiki/#{format}: #{text}")
        end
      end
    end
  end

  def test_textile_and_textilize_sanitise_whatever_the_setting
    with_settings(text_formatting: 'common_mark') do
      HOSTILE.each do |text|
        assert_sanitised(render('{{ x | textile }}', 'x' => text), "textile: #{text}")
        assert_sanitised(render('{{ x | textilize }}', 'x' => text), "textilize: #{text}")
      end
    end
  end

  # The formatter's markup reaches the document as markup: marking it safe is what keeps a
  # description with a list from printing `<ul>` as text.
  def test_formatted_markup_is_printed_once_not_escaped_again
    with_settings(text_formatting: 'textile') do
      body = render('{{ x | wiki }}', 'x' => "* one\n* two & three")

      assert_includes body, '<li>one</li>'
      assert_includes body, 'two &amp; three'
      refute_includes body, '&lt;li&gt;'
    end
  end

  # Without a filter the same description is text: escaped, not formatted.
  def test_a_description_without_a_filter_is_text
    plant_escape_payload

    assert_equal EscapeByDefaultPayload::PAYLOAD, Issue.find(1).description, 'precondition'
    body = render('{{ issue.description }}',
                  'issue' => Liquid::Drops::IssueDrop.new(Issue.find(1),
                                                          context: Liquid::RenderContext.new(actor: User.find(2))))

    assert_payload_is_text(body, 'unfiltered description')
  end
end

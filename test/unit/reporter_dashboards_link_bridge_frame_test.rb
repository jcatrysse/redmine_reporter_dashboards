# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

# Build A (2026-12-12) — the frame ELEMENT the link bridge's parent half reads.
#
# Three attributes on the iframe in the PARENT page: Redmine's root path, whether a GET of
# the page renders the frame again, and the refusal sentence. The report cannot reach them
# (opaque origin), so they are the parent's trusted inputs. The JavaScript that reads them is
# driven under node in `spec/frame_link_bridge_spec.rb`; this file pins what the server writes.
class ReporterDashboardsLinkBridgeFrameTest < ActiveSupport::TestCase
  Frame = RedmineReporterDashboards::ReportFrame
  FakeRequest = Struct.new(:base_url, :script_name)

  def element(**options)
    Frame.frame('<p>x</p>', title: 'Report', **options)
  end

  def request_at(script_name)
    FakeRequest.new('https://redmine.example.net', script_name)
  end

  def test_the_root_comes_from_the_request_with_a_trailing_slash
    assert_includes element(request: request_at('')), 'data-rrd-root="/"'
    assert_includes element(request: request_at('/redmine')), 'data-rrd-root="/redmine/"'
  end

  # Fail closed: without a root the parent refuses every link.
  def test_no_request_or_an_unusable_script_name_gives_no_root
    assert_not_includes element, 'data-rrd-root'
    assert_not_includes element(request: request_at('/a b')), 'data-rrd-root'
    assert_not_includes element(request: request_at('/redmine/../admin')), 'data-rrd-root'
  end

  def test_only_a_page_surface_is_marked_refreshable
    assert_includes element(refresh: :page), 'data-rrd-refresh="page"'
    assert_not_includes element, 'data-rrd-refresh'
    assert_not_includes element(refresh: 'page'), 'data-rrd-refresh'
  end

  def test_the_refusal_sentence_is_escaped_as_an_attribute
    html = element(refused: 'Not opened: <x> & "y"')

    assert_includes html, 'data-rrd-refused="Not opened: &lt;x&gt; &amp; &quot;y&quot;"'
    assert_not_includes element, 'data-rrd-refused'
  end

  # Jan's decision: a bridge INSTEAD of sandbox tokens.
  def test_no_sandbox_token_is_added_for_any_of_it
    html = element(request: request_at('/redmine'), refresh: :page, refused: 'x')

    assert_includes html, 'sandbox="allow-scripts"'
    assert_no_match(/allow-(?:same-origin|popups|top-navigation|modals|forms|downloads)/, html)
  end

  # The helper the template pages and the project dashboard use passes the sentence and the
  # request through; the my-page partial does the same by hand (asserted on its source,
  # because rendering it needs a whole my-page block).
  def test_every_construction_site_passes_the_refusal_sentence
    root = File.expand_path('../..', __dir__)
    helper = File.read(File.join(root, 'app/helpers/reporter_dashboards/templates_helper.rb'))
    my_report = File.read(File.join(root, 'app/views/reporter_dashboards/widgets/_my_report.html.erb'))

    assert_includes helper, 'refused: l(:text_reporter_link_refused)'
    assert_includes my_report, 'refused: l(:text_reporter_link_refused)'
    assert_includes my_report, 'request: request, refresh: :page'
  end

  def test_the_refusal_sentence_exists_in_every_locale
    root = File.expand_path('../../config/locales', __dir__)
    Dir[File.join(root, '*.yml')].sort.each do |path|
      locale = File.basename(path, '.yml')
      value = YAML.load_file(path).dig(locale, 'text_reporter_link_refused')

      assert value.present?, "#{locale} has no text_reporter_link_refused"
      next if locale == 'en'

      assert_not_equal YAML.load_file(File.join(root, 'en.yml')).dig('en', 'text_reporter_link_refused'),
                       value, "#{locale} carries the English sentence"
    end
  end
end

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

  # REVIEW (a96e0a8): a frame is found again by what it shows, not where it sits.
  Section = Struct.new(:job)
  Job = Struct.new(:record)
  Template = Struct.new(:id)
  Record = Struct.new(:id)

  def test_the_identity_names_the_template_and_the_record_of_the_section
    combined = Section.new(Job.new(nil))
    one = Section.new(Job.new(Record.new(12)))

    assert_equal 'template-7:combined', Frame.identity(Template.new(7), combined)
    assert_equal 'template-7:ReporterDashboardsLinkBridgeFrameTest::Record-12', Frame.identity(Template.new(7), one)
    assert_not_equal Frame.identity(Template.new(7), one), Frame.identity(Template.new(8), one)
  end

  # Coordinator follow-up: one template in two widgets of a page must give two keys, or the
  # parent refuses to refresh either of them.
  def test_the_same_template_in_two_places_gives_two_keys
    section = Section.new(Job.new(nil))
    first = Frame.identity(Template.new(7), section, place: 'report_by_issues')
    second = Frame.identity(Template.new(7), section, place: 'report_by_issues__2')

    assert_equal 'template-7@report_by_issues:combined', first
    assert_equal 'template-7@report_by_issues__2:combined', second
    assert_not_equal first, second
    assert_equal 'template-7:combined', Frame.identity(Template.new(7), section), 'a template page has no place'
  end

  def test_the_project_page_names_its_tab_and_block_as_the_place
    view = File.read(File.expand_path('../../app/views/reporter_project_pages/_report.html.erb', __dir__))

    assert_includes view, 'place: "tab#{tab.id}/#{block}"'
  end

  def test_the_identity_is_an_escaped_attribute_and_absent_without_one
    assert_includes element(identity: 'template-7:combined'), 'data-rrd-key="template-7:combined"'
    assert_includes element(identity: 'a"<b'), 'data-rrd-key="a&quot;&lt;b"'
    assert_not_includes element, 'data-rrd-key'
  end

  def test_every_refreshable_construction_site_passes_an_identity
    root = File.expand_path('../..', __dir__)
    my_report = File.read(File.join(root, 'app/views/reporter_dashboards/widgets/_my_report.html.erb'))
    helper = File.read(File.join(root, 'app/helpers/reporter_dashboards/templates_helper.rb'))

    assert_includes my_report, 'ReportFrame.identity(widget.template, section, place: block)'
    assert_includes helper, 'ReportFrame.identity(template, section, place: place)'
    %w[app/views/reporter_dashboards/templates/show.html.erb app/views/reporter_project_pages/_report.html.erb].each do |view|
      assert_match(/refresh: :page, template: /, File.read(File.join(root, view)), view)
    end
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
  # BUILD H3 (2026-12-14) — Redmine's own issue context menu. Two more attributes, written by
  # the server for the PARENT to read, and the report cannot reach either.
  class RequestWithPath < Struct.new(:base_url, :script_name, :fullpath); end

  def test_the_context_menu_url_is_under_the_validated_root
    assert_includes element(request: request_at(''), context_menu: true),
                    'data-rrd-context-menu="/issues/context_menu"'
    assert_includes element(request: request_at('/redmine'), context_menu: true),
                    'data-rrd-context-menu="/redmine/issues/context_menu"'
  end

  # The default is no menu: a share link, the preview and the template page never pass it.
  def test_no_context_menu_unless_asked_for_and_never_without_a_valid_root
    assert_not_includes element(request: request_at('')), 'data-rrd-context-menu'
    assert_not_includes element(request: request_at(''), context_menu: false), 'data-rrd-context-menu'
    assert_not_includes element(context_menu: true), 'data-rrd-context-menu'
    assert_not_includes element(request: request_at('/a b'), context_menu: true), 'data-rrd-context-menu'
  end

  def test_the_back_url_is_this_pages_own_path_and_query
    request = RequestWithPath.new('https://redmine.example.net', '', '/projects/demo/reporter?tab=4')

    assert_includes element(request: request, context_menu: true),
                    'data-rrd-back-url="/projects/demo/reporter?tab=4"'
  end

  def test_an_unusable_back_url_is_left_out_and_the_menu_attribute_stays
    ['//evil.example/x', 'http://evil.example/', "/a\nb", '/a\\b', "/#{'a' * 2001}", ''].each do |path|
      html = element(request: RequestWithPath.new('https://r.example.net', '', path), context_menu: true)

      assert_not_includes html, 'data-rrd-back-url', path[0, 30]
      assert_includes html, 'data-rrd-context-menu'
    end
  end

  def test_the_back_url_is_an_escaped_attribute
    request = RequestWithPath.new('https://r.example.net', '', '/p?a="x"&b=<y>')

    assert_includes element(request: request, context_menu: true), 'data-rrd-back-url="/p?a=&quot;x&quot;&amp;b=&lt;y&gt;"'
  end

  # Independent review: a page that is not a plain GET has no address to come back to.
  class PostRequest < Struct.new(:base_url, :script_name, :fullpath)
    def get?
      false
    end

    def xhr?
      false
    end
  end

  class XhrRequest < Struct.new(:base_url, :script_name, :fullpath)
    def get?
      true
    end

    def xhr?
      true
    end
  end

  def test_no_back_url_from_a_request_that_is_not_a_plain_get
    [PostRequest, XhrRequest].each do |klass|
      html = element(request: klass.new('https://r.example.net', '', '/my/update_page_settings'), context_menu: true)

      assert_not_includes html, 'data-rrd-back-url', klass.name
      assert_includes html, 'data-rrd-context-menu'
    end
  end

end

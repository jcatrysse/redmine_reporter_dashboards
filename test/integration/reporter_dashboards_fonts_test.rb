# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

# UX decision 2c (Jan, 2026-12-12) — the font route the sandboxed report frame loads Redmine's
# Noto Sans from. Through the full middleware stack, because the properties that matter are
# HTTP properties: the status, the headers, and above all that NOTHING here ever answers with
# a redirect. The frame's CSP allows `font-src` for this one directory, and CSP stops checking
# the path after a redirect — so one 3xx from this route would widen the frame's font source
# to the whole host. See `ReporterDashboards::FontsController` and `ReportFrame::FONT_PATH`.
class ReporterDashboardsFontsTest < Redmine::IntegrationTest
  fixtures :projects, :users, :roles, :members, :member_roles, :enabled_modules

  Frame = RedmineReporterDashboards::ReportFrame
  FILES = ReporterDashboards::FontsController::FILES

  def font_url(file)
    "#{Frame::FONT_PATH}/#{file}"
  end

  def assert_no_redirect(message = nil)
    assert_not response.redirect?, "#{message} answered #{response.status} " \
                                   "(Location: #{response.headers['Location'].inspect})"
    assert_nil response.headers['Location'], message
  end

  # The four files, byte for byte the ones core ships, with the one header that makes them
  # usable from an opaque origin and a long public cache.
  def test_every_listed_file_is_served_with_cors_and_a_long_cache
    assert_equal %w[NotoSans-Regular.woff2 NotoSans-Bold.woff2 NotoSans-Italic.woff2
                    NotoSans-BoldItalic.woff2], FILES

    FILES.each do |file|
      get font_url(file)

      assert_response :success, file
      assert_equal 'font/woff2', response.media_type, file
      assert_equal '*', response.headers['Access-Control-Allow-Origin'], file
      assert_match(/\bpublic\b/, response.headers['Cache-Control'], file)
      assert_match(/\bmax-age=31536000\b/, response.headers['Cache-Control'], file)
      assert_equal 'nosniff', response.headers['X-Content-Type-Options'], file
      assert_equal File.binread(Rails.root.join('app', 'assets', 'fonts', file)),
                   response.body.b, file
    end
  end

  # A FIXED LIST. Every one of these is a name the route will accept as a parameter, and each
  # is refused: a near miss, another case, another extension, another core asset, a traversal
  # (`%2F` reaches the controller decoded, which is why the list and not the router decides).
  def test_anything_not_on_the_list_is_a_404_and_never_a_redirect
    ['NotoSans-Thin.woff2', 'notosans-regular.woff2', 'NotoSans-Regular.woff',
     'NotoSans-Regular.woff2.bak', 'NotoSans-Regular', 'application.css',
     '..%2F..%2Fconfig%2Fdatabase.yml', '..%2Fstylesheets%2Fapplication.css',
     '%2Fetc%2Fpasswd', 'NotoSans-Regular.woff2%00.css', '.', '..'].each do |name|
      get "#{Frame::FONT_PATH}/#{name}"

      assert_no_redirect(name)
      assert_response :not_found, name
      assert_nil response.headers['Access-Control-Allow-Origin'], name
    end
  end

  # A path that is not even the route — the directory itself, a nested path — is not ours to
  # answer, and must not become a redirect either.
  def test_the_directory_and_nested_paths_do_not_redirect
    [Frame::FONT_PATH, "#{Frame::FONT_PATH}/", "#{Frame::FONT_PATH}/sub/NotoSans-Regular.woff2"]
      .each do |path|
      get path

      assert_no_redirect(path)
      assert_includes [404], response.status, path
    end
  end

  # A trailing slash is NOT a redirect to the canonical URL (Rails' router matches it).
  def test_a_trailing_slash_is_served_rather_than_redirected
    get "#{font_url(FILES.first)}/"

    assert_no_redirect('trailing slash')
    assert_response :success
  end

  # A CLOSED INSTALLATION DOES NOT SEND THE FRAME TO THE LOGIN PAGE. The frame sends no
  # cookies, so every request here is anonymous; with `login_required` a Redmine controller
  # would redirect it to `/login`, and with that the whole host would be a font source.
  def test_login_required_does_not_redirect_an_anonymous_request
    with_settings login_required: '1' do
      get font_url(FILES.first)

      assert_no_redirect('login_required')
      assert_response :success
    end
  end

  # A SIGNED-IN SESSION IS IGNORED rather than consulted: a user who must change their
  # password is redirected by every Redmine controller, and must not be here.
  def test_a_session_that_core_would_redirect_is_not_consulted
    user = User.find(2)
    user.update_column(:must_change_passwd, true)
    log_user('jsmith', 'jsmith')

    get font_url(FILES.first)

    assert_no_redirect('must_change_passwd')
    assert_response :success
  end

  # HEAD is answered like GET (Rails routes it), and is not a redirect either.
  def test_head_is_answered_without_a_redirect
    head font_url(FILES.first)

    assert_no_redirect('HEAD')
    assert_response :success
    assert_equal '*', response.headers['Access-Control-Allow-Origin']
  end

  # ONLY THIS ROUTE. The header is set in the action, not in a middleware or a global
  # setting, and a regression that made it global would hand every Redmine page to any origin.
  def test_no_other_page_carries_the_cors_header
    ['/', '/login', '/projects', '/projects/ecookbook'].each do |path|
      get path

      assert_nil response.headers['Access-Control-Allow-Origin'], path
    end
  end

  # Only GET (and HEAD): a write verb on this path is not routed at all.
  def test_write_verbs_are_not_routed
    assert_raises(ActionController::RoutingError) do
      Rails.application.routes.recognize_path(font_url(FILES.first), method: :post)
    end
  end

  # The frame's `FONT_PATH` and the route are one path, held together here rather than by a
  # comment: if either moved, the frame would ask a directory nobody serves.
  def test_the_frames_font_path_is_the_routed_path
    assert_equal({ controller: 'reporter_dashboards/fonts', action: 'show',
                   file: 'NotoSans-Regular.woff2' },
                 Rails.application.routes.recognize_path(font_url('NotoSans-Regular.woff2'))
                   .slice(:controller, :action, :file))
  end
end

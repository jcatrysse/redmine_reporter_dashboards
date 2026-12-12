# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

# UX decision 2c — the font controller's own decisions, below the middleware. The HTTP-level
# properties (no redirect, CORS on this route only, login_required) are in
# `test/integration/reporter_dashboards_fonts_test.rb`.
class ReporterDashboardsFontsControllerTest < Redmine::ControllerTest
  tests ReporterDashboards::FontsController

  # One list for the frame's `@font-face` rules and for what the route serves.
  def test_the_served_list_is_the_frames_face_table
    assert_equal RedmineReporterDashboards::ReportFrame::FONT_FACES.keys,
                 ReporterDashboards::FontsController::FILES
    assert ReporterDashboards::FontsController::FILES.frozen?
  end

  # A LISTED file this Redmine does not ship (another branch, a fork that moved them) is a
  # 404, not a 500 and not an empty 200: the frame then falls back to the next face.
  def test_a_listed_file_that_is_missing_on_disk_is_a_404
    File.stubs(:file?).returns(false)

    get :show, params: { file: 'NotoSans-Bold.woff2' }

    assert_response :not_found
    assert_nil response.headers['Access-Control-Allow-Origin']
  end

  # A listed name is served from core's font directory and nowhere else. (Equal strings
  # either way, so this does not tell "built from the list" from "built from a checked
  # parameter"; the traversal and near-miss 404s in the integration test are what bound the
  # parameter. Renamed after the independent review said so.)
  def test_a_listed_file_is_served_from_cores_font_directory
    get :show, params: { file: +'NotoSans-Italic.woff2' }

    assert_response :success
    assert_equal Rails.root.join('app', 'assets', 'fonts', 'NotoSans-Italic.woff2').to_s,
                 @controller.instance_variable_get(:@font_path)
  end

  # Not a Redmine controller, on purpose: nothing of core's session machinery (which can
  # redirect) runs here.
  def test_it_is_not_a_redmine_application_controller
    assert_not ReporterDashboards::FontsController < ::ApplicationController
    callbacks = ReporterDashboards::FontsController._process_action_callbacks.map(&:filter)
    assert_includes callbacks, :find_font
    assert_empty callbacks & %i[session_expiration user_setup check_if_login_required
                                check_password_change check_twofa_activation]
  end
end

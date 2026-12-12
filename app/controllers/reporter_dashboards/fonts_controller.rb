# frozen_string_literal: true

module ReporterDashboards
  # UX decision 2c (Jan, 2026-12-12): the report frame on screen is set in Noto Sans, the face
  # Redmine 7 itself uses, and these are REDMINE'S OWN FILES (`app/assets/fonts/`, SIL Open
  # Font License, `doc/licenses/notosans.txt` in core). Nothing is copied into this plugin.
  #
  # --- WHY A ROUTE OF ITS OWN, AND NOT `/assets/NotoSans-…` ---
  #
  # The report frame is a `srcdoc` iframe sandboxed WITHOUT `allow-same-origin`, so its origin
  # is opaque and every font request it makes is a CORS request with `Origin: null`. Core
  # answers `/assets/*.woff2` without `Access-Control-Allow-Origin`, so the browser discards
  # the file and the text falls back (measured in Chromium, `docs/ux-review-2026-11/item2`).
  # This controller adds that one header, on these four files and nowhere else.
  #
  # --- THE PROPERTIES, EACH ONE A TEST (`test/functional/reporter_dashboards_fonts_controller_test.rb`) ---
  #
  #   * A FIXED LIST. The file name in the URL is only used as a KEY into `FILES`; the path on
  #     disk is built from the constant, never from the parameter. Anything else is a 404.
  #   * NEVER A REDIRECT, in any case. The frame's CSP allows `font-src` for this one
  #     directory, and CSP path matching is skipped after a redirect (CSP3 §6.7.2.8, "paths
  #     are ignored after redirects"): a redirect from here would widen the frame's font
  #     source to the whole host. That is why this is `ActionController::Base` and NOT
  #     Redmine's `ApplicationController`: four of the latter's before_actions can redirect
  #     (`session_expiration`, `check_if_login_required`, `check_password_change`,
  #     `check_twofa_activation`), and skipping them one by one is a list that a future core
  #     version can lengthen. Nothing here reads a session, a user or a setting.
  #   * NO AUTHENTICATION, deliberately. The same bytes are public under `/assets` on every
  #     Redmine, login-required or not, and a sandboxed frame sends no cookies anyway, so a
  #     login check could only ever answer "anonymous".
  #   * `Access-Control-Allow-Origin: *` here and only here, with a long public cache.
  class FontsController < ActionController::Base
    # Redmine 7.0's own `@font-face` set (`app/assets/stylesheets/application.css:9-37`).
    # The keys of the frame's `@font-face` table, so the frame can never ask for a file this
    # list refuses, and this list can never serve a file the frame does not use.
    FILES = RedmineReporterDashboards::ReportFrame::FONT_FACES.keys.freeze

    # One year. The names carry no digest, so a Redmine upgrade that changes a file is seen
    # by a browser only after its cache expires; the face is the same either way, and a stale
    # copy of the same font is not a defect anyone can see.
    CACHE_CONTROL = 'public, max-age=31536000'

    # Where Redmine 7 keeps them, relative to `Rails.root`.
    DIRECTORY = %w[app assets fonts].freeze

    # THE GUARD (`Permissions::NON_PERMISSION_GUARDS`): the fixed list. Not a permission,
    # because there is no person in this question; see the header.
    before_action :find_font

    def show
      response.headers['Access-Control-Allow-Origin'] = '*'
      response.headers['Cache-Control'] = CACHE_CONTROL
      response.headers['X-Content-Type-Options'] = 'nosniff'
      send_file @font_path, type: 'font/woff2', disposition: 'inline'
    end

    private

    # `FILES.find` returns the CONSTANT's string, so the path below is built from the list and
    # the request parameter never reaches the filesystem. A listed file that this Redmine does
    # not ship (another branch, a fork that moved them) is a 404 too: the frame then falls
    # back to the next face in its stack.
    def find_font
      name = FILES.find { |file| file == params[:file].to_s }
      path = name && Rails.root.join(*DIRECTORY, name)
      return head(:not_found) unless path && File.file?(path)

      @font_path = path.to_s
    end
  end
end

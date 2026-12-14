# frozen_string_literal: true

module ReporterDashboards
  # Build H1 (Jan, 2026-12-14) — the per-user state of one report block, as JSON.
  #
  # The report frame cannot call this: it is an opaque origin and sends no cookies. The
  # PARENT page calls it, on the frame's behalf, after `redmine_reporter_dashboards.js` has
  # identified which frame asked (object identity) and therefore which block it is. The
  # block's identity is in the frame element's `data-rrd-state` URL, which the server wrote
  # into the parent page and the report cannot read or change.
  #
  # --- WHAT GUARDS IT ---
  #
  #   * A LOGGED-IN USER, by session. Anonymous answers 401 and never reaches storage.
  #     THE SESSION IS THE ONLY WAY IN BECAUSE THIS CONTROLLER NEVER DECLARES
  #     `accept_api_auth`, and that is the control. `format: false` on the routes keeps a
  #     `.json` suffix out, but a `?format=json` query parameter still sets
  #     `params[:format]`, and core's `api_request?` is then true: it skips the session
  #     (`find_current_user`) AND the CSRF check (`verify_authenticity_token`). With no
  #     `accept_api_auth`, an API key is then not read either, so the request is anonymous
  #     and gets 401 (independent review F3; the flow test asserts it). ADDING
  #     `accept_api_auth` HERE WOULD OPEN WRITES WITHOUT CSRF to anyone holding a key.
  #   * THE SCOPE IS THE SERVER'S. `UserStateScope.resolve` derives it from the block name
  #     and tab id, and asks whether this user may currently see that block, with the same
  #     rules the page renders by. A block the user cannot see answers 404, as a block that
  #     does not exist does, so the answer is not an oracle over other people's dashboards.
  #   * THE ROWS ARE THE USER'S OWN. Every query is `user_id: User.current.id`; there is no
  #     parameter that names a user.
  #   * CSRF on every write, by Redmine's own `protect_from_forgery` (the parent sends the
  #     page's token in `X-CSRF-Token`).
  #   * WRITES ARE RATE-LIMITED per user: WRITE_LIMIT in WRITE_WINDOW, which is far above
  #     what a person clicking stars produces and far below what a loop does.
  #
  # The VALUE is data. It is stored as the JSON parser re-serialised it and returned as a
  # JSON value; nothing here or in the parent renders it as HTML.
  class UserStatesController < ApplicationController
    WRITE_LIMIT = 60
    WRITE_WINDOW = 1.minute

    # Redmine's test environment uses the null store, under which no limit could ever be
    # reached, and a production install may have configured one deliberately. A per-process
    # memory store is the fallback: per worker rather than global, which is still a bound.
    RATE_STORE = if Rails.cache.is_a?(ActiveSupport::Cache::NullStore)
                   ActiveSupport::Cache::MemoryStore.new
                 else
                   Rails.cache
                 end

    before_action :require_state_user
    # Before the scope and key checks, so a write refused by them still counts (independent
    # review F5): probing blocks one may not see is throttled like writing to one.
    rate_limit to: WRITE_LIMIT, within: WRITE_WINDOW, store: RATE_STORE,
               by: -> { User.current.id },
               with: -> { render_state_error('rate_limited', :too_many_requests) },
               only: [:update, :destroy, :reset]
    before_action :find_scope
    before_action :find_state_key, only: [:show, :update, :destroy]

    def index
      keys = states.order(:key).pluck(:key)
      render json: { ok: true, value: keys }
    end

    def show
      row = states.find_by(key: @state_key)
      render json: { ok: true, value: row&.parsed_value }
    end

    def update
      raw = params[:value]
      return render_state_error('invalid_value', :unprocessable_content) unless raw.is_a?(String)

      _row, error = RedmineReporterDashboards::UserState.write(User.current, @scope, @state_key, raw)
      return render_state_error(error, :unprocessable_content) if error

      render json: { ok: true }
    end

    def destroy
      states.where(key: @state_key).delete_all
      render json: { ok: true }
    end

    # "Reset my saved layout": every row of this block for this user, whatever template it
    # was written under. The link in the block is a plain DELETE and gets the page back; the
    # bridge does not offer this operation to the frame.
    def reset
      RedmineReporterDashboards::UserState.purge_scope(User.current.id, @scope.scope_key)
      if request.format.json?
        render json: { ok: true }
      else
        flash[:notice] = l(:notice_reporter_user_state_reset)
        redirect_to back_path
      end
    end

    private

    def require_state_user
      return if User.current.logged?

      render_state_error('unavailable', :unauthorized)
    end

    def find_scope
      @scope = RedmineReporterDashboards::UserStateScope.resolve(
        actor: User.current, block: params[:block], tab_id: params[:tab]
      )
      render_state_error('unavailable', :not_found) unless @scope
    end

    def find_state_key
      @state_key = params[:state_key]
      return if RedmineReporterDashboards::UserState.valid_key?(@state_key)

      render_state_error('invalid_key', :unprocessable_content)
    end

    def states
      RedmineReporterDashboards::UserState.in_scope(User.current, @scope)
    end

    def render_state_error(code, status)
      render json: { ok: false, error: code }, status: status
    end

    # Where the reset link came from: the block's own page, derived from the scope rather
    # than from a `back_url` parameter, so the redirect cannot be pointed anywhere else.
    def back_path
      tab_id = params[:tab].to_s
      tab = tab_id.match?(/\A\d{1,10}\z/) && ReporterProjectTab.find_by(id: Integer(tab_id, 10))
      return my_page_path unless tab

      project_reporter_page_path(tab.project, tab: tab.id)
    end
  end
end

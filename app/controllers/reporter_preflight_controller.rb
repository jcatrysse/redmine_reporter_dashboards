# frozen_string_literal: true

# T-14 — the render preflight, for an administrator who does not have a shell. Since round 4
# its result is shown on the plugin settings' PDF tab, and run from there.
#
# The rake task is the same diagnostic and reaches a different person: whoever can run
# `rake` on the box is usually not whoever is looking at a report with a hole in it. So
# both exist, and they share every decision — the checks, the states, the wording, and
# the running itself — because both go through `Render::PreflightSuite`. This controller
# adds authorization, an HTTP verb and a view, and nothing else.
#
# --- WHY `run` IS A POST ---
#
# It starts a browser, renders a document and waits for it. A GET with that behind it is
# a GET a crawler, a prefetching proxy or a browser's address bar can fire, and each of
# those would spawn an engine. `show` is the GET; `run` is the POST, and Redmine's CSRF
# protection applies to it because it is one.
#
# --- AND WHY IT RUNS INLINE ---
#
# It holds a web worker for a few seconds. That is deliberate: the alternative is a job
# queue this plugin does not have, and a diagnostic an administrator runs by hand
# perhaps twice in an installation's life does not justify one. The engine's own limits
# bound it — `ProcessPool` REFUSES rather than queueing behind a busy worker, and the
# request carries a 30-second timeout — so the worst case is a slow page, never a hung
# one. `PreflightSuite` shuts every engine down afterwards, so the page cannot leak the
# browsers it starts.
class ReporterPreflightController < ApplicationController
  # The plugin's lib/ is not on Redmine's autoload paths, so `Render` would not resolve
  # here. `lib/redmine_reporter_dashboards.rb` has already required it at boot; this is
  # only a shorter name for it in this file.
  Render = RedmineReporterDashboards::Render

  # Every action, not "the admin layout already implies it". An administrator-only
  # diagnostic that spawns a subprocess is exactly the action where an inherited check
  # is not good enough.
  before_action :require_admin

  # ROUND 4, POINT 5: NO PAGE OF ITS OWN ANY MORE. The last result is a status line on the
  # plugin settings' PDF tab, with "Check again" there, and the Administration menu item is
  # gone. This GET stays so that a bookmark to the old page lands on that tab. The authoring
  # audit that page carried is on Administration » Reports, beside the templates it is about.
  def show
    redirect_to pdf_tab
  end

  # Checks the engine the reports use (the saved setting, or the plugin's default when none is
  # chosen; an unsaved choice on the form is not it yet), keeps the result for the status line and goes back to the PDF tab. An
  # `engine` parameter, as the old page's selector sent it, still names the engine: blank is
  # the default set and a name that parses to nothing is refused (E-27 row 8).
  def run
    engine = params.key?(:engine) ? params[:engine].to_s : engine_in_use
    reports = Render::PreflightSuite.new(
      engine_ids: engine.empty? ? nil : engine,
      redmine_base_url: redmine_base_url,
      selected_engine_id: RedmineReporterDashboards.render_engine_id(logger: Rails.logger),
      logger: Rails.logger
    ).reports
    RedmineReporterDashboards::PreflightStatus.record(reports)
    redirect_to pdf_tab
  rescue Render::Registry::UnknownEngine
    flash[:error] = ERB::Util.html_escape(l(:text_reporter_preflight_unknown_engine,
                                            engines: Render::Registry.ids.map(&:to_s).join(', ')))
    redirect_to pdf_tab
  end

  private

  # The engine the reports use, when it is registered here; otherwise '' (the default set).
  def engine_in_use
    id = RedmineReporterDashboards.render_engine_preference(logger: Rails.logger).effective_id.to_s
    Render::Registry.ids.map(&:to_s).include?(id) ? id : ''
  end

  def pdf_tab
    plugin_settings_path('redmine_reporter_dashboards', tab: 'pdf')
  end

  # `nil` when the host name is not configured, and the hosted-image probe then reports
  # that rather than guessing a URL (see `Render::Preflight`).
  def redmine_base_url
    return nil if Setting.host_name.blank?

    "#{Setting.protocol}://#{Setting.host_name}"
  end
end

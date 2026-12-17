# frozen_string_literal: true

module RedmineReporterDashboards
  # The `after_plugins_loaded` listener: the boot log line, the permission collision check,
  # the Liquid tags and the core patches, once every plugin's init.rb has run. The comment
  # block above `RedmineReporterDashboards::BootHook` in init.rb says why it lives here.
  class BootHook < Redmine::Hook::Listener
    def after_plugins_loaded(_context = {})
      # ONE LINE, UNCONDITIONALLY, AND THE SCOPE NOTE FOR DECISION #1 ASKED FOR THIS
      # EXPLICITLY: "keep the 'running standalone' log line or replace it deliberately —
      # an operator who expected the widgets reads it, and deleting it silently is the kind
      # of thing this project writes handover entries about."
      #
      # It used to branch on whether the base plugin was installed. There is no detection
      # left to branch on, and inventing one just to keep two log lines would be a memo with
      # no reader — the thing `ReporterPresence` was deleted for being. So the line says what
      # is now unconditionally true instead of which of two modes booted.
      #
      # Note what it deliberately does NOT say: nothing about the base plugin being absent.
      # On an install that HAS both plugins the old line said "detected", which now reads as a
      # promise this plugin no longer keeps. Saying only what this plugin does is accurate in
      # both installs, and the README's own section is where the operator learns that
      # host-rendered templates are withdrawn.
      Rails.logger.info(
        '[reporter_dashboards] ready — dashboards, SQL aggregation, report templates and ' \
        'statistics; no other plugin and no vendor gem required'
      )

      # T-40. Every plugin's init.rb has run, so the permission registry is complete and the
      # question "did someone else register one of our names" finally has a trustworthy
      # answer. Log-only; see the method for why it does not raise.
      RedmineReporterDashboards.check_permission_collisions

      # Register the Liquid tags FIRST and independently. Report templates depend on
      # {% sql_aggregate %} / {% geo_aggregate %}, so their registration must never be
      # skipped because an unrelated later step raised. Each register_* method rescues
      # its own errors. None of the four needs reporter.
      RedmineReporterDashboards.register_sql_aggregate_tag
      RedmineReporterDashboards.register_version_rollup_tag
      RedmineReporterDashboards.register_geo_version_map_tag
      RedmineReporterDashboards.register_chart_tag
      RedmineReporterDashboards.register_mermaid_tag

      # THE LAST STEP, AND NOTHING FOLLOWS IT ANY MORE. There used to be a
      # `return unless reporter` here and an `apply_reporter_patches` after it, prepending
      # `ReporterReportContentPatch` into the host plugin's `ReportTemplatesController`.
      # Curator decision #1 withdrew renders by that plugin, which made speeding that path up
      # incoherent — `DECISIONS-PENDING.md` says so in as many words — so the patch, the
      # `apply_patch` helper and the detection that gated them are all deleted.
      #
      # `load_patches` stays and is unconditional: both files it requires (`project_patch`,
      # `role_patch`) are this plugin's own patches into Redmine core.
      RedmineReporterDashboards.load_patches
    end
  end
end

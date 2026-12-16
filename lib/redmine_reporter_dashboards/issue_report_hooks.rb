# frozen_string_literal: true

module RedmineReporterDashboards
  # UX-07 — REPORTS WHERE THE ISSUES ARE. The issue templates a reader may run are offered in
  # the issue page's sidebar and in the issue list's context menu, each opening the template's
  # page narrowed to the issue or the selected issues. Before this, a per-issue template had no
  # entry from an issue at all, and from its own page it could only be refused as too large.
  class IssueReportHooks < Redmine::Hook::ViewListener
    render_on :view_issues_context_menu_end, partial: 'reporter_dashboards/issues/context_menu'
    render_on :view_issues_sidebar_queries_bottom, partial: 'reporter_dashboards/issues/sidebar'

    # The enabled issue templates `actor` may run in `project`, by name. Nothing unless the
    # actor may view reports there, which is also the reports-module check: `Template.visible`
    # lets a global template through on its own, and the page the entry opens would answer 404
    # in a project without the module.
    def self.templates_for(project, actor)
      template_class = ::RedmineReporterDashboards::Template
      return template_class.none if project.nil? || actor.nil?
      return template_class.none unless actor.allowed_to?(:view_reporter_dashboards_reports, project)

      template_class.visible(actor)
                    .where(project_id: [nil, project.id], source: 'issues', enabled: true)
                    .order(:name, :id)
    end
  end
end

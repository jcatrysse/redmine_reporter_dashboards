# frozen_string_literal: true

module ReporterDashboards
  # A trusted template is an interface, not a report (Jan, 2026-12-19): it is not made as a PDF,
  # mailed, scheduled or shared by link. The entry points that would start one of those refuse
  # here, before anything is rendered, and send the reader back to the template, which says why.
  # `ReportRun` refuses the PDF itself as well, for the paths that reach it without a request
  # (a schedule, an existing share link's snapshot).
  module InterfaceRefusal
    private

    def refuse_interface
      return unless @template&.interface?

      Rails.logger.warn("[reporter_dashboards] #{controller_name}##{action_name} refused for template " \
                        "#{@template.id}: a trusted template is an interface, not a report")
      flash[:error] = l(:text_reporter_template_interface)
      redirect_to project_reporter_template_path(@project, @template)
    end
  end
end

# frozen_string_literal: true

module ReporterDashboards
  # Build G — the presentation logic of Administration -> Reports.
  module AdminOverviewHelper
    # WHERE THE SHARED EDITOR'S BUTTONS GO FOR A GLOBAL TEMPLATE. The same keys as
    # `TemplatesHelper#reporter_template_editor_targets`, which answers them for a project
    # template; the editor and the preview page read whichever they are handed.
    #
    # `preview_projects` is what makes the editor draw the project picker: a global
    # template has no project of its own to take data from. Every project the administrator
    # can open, as Redmine's own tree.
    def reporter_admin_editor_targets(base, preview_project)
      targets = { cancel_url: reporter_dashboards_admin_path(tab: 'templates'),
                  preview_projects: Project.visible(User.current).to_a,
                  preview_project: preview_project }
      return targets.merge(url: reporter_dashboards_admin_templates_path, method: :post,
                           preview_url: preview_reporter_dashboards_admin_templates_path,
                           submit_label: l(:button_create), record_url: nil) if base.nil?

      targets.merge(url: reporter_dashboards_admin_template_path(base), method: :patch,
                    preview_url: preview_reporter_dashboards_admin_template_path(base),
                    submit_label: l(:button_save),
                    record_url: edit_reporter_dashboards_admin_template_path(base))
    end

    # The tab bar. Redmine's own `render_tabs`, so the page looks like Administration ->
    # Settings and switches tabs without a request. Each tab's `url` carries the current
    # query string, so the address core's `showTab` writes into the location bar keeps the
    # project filter and a reload lands on the same list.
    TABS = [%w[templates label_reporter_template_plural],
            %w[schedules label_reporter_schedule_plural],
            %w[mail_sends label_reporter_adhoc_mail_audit],
            %w[share_links label_reporter_share_link_plural]].freeze

    def reporter_admin_tabs
      TABS.map do |name, label|
        { name: name, label: label.to_sym, url: reporter_admin_back_url(name),
          partial: "reporter_dashboards/admin_overview/#{name}" }
      end
    end

    # PAGINATION THAT LANDS ON THE TAB IT CAME FROM. Core's `pagination_links_full` keeps the
    # query string, but the tab a reader switched to is client-side state the server never
    # saw, so without `tab` the next page would open on the first tab.
    def reporter_admin_pagination(paginator, tab)
      pagination_links_full(paginator, paginator.item_count) do |text, parameters, options|
        link_to text, { params: request.query_parameters.merge(parameters).merge('tab' => tab) },
                options
      end
    end

    # Where a state change sends the administrator back to: this page, this tab, this
    # filter, this page number. Redmine's `redirect_back_or_default` accepts only a local
    # path, so a forged `back_url` cannot leave the site.
    def reporter_admin_back_url(tab)
      reporter_dashboards_admin_path(request.query_parameters.merge('tab' => tab))
    end

    # THE PROJECT CELL, decided on `project_id` and not on the association. Deleting a
    # project leaves the plugin's templates, schedules, links and mail audit behind with the
    # old id, and a nil association there must not read as "Global": a mail send is never
    # global, and a template that was in a project cannot be edited as a global one.
    def reporter_admin_project_link(project_id, project)
      return content_tag(:em, l(:label_reporter_template_global)) if project_id.nil?
      return link_to_project(project) if project

      content_tag(:em, "#{l(:field_project)} ##{project_id}")
    end

    # A project template opens on its project's page; a global one opens in this page's
    # editor, which is the only place it is created. A template whose project is gone has no
    # page to open, so its name is plain text.
    def reporter_admin_template_link(template)
      return link_to(template.name, edit_reporter_dashboards_admin_template_path(template)) if template.project_id.nil?
      return template.name if template.project.nil?

      link_to template.name, project_reporter_template_path(template.project, template)
    end

    # A schedule opens on its project's page. `project_id` is nullable in the schema, and a
    # schedule without a project has no page to open.
    def reporter_admin_schedule_link(schedule)
      name = schedule.template&.name.presence || l(:label_reporter_schedule)
      return name if schedule.project.nil?

      link_to name, project_reporter_schedule_path(schedule.project, schedule)
    end

    # Schedule recipients are Redmine users only (`reporter_dashboards_schedule_recipients`
    # has a `user_id` and no address column), so there is no external address to mark here.
    # The first five are named and the rest counted, so one long list cannot stretch the row.
    RECIPIENTS_SHOWN = 5

    def reporter_admin_schedule_recipients(schedule)
      users = schedule.recipient_users.sort_by { |user| [user.lastname.to_s, user.id] }
      return content_tag(:em, l(:label_none)) if users.empty?

      shown = safe_join(users.first(RECIPIENTS_SHOWN).map { |user| link_to_user(user) }, ', ')
      return shown if users.length <= RECIPIENTS_SHOWN

      safe_join([shown, " (+#{users.length - RECIPIENTS_SHOWN})"])
    end

    def reporter_admin_yes_no(value)
      value ? l(:general_text_Yes) : l(:general_text_No)
    end

    # A mail send's recipient count, with the external ones said beside it in the words the
    # project audit uses.
    def reporter_admin_mail_recipients(mail_send)
      count = mail_send.recipients_count.to_i
      external = mail_send.external_count.to_i
      return count.to_s if external.zero?

      "#{count} (#{external} #{l(:label_reporter_adhoc_mail_external)})"
    end
  end
end

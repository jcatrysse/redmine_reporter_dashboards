# frozen_string_literal: true

module RedmineReporterDashboards
  # The project SETTINGS tab, as data and as bounded queries — everything about it except
  # the two lines of markup and the one `prepend` that hands it to Redmine.
  #
  # --- WHY A TAB AT ALL, WHEN THREE MENU ITEMS ALREADY WORKED ---
  #
  # Curator decision 2026-08-21: configuration, logs and management belong under Project
  # settings, which is where a Redmine administrator looks for them. The dashboard stays a
  # project MENU item, because a dashboard is a working surface like Issues or the Roadmap
  # rather than a setting.
  #
  # --- WHY THIS TAB IS REMOTE ---
  #
  # `app/views/common/_tabs.html.erb` renders EVERY tab's partial on every request and
  # hides the unselected ones with `display:none`. So whatever goes in a plain tab is paid
  # for by somebody who came to rename the project. The tab used to be COUNTS and one
  # heartbeat for that reason. Curator decision 2026-12-12: it now shows the templates list
  # and the schedules list themselves, and stays cheap by being a REMOTE tab, the mechanism
  # core uses for an issue's time-entries and changesets tabs: Project settings renders an
  # empty container and `ReporterDashboards::SettingsTabController#show` is fetched when the
  # tab is opened (`getRemoteTab`). The work surfaces keep their own controllers, their own
  # permissions and their own pages; the lists are the same partials those pages use.
  #
  # --- AND WHY THE PERMISSION CHECK HERE IS THE ONLY ONE ---
  #
  # Core's `project_settings_tabs` filters its OWN array inside the method
  # (`projects_helper.rb:44-46`), so a tab appended after `super` has already missed both
  # `select`s. Nothing downstream re-checks it. `tabs` below is that check, and
  # `spec/permissions/settings_tab_spec.rb` is why it is a pure function of (project,
  # actor) rather than a condition inside an ERB template.
  module SettingsTab
    NAME = 'reporter_dashboards'
    # Rendered by `SettingsTabController`, not by core's settings page. The path is where the
    # file has always been.
    PARTIAL = 'projects/settings/reporter_dashboards'
    LABEL = :label_reporter_settings_tab
    # Round 4, point 4: the tab is named after what the project has on. The reports module is
    # always on where the tab is shown (`tab_action`); the dashboards module may not be.
    REPORTS_ONLY_LABEL = :project_module_reporter_dashboards_reports

    # The sections this tab can show, in the order the partial prints them, each with the
    # permission that opens it.
    #
    # THE ORDER IS ALSO THE TAB'S `action:`. Redmine allows a tab exactly ONE permission
    # (`User.current.allowed_to?(tab[:action], @project)`), and this tab covers more than one
    # surface. So the tab is registered under the FIRST of these
    # the actor actually holds, and the partial then prints only the sections that actor
    # holds. An operator with `view_…_schedules` and nothing else still gets the tab, which
    # a single hard-coded `action:` could not have given them.
    SECTIONS = [
      [:templates, :view_reporter_dashboards_reports],
      [:schedules, :view_reporter_dashboards_schedules]
    ].freeze

    # Lines printed INSIDE the tab and never a reason to show it (UX-30, Jan 2026-12-17):
    # `manage_reporter_project_tabs` alone no longer opens Project settings, because the
    # dashboard tabs are managed on the dashboard. A role that opens the tab through one of
    # `SECTIONS` and also holds it still reads the dashboard-tabs line, as before.
    #
    # Nor does `mail_reporter_dashboards_reports`: its line is a link to "Sent reports", and
    # `MailController` refuses whoever may not read the reports as well.
    INNER_SECTIONS = [[:dashboard, :manage_reporter_project_tabs],
                      [:mail, :mail_reporter_dashboards_reports]].freeze

    # Both lists as a lookup, built once. `to_h` per call was eight allocations per
    # settings-page render for a table of four frozen pairs.
    SECTION_PERMISSIONS = (SECTIONS + INNER_SECTIONS).to_h.freeze

    # A section's own visibility. `allowed_to?(permission, project)` already answers the
    # whole question — `User#allowed_to?` returns false unless `project.allows_to?` passes,
    # which is the module check AND the closed-project `read:` check, and returns true for
    # an administrator (`user.rb:777-780`). A second `module_enabled?` here would be a
    # second way to ask one question, and the two would eventually disagree.
    def self.allowed?(section, project, actor)
      permission = SECTION_PERMISSIONS[section]
      return false if permission.nil? || project.nil? || actor.nil?
      return false if section == :mail && !allowed?(:templates, project, actor)

      actor.allowed_to?(permission, project)
    end

    # The permission the tab is registered under, or nil when the actor may see no section.
    #
    # NO TAB WHERE THE REPORTS MODULE IS OFF (UX-30, decided 2026-12-16). With the dashboards
    # module alone the tab was a name and a count; the dashboard is managed on the dashboard
    # itself. This is a module check and not `allowed?`'s question: a section's visibility
    # stays the permission's, this decides only whether the tab exists.
    def self.tab_action(project, actor)
      return nil if project.nil? || actor.nil?
      return nil unless project.module_enabled?(:reporter_dashboards_reports)

      SECTIONS.each do |section, permission|
        return permission if allowed?(section, project, actor)
      end
      nil
    end

    def self.label(project)
      project&.module_enabled?(:reporter_project_dashboards) ? LABEL : REPORTS_ONLY_LABEL
    end

    # Zero or one tab, in the shape core's `render_tabs` reads. A REMOTE tab has no `partial:`;
    # `ProjectsHelperPatch` adds the two URL-dependent keys (`onclick`, `url`), which need
    # the view's route helpers and so cannot be built in this pure function.
    def self.tabs(project, actor)
      action = tab_action(project, actor)
      return [] if action.nil?

      [{ name: NAME, action: action, remote: true, label: label(project) }]
    end

    # What the partial prints. Every field is nil when its section is not visible, so a
    # query is never run for a section the actor cannot see; the cheapest way to be sure
    # the tab discloses nothing is not to ask. `templates` and `schedules` are the SAME
    # scopes the index pages use (`Template.listed`, `Schedule.listed`), so the tab cannot
    # disagree with the page it summarises.
    Content = Struct.new(:dashboard_tabs, :templates, :schedules, :heartbeat,
                         keyword_init: true)

    def self.content(project, actor)
      Content.new(
        dashboard_tabs: (project.reporter_project_tabs.count if allowed?(:dashboard, project, actor)),
        templates: (Template.listed(project, actor).to_a if allowed?(:templates, project, actor)),
        schedules: (Schedule.listed(project).to_a if allowed?(:schedules, project, actor)),
        heartbeat: (heartbeat(project, actor) if allowed?(:schedules, project, actor))
      )
    end

    # The SAME `Status` the schedules index renders, through the same keys, so "the
    # scheduler is not running" reads identically in both places. `today:` is passed rather
    # than read here, per CLAUDE.md §6: the caller reads the clock once.
    def self.heartbeat(project, actor)
      Scheduling::Heartbeat.status(
        today: actor.today,
        scope: Schedule.where(project_id: project.id, enabled: true)
      )
    end
  end
end

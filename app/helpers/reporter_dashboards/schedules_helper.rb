# frozen_string_literal: true

module ReporterDashboards
  # T-25's view vocabulary.
  #
  # Every method here exists because the same question is asked from more than one view and
  # a schedule has more nil-able parts than anything else in this plugin: its template can
  # be gone, its repeat rule can be unset, it may never have run. A view that answered each
  # of those inline would answer them slightly differently on each page — which is how a
  # list and a detail page come to disagree about whether a schedule is called anything.
  module SchedulesHelper
    # WHAT TO CALL A SCHEDULE, which has no name column of its own on purpose: a schedule
    # is "this template, on this rhythm", and a second name to keep in step with the
    # template's is a second thing to go stale.
    # A NAME THIS ACTOR MAY SEE. `TemplatesController#find_template` renders 404 for a
    # template that is not visible, so the plugin has already decided such a template's
    # existence is protected — and this helper printed its NAME as the page heading and as
    # every row link, to any `view_…_schedules` holder. That permission is `read: true`, so
    # it leaked out of closed projects too. Measured: a private template called
    # "Q3 LAYOFFS" appeared in both `#index` and `#show`.
    def reporter_schedule_name(schedule)
      template = schedule.template
      return l(:label_reporter_schedule) if template.nil? || !template.visible?(User.current)

      name = template.name.to_s.strip
      name.empty? ? l(:label_reporter_schedule) : name
    end

    # FR-44's warning as ONE sentence, worded per state. A state is chosen rather than all of
    # them concatenated: the page shows a single line, and the most specific cause comes
    # first (nothing has ever run, then overdue, then "cannot be told"). Plain text, no
    # markup, so the caller decides what goes after it.
    def reporter_schedule_warning_text(heartbeat)
      if heartbeat.never_run?
        l(:text_reporter_scheduler_never_ran)
      elsif heartbeat.overdue?
        l(:text_reporter_scheduler_overdue)
      else
        l(:text_reporter_scheduler_undetermined)
      end
    end

    # The identities this actor may bind a schedule to — the same bound the controller
    # enforces, so the picker cannot offer what the controller would refuse.
    def reporter_schedule_assignable_identities(project)
      if User.current.allowed_to?(:render_reporter_dashboards_reports_as_others, project)
        return project.users.active.sorted
      end

      [User.current]
    end

    def reporter_schedule_template_link(schedule)
      template = schedule.template
      # A DANGLING TEMPLATE SAYS SO rather than rendering a link to nothing. It is reachable
      # — `delete_all` and a DB-level delete bypass `dependent: :destroy` — and it is
      # exactly the state an operator is on this page to diagnose.
      return content_tag(:em, l(:text_reporter_schedule_template_missing)) if template.nil?
      # The `visible?` check gates the NAME and not only the link — see
      # `reporter_schedule_name`.
      unless template.visible?(User.current)
        return content_tag(:em, l(:text_reporter_schedule_template_hidden))
      end

      link_to template.name, project_reporter_template_path(schedule.project, template)
    end

    # UX-53 — A SCHEDULE'S HEADING says which one it is: the template's name (as above, only
    # when visible) with its rhythm and first day, so two schedules of one template do not
    # share a heading. Plain text: `title` escapes it.
    def reporter_schedule_title(schedule)
      repeat = schedule.repeat.to_s
      detail = [repeat.empty? ? nil : l(:"label_reporter_schedule_repeat_#{repeat}", default: repeat),
                schedule.start_date && l(:label_reporter_schedule_from, date: format_date(schedule.start_date))]
               .compact
      detail.empty? ? reporter_schedule_name(schedule) : "#{reporter_schedule_name(schedule)} (#{detail.join(', ')})"
    end

    # UX-51 — core's time zones, blank for the server's, and a stored name core does not list
    # (an IANA name typed before this was a select) kept as the first choice, so saving the
    # form does not quietly reset it.
    def reporter_schedule_timezone_options(schedule)
      zones = ActiveSupport::TimeZone.all.map { |zone| [zone.to_s, zone.name] }
      current = schedule.timezone.to_s.strip
      zones.unshift([current, current]) unless current.empty? || zones.any? { |_, name| name == current }
      [['', '']] + zones
    end

    def reporter_schedule_repeat_label(schedule)
      repeat = schedule.repeat.to_s
      return content_tag(:em, l(:label_reporter_schedule_repeat_unset)) if repeat.empty?

      # `default:` so a value from a newer plugin version prints itself instead of raising
      # a translation-missing span in the middle of a list.
      l(:"label_reporter_schedule_repeat_#{repeat}", default: repeat)
    end

    # FR-45 / FR-47 in a phrase. The recipient is usually NOT the person whose visibility
    # produced the numbers, and on a page listing several schedules that difference is the
    # only thing explaining why two reports over one template disagree.
    def reporter_schedule_identity_label(schedule)
      if schedule.render_as == RedmineReporterDashboards::Schedule::RENDER_AS_USER
        return link_to_user(schedule.render_as_user) if schedule.render_as_user

        return content_tag(:em, l(:text_reporter_schedule_identity_missing))
      end

      # NOT `link_to_user(schedule.author) || …`: `link_to_user(nil)` returns `""`, which is
      # truthy, so the fallback could never fire and a schedule whose author account was
      # removed showed a blank cell — the exact state an operator opens this page to
      # diagnose, with nine translations for a branch that was unreachable.
      return content_tag(:em, l(:text_reporter_schedule_identity_missing)) if schedule.author.nil?

      link_to_user(schedule.author)
    end

    # The one line `view_reporter_dashboards_schedules` exists for: did it run, and what
    # happened. Status and date together, because either alone is half an answer — "success"
    # with no date could be from last year.
    def reporter_schedule_last_run(schedule)
      return content_tag(:em, l(:text_reporter_schedule_never_run)) if schedule.last_run_on.nil? &&
                                                                      schedule.last_attempted_at.nil?

      date = format_date(schedule.last_run_on) || format_time(schedule.last_attempted_at)
      status = schedule.last_status.to_s
      return date if status.empty?

      "#{date} (#{l(:"label_reporter_schedule_status_#{status}", default: status)})"
    end

    # A run row's message. The skipped-recipients note is stored in one fixed form and shown
    # in the reader's language; anything else (an engine or render error) is shown as stored.
    def reporter_schedule_run_error(text)
      count = ::RedmineReporterDashboards::Reporting::ScheduledDelivery.skipped_count_in(text)
      count ? l(:text_reporter_schedule_run_recipients_skipped, count: count) : text
    end

    def reporter_schedule_recipients_label(schedule)
      users = schedule.recipient_users.to_a
      return content_tag(:em, l(:text_reporter_schedule_no_recipients)) if users.empty?

      list = safe_join(users.map { |user| link_to_user(user) }, ', ')
      # SAID BEFORE THE RUN, not only in its row: the delivery skips a recipient who may not
      # view reports in this project (`ReportRecipients`).
      # Against the form's own list, one roles query rather than `allowed_to?` per recipient.
      allowed = ::RedmineReporterDashboards::ReportRecipients.choices(schedule.project, admins: true)
                                                             .map(&:id)
      skipped = users.count { |user| !allowed.include?(user.id) }
      return list if skipped.zero?

      safe_join([list, tag.br,
                 content_tag(:em, l(:text_reporter_schedule_recipients_skipped, count: skipped),
                             class: 'info')])
    end
  end
end

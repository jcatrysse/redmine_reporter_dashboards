# frozen_string_literal: true

module ReporterProjectPagesHelper
  REPORTER_PROJECT_LIMITS = [5, 10, 25, 50, 100].freeze

  # Directional controls. On Redmine 6 (SVG icon sprite) we use the core
  # angle-* icons, all four of which exist in the core sprite. On Redmine 5,
  # which has no SVG sprite and no complete arrow set in its CSS icon font, we
  # fall back to accessible Unicode arrow glyphs so the buttons render on both.
  REPORTER_MOVE_ICONS = {
    'up' => 'angle-up', 'down' => 'angle-down',
    'left' => 'angle-left', 'right' => 'angle-right'
  }.freeze
  REPORTER_MOVE_GLYPHS = {
    'up' => "▲", 'down' => "▼", 'left' => "◀", 'right' => "▶"
  }.freeze
  REPORTER_MOVE_LABELS = {
    'up' => :label_move_up, 'down' => :label_move_down,
    'left' => :label_move_left, 'right' => :label_move_right
  }.freeze

  # True when the running Redmine renders icons through the SVG sprite system
  # introduced in Redmine 6.0 (IconsHelper#sprite_icon).
  #
  # The version test itself lives in Compat, not here: E4 and CLAUDE.md §4 give
  # version divergence exactly one home, and this method used to be the counter-example
  # — a bare `Redmine::VERSION::MAJOR >= 6` in a helper. The NAME stays because it is
  # the seam both icon branches are tested through (`stub(:reporter_dashboard_svg_icons?,
  # false)`), which is how the 5.1 path is asserted on a machine that cannot run 5.1.
  def reporter_dashboard_svg_icons?
    RedmineReporterDashboards::Compat.svg_icons?
  end

  # ONE icon call for both icon systems, and the reason it exists is a correction:
  # every view here already carries Redmine 5's CSS icon classes on the link
  # (`class: 'icon icon-settings'`) and documents that "on Redmine 5 it renders no
  # <svg>, so the label gives the link a body". That design was right. The belief
  # underneath it was not — `sprite_icon` does not merely render nothing on Redmine
  # 5.1, it DOES NOT EXIST there: IconsHelper arrived in 6.0. So every one of those
  # views raised
  #
  #   ActionView::Template::Error: undefined method `sprite_icon'
  #
  # on 5.1, which is 27 of the 92 errors the first 5.1 CI run reported (the other 65
  # were D-2, RedmineReporterDashboards::Compat.base_record). Nobody saw it because the
  # full-application suite could not run in CI until T-09 removed the private-plugin
  # secret.
  #
  # The label alone is exactly what the views already expect on 5.1: `icon-only` hides
  # the text and `icon icon-<name>` paints the glyph from the CSS sprite. So no icon
  # NAME mapping is needed — the class already on each link is the 5.1 icon.
  #
  # Not in `compat.rb` with base_record, deliberately: this one needs view context
  # (`sprite_icon` itself), and the version predicate it branches on already lived
  # here. One method, one divergence, one place — CLAUDE.md §4.
  def reporter_dashboard_icon(name, label)
    return sprite_icon(name, label) if reporter_dashboard_svg_icons?

    label.to_s
  end

  # A single move control (link) rendered version-safely. Used both for widget
  # movement and for tab ordering, so the two stay visually consistent and both
  # work on Redmine 5 and 6.
  #
  # method: the two callers differ. Moving a widget PATCHes the tab it belongs to;
  # reordering tabs POSTs to its own /order endpoint, which has not changed.
  def reporter_dashboard_move_link(direction, url, method: :post)
    direction = direction.to_s
    label = l(REPORTER_MOVE_LABELS[direction])

    if reporter_dashboard_svg_icons?
      link_to reporter_dashboard_icon(REPORTER_MOVE_ICONS[direction], label), url,
              method: method, class: 'icon-only reporter-move-control',
              title: label, 'aria-label' => label
    else
      glyph = content_tag('span', REPORTER_MOVE_GLYPHS[direction], 'aria-hidden' => 'true')
      link_to glyph, url,
              method: method,
              class: 'reporter-move-control reporter-move-control--glyph',
              title: label, 'aria-label' => label
    end
  end

  def render_reporter_project_blocks(blocks, tab, project)
    content = ''.html_safe
    if blocks.present?
      blocks.each do |block|
        content << render_reporter_project_block(block, tab, project).to_s
      end
    end
    content
  end

  def render_reporter_project_block(block, tab, project)
    # M1: only spent-time reports require the time-entries permission.
    #     Issue reports use :view_issues, which authorize already enforces.
    base_block = RedmineReporterDashboards::ProjectPage.base_block_name(block)
    if base_block == 'report_by_spent_time' &&
       !User.current.allowed_to?(:view_time_entries, project, global: true)
      return ''
    end

    content = render_reporter_project_block_content(block, tab, project)
    if content.present?
      contextual = ''.html_safe
      if manage_reporter_project_page?(project)
        moves = reporter_project_block_move_controls(block, tab, project)
        close = link_to(reporter_dashboard_icon('close', l(:button_delete)),
                        remove_reporter_project_block_path(project_id: project.id, block: block, tab: tab.id),
                        method: :delete, data: { confirm: l(:text_are_you_sure) },
                        class: 'icon-only icon-close', title: l(:button_delete))
        contextual = content_tag('div', moves + close, class: 'contextual')
      end

      content_tag('div', contextual + content, class: 'mypage-box', id: "reporter-block-#{block}")
    end
  end

  # Up/down/left/right buttons for a widget. A direction is only rendered when
  # the move would actually change the layout (RowLayout#can_move?), so widgets
  # at an edge don't show dead controls.
  def reporter_project_block_move_controls(block, tab, project)
    controls = ''.html_safe
    RedmineReporterDashboards::RowLayout::DIRECTIONS.each do |direction|
      next unless tab.can_move_block?(block, direction)

      controls << reporter_dashboard_move_link(
        direction,
        move_reporter_project_block_path(project_id: project.id, block: block, tab: tab.id, direction: direction),
        method: :patch
      )
    end
    # A widget alone on the page can't move in any direction; don't emit an empty
    # wrapper (it would still add margin next to the close button).
    return ''.html_safe if controls.blank?

    content_tag('span', controls, class: 'reporter-move-controls')
  end

  def render_reporter_project_block_content(block, tab, project)
    block_definition = RedmineReporterDashboards::ProjectPage.find_block(block)
    unless block_definition
      Rails.logger.warn("Unknown block \"#{block}\" found in project #{project.identifier} (id=#{project.id})")
      return
    end

    settings = tab.block_settings(block)
    partial = block_definition[:partial]
    if partial
      begin
        render(partial: partial, locals: {
                 user:     User.current,
                 project:  project,
                 settings: settings,
                 block:    block,
                 tab:      tab,
                 editable: manage_reporter_project_page?(project)
               })
      rescue ActionView::MissingTemplate
        Rails.logger.warn("Partial \"#{partial}\" missing for block \"#{block}\" in project #{project.identifier} (id=#{project.id})")
        return nil
      rescue StandardError => e
        reporter_project_block_error(block, project, e)
      end
    else
      begin
        send :"render_reporter_project_#{block_definition[:name]}_block", block, settings, project
      rescue StandardError => e
        reporter_project_block_error(block, project, e)
      end
    end
  end

  # ONE widget failing must not take the dashboard page with it.
  #
  # Redmine core's my_helper rescues only ActionView::MissingTemplate here, and this
  # method was written from it — but the two are not in the same position. Core's
  # my-page blocks are all core's own code, whereas ProjectPage.additional_blocks
  # discovers widgets by globbing OTHER plugins' view directories, so a partial this
  # plugin has never seen raising an exception is a first-class scenario rather than an
  # edge case. Without this, one such widget 500s the whole dashboard for every viewer.
  #
  # It used to have a second, concrete instance of its own: the two report widgets named
  # the base plugin's `ReportTemplate`, which cannot be loaded under Rails 8.1, so both
  # raised the moment they were rendered on Redmine 7.0. T-26a removed that — the report
  # widgets are this plugin's own now — and the rescue stays for the case it was actually
  # written for, which is a partial this plugin has never seen.
  #
  # A visible placeholder, not nil: a widget that renders as nothing disappears from the
  # page together with its contextual controls, so nobody can remove it from the layout
  # any more. The placeholder keeps the box — and therefore the close button — so a
  # broken widget can still be taken off the dashboard. The reason goes to the log, not
  # to the page.
  def reporter_project_block_error(block, project, error)
    Rails.logger.error(
      "[reporter_dashboards] widget #{block.inspect} in project #{project.identifier} " \
      "(id=#{project.id}) could not be rendered: #{error.class}: #{error.message}\n" \
      "#{Array(error.backtrace).first(5).join("\n")}"
    )
    content_tag('p', l(:error_reporter_widget_render_failed), class: 'warning')
  end

  def reporter_project_block_select_tag(tab, project)
    blocks_in_use = tab.block_rows.flatten
    options = content_tag('option')
    RedmineReporterDashboards::ProjectPage.block_options(blocks_in_use, project: project)
                                           .each do |label, block|
      options << content_tag('option', label, value: block, disabled: block.blank?)
    end
    select_tag('block', options, id: 'reporter-block-select',
                                 onchange: "$('#reporter-block-form').submit();")
  end

  def reporter_project_limit_options(selected)
    options = [[l(:label_all), '0']] + REPORTER_PROJECT_LIMITS.map { |limit| [limit, limit] }
    options_for_select(options, selected)
  end

  def reporter_project_block_limit(settings, default: 10)
    limit_value = settings[:limit] || settings['limit']
    return default if limit_value.blank?

    limit = limit_value.to_i
    return nil if limit.zero?
    return limit if REPORTER_PROJECT_LIMITS.include?(limit)

    default
  end

  def reporter_project_group_by_options(query, settings)
    group_by = reporter_project_group_by_selection(query, settings)
    options = [[l(:label_none), '']] +
              query.groupable_columns.map { |column| [column.caption, column.name.to_s] }
    options_for_select(options, group_by.to_s)
  end

  def reporter_project_group_by_value(query, settings)
    group_by = settings[:group_by] || settings['group_by']
    return if group_by.blank?

    reporter_project_group_by_allowed?(query, group_by) ? group_by : nil
  end

  # UX decision 4 — the report widget's settings form, rendered ONLY when an editor opens it
  # (`ReporterProjectPagesController#report_settings`), never on a page view. The query list
  # and the template list are computed here, once per click, from the same two scopes the
  # widget resolves against, with the actor passed explicitly (INV-1): `Query.visible`
  # without an argument would read `User.current` inside core.
  def reporter_report_settings_form(block, tab, project, actor)
    source = RedmineReporterDashboards::WidgetReport.source_for(block)

    render partial: 'reporter_project_pages/report_settings',
           locals: { block: block, settings: tab.block_settings(block), project: project, tab: tab,
                     queries: RedmineReporterDashboards::WidgetReport.queries_for(
                       project: project, actor: actor, source: source
                     ),
                     report_templates: RedmineReporterDashboards::WidgetReport.templates_for(
                       project: project, actor: actor, source: source
                     ),
                     projects: RedmineReporterDashboards::WidgetReport.projects_for(actor: actor) }
  end

  def manage_reporter_project_page?(project)
    User.current.admin? || User.current.allowed_to?(:manage_reporter_project_page, project)
  end

  def render_reporter_project_issuesassignedtome_block(block, settings, project)
    query = IssueQuery.new(name: l(:label_assigned_to_me_issues), project: project, user: User.current)
    query.add_filter 'assigned_to_id', '=', ['me']
    query.column_names = settings[:columns].presence || ['tracker', 'status', 'subject']
    query.sort_criteria = settings[:sort].presence || [['priority', 'desc'], ['updated_on', 'desc']]
    query.group_by = reporter_project_group_by_value(query, settings)
    issues = query.issues(limit: reporter_project_block_limit(settings))

    render partial: 'reporter_project_pages/core_blocks/issues',
           locals: { query: query, issues: issues, block: block, settings: settings, project: project, tab: @tab,
                     editable: manage_reporter_project_page?(project) }
  end

  def render_reporter_project_issuesreportedbyme_block(block, settings, project)
    query = IssueQuery.new(name: l(:label_reported_issues), project: project, user: User.current)
    query.add_filter 'author_id', '=', ['me']
    query.column_names = settings[:columns].presence || ['tracker', 'status', 'subject']
    query.sort_criteria = settings[:sort].presence || [['updated_on', 'desc']]
    query.group_by = reporter_project_group_by_value(query, settings)
    issues = query.issues(limit: reporter_project_block_limit(settings))

    render partial: 'reporter_project_pages/core_blocks/issues',
           locals: { query: query, issues: issues, block: block, settings: settings, project: project, tab: @tab,
                     editable: manage_reporter_project_page?(project) }
  end

  def render_reporter_project_issuesupdatedbyme_block(block, settings, project)
    query = IssueQuery.new(name: l(:label_updated_issues), project: project, user: User.current)
    query.add_filter 'updated_by', '=', ['me']
    query.column_names = settings[:columns].presence || ['tracker', 'status', 'subject']
    query.sort_criteria = settings[:sort].presence || [['updated_on', 'desc']]
    query.group_by = reporter_project_group_by_value(query, settings)
    issues = query.issues(limit: reporter_project_block_limit(settings))

    render partial: 'reporter_project_pages/core_blocks/issues',
           locals: { query: query, issues: issues, block: block, settings: settings, project: project, tab: @tab,
                     editable: manage_reporter_project_page?(project) }
  end

  def render_reporter_project_issueswatched_block(block, settings, project)
    query = IssueQuery.new(name: l(:label_watched_issues), project: project, user: User.current)
    query.add_filter 'watcher_id', '=', ['me']
    query.column_names = settings[:columns].presence || ['tracker', 'status', 'subject']
    query.sort_criteria = settings[:sort].presence || [['updated_on', 'desc']]
    query.group_by = reporter_project_group_by_value(query, settings)
    issues = query.issues(limit: reporter_project_block_limit(settings))

    render partial: 'reporter_project_pages/core_blocks/issues',
           locals: { query: query, issues: issues, block: block, settings: settings, project: project, tab: @tab,
                     editable: manage_reporter_project_page?(project) }
  end

  def render_reporter_project_issuequery_block(block, settings, project)
    query = IssueQuery.visible.where(project_id: [nil, project.id]).find_by(id: settings[:query_id])

    if query
      query.column_names = settings[:columns] if settings[:columns].present?
      query.sort_criteria = settings[:sort] if settings[:sort].present?
      query.group_by = reporter_project_group_by_value(query, settings) if reporter_project_group_by_configured?(settings)
      issues = query.issues(limit: reporter_project_block_limit(settings))
      render partial: 'reporter_project_pages/core_blocks/issues',
             locals: { query: query, issues: issues, block: block, settings: settings, project: project, tab: @tab,
                       editable: manage_reporter_project_page?(project) }
    else
      queries = IssueQuery.visible.where(project_id: [nil, project.id]).sorted
      render partial: 'reporter_project_pages/core_blocks/issue_query_selection',
             locals: { queries: queries, block: block, settings: settings, project: project, tab: @tab,
                       editable: manage_reporter_project_page?(project) }
    end
  end

  def render_reporter_project_news_block(block, settings, project)
    news = project.news.visible.limit(reporter_project_block_limit(settings)).includes(:author, :project)
                   .order("#{News.table_name}.created_on DESC").to_a

    render partial: 'reporter_project_pages/core_blocks/news',
           locals: { block: block, news: news, settings: settings, project: project, tab: @tab,
                     editable: manage_reporter_project_page?(project) }
  end

  def render_reporter_project_documents_block(block, settings, project)
    documents = project.documents.visible.order("#{Document.table_name}.created_on DESC")
                       .limit(reporter_project_block_limit(settings)).to_a

    render partial: 'reporter_project_pages/core_blocks/documents',
           locals: { block: block, documents: documents, settings: settings, project: project, tab: @tab,
                     editable: manage_reporter_project_page?(project) }
  end

  def render_reporter_project_calendar_block(block, settings, project)
    calendar = Redmine::Helpers::Calendar.new(User.current.today, current_language, :week)
    # A date redmine_issue_field_visibility hides from the viewer neither selects an issue
    # nor places it on a day.
    hidden = reporter_project_hidden_dates(project)
    dates = %w[start_date due_date] - hidden
    issues = dates.map { |date| Issue.where(date => calendar.startdt..calendar.enddt) }.reduce(:or) || Issue.none
    calendar.events = Issue.visible.where(project: project).merge(issues)
      .includes(:project, :tracker, :priority, :assigned_to)
      .references(:project, :tracker, :priority, :assigned_to)
      .to_a.each { |issue| hidden.each { |date| issue[date] = nil } }

    render partial: 'reporter_project_pages/core_blocks/calendar',
           locals: { calendar: calendar, block: block, settings: settings, project: project, tab: @tab,
                     editable: manage_reporter_project_page?(project) }
  end

  def reporter_project_hidden_dates(project)
    return [] unless RedmineReporterDashboards::Liquid::Batch.field_visibility_rule?

    RedmineIssueFieldVisibility.hidden_core_fields(User.current, project).map(&:to_s) & %w[start_date due_date]
  end

  def render_reporter_project_timelog_block(block, settings, project)
    days = settings[:days].to_i
    days = 7 if days < 1 || days > 365

    entries = TimeEntry.visible.where(project: project, user_id: User.current.id)
      .where("#{TimeEntry.table_name}.spent_on BETWEEN ? AND ?", User.current.today - (days - 1), User.current.today)
      .joins(:activity, :project)
      .references(:issue => [:tracker, :status])
      .includes(:issue => [:tracker, :status])
      .order("#{TimeEntry.table_name}.spent_on DESC, #{Project.table_name}.name ASC, #{Tracker.table_name}.position ASC, #{Issue.table_name}.id ASC")
      .to_a
    entries_by_day = entries.group_by(&:spent_on)

    render partial: 'reporter_project_pages/core_blocks/timelog',
           locals: { block: block, entries: entries, entries_by_day: entries_by_day, days: days, settings: settings,
                     project: project, tab: @tab, editable: manage_reporter_project_page?(project) }
  end

  def render_reporter_project_activity_block(block, settings, project)
    events_by_day = Redmine::Activity::Fetcher.new(User.current, project: project)
      .events(nil, nil, limit: reporter_project_block_limit(settings))
      .group_by { |event| User.current.time_to_date(event.event_datetime) }

    render partial: 'reporter_project_pages/core_blocks/activity',
           locals: { block: block, events_by_day: events_by_day, settings: settings, project: project, tab: @tab,
                     editable: manage_reporter_project_page?(project) }
  end

  private

  def reporter_project_group_by_selection(query, settings)
    group_by = reporter_project_group_by_value(query, settings)
    group_by.presence || query.group_by
  end

  def reporter_project_group_by_allowed?(query, group_by)
    query.groupable_columns.any? { |column| column.name.to_s == group_by.to_s }
  end

  def reporter_project_group_by_configured?(settings)
    settings.key?(:group_by) || settings.key?('group_by')
  end
end

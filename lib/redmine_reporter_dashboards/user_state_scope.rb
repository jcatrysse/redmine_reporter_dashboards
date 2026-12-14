# frozen_string_literal: true

module RedmineReporterDashboards
  # Build H1 (Jan, 2026-12-14) — WHICH BLOCK a remembered value belongs to, decided by the
  # server.
  #
  # A scope is one report block instance and the template it currently shows:
  #
  #   my:<block>              a my-page block, which belongs to the logged-in user
  #   tab:<tab id>:<block>    a block on a project dashboard tab
  #
  # THE FRAME NEVER SUPPLIES ONE. The endpoint receives a block name and, for a project
  # block, a tab id, and this module answers whether the actor may currently see that block
  # at all, from the same rules the page itself renders by. Anything it cannot establish
  # answers nil, and nil is "state unavailable": fail closed (CLAUDE.md §4).
  #
  #   * the actor is logged in (an anonymous reader has no storage);
  #   * the block is a REPORT block (`WidgetReport.source_for`), `__N` suffix included;
  #   * a my-page block is in THIS user's my-page layout; a project block is in the tab's
  #     layout, the tab's project has the dashboards module and the actor holds
  #     `:view_reporter_project_page` there;
  #   * the spent-time block additionally needs `:view_time_entries`, as on the page;
  #   * the block's stored template resolves through `WidgetReport.template_for`, which is
  #     `Template.visible(actor)` — so a template the actor may no longer read has no state.
  #
  # A CLOSED PROJECT STILL STORES A READER'S OWN STATE: decided by Jan, 2026-12-14: allowed.
  # `:view_reporter_project_page` is a read permission, so core lets it through on a closed
  # project, and starring a row writes nothing to the project. Project data stays read-only.
  #
  # The actor is always passed in (INV-1). Nothing here reads `User.current`.
  module UserStateScope
    Scope = Struct.new(:scope_key, :template_id, keyword_init: true)

    MY_PAGE_PREFIX = 'my:'
    TAB_PREFIX = 'tab:'

    module_function

    # The endpoint's entry point. `tab_id` blank means a my-page block.
    def resolve(actor:, block:, tab_id: nil)
      return nil unless logged?(actor)

      block = block.to_s
      return nil unless WidgetReport.source_for(block)

      if tab_id.blank?
        for_my_page(actor, block)
      else
        id = tab_id.to_s
        return nil unless id.match?(/\A\d{1,10}\z/)

        tab = ReporterProjectTab.find_by(id: Integer(id, 10))
        tab && for_tab(actor, tab, block)
      end
    end

    def for_my_page(actor, block)
      pref = actor.pref
      return nil unless my_page_blocks(pref).include?(block)
      return nil unless WidgetReport.block_permitted?(block, actor)

      template = WidgetReport.template_for(
        project: nil, actor: actor, source: WidgetReport.source_for(block),
        template_id: setting(pref.my_page_settings(block), :report_template_id)
      )
      template && Scope.new(scope_key: my_page_key(block), template_id: template.id)
    end

    def for_tab(actor, tab, block)
      project = tab.project
      return nil unless project&.module_enabled?(Permissions::DASHBOARDS_MODULE)
      return nil unless actor.allowed_to?(:view_reporter_project_page, project)
      return nil unless tab.block_rows.flatten.include?(block)
      if ProjectPage.base_block_name(block) == 'report_by_spent_time' &&
         !actor.allowed_to?(:view_time_entries, project, global: true)
        return nil
      end

      settings = (tab.settings || {})[block] || {}
      template = WidgetReport.template_for(
        project: project, actor: actor, source: WidgetReport.source_for(block),
        template_id: setting(settings, :report_template_id)
      )
      template && Scope.new(scope_key: tab_key(tab.id, block), template_id: template.id)
    end

    # For a view that has ALREADY resolved the block and rendered its template: it only
    # needs to know whether this reader gets storage. The checks above are the page's own,
    # and the page has just passed them.
    def for_rendered(actor:, scope_key:, template:)
      return nil unless logged?(actor) && template

      Scope.new(scope_key: scope_key, template_id: template.id)
    end

    def my_page_key(block)
      "#{MY_PAGE_PREFIX}#{block}"
    end

    def tab_key(tab_id, block)
      "#{TAB_PREFIX}#{tab_id}:#{block}"
    end

    # Every key of one tab, for its deletion: `tab:3:` matches `tab:3:report_by_issues` and
    # not `tab:31:…`, because the separator is part of the prefix.
    def tab_prefix(tab_id)
      "#{TAB_PREFIX}#{tab_id}:"
    end

    def my_page_blocks(pref)
      layout = pref.my_page_layout
      return [] unless layout.respond_to?(:values)

      layout.values.flatten.map(&:to_s)
    end

    def logged?(actor)
      actor.respond_to?(:logged?) && actor.logged?
    end

    def setting(settings, key)
      return nil unless settings.respond_to?(:[])

      settings[key] || settings[key.to_s]
    end
  end
end

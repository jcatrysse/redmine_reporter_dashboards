# frozen_string_literal: true

module ReporterDashboards
  # UX-06 — CHANGING SEVERAL TEMPLATES AT ONCE, shared by the project's template list and
  # Administration -> Reports, as `TemplateAuthoring` shares the editor.
  #
  # Core's shape throughout: the list is a form with `data-cm-url` and an `ids[]` box per row,
  # the right-click menu is a small page this module renders, its items post here, and a
  # change that needs more than one click (roles) opens a bulk edit form, as core's issue list
  # does. Jan, 2026-12-16: "templates in bulk toewijzen (zichtbaarheid/rollen)".
  #
  # --- WHO MAY ---
  #
  # Each controller decides who reaches the actions (`authorize` in a project, `require_admin`
  # in Administration) and which rows can be named (`bulk_scope`). This module then asks the
  # per-record questions for EVERY row, before writing any: edit (`editable_by?`), the wider
  # visibility (`manage_public_…` where the template ends up), and the target of a move
  # (`add_…` there, or an administrator for "For all projects"). One row that fails refuses
  # the whole request with 403, as core's bulk issue update does, so a request never half
  # applies a permission decision. A row that is ALLOWED but does not save (a move that
  # would strand its schedules, a name taken in the target) is reported by name in the flash
  # and left as it was.
  #
  # Not a `_controller.rb` file, so the permission map spec does not read it as a controller.
  module TemplateBulk
    Template = RedmineReporterDashboards::Template

    # The menu's items, and the bulk edit form, read these.
    def self.included(base)
      base.helper_method :bulk_scope_projects, :bulk_may_move?, :bulk_may_publish?
    end

    private

    # `ids[]`, as core posts them; any id outside `scope` (what this page may list) is a 404,
    # the answer `find_template` gives for a template this user cannot see.
    def find_bulk_templates(scope)
      ids = Array(params[:ids]).map(&:to_s).grep(/\A\d+\z/).uniq
      @templates = ids.empty? ? [] : scope.where(id: ids).preload(:project, :roles).order(:name, :id).to_a
      render_404 if @templates.empty? || @templates.size != ids.size
    end

    def bulk_editable?
      @templates.all? { |template| template.editable_by?(User.current) }
    end

    # Projects a selection may move to: where this user may create templates.
    def bulk_scope_projects
      @bulk_scope_projects ||=
        Project.allowed_to(User.current, :add_reporter_dashboards_templates).to_a.sort_by(&:lft)
    end

    def bulk_may_move?
      User.current.admin? || bulk_scope_projects.size > 1
    end

    # Whether "to any users" and "to these roles" may be offered for every selected row.
    def bulk_may_publish?
      @templates.all? { |template| template.visibility_editable_by?(User.current) }
    end

    # ------------------------------------------------------------------ the request

    # :unchanged, nil ("For all projects"), a Project, or :refused.
    def bulk_target
      if params[:template_for_all].to_s == '1' || bulk_attributes[:project_id].to_s == TemplateAuthoring::FOR_ALL_PROJECTS
        return User.current.admin? ? nil : :refused
      end

      raw = bulk_attributes[:project_id].to_s
      return :unchanged if raw.empty?

      project = Project.find_by(id: raw)
      return :refused if project.nil?

      User.current.allowed_to?(:add_reporter_dashboards_templates, project) ? project : :refused
    end

    def bulk_attributes
      raw = params[:template]
      raw.respond_to?(:key?) ? raw : {}
    end

    def bulk_visibility
      raw = bulk_attributes[:visibility].to_s
      return nil if raw.empty?

      value = raw.to_i
      Template::VISIBILITIES.include?(value) && raw.match?(/\A\d\z/) ? value : :refused
    end

    # A closed set: '' leaves it, '1' and '0' set it. Anything else is refused rather than
    # read through Rails' boolean cast, which takes every unknown string as true.
    def bulk_enabled
      case bulk_attributes[:enabled].to_s
      when '' then nil
      when '1' then true
      when '0' then false
      else :refused
      end
    end

    # ------------------------------------------------------------------ applying

    # Every question asked for every row first; 403 if any answer is no. Then each row is
    # written in its own savepoint and the ones that did not save are named.
    def bulk_update_templates
      target = bulk_target
      visibility = bulk_visibility
      enabled = bulk_enabled
      return deny_access if [target, visibility, enabled].include?(:refused)
      return deny_access unless bulk_editable?
      return deny_access if visibility && visibility != Template::VISIBILITY_PRIVATE &&
                            !bulk_publishable_after_move?(target)

      role_ids = Array(bulk_attributes[:role_ids]).map(&:to_s).grep(/\A\d+\z/)
      failed = @templates.reject do |template|
        bulk_save(template, target: target, visibility: visibility, role_ids: role_ids,
                            enabled: enabled)
      end
      bulk_flash(failed)
    end

    # The wider visibility is decided where the template will live, as the single edit does.
    def bulk_publishable_after_move?(target)
      return User.current.admin? if target.nil?

      @templates.all? do |template|
        project = target == :unchanged ? template.project : target
        next User.current.admin? if project.nil?

        User.current.allowed_to?(:manage_public_reporter_dashboards_templates, project)
      end
    end

    def bulk_save(template, target:, visibility:, role_ids:, enabled:)
      saved = false
      Template.transaction(requires_new: true) do
        template.enabled = enabled unless enabled.nil?
        moved = !(target == :unchanged || target&.id == template.project_id)
        if moved
          blockers = template.move_blockers(target)
          if blockers.values.any?(&:positive?)
            template.errors.add(:base, l(:error_reporter_template_move_blocked,
                                         schedules: blockers[:schedules],
                                         share_links: blockers[:share_links],
                                         blocks: blockers[:blocks]))
            raise ActiveRecord::Rollback
          end
          template.project = target
        end
        if visibility
          template.visibility = visibility
          template.role_ids = visibility == Template::VISIBILITY_ROLES ? role_ids : []
        end
        # A move into a project where this user may not publish makes it private, as the edit
        # form does. Without a move nothing else touches the visibility: switching a public
        # template off must not also make it private.
        if moved && !template.visibility_editable_by?(User.current)
          template.visibility = Template::VISIBILITY_PRIVATE
          template.role_ids = []
        end
        saved = template.save
        raise ActiveRecord::Rollback unless saved
      end
      saved
    end

    def bulk_flash(failed)
      if failed.empty?
        flash[:notice] = l(:notice_successful_update)
      else
        flash[:error] = l(:notice_reporter_templates_failed_to_save,
                          count: failed.size, total: @templates.size,
                          names: failed.map { |template| bulk_failure(template) }.join('; '))
      end
    end

    # ESCAPED HERE, because core renders a flash as HTML (`render_flash_messages` marks it
    # `html_safe`) and a template's name is anybody's text: a name carrying markup would run
    # in the browser of whoever bulk-changes it, typically an administrator.
    def bulk_failure(template)
      reasons = template.errors.full_messages
      text = reasons.empty? ? template.name_was.to_s : "#{template.name_was} (#{reasons.join(', ')})"
      ERB::Util.html_escape(text)
    end

    def bulk_destroy_templates
      return deny_access unless @templates.all? { |template| template.deletable_by?(User.current) }

      @templates.each(&:destroy)
      flash[:notice] = l(:notice_successful_delete)
    end
  end
end

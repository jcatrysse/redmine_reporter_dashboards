# frozen_string_literal: true

module ReporterDashboards
  # Build G (Jan, 2026-12-13) — ADMINISTRATION -> REPORTS.
  #
  # One page where an administrator oversees the plugin across every project, without
  # opening each one: templates, schedules, sent mail and share links. Before it, those were
  # reachable only per project (Project -> Settings -> Reports and dashboards), and a global
  # template (project_id NULL) could be edited only from inside some project and created only
  # by the rake import.
  #
  # --- WHO, AND WHY THERE IS NO PERMISSION ---
  #
  # `require_admin` on every action, unscoped. The page spans every project and Redmine has
  # no role grant above a project, so there is nothing a permission could be held in; the
  # same construction makes a global template admin-only (`Template#editable_by?`). Each
  # action is listed in `Permissions::NON_PERMISSION_GUARDS` with this guard, and
  # `permission_map_spec.rb` checks that claim against this file.
  #
  # --- WHAT THIS PAGE DOES NOT DO ---
  #
  # It does not edit a PROJECT template: that has a page in its project and a second edit
  # form would be a second way of doing it. `find_global_template` therefore refuses any id
  # whose row has a project, with the same 404 as an id that does not exist. It does not send
  # mail, mint links or create schedules either; those need a project and an identity to run
  # as, which is what the project pages are for.
  #
  # --- STATE CHANGES ---
  #
  # PATCH (pause/resume), DELETE (schedule) and POST (revoke, create, preview), never GET,
  # so Redmine's CSRF check covers all of them and no link prefetcher can fire one.
  class AdminOverviewController < ApplicationController
    include TemplateAuthoring
    # UX-06 — the same check boxes, menu and bulk form as a project's template list.
    include TemplateBulk
    helper :context_menus
    # UX-09 — the history of a global template, as a project template has it.
    include TemplateHistory

    Schedule = RedmineReporterDashboards::Schedule
    ShareLink = RedmineReporterDashboards::ShareLink
    MailSend = RedmineReporterDashboards::MailSend
    WidgetReport = RedmineReporterDashboards::WidgetReport

    # The four lists, named where the tab bar names them. Anything else in `?tab=` falls
    # back to the first rather than drawing no tab at all.
    TABS = AdminOverviewHelper::TABS.map(&:first).freeze

    layout 'admin'
    self.main_menu = false
    menu_item :reporter_dashboards_admin_overview

    # THE EDITOR'S PARTIALS ARE THE TEMPLATES CONTROLLER'S, and they are found by name.
    # `_editor` renders `form`, `lint`, `chart_form` and `drop_reference`, and the preview
    # page renders `editor`, `diagnostics` and `degradations` — all relative names, which
    # Rails resolves against the CONTROLLER's prefixes, not the directory of the view doing
    # the rendering. Adding the templates directory as a second prefix is what lets this
    # controller render those files unchanged instead of keeping a copy of them.
    def self.local_prefixes
      [controller_path, 'reporter_dashboards/templates']
    end
    private_class_method :local_prefixes

    helper :reporter_project_pages
    helper 'reporter_dashboards/templates'
    helper 'reporter_dashboards/schedules'
    helper 'reporter_dashboards/mail'

    before_action :require_admin
    before_action :find_filter_project, only: [:index]
    before_action :find_global_template, only: [:edit_template, :update_template, :template_history,
                                                :template_diff, :template_restore]
    before_action :find_preview_base, only: [:preview_template]
    before_action :find_schedule, only: [:update_schedule, :destroy_schedule]
    before_action :find_share_link, only: [:revoke_share_link]
    before_action :find_any_template, only: [:trust_template, :revoke_template_trust]
    before_action :find_bulk_templates_anywhere, only: [:templates_context_menu, :templates_bulk_edit,
                                                        :templates_bulk_update,
                                                        :templates_bulk_destroy]

    # ------------------------------------------------------------------ the overview

    def index
      @tab = TABS.include?(params[:tab]) ? params[:tab] : TABS.first
      @filter_projects = Project.all.to_a

      load_templates
      load_schedules
      load_mail_sends
      load_share_links
      writers = RedmineReporterDashboards::Permissions::AuthoringAudit.rows(Role.order(:id).to_a)
      @builtin_writers = writers.select(&:builtin?)
      @legacy_writers = writers.select { |row| row.only_base? && !row.builtin? }
    end

    # ------------------------------------------------------------------ global templates

    def new_template
      @template = Template.new(project_id: nil, author_id: User.current.id,
                               visibility: Template::VISIBILITY_PRIVATE)
      lint_editor
    end

    def create_template
      @template = Template.new(template_params)
      # NEVER FROM PARAMS. `author_id` decides who `edit_own_…` would let through — the same
      # line as `TemplatesController#create`. The template is global unless "For all
      # projects" is unticked and a project chosen, through the same check (UX-04).
      @template.project_id = nil
      @template.author_id = User.current.id
      return render_editor_refusal(:new_template) unless apply_scope(@template, default_project: nil)

      if save_with_visibility(@template)
        flash[:notice] = l(:notice_successful_create)
        redirect_to reporter_dashboards_admin_path(tab: 'templates')
      else
        lint_editor
        render :new_template, status: :unprocessable_entity
      end
    end

    def edit_template
      load_trust_editor(@template)
      lint_editor
    end

    def update_template
      load_trust_editor(@template)
      @template.attributes = template_params
      return render_editor_refusal(:edit_template) unless apply_scope(@template, default_project: nil)

      if save_with_visibility(@template)
        flash[:notice] = l(:notice_successful_update)
        redirect_to reporter_dashboards_admin_path(tab: 'templates')
      else
        lint_editor
        render :edit_template, status: trust_confirmation_pending? ? :ok : :unprocessable_entity
      end
    end

    # THE PREVIEW NEEDS A PROJECT FOR ITS DATA, and a global template has none, so the
    # administrator picks one in the editor. Everything after that is the project preview:
    # the same unsaved copy, the same lint, the same blocking check and the same render
    # (`TemplateAuthoring`), and the same page.
    #
    # `@preview_project`, NOT `@project`. Redmine's layout draws the PROJECT menu whenever
    # `@project` is set, which would put a project's tabs above an administration page.
    def preview_template
      @preview_project = Project.visible(User.current).find_by(id: params[:preview_project_id])
      @template = preview_subject(@preview_project)
      @editor_targets = helpers.reporter_admin_editor_targets(@preview_base, @preview_project)
      lint_editor

      return render_preview(:unprocessable_entity) if preview_blocking_errors?

      if @preview_project.nil?
        # After `preview_blocking_errors?`, which validates and so clears `errors`.
        # A PREVIEW error, worded as one (UX-05): the template itself has no project to miss.
        @template.errors.add(:base, l(:error_reporter_preview_project_missing))
        return render_preview(:unprocessable_entity)
      end

      run_preview(@preview_project)
      # A FAILED PREVIEW IS STILL A 200, for the reason `TemplatesController#preview` gives.
      render_preview(:ok)
    end

    # ------------------------------------------------------------------ UX-09, history

    def template_history
      load_history
      render 'reporter_dashboards/templates/history'
    end

    def template_diff
      load_diff
      render 'reporter_dashboards/templates/diff' unless performed?
    end

    def template_restore
      restore_version
      redirect_to edit_reporter_dashboards_admin_template_path(@template) unless performed?
    end

    # ------------------------------------------------------------------ UX-06, bulk

    # Every template, global or in a project: an administrator edits them all.
    def templates_context_menu
      @back = back_url
      render 'reporter_dashboards/templates/context_menu', layout: false
    end

    def templates_bulk_edit
      @back = params[:back_url]
      render 'reporter_dashboards/templates/bulk_edit'
    end

    def templates_bulk_update
      bulk_update_templates
      redirect_back_or_default reporter_dashboards_admin_path(tab: 'templates') unless performed?
    end

    def templates_bulk_destroy
      bulk_destroy_templates
      redirect_back_or_default reporter_dashboards_admin_path(tab: 'templates') unless performed?
    end

    # ------------------------------------------------------------------ schedules

    # PAUSE AND RESUME ARE THE EXISTING `enabled` COLUMN, and nothing else in the request is
    # read. `update_columns` rather than `save`: pausing is the thing an administrator
    # reaches for when a schedule is misbehaving, and it must not be refused because some
    # unrelated stored value no longer validates. The scheduler reads only `enabled: true`
    # rows (`Scheduling::Runner#schedules`), so a resumed schedule runs from its next
    # occurrence; a plain tick never catches up on the days it was paused.
    def update_schedule
      enabled = ENABLED_VALUES[requested_enabled]
      return head(:unprocessable_entity) if enabled.nil?

      @schedule.update_columns(enabled: enabled, updated_at: Time.current)
      flash[:notice] = l(:notice_successful_update)
      redirect_back_or_default reporter_dashboards_admin_path(tab: 'schedules')
    end

    # `destroy`, as `SchedulesController#destroy` does, so the runs and recipients go with
    # it through the associations' own `dependent:` rules.
    def destroy_schedule
      @schedule.destroy
      flash[:notice] = l(:notice_successful_delete)
      redirect_back_or_default reporter_dashboards_admin_path(tab: 'schedules')
    end

    # ------------------------------------------------------------------ share links

    # `ShareLink#revoke!`, the call the project page makes, so the trail is the same one:
    # `revoked_at` stamped once and never moved. An already-revoked link is left alone by
    # `revoke!` itself.
    # Trusted templates, for any template: an administrator may trust and revoke every one.
    # Trusting needs the setting on; revoking does not, so trust stored while the setting was
    # on can always be cleared.
    def trust_template
      return deny_access unless RedmineReporterDashboards::Trust.may_trust?(@template, User.current)

      trust_as_seen(@template)
      redirect_back_or_default reporter_dashboards_admin_path(tab: 'templates')
    end

    def revoke_template_trust
      flash[:notice] = l(:notice_reporter_template_trust_revoked) if @template.revoke_trust!(User.current)
      redirect_back_or_default reporter_dashboards_admin_path(tab: 'templates')
    end

    def revoke_share_link
      @link.revoke!
      flash[:notice] = l(:notice_reporter_share_link_revoked)
      redirect_back_or_default reporter_dashboards_admin_path(tab: 'share_links')
    end

    private

    # A CLOSED SET. Anything else is refused rather than cast, because Rails' boolean cast
    # reads every unknown string as true, and "pause" must not resume a schedule.
    ENABLED_VALUES = { '0' => false, 'false' => false, '1' => true, 'true' => true }.freeze

    # `schedule[enabled]`, and nil for any other shape, a scalar `schedule=1` included.
    def requested_enabled
      schedule = params[:schedule]
      return nil unless schedule.is_a?(ActionController::Parameters)

      schedule[:enabled].to_s
    end

    # ------------------------------------------------------------------ lookups

    # AN UNKNOWN PROJECT IS A 404, not "all projects". A filter that silently stops applying
    # shows an administrator every row while they believe they are looking at one project.
    def find_filter_project
      return if params[:project_id].blank?

      @filter_project = Project.find_by(id: params[:project_id])
      render_404 if @filter_project.nil?
    end

    def find_any_template
      @template = Template.find_by(id: params[:id])
      render_404 if @template.nil?
    end

    def find_global_template
      @template = Template.where(project_id: nil).find_by(id: params[:id])
      render_404 if @template.nil?
    end

    def find_preview_base
      return if params[:id].blank?

      @preview_base = Template.where(project_id: nil).find_by(id: params[:id])
      render_404 if @preview_base.nil?
    end

    def find_bulk_templates_anywhere
      find_bulk_templates(Template.all)
    end

    # Where the menu's items and the bulk form go, on this page. One template opens in its own
    # editor: here for a global one, on its project's page otherwise.
    def bulk_url(kind, extra = {})
      ids = @templates.map(&:id)
      case kind
      when :edit then reporter_admin_edit_path(@templates.first)
      when :bulk_edit then templates_bulk_edit_reporter_dashboards_admin_path(ids: ids, back_url: @back)
      when :update then templates_bulk_update_reporter_dashboards_admin_path({ ids: ids, back_url: @back }.merge(extra))
      when :destroy then templates_bulk_destroy_reporter_dashboards_admin_path(ids: ids, back_url: @back)
      when :revoke_trust then revoke_template_trust_reporter_dashboards_admin_path(@templates.first, back_url: @back)
      end
    end
    helper_method :bulk_url

    def history_url(kind, extra = {})
      case kind
      when :edit then edit_reporter_dashboards_admin_template_path(@template)
      when :history then template_history_reporter_dashboards_admin_path(@template, extra)
      when :diff then template_diff_reporter_dashboards_admin_path(@template, extra)
      when :restore then template_restore_reporter_dashboards_admin_path(@template, extra)
      end
    end
    helper_method :history_url

    def reporter_admin_edit_path(template)
      return edit_reporter_dashboards_admin_template_path(template) if template.project.nil?

      edit_project_reporter_template_path(template.project, template)
    end

    def find_schedule
      @schedule = Schedule.find_by(id: params[:id])
      render_404 if @schedule.nil?
    end

    def find_share_link
      @link = ShareLink.find_by(id: params[:id])
      render_404 if @link.nil?
    end

    # ------------------------------------------------------------------ the four lists

    # EACH LIST IS ONE PAGINATED QUERY WITH ITS ASSOCIATIONS PRELOADED, and every count
    # beside a row is a grouped query over the ids on that page, so the statements do not
    # grow with the rows or the issues. The one exception is the dashboard-block count,
    # which reads the dashboard tabs in batches (see `dashboard_block_counts`).
    #
    # "Working" links: `ShareLink.live` is not revoked and not expired; a link whose
    # `max_uses` is spent is "Used up" in the share-links tab and is not counted either.
    NOT_USED_UP = 'reporter_dashboards_share_links.max_uses IS NULL OR ' \
                  'reporter_dashboards_share_links.use_count < reporter_dashboards_share_links.max_uses'
    def filtered(scope)
      @filter_project ? scope.where(project_id: @filter_project.id) : scope
    end

    def load_templates
      scope = filtered(Template.preload(:project, :author)).order(:name, :id)
      if Template.trust_supported? && RedmineReporterDashboards::Trust.enabled?
        scope = scope.preload(:trusted_by, :roles)
        @trusted_filter = params[:trusted].to_s == '1'
        scope = scope.where.not(trusted_digest: nil).or(scope.where.not(trusted_by_id: nil)) if @trusted_filter
      end
      @template_pages, @templates = paginate(scope, parameter: :templates_page)

      ids = @templates.map(&:id)
      @template_block_counts = dashboard_block_counts(@templates)
      @template_schedule_counts = Schedule.where(template_id: ids).group(:template_id).count
      @template_link_counts = ShareLink.live.where(template_id: ids).where(NOT_USED_UP)
                                       .group(:template_id).count
    end

    def load_schedules
      scope = filtered(Schedule.preload(:project, :template, :recipient_users)).order(:id)
      @schedule_pages, @schedules = paginate(scope, parameter: :schedules_page)
    end

    # `MailSend` stores `author_id` and `project_id` without associations (it is an audit
    # and outlives both), so the two are read in one query each for the page, the way the
    # project audit reads its users.
    def load_mail_sends
      scope = filtered(MailSend.all).order(created_at: :desc, id: :desc)
      @mail_send_pages, @mail_sends = paginate(scope, parameter: :mail_sends_page)
      @mail_send_users = User.where(id: @mail_sends.map(&:author_id).uniq).index_by(&:id)
      @mail_send_projects = Project.where(id: @mail_sends.map(&:project_id).uniq).index_by(&:id)
    end

    def load_share_links
      scope = filtered(ShareLink.preload(:project, :created_by, template: :project))
              .order(created_at: :desc, id: :desc)
      @share_link_pages, @share_links = paginate(scope, parameter: :share_links_page)
    end

    # HOW MANY PROJECT DASHBOARD BLOCKS USE EACH TEMPLATE ON THIS PAGE: the rule lives on the
    # model (`Template.dashboard_block_counts`), where a move asks the same question (UX-04).
    def dashboard_block_counts(templates)
      Template.dashboard_block_counts(templates)
    end

    # ------------------------------------------------------------------ rendering

    def render_preview(status)
      render 'reporter_dashboards/templates/preview', status: status
    end
  end
end

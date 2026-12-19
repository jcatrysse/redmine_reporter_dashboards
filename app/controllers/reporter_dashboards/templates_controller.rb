# frozen_string_literal: true

module ReporterDashboards
  # AUTHORIZATION IS PER ACTION, AND `authorize` IS ONLY THE FIRST HALF.
  #
  # `before_action :authorize` is unscoped on purpose — no `only:`, no `except:`, no
  # `skip_before_action`. `spec/permissions/permission_map_spec.rb` reads that out of the AST.
  #
  # But Redmine's `authorize` passes when the actor holds ANY permission mapping the action.
  # With `manage_public_…` mapped to `#create` — which it must be, because that is where the
  # visibility decision is made — a role holding only that one permission would otherwise
  # reach a code-execution endpoint. And "import requires `add_…` AND `edit_…`" is a
  # conjunction Redmine's permission model cannot express at all.
  #
  # So each group of actions carries an explicit second guard, and the functional suite holds
  # each permission ALONE and asserts 403 on everything it must not reach:
  #
  #   authorize                  the action is mapped and this role holds one of them
  #   require_create_permission  new/create really need the create permission
  #   require_edit_permission    edit/update/destroy/export need an edit permission FOR THIS
  #                              TEMPLATE — which is where edit_own_ differs
  #   require_import_permissions import needs BOTH authoring permissions
  #   require_preview_permission preview RUNS the template, so it needs an authoring one
  class TemplatesController < ApplicationController
    # Shorter names for constants `lib/redmine_reporter_dashboards.rb` required at boot.
    Reporting = RedmineReporterDashboards::Reporting
    Render = RedmineReporterDashboards::Render
    Archive = RedmineReporterDashboards::Archive
    Template = RedmineReporterDashboards::Template
    StarterGallery = RedmineReporterDashboards::StarterGallery

    # UX-10 — where an uploaded bundle waits between its plan and its import, and for how long.
    IMPORT_DIR = %w[tmp imports reporter_dashboards].freeze
    IMPORT_SESSION_KEY = :reporter_dashboards_import
    # A stored upload nobody applied is removed the next time anybody uploads, after a day.
    IMPORT_MAX_AGE = 1.day

    # DECLARED, because Redmine sets `include_all_helpers = false`
    # (`config/application.rb:73`) — a controller sees its OWN helper and nothing else,
    # which is why every core controller lists what it needs. `reporter_dashboard_icon`
    # is this plugin's D-3 shim (`sprite_icon` exists on Redmine 6+ and raises on 5.1) and
    # it lives in the dashboard's helper; without this line the views 500 on it, and they
    # did.
    helper :reporter_project_pages

    # The strong parameters, the visibility rule, the lint, the preview copy and the preview
    # render, shared with Administration -> Reports, which edits global templates through
    # the same editor (Build G). See `TemplateAuthoring`.
    include TemplateAuthoring
    # UX-06 — check boxes, the right-click menu and the bulk edit form on the template list.
    include TemplateBulk
    # UX-09 — the history of a template's body, a diff, and a restore.
    include TemplateHistory
    # A trusted template is an interface: no PDF of it.
    include InterfaceRefusal
    helper :context_menus

    # The pages are reached from the project settings tab, so Settings stays marked (UX-02),
    # as core's `RepositoriesController` and `IssueCategoriesController` do.
    menu_item :settings

    before_action :find_project_by_project_id
    before_action :require_reports_module
    before_action :authorize
    before_action :find_template, only: [:show, :document, :edit, :update, :destroy,
                                         :export, :history, :diff, :restore, :trust,
                                         :revoke_trust]
    before_action :refuse_interface, only: [:document]
    before_action :require_create_permission, only: [:new, :create]
    before_action :require_edit_permission, only: [:edit, :update, :destroy, :export, :history,
                                                   :diff, :restore]
    before_action :require_import_permissions, only: [:import, :import_apply]
    before_action :require_trust_permission, only: [:trust]
    before_action :require_revoke_permission, only: [:revoke_trust]
    before_action :find_preview_base, only: [:preview]
    before_action :find_bulk_templates_here, only: [:context_menu, :bulk_edit, :bulk_update,
                                                    :bulk_destroy]
    before_action :require_preview_permission, only: [:preview]

    # ------------------------------------------------------------------ consuming

    def index
      @templates = Template.listed(@project, User.current)
    end

    def show
      run
      # T-48, §Findings **M-10** — THE FINDINGS REACH THE PAGE THE REPORT IS ON, for the
      # one reader who can act on them. See `lint_for_editors`.
      lint_for_editors
      render :show, status: outcome_status
    end

    # The PDF. This is the entry point `Render::BatchGuard` was written for, and the 422
    # below is T-15's first owed acceptance item: a refusal that names the cap and the
    # count, from a controller, before anything is rendered.
    def document
      run(pdf: true)
      return respond_to_failure(outcome_status) if @diagnostic

      send_document
    end

    # ------------------------------------------------------------------ authoring

    def new
      @template = Template.new(project_id: @project.id,
                               author_id: User.current.id,
                               visibility: Template::VISIBILITY_PRIVATE)
      params[:copy].present? ? apply_copy : apply_starter
      return if performed?

      lint_editor
    end

    def create
      @template = Template.new(template_params)
      # NEVER FROM PARAMS, EITHER OF THEM. `author_id` decides who `edit_own_…` lets
      # through and `project_id` decides which project's permissions are checked, so a
      # request able to set them could grant itself both. The project is this one unless an
      # administrator ticked "For all projects" (UX-04), which `apply_scope` checks.
      @template.project_id = @project.id
      @template.author_id = User.current.id
      return render_editor_refusal(:new) unless apply_scope(@template, default_project: @project)

      if save_with_visibility(@template)
        flash[:notice] = l(:notice_successful_create)
        redirect_to project_reporter_template_path(@project, @template)
      else
        # THE PANEL IS ON THE 422 TOO. A rejected save re-renders the editor, and the
        # findings are about the body the author is looking at — leaving `@lint` nil here
        # would raise in the partial, which is the failure mode a view-level `if` would
        # hide instead of fixing.
        lint_editor
        render :new, status: :unprocessable_entity
      end
    end

    def edit
      load_trust_editor(@template)
      lint_editor
    end

    def update
      load_trust_editor(@template)
      @template.attributes = template_params
      return render_editor_refusal(:edit) unless apply_scope(@template, default_project: @project)

      if save_with_visibility(@template)
        flash[:notice] = l(:notice_successful_update)
        # A template moved to another project is shown there (UX-04); a global one is in
        # scope here as everywhere.
        redirect_to project_reporter_template_path(@template.project || @project, @template)
      else
        lint_editor
        render :edit, status: trust_confirmation_pending? ? :ok : :unprocessable_entity
      end
    end

    # Trusted templates: pin the trust to the template the person saw, or revoke it.
    def trust
      trust_as_seen(@template)
      redirect_to project_reporter_template_path(@project, @template)
    end

    def revoke_trust
      flash[:notice] = l(:notice_reporter_template_trust_revoked) if @template.revoke_trust!(User.current)
      redirect_to project_reporter_template_path(@project, @template)
    end

    def destroy
      @template.destroy
      flash[:notice] = l(:notice_successful_delete)
      redirect_to project_reporter_templates_path(@project)
    end

    # THE PREVIEW RENDERS WHAT IS IN THE EDITOR, not what is in the database, which is the
    # only thing that makes it a preview. The content arrives in the request body and is
    # applied to an unsaved copy — so nothing is written, and an author who has not saved
    # still sees their own work.
    def preview
      @template = preview_subject(@project)
      # THE LINT IS OF WHAT WAS SUBMITTED, and it happens BEFORE the blocking-error return
      # below: a template refused for a bad page size still shows its findings, because the
      # page it lands on is the editor and an author fixing one problem should not have the
      # other list disappear.
      lint_editor
      # VALIDATED BEFORE IT IS RUN, and `#create`/`#update` are why this was not already
      # covered: they validate on save, and preview is the one action whose subject goes
      # from the request body straight into a render. Without this,
      # `template[margins]=a,b,c,d` reaches `Integer('a')` and `template[page_size]=A9`
      # reaches `DocumentRequest`'s closed list — an unhandled 500 from any holder of one
      # authoring permission.
      #
      # ONLY the attributes the render actually reads block it. A draft with no name yet
      # is exactly what somebody previews first, and refusing that would make the feature
      # useless at the moment §9b.2 says it is worth most.
      return render(:preview, status: :unprocessable_entity) if preview_blocking_errors?

      run_preview(@project)
      # A FAILED PREVIEW IS STILL A 200. It is the editor answering "here is what your
      # template does", and what it does is fail — that is the answer, not an error in
      # serving the page. §9b.2 puts the diagnostics view "in the editor, next to the
      # code", and a 5xx would let a proxy or a fetch() wrapper replace it with its own.
      render :preview
    end

    # ------------------------------------------------------------------ UX-09, history

    def history
      load_history
    end

    def diff
      load_diff
    end

    def restore
      restore_version
      redirect_to edit_project_reporter_template_path(@project, @template) unless performed?
    end

    # ------------------------------------------------------------------ UX-06, bulk

    # The right-click menu: a fragment core's `context_menu.js` places, for selected rows this
    # user may edit (the list draws a box only on those).
    def context_menu
      return deny_access unless bulk_editable?

      @back = back_url
      render :context_menu, layout: false
    end

    def bulk_edit
      return deny_access unless bulk_editable?

      @back = params[:back_url]
    end

    def bulk_update
      bulk_update_templates
      redirect_back_or_default project_reporter_templates_path(@project) unless performed?
    end

    def bulk_destroy
      bulk_destroy_templates
      redirect_back_or_default project_reporter_templates_path(@project) unless performed?
    end

    # ------------------------------------------------------------------ exchange

    # T-29 — THE EXPORT IS NOW A BUNDLE, which is the format FR-55 names.
    #
    # It used to be `Exchange.dump`'s `{format_version, template}`, a T-23 stopgap whose
    # own comment said T-29 would wrap it. One template is exported as a bundle CARRYING
    # ONE TEMPLATE rather than as a second file format: two shapes for one thing is
    # CLAUDE.md §6's "second way of doing something that already has a way", and the one
    # that drifts is always the one without a caller.
    #
    # Nothing stops reading the old shape — `Bundle.parse` accepts `{'template' => …}`,
    # the base plugin's two spellings, and a bare attribute Hash — so a file exported by
    # this button last month still imports today. That asymmetry is the same one §7b.2
    # takes about YAML: read what exists, write one thing.
    def export
      send_data Reporting::Bundle.dump([@template],
                                       exported_at: Time.now.utc.iso8601,
                                       plugin_version: reporter_plugin_version),
                filename: download_filename(@template, 'json'),
                type: 'application/json',
                disposition: 'attachment'
    end

    # UX-10 — A BUNDLE IS IMPORTED IN TWO STEPS, AS `import:plan` AND `import:run` DO.
    #
    # The upload is parsed (and refused here if it is not a bundle) and kept under a random
    # name in `tmp/imports`, as core keeps an issue import; the name lives in the session
    # only, so no path is ever read from a request. This action then shows the PLAN —
    # `Reporting::BundleImport#plan`, the rake task's, writing nothing — for the target and
    # conflict policy on the form, and shows it again when either is changed. `#import_apply`
    # runs `#apply` on the same stored file and shows what happened.
    #
    # The target is this project, or "For all projects" for an administrator (UX-04's rule);
    # never global by default (UX-37). The owner is the importer and every new template is
    # private, whatever the file says: `BundleImport#create` decides both, as for the rake
    # task. Overwriting needs edit rights on the template overwritten, per template.
    def import
      file = params[:file]
      if file.present?
        content = read_upload(file)
        return if performed?
      else
        content = stored_import
        return if performed?
      end
      @import_bundle = Reporting::Bundle.parse(content)
      importer = build_importer
      return if performed?

      store_import(content) if file.present?
      @import_report = importer.plan(content)
      render :import
    rescue Reporting::Bundle::InvalidBundle => e
      # NOT `rescue Exception`, and not a bare rescue either: the only thing caught here is
      # "this file is not a template bundle", which is a message for the person who chose
      # the file. Anything else is a defect and must reach the log as one.
      refuse_import(e.message)
    end

    def import_apply
      content = stored_import
      return if performed?

      importer = build_importer
      return if performed?

      @import_bundle = Reporting::Bundle.parse(content)
      @import_report = importer.apply(content)
      discard_stored_import
      flash.now[:notice] = l(:notice_reporter_template_import_done) unless @import_report.failed?
      render :import
    rescue Reporting::Bundle::InvalidBundle => e
      refuse_import(e.message)
    end

    private

    # ------------------------------------------------------------------ guards

    def require_reports_module
      render_404 unless @project.module_enabled?(:reporter_dashboards_reports)
    end

    # NAMED `require_create_permission`, and the obvious name for it is deliberately not
    # used. `permission_map_spec.rb` asserts that no file under `app/`, `lib/`, `db/` or
    # `init.rb` mentions Redmine's role-granting API — the mechanical form of "this plugin
    # grants nothing to any role" — and the obvious name for this guard contains that API's
    # name as a substring, so it trips the check. Renaming the method was the option that
    # did not involve loosening a security check to fit a method name. Do not rename it
    # back; the spec will tell you, but this says why.
    def require_create_permission
      deny_access unless User.current.allowed_to?(:add_reporter_dashboards_templates,
                                                  @project)
    end

    # PER TEMPLATE, not per project, and this is the guard `edit_own_…` lives or dies by.
    # `Template#editable_by?` is where "own" means `author_id` — a holder of `edit_own_…`
    # looking at somebody else's template is refused here, and the functional suite tests
    # exactly that case because it is the one that looks right until it is tried.
    def require_edit_permission
      deny_access unless @template.editable_by?(User.current)
    end

    # `authorize` let through a holder of the permission somewhere in this project; this asks
    # the template's own question: the setting is on, and a global template needs an
    # administrator.
    def require_trust_permission
      deny_access unless RedmineReporterDashboards::Trust.may_trust?(@template, User.current)
    end

    def require_revoke_permission
      deny_access unless RedmineReporterDashboards::Trust.may_revoke?(@template, User.current)
    end

    # THE CONJUNCTION REDMINE CANNOT EXPRESS. §4.1: *"Import **is** authoring… a weaker
    # permission of its own would be a way around the authoring one"*, so it needs both
    # halves — the one that creates a template and the one that writes its content.
    def require_import_permissions
      missing = %i[add_reporter_dashboards_templates
                   edit_reporter_dashboards_templates]
                .reject { |permission| User.current.allowed_to?(permission, @project) }

      deny_access unless missing.empty?
    end

    # The template a preview is BASED on, when the editor is previewing a saved one.
    # Resolved in its own filter so the permission check below has a record to ask about
    # — and 404s for a template this actor cannot see, exactly as `#show` does.
    def find_preview_base
      return if params[:id].blank?

      @preview_base = Template.where(project_id: in_scope_project_ids).find_by(id: params[:id])
      render_404 if @preview_base.nil? || !@preview_base.visible?(User.current)
    end

    # A preview EXECUTES the content of the request body, so `view_…_reports` must never
    # reach it or the consuming permission would carry a code-execution path.
    #
    # TWO CASES, AND THE FIRST VERSION OF THIS METHOD HAD ONLY THE SECOND — which was a
    # disclosure hole rather than a missing nicety. `#preview` accepts an `id`, and with
    # only "does this actor hold any authoring permission" to satisfy, a holder of
    # `add_…` (who may create templates and edit none) could POST the id of somebody
    # else's PRIVATE template with no content of their own, and the preview would render
    # and display that template's output. Found by walking the parameters rather than the
    # permissions.
    #
    #   with an id     this is an EDIT of that template, so it needs `#editable_by?` —
    #                  the same per-record question `edit_own_…` turns on
    #   without an id  this is a draft that exists only in the request, so any one of the
    #                  three authoring permissions is enough: all three are the
    #                  code-execution class, and nothing is being read that the actor
    #                  did not send
    def require_preview_permission
      deny_access unless preview_permitted?
    end

    def preview_permitted?
      return @preview_base.editable_by?(User.current) if @preview_base

      %i[add_reporter_dashboards_templates
         edit_reporter_dashboards_templates
         edit_own_reporter_dashboards_templates]
        .any? { |permission| User.current.allowed_to?(permission, @project) }
    end

    # T-45, §Findings **M-7** — A GLOBAL TEMPLATE IS IN SCOPE HERE, BECAUSE IT ALWAYS WAS
    # EVERYWHERE ELSE.
    #
    # This controller scoped strictly to the project while `WidgetReport.templates_for` —
    # the picker on the same installation — has always scoped to `[nil, project.id]`. The
    # consequence was the default outcome of the documented migration rather than an edge
    # case: reporter's templates are global in the ordinary case (its own UI lived at
    # `/report_templates` and had no project scope), the importer preserves that correctly,
    # and the copies then rendered perfectly on a dashboard while **Reports → Templates was
    # empty and every `…/templates/:id` was a 404** — not editable, previewable, mailable,
    # schedulable, shareable or exportable. Measured: three imported templates, index empty,
    # three 404s.
    #
    # ONE SPELLING, said once, rather than a third. `Template.visible` already handles
    # `project_id IS NULL` explicitly in all four of its actor arms, so nothing below this
    # line needed teaching.
    #
    # WHO MAY EDIT ONE NEEDS NO NEW RULE, and this is the part worth not inventing:
    # `Template#editable_by?` already answers `false` for a project-less template unless the
    # actor is an administrator, *"because Redmine has no role grant outside a project, so
    # there is nothing to check a permission against"* (technical-spec.md §4.1). That is
    # stricter than the `manage_public_…` rule this task was planned with, and better
    # argued — there is no project against which to hold that permission either.
    def in_scope_project_ids
      [nil, @project.id]
    end

    # The rows this list shows: this project's and the global ones this user may see.
    def find_bulk_templates_here
      find_bulk_templates(Template.visible(User.current).where(project_id: in_scope_project_ids))
    end

    # Where the menu's items and the bulk form go, on this page.
    def bulk_url(kind, extra = {})
      ids = @templates.map(&:id)
      case kind
      when :edit then edit_project_reporter_template_path(@project, @templates.first)
      when :bulk_edit then bulk_edit_project_reporter_templates_path(@project, ids: ids, back_url: @back)
      when :update then bulk_update_project_reporter_templates_path(@project, { ids: ids, back_url: @back }.merge(extra))
      when :destroy then bulk_destroy_project_reporter_templates_path(@project, ids: ids, back_url: @back)
      end
    end
    helper_method :bulk_url

    # Where the history page's links and forms go, on this page.
    def history_url(kind, extra = {})
      case kind
      when :edit then edit_project_reporter_template_path(@project, @template)
      when :history then history_project_reporter_template_path(@project, @template, extra)
      when :diff then diff_project_reporter_template_path(@project, @template, extra)
      when :restore then restore_project_reporter_template_path(@project, @template, extra)
      end
    end
    helper_method :history_url

    def find_template
      @template = Template.where(project_id: in_scope_project_ids).find(params[:id])
      # 404 AND NOT 403 FOR AN INVISIBLE TEMPLATE, because 403 confirms it exists.
      # Redmine's own `find_query` renders 403 for an unviewable query and this
      # deliberately differs: a saved query's existence is not the thing being protected,
      # and a private template's is.
      render_404 unless @template.visible?(User.current)
    rescue ActiveRecord::RecordNotFound
      render_404
    end

    # ------------------------------------------------------------------ T-37, the gallery

    # FR-73 — *"New template offers a starter gallery"*, and the mechanism is one GET.
    #
    # `?starter=chart-report` prefills the form from a file this plugin ships. It is a plain
    # link, so it works with no JavaScript, it is bookmarkable, and the prefilled body goes
    # through the ordinary editor — which means the lint panel below it immediately shows
    # zero findings on a starter, which is the first thing an author should see a clean
    # template look like.
    #
    # THE ID NEVER TOUCHES A PATH. `StarterGallery.find` is a lookup in a frozen Hash and
    # answers nil for anything else; the file name is a constant on the entry it returns. A
    # path assembled from a parameter is the traversal FR-55 refuses for the same reason one
    # layer up, and "the value is validated" is what every such loader has said.
    #
    # AN UNKNOWN ID IS SAID OUT LOUD. Ignoring it silently would leave an author looking at a
    # blank form having asked for an example, wondering which of the two of them is broken.
    def apply_starter
      requested = params[:starter].to_s
      return if requested.empty?

      @starter = StarterGallery.find(requested)
      if @starter.nil?
        flash.now[:warning] = l(:text_reporter_starter_unknown)
        return
      end

      # The NAME is prefilled too, from the starter's own translated label, so the form is
      # valid the moment it loads: a first save that fails on a blank name teaches an author
      # that this is fiddly rather than that it works.
      @template.name = l(@starter.name_key)
      @template.source = @starter.source
      @template.output = @starter.output
      @template.content = StarterGallery.body(@starter)
    end

    # ------------------------------------------------------------------ UX-17, copy

    # `?copy=<id>` prefills the form from a template in scope, as core's Copy does for roles
    # and trackers: the exported fields and the extra lists, named "<name> (copy)", private,
    # this project's. `engine_hint` is not a field of the form, so Create does not keep it.
    # Nothing is saved until Create. Copying reveals the body, so it needs the edit rights an
    # export needs on the source; a template this user cannot see is a 404, as on `#show`.
    def apply_copy
      source = Template.where(project_id: in_scope_project_ids).find_by(id: params[:copy].to_s)
      return render_404 if source.nil? || !source.visible?(User.current)
      return deny_access unless source.editable_by?(User.current)

      fields = Reporting::Exchange::EXPORTED_FIELDS & Template.column_names
      @template.attributes = source.attributes.slice(*fields)
      @template[:extra_lists] = source[:extra_lists] if Template.extra_lists_supported?
      @template.name = l(:label_reporter_template_copy_name, name: source.name)
                       .to_s[0, Template::MAX_STRING]
    end

    # ------------------------------------------------------------------ T-37, the lint

    # T-48, §Findings **M-10** — ON THE SHOW PAGE, AND ONLY FOR SOMEBODY WHO MAY EDIT.
    #
    # M-10 asked for a server-side scan that would make a refused external asset visible on
    # the HTML binding. **Measuring it showed the premise was wrong twice over**, so what
    # landed is smaller and is the half that is real:
    #
    #   * A MARKUP reference already IS reported, loudly and by URL — a template carrying
    #     `<script src="https://cdnjs…">` renders as *"This report was not produced: a file
    #     it refers to could not be included"* naming the URL, with code `asset_unresolved`.
    #     Measured on a real install. There was nothing to add there.
    #   * The legacy templates are silent for a different reason: they build the script AT
    #     RUNTIME — `document.createElement("script"); s.src = …` — and no server-side scan
    #     can see that. `Assets::DocumentScanner` deliberately does not read `<script>`
    #     bodies, with a stated reason (*"a URL inside a `<script>` BODY is not a
    #     subresource. A scanner that rewrites it corrupts the script"*), and adding one
    #     would be undoing a control rather than adding one — CLAUDE.md §11.4.
    #
    # What IS missing is a reader-facing signal, and the linter already has the rule
    # (`handshake.chartjs_src_global`) and the panel. They were only ever shown in the
    # editor, so somebody opening a migrated template saw a complete-looking report with
    # empty chart boxes and nothing said anywhere.
    #
    # GATED ON `editable_by?` RATHER THAN ON VIEWING, and that is the whole design of it: a
    # finding is authoring feedback. The person reading somebody else's report cannot act on
    # "line 73 loads Chart.js through a global", and eight rows of it is noise they have to
    # scroll past — the same argument `_report.html.erb` makes for showing a dashboard reader
    # the headline instead of the diagnostics panel.
    def lint_for_editors
      return unless @template.editable_by?(User.current)

      lint_editor
    end

    # ------------------------------------------------------------------ running

    def run(pdf: false)
      # `issue_scope` FIRST, ON ITS OWN LINE. It assigns `@query` as a side effect, and
      # reading both in one argument list made the binding depend on keyword evaluation
      # order — reorder the two keywords and the report silently loses its query, with
      # nothing raising anywhere.
      scope = narrow_to_requested_issues(report_scope(@project))
      return if @diagnostic

      @outcome = Reporting::ReportRun.new(template: @template,
                                          actor: User.current,
                                          scope: scope,
                                          query: @query,
                                          guard: batch_guard,
                                          output_class: :report,
                                          logger: Rails.logger).call(pdf: pdf)
      @diagnostic = @outcome.diagnostic
    end

    # UX-07 — THE ISSUES THE READER CHOSE on this page, from the issue page or from the issue
    # list's context menu. Narrowed by the ad-hoc mail's rule (`ReportScope.narrow_to_named`):
    # a malformed id or an issue outside the reader's scope refuses the report rather than
    # being dropped from it. A spent-time report has no issue list to narrow, so a named set
    # is refused there too instead of being read as time-entry ids.
    def narrow_to_requested_issues(scope)
      ids = requested_issue_ids
      return scope if ids.nil? || scope.nil?
      return refuse_selection(:issue_ids_not_applicable) unless @template.source.to_s == 'issues'

      narrowed, code, = Reporting::ReportScope.narrow_to_named(scope, ids)
      code ? refuse_selection(code) : narrowed
    end

    # `nil` when none were named: "the whole scope", as on the mail form.
    def requested_issue_ids
      raw = params[:issue_ids]
      list = raw.is_a?(Array) ? raw : raw.to_s.split(/[\s,;]+/)
      cleaned = list.map { |id| id.to_s.strip }.reject(&:empty?)
      cleaned.empty? ? nil : cleaned
    end
    helper_method :requested_issue_ids

    def refuse_selection(code)
      @diagnostic = Reporting::Diagnostic.new(origin: :batch, code: code,
                                              template_name: @template.name,
                                              message: l(:"error_reporter_report_#{code}"),
                                              correlation_id: SecureRandom.uuid)
      nil
    end

    # 422 FOR A REFUSAL, 500 FOR A FAILURE, 200 FOR NEITHER — in ONE place, because the
    # first version answered this question twice and `#show` got it wrong: a per-record
    # template over the cap returned 500 Internal Server Error for "you asked for too
    # many documents", which is the opposite of T-15's point and pages an operator.
    # A CLOSED SET READ THROUGH AN `else` IS NOT CLOSED, and this method was the second
    # instance of that in F-16's own change — the first was
    # `TemplatesHelper#reporter_diagnostic_headline`, which the change fixed while leaving
    # this one, so a new origin was labelled correctly and given the wrong status code.
    #
    # `:assets` belongs with `:batch`, not with `:engine`. Both are refusals of a
    # well-formed request decided BEFORE any engine started: a member pastes a CDN image
    # URL into a template, and a 500 pages an operator for something no server fault
    # caused. The comment below this method already argues exactly that for the cap
    # refusal — *"which is the opposite of T-15's point and pages an operator"* — and the
    # argument did not become weaker for having a second instance.
    #
    # `REFUSAL_ORIGINS` rather than a second `||`: the next origin added must be a
    # decision somebody takes here, and `Diagnostic::ORIGINS` minus this set is the list
    # of origins that really are server faults.
    REFUSAL_ORIGINS = %i[batch assets].freeze

    def outcome_status
      return :ok unless @diagnostic
      return :unprocessable_entity if REFUSAL_ORIGINS.include?(@diagnostic.origin)

      :internal_server_error
    end

    def render_show(status)
      render :show, status: status
    end

    def send_document
      documents = @outcome.documents

      # ZERO DOCUMENTS IS NOT A FILE. A per-record template over a scope that matched
      # nothing produces an empty batch, and `documents.first.bytes` on that is a
      # NoMethodError — a 500 for a request that is merely empty. Refused with a sentence
      # instead, and the page it renders says the same thing.
      if documents.empty?
        @diagnostic = Reporting::Diagnostic.new(
          origin: :batch, code: :no_documents, template_name: @template.name,
          # A MINTED ID, not the literal '-' this used to carry. Both refusals tell the
          # reader to quote the correlation id, and `-` identifies nothing while an empty
          # one drew the label with nothing beside it. `ReportRun` already mints one for
          # its own refusal (`cap_refusal_for_count`) for exactly this reason.
          message: l(helpers.reporter_source_key(:text_reporter_template_no_issues,
                                                @template.source)),
          correlation_id: SecureRandom.uuid
        )
        return respond_to_failure(:unprocessable_entity)
      end

      # T-29 — MORE THAN ONE DOCUMENT IS AN ARCHIVE, and the 501 that used to be here is
      # gone. §Findings E-6's third bullet and ~~S-12~~ (curator, 2026-08-08) made this
      # T-29's alone.
      return stream_archive(documents) if documents.length > 1

      document = documents.first
      send_data document.bytes,
                filename: download_filename(@template, 'pdf'),
                type: 'application/pdf',
                disposition: 'attachment'
    end

    # T-29 / §Findings E-6 — the archive. **BUFFERED, by curator decision (S-23,
    # 2026-08-09), and this comment is the argument for it rather than an apology.**
    #
    # --- WHAT WAS TRIED FIRST, AND WHY IT WAS ABANDONED ---
    #
    # E-6's bullet asks for a "streamed archive with no `Content-Length`", and T-29 shipped
    # one: `ZipStream` yields the zip in pieces and this action handed that object to Rack.
    # Measured through Redmine's REAL middleware stack, that did not do what it says.
    # `Rack::ContentLength` and `Rack::ETag` both gate on `body.respond_to?(:to_ary)`, and
    # `ActionDispatch::Response::Buffer#to_ary` is defined UNCONDITIONALLY — so a controller
    # cannot opt out of either, `Rack::ETag` digested the whole archive before the first
    # byte could leave, and the body was then re-enumerated for the wire. Two full
    # generations, measured by counting pulls from the entry source: 0 -> 22 -> 44.
    #
    # So the choice was never "streamed or buffered". It was "buffered once, honestly" or
    # "generated twice while calling itself streamed". The curator took the first.
    #
    # --- WHAT THIS COSTS AND WHY IT IS ACCEPTABLE ---
    #
    # The archive is held in memory once. `Render::BatchGuard`'s cap bounds it at 50
    # documents, and those 50 PDFs are ALREADY in memory by the time this method runs —
    # `ReportRun` rendered them all before any failure decision was made, deliberately, so
    # that a failure at document 7 of 50 is still a proper error page rather than a
    # truncated archive behind a `200 OK`. The zip adds roughly the same bytes again, which
    # is the whole of the regression, and it buys a `Content-Length` — so a browser shows a
    # percentage instead of a growing file, and a proxy can no longer mistake a half-written
    # response for a complete one.
    #
    # `ZipStream` is unchanged and still lazy. Nothing here depends on it being eager; this
    # method simply drains it, and `spec/archive/zip_stream_spec.rb` still asserts the
    # writer yields before its source is exhausted. That is deliberate: if a future task
    # moves this onto `ActionController::Live`, the writer is already the right shape and
    # only this method changes.
    def stream_archive(documents)
      sections = @outcome.sections

      # THE TWO LISTS ARE PAIRED BY POSITION, so a length mismatch would mean silently
      # labelling one issue's report with another issue's number — a wrong answer that
      # looks like a right one. It cannot happen today (a batch with any failure never
      # reaches here), which is exactly why it is checked rather than assumed: the
      # invariant is somebody else's to maintain.
      if sections.length != documents.length
        raise "the archive has #{documents.length} documents for #{sections.length} " \
              'sections; they are paired by position and must be the same length'
      end

      entries = sections.each_with_index.map do |section, index|
        Archive::ZipStream::Entry.new(name: archive_entry_name(section, index),
                                      bytes: documents[index].bytes)
      end

      send_data archive_bytes(entries),
                filename: download_filename(@template, 'zip'),
                type: 'application/zip',
                disposition: 'attachment'
    end

    # DRAINED HERE, IN ONE PLACE. `send_data` needs a String; the writer produces chunks.
    # Joining them is the whole of the buffering decision, and keeping it in its own method
    # is what makes reverting it a one-line change if S-23 is ever revisited.
    def archive_bytes(entries)
      out = +''.b
      Archive::ZipStream.new(entries: entries, mtime: Time.now.utc).each { |chunk| out << chunk }
      out
    end

    # `<template>-<record id>.pdf`, and the id rather than the label because `Job#label`
    # is `"#123"` — a `#` in a zip member name is legal and awful, and the name is also a
    # FILENAME the moment somebody unpacks it. `download_filename`'s closed character set
    # is reused for the stem for exactly the reasons its own comment gives, and
    # `ZipStream` resolves any collision that survives, so two records whose sanitised
    # names agree cannot silently become one member.
    def archive_entry_name(section, index)
      record_id = section.job.record&.id || (index + 1)
      stem = download_filename(@template, 'pdf').sub(/\.pdf\z/, '')

      "#{stem}-#{record_id}.pdf"
    end

    # The version an export stamps itself with, and `nil` rather than a raise when the
    # plugin is not registered — which is every controller spec that does not boot the
    # registry. A bundle whose provenance is unknown is still a bundle.
    def reporter_plugin_version
      Redmine::Plugin.find(:redmine_reporter_dashboards)&.version
    rescue Redmine::PluginNotFound
      nil
    end

    # T-30 / FR-59 — the failure document, and the ONE place that decides whether there
    # is one.
    #
    # --- WHY ONLY `#document`, AND NOT `#show` OR `#preview` ---
    #
    # A failure document exists because somebody asked for a FILE and there is no report to
    # give them. `#show` and `#preview` are pages; §9b.2 puts the diagnostics panel there
    # and a page that downloads a PDF instead of answering is a worse page. So the panel is
    # what those two render, always, and this action is the only one that can produce a
    # document — which also means the feature adds no second render path and no second
    # place a failure is decided.
    #
    # --- THE STATUS IS THE FAILURE'S STATUS, NOT 200 ---
    #
    # A 200 carrying a document that says "this is not your report" is the shape INV-5
    # exists to forbid, one layer up: every automated consumer of this endpoint — a script,
    # a monitor, a `curl` in a cron entry — would record a success. The bytes are honest and
    # so is the status line, and a browser still offers the file.
    def respond_to_failure(status)
      return render_show(status) unless @template.failure_document?

      failure = Reporting::FailureDocument.new(
        diagnostic: @diagnostic,
        generated_at: format_time(Time.current),
        # `I18n.t` and not `l`: the helper resolves against the CURRENT locale and this
        # needs to be able to ask for a second one (see `FailureDocument#text`).
        translate: ->(key, locale) { ::I18n.t(key, locale: locale) },
        locale: ::I18n.locale
      )

      if failure.locale_degraded?
        # VISIBLE RATHER THAN SILENT (INV-4). The document is still correct and still
        # readable; what it is not is written in the locale it was asked for, and an
        # operator wondering why their Russian install mailed them English prose has one
        # line to find.
        Rails.logger.warn("[reporting] failure document for correlation_id=" \
                          "#{@diagnostic.correlation_id} fell back to English: locale " \
                          "#{::I18n.locale} is outside the base-14 font encoding")
      end

      send_data failure.bytes,
                filename: failure.filename,
                type: failure.content_type,
                disposition: 'attachment',
                status: status
    end

    # ------------------------------------------------------------------ UX-10, the stored upload

    # BOUNDED BEFORE IT IS READ, and before `#read` pulls the whole upload into this process:
    # an uploaded file answers `#size`, and `Bundle::MAX_BYTES` is the parser's own bound.
    def read_upload(file)
      return refuse_import(l(:error_reporter_template_import_no_file)) unless file.respond_to?(:read)

      if file.respond_to?(:size) && file.size.to_i > Reporting::Bundle::MAX_BYTES
        return refuse_import(l(:error_reporter_template_import_too_large,
                               limit: Reporting::Bundle::MAX_BYTES))
      end

      file.read
    end

    def import_dir
      Rails.root.join(*IMPORT_DIR)
    end

    def store_import(content)
      FileUtils.mkdir_p(import_dir)
      Dir.glob(import_dir.join('*.json')).each do |path|
        File.delete(path) if File.mtime(path) < IMPORT_MAX_AGE.ago
      end
      discard_stored_import
      token = SecureRandom.hex(16)
      File.binwrite(import_dir.join("#{token}.json"), content)
      session[IMPORT_SESSION_KEY] = { 'token' => token, 'project_id' => @project.id }
    end

    # The stored upload of THIS user's session for THIS project, and only when the form names
    # it (`import_token`): a second upload in another tab replaces the stored file, and the
    # plan on screen must not then apply the other file (independent review). Refuses, and
    # answers nil, otherwise.
    def stored_import
      path = stored_import_path
      if path.nil? || !File.file?(path)
        refuse_import(l(:error_reporter_template_import_no_file))
        return nil
      end
      unless ActiveSupport::SecurityUtils.secure_compare(params[:import_token].to_s, stored_import_token)
        refuse_import(l(:error_reporter_template_import_stale))
        return nil
      end

      File.binread(path)
    end

    def stored_import_token
      stored = session[IMPORT_SESSION_KEY]
      stored.is_a?(Hash) ? stored['token'].to_s : ''
    end
    helper_method :stored_import_token

    def stored_import_path
      stored = session[IMPORT_SESSION_KEY]
      return nil unless stored.is_a?(Hash) && stored['project_id'] == @project.id

      token = stored['token'].to_s
      token.match?(/\A\h{32}\z/) ? import_dir.join("#{token}.json") : nil
    end

    def discard_stored_import
      path = stored_import_path
      File.delete(path) if path && File.file?(path)
      session.delete(IMPORT_SESSION_KEY)
    end

    # The importer for the form's choices: target and conflict policy. "For all projects" is
    # an administrator's (403 otherwise); an unknown policy is refused by `BundleImport`.
    def build_importer
      @import_global = params[:import_target] == 'global'
      return deny_access if @import_global && !User.current.admin?

      @import_policy = params[:on_conflict].presence || Reporting::BundleImport::DEFAULT_CONFLICT_POLICY
      unless Reporting::BundleImport::CONFLICT_POLICIES.include?(@import_policy)
        return refuse_import(l(:error_reporter_template_import_policy))
      end

      # Round 4, point 4: the importer may make the new templates visible to any users, where
      # the template form would let them.
      target = @import_global ? nil : @project
      @import_may_publish = Reporting::BundleImport.may_publish?(project: target, actor: User.current)
      @import_public = params[:import_visibility] == 'public'
      return deny_access if @import_public && !@import_may_publish

      Reporting::BundleImport.new(project: target, actor: User.current, on_conflict: @import_policy,
                                  logger: Rails.logger, public: @import_public)
    end
    helper_method :import_dropped_fields

    # VISIBLE, NOT SILENT (INV-4): fields of the file this installation's schema has no column
    # for, which the import leaves out. Said on the plan and on the result.
    def import_dropped_fields
      @import_bundle.entries.flat_map do |entry|
        Reporting::Exchange.assignable(entry, Template.column_names).last
      end.uniq
    end

    # Escaped: core renders a flash as HTML, and a refusal can quote the uploaded file.
    def refuse_import(message)
      flash.now[:error] = ERB::Util.html_escape(message)
      index
      render :index, status: :unprocessable_entity
    end

    # A CLOSED CHARACTER SET, not a blocklist. Redmine's own `sanitize_filename` is
    # private on `Attachment` and not reachable from a controller, and a filename reaches
    # a `Content-Disposition` header and somebody's filesystem: a name carrying `/`, `\`,
    # a quote or a newline is a path or a header injection depending on where it lands.
    # Anything outside the set becomes `_`, and an empty result falls back to a fixed word
    # rather than to an extension with nothing in front of it.
    def download_filename(template, extension)
      # TRUNCATE, THEN STRIP. The other order lets the cut reintroduce the trailing
      # underscore the strip just removed.
      stem = template.name.to_s.gsub(/[^0-9A-Za-z._-]+/, '_')[0, 100]
                              .gsub(/\A[_.]+|[_.]+\z/, '')
      stem = 'report' if stem.blank?

      "#{stem}.#{extension}"
    end
  end
end
